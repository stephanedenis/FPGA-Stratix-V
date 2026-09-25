#!/usr/bin/env bash
# =============================================================================
# install_license.sh — installe un fichier de licence Altera (.dat)
#
# Vérifie d'abord que le HOSTID de la licence correspond bien à cette machine
# (c'est l'erreur qui coûte le plus de temps : « Invalid host »).
#
# Usage :
#   bash tools/install_license.sh ~/Downloads/LR-xxxxxx_License.dat
#   bash tools/install_license.sh <fichier.dat> questa   # force la destination Questa
#
# Destinations :
#   ~/.altera.quartus/license.dat     → Quartus (LM_LICENSE_FILE)
#   ~/.altera.quartus/questa_lic.dat  → Questa  (SALT_LICENSE_SERVER)
# Par défaut le script devine d'après les features présentes dans le fichier.
# =============================================================================
set -euo pipefail

LIC="${1:?usage: $0 <fichier.dat> [quartus|questa|both]}"
MODE="${2:-auto}"
[ -f "$LIC" ] || { echo "fichier introuvable : $LIC" >&2; exit 1; }

QUARTUS_ROOTDIR="${QUARTUS_ROOTDIR:-$HOME/intelFPGA/21.1/quartus}"
LMUTIL="$QUARTUS_ROOTDIR/linux64/lmutil"
COMPAT="${FPGA_COMPAT_DIR:-$HOME/fpga-compat}"

echo "==> Analyse de $LIC"
LIC_HID=$(grep -aoiE 'HOSTID=[0-9a-f]+' "$LIC" 2>/dev/null | head -1 | cut -d= -f2)
FEATURES=$(grep -aiE '^(INCREMENT|FEATURE)' "$LIC" 2>/dev/null | awk '{print $2}')
N_FEAT=$(printf '%s\n' "$FEATURES" | grep -c . || true)
echo "    HOSTID   : ${LIC_HID:-<aucun>}"
echo "    features : $N_FEAT"
printf '%s\n' "$FEATURES" | grep -iE "quartus|intelqsim|questa|ip_base|opencl" | head -10 | sed 's/^/      - /'

if [ -x "$LMUTIL" ]; then
    MACHINE_HIDS=$(LD_LIBRARY_PATH="$COMPAT/lib64:$COMPAT/usr/lib64${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" \
                   "$LMUTIL" lmhostid 2>/dev/null | grep -oE '"[^"]+"' | head -1 | tr -d '"')
    echo "    NIC machine : $MACHINE_HIDS"
    if [ -n "$LIC_HID" ]; then
        case "$MACHINE_HIDS" in
            *"$LIC_HID"*) echo "    ✅ HOSTID compatible" ;;
            *) echo "    ❌ HOSTID INCOMPATIBLE : la licence a été émise pour un autre poste."
               echo "       → re-héberger la licence : https://www.altera.com/SSLC"
               echo "       (menu Computers and License Files, ou rubrique « change NIC ID »)"
               exit 2 ;;
        esac
    fi
fi

mkdir -p "$HOME/.altera.quartus"
case "$MODE" in
    questa)  DEST="$HOME/.altera.quartus/questa_lic.dat" ;;
    quartus) DEST="$HOME/.altera.quartus/license.dat" ;;
    both)    DEST="$HOME/.altera.quartus/license.dat"
             cp "$LIC" "$HOME/.altera.quartus/questa_lic.dat" ;;
    auto)
        if [ "$N_FEAT" -le 3 ] && printf '%s\n' "$FEATURES" | grep -qiE "intelqsim|questa"; then
            DEST="$HOME/.altera.quartus/questa_lic.dat"; MODE=questa
        else
            DEST="$HOME/.altera.quartus/license.dat"; MODE=quartus
        fi
        echo "    mode deviné : $MODE" ;;
    *) echo "mode inconnu : $MODE (quartus|questa|both)" >&2; exit 1 ;;
esac

cp "$LIC" "$DEST"
echo "==> installée : $DEST"

cat <<EOF

Pour activer dans le shell courant :

    source tools/quartus_env.sh

Puis vérifier :

    quartus_sh --version          # Quartus
    bash tb/../tools/host_check.sh
    cd tb && make sim2            # simulation (licence intelqsimstarter)
EOF
