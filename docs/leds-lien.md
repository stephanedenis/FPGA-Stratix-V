# Les 8 LEDs vertes = la largeur de lien (auto-détection)

> **Décision du 2026-12-02.** Le même bitstream pour toutes les cartes ; les LEDs
> montrent ce que le slot a réellement accordé. La carte est la source de vérité.

## Les broches (vérifiées au qsf de référence)

| LED | Broche | LED | Broche |
|---|---|---|---|
| `LEDS[0]` | `PIN_A11` | `LEDS[4]` | `PIN_C9` |
| `LEDS[1]` | `PIN_A10` | `LEDS[5]` | `PIN_C8` |
| `LEDS[2]` | `PIN_B10` | `LEDS[6]` | `PIN_B8` |
| `LEDS[3]` | `PIN_C10` | `LEDS[7]` | `PIN_A8` |

## Le comportement

| État | LEDs |
|---|---|
| lien **x1** en L0 | 1 LED (LED0) |
| lien **x2** | LEDs 0–1 |
| lien **x4** | LEDs 0–3 |
| lien **x8** | LEDs 0–7 |
| lien **down** (slot sans voie, riser) | **clignotement lent** (toutes ensemble) |
| x8x8 (2 HIP) | la barre du HIP1 (8 LEDs) + un témoin du HIP2 (à définir, cf. § suite) |

## Le RTL

[`rtl/link_led.sv`](../rtl/link_led.sv) : `ltssmstate` (L0 = `5'h10`), `link_width`
(la largeur **négociée**, `LnkSta[9:4]`), `link_up` (`dl_up`), `led[7:0]`.
La barre = `(8'h01 << link_width) - 1` ; le down = `blink[23]`.

## L'intégration (à faire au top de référence)

Remplacer les `assign LEDS[...]` du `otma_bringup.sv` par l'instanciation du bloc.
Les signaux `pcie1_ltssmstate`, `pcie1_link_width`, `pcie1_dl_up` viennent :
- du **`hip_status`** du HIP `pcie1` (le `ltssmstate` y est déjà, cf.
  `ip_cores/pcie_status_amm/hdl/pcie_status_amm.sv` ligne 33) ;
- du registre **`LnkSta`** (offset `0x12`) lu via le `hip_cfg` pour la largeur ;
- ou du bloc **`pcie_status_amm`** (le statut AMM du design de référence) qui
  expose déjà l'état au logiciel.

## La suite

1. Exposer `ltssmstate`/`link_width`/`dl_up` du `pcie1` au top (le Qsys).
2. Instancier `link_led` et retirer les `assign` LEDS du design de référence.
3. Le **1-HIP** d'abord (le `pcie2` désactivé) ; le **2-HIP** (x8x8) ensuite.
4. Le test : J6B2 → 8 LEDs ; slot x1 → 1 LED ; riser sans voie → clignotement.

## Voir aussi

- [`projet-pcie-auto.md`](projet-pcie-auto.md) — négociation de largeur et repli inerte.
- [`equipment-rig/docs/pcie-slots.md`](https://github.com/stephanedenis/equipment-rig/blob/main/docs/pcie-slots.md) — largeur attendue par slot du rig.
- [`carte-storey-peak.md`](carte-storey-peak.md) — broches et connecteur.
