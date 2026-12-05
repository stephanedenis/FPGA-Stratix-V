# pcie_x1 — bring-up PCIe x1 des cartes Storey Peak

> **Statut : squelette de projet. Aucun bitstream x1 n'est encore produit.**
> Le plan complet est dans [`../docs/projet-pcie-x1.md`](../docs/projet-pcie-x1.md).

## But

Produire un bitstream de test qui expose **un endpoint PCIe Gen2 x1** sur une
carte Microsoft Storey Peak, afin de l'utiliser dans un slot **PCH x1** du rig
GW-B856D. Le bitstream de production x8 et les kernels NIPADA ne sont pas
modifiés.

## Règles du projet

- **Projet Quartus séparé** : ne pas toucher à `qsf/nipada_k1.*` ni
  `qsf/nipada_k2.*`.
- **Pas de flash** avant sauvegarde du firmware d'usine et test de restauration.
- **Pas d'insertion à chaud** : le rig ne supporte pas le hot-plug PCIe.
- **SRAM d'abord** : programmer le SVF, puis `reboot` à chaud ; une coupure
  d'alimentation efface la configuration FPGA volatile.
- **Documenter chaque essai** dans `../docs/journal-pcie-x1.md`.

## Base de départ

```bash
cd ~/GitHub/FPGA-Stratix-V
bash tools/fetch_reference_design.sh
source tools/quartus_env.sh
```

Le design de référence est dans `references/pp-sp-reference-design/` (non
versionné). Le Qsys contient deux HIP `altera_pcie_sv_hip_avmm` en x8 Gen2 ;
la cible est `pcie1` en **x1 Gen2**, `pcie2` désactivé.

## Fichiers à créer

```text
pcie_x1/
  README.md            # ce fichier
  pcie_x1.qpf          # projet Quartus
  pcie_x1.qsf          # device 5SGSMD5K1F40C1 + pins du ref design
  pcie_x1.sdc          # horloges/contraintes
  system.qsys          # dérivé de references/.../qsys/system.qsys
  scripts/build.sh     # qsys-generate + quartus_sh
  scripts/program-sram.sh
  config/              # (si besoin) paramètres du HIP, IDs, BAR
```

Les sorties Quartus (`db/`, `incremental_db/`, `output_files/`, `*.sof`,
`*.svf`) sont ignorées par le `.gitignore` global.

## Premiers jalons

1. **Référence x8** : compiler `references/pp-sp-reference-design` tel quel,
   programmer en SRAM, vérifier `lspci` après reboot à chaud.
2. **x1** : dupliquer le Qsys, passer `lane_mask_hwtcl` à `x1`, désactiver
   `pcie2`, compiler, programmer en SRAM.
3. **Énumération** : `lspci` + `LnkSta` x1, BAR0, test PIO.
4. **Rig PCH x1** : même test dans un des 5 slots PCH, BIOS Above 4G +
   Primary Display IGFX.
5. **Flash** : seulement après sauvegarde d'usine et test de restauration.
6. **4 cartes** : si le lien x1 et l'alimentation des slots le permettent.

## Commandes

```bash
source ~/GitHub/FPGA-Stratix-V/tools/quartus_env.sh

cd ~/GitHub/FPGA-Stratix-V/pcie_x1
quartus_sh --flow compile pcie_x1

quartus_cpf -c output_files/pcie_x1.sof pcie_x1.svf
cd ..
bash tools/jtag_program_svf.sh pcie_x1/pcie_x1.svf

# Redémarrage à chaud obligatoire après la programmation SRAM
sudo reboot

lspci -Dnn | grep -i 1414
sudo lspci -vv -s <bus>:00.0 | grep -E 'LnkCap|LnkSta|Region'
```

## Matériel de test

| Hôte | Slot | Usage |
|---|---|---|
| Hauru | Slot2_CPU2 x16 Gen3 (libre) | itération rapide x8/x1 |
| Rig GW-B856D | un des 5 slots PCH x1 | cible finale |
| Rig GW-B856D | PEG0 x16 (NIC déplacé) | si test x16 nécessaire |

La carte Storey Peak est **alimentée par le slot** ; un slot x1 est spécifié
25 W. Pour 4 cartes, vérifier le 12 V/Molex des slots et la puissance de la
PSU avant de conclure.

## Références

- [`../docs/projet-pcie-x1.md`](../docs/projet-pcie-x1.md) — plan complet, phases,
  risques, critères d'acceptation.
- [`../docs/carte-storey-peak.md`](../docs/carte-storey-peak.md) — matériel.
- [`../docs/toolchain.md`](../docs/toolchain.md) — Quartus/JTAG/licence.
- [`../docs/journal-bringup.md`](../docs/journal-bringup.md) — constats.
- [`equipment-rig/docs/pcie-slots.md`](https://github.com/stephanedenis/equipment-rig/blob/main/docs/pcie-slots.md) — slots et largeur négociée.
- [`equipment-rig/docs/bios-rig.md`](https://github.com/stephanedenis/equipment-rig/blob/main/docs/bios-rig.md) — root ports PCH, bifurcation.
- [`equipment-rig/docs/stratix-pcie.md`](https://github.com/stephanedenis/equipment-rig/blob/main/docs/stratix-pcie.md) — diagnostic « écran noir ».
- [`bios-menu-capture`](https://github.com/stephanedenis/bios-menu-capture) — capture des menus BIOS.
