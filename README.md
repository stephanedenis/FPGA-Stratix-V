# FPGA-Stratix-V

Kernels RTL NIPADA pour la carte **Microsoft Storey Peak** (Stratix V GS `5SGSKF40I3LNAC`).

Ce repo est la couche hardware du projet [Panini-Research](https://github.com/stephanedenis/Panini-Research). Il contient le code RTL, les testbenches, les fichiers de projet Quartus, et depuis le 2026-09-25 la **base de connaissances et l'outillage de la carte**.

---

## Structure

```
rtl/
  v14_l2_distance.sv        Kernel 1 — Distance L2 V14 (Q0.16, 14 DSP, 2 cycles)
  v14_graph_dijkstra.sv     Kernel 2 — Bellman-Ford graphe §334 (Q4.12, FSM COO)

tb/
  Makefile                  Flow Questa FSE + cocotb 2.0 (qisqrun)
  tb_v14_l2_distance.py     Testbench K1 — 16836 paires oracle §334
  tb_v14_graph_dijkstra.py  Testbench K2 — 10 sources, oracle Dijkstra Python

qsf/
  nipada_k1.qsf.template    Projet Quartus K1
  nipada_k2.qsf.template    Projet Quartus K2
  nipada_k1.sdc             Contraintes timing 200 MHz
  nipada_k2.sdc             Contraintes timing 200 MHz

pcie_x1/                    Chantier séparé : endpoint PCIe x1 (plan + squelette)
  README.md                 Point d'entrée, règles et premiers jalons

safe_idle/                 Bitstream « inerte » : la carte ne bloque plus le POST du rig
  README.md                 But, build, programmation SRAM/flash, retour usine
  safe_idle.sv              Aucun PCIe, aucune E/S vers le slot, 2 LED témoins

device/
  5SGSKF40I3LNAC.md         Fiche device corrigée + plan de bringup

docs/
  carte-storey-peak.md      Référence matérielle vérifiée (specs, horloges, PCIe, JTAG)
  toolchain.md              Quartus : éditions, libs de compat, licence, JTAG
  multicartes.md            Mise à l'échelle : 1→2→4 cartes, ring 40G, NUMA
  projet-pcie-x1.md         Chantier PCIe x1 : plan, phases, critères, risques
  journal-pcie-x1.md        Journal des sessions du chantier x1
  inventaire-cartes.md      Registre des cartes (étiquettes, sauvegardes, emplacements)
  bellman_ford_rtl.md       Architecture RTL du Kernel 2
  journal-bringup.md        Journal daté des constats matériels (2026-09-25)

tools/
  host_check.sh             Diagnostic hôte + carte (PCIe, slots, NVLink, USB, outils)
  jtag_scan.sh              Scan chaîne JTAG (OpenOCD + FT232H, sans root)
  jtag_read_id.sh           Lit IDCODE + USERCODE du FPGA (2 s)
  jtag_program_svf.sh       Programmation FPGA via SVF (sans driver Quartus)
  quartus_pgm_otma.sh       Programmation via Quartus Programmer + câble FT232H (flash incluse)
  quartus_env.sh            Environnement Quartus 21.1 (à sourcer)
  setup_compat_libs.sh      Rend Quartus exécutable sur Tumbleweed (sans sudo)
  fetch_reference_design.sh Récupère les designs communautaires dans references/
```

---

## Prérequis

| Outil | Version | Notes |
|-------|---------|-------|
| **Quartus Prime Standard** | **21.1.1** | `~/intelFPGA/21.1/quartus/bin/` — **seule édition supportant Stratix V**. Installation vérifiée complète : `docs/toolchain.md` §7 |
| Bibliothèques de compat | — | `bash tools/setup_compat_libs.sh` (obligatoire sur Tumbleweed) |
| Licence Quartus | — | fichier `.dat` lié au NIC de la machine → `docs/toolchain.md` §3 |
| Questa FSE | 2025.3 | `~/altera_pro/26.1/questa_fse/bin/` |
| cocotb | 2.0.1 | `pip install --user --break-system-packages cocotb==2.0.1 pytest` (PEP 668 ; va dans `~/.local`, déjà dans le PATH) |
| Python | 3.13.15 | Testbenches + oracle (`numpy` 2.5.3, `scipy` 1.18.1 présents) |

> 🔎 **État vérifié le 2026-09-25** : `bash tools/host_check.sh` — Quartus 21.1 complet
> (famille `stratixv`, 1 344 parts dont 42 en D5), JTAG OK, cocotb réinstallé.
> Seul manque : **la licence Quartus**.

> ⚠️ **Quartus Prime *Pro* 26.1 ne compile pas pour Stratix V** (ni l'édition *Lite* 23.1
> installée sous `intelFPGA_std/`). Utiliser **Standard 21.1** :
> ```bash
> source tools/quartus_env.sh
> quartus_sh --version     # → 21.1.1 Build 850 Standard Edition
> ```

---

## Carte — état au 2026-09-25

| Élément | Constat |
|---------|---------|
| Carte installée | `a1:00.0` Microsoft `1414:b101`, firmware d'usine, **Gen3 ×8**, NUMA 1 |
| 2ᵉ carte | **Slot2_CPU2 (×16 Gen3) est libre** → ajout local possible |
| NVLink | 2× Quadro RTX 5000, **25,78 Go/s** par lien |
| Quartus | démarre ✅ — **attend une licence** pour le NIC de cette machine |
| JTAG | ✅ **chaîne validée** : IDCODE `0x029070dd` via OpenOCD + FT232H, sans root |

Diagnostic complet : `bash tools/host_check.sh` — détails : `docs/journal-bringup.md`.

### Mise en slot sans risque — `safe_idle/` (2026-12-01)

Une carte d'usine se configure en **endpoint PCIe x8** : dans un slot PCH x1 du
rig GW-B856D, elle bloque le POST. Le bitstream [`safe_idle/`](safe_idle/README.md)
est l'inverse : **aucun Hard IP PCIe, aucun transceiver, toutes les broches du
connecteur en haute impédance** (14 ALM, 2 LED témoins). Programmé dans la flash
de configuration (25Q256A = EPCQ256), il rend la carte inoffensive **à chaque
démarrage**, quel que soit le slot.

```bash
cd safe_idle && quartus_sh --flow compile safe_idle
bash ../tools/quartus_pgm_otma.sh -m jtag -o "p;output_files/safe_idle.sof"   # SRAM
bash ../tools/quartus_pgm_otma.sh -m jtag -o "p;safe_idle.jic"                # flash (persistant)
```

**État 2026-12-01** : **quatre cartes** préparées. Pour chacune : sauvegarde
d'usine (32 Mo, 17 min, `backups/storey-peak-factory-*.jic`) puis flash écrite
et **vérifiée par CRC** (~24 min). Trois images d'usine sont identiques
(sha256 `d309759d…`), la quatrième est une autre révision (`327f099e…`) — d'où
la sauvegarde **carte par carte**.

Première carte **validée de bout en bout** : dans un slot du rig, celui-ci
boote en PXE normalement, **aucun device `0x1414`** n'apparaît sur le bus et
`dmesg` ne montre aucune erreur PCIe. À chaque mise sous tension, les cartes
démarrent en `safe_idle`, sans aucun endpoint PCIe.

⚠️ L'image d'usine de **cette** carte diffère de l'image publique
`~/GitHub/storey-peak/firmware/N25Q256A83E40.bin` (révision différente) : pour un
retour usine, utiliser la sauvegarde de `backups/`, pas l'image publique.

---

## Lancer les simulations

Les testbenches ont besoin des données générées par Panini-Research :

```bash
# 1. Générer les données (dans Panini-Research)
cd ~/GitHub/Panini-Research
python3 nipada/fpga/scripts/gen_sim_vectors.py   # K1 : vectors_v14_l2.json
python3 nipada/fpga/scripts/gen_graph_mem.py      # K2 : graph_sub334_*.mem

# 2. Lancer les simulations
cd ~/GitHub/FPGA-Stratix-V/tb
NIPADA_SIM_DIR=~/GitHub/Panini-Research/nipada/fpga/sim make sim   # Kernel 1
NIPADA_SIM_DIR=~/GitHub/Panini-Research/nipada/fpga/sim make sim2  # Kernel 2
```

---

## Résultats §371 (2026-05-28) — simulation

| Kernel | RTL | Résultat simulation |
|--------|-----|---------------------|
| K1 — V14 L2 distance | `v14_l2_distance.sv` | erreur max=0.096%, PASS |
| K2 — Dijkstra graphe §334 | `v14_graph_dijkstra.sv` | R²=1.000000, PASS |

---

## Résultats §372 (2026-09-25) — première synthèse Stratix V

Compilation complète `quartus_sh --flow compile nipada_k1` : **0 erreur**, ~5 min,
**bitstream `nipada_k1.sof` produit**.

| Mesure | Kernel 1 |
|--------|----------|
| Device | `5SGSMD5K1F40C1` |
| ALM | **238 / 172 600** (< 1 %) |
| Registres | 131 |
| DSP | **13 / 1 590** |
| M20K | 0 / 2 014 |
| Avertissements | **6** (contre 2 205 au premier run, avant correction des délais d'E/S) |
| Setup slack | **−3,056 ns** → fmax ≈ **124 MHz** (cible 200 MHz) |
| Hold slack | +0,147 ns ✅ |

➡️ **Le chemin critique ne tient pas 200 MHz** : premier vrai résultat de timing, et
prochain chantier RTL. Détails : [`docs/journal-bringup.md`](docs/journal-bringup.md) §7.

---

## Prochaine étape

1. ~~Licence Quartus~~ ✅ — évaluation pour le NIC `64006A551B60`, valide → 2026-12-24.
2. ~~JTAG~~ ✅ — `bash tools/jtag_scan.sh` → `0x029070dd`.
3. ~~Synthèse K1~~ ✅ — `.sof` produit. **Reste : tenir 200 MHz** (slack −3,056 ns, fmax ≈ 124 MHz).
4. **Licence Questa** : générer la ligne `SW-QUESTA` au SSLC (la feature `intelqsimstarter`
   manque), puis `bash tools/install_license.sh <fichier>` et `make sim` / `make sim2`.
5. **Programmer la carte** : `quartus_cpf -c nipada_k1.sof nipada_k1.svf` puis
   `bash tools/jtag_program_svf.sh nipada_k1.svf` (écrit en SRAM — réversible).
6. **Design de référence** : `bash tools/fetch_reference_design.sh` (DDR3 ~9,7 Go/s,
   DMA ~6,5 Go/s) — socle du bringup PCIe.
7. Kernel 2 graphe complet v35 (N_NODES=1753, N_EDGES≈10000).
8. **Chantier PCIe x1** — rendre les Storey Peak utilisables dans les slots PCH
   x1 du rig GW-B856D. Projet **séparé** : [`pcie_x1/`](pcie_x1/README.md) et
   plan [`docs/projet-pcie-x1.md`](docs/projet-pcie-x1.md). Ne pas modifier le
   projet NIPADA x8 existant.

### Commandes de compilation (vérifiées)

```bash
source tools/quartus_env.sh
cd qsf
cp nipada_k1.qsf.template nipada_k1.qsf     # le .qpf est versionné
quartus_sh --flow compile nipada_k1
```

## Voir aussi

- **Banc matériel, réseau, BIOS, JTAG** : [`equipment-rig`](https://github.com/stephanedenis/equipment-rig) —
  le rig GW-B856D, les slots PCIe, le BIOS, les captures.
- **Registre des cartes** : [`docs/inventaire-cartes.md`](docs/inventaire-cartes.md) — étiquettes,
  sauvegardes d'usine, emplacement (dont le slot dans le rig).
- **Hack 2ᵉ HIP** : `preload_me.so` — source et mode d'emploi dans
  [`references/storey-peak/sv_second_pcie_hip/`](https://github.com/ruurdk/storey-peak/tree/main/sv_second_pcie_hip)
  (récupéré par `tools/fetch_reference_design.sh`, non versionné ici).
- **Modèle Drave** : [`Qtrinet`](https://github.com/stephanedenis/drave).
- **Capture de menus BIOS** (outil générique) : [`bios-menu-capture`](https://github.com/stephanedenis/bios-menu-capture).

Les procédures de **programmation** (SVF, OpenOCD, hack 2ᵉ HIP) sont décrites **ici**
([`safe_idle/README.md`](safe_idle/README.md), [`docs/toolchain.md`](docs/toolchain.md) §4) ;
ce dépôt porte les designs et les builds. L'**inventaire des slots**, le BIOS et la NIC sur
`PEG0` sont dans [`equipment-rig/docs/`](https://github.com/stephanedenis/equipment-rig/tree/main/docs).
