# Projet PCIe x1 — rendre les Storey Peak utilisables sur les slots PCH

> **Statut : plan de chantier, aucun bitstream x1 n'existe encore.**
> Ce document est la référence de la session de développement. Le projet
> Quartus correspondant vit dans [`pcie_x1/`](../pcie_x1/README.md) et **ne doit
> pas** modifier `qsf/nipada_k1.*` ni `qsf/nipada_k2.*`.

## 1. Objet

Le rig GW-B856D ne possède que **3 slots CPU PEG** (16 lanes partagées) mais
**5 slots PCH x1**. Les 4 cartes Microsoft Storey Peak ont été testées dans les
4 derniers slots (PCH x1) : le rig reste noir. Une Storey Peak d'usine expose
**2 Hard IP PCIe Gen3 x8** ; elle est prévue pour un port x8, pas pour un lien
x1.

Objectif : produire un **bitstream de test x1** qui permet à une Storey Peak
d'être énumérée dans un slot **PCH x1**, puis, si le lien et l'alimentation le
permettent, déployer 4 cartes sur les 5 slots PCH du rig.

**Ce projet est un bring-up de lien PCIe x1, pas encore l'intégration NIPADA.**
Le premier jalon est : `lspci` voit la carte, le lien est x1, le BAR répond.

## 2. Non-objectifs de la première session

- Ne pas intégrer les kernels NIPADA dans le bitstream x1 (phase ultérieure).
- Ne pas chercher les performances x8 (le x1 plafonne autour de **500 Mo/s en Gen2** sur le PCH B85, ~1 Go/s en Gen3).
- Ne pas flasher la flash de configuration avant sauvegarde et validation.
- Ne pas modifier le projet NIPADA existant.
- Ne pas utiliser d'insertion à chaud : la carte mère ne le supporte pas.

## 3. Contexte matériel vérifié

| Élément | Valeur |
|---|---|
| Carte | Microsoft Storey Peak `X930613-001`, Stratix V GS `5SGSKF40I3LNAC` |
| PCIe | connecteur x16, **2 Hard IP Gen3 x8**, un seul endpoint sans bifurcation |
| Mémoire | 4 Go DDR3 ECC |
| Réseau | 2× QSFP+ 40G |
| Alimentation | par le slot x16, pas de connecteur auxiliaire dans le BOM |
| JTAG | FT232H embarqué (USB-B), OpenOCD validé (`0x029070dd`) |
| Flash config | Micron 25Q256A, 256 Mbit |
| Rig | 3 slots CPU PEG + 5 slots PCH x1 ; PCH B85 Gen2 |
| Hot-plug | **non** : `HotPlug-`, `PwrCtrl-`, `MRL-`, pas de `pciehp` |
| Alimentation slots PCH | spec x1 = 25 W ; la carte est alimentée par le slot |

