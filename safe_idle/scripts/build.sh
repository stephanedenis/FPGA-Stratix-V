#!/usr/bin/env bash
# =============================================================================
# build.sh — compile safe_idle, produit le .sof + le .jic, puis VÉRIFIE que le
#            design est bien resté « inerte » (aucun transceiver, 3 broches).
#
# La vérification est le point important : si quelqu'un instancie un jour un
# Hard IP PCIe dans ce projet, le build échoue au lieu de produire une image
# qui pourrait bloquer le POST du rig.
#
# Usage : bash safe_idle/scripts/build.sh
# =============================================================================
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJ="$(cd "$HERE/.." && pwd)"
ROOT="$(cd "$PROJ/.." && pwd)"

# shellcheck source=/dev/null
source "$ROOT/tools/quartus_env.sh" >/dev/null 2>&1 || true
cd "$PROJ"

echo "==> Compilation"
quartus_sh --flow compile safe_idle

SUMMARY="output_files/safe_idle.fit.summary"
[ -f "$SUMMARY" ] || { echo "ERREUR : $SUMMARY absent" >&2; exit 1; }

echo "==> Vérification « inerte »"
fail=0

# 1. Aucun canal HSSI (transceiver) utilisé
hssi=$(grep -E '^Total HSSI' "$SUMMARY" | grep -vcE ': 0 / ' || true)
if [ "$hssi" -ne 0 ]; then
    echo "  ✗ $hssi ligne(s) HSSI non nulles dans $SUMMARY" >&2
    grep -E '^Total HSSI' "$SUMMARY" | grep -vE ': 0 / ' >&2
    fail=1
else
    echo "  ✓ 0 transceiver (toutes les lignes HSSI à 0/36)"
fi

# 2. Trois broches seulement : clk_125m, led_hb, led_safe
pins=$(sed -n 's/^Total pins *: *\([0-9]*\) *\/.*/\1/p' "$SUMMARY")
if [ "${pins:-0}" -gt 3 ]; then
    echo "  ✗ $pins broches affectées (attendu ≤ 3 : clk_125m, led_hb, led_safe)" >&2
    fail=1
else
    echo "  ✓ $pins broches affectées (clk_125m, led_hb, led_safe)"
fi

# 3. Aucun bloc PCIe/HIP dans le rapport (garde-fou supplémentaire)
if grep -qiE 'altpcie|altera_pcie|pcie_sv_hip' output_files/safe_idle.map.rpt 2>/dev/null; then
    echo "  ✗ une IP PCIe apparaît dans le rapport de synthèse" >&2
    fail=1
else
    echo "  ✓ aucune IP PCIe dans le projet"
fi

[ "$fail" -eq 0 ] || { echo "==> ÉCHEC : le design n'est plus inerte." >&2; exit 1; }

echo "==> Image flash (.jic, EPCQ256 / N25Q256A)"
quartus_cpf -c -d EPCQ256 -s 5SGSMD5K1F40C1 \
    output_files/safe_idle.sof safe_idle.jic

echo "==> OK"
ls -l output_files/safe_idle.sof safe_idle.jic
