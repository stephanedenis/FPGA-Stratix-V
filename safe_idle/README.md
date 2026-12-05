# safe_idle — bitstream « inerte » pour Storey Peak

> **But : pouvoir laisser une carte Storey Peak dans un slot PCIe du rig sans
> que le POST soit bloqué.** Le FPGA est configuré, mais il ne présente **aucun
> endpoint PCIe** et ne pilote **aucune broche** du connecteur.

## Pourquoi

Constat du 2026-12-01 : 4 Storey Peak dans les 4 slots **PCH x1** du rig
GW-B856D → **pas de démarrage**. Une Storey Peak d'usine expose un endpoint
PCIe Gen3 **x8** (BAR0 de 256 Mo) qui n'est pas prévu pour un slot x1, et le
BIOS de la carte B85 n'a aucune raison de savoir le gérer.

Le bitstream d'usine est dans la flash de configuration : à chaque mise sous
tension, le FPGA se configure en endpoint x8. Programmer `safe_idle` **dans la
flash** rend la carte inoffensive au démarrage, quel que soit le slot.

## Ce que fait le design

| Élément | État |
|---|---|
| Hard IP PCIe | **aucun** (0 HSSI, 0 PLL, 0 BAR, pas d'option ROM) |
| Transceivers | **aucun** — 0/36 PCS et PMA dans le rapport de fit |
| Broches du connecteur PCIe | **non affectées** → entrées tri-state (pull-up faible) |
| DDR3, QSFP, I2C, flash | non instanciés |
| LED0 (`PIN_A11`) | clignote à ~1 Hz (témoin de configuration) |
| LED7 (`PIN_A8`) | allumée fixe = « mode sûr » |
| Horloge | oscillateur local `CLK_125M` (`PIN_M23`), **jamais** le refclk PCIe |

Résultat du fit : **14 ALM / 172 600**, 27 registres, 3 broches, 0 bloc HSSI.

Le `qsf` impose `RESERVE_ALL_UNUSED_PINS = AS INPUT TRI-STATED` : toutes les
broches non utilisées (donc tout le connecteur) restent en entrée tri-state —
aucune sortie n'est pilotée. Sur Stratix V, Quartus normalise la valeur en
« tri-stated **with weak pull-up** » (~25 kΩ) : sans effet sur un bus PCIe
(voies AC-couplées, sidebands tirés côté carte mère). C'est le cœur de la
garantie.

## Compiler

```bash
cd ~/GitHub/FPGA-Stratix-V
source tools/quartus_env.sh
cd safe_idle
quartus_sh --flow compile safe_idle
# → output_files/safe_idle.sof  (~25 Mo, ~1 min 50)

# ou, avec le garde-fou « inerte » + génération du .jic :
bash scripts/build.sh
```

## Programmer en SRAM (volatile, sans risque)

Deux voies, au choix.

**a) OpenOCD seul** (recommandé si Quartus Programmer n'est pas configuré) :

```bash
quartus_cpf -c output_files/safe_idle.sof safe_idle.svf
bash ../tools/jtag_program_svf.sh safe_idle.svf     # ~4 min à 2 MHz
```

**b) Quartus Programmer avec le FT232H** (validé le 2026-12-01) :

```bash
bash ../tools/quartus_pgm_otma.sh -m jtag -o "p;output_files/safe_idle.sof"
```

Le script enchaîne ce que le câble « OTMA FT232H » exige : arrêt de `jtagd`,
initialisation du MPSSE par OpenOCD, puis `quartus_pgm` avec le `libstdc++`
système préchargé (le greffon exige `GLIBCXX_3.4.32`, absent du libstdc++ de
Quartus 21.1).

La configuration SRAM est **volatile** : une coupure d'alimentation remet le
bitstream d'usine. C'est le mode de test, pas le mode « sûr au démarrage ».

## Programmer dans la flash (persistant) — mode « sûr au démarrage »

> ⚠️ Écrire la flash de configuration est **destructif**. Sauvegarder d'abord
> le contenu d'origine (cf. [`../docs/carte-storey-peak.md`](../docs/carte-storey-peak.md) §5).

0. **Charger le *flash loader* (SFL) dans le FPGA** — obligatoire après toute
   coupure d'alimentation (le FPGA boote alors sur `safe_idle`, qui ne contient
   pas le SFL). Sans lui : « Flash Loader IP not loaded on device 1 ».

   ```bash
   SFL=$HOME/intelFPGA/21.1/quartus/common/devinfo/programmer/sfl_enhanced_01_029070dd.sof
   bash ../tools/quartus_pgm_otma.sh -m jtag -o "p;$SFL"     # ~4 min
   ```

   Le SFL reste en SRAM tant que le FPGA n'est pas reconfiguré : les opérations
   flash suivantes peuvent s'enchaîner sans le recharger.

1. **Sauvegarde de la flash** (32 Mo, **~17 min** mesurées) :

   ```bash
   bash ../tools/quartus_pgm_otma.sh -m jtag \
        -o "e;/var/lib/rig/artifacts/storey-peak-factory-<SN>.jic;EPCQ256"
   ```

   L'image se relit avec la même commande et se réécrit avec `-o "p;…"` :
   c'est la procédure de retour usine.

2. **Conversion du .sof en .jic** (image flash, flash loader EPCQ256) :

   ```bash
   quartus_cpf -c -d EPCQ256 -s 5SGSMD5K1F40C1 \
       output_files/safe_idle.sof safe_idle.jic
   ```

