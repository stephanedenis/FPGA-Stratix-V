# Inventaire des cartes Storey Peak

> Les quatre cartes sont **identiques du point de vue logiciel**. Ce registre
> est la seule façon fiable de savoir laquelle est laquelle : il s'appuie sur
> une **étiquette physique**, à poser sur le support métallique de chaque carte.

## Cartes

| Carte | Étiquette | Sauvegarde d'usine | Flash `safe_idle` | Emplacement |
|---|---|---|---|---|
| 1 | `SP-1` | `backups/storey-peak-factory-20261201-1521.jic` | 2026-12-01 15:45 | **rig**, slot à noter |
| 2 | `SP-2` | `backups/storey-peak-factory-carte2-20261201-1826.jic` | 2026-12-01 19:11 | banc Hauru |
| 3 | `SP-3` | `backups/storey-peak-factory-carte3-20261201-1956.jic` | 2026-12-01 20:41 | banc Hauru |
| 4 | `SP-4` | `backups/storey-peak-factory-carte4-20261201-2224.jic` | 2026-12-01 23:09 | banc Hauru |

Les sauvegardes d'usine des cartes 1, 2 et 3 sont **identiques** (sha256
`d309759d9acecf8a91ff49bcf4e5a04605aa42d196968b58422fd04a0b3cca9d`).
**La carte 4 est différente** : sha256
`327f099e207399ff1299d6e88a64abd41a2482a8dc175d8716f9c24b6b3b7bd5` — même
structure de flash (mêmes zones effacées), bitstream différent : autre révision
d'usine. C'est la preuve qu'il faut sauvegarder **chaque** carte et ne jamais
restaurer une image provenant d'une autre.

## Pourquoi on ne peut pas les distinguer par logiciel

| Indice | Constat |
|---|---|
| IDCODE JTAG | `0x029070dd` pour toutes (même part, même révision) |
| USB / FT232H | descripteurs d'usine, **`iSerial = 0`** — aucun numéro de série |
| Flash de configuration | images identiques entre cartes |
| PCIe | même vendor/device `1414:b101`, pas de serial |
| USERCODE du FPGA | lisible par JTAG (`irscan 0x007` + `drscan 32`, 2 s) mais **laissé à `0xFFFFFFFF`** par tous les bitstreams du dépôt |

## Pistes pour un identifiant logiciel

| Piste | État |
|---|---|
| **Étiquette physique** | ✅ retenue : immédiate, zéro risque |
| **USERCODE distinct par carte** | lecture validée ; **écriture non exposée** par Quartus 21.1 : l'assignation QSF `USERCODE` est refusée, et `quartus_cpf -o jtag_usercode=…` produit un `.jic` **identique au bit près**. Il faudrait patcher le `.rbf` (fragile) ou passer par l'IHM. |
| **Chip ID silicium** (`altchipid`, unique par die) | l'IP existe et le testbench Altera la documente, mais **aucune instruction JTAG connue** sur Stratix V : il faut un design qui lit l'ID et l'expose (LED, UART, ou registre VJTAG) — chantier d'une demi-journée. Avantage : **un seul bitstream pour toutes les cartes**, l'identité vient du silicium. |
| **EEPROM de carte U16** (I2C `0x51`, 128 kbit) | peut contenir un numéro de série d'usine, mais accessible seulement via un design FPGA (Nios + I2C) — même chantier. |
| **Numéro de série USB du FT232H** | impossible : pas d'EEPROM FTDI (descripteurs par défaut). |

## Vérifier une carte sur le banc

```bash
bash tools/jtag_read_id.sh      # IDCODE + USERCODE, en 2 s
bash tools/jtag_scan.sh         # présence de la chaîne JTAG
```

Pour identifier *quel bitstream* tourne, le USERCODE serait l'outil idéal — il
suffirait de le graver différemment par carte. En attendant, c'est la flash de
configuration qui porte l'identité : `backups/*.jic` + étiquette.

## Voir aussi

- [`../safe_idle/README.md`](../safe_idle/README.md) — écriture flash, sauvegarde d'usine, retour usine.
- [`equipment-rig/docs/pcie-slots.md`](https://github.com/stephanedenis/equipment-rig/blob/main/docs/pcie-slots.md) — slots du rig et largeur négociée.
- [`equipment-rig/docs/bios-rig.md`](https://github.com/stephanedenis/equipment-rig/blob/main/docs/bios-rig.md) — réglages BIOS pour voir les cartes.
- [`carte-storey-peak.md`](carte-storey-peak.md) — matériel et JTAG.
