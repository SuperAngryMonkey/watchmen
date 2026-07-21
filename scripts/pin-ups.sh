#!/usr/bin/env bash
# watchmen-pin-ups — Identify UPSs by serial and update DEVICE lines in
# apcupsd configs so lab1/lab2/lab3/lab4 stay bound to specific UPSs
# even when hiddev enumeration order changes.
#
# The problem this solves:
#
#   /dev/usb/hiddev0 and /dev/usb/hiddev1 are assigned in USB enumeration
#   order, which is NOT stable across replugs, reboots, or power cycles.
#   Config that says "DEVICE /dev/usb/hiddev0" for lab1 might point at
#   UPS A today and UPS B tomorrow.
#
# What this script does:
#
#   1. Reads each running apcupsd instance to learn its (hiddev_path,
#      serial_number) mapping
#   2. Writes a persistent map: serial <-> lab_name (first run only)
#   3. On subsequent runs, uses the map to re-pin DEVICE lines so
#      lab1 stays with the same physical UPS
#
# Run inside the LXC container. Requires: apcupsd instances currently
# running so we can read serials via apcaccess.
#
# Usage:
#     sudo watchmen-pin-ups              # detect and pin
#     sudo watchmen-pin-ups --show       # just show current mapping
#     sudo watchmen-pin-ups --reset      # forget saved mapping, re-detect
#
# After running, restart affected apcupsd instances.

set -euo pipefail

CONF_DIR=/etc/apcupsd
STATE_FILE=/var/lib/watchmen/ups-pinning.map
PORT_BASE=3551

usage() {
    cat <<EOF
watchmen-pin-ups — pin apcupsd @labN instances to specific UPS serials

Usage:
  sudo watchmen-pin-ups          Detect UPSs, save the mapping, update
                                 DEVICE lines in apcupsd configs
  sudo watchmen-pin-ups --show   Show saved mapping without changing anything
  sudo watchmen-pin-ups --reset  Delete saved mapping (next run re-detects)
  sudo watchmen-pin-ups --help   Show this message
EOF
}

if [[ $EUID -ne 0 ]]; then
    echo "error: must run as root" >&2
    exit 1
fi

mkdir -p "$(dirname "$STATE_FILE")"

case "${1:-}" in
    --help|-h)
        usage
        exit 0
        ;;
    --show)
        if [[ ! -s "$STATE_FILE" ]]; then
            echo "No mapping saved yet. Run without arguments to create one."
            exit 0
        fi
        echo "Saved mapping (serial → lab):"
        cat "$STATE_FILE" | sed 's/^/    /'
        exit 0
        ;;
    --reset)
        rm -f "$STATE_FILE"
        echo "Mapping cleared. Next run will re-detect."
        exit 0
        ;;
    "")
        # main path — detect and pin
        ;;
    *)
        echo "error: unknown option: $1" >&2
        usage >&2
        exit 1
        ;;
esac

# Discover which lab* configs exist
declare -a LABS=()
for f in "$CONF_DIR"/apcupsd-lab*.conf; do
    [[ -f "$f" ]] || continue
    name=$(basename "$f" .conf | sed 's/^apcupsd-//')
    LABS+=("$name")
done

