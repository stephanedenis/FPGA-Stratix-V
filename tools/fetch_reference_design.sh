#!/usr/bin/env bash
# =============================================================================
# fetch_reference_design.sh — récupère les designs communautaires de référence
#                             pour la carte Storey Peak dans references/
#
# Rien n'est versionné (references/ est dans .gitignore) : ce script permet de
# retrouver l'état exact des dépôts tiers sans les copier dans ce repo.
#
# Usage :  bash tools/fetch_reference_design.sh [--update]
# =============================================================================
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEST="$ROOT/references"
mkdir -p "$DEST"

repos=(
  "https://github.com/j-marjanovic/pp-sp-reference-design.git"
  "https://github.com/j-marjanovic/pp-sp-linux-driver.git"
  "https://github.com/ruurdk/storey-peak.git"
)

for url in "${repos[@]}"; do
    name="$(basename "$url" .git)"
    if [ -d "$DEST/$name/.git" ]; then
        if [ "${1:-}" = "--update" ]; then
            echo "==> mise à jour $name"
            git -C "$DEST/$name" pull --ff-only
        else
            echo "==> $name déjà présent (utiliser --update pour rafraîchir)"
        fi
    else
        echo "==> clonage $name"
        # --depth 1 : le ref design contient un .stp de 22 Mo
        git clone --depth 1 "$url" "$DEST/$name"
    fi
done

cat <<'EOF'

Récupéré dans references/. Points d'entrée utiles :

  pp-sp-reference-design/project/otma_bringup.qsf   pins + device (5SGSMD5K1F40C1)
  pp-sp-reference-design/constraints/timing.sdc    horloges (dont CLK_QSFP_OSC 644,53 MHz)
  pp-sp-reference-design/software/otma_bringup/src/IDT8NxQ001.c   horloges I2C
  pp-sp-reference-design/signal_tap/forty_gig.stp  sondes de la chaîne 40G
  pp-sp-linux-driver/                              driver DMA Linux + TUI
EOF
