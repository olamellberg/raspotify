#!/bin/bash
set -euo pipefail

# Bluetooth Speaker Connection Helper
# Scans for nearby BT devices and lets you pick one to pair and connect.

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m'

info()  { echo -e "${GREEN}[INFO]${NC} $1"; }
warn()  { echo -e "${YELLOW}[WARN]${NC} $1"; }

# Check bluetoothctl is available
if ! command -v bluetoothctl &>/dev/null; then
    echo -e "${RED}[ERROR]${NC} bluetoothctl not found. Install bluez: sudo apt install bluez"
    exit 1
fi

echo "============================================"
echo "  Bluetooth Speaker Connection Helper"
echo "============================================"
echo
info "Make sure your speaker is powered on and in pairing mode."
echo
read -p "Press Enter to start scanning (10 seconds)..."

# Power on the adapter
bluetoothctl power on &>/dev/null

# Scan for 10 seconds, collecting devices
info "Scanning for Bluetooth devices..."
SCAN_OUTPUT=$(timeout 10 bluetoothctl --timeout 10 scan on 2>&1 || true)

# Get list of discovered devices
DEVICES=$(bluetoothctl devices 2>/dev/null | grep "^Device" || true)

if [[ -z "$DEVICES" ]]; then
    warn "No Bluetooth devices found. Make sure your speaker is in pairing mode."
    exit 1
fi

# Display numbered list
echo
echo "Found devices:"
echo "──────────────────────────────────────"
i=1
declare -a MACS
declare -a NAMES
while IFS= read -r line; do
    MAC=$(echo "$line" | awk '{print $2}')
    NAME=$(echo "$line" | cut -d' ' -f3-)
    MACS+=("$MAC")
    NAMES+=("$NAME")
    printf "  ${CYAN}%2d${NC}) %s  [%s]\n" "$i" "$NAME" "$MAC"
    ((i++))
done <<< "$DEVICES"
echo "──────────────────────────────────────"
echo

read -p "Enter number to connect (or 'q' to quit): " CHOICE

if [[ "$CHOICE" == "q" || "$CHOICE" == "Q" ]]; then
    info "Cancelled."
    exit 0
fi

# Validate choice
if ! [[ "$CHOICE" =~ ^[0-9]+$ ]] || (( CHOICE < 1 || CHOICE > ${#MACS[@]} )); then
    echo -e "${RED}[ERROR]${NC} Invalid selection."
    exit 1
fi

IDX=$((CHOICE - 1))
SELECTED_MAC="${MACS[$IDX]}"
SELECTED_NAME="${NAMES[$IDX]}"

info "Connecting to: $SELECTED_NAME ($SELECTED_MAC)"
echo

# Pair
info "Pairing..."
bluetoothctl pair "$SELECTED_MAC" 2>&1 || {
    warn "Pairing failed or already paired. Continuing..."
}

# Trust (for auto-reconnect)
info "Setting trusted (auto-reconnect on boot)..."
bluetoothctl trust "$SELECTED_MAC"

# Connect
info "Connecting..."
bluetoothctl connect "$SELECTED_MAC"

sleep 2

# Verify PipeWire sees it
echo
info "Checking PipeWire sinks..."
if command -v wpctl &>/dev/null; then
    wpctl status 2>/dev/null | grep -A 20 "Sinks:" | head -25
    echo
    info "If your speaker appears above, you're all set!"
    info "Set it as default with: wpctl set-default <ID>"
else
    warn "wpctl not found - can't verify PipeWire sink. Install wireplumber."
fi

echo
info "Done! Your speaker should now be connected."
info "Test with: speaker-test -D pipewire -c 2 -t wav"
