# PE événementiel sur Stratix V — premiers résultats matériels

Première brique de RTL du projet : l'unité de calcul qui exécute
`acc[adresse] += x × poids` à partir d'un flux d'événements, **sans aucun
multiplieur**. Vérifiée en simulation sur les données réelles du modèle, puis
synthétisée sur la vraie puce.

Machine : Quartus Prime Standard 21.1.1, device **5SGSMD5K1F40C1** (Stratix V GS,
celui de la carte Storey Peak).

---

## 1. Vérification : 308 919 événements réels, aucune divergence

Le flux de test n'est pas synthétique : `tools/gen_events.py` lit le GGUF de
Qwen2.5-0.5B, quantifie `blk.0.ffn_gate.weight` exactement comme le moteur
logiciel (int8, une échelle par ligne de sortie) et écrit les listes par source
au format matériel. Le banc de test compare l'accumulateur du RTL à celui calculé
en logiciel **avec la même arithmétique**.

| Sources | Mots | Résultat |
|---|---|---|
| 1 | 4 837 | ✅ aucune divergence |
| 2 | 9 667 | ✅ |
| 4 | 19 335 | ✅ |
| 16 | 77 275 | ✅ |
| **64** | **308 919** | ✅ **aucune divergence**, 4 864 destinations |

Simulateur : **iverilog 13.0, construit depuis les sources** (flex 2.6.4 puis
iverilog, dans `$HOME`). Aucune licence n'est nécessaire — c'est ce qui débloque
la vérification, Questa étant toujours en attente de sa licence.

### Format matériel retenu

Un mot de 16 bits par événement : `{valeur[15:8], écart[7:0]}` avec écart ∈
[1, 255]. Un varint en flux d'octets obligerait à réassembler des octets à cheval
sur les mots (file d'octets + barrel shifter sur le chemin critique) ; ici le cas
courant — 99,2 % des événements d'un modèle dense ont un écart de 1 — se décode
en **un cycle**, et les grands sauts passent par une échappatoire explicite :
`{valeur, 0}` suivi de l'écart sur 24 bits (16 bas, 8 hauts). L'origine des
adresses est **−1**, ce qui garantit un écart toujours ≥ 1 et réserve la valeur 0
à l'échappement.

### Propriété qui simplifie tout

Dans une liste, les adresses sont **strictement croissantes**. Le pipeline
d'accumulation (lecture BRAM → addition → écriture) ne présente donc jamais de
dépendance lecture-après-écriture : **1 événement par cycle, sans logique de
contournement, sans bulle, sans arbitrage**.

### Quatre bugs trouvés par la simulation

Tous invisibles à la lecture, tous corrigés :

1. **Lecture BRAM enregistrée deux fois** : la donnée sortait un étage après le
   produit qu'elle devait accompagner. L'adresse est maintenant présentée
   directement au port de lecture synchrone.
2. **`a2_q` continuait d'avancer après l'armement de `v3_q`** : chaque valeur
   partait à l'adresse de l'événement **suivant**. Symptôme : l'adresse 0 ne
   recevait jamais rien. Corrigé par un troisième étage d'adresse et un résultat
   enregistré.
3. **`x_load` perdait la priorité** face à un événement tombant le même cycle :
   la liste suivante repartait de l'adresse précédente (première destination à
   4864 au lieu de 0). L'adresse de l'événement étant calculée combinatoirement
   avant la remise à l'origine, aucune donnée n'est perdue : `x_load` gagne.
4. **La valeur n'était pas mémorisée** dans le cas d'échappement : elle était
   relue dans le mot suivant, qui ne porte que l'écart.

## 2. Synthèse : ce que coûte la contrainte « aucun DSP »

| | ALMs | Registres | DSP | M20K | fmax |
|---|---|---|---|---|---|
| PE, **décalages + additions** | **176** | 220 | **0** | 5 | **112,5 MHz** |
| PE, avec multiplieur | 115 | 220 | 1 | 5 | 112,2 MHz |

➡️ La contrainte du CDC coûte **+61 ALMs par PE (×1,53)** et **pas un hertz** :
le chemin critique n'est pas le multiplieur. Sur 1 590 DSP et 172 600 ALMs, cela
ne change rien au nombre de PE installables — et l'argument « aucun DSP » est
donc vérifié sans pénalité de fréquence.

## 3. Banc de 32 PE

