#!/usr/bin/env bash
# =============================================================================
# quartus_pgm_otma.sh — quartus_pgm avec le câble JTAG embarqué (FT232H)
#
# Le câble « OTMA FT232H » n'est visible par Quartus que si :
#   1. le démon jtagd est arrêté (il garde le FT232H ouvert) ;
#   2. OpenOCD a initialisé le MPSSE du FT232H juste avant ;
#   3. le greffon libjtag_hw_otma.so est chargé avec un libstdc++ récent
#      (il exige GLIBCXX_3.4.32, absent du libstdc++ livré avec Quartus 21.1).
#
# Ce script enchaîne les trois et passe les arguments à quartus_pgm.
#
# Usage :
#   bash tools/quartus_pgm_otma.sh -l
#   bash tools/quartus_pgm_otma.sh -m jtag -o "p;output_files/safe_idle.sof"
#   bash tools/quartus_pgm_otma.sh -m jtag -o "e;/tmp/factory.jic;EPCQ256"
# =============================================================================
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/dev/null
source "$HERE/quartus_env.sh" >/dev/null 2>&1 || true

# libstdc++ système (≥ GLIBCXX_3.4.32) : indispensable au greffon otma.
SYS_CXX="${SYS_CXX:-/usr/lib64/libstdc++.so.6}"
if [ ! -e "$SYS_CXX" ]; then
    echo "⚠  $SYS_CXX introuvable : le greffon otma ne pourra pas être chargé." >&2
fi

# 0. Un seul utilisateur du câble à la fois : deux quartus_pgm concurrents
#    (ou un OpenOCD concurrent) tuent le jtagd de l'autre et laissent le
#    processus bloqué sur un socket mort.
LOCK="${TMPDIR:-/tmp}/quartus_pgm_otma.lock"
exec 9>"$LOCK"
if ! flock -w 3600 9; then
    echo "⚠  Une autre opération JTAG/Flash est déjà en cours (verrou $LOCK)." >&2
    exit 1
fi

# 1. Libérer le FT232H
pkill -x jtagd 2>/dev/null || true
sleep 1

# 2. Initialiser le MPSSE (OpenOCD détache ftdi_sio et règle l'interface)
if ! bash "$HERE/jtag_scan.sh" 2>&1 | grep -q "device found"; then
    echo "⚠  OpenOCD n'a pas trouvé la chaîne JTAG — vérifier l'alimentation et le câble USB." >&2
fi

# 3. Programmer
export LD_PRELOAD="$SYS_CXX${LD_PRELOAD:+:$LD_PRELOAD}"

# « -l » (liste des câbles) est incompatible avec -c : ne pas l'ajouter.
for a in "$@"; do
    case "$a" in
        -l|--list) exec quartus_pgm "$@" ;;
    esac
done

exec quartus_pgm -c "OTMA FT232H" "$@"
