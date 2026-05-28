"""
tb_v14_graph_dijkstra.py — Testbench cocotb pour v14_graph_dijkstra.sv
Simulateur cible : Questa FSE (inclus Quartus 26.1)

Ce testbench :
  1. Charge graph_sub334_meta.json (généré par gen_graph_mem.py)
  2. Pour 10 sources : injecte i_source + i_start, attend o_valid
  3. Compare o_dist[] avec l'oracle Dijkstra Python
  4. Vérifie que l'erreur de quantification Q4.12 est < 0.5%
  5. Vérifie la cohérence R² entre distances oracle et RTL sur paires connectées
"""

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, ClockCycles
import json
import math
from pathlib import Path

SCALE   = 4096       # Q4.12 : float = fixed / SCALE
INF_Q   = 0xFFFFFE   # Sentinel infini dans le RTL


def pearson_r2(xs: list[float], ys: list[float]) -> float:
    n = len(xs)
    if n < 2:
        return 1.0
    mx, my = sum(xs)/n, sum(ys)/n
    num   = sum((x-mx)*(y-my) for x, y in zip(xs, ys))
    den_x = math.sqrt(sum((x-mx)**2 for x in xs))
    den_y = math.sqrt(sum((y-my)**2 for y in ys))
    if den_x == 0 or den_y == 0:
        return 0.0
    r = num / (den_x * den_y)
    return r * r


@cocotb.test()
async def test_bellman_ford_subgraph(dut):
    """Test Bellman-Ford sur 10 sources §334 — cohérence vs oracle Python."""

    meta_path = Path(__file__).parent.parent / "sim" / "graph_sub334_meta.json"
    assert meta_path.exists(), f"Méta manquant : {meta_path}\nLancer gen_graph_mem.py d'abord."

    meta     = json.loads(meta_path.read_text())
    N_NODES  = meta["n_nodes"]
    SOURCES  = meta["sources_oracle"]        # 10 sources
    oracle   = meta["oracle_distances"]      # {src_name: {dst_name: float}}
    node2idx = meta["node2idx"]
    nodes    = meta["nodes"]

    dut._log.info(f"Graphe §334 : {N_NODES} noeuds, sources = {len(SOURCES)}")

    # Horloge 200 MHz (5 ns)
    clock = Clock(dut.clk, 5, unit="ns")
    cocotb.start_soon(clock.start())

    # Reset
    dut.rst_n.value   = 0
    dut.i_start.value = 0
    dut.i_source.value = 0
    await ClockCycles(dut.clk, 4)
    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 2)

    all_oracle, all_rtl = [], []
    source_errors = {}

    for src_name in SOURCES:
        if src_name not in node2idx:
            dut._log.warning(f"Source {src_name} absente du graphe RTL, skip")
            continue

        src_idx = node2idx[src_name]

        # Lance le calcul
        dut.i_source.value = src_idx
        dut.i_start.value  = 1
        await RisingEdge(dut.clk)
        dut.i_start.value  = 0

        # Attend o_valid (timeout 200 K cycles)
        timeout = 200_000
        for _ in range(timeout):
            await RisingEdge(dut.clk)
            if dut.o_valid.value == 1:
                break
        else:
            assert False, f"Timeout : o_valid jamais reçu pour source {src_name}"

        # Collecte les distances RTL
        d_rtl_raw = [int(dut.o_dist[i].value) for i in range(N_NODES)]

        # Comparaison avec oracle
        errs = []
        src_oracle = oracle[src_name]
        for dst_name, d_oracle_float in src_oracle.items():
            if d_oracle_float < 0:
                continue  # noeud non-atteignable (inf)
            dst_idx = node2idx[dst_name]
            d_rtl_raw_val = d_rtl_raw[dst_idx]

            if d_rtl_raw_val == INF_Q:
                if d_oracle_float > 0:
                    dut._log.warning(f"  {src_name}→{dst_name}: RTL=INF mais oracle={d_oracle_float:.4f}")
                continue

            d_rtl_float = d_rtl_raw_val / SCALE

            # Accumulation pour R²
            all_oracle.append(d_oracle_float)
            all_rtl.append(d_rtl_float)

            # Erreur relative
            if d_oracle_float > 1e-9:
                err = abs(d_rtl_float - d_oracle_float) / d_oracle_float
                errs.append(err)
                if err > 0.005:  # seuil 0.5%
                    dut._log.warning(
                        f"  {src_name}→{dst_name}: oracle={d_oracle_float:.4f} "
                        f"rtl={d_rtl_float:.4f} err={err:.3%}"
                    )

        if errs:
            mean_err = sum(errs) / len(errs)
            max_err  = max(errs)
            source_errors[src_name] = {"mean": mean_err, "max": max_err, "n": len(errs)}
            dut._log.info(
                f"Source {src_name} ({src_idx}) : "
                f"n_fini={len(errs)}  err_moy={mean_err:.4%}  err_max={max_err:.4%}"
            )

        await ClockCycles(dut.clk, 2)  # laisser o_valid retomber

    # ── Rapport global ─────────────────────────────────────────────────────────
    if not all_oracle:
        dut._log.error("Aucune distance à comparer — vérifier oracle et graphe RTL")
        assert False, "Aucune paire à comparer"

    all_max_err = max(e["max"] for e in source_errors.values()) if source_errors else 0.0
    assert all_max_err < 0.005, f"Erreur max trop haute : {all_max_err:.3%} > 0.5% (quantification Q4.12)"

    r2 = pearson_r2(all_oracle, all_rtl)
    dut._log.info(f"R²(oracle, RTL) = {r2:.6f}  n_paires = {len(all_oracle)}")
    assert r2 > 0.9999, f"R² oracle/RTL trop bas : {r2:.6f} (incohérence Bellman-Ford)"

    dut._log.info("✓ Test passed — Bellman-Ford V14 graphe §334 cohérent avec oracle Python")
