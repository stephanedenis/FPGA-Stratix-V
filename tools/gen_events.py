#!/usr/bin/env python3
"""Génère un flux d'événements matériel à partir d'un vrai modèle GGUF.

Format matériel (identique à `rtl/event_pe.sv`) : `{valeur[15:8], écart[7:0]}`.

Produit, pour une matrice de poids :
  - `events.hex`  : le flux au format du PE (un mot de 16 bits par événement),
                    tel qu'il sera consommé par `event_pe.sv` ;
  - `expect.hex`  : le contenu attendu de l'accumulateur, calculé en logiciel
                    avec exactement la même arithmétique (int8 × int8 → 24 bits) ;
  - `meta.txt`    : dimensions, nombre d'événements, échappements, activation.

Le format matériel est aligné : `{valeur[7:0], écart[7:0]}` avec écart ∈ [1,255],
et `{valeur, 0x00}` suivi de deux mots (32 bits little-endian) pour un grand saut.

Usage :
  python3 gen_events.py <modele.gguf> <tenseur> [--sources N] [--dests M] [--out DIR]
"""

from __future__ import annotations

import argparse
import os
import sys

import numpy as np

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "..", "Qtrinet", "src"))


def die(msg: str) -> None:
    print(f"erreur : {msg}", file=sys.stderr)
    raise SystemExit(1)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("gguf")
    ap.add_argument("tensor")
    ap.add_argument("--sources", type=int, default=64, help="nombre de sources (entrées)")
    ap.add_argument("--dests", type=int, default=0, help="limite de destinations (0 = toutes)")
    ap.add_argument("--out", default=".")
    args = ap.parse_args()

    from gguf_min import GGUF  # type: ignore

    g = GGUF(args.gguf)
    if args.tensor not in g.tensors:
        die(f"tenseur {args.tensor} absent")
    t = g.tensors[args.tensor]
    n_out, n_in = int(t.shape[0]), int(t.shape[1])
    n_out = args.dests if args.dests else n_out
    n_src = min(args.sources, n_in)

    W = g.dequant(args.tensor).astype(np.float32)[:n_out, :n_src]   # [dest, source]

    # --- même quantification que le moteur logiciel : int8, échelle par ligne
    mx = np.abs(W).max(axis=1, keepdims=True)
    mx[mx == 0] = 1.0
    scale = (mx / 127.0).astype(np.float32)
    Q = np.rint(W / scale).clip(-127, 127).astype(np.int8)          # [dest, source]

    # --- activation : int8 pseudo-aléatoire déterministe, par source
    rng = np.random.default_rng(1234)
    X = rng.integers(-127, 128, size=n_src).astype(np.int8)

    # --- flux d'événements, source par source (transposition)
    words: list[int] = []
    counts: list[int] = []          # nombre de mots par source (pour le banc)
    n_esc = 0
    for i in range(n_src):
        n_before = len(words)
        col = Q[:, i]
        nz = np.nonzero(col)[0]
        # origine à -1 : le tout premier écart vaut o+1 >= 1. Sans cela, une
        # liste dont la première destination est 0 commencerait par un écart
        # nul — que le matériel lit comme un échappement.
        prev = -1
        for o in nz:
            d = int(o) - prev
            prev = int(o)
            v = int(col[o]) & 0xFF
            while d > 255:
                # échappement : {valeur, 0} puis l'écart sur 24 bits (16 bas, 8 hauts)
                words.append((v << 8) | 0x00)
                words.append(d & 0xFFFF)
                words.append((d >> 16) & 0xFF)
                n_esc += 1
                d = 0
            # mot courant : {valeur[15:8], écart[7:0]}
            words.append((v << 8) | d)
        counts.append(len(words) - n_before)

    # --- accumulateur attendu : exactement l'arithmétique du PE (24 bits signés)
    ACC_W = 24
    mod = 1 << ACC_W
    acc = np.zeros(n_out, dtype=np.int64)
    for i in range(n_src):
        col = Q[:, i].astype(np.int64)
        acc = (acc + col * int(X[i])) % mod
    acc = np.where(acc >= mod // 2, acc - mod, acc).astype(np.int64)

    os.makedirs(args.out, exist_ok=True)
    with open(os.path.join(args.out, "events.hex"), "w") as f:
        for k, w in enumerate(words):
            f.write(f"{(w >> 8) & 0xFF:02x}{w & 0xFF:02x}\n")
    with open(os.path.join(args.out, "xvals.hex"), "w") as f:
        for v in X:
            f.write(f"{int(v) & 0xFF:02x}\n")
    with open(os.path.join(args.out, "counts.hex"), "w") as f:
        for c in counts:
            f.write(f"{c:08x}\n")
    with open(os.path.join(args.out, "expect.hex"), "w") as f:
        for v in acc:
            f.write(f"{(int(v) & 0xFFFFFF):06x}\n")
    with open(os.path.join(args.out, "meta.txt"), "w") as f:
        f.write(f"tensor {args.tensor}\n")
        f.write(f"n_out {n_out}\n")
        f.write(f"n_src {n_src}\n")
        f.write(f"n_events {len(words) - 3 * n_esc}\n")
        f.write(f"n_escapes {n_esc}\n")
        f.write(f"n_words {len(words)}\n")
        f.write("x " + " ".join(str(int(v) & 0xFF) for v in X) + "\n")
    dens = float(np.count_nonzero(Q)) / Q.size
    print(f"{args.tensor} : {n_out}×{n_src}, densité {dens*100:.1f} %, "
          f"{len(words) - 3*n_esc} événements ({n_esc} échappements), {len(words)} mots")
    print(f"écrit dans {args.out}/ : events.hex, expect.hex, meta.txt")


if __name__ == "__main__":
    main()
