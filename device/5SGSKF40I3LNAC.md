## Device — Stratix V GS `5SGSKF40I3LNAC` (Microsoft Storey Peak)

> Fiche **corrigée** le 2026-09-25. La version précédente contenait des chiffres faux
> (622 000 ALM, 2 567 M20K, 66 transceivers, Quartus Pro) : voir l'historique git.
> Référence complète de la carte : [`docs/carte-storey-peak.md`](../docs/carte-storey-peak.md).

### Identification

| Champ | Valeur |
|-------|--------|
| Famille | Stratix V GS (**D5**) |
| Référence carte | `5SGSKF40I3LNAC` — **pièce custom Microsoft**, absente de la base Quartus |
| Device à mettre dans le QSF | **`5SGSMD5K1F40C1`** (part commercial équivalent, utilisé par le ref design) |
| PCI ID | `1414:b100` / `1414:b101` (firmware d'usine Microsoft) |
| PCIe | **2 Hard IP Gen3 x8** (pièce custom) ; un seul visible sans bifurcation BIOS |

### Ressources (Stratix V GS D5) — valeurs vérifiées

| Ressource | Quantité |
|-----------|---------|
| ALM | **172 600** (≈ 457 000 LE) |
| Mémoire M20K | **1 963 blocs** = 39,9 Mb ≈ **4,9 Mo** |
| Transceivers | 60 : 30 ≤ 12,5 Gbps + 30 ≤ 6,5536 Gbps |
| DDR3 | 4 Go, 72 bits ECC, 1600 MT/s → **9,7 Go/s lecture**, 7,8 Go/s écriture (mesuré) |
| Réseau | 2 × QSFP+ 40GbE (4 × 10,3125 Gbps par port) |

### Outils requis (état réel sur `Hauru`)

| Outil | Version | Chemin | État |
|-------|---------|--------|------|
| **Quartus Prime Standard** | **21.1.1.850** | `~/intelFPGA/21.1/quartus/bin/` | ✅ seule édition avec la famille `stratixv` — **nécessite les libs de compat + une licence** |
| Questa FSE | 2025.3 | `~/altera_pro/26.1/questa_fse/bin/` | ✅ simulation |
| cocotb | 2.0.1 | `pip install cocotb --break-system-packages` | ✅ |

❌ **À ne pas utiliser** : `~/altera_pro/26.1` (Pro), `~/intelFPGA_std/23.1` (**Lite**),
`~/intelFPGA/18.1` (famille non installée) — aucun ne compile pour Stratix V.

```bash
source tools/quartus_env.sh     # PATH + LD_LIBRARY_PATH + licence
```

### Setup PATH (`~/.bashrc`)

```bash
export QUARTUS_ROOTDIR=$HOME/intelFPGA/21.1/quartus
export PATH=$QUARTUS_ROOTDIR/bin:$HOME/altera_pro/26.1/questa_fse/bin:$PATH
```

### JTAG — ⚠️ pas de USB-Blaster — ✅ validé le 2026-09-25

La carte expose un **FTDI FT232H** (`0403:6014`, USB-B). La chaîne est validée :

```
$ bash tools/jtag_scan.sh
Info : JTAG tap: auto0.tap tap/device found: 0x029070dd (mfg: 0x06e (Altera), part: 0x2907)
```

- **Sans root** : OpenOCD 0.12 détache lui-même `ftdi_sio` — pas de `modprobe -r`.
- Programmation : `quartus_cpf -c design.sof design.svf` puis
  `bash tools/jtag_program_svf.sh design.svf` (écrit en SRAM, le bitstream d'usine reste
  intact dans la flash).
- Détails et pièges : `docs/toolchain.md` §4.

### Notes spécifiques Storey Peak

- **2ᵉ PCIe HIP** : `LD_PRELOAD=sv_second_pcie_hip.so` (hack `ddb_dev`) — **inutile** si un
  seul endpoint x8 suffit.
- **Factory bitstream** : sauvegarder AVANT tout via JTAG (SFL/Active Serial) + EEPROM.
- **Bifurcation** : absente du BIOS T3600 ; à re-tester sur le T7910 (Slot1_CPU2/Slot2_CPU2
  sont des ×16 Gen3).
- **Multi-cartes** : **Slot2_CPU2 est libre** → 2ᵉ carte possible directement ; au-delà,
  riser PLX PEX8747 (~30 €) ou cartes déportées via QSFP+. Voir `docs/multicartes.md`.
- **Refroidissement actif obligatoire** (carte serveur, 111 × 168 mm).

### Plan de bringup physique

```
Étape 0 — Hôte (✅ 2026-09-25)
  ✅ Carte détectée : a1:00.0, Gen3 x8, NUMA 1, firmware d'usine
  ✅ Quartus 21.1 Standard rendu exécutable (libs de compat)
  ✅ JTAG : IDCODE 0x029070dd (OpenOCD + FT232H, sans root)
  ✅ Licence d'évaluation Quartus obtenue (NIC 64006A551B60, valide → 2026-12-24)
  ⬜ Licence SW-QUESTA (Questa Starter) pour la simulation

Étape 1 — Premier design sur la carte (en cours)
  ✅ Compilation complète nipada_k1 : 0 erreur, 251 ALM, 13 DSP, .sof produit
  ⚠ Timing : setup slack −2,762 ns → fmax ≈ 129 MHz au lieu de 200 MHz (à retravailler)
  ⬜ Programmation en SVF (SRAM, réversible) + "Hello LED"
  ⬜ Sauvegarde de la flash de configuration d'usine (SFL ou programmateur EEPROM)
     — non bloquant tant qu'on reste en SRAM

Étape 2 — Chaîne complète sur 1 carte
  Récupérer le ref design (tools/fetch_reference_design.sh)
  DDR3 UniPHY : attendu ~9,7 Go/s
  DMA : attendu ~6,5 Go/s (pp_sp-linux-driver)

Étape 3 — Kernels NIPADA
  Kernel 1 : batch V14 L2 distance (timing à corriger : 129 → 200 MHz)
  Kernel 2 : Bellman-Ford graphe complet v35 (1753 nœuds, ~20 000 arêtes)

Étape 4 — 2ᵉ carte (Slot2_CPU2)
  Distribution de charge locale, puis test de lien QSFP+ entre les deux cartes
```