3. **Écriture** (32 Mo ; **24 min** mesurées, effacement + programme + CRC) :

   ```bash
   bash ../tools/quartus_pgm_otma.sh -m jtag -o "pv;safe_idle.jic"
   ```

   ✅ **Fait sur la carte du banc le 2026-12-01** : `Erasing` → `Programming` →
   `CRC verification` → `Successfully performed operation(s)`, 0 erreur.
   Sauvegarde préalable : `backups/storey-peak-factory-20261201-1521.jic`
   (⚠️ image d'usine **de cette carte**, différente de l'image publique).

   Après l'écriture, le FPGA tourne encore le *flash loader* chargé en SRAM :
   c'est la **coupure d'alimentation** qui fait booter depuis la flash.
   (`quartus_pgm -i` demande au programmateur de reconfigurer le FPGA depuis la
   flash à la fin — option documentée, non testée ici.)

4. **Vérification à froid** : couper puis remettre l'alimentation (pas un
   simple reboot — la SRAM garderait le bitstream courant). Les LED doivent
   repartir : LED7 fixe, LED0 clignotante. Le FPGA se configure bien depuis la
   flash.

### Retour à l'usine

Après une coupure d'alimentation, recharger d'abord le SFL (étape 0 ci-dessus),
puis réécrire l'image d'origine :

```bash
SFL=$HOME/intelFPGA/21.1/quartus/common/devinfo/programmer/sfl_enhanced_01_029070dd.sof
bash ../tools/quartus_pgm_otma.sh -m jtag -o "p;$SFL"
bash ../tools/quartus_pgm_otma.sh -m jtag -o "pv;backups/storey-peak-factory-<date>.jic"
```

La carte redevient alors l'endpoint PCIe x8 d'usine (utile pour un test dans un
slot PEG de Hauru).

L'image d'usine publique est aussi versionnée hors dépôt :
`~/GitHub/storey-peak/firmware/N25Q256A83E40.bin`
(sha256 `cd5f7f235a4821fd48a5da029291c69df5fe40be0b924f785380ecb278cf8274`).

## Préparer plusieurs cartes

Procédure validée sur **4 cartes** le 2026-12-01 (les quatre flashes sont
écrites et vérifiées par CRC). Carte sur le banc (riser + USB), puis dans
l'ordre :

| Étape | Commande | Durée |
|---|---|---|
| 0. *flash loader* | `-o "p;$SFL"` | ~4 min |
| 1. sauvegarde d'usine | `-o "e;backups/storey-peak-factory-<carte>.jic;EPCQ256"` | ~17 min |
| 2. écriture `safe_idle` | `-o "pv;safe_idle.jic"` | ~24 min |
| 3. vérification | **coupure d'alimentation** → LED7 fixe + LED0 clignote | — |

Les étapes 0 à 2 s'enchaînent sans recharger le SFL (il reste en SRAM tant que
le FPGA n'est pas reconfiguré). Ne jamais lancer deux `quartus_pgm` en
parallèle : le script pose un verrou `flock`, mais un `openocd` manuel peut
aussi entrer en conflit.

Avec plusieurs cartes branchées en même temps, sélectionner le FT232H de la
carte visée par `-c "ftdi_location <bus>-<port>"` (cf.
[`../docs/toolchain.md`](../docs/toolchain.md) §4) ; sinon le programmateur
prend le premier trouvé.

Sur les quatre cartes du 2026-12-01, **trois avaient la même image d'usine**
(sha256 `d309759d…`) et **la quatrième une révision différente**
(`327f099e…`, même structure de flash mais bitstream différent). C'est
exactement pourquoi la sauvegarde doit être faite **carte par carte** : ne
jamais réutiliser l'image d'une autre carte pour un retour usine.

**Résultat côté rig** : la première carte, installée dans un slot et démarrée
par le rig, ne provoque **aucun** device `0x1414` sur le bus et aucune erreur
PCIe dans `dmesg` ; le rig boote en PXE normalement.

## Vérifier que le design tourne

- **LED7 fixe + LED0 qui clignote** → le FPGA est configuré et `safe_idle`
  tourne.
- **Aucune LED** → configuration absente ou échouée (vérifier `CONF_DONE`).
- Côté hôte, après insertion dans un slot : `lspci -Dnn | grep -i 1414` doit
  **ne rien renvoyer**. Le slot est occupé mécaniquement mais muet sur le bus.

## Références

- [`../docs/carte-storey-peak.md`](../docs/carte-storey-peak.md) — matériel, JTAG, flash.
- [`../docs/toolchain.md`](../docs/toolchain.md) §4 — chaîne JTAG Quartus.
- [`../docs/projet-pcie-x1.md`](../docs/projet-pcie-x1.md) — bitstream x1 (chantier distinct).
- [`../docs/inventaire-cartes.md`](../docs/inventaire-cartes.md) — registre des cartes (étiquette, sauvegarde).
- [`equipment-rig/docs/pcie-slots.md`](https://github.com/stephanedenis/equipment-rig/blob/main/docs/pcie-slots.md) — slots du rig, NIC sur `PEG0`.
- [`equipment-rig/docs/bios-rig.md`](https://github.com/stephanedenis/equipment-rig/blob/main/docs/bios-rig.md) — POST bloqué, root ports PCH.
