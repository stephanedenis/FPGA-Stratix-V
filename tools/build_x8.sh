#!/usr/bin/env bash
# =============================================================================
# build_x8.sh — construit le design de référence (2 HIP x8) pour la Storey Peak :
# Qsys → compilation Quartus → SVF (SRAM). Réutilisable ; les logs dans work/.
#
# USAGE.  bash tools/build_x8.sh [--svf]
#   --svf : génère aussi le .svf (quartus_cpf) pour tools/jtag_program_svf.sh
#
# PRÉREQUIS. Quartus Standard 21.1 (licence), le design de référence cloné
# (tools/fetch_reference_design.sh), qsys-generate (sopc_builder/bin).
# =============================================================================
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REF="$HERE/references/pp-sp-reference-design"
LOG="$HERE/work/x1"; mkdir -p "$LOG"
source "$HERE/tools/quartus_env.sh"
QSYS="$HOME/intelFPGA/21.1/quartus/sopc_builder/bin/qsys-generate"

[ -d "$REF" ] || { echo "design de référence absent : bash tools/fetch_reference_design.sh" >&2; exit 1; }
echo "== Qsys =="
( cd "$REF" && "$QSYS" qsys/system.qsys --synthesis=VERILOG --output-directory=qsys \
    --family="Stratix V" --part=5SGSMD5K1F40C1 > "$LOG/qsys-gen.log" 2>&1 )
mkdir -p "$REF/qsys/system"; ln -sfn ../synthesis "$REF/qsys/system/synthesis"
echo "== Quartus =="
( cd "$REF/project" && quartus_sh --flow compile otma_bringup > "$LOG/compile.log" 2>&1; echo "exit=$?" >> "$LOG/compile.log" )
SOF="$REF/project/output_files/otma_bringup.sof"
[ -f "$SOF" ] || { echo "pas de .sof — voir $LOG/compile.log" >&2; exit 1; }
echo "SOF : $SOF ($(stat -c%s "$SOF") o)"
if [ "${1:-}" = "--svf" ]; then
  quartus_cpf -c "$SOF" "$LOG/otma_bringup.svf"
  echo "SVF : $LOG/otma_bringup.svf"
fi
