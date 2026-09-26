# Lecteur DDR3 — des listes mémoire aux trains d'événements

Deuxième brique matérielle : le chemin qui alimente les PE. C'est lui qui fixe le
débit réel du système, pas l'unité de calcul — un PE qui tourne à un événement
par cycle ne sert à rien s'il attend ses données.

Chaîne complète, **vérifiée de bout en bout sur les vraies listes du modèle** :

```
  image DDR3  →  event_reader  →  FIFO  →  trains d'événements  →  event_pe  →  accumulateur
  (0,62 Mo)      (listes + activations)                             (1 évt/cycle)
```

| Test | Résultat |
|---|---|
| 8 sources × 512 destinations | ✅ 4 080 événements, aucune divergence |
| **64 sources × 4 864 destinations** | ✅ **309 020 événements, aucune divergence** |
| Simulateur | iverilog 13.0 (aucune licence) |
| Modèle mémoire | latence 24 cycles, rafales de 8 coups de 64 bits |

---

## 1. Les trois structures

Toutes sont produites par `tools/pack_lists.py` à partir du GGUF, quantifiées
exactement comme le moteur logiciel (int8, une échelle par ligne de sortie).

**En-tête** (4 mots de 64 bits, à l'adresse 0) : magie, nombre de sources et de
destinations, pointeurs vers la table, les activations et les listes.

**Table des offsets** : un mot de 64 bits **par source**, portant le début *et* la
fin de sa liste. Les deux tiennent dans un seul mot mémoire : une seule lecture,
jamais à cheval sur une rafale.

**Liste d'activations** : la suite des sources actives, au même format de mot de
16 bits que les connexions — `{valeur[15:8], écart[7:0]}`, avec échappement pour
un grand saut. Un seul décodeur de format pour les deux listes.

**Listes de connexions** : pour chaque source, son train d'événements. Le lecteur
le fait suivre au PE **sans le décoder** : le format en mémoire est déjà celui que
le PE consomme.

## 2. Répartition entre plusieurs lecteurs, sans arbitrage

Chaque lecteur parcourt la liste d'activations et ne traite **qu'une entrée sur
`N_READER`**, selon sa phase. Aucun arbitre, aucune communication entre lecteurs,
aucun état partagé : le partage du travail est dans l'adressage. C'est la même
décision que le moteur logiciel (qui répartit les sources entre ses workers),
mais obtenue sans aucune synchronisation.

## 3. Le dimensionnement, et ce qu'il a fallu corriger

| | Valeur | Pourquoi |
|---|---|---|
| Mot mémoire | **64 bits** | 4 événements par coup : la FIFO se remplit 4× plus vite qu'elle ne se vide |
| Rafale | 8 coups | 32 événements en 8 cycles, que le PE consomme en 32 |
| FIFO | **256 mots** | quatre fois la latence mémoire — la marge qui évite la famine |
| Recouvrement | requête émise **pendant** la poussée | sinon la latence s'ajoute au lieu de se recouvrir |

Mesures successives sur le jeu complet (309 020 événements) :

| Version | Cycles | Événements/cycle |
|---|---|---|
| FIFO 64 mots, requête entre deux poussées | 446 086 | 0,69 |
| + double tampon | 446 086 | 0,69 |
| + FIFO 256 mots | 446 086 | 0,69 |
| **+ requête émise pendant la poussée** | **359 579** | **0,86** |

➡️ **La latence mémoire était le seul facteur** : ni la taille de la FIFO ni le
double tampon ne changeaient quoi que ce soit tant que la requête suivante
n'était pas émise *avant* la fin de la poussée. Une fois le recouvrement en
place, la chaîne délivre 0,86 événement par cycle, soit 86 % de la capacité du PE
(le reste est le coût des changements de source : 64 transitions, chacune avec sa
lecture de table).

## 4. Synthèse

| Bloc | ALMs | M20K | DSP | fmax |
|---|---|---|---|---|
| `event_pe` (rappel) | 176 | 5 | **0** | 112,5 MHz |
| **`event_reader`** | **1 202** | 4 | **0** | **109,9 MHz** |
| **Une voie complète** | **1 378** | 16 | **0** | ~110 MHz |

Le lecteur coûte **sept fois plus de logique que le PE** : arithmétique d'adresses
32 bits, décodeur d'activations, lecture de table, contrôle de FIFO et machine à
états. C'est le prix du chemin mémoire — et il était invisible tant qu'on ne
regardait que l'unité de calcul.

## 5. Roofline corrigée d'une carte

À 110 MHz, une voie délivre 110 M événements/s. Pour saturer les 9,66 Go/s de
DDR3 (2 octets par événement, soit 4,83 G événements/s) il faut **44 voies** :

| | 44 voies |
|---|---|
| Logique | 60 632 ALMs — **35 %** de la puce |
| Mémoire embarquée | 704 M20K — **35 %** |
| DSP | **0** |
| Débit | 4,83 G événements/s (limité par la DDR3) |

⚠️ **Correction par rapport à l'estimation précédente** : j'avais annoncé 27 voies
et 3 % de la logique en ne comptant que les PE. Avec le lecteur, c'est 44 voies et
**35 % de la puce**. La conclusion de fond ne change pas — une carte ≈ un CPU
20 cœurs — mais le coût matériel réel est dix fois plus élevé que ce que laissait
croire le seul PE.

## 6. Ce qui reste ouvert

1. **La fréquence est limitée par le lecteur** (110 MHz contre 177 pour le banc de
   32 PE seuls). J'ai testé l'hypothèse du chemin critique sur l'arithmétique
   d'adresses en pré-calculant `lists_ptr + (cur >> 2)` dans un registre : la
   fréquence **baisse** légèrement (106,4 au lieu de 109,9 MHz). Le chemin
   critique est donc ailleurs — probablement dans la logique d'état et de FIFO,
   pas dans l'addition 32 bits. Piste suivante : découper la machine à états ou
   sortir le comparateur d'occupation du chemin de commande mémoire.
2. **Le contrôleur DDR3 lui-même n'est pas écrit** : le modèle de simulation a une
   latence fixe et un débit idéal. Un vrai contrôleur (ou l'IP UniPHY de Quartus)
   a des banques, des rafraîchissements et des reprises ; c'est lui qui décidera
   du débit réel.
3. **Le chemin retour** (accumulateur → liste d'activations de la couche suivante)
   n'existe pas encore : c'est lui qui fermera la boucle d'inférence sur carte.

## 7. Reproductible

```bash
# image mémoire depuis le vrai modèle
python3 tools/pack_lists.py <modele.gguf> blk.0.ffn_gate.weight --sources 64 --out sim

# simulation de bout en bout (aucune licence)
export PATH=$HOME/iverilog/bin:$PATH
iverilog -g2012 -o /tmp/sim_rd rtl/event_reader.sv rtl/event_pe.sv \
    tb/ddr3_model.sv tb/tb_event_reader.sv && vvp /tmp/sim_rd

# synthèse
source tools/quartus_env.sh
quartus_sh --flow compile syn/reader/event_reader
```
