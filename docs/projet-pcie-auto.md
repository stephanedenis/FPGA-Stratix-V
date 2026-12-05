# PCIe multi-largeur : x8 → x4/x2/x1, x8x8, et le repli « inerte »

> **Décision du 2026-12-02.** La carte n'a pas besoin d'un bitstream par largeur : le
> **LTSSM** du Hard IP négocie la largeur à l'entraînement. Le design de référence
> (2 Hard IP x8, 40G QSFP, DDR3) sert de base ; le **x1 forcé** (`pcie_x1/`) devient le
> repli si un BIOS refuse le x8 dans un slot x1.

## 1. Ce que la carte et le slot négocient

| Niveau | Qui décide | Ce qu'on obtient |
|---|---|---|
| **Largeur du lien** | le **LTSSM** (PCIe) : le max du design × le max du slot | **x8** en PEG x16, **x4/x2/x1** selon le slot/le riser, **down** si aucune voie |
| **x8x8** | la **plateforme** (BIOS/plan de voies) + les **2 Hard IP** | 2 liens x8 **seulement** si le x16 est bifurqué ; sinon le 2ᵉ HIP reste down |
| **Rien** | le **design** (lien down propre) | HIP en reset, aucun BAR prêt, le BIOS ignore le device → **le POST passe** |

**Conséquence** : un design **x8** (les 8 voies, `lane_mask = 0xFF`) est le bon
bitstream par défaut — il forme x8 en J6B2, x1 dans un slot PCH x1, et reste inerte
sur un riser sans voie. Le `pcie_x1` (lane_mask x1) n'est utile que si le BIOS/le POST
refuse un endpoint x8 en slot x1.

## 2. Le design

- **Base** : `references/pp-sp-reference-design` (les 2 HIP `altera_pcie_sv_hip_avmm`,
  le Nios/PIO, la DDR3, le 40G).
- **`pcie1`** : `lane_mask = x8`, `gen123_lane_rate_mode = Gen2` (le B85 est Gen2),
  **BAR0 PIO petit** (64 Kio si possible) pour ne pas gonfler le MMIO du BIOS.
- **`pcie2`** : laissé **optionnel** — présent si le x8x8 est disponible, sinon son
  lien down ne doit **pas** bloquer le reset du `pcie1` (vérifier le
  `altera_reset_controller` : les deux `npor`/les deux `pcie_rst` sont-ils indépendants ?).
- **Repli inerte** : si `pcie1` ne forme pas de lien, garder le design en reset,
  **ne pas publier de BAR**, LED/status via le JTAG (le `safe_idle` reste le
  bitstream de parking pour les slots x1 tant que le BIOS ne les active pas).

## 3. Les tests, dans l'ordre

1. **J6B2 (PEG x16, la NIC déplacée)** : design x8 → `lspci -vv` doit montrer
   `LnkSta: Width x8` ; le `pcie2` down est attendu (pas de bifurcation).
2. **Slot PCH x1** (root ports activés au BIOS) : le même design → `Width x1` ;
   vérifier que le BAR0 petit passe le POST.
3. **Riser x1** : le même design → `Width x1` ; si le riser n'a pas de voie, le lien
   est **down** et le device **absent** — le POST doit passer.
4. **x8x8** : seulement si `lspci -t` montre 2 bus distincts après bifurcation.

## 4. Fichiers et conventions

- **Réutilisable FPGA** : ce document, `pcie_x1/` (le repli forcé), `tools/build_x8.sh`
  (Qsys + compile + SVF), `tools/jtag_*.sh`.
- **Réutilisable rig** : [`scripts/slots_pcie.sh`](https://github.com/stephanedenis/equipment-rig/blob/main/scripts/slots_pcie.sh)
  (l'inventaire DMI/LnkCap/LnkSta) et [`docs/pcie-slots.md`](https://github.com/stephanedenis/equipment-rig/blob/main/docs/pcie-slots.md).
- **Scratch** : `work/` (logs, bitstreams intermédiaires), non versionné.

## Voir aussi

- [`leds-lien.md`](leds-lien.md) — les 8 LEDs vertes indiquent la largeur négociée.
- [`inventaire-cartes.md`](inventaire-cartes.md) — quel bitstream/carte est concerné.
- [`equipment-rig/docs/bios-rig.md`](https://github.com/stephanedenis/equipment-rig/blob/main/docs/bios-rig.md) — root ports PCH, bifurcation.
- [`equipment-rig/docs/stratix-pcie.md`](https://github.com/stephanedenis/equipment-rig/blob/main/docs/stratix-pcie.md) — diagnostic sur le rig.