if [[ ${#LABS[@]} -eq 0 ]]; then
    echo "error: no apcupsd-lab*.conf files found in $CONF_DIR" >&2
    exit 1
fi

echo "==> Found ${#LABS[@]} lab configs: ${LABS[*]}"

# For each lab, ask apcupsd what serial it's currently reading.
# Build a fresh (lab -> serial) map from the *live* state.
declare -A LIVE_SERIAL
declare -A LIVE_DEVICE

for lab in "${LABS[@]}"; do
    n=${lab#lab}
    port=$((PORT_BASE + n - 1))
    if ! serial=$(apcaccess -h "127.0.0.1:$port" 2>/dev/null | awk -F: '/^SERIALNO/ {gsub(/^ +| +$/, "", $2); print $2; exit}'); then
        echo "    $lab: apcupsd not responding on port $port — skipping"
        continue
    fi
    if [[ -z "$serial" ]]; then
        echo "    $lab: no SERIALNO in apcaccess output — skipping"
        continue
    fi
    # Read the DEVICE line from the config to know what hiddev it's using
    device=$(awk '/^DEVICE/ {print $2; exit}' "$CONF_DIR/apcupsd-$lab.conf")
    LIVE_SERIAL[$lab]=$serial
    LIVE_DEVICE[$lab]=$device
    echo "    $lab: serial=$serial device=${device:-<auto>}"
done

if [[ ${#LIVE_SERIAL[@]} -eq 0 ]]; then
    echo "error: no live UPSs found. Ensure apcupsd instances are running." >&2
    exit 1
fi

# Load saved mapping (serial -> lab) if it exists.
# Format: SERIALNO<TAB>lab_name
declare -A SAVED_LAB       # serial -> lab
declare -A SAVED_SERIAL    # lab -> serial (reverse)
if [[ -s "$STATE_FILE" ]]; then
    while IFS=$'\t' read -r serial lab; do
        [[ -z "$serial" || -z "$lab" ]] && continue
        SAVED_LAB[$serial]=$lab
        SAVED_SERIAL[$lab]=$serial
    done < "$STATE_FILE"
    echo "==> Loaded saved mapping (${#SAVED_LAB[@]} entries)"
fi

# If no saved mapping yet, current live mapping IS the saved mapping.
# Write it, done — nothing to re-pin because everything already matches.
if [[ ${#SAVED_LAB[@]} -eq 0 ]]; then
    echo "==> First run — saving current mapping as the baseline"
    : > "$STATE_FILE"
    for lab in "${!LIVE_SERIAL[@]}"; do
        printf "%s\t%s\n" "${LIVE_SERIAL[$lab]}" "$lab" >> "$STATE_FILE"
    done
    sort -o "$STATE_FILE" "$STATE_FILE"

    # Ensure DEVICE lines pin to the hiddev each lab currently owns —
    # so a container restart preserves this ordering
    echo "==> Pinning DEVICE lines in configs"
    for lab in "${!LIVE_SERIAL[@]}"; do
        conf=$CONF_DIR/apcupsd-$lab.conf
        device=${LIVE_DEVICE[$lab]}
        if [[ -z "$device" ]]; then
            echo "    $lab: no DEVICE currently set — leaving auto-discovery"
            continue
        fi
        if grep -q "^DEVICE" "$conf"; then
            sed -i "s|^DEVICE.*|DEVICE $device|" "$conf"
        else
            sed -i "/^UPSTYPE/a DEVICE $device" "$conf"
        fi
        echo "    $lab: pinned to $device (serial ${LIVE_SERIAL[$lab]})"
    done
    echo
    echo "Baseline saved to $STATE_FILE"
    echo "Restart apcupsd instances to load the pinned DEVICE lines:"
    for lab in "${!LIVE_SERIAL[@]}"; do
        echo "    systemctl restart apcupsd@$lab"
    done
    exit 0
fi

# Saved mapping exists. Compare against live. For each currently-visible
# serial, look up which lab SHOULD own it. If it differs from where it
# is now, we need to re-pin.

echo "==> Reconciling saved vs live mapping"
declare -a PIN_UPDATES=()

# First: for each live UPS, figure out where it *should* go per saved map.
declare -A WANT_DEVICE   # lab -> hiddev path
for lab in "${!LIVE_SERIAL[@]}"; do
    serial=${LIVE_SERIAL[$lab]}
    device=${LIVE_DEVICE[$lab]}
    correct_lab=${SAVED_LAB[$serial]:-}
    if [[ -z "$correct_lab" ]]; then
        echo "    !! serial $serial (currently on $lab) is NEW — not in saved map"
        continue
    fi
    if [[ "$correct_lab" != "$lab" ]]; then
        echo "    swap: serial $serial is on $lab, should be on $correct_lab"
        WANT_DEVICE[$correct_lab]=$device
        PIN_UPDATES+=("$correct_lab:$device")
    else
        # In the right place — but ensure DEVICE is pinned
        WANT_DEVICE[$lab]=$device
    fi
done

# Update DEVICE lines for any lab whose target device is now different
# from what's in the config
for lab in "${!WANT_DEVICE[@]}"; do
    conf=$CONF_DIR/apcupsd-$lab.conf
    target=${WANT_DEVICE[$lab]}
    current=$(awk '/^DEVICE/ {print $2; exit}' "$conf")
    if [[ "$current" == "$target" ]]; then
        continue
    fi
    if grep -q "^DEVICE" "$conf"; then
        sed -i "s|^DEVICE.*|DEVICE $target|" "$conf"
    else
        sed -i "/^UPSTYPE/a DEVICE $target" "$conf"
    fi
    echo "    updated $lab: DEVICE $target (was: ${current:-unpinned})"
done

if [[ ${#PIN_UPDATES[@]} -eq 0 && ${#WANT_DEVICE[@]} -eq 0 ]]; then
    echo "==> Nothing to change. All UPSs match saved mapping."
    exit 0
fi

echo
echo "==> Restart affected apcupsd instances to load new pins:"
for lab in "${!WANT_DEVICE[@]}"; do
    echo "    systemctl restart apcupsd@$lab"
done
