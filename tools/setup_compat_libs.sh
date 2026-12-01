#!/usr/bin/env bash
# =============================================================================
# setup_compat_libs.sh — rend Quartus 21.1 Standard exécutable sur openSUSE
#                        Tumbleweed, SANS sudo et SANS modifier le système.
#
# Contexte : Tumbleweed (glibc/glib récents) ne fournit plus
#   - libnsl.so.1        (retiré de la glibc moderne)
#   - libgthread-2.0.so.0 (retiré de glib 2.8x)
# or Quartus Prime Standard 21.1 est bâti pour RHEL/CentOS.
# On extrait ces deux .so depuis openSUSE Leap 15.6 dans ~/fpga-compat et on
# les ajoute via LD_LIBRARY_PATH (voir tools/quartus_env.sh).
#
# Usage :  bash tools/setup_compat_libs.sh
# =============================================================================
set -euo pipefail

DEST="${FPGA_COMPAT_DIR:-$HOME/fpga-compat}"
BASE="https://download.opensuse.org/distribution/leap/15.6/repo/oss/x86_64"

mkdir -p "$DEST"
cd "$DEST"

# Paquet -> nom de fichier .so attendu
fetch_rpm() {
    local pattern="$1" fallback="$2" rpm
    # essaie d'abord le nom figé, sinon scrape l'index du dépôt
    rpm="$fallback"
    if ! curl -sfSLo "$rpm" "$BASE/$rpm"; then
        echo "  nom figé indisponible, recherche dans l'index du dépôt..."
        rpm=$(curl -sSL "$BASE/" | grep -oE "$pattern" | sort -u | tail -1)
        [ -n "$rpm" ] || { echo "ERREUR: paquet introuvable ($pattern)"; return 1; }
        curl -sSLo "$rpm" "$BASE/$rpm"
    fi
    echo "  extrait : $rpm"
    rpm2cpio "$rpm" | cpio -idm --quiet
}

echo "==> Bibliothèques de compatibilité Quartus dans $DEST"
fetch_rpm 'libnsl1-[0-9][^"]*\.x86_64\.rpm'            'libnsl1-2.38-150600.12.1.x86_64.rpm'
fetch_rpm 'libgthread-2_0-0-[0-9][^"]*\.x86_64\.rpm'   'libgthread-2_0-0-2.78.3-150600.2.2.x86_64.rpm'

# libudev.so.0 : Quartus 21.1 est bâti pour l'ancienne API udev, Tumbleweed ne
# fournit que libudev.so.1. Sans ce lien, `jtagd` ne fait aucune détection USB
# (« No USB device change detection ») et aucun câble JTAG n'est énuméré.
# Découvert le 2026-12-01 en réparant le câble OTMA FT232H.
for cand in /lib64/libudev.so.1 /usr/lib64/libudev.so.1; do
    if [ -e "$cand" ]; then
        ln -sf "$cand" "$DEST/lib64/libudev.so.0"
        echo "  lien : $DEST/lib64/libudev.so.0 → $cand"
        break
    fi
done

echo
echo "==> Vérification"
for so in lib64/libnsl.so.1 usr/lib64/libgthread-2.0.so.0 lib64/libudev.so.0; do
    if [ -e "$DEST/$so" ]; then
        echo "  OK   $so"
    else
        echo "  MANQUANT $so" && exit 1
    fi
done
echo
echo "Terminé. Chargez l'environnement avec :  source tools/quartus_env.sh"
