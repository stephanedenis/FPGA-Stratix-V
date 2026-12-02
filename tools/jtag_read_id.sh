#!/usr/bin/env bash
# =============================================================================
# jtag_read_id.sh — lit l'IDCODE et le USERCODE du FPGA (2 s, sans reflash)
#
# Intérêt : vérifier quel bitstream tourne et, à terme, identifier une carte
# par un USERCODE distinct. Aujourd'hui tous les bitstreams du dépôt laissent
# le USERCODE à sa valeur par défaut (0xFFFFFFFF) : ce n'est donc PAS encore
# un identifiant par carte (cf. docs/inventaire-cartes.md).
#
# Opcodes JTAG Stratix V (IR de 10 bits) :
#   0x006 = IDCODE   → 32 bits
#   0x007 = USERCODE → 32 bits
#
# Usage : bash tools/jtag_read_id.sh
# =============================================================================
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CFG="$(mktemp /tmp/jtag_read_id.XXXXXX.cfg)"

cleanup() { rm -f "$CFG"; }
trap cleanup EXIT

cat > "$CFG" <<'EOF'
adapter speed 2000
transport select jtag
jtag newtap auto0 tap -irlen 10 -expected-id 0x029070dd
init
irscan auto0.tap 0x006
set id [drscan auto0.tap 32 0]
echo "IDCODE   = $id"
irscan auto0.tap 0x007
set uc [drscan auto0.tap 32 0]
echo "USERCODE = $uc"
shutdown
EOF

# jtagd garde le FT232H ouvert : le libérer avant OpenOCD.
pkill -x jtagd 2>/dev/null || true
sleep 1

openocd -f interface/ftdi/um232h.cfg -f "$CFG"