| | Valeur |
|---|---|
| ALMs | **6 498** (4 % de la puce), soit ~203 par PE |
| Registres | 7 845 |
| Mémoire | **384 M20K** (19 %), 12 par PE — banc de 8192 × 24 bits |
| DSP | **0** |
| **fmax** | **177 MHz** |
| Débit | 1 événement/cycle/PE → **5,7 G événements/s** pour 32 PE |

Configuration : chaque PE a **son propre banc**, et un arbre d'addition fait la
réduction finale. Les PE ne partagent pas l'accumulateur — c'est la conclusion
directe du moteur logiciel, où partager un grand accumulateur entre plusieurs
workers faisait effondrer le débit dès que les événements étaient épars.

> Détail méthodologique : une première synthèse avec les entrées en **broches
> virtuelles** donnait 1 841 ALMs pour 32 PE — Quartus traite les broches
> virtuelles comme des constantes et **fusionnait les PE identiques**. Il faut une
> source d'événements interne réelle (ici un LFSR par PE) pour mesurer la logique.
> C'est aussi exactement ce qu'il faudra pour l'auto-test sur carte, sans lecteur
> DDR3.

## 4. Combien de PE pour saturer une carte ?

| Ressource | Limite |
|---|---|
| ALMs (172 600 ÷ 203) | 850 PE |
| M20K (2 014 ÷ 12) | **167 PE** |
| DSP | non limitant (0 utilisé) |
| **DDR3 : 9,66 Go/s ÷ 2 octets/événement** | **27 PE** |

➡️ **La carte sature sa propre mémoire DDR3 avec 27 PE** — soit 3 % de la
logique et 16 % de la mémoire embarquée. Au-delà, ajouter des PE ne sert à rien :
le flux d'événements ne suit pas.

| | Débit |
|---|---|
| 27 PE à 177 MHz | **4,8 G événements/s** (limité par la DDR3) |
| 32 PE (mesuré en synthèse) | 5,7 G événements/s si le flux suivait |
| RTL vérifié | PE unitaire **et** arbre de réduction ✅ |
| CPU mesuré (20 cœurs, 16 threads) | **3,9 G événements/s** |

## 5. Ce que ça dit, et ce que ça ne dit pas

**Acquis :**
1. L'unité fonctionne sur des données réelles, à l'identique du modèle logiciel.
2. **Aucun DSP** : la contrainte du CDC est tenue, et elle ne coûte pas de
   fréquence.
3. Une carte sature sa DDR3 avec **3 % de sa logique** — le reste de la puce est
   disponible pour autre chose (ou pour d'autres modèles).

**Ce que ça ne dit pas encore :**
1. **Le facteur limitant d'une carte est sa mémoire, pas sa logique.** Une carte
   ≈ 4,8 G événements/s ≈ un CPU 20 cœurs. Le gain n'est donc pas la cadence
   brute : il est dans le **watt par événement** (une carte Stratix V GS consomme
   quelques dizaines de watts contre 270 W pour ce CPU) et dans la **mise à
   l'échelle par cartes** (QSFP+), pas dans la puce seule.
2. Le chemin de données mémoire (lecteur DDR3 → flux d'événements) **n'est pas
   écrit** : c'est lui qui décidera du débit réel, pas le PE.
3. ~~La réduction multi-PE n'est pas encore simulée~~ → **vérifiée** :
   `tb/tb_event_engine.sv` pilote deux PE avec le même flux (la réduction doit
   valoir 2× l'accumulation attendue) puis un seul (1×), sur les 8 premières
   adresses. ✅

## 6. Reproductible

```bash
# simulation (aucune licence)
export PATH=$HOME/iverilog/bin:$PATH
python3 tools/gen_events.py <modele.gguf> blk.0.ffn_gate.weight --sources 64 --out sim/
iverilog -g2012 -o /tmp/sim_pe rtl/event_pe.sv tb/tb_event_pe.sv && vvp /tmp/sim_pe
iverilog -g2012 -o /tmp/sim_eng rtl/event_engine.sv rtl/event_pe.sv tb/tb_event_engine.sv \
    && vvp /tmp/sim_eng        # banc multi-PE + arbre de réduction

# synthèse
source tools/quartus_env.sh
quartus_sh --flow compile syn/event_pe_dsp0      # PE seul, sans DSP
quartus_sh --flow compile syn/eng/event_engine   # banc de 32 PE
```
