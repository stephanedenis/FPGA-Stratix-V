# FPGA-Stratix-V

Kernels RTL NIPADA pour la carte **Microsoft Storey Peak** (Stratix V GS `5SGSKF40I3LNAC`).

Ce repo est la couche hardware du projet [Panini-Research](https://github.com/stephanedenis/Panini-Research). Il contient uniquement le code RTL, les testbenches et les fichiers de projet Quartus. Les scripts qui génèrent les données de test (dépendants du corpus NIPADA) restent dans Panini-Research.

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

device/
  5SGSKF40I3LNAC.md         Specs carte, setup JTAG, plan bringup
```

---

## Prérequis

| Outil | Version | Notes |
|-------|---------|-------|
| Quartus Prime Pro | 26.1 | `~/altera_pro/26.1/quartus/bin/` |
| Questa FSE | 2025.3 | `~/altera_pro/26.1/questa_fse/bin/` |
| cocotb | 2.0.1 | `pip install cocotb` |
| Python | 3.13 | Testbenches + oracle |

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

## Résultats §371 (2026-05-28)

| Kernel | RTL | Résultat simulation |
|--------|-----|---------------------|
| K1 — V14 L2 distance | `v14_l2_distance.sv` | erreur max=0.096%, PASS |
| K2 — Dijkstra graphe §334 | `v14_graph_dijkstra.sv` | R²=1.000000, PASS |

---

## Prochaine étape — §372 (après réception carte)

1. Synthèse Quartus : `cp qsf/nipada_k1.qsf.template nipada_k1.qsf && quartus_sh --flow compile nipada_k1`
2. Rapports fmax / LUT / DSP / BRAM
3. Bringup JTAG → voir [device/5SGSKF40I3LNAC.md](device/5SGSKF40I3LNAC.md)
4. Kernel 2 graphe complet v35 (N_NODES=1753, N_EDGES≈10000)
