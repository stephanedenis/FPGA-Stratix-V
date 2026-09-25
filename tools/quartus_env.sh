#!/usr/bin/env bash
# =============================================================================
# quartus_env.sh — environnement Quartus Prime Standard 21.1 pour la carte
#                  Storey Peak sous openSUSE Tumbleweed.
#
# Usage :  source tools/quartus_env.sh
#
# Pourquoi 21.1 Standard ? C'est la seule édition installée qui contient la
# famille de devices `stratixv` (cf. docs/toolchain.md). Ni Pro 26.1 ni
# Lite 23.1 ne supportent Stratix V.
# =============================================================================

export QUARTUS_STD_DIR="${QUARTUS_STD_DIR:-$HOME/intelFPGA/21.1/quartus}"
export FPGA_COMPAT_DIR="${FPGA_COMPAT_DIR:-$HOME/fpga-compat}"

# Bibliothèques de compatibilité (libnsl.so.1, libgthread-2.0.so.0)
export LD_LIBRARY_PATH="$FPGA_COMPAT_DIR/lib64:$FPGA_COMPAT_DIR/usr/lib64${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

export QUARTUS_ROOTDIR="$QUARTUS_STD_DIR"
export PATH="$QUARTUS_ROOTDIR/bin:$PATH"

# Licence : Quartus Prime Standard exige un fichier de licence (gratuit).
for cand in "$HOME/.altera.quartus/license.dat" "$HOME/license.dat"; do
    if [ -f "$cand" ] && [ -z "${LM_LICENSE_FILE:-}" ]; then
        export LM_LICENSE_FILE="$cand"
        export QUARTUS_LIC_FILE="$cand"
    fi
done

# ---------------------------------------------------------------- diagnostics
_ok=1
if [ ! -e "$FPGA_COMPAT_DIR/lib64/libnsl.so.1" ] || [ ! -e "$FPGA_COMPAT_DIR/usr/lib64/libgthread-2.0.so.0" ]; then
    echo "⚠  Bibliothèques de compatibilité absentes → lancer : bash tools/setup_compat_libs.sh"
    _ok=0
fi
if [ ! -d "$QUARTUS_ROOTDIR/common/devinfo/stratixv" ]; then
    echo "⚠  Famille 'stratixv' absente de $QUARTUS_ROOTDIR (mauvaise édition ?)"
    _ok=0
fi
if [ -z "${LM_LICENSE_FILE:-}" ]; then
    echo "⚠  Aucune licence configurée → 'Error (292025): License file is not specified.'"
    echo "   Obtenir le fichier de licence Quartus Prime Standard (gratuit) puis :"
    echo "     cp <licence>.dat ~/.altera.quartus/license.dat"
    _ok=0
fi

if [ "$_ok" = 1 ]; then
    echo -n "Quartus : "
    quartus_sh --version 2>/dev/null | sed -n '2p' || echo "échec d'exécution"
fi