Références : [`carte-storey-peak.md`](carte-storey-peak.md),
[`../device/5SGSKF40I3LNAC.md`](../device/5SGSKF40I3LNAC.md),
[`multicartes.md`](multicartes.md), et le BOM de
[ruurdk/storey-peak](https://github.com/ruurdk/storey-peak).

### 3.1 Pourquoi le x1 n'est pas un strap

La largeur PCIe est un paramètre du **Hard IP dans le bitstream**. Le bitstream
d'usine configure 2 HIP x8. Pour faire du x1 il faut :

1. un design Qsys/Quartus avec **un seul HIP en x1** ;
2. la logique d'endpoint (BAR, PIO/DMA) qui va avec ;
3. une compilation et une programmation (SRAM d'abord, flash ensuite).

Le Hard IP Stratix V est paramétrable en x1/x2/x4/x8, mais il faut vérifier que
le wrapper Microsoft et le ref design acceptent la lane 0 seule. C'est le
premier risque du projet.

## 4. Base de départ : le design de référence

Le socle est le design communautaire
[`pp-sp-reference-design`](https://github.com/j-marjanovic/pp-sp-reference-design),
récupéré par :

```bash
bash tools/fetch_reference_design.sh
```

Fichiers utiles (dans `references/`, non versionné) :

```text
references/pp-sp-reference-design/qsys/system.qsys
references/pp-sp-reference-design/project/otma_bringup.qsf
references/pp-sp-reference-design/project/otma_bringup.qpf
references/pp-sp-reference-design/constraints/timing.sdc
references/pp-sp-reference-design/hdl/otma_bringup.sv
```

Constats dans le Qsys de référence (relevés le 2026-12-01) :

- deux instances `altera_pcie_sv_hip_avmm` : `pcie1` et `pcie2` ;
- `lane_mask_hwtcl = x8` pour les deux ;
- `gen123_lane_rate_mode_hwtcl = Gen2 (5.0 Gbps)` ;
- BAR0 de type PIO (`bar0_type_hwtcl = 2`) ;
- horloges `CLK_PCIE1` (PIN_AF6/AF5) et `CLK_PCIE2` (PIN_AF34/AF35) ;
- device `5SGSMD5K1F40C1` (part commercial le plus proche).

Le projet x1 sera une **copie dérivée** de ce système, pas une modification de
`references/` :

```text
pcie_x1/
  README.md
  pcie_x1.qpf
  pcie_x1.qsf
  pcie_x1.sdc
  system.qsys              # dérivé de references/.../qsys/system.qsys
  scripts/build.sh
  scripts/program-sram.sh
```

## 5. Modifications Qsys attendues

Dans Platform Designer / Qsys, sur la copie `pcie_x1/system.qsys` :

| Paramètre | Référence | Cible x1 |
|---|---|---|
| `pcie1` `lane_mask_hwtcl` | x8 | **x1** |
| `pcie1` `gen123_lane_rate_mode_hwtcl` | Gen2 (5.0 Gbps) | **Gen2** (PCH B85 Gen2) |
| `pcie2` | activé x8 | **désactivé** |
| `pcie1` BAR0 | PIO, type 2 | garder PIO ; taille minimale (64 Kio si possible) |
| `CLK_PCIE1` | PIN_AF6/AF5 | inchangé |
| `CLK_PCIE2` | PIN_AF34/AF35 | inutilisé |
| `pcie1` vendor/device ID | à relever | noter la valeur ; la carte d'usine est `1414:b101` |

Points à vérifier avant compilation :

- [ ] l'IP `altera_pcie_sv_hip_avmm` accepte `lane_mask = x1` dans cette version ;
- [ ] la lane 0 du connecteur correspond bien à la lane 0 du HIP1 ;
- [ ] le BAR0 reste joignable en 32 bits (ou 64 bits + Above 4G) ;
- [ ] le design reste dans le device `5SGSMD5K1F40C1` ;
- [ ] les contraintes `CLK_PCIE1` et `npor` sont conservées ;
- [ ] le projet compile avec Quartus Standard 21.1 (licence jusqu'au 2026-12-24).

Le Nios et le PIO du ref design peuvent rester : ils donnent un BAR0 simple
pour vérifier l'énumération. La DDR3 et les QSFP ne sont pas nécessaires au
premier jalon et peuvent être désactivés si la compilation est trop lourde.

## 6. Prérequis bloquants

### 6.1 Licence Quartus

```bash
source tools/quartus_env.sh
quartus_sh --version
```

La licence d'évaluation actuelle expire le **2026-12-24**. Vérifier
`LM_LICENSE_FILE` / `~/.altera.quartus/license.dat` avant la session. Si elle a
expiré, repasser par `tools/install_license.sh`.

### 6.2 Sauvegarde du firmware d'usine

**À faire avant tout flash de la flash 25Q256A.** Deux voies :

- un design **SFL** (Serial Flash Loader) permettant de lire/écrire la flash par
  JTAG ;
- un programmateur EEPROM externe (SOIC-8/16 selon le boîtier).

Tant que la sauvegarde n'est pas faite et **restaurée au moins une fois**, on
reste en **programmation SRAM volatile** (SVF).

✅ **Outillage validé le 2026-12-01** (voir [`carte-storey-peak.md`](carte-storey-peak.md) §5
et [`toolchain.md`](toolchain.md) §4) : le *Serial Flash Loader* interne de
Quartus fonctionne via le câble FT232H (`sfl_enhanced_01_029070dd.sof`), la
lecture (`-o "e;fichier.jic;EPCQ256"`, 17 min pour 32 Mo) et l'écriture
(`-o "p;fichier.jic"`) sont opérationnelles. Sauvegarde d'usine déjà faite pour
la carte du banc (`backups/storey-peak-factory-20261201-1521.jic`). Le bitstream
x1 pourra donc être rendu persistant par la flash comme prévu en phase 5 —
la sauvegarde de **chaque** carte reste obligatoire avant de l'écrire.

### 6.3 Programmation SRAM et redémarrage à chaud

`quartus_cpf -c design.sof design.svf` puis
`tools/jtag_program_svf.sh design.svf` écrivent dans la **SRAM de
configuration**, volatile. Le bitstream d'usine reste dans la flash.
Options (`-n p`, `--frequency`, `--voltage`) et sélection du FT232H par
`ftdi_location` : [`toolchain.md`](toolchain.md) §4.

Après programmation, il faut **un redémarrage à chaud** (`reboot`), pas une
coupure d'alimentation : la configuration FPGA doit rester alimentée pendant
que le BIOS ré-énumère le lien PCIe. Une coupure efface la SRAM et la carte
disparaît.

```text
programmation SVF → reboot à chaud → BIOS énumère → lspci
```

Une fois le bitstream x1 validé, on pourra le rendre persistant par la flash
(phase 5), après sauvegarde.

### 6.4 Hôte de développement

Deux hôtes possibles :

- **Hauru** : carte dans un slot x16 libre (Slot2_CPU2, x16 Gen3) pour les
  premiers tests ; JTAG FT232H local ; itération rapide.
- **Rig GW-B856D** : carte dans un slot **PCH x1** (les 5 derniers), BIOS
  Above 4G + Primary Display IGFX ; c'est la cible finale.

Pour le rig, le NIC doit être déplacé vers un slot PCH x1 pour libérer PEG0 si
on veut aussi tester en x16. Pour le test x1, on peut au contraire laisser le
NIC sur PEG0 et utiliser un autre slot PCH x1.

## 7. Phases de la session

### Phase 0 — Préparation (½ journée)

- [ ] `bash tools/fetch_reference_design.sh`
- [ ] `source tools/quartus_env.sh` ; vérifier la licence et `quartus_sh --version`
- [ ] vérifier la chaîne JTAG : `bash tools/jtag_scan.sh` → `0x029070dd`
- [ ] identifier la carte de test (spare, pas celle de production)
- [ ] sauvegarder le firmware d'usine (SFL/EEPROM) **ou** décider explicitement
      de rester en SRAM seulement
- [ ] noter le numéro de série de la carte et l'emplacement de test

### Phase 1 — Sanity check du design de référence (½ journée)

- [ ] compiler le design de référence tel quel (x8 Gen2) ;
- [ ] le programmer en SRAM sur une carte dans un slot x16 de Hauru ;
- [ ] rebooter à chaud et vérifier `lspci` (endpoint Microsoft/Altera, lien x8) ;
- [ ] noter le vendor/device ID réel du design de référence.

But : valider Qsys, Quartus, JTAG et le flux SVF **avant** de changer le HIP.

### Phase 2 — Dérivation x1 (1 journée)

- [ ] copier `references/.../qsys/system.qsys` vers `pcie_x1/system.qsys` ;
- [ ] copier `otma_bringup.qpf/.qsf` vers `pcie_x1/pcie_x1.qpf/.qsf`, adapter
      le nom du projet, le TOP et le chemin Qsys ;
- [ ] passer `pcie1.lane_mask_hwtcl` à **x1** ;
- [ ] désactiver `pcie2` ;
- [ ] garder `gen123_lane_rate_mode_hwtcl = Gen2` (PCH x1) ;
- [ ] régénérer Qsys, compiler ;
- [ ] vérifier 0 erreur et le timing ;
- [ ] produire `pcie_x1.sof` et `pcie_x1.svf`.

### Phase 3 — Énumération SRAM x1 (1 journée)

- [ ] programmer le SVF sur une carte dans un slot x16 de Hauru ;
- [ ] **reboot à chaud** ;
- [ ] `lspci -Dnn | grep -i 1414` (ou l'ID du design) ;
- [ ] `sudo lspci -vv -s <bus>:00.0 | grep -E 'LnkCap|LnkSta'` :
      attendu **Gen2 x1** ;
- [ ] vérifier le BAR0 (`Region 0`) et l'absence d'erreur AER fatale ;
- [ ] si le lien ne monte pas : tester Gen1, vérifier lane 0/refclk, then
      PCH slot vs x16 slot.

### Phase 4 — Test dans un slot PCH x1 du rig (1 journée)

- [ ] carte dans un des 5 slots PCH x1, **hors tension** ;
- [ ] BIOS : Above 4G, Primary IGFX, CSM, Option ROM PCIe désactivé si besoin ;
- [ ] programmer le SVF (OpenOCD sur le rig ; le SVF est dans
      `/var/lib/rig/tools/`) ;
- [ ] reboot à chaud ;
- [ ] `lspci` : endpoint x1, BAR assigné ;
- [ ] test PIO : lire/écrire le BAR0 (Nios/PIO du ref design) ;
- [ ] mesurer le lien et la consommation (INA219 de la carte, si accessible).

### Phase 5 — Flash persistant (1 journée, après sauvegarde)

- [ ] créer/valider le design SFL et la sauvegarde de la flash d'usine ;
- [ ] restaurer la sauvegarde sur une carte de test pour prouver le rollback ;
- [ ] écrire le bitstream x1 dans la flash ;
- [ ] démarrer **à froid** (coupure) et vérifier l'énumération x1 ;
- [ ] documenter la procédure de restauration d'usine.

### Phase 6 — Quatre cartes sur le rig (1 journée)

- [ ] 4 cartes x1 dans 4 slots PCH x1, NIC dans le 5ᵉ ;
- [ ] Above 4G, Primary IGFX, PCH root ports activés ;
- [ ] vérifier `lspci` des 4 endpoints et les BAR ;
- [ ] surveiller la puissance/12 V des slots (spec x1 25 W ; la carte est
      alimentée par le slot) ;
- [ ] si instable : alimentation auxiliaire, riser, ou PLX ; ne pas insister.

### Phase 7 — Intégration NIPADA (hors première session)

Le bitstream x1 de bring-up ne contient pas les kernels NIPADA. L'intégration
NIPADA x1 est un chantier séparé :

- réutiliser le design de référence PCIe/DDR3/DMA ;
- intégrer les kernels et le host driver ;
- accepter la bande passante x1 (~**500 Mo/s** en Gen2 sur le PCH B85 ; ~1 Go/s en Gen3 sur PEG0) ;
- ou préférer un riser PLX pour garder x8.

## 8. Critères d'acceptation

### Jalon A — référence x8

- compilation 0 erreur ;
- programmation SVF OK ;
- `lspci` voit l'endpoint après reboot à chaud ;
- lien x8 (référence).

### Jalon B — x1 SRAM

- `pcie1` x1, `pcie2` désactivé ;
- compilation 0 erreur ;
- programmation SVF OK ;
- après reboot à chaud : `lspci` voit l'endpoint, **LnkSta Width x1**,
  Gen2 (ou Gen1 en repli) ;
- BAR0 assigné, pas d'AER fatal ;
- test PIO lecture/écriture OK.

### Jalon C — x1 persistant

- sauvegarde d'usine restaurée sur une carte de test ;
- flash x1 écrite ;
- boot à froid : lien x1 ;
- procédure de retour usine documentée.

### Jalon D — 4 cartes

- 4 endpoints visibles dans les slots PCH x1 ;
- pas de black screen au POST ;
- puissance stable ;
- débit x1 mesuré/documenté.

## 9. Risques et parades

| Risque | Probabilité | Parade |
|---|---|---|
| Le Hard IP/Qsys ne permet pas x1 sur ce wrapper | moyenne | tester `lane_mask` dans Qsys ; sinon IP manuelle ou abandon |
| Qsys 19.1 incompatible avec Quartus 21.1 | moyenne | migrer/regénérer, garder la version de référence |
| Le lien x1 ne monte pas dans un slot PCH | moyenne | tester Gen1, vérifier lane 0/refclk, tester en x16 |
| Mauvaise lane (HIP1 vs HIP2) | moyenne | vérifier le pinout/ref design, essayer l'autre HIP |
| Alimentation insuffisante des slots PCH | forte | mesurer, alimenter les slots, limiter à 1-2 cartes |
| Flash non sauvegardée / brick | faible mais grave | phase 0 SFL/EEPROM, test de restauration |
| Licence Quartus expirée | certaine après 2026-12-24 | renouveler avant la session |
| Bande passante x1 insuffisante pour NIPADA | forte | décider PLX ou x1 accepté |
| 4 cartes instables | forte | tester 1, puis 2, puis 4 ; PLX si besoin |

## 10. Commandes de référence

```bash
cd ~/GitHub/FPGA-Stratix-V
bash tools/fetch_reference_design.sh
source tools/quartus_env.sh
bash tools/jtag_scan.sh

# Compilation du projet x1 (une fois créé)
cd pcie_x1
quartus_sh --flow compile pcie_x1

# SVF et programmation SRAM
quartus_cpf -c output_files/pcie_x1.sof pcie_x1.svf
cd ..
bash tools/jtag_program_svf.sh pcie_x1/pcie_x1.svf

# Après programmation : reboot à chaud, pas de coupure
sudo reboot

# Vérification
lspci -Dnn | grep -i 1414
sudo lspci -vv -s <bus>:00.0 | grep -E 'LnkCap|LnkSta|Region'
```

Sur le rig, OpenOCD est présent dans l'image ; copier le SVF dans
`/var/lib/rig/tools/` et exécuter les mêmes commandes OpenOCD que
`tools/jtag_program_svf.sh` (FT232H sur le bracket de la carte).

## 11. Journal de session

Créer `docs/journal-pcie-x1.md` au début de la session et y consigner, à chaque
manipulation :

- date, carte (numéro de série), slot, hôte ;
- version du design (commit/build) ;
- commande de compilation et résultat ;
- programmation SRAM/flash et redémarrage ;
- sortie `lspci`/`LnkSta`/BAR ;
- mesures de puissance et température ;
- échecs et retour arrière.

Le journal est la preuve du bring-up ; il doit être versionné.

## 12. Références

- [`carte-storey-peak.md`](carte-storey-peak.md) — matériel, PCIe, JTAG, bifurcation.
- [`../device/5SGSKF40I3LNAC.md`](../device/5SGSKF40I3LNAC.md) — device et bringup.
- [`multicartes.md`](multicartes.md) — slots, PLX, bande passante.
- [`toolchain.md`](toolchain.md) — Quartus, licence, JTAG.
- [`journal-bringup.md`](journal-bringup.md) — constats du 2026-09-25.
- [pp-sp-reference-design](https://github.com/j-marjanovic/pp-sp-reference-design) — Qsys et contraintes.
- [ruurdk/storey-peak](https://github.com/ruurdk/storey-peak) — BOM, ressources, bifurcation.
- [`equipment-rig/docs/stratix-pcie.md`](https://github.com/stephanedenis/equipment-rig/blob/main/docs/stratix-pcie.md) — BIOS et test sur le rig.
- [`equipment-rig/docs/pcie-slots.md`](https://github.com/stephanedenis/equipment-rig/blob/main/docs/pcie-slots.md) — slots et largeur négociée.
- [`equipment-rig/docs/bios-rig.md`](https://github.com/stephanedenis/equipment-rig/blob/main/docs/bios-rig.md) — root ports PCH et bifurcation.
