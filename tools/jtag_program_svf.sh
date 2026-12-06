#!/usr/bin/env bash
# =============================================================================
# jtag_program_svf.sh — programme le FPGA via OpenOCD à partir d'un fichier SVF
#
# Intérêt : évite complètement le driver JTAG maison pour Quartus
# (jtag-quartus-ft232h) et le serveur jtagd — OpenOCD suffit.
#
# ⚠️ Non testé à ce jour (nécessite un bitstream, donc une licence Quartus).
#
# Préparation du SVF depuis Quartus :
#   quartus_cpf -c mon_design.sof mon_design.svf     # ou quartus_asm produit un .svf
#
# ⚠️ La programmation SVF écrit dans la SRAM de configuration du FPGA : elle est
#    volatile. Le bitstream d'usine reste intact dans la flash de configuration.
#    Pour écrire dans la flash, utiliser un .jic (SFL) et une sauvegarde préalable.
#
# Usage :  bash tools/jtag_program_svf.sh mon_design.svf
# =============================================================================
set -euo pipefail

SVF="${1:?usage: $0 <fichier.svf>}"
[ -f "$SVF" ] || { echo "fichier introuvable : $SVF" >&2; exit 1; }

EXPECTED_ID="${EXPECTED_ID:-0x029070dd}"
IRLEN="${IRLEN:-10}"
SPEED="${SPEED:-2000}"

echo "==> programmation de $SVF (SRAM de configuration, volatile)"
LOC_ARGS=()
[ -n "${FTDI_LOCATION:-}" ] && LOC_ARGS=(-c "ftdi_location $FTDI_LOCATION")

exec openocd \
    -f interface/ftdi/um232h.cfg \
    "${LOC_ARGS[@]}" \
    -c "adapter speed $SPEED" \
    -c "transport select jtag" \
    -c "jtag newtap auto0 tap -irlen $IRLEN -expected-id $EXPECTED_ID" \
    -c "init" \
    -c "svf $SVF" \
    -c "shutdown"
