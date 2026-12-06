#!/usr/bin/env bash
# =============================================================================
# jtag_scan.sh — scan de la chaîne JTAG de la carte Storey Peak
#
# Matériel : FTDI FT232H embarqué (USB-B) → OpenOCD.
# Aucun root nécessaire : OpenOCD détache lui-même le driver noyau ftdi_sio.
#
# Usage :  bash tools/jtag_scan.sh
#   EXPECTED_ID=0x029070dd  IRLEN=10  SPEED=2000  bash tools/jtag_scan.sh
# =============================================================================
set -euo pipefail

EXPECTED_ID="${EXPECTED_ID:-0x029070dd}"   # Stratix V GS D5 — relevé le 2026-09-25
IRLEN="${IRLEN:-10}"
SPEED="${SPEED:-2000}"                     # kHz

if ! command -v openocd >/dev/null 2>&1; then
    echo "OpenOCD absent. Installer avec :  sudo zypper install openocd" >&2
    exit 1
fi

if ! lsusb 2>/dev/null | grep -q "0403:"; then
    echo "⚠  Aucun FTDI (VID 0403) visible dans lsusb." >&2
    echo "   Vérifier le câble USB (un câble « charge seule » provoque une erreur -71" >&2
    echo "   et laisse le port bloqué en état 'default')." >&2
fi

LOC_ARGS=()
[ -n "${FTDI_LOCATION:-}" ] && LOC_ARGS=(-c "ftdi_location $FTDI_LOCATION")

exec openocd \
    -f interface/ftdi/um232h.cfg \
    "${LOC_ARGS[@]}" \
    -c "adapter speed $SPEED" \
    -c "transport select jtag" \
    -c "jtag newtap auto0 tap -irlen $IRLEN -expected-id $EXPECTED_ID" \
    -c "init" \
    -c "scan_chain" \
    -c "shutdown"
