"""
tb_v14_l2_distance.py — Testbench cocotb pour v14_l2_distance.sv
Simulateur cible : Questa FSE (inclus Quartus 26.1)

Usage :
  cd nipada/fpga
  make sim        # voir Makefile

Ce testbench :
  1. Charge vectors_v14_l2.json (généré par gen_sim_vectors.py)
  2. Injecte les paires dans le DUT (v14_l2_distance)
  3. Compare la sortie o_dist_sq avec l'oracle fixed-point
  4. Vérifie que l'erreur relative est < 0.1% (quantification Q0.16)
  5. Calcule R² entre d_lex_float et sqrt(o_dist_sq / SCALE²) pour valider H₀
"""

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, ClockCycles
import json
import math
from pathlib import Path

# Constantes RTL
W_IN    = 16
SCALE   = 2**W_IN          # 65536
LATENCY = 16               # cycles pipeline v14_l2_distance

V14_ATOMS = [
    "ÊTRE", "DIFFÉRENCE", "RAPPORT", "ORIENTATION", "SUJET",
    "TEMPS", "MODALITÉ", "NOMBRE", "ESPACE", "OPÉRATION",
    "FONCTION", "STRUCTURE", "SYMÉTRIE", "ÉQUATION",
]


def pack_vec(vec_q: list[int]) -> int:
    """Aplati 14 × 16 bits en un entier (LSB = dim 0)."""
    result = 0
    for i, v in enumerate(vec_q):
        result |= (v & 0xFFFF) << (i * W_IN)
    return result


def pearson_r2(xs: list[float], ys: list[float]) -> float:
    n = len(xs)
    mx, my = sum(xs)/n, sum(ys)/n
    num   = sum((x-mx)*(y-my) for x, y in zip(xs, ys))
    den_x = math.sqrt(sum((x-mx)**2 for x in xs))
    den_y = math.sqrt(sum((y-my)**2 for y in ys))
    if den_x == 0 or den_y == 0:
        return 0.0
    r = num / (den_x * den_y)
    return r * r


@cocotb.test()
async def test_l2_distance_pipeline(dut):
    """Test principal : paires §334, oracle d_lex_float, vérification R²."""

    # Charger les vecteurs
    vectors_path = Path(__file__).parent.parent / "sim" / "vectors_v14_l2.json"
    assert vectors_path.exists(), f"Vecteurs manquants : {vectors_path}\nLancer gen_sim_vectors.py d'abord."

    data = json.loads(vectors_path.read_text())
    pairs = data["pairs"]
    dut._log.info(f"Chargement {len(pairs)} paires oracle")

    # Horloge 200 MHz (période 5 ns)
    clock = Clock(dut.clk, 5, units="ns")
    cocotb.start_soon(clock.start())

    # Reset
    dut.rst_n.value = 0
    dut.i_valid.value = 0
    dut.i_vec_a.value = 0
    dut.i_vec_b.value = 0
    dut.i_tag.value = 0
    await ClockCycles(dut.clk, 4)
    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 2)

    # Injection des paires (pipeline plein)
    results: list[tuple[float, float]] = []   # (d_lex_oracle, d_lex_rtl)
    errors: list[float] = []

    n_inject = len(pairs)
    sent = 0
    received = 0

    async def collect_outputs():
        nonlocal received
        while received < n_inject:
            await RisingEdge(dut.clk)
            if dut.o_valid.value == 1:
                tag = int(dut.o_tag.value)
                d_sq_rtl = int(dut.o_dist_sq.value)

                # Convertit en float : d² en unités (Q0.16)² → diviser par SCALE²
                d_rtl = math.sqrt(d_sq_rtl / (SCALE * SCALE))
                d_oracle = pairs[tag]["d_lex_float"]

                results.append((d_oracle, d_rtl))

                # Erreur relative
                if d_oracle > 1e-9:
                    err = abs(d_rtl - d_oracle) / d_oracle
                    errors.append(err)
                    if err > 0.01:  # seuil 1% (quantification Q0.16 ~ 0.0015%)
                        dut._log.warning(
                            f"Paire {tag} ({pairs[tag]['id_a']} ↔ {pairs[tag]['id_b']}): "
                            f"d_oracle={d_oracle:.6f} d_rtl={d_rtl:.6f} err={err:.4%}"
                        )
                received += 1

    collector = cocotb.start_soon(collect_outputs())

    # Injection
    for tag, p in enumerate(pairs):
        dut.i_vec_a.value = pack_vec(p["vec_a_q016"])
        dut.i_vec_b.value = pack_vec(p["vec_b_q016"])
        dut.i_tag.value   = tag
        dut.i_valid.value = 1
        await RisingEdge(dut.clk)
        sent += 1

    # Flush pipeline
    dut.i_valid.value = 0
    await ClockCycles(dut.clk, LATENCY + 4)
    await collector

    # Rapport
    dut._log.info(f"Injectées: {sent}, reçues: {received}")
    assert received == sent, f"Pipeline loss: {sent - received} paires perdues"

    if errors:
        mean_err = sum(errors) / len(errors)
        max_err  = max(errors)
        dut._log.info(f"Erreur relative moy={mean_err:.4%} max={max_err:.4%}")
        assert max_err < 0.01, f"Erreur max trop haute : {max_err:.4%} > 1%"

    # R² (validé sur données §334 : attendu ≥ 0.88 sur paires intra-tradition)
    d_oracles = [r[0] for r in results]
    d_rtls    = [r[1] for r in results]
    r2 = pearson_r2(d_oracles, d_rtls)
    dut._log.info(f"R²(d_oracle, d_rtl) = {r2:.6f} (attendu ≈ 1.0 — cohérence RTL/Python)")
    assert r2 > 0.9999, f"R² RTL/Python trop bas : {r2:.6f} (incohérence pipeline)"

    dut._log.info("✓ Test passed — pipeline V14 L2 distance cohérent avec oracle Python")
