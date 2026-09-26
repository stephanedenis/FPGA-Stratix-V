#!/usr/bin/env python3
"""Construit l'image mémoire DDR3 du moteur d'événements (bus 64 bits).

Le mot mémoire fait **64 bits** : quatre mots d'événement de 16 bits par coup.
C'est ce qui permet au lecteur d'écrire 4 événements par cycle dans la FIFO tout
en n'en consommant qu'un — la marge qui rend le train continu malgré la latence.

Disposition (adresses en mots de 64 bits) :

  0                 EN-TÊTE, 4 mots
                      w0 : magie 'QTRN' | n_src << 32
                      w1 : n_out | act_words << 32      (act_words en mots de 16 bits)
                      w2 : table_ptr | act_ptr << 32
                      w3 : lists_ptr | n_src << 32

  table_ptr         TABLE, n_src mots de 64 bits
                      { offset_début[31:0] , offset_fin[32:64] }
                    offsets en mots de 16 bits, relatifs à lists_ptr.
                    Les deux tiennent dans UN SEUL mot mémoire : aucune
                    extraction à cheval sur une rafale.

  act_ptr           LISTE D'ACTIVATIONS, mots de 16 bits compactés 4 par mot
  64 bits.

  lists_ptr         LISTES DE CONNEXIONS, même compactage.

Format d'un mot de 16 bits (commun aux activations et aux connexions) :

    { valeur[15:8] , écart[7:0] }   écart ∈ [1, 255]
    { valeur[15:8] , 8'h00 }        échappement : écart sur 24 bits dans les DEUX
                                    mots suivants (16 bas puis 8 hauts).

L'écart est un écart d'indice depuis l'entrée précédente ; l'origine est -1,
donc l'écart est toujours ≥ 1 et la valeur 0 reste réservée à l'échappement.

Usage :
  python3 pack_lists.py <modele.gguf> <tenseur> [--sources N] [--dests M] [--out DIR]
"""

from __future__ import annotations

import argparse
import os
import sys

import numpy as np

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "..", "Qtrinet", "src"))

MAGIC = 0x5154524E  # 'QTRN'
LINE_WORDS = 4      # mots de 16 bits par mot mémoire de 64 bits
BURST = 8           # mots de 64 bits par rafale


def words_for(pairs: list[tuple[int, int]]) -> list[int]:
    """Encode une suite de (écart, valeur) en mots de 16 bits."""
    out: list[int] = []
    for d, v in pairs:
        v &= 0xFF
        while d > 255:
            out.append((v << 8) | 0x00)
            out.append(int(d) & 0xFFFF)
            out.append((int(d) >> 16) & 0xFF)
            d = 0
        out.append((v << 8) | int(d))
    return out


def pack_lines(w16: list[int]) -> list[int]:
    """Compacte des mots de 16 bits en mots mémoire de 64 bits."""
    out = []
    for i in range(0, len(w16), LINE_WORDS):
        v = 0
        for k in range(LINE_WORDS):
            if i + k < len(w16):
                v |= (w16[i + k] & 0xFFFF) << (16 * k)
        out.append(v)
    return out


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("gguf")
    ap.add_argument("tensor")
    ap.add_argument("--sources", type=int, default=64)
    ap.add_argument("--dests", type=int, default=0)
    ap.add_argument("--out", default=".")
    args = ap.parse_args()

    from gguf_min import GGUF  # type: ignore

    g = GGUF(args.gguf)
    t = g.tensors[args.tensor]
    n_out_full, n_in_full = int(t.shape[0]), int(t.shape[1])
    n_out = args.dests if args.dests else n_out_full
    n_src = min(args.sources, n_in_full)

    W = g.dequant(args.tensor).astype(np.float32)[:n_out, :n_src]
    mx = np.abs(W).max(axis=1, keepdims=True)
    mx[mx == 0] = 1.0
    Q = np.rint(W / (mx / 127.0)).clip(-127, 127).astype(np.int8)

    rng = np.random.default_rng(1234)
    X = rng.integers(-127, 128, size=n_src).astype(np.int8)

    # --- liste d'activations : toutes les sources actives, écart de 1
    act_w16 = words_for([(1, int(X[i])) for i in range(n_src)])

    # --- listes de connexions + table des offsets (en mots de 16 bits)
    lists_w16: list[int] = []
    offs: list[tuple[int, int]] = []
    for i in range(n_src):
        col = Q[:, i]
        pairs = []
        prev = -1
        for o in np.nonzero(col)[0]:
            pairs.append((int(o) - prev, int(col[o])))
            prev = int(o)
        start = len(lists_w16)
        lists_w16.extend(words_for(pairs))
        # alignement sur 4 mots : le bourrage {valeur 0, écart 1} ne contribue
        # rien à l'accumulateur (x · 0 = 0), le lecteur peut donc pousser des
        # lignes mémoire entières sans traitement particulier.
        while len(lists_w16) % LINE_WORDS:
            lists_w16.append(0x0001)
        offs.append((start, len(lists_w16)))

    # --- disposition
    HDR = 4
    table_ptr = HDR
    act_ptr = table_ptr + n_src
    act_lines = pack_lines(act_w16)
    lists_ptr = act_ptr + len(act_lines)
    list_lines = pack_lines(lists_w16)
    total = lists_ptr + len(list_lines)

    img = [0] * total
    img[0] = MAGIC | (n_src << 32)
    img[1] = n_out | (len(act_w16) << 32)
    img[2] = table_ptr | (act_ptr << 32)
    img[3] = lists_ptr | (BURST << 32)
    for i, (lo, hi) in enumerate(offs):
        img[table_ptr + i] = lo | (hi << 32)
    img[act_ptr:act_ptr + len(act_lines)] = act_lines
    img[lists_ptr:lists_ptr + len(list_lines)] = list_lines

    # --- accumulateur attendu (même arithmétique que le PE : 24 bits signés)
    mod = 1 << 24
    acc = np.zeros(n_out, dtype=np.int64)
    for i in range(n_src):
        acc = (acc + Q[:, i].astype(np.int64) * int(X[i])) % mod
    acc = np.where(acc >= mod // 2, acc - mod, acc)

    os.makedirs(args.out, exist_ok=True)
    with open(os.path.join(args.out, "mem.hex"), "w") as f:
        for w in img:
            f.write(f"{int(w):016x}\n")
    with open(os.path.join(args.out, "expect.hex"), "w") as f:
        for v in acc:
            f.write(f"{int(v) & 0xFFFFFF:06x}\n")
    with open(os.path.join(args.out, "meta.txt"), "w") as f:
        f.write(f"n_src {n_src}\nn_out {n_out}\n")
        f.write(f"table_ptr {table_ptr}\nact_ptr {act_ptr}\nlists_ptr {lists_ptr}\n")
        f.write(f"act_words {len(act_w16)}\nlist_words {len(lists_w16)}\n")
        f.write(f"mem_words {total}\nn_events {len(lists_w16)}\n")

    print(f"{args.tensor} : {n_src} sources × {n_out} destinations")
    print(f"  image DDR3 : {total} mots de 64 bits ({total*8/1e6:.2f} Mo)")
    print(f"  table@{table_ptr} · activations@{act_ptr} ({len(act_w16)} mots) · listes@{lists_ptr}")
    print(f"  événements : {len(lists_w16)}")
    print(f"écrit dans {args.out}/ : mem.hex, expect.hex, meta.txt")


if __name__ == "__main__":
    main()
