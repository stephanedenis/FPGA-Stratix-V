# Dépôt `FPGA-Stratix-V` — résumé technique (8 pages)

> Document écrit le 02/10/2026, après lecture exhaustive du dépôt. Convention :
> **[M] = MESURÉ** (rapport de synthèse, journal de simulation ou fichier de données du
> dépôt) ; **[D] = DÉCLARÉ** (commentaire, README ou document, non recalculable depuis un
> artefact) ; **[E] = ESTIMÉ / recalculé** à partir du code ou d'un chiffre sourcé.
>
> Les bases internes Quartus (`.cdb`, `.hdb`, `.rdb`, `.ddb`, `.ammdb`, `.tdf` compilés,
> `.qdb`, `incremental_db/`) et les bitstreams `.sof` sont binaires : **non lus**. Tous les
> rapports **texte** (`.rpt`, `.summary`, `.flow.rpt`, `.qmsg`, `.smsg`, `.lpc.txt`,
> `.smp_dump.txt`, `.smart_action.txt`) ont été lus ou interrogés.

---

## 1. Ce qu'est le projet, en cinq lignes

1. **Objectif** : fournir la couche hardware (« kernels RTL NIPADA ») du projet
   Panini-Research — un **moteur d'événements** qui calcule `acc[adresse] += x × poids` à
   partir de listes compressées, plus deux kernels V14 (distance L2, plus court chemin sur
   graphe) (`README.md`).
2. **Carte cible** : Microsoft « Storey Peak » (Catapult v2), FPGA **Stratix V GS
   `5SGSKF40I3LNAC`** (pièce *custom* Microsoft, absente de la base Quartus), 4 Go DDR3,
   2 Hard IP PCIe Gen3 ×8, 2 ports QSFP+ 40GbE (`device/5SGSKF40I3LNAC.md`,
   `docs/carte-storey-peak.md`).
3. **Outil** : **Quartus Prime Standard 21.1.1 Build 850** — seule édition installée
   connaissant la famille `stratixv` ; compilation pour le part commercial
   `5SGSMD5K1F40C1` (`docs/toolchain.md` §1 et §7, `qsf/nipada_k1.qsf`).
4. **Vérification** : deux flux parallèles — **iverilog 13.0** sans licence pour le moteur
   d'événements (`sim/Makefile`, `tb/tb_event_pe.sv`, `tb/tb_event_reader.sv`) et
   **cocotb 2.0.1 + Questa FSE 2025.3** pour les kernels V14 (`tb/Makefile`,
   `tb/tb_v14_l2_distance.py`, `tb/tb_v14_graph_dijkstra.py`).
5. **But affiché** : sortir du « ça simule » et donner des chiffres **réels** de silicium
   (Fmax, ALM, DSP, M20K, temps de compilation) sur la vraie puce
   (`docs/rapport-pe-evenementiel.md`, `README.md` §« Résultats §372 »).

---

## 2. Architecture matérielle — d'après le code RTL

Tous les modules sont en SystemVerilog, horloge unique `clk`, reset asynchrone actif bas
`rst_n`, `timescale 1ns/1ps`. Il n'existe **aucun** top-level d'intégration dans le dépôt :
chaque projet Quartus prend un module comme entité racine (`qsf/nipada_k1.qsf`,
`syn/eng/event_engine.qsf`, `syn/reader/event_reader.qsf`).

| Module | Rôle | Paramètres (défauts du code) | Interface principale | Source |
|---|---|---|---|---|
| `v14_l2_distance` | Kernel 1 : distance L2 au carré entre deux vecteurs V14 | `DIMS=14`, `W_IN=16`, `W_SQ=32`, `LATENCY=2` | `i_vec_a`/`i_vec_b` (14×16 bits), `i_valid`, `i_tag[31:0]` → `o_dist_sq[31:0]`, `o_valid`, `o_tag` | `rtl/v14_l2_distance.sv` |
| `v14_graph_dijkstra` | Kernel 2 : plus court chemin (Bellman-Ford en fait) | `N_NODES=107`, `N_EDGES=133`, `W_NODE=8`, `W_DIST=24`, `W_WGHT=14`, `INF=24'hFFFFFE` | `i_source[7:0]`, `i_start` → `o_dist[0:106]` (24 bits), `o_valid` | `rtl/v14_graph_dijkstra.sv` |
| `event_pe` | Unité de calcul événementielle (AER) | `ACC_AW=12`, `ACC_W=24`, `USE_DSP=0` | flux `s_data[15:0]`/`s_valid`/`s_ready`, `x[7:0]`/`x_load`, `clear`, `rd_addr`/`rd_data`, `n_events`, `n_escapes` | `rtl/event_pe.sv` |
| `event_engine` | Banc de N PE + arbre de réduction | `N_PE=8`, `ACC_AW=13`, `ACC_W=24`, `USE_DSP=0`, `SYNTH=0` | flux par PE (`s_data_flat`, `s_valid`, `x_flat`, `x_load`), `clear`, `red_en`/`red_addr` → `red_sum` | `rtl/event_engine.sv` |
| `event_reader` | Lecteur de listes mémoire → trains d'événements | `AW=32`, `BURST=8`, `FIFO_AW=8`, `PHASE=0`, `N_READER=1` | maître mémoire 64 bits (`mem_addr`, `mem_read`, `mem_rdata`, `mem_rvalid`), flux `ev_data`/`ev_valid`/`ev_ready`, `x`/`x_load` | `rtl/event_reader.sv` |

### 2.1 `v14_l2_distance.sv` — Kernel 1 (distance L2)

Quatre-vingt-quatre lignes. Pour chacune des `DIMS=14` dimensions, un unique `always_ff`
calcule `diff[d] = a[d] − b[d]` (17 bits signés), l'élève au carré dans `sq[d]` (32 bits,
« inféré sur DSP » d'après le commentaire), puis additionne les 14 carrés dans `o_dist_sq`.
`valid_pipe[LATENCY-1:0]` et `tag_pipe` transportent `i_valid` et `i_tag`.

**Contradiction interne** : l'en-tête annonce « pipeline 3 étages » et « **latence réelle :
2 cycles** (diff[T] → sq[T+1] → sum/out[T+2]) ». Or la somme est écrite dans le **même**
`always_ff` que `sq[d]` : elle consomme les valeurs **précédentes** de `sq`, donc une entrée au
cycle *T* ressort au cycle *T+3* [E, recalculé sur `rtl/v14_l2_distance.sv`]. `o_valid` subit
le même retard, donc **donnée et fanion restent alignés**, mais la latence vaut 3, pas 2. Le
testbench utilise `LATENCY = 16` (`tb/tb_v14_l2_distance.py`), ni la valeur du paramètre (2), ni
la latence recalculée (3). Entrée Q0.16, sortie Q4.28 sur 32 bits ; aucun `o_ready` : la source
ne peut pas ralentir le DUT.

### 2.2 `v14_graph_dijkstra.sv` — Kernel 2 (Bellman-Ford)

Malgré son nom, le module implémente **Bellman-Ford**, pas Dijkstra (« Dijkstra nécessite une
file de priorité — coûteux en FPGA »). Trois ROM COO sont chargées par `$readmemh`
(`MEM_SRC`, `MEM_DST`, `MEM_WGT`, défaut `../sim/graph_sub334_{src,dst,wgt}.mem`). Les
distances `d_bf[0:106]` sont un tableau de **registres** (24 bits), pas une RAM. La FSM a
4 états : `S_IDLE` → `S_INIT` (1 cycle) → `S_RELAX` → `S_DONE` (copie vers `o_dist`,
`o_valid=1`). En `S_RELAX`, **une arête est relâchée par cycle, dans un seul sens** : le code
alterne `relax_dir` pour couvrir les arêtes non orientées (2 cycles par arête), et la boucle
s'arrête quand `iter_cnt == N_NODES-1`.

- Latence annoncée : `N_NODES × 2 × N_EDGES = 28 462` cycles à 200 MHz ≈ 0,14 ms [D].
- Latence **recalculée** : 106 itérations × 2 × 133 cycles + 1 (`INIT`) + 1 (`DONE`) =
  **28 198 cycles** ≈ 141 µs à 200 MHz [E, `rtl/v14_graph_dijkstra.sv`] ; l'en-tête compte
  `N_NODES` itérations au lieu de `N_NODES−1`.

Deux observations : le commentaire annonce une « saturation pour éviter overflow » mais
**aucune saturation n'est codée** (seule la sentinelle `INF` est propagée) ; et `o_dist` est un
*unpacked array* sur port, contrainte d'accès cocotb signalée dans `docs/bellman_ford_rtl.md`.

**Aucun rapport de synthèse pour ce module n'existe dans le dépôt** (voir §3 et §7).

### 2.3 `event_pe.sv` — unité de calcul événementielle

Deux cent quarante-cinq lignes. Un événement = `{valeur[15:8], écart[7:0]}`, écart ∈ [1, 255] ;
`{valeur, 8'h00}` est une **échappatoire** : l'écart sur 24 bits suit dans les **deux** mots
suivants, la valeur restant celle du mot d'échappement. L'origine d'adresse est **−1**
(`addr_q <= 32'hFFFF_FFFF` sur `x_load`), ce qui garantit un écart ≥ 1 et réserve 0 à
l'échappement.

- Produit `x × valeur` **sans multiplieur** par défaut (`USE_DSP=0`) : sept additions
  conditionnelles `prod += xs <<< b` (`b<7`) et `prod −= xs <<< 7` pour le signe (24 bits).
  `USE_DSP=1` construit la variante à multiplieur, destinée à mesurer le coût de la contrainte.
- Décodeur à 3 états (`D_EVENT`, `D_ESC_LO`, `D_ESC_HI`) ; `x_load` est **prioritaire** sur
  l'événement du même cycle (bug historique : « première destination à 4864 au lieu de 0 »).
- Pipeline d'accumulation à 3 étages : lecture BRAM synchrone, addition, écriture. Les adresses
  étant strictement croissantes, aucune dépendance lecture-après-écriture : **1 événement/cycle**
  [D, commentaires du fichier].
- `clear` balaie `2^ACC_AW` cycles ; `s_ready = ~clr_busy` suspend le flux pendant l'effacement ;
  `busy = v1_q | v2_q | v3_q | clr_busy` ; `rd_data` est la sortie du port BRAM.

### 2.4 `event_engine.sv` — banc de PE et arbre de réduction

Instancie `N_PE` copies de `event_pe` en `generate`, chacune avec **son propre banc**
d'accumulateurs (les PE ne partagent pas l'accumulateur : c'est ce qui évite tout arbitrage).
La réduction est un **arbre d'addition combinatoire** sur des sorties de lecture enregistrées
(`rd_q[k]`, alignées par `red_en_q`) ; `red_sum` fait `ACC_W + $clog2(N_PE)` bits. `SYNTH=1`
remplace les entrées par **un LFSR par PE** car, sans source interne réelle, Quartus traite les
entrées comme des constantes et **fusionne les PE identiques** (commentaire : « 1 968 registres
pour 32 PE au lieu de 6 336 »). En `SYNTH`, `run = 1'b1` : le banc tourne en continu, ce n'est
pas un produit commandé par un hôte.

### 2.5 `event_reader.sv` — lecteur DDR3 → flux d'événements

Machine à états de **12 états** (`S_IDLE`, `S_WAIT`, `S_HDR`, `S_ACT_REQ`, `S_ACT_FILL`,
`S_ACT_DEC`, `S_TAB_REQ`, `S_TAB`, `S_XLOAD`, `S_LIST_REQ`, `S_LIST_FILL`, `S_DONE`) lisant
trois structures produites par `tools/pack_lists.py` :

1. **en-tête** de 4 mots de 64 bits à l'adresse 0 (magie `'QTRN'`, `n_src`, `n_out`,
   `act_words`, pointeurs `table_ptr`, `act_ptr`, `lists_ptr`) ;
2. **table des offsets** : un mot de 64 bits par source portant `{début, fin}` de sa liste ;
3. **liste d'activations** puis **listes de connexions**, mots de 16 bits compactés 4 par mot
   mémoire de 64 bits.

Dimensionnement : mot mémoire 64 bits (**4 événements par coup**), rafale `BURST=8` coups,
FIFO `2^FIFO_AW = 256` mots de 16 bits (« quatre fois la latence mémoire »). La FIFO est écrite
par lignes entières (`wcnt += 4`) et lue mot par mot (`rcnt += 1`). La requête suivante est
émise **pendant la poussée** (`S_LIST_FILL`) : c'est le recouvrement de latence revendiqué
comme gain principal. `PHASE`/`N_READER` répartissent les sources entre lecteurs sans arbitre.
`done` ne signale que la fin des **requêtes** : le testbench doit attendre `!busy && !ev_valid`
avant de lire le banc (`tb/tb_event_reader.sv`).

### 2.6 Ce qui n'est pas du RTL de carte

`tb/ddr3_model.sv` (74 lignes) est un **modèle comportemental** de DDR3 pour la simulation
(bus 64 bits, `BURST=8`, `LAT=24`, `WORDS=2^20`) ; son en-tête le dit : « Ce n'est pas un
contrôleur DDR3 ». Il n'y a **aucun contrôleur DDR3**, **aucune IP UniPHY**, **aucun DMA**,
**aucune IP PCIe** dans le dépôt.

---

## 3. Résultats MESURÉS (rapports Quartus)

Toutes les valeurs viennent des rapports de synthèse **présents sur disque** (non versionnés,
voir §6). Le device est partout `5SGSMD5K1F40C1`, famille Stratix V
(`syn/eng/output_files/event_engine.fit.rpt`). Cibles de période : **5 ns (200 MHz)** pour
`nipada_k1`, **4 ns (250 MHz)** pour `event_pe`, `event_engine` et `event_reader`
(`syn/event_pe.sdc`). La colonne « Fmax » reprend le panneau *Fmax Summary* de `quartus_sta`,
indépendant de la contrainte.

| Bloc (projet) | ALM | Registres | DSP | M20K | Fmax | Slack setup | Source |
|---|---|---|---|---|---|---|---|
| `nipada_k1` (`v14_l2_distance`) | 238 | 131 | 13 | 0 | **124,13 MHz** | **−3,056 ns** (période 5 ns) | `qsf/output_files/nipada_k1.fit.summary`, `.sta.rpt`, `.sta.summary` |
| `event_pe` `USE_DSP=0` | 176 | 285 | **0** | 5 | **112,52 MHz** | −4,887 ns (période 4 ns) | `syn/output_files_dsp0/event_pe_dsp0.fit.summary`, `.sta.rpt` |
| `event_pe` `USE_DSP=1` | 115 | 262 | 1 | 5 | **112,17 MHz** | −4,915 ns (période 4 ns) | `syn/output_files_dsp1/event_pe_dsp1.fit.summary`, `.sta.rpt` |
| `event_engine` (32 PE, `SYNTH=1`) | **6 498** | 7 845 | **0** | **384** | **177,09 MHz** | −1,647 ns (période 4 ns) | `syn/eng/output_files/event_engine.fit.summary`, `.sta.rpt` |
| `event_reader` (`N_READER=1`) | **1 176** | 2 286 | **0** | 4 | **106,42 MHz** | −5,397 ns (période 4 ns) | `syn/reader/output_files/event_reader.fit.summary`, `.sta.rpt` |

Détails et chiffres secondaires, tous [M] :

- **`nipada_k1`** : 548 / 864 pins (63 %), 0 bloc de mémoire, bitstream produit (`.done`
  horodaté `Fri Sep 25 13:42:26 2026`), *hold* slack **+0,147 ns** — le seul slack positif
  relevé dans tout le dépôt (`qsf/output_files/nipada_k1.sta.summary`).
- **`event_pe`** : 0 DSP exigé et obtenu. L'écart entre les deux variantes est **+61 ALM pour
  la version sans DSP** (176 − 115) [E, différence des deux rapports], pour **−0,35 MHz**
  (112,52 vs 112,17) [E].
- **`event_engine`** : 6 498 ALM dont **1 480 ALM comptés à cause des *virtual pins*** (mention
  du rapport), 2 959 virtual pins, 0 pin réel, 6 291 456 bits de RAM (= 384 × 16 384) : 32 PE
  et l'arbre de réduction tiennent dans **4 %** des ALM et **19 %** des M20K
  (`syn/eng/output_files/event_engine.fit.summary`).
- **`event_reader`** : 193 pins, 4 608 bits de bloc mémoire (4 M20K), un avertissement
  d'inférence de *latch* sur `wcnt`/`n_events` ligne 124, des objets « assignés mais jamais
  lus » (`n_src_q`, `n_act_q`, `list_lo_q`, `x_q`) et des pins `n_events[0]`/`n_events[1]`
  « bloqués à GND » — cohérent avec un compteur qui s'incrémente par pas de 4
  (`syn/reader/db/event_reader.map.qmsg`).

### 3.1 Temps de compilation et empreinte mémoire [M]

Source unique : la section « Flow Elapsed Time » de chaque `*.flow.rpt`.

| Projet | Analysis & Synthesis | Fitter | Total | CPU total | Mémoire crête | Source |
|---|---|---|---|---|---|---|
| `nipada_k1` | 00:00:07 | 00:03:33 | **00:04:09** | 00:11:22 | 3 963 Mo | `qsf/output_files/nipada_k1.flow.rpt` |
| `event_pe_dsp0` | 00:00:08 | 00:02:23 | 00:03:01 | 00:07:20 | 4 024 Mo | `syn/output_files_dsp0/event_pe_dsp0.flow.rpt` |
| `event_pe_dsp1` | 00:00:06 | 00:02:17 | 00:02:52 | 00:06:42 | 3 968 Mo | `syn/output_files_dsp1/event_pe_dsp1.flow.rpt` |
| `event_engine` (32 PE) | 00:00:17 | 00:04:40 | 00:05:39 | 00:21:31 | 4 445 Mo | `syn/eng/output_files/event_engine.flow.rpt` |
| `event_reader` | 00:00:09 | 00:02:42 | 00:03:24 | 00:10:43 | 4 029 Mo | `syn/reader/output_files/event_reader.flow.rpt` |

Le README annonce « ~5 min » pour `nipada_k1` [D, `README.md`] : le rapport donne 4 min 09 s
[M]. Le paramètre `NUM_PARALLEL_PROCESSORS 16` est présent dans tous les `.qsf`, mais
l'utilisation moyenne de processeurs relevée par Quartus reste faible (1,0 à 5,1 selon les
étapes), le Fitter étant la phase dominante.
### 3.2 Latences et débits

| Grandeur | Valeur | Nature | Source |
|---|---|---|---|
| Débit `event_pe` | 1 événement / cycle / PE | [D] | `rtl/event_pe.sv` |
| Latence `event_pe` | 3 étages (lecture→addition→écriture) | [D] | `rtl/event_pe.sv` |
| Latence `v14_l2_distance` | 3 cycles (recalculée) contre « 2 » annoncés | [E] | `rtl/v14_l2_distance.sv` |
| Latence `v14_graph_dijkstra` | 28 198 cycles ≈ 141 µs @200 MHz (recalculée) contre 28 462 / ~142 µs annoncés | [E] / [D] | `rtl/v14_graph_dijkstra.sv` |
| Débit lecteur (chaîne complète) | 0,86 évt/cycle ; 359 579 cycles (446 086 = 0,69 avant recouvrement) | [D] | `docs/rapport-lecteur-ddr3.md` |
| 32 PE à 177,09 MHz | 5,67 G événements/s | [E] | `syn/eng/output_files/event_engine.sta.rpt` |
| DDR3 lecture / écriture | 9 662 Mo/s / 7 816 Mo/s | [M] hors dépôt (blog cité) | `docs/carte-storey-peak.md` §3 |
| PCIe x8 (un Hard IP) | 6,5 Go/s ; 11–12 Go/s avec les deux | [M] hors dépôt (blog cité) | `docs/journal-bringup.md` §6 |
| NVLink GPU↔GPU | 25,781 Go/s par lien | [M] sur la machine `Hauru` | `docs/journal-bringup.md` §3 |

**Chiffres explicitement absents du dépôt** : aucune mesure de Fmax ni de ressources pour
`v14_graph_dijkstra` (aucun rapport, aucun projet compilé) ; aucune mesure pour une « voie
complète » lecteur + PE intégrée ; aucun débit DDR3 mesuré **sur cette carte par ce projet**
(les 9,66 Go/s viennent de la série de blogs citée) ; aucune consommation électrique ; aucune
mesure de lien QSFP+ ; aucune trace de programmation FPGA sur la carte.

---

## 4. Vérification : ce que les testbenches couvrent, et ce qu'ils ne couvrent pas

| Banc | Ce qu'il couvre | Ce qu'il ne couvre pas | Source |
|---|---|---|---|
| `tb/tb_event_pe.sv` | Échappement dirigé (saut de 299 → `acc[299]`), `n_escapes`, puis **données réelles** : 64 sources, 4 864 destinations, comparaison de **tous** les accumulateurs au calcul logiciel | `clear`/`busy` en trafic ; *backpressure* (`s_valid` toujours haut) ; `USE_DSP=1` ; `ACC_AW=12` (le banc utilise 13) ; `x_load` pendant un état d'échappement | `tb/tb_event_pe.sv` |
| `tb/tb_event_engine.sv` | Arbre de réduction : 2 PE pilotés à l'identique (2×) puis 1 seul (1×), sur 8 adresses | `SYNTH=1` (banc en `SYNTH=0`) ; `N_PE` ≠ 2 ; accumulation sur 8 192 adresses (`ACC_AW=6`, 64 adresses seulement) | `tb/tb_event_engine.sv` |
| `tb/tb_event_reader.sv` | Chaîne complète `ddr3_model` → `event_reader` → `event_pe`, 4 864 destinations comparées ; sémantique de `done` correcte | `N_READER>1` / `PHASE≠0` ; l'**échappement** de la liste d'activations (jamais atteint : `pack_lists.py` écrit un écart de 1) ; vrai contrôleur DDR3 ; *backpressure* du PE | `tb/tb_event_reader.sv`, `sim/meta.txt` |
| `tb/tb_event_reader_dbg.sv` | Rien d'exploitable : **redéclare `module tb_event_reader`** (collision de nom) et référence des signaux **inexistants** (`rd.list_cur_q`) | Tout — obsolète, non compilable en l'état | `tb/tb_event_reader_dbg.sv` |
| `tb/tb_v14_l2_distance.py` | 16 836 paires oracle (JSON hors dépôt), erreur relative, R², perte de pipeline | N'a **jamais tourné jusqu'au bout** : le journal s'arrête sur une erreur de licence | `tb/tb_v14_l2_distance.py`, `tb/sim_build_k1/sim.log` |
| `tb/tb_v14_graph_dijkstra.py` | 10 sources, oracle Dijkstra Python, seuil 0,5 %, R² > 0,9999 | N'a **jamais tourné** (licence) ; lit `sim/graph_sub334_meta.json`, **absent du dépôt** | `tb/tb_v14_graph_dijkstra.py`, `tb/sim_build_k2/sim.log` |

### 4.1 État réel des journaux de simulation [M]

- `tb/sim_build_k1/sim.log` : compilation (`vlog`/`vopt`) **0 erreur**, puis
  « Unable to find the license file… Vsim is closing. **Error: Invalid license environment** ».
- `tb/sim_build_k2/sim.log` : « License server does not support this feature
  (**intelqsimstarter**) », « Invalid host » → `Error loading design`. `tb/qrun.log` est
  **vide (0 octet)** et ignoré par git.
- Aucun journal **iverilog** n'est versionné : les résultats « aucune divergence » du PE et du
  lecteur (`docs/rapport-pe-evenementiel.md`, `docs/rapport-lecteur-ddr3.md`) ne sont adossés à
  **aucun log du dépôt** [D]. Les résultats §371 du README (K1 « erreur max = 0,096 %, PASS » ;
  K2 « R²=1.000000, PASS ») sont **DÉCLARÉS** : aucun `results.xml`, aucun transcript ne les
  atteste.

### 4.2 Incohérences de données de test relevées

- `sim/meta.txt` a été **écrasé par le flux lecteur** (`tools/pack_lists.py`) alors que
  `sim/events.hex`, `sim/counts.hex` et `sim/xvals.hex` viennent du flux PE
  (`tools/gen_events.py`) : les clés `n_words` et `n_escapes` attendues par `tb_event_pe.sv`
  sont **absentes** de `sim/meta.txt`, et `n_events` y vaut **309 020** (mots de liste,
  bourrage compris) alors que `sim/events.hex` contient **308 919** lignes. `make sim` en
  l'état échouerait donc sur le compte d'événements [E, recalculé sur `sim/meta.txt`,
  `sim/events.hex`, `tb/tb_event_pe.sv`, `tools/pack_lists.py`].
- L'écart 309 020 − 308 919 = **101 mots** est le bourrage d'alignement `{valeur 0, écart 1}`
  ajouté par `tools/pack_lists.py` (boucle `while len(lists_w16) % LINE_WORDS`). Aucun
  échappement n'est présent dans les données (les 64 sources sont denses) : le décodeur
  d'échappement du lecteur n'est jamais exercé.
- `sim/meta.txt` déclare `n_src 64`, `n_out 4864`, `list_words 309020`, `mem_words 77339` —
  cohérent avec `sim/mem.hex` (77 339 lignes) et `sim/expect.hex` (4 864 lignes) [M].
- Les deux testbenches cocotb cherchent leurs données dans **`<dépôt>/sim/`**
  (`Path(__file__).parent.parent / "sim"`), alors que `tb/Makefile` ne fait que **vérifier**
  `NIPADA_SIM_DIR` (défaut `../../Panini-Research/nipada/fpga/sim`). Les fichiers
  `vectors_v14_l2.json` et `graph_sub334_meta.json` **ne sont pas dans le dépôt** : les deux
  tests échoueraient sur leur assertion d'entrée même avec une licence valide
  [E, `tb/tb_v14_*.py`, `tb/Makefile`].

---

## 5. Outillage et flux de build

### 5.1 Quartus

- **Édition** : Quartus Prime **Standard 21.1.1 Build 850** (`~/intelFPGA/21.1/quartus/bin`).
  Les éditions Pro 26.1 et Lite 23.1 installées **ne compilent pas** pour Stratix V (famille
  `stratixv` absente) — `docs/toolchain.md` §1, `tools/host_check.sh`.
- **Bibliothèques** : `tools/setup_compat_libs.sh` extrait `libnsl.so.1` et
  `libgthread-2.0.so.0` depuis openSUSE Leap 15.6 dans `~/fpga-compat` (sans `sudo`) ;
  `tools/quartus_env.sh` les ajoute au `LD_LIBRARY_PATH` et exporte `LM_LICENSE_FILE` /
  `SALT_LICENSE_SERVER`, avec contrôle du **HOSTID** contre `lmutil lmhostid`.
- **Licence** : évaluation 90 jours obtenue le 2026-09-25 pour le NIC `64006A551B60` (valide →
  **2026-12-24**), installée par `tools/install_license.sh`. La feature
  **`intelqsimstarter`** (ligne SSLC `SW-QUESTA`) **manque** : cause directe de l'échec de
  Questa (`docs/journal-bringup.md` §7).
- **Device** : la pièce réelle `5SGSKF40I3LNAC` n'existe pas dans la base Quartus ; tous les
  `.qsf` utilisent `5SGSMD5K1F40C1`. `docs/toolchain.md` §7 recommande `5SGSMD5K2F40I3L`
  (plus proche du silicium réel) mais **aucun fichier ne l'utilise** [M, grep des `.qsf`].
- **Flow** : `cp qsf/nipada_k1.qsf.template nipada_k1.qsf` puis
  `quartus_sh --flow compile nipada_k1` — le `.qpf` est versionné, le `.qsf` de travail non.

### 5.2 JTAG et programmation

- Chaîne validée le 2026-09-25 : FTDI **FT232H** embarqué (`0403:6014`), OpenOCD 0.12,
  IDCODE **`0x029070dd`**, IRLEN 10, sans `root` (`tools/jtag_scan.sh`,
  `docs/toolchain.md` §4). Aucun USB-Blaster sur la carte.
- Programmation prévue par **SVF** (`quartus_cpf -c design.sof design.svf` puis
  `tools/jtag_program_svf.sh`), en **SRAM de configuration** (volatile : le bitstream d'usine
  reste intact en flash). Le script porte la mention « ⚠️ **Non testé à ce jour** ».
- La **sauvegarde de la flash d'usine n'a pas été faite** (`device/5SGSKF40I3LNAC.md`,
  `docs/journal-bringup.md` §5bis).

### 5.3 Scripts et dépendances

| Script | Rôle | Remarque | Source |
|---|---|---|---|
| `tools/gen_events.py` | GGUF → `events.hex`, `expect.hex`, `xvals.hex`, `counts.hex`, `meta.txt` | importe `gguf_min` depuis `../../Qtrinet/src` : dépend d'un **autre dépôt** | `tools/gen_events.py` |
| `tools/pack_lists.py` | GGUF → image DDR3 `mem.hex` + `expect.hex` + `meta.txt` | même dépendance ; en-tête `'QTRN'` | `tools/pack_lists.py` |
| `tools/host_check.sh` | diagnostic hôte/carte (PCIe, slots, NVLink, USB, Quartus, licence, cocotb) | lecture seule | `tools/host_check.sh` |
| `jtag_scan.sh`, `jtag_program_svf.sh` | scan et programmation OpenOCD | le second n'est pas testé | `tools/*.sh` |
| `quartus_env.sh`, `setup_compat_libs.sh`, `install_license.sh` | environnement, libs, licence | contrôle HOSTID systématique | `tools/*.sh` |
| `fetch_reference_design.sh` | clone 3 dépôts communautaires dans `references/` (ignoré) | non exécuté ici | `tools/fetch_reference_design.sh` |

**Point de reproductibilité [M]** : le chemin GGUF par défaut de `sim/Makefile`
(`../../../Qtrinet/models/Qwen2.5-0.5B-Q8_0.gguf`) se résout en
`/home/stephane/Data13TB/stephane/Qtrinet/models/…`, **inexistant** ; le modèle réel est dans
`…/GitHub/Qtrinet/models/Qwen2.5-0.5B-Q8_0.gguf`. Les cibles `make data` / `make image`
échouent donc par défaut. Les données externes utiles existent dans
`../Panini-Research/nipada/fpga/sim/` (16 836 paires K1, graphe 107 nœuds / 133 arêtes,
10 sources oracle) mais **hors du dépôt**.

---

## 6. État du dépôt

### 6.1 Historique et propreté

- Branche unique `main`, **arbre de travail propre** avant l'ajout de ce document
  (`git status` : « nothing to commit »), **62 fichiers suivis**, **13 commits**.
- 12 commits datés du 2026-09-25/26, plus l'initial du **2026-05-28**
  (« Initial commit — §371 NIPADA Kernels 1+2 (simulation PASS) »).
- Derniers commits (du plus récent au plus ancien) : `73801af` « Lecteur : le chemin critique
  n'est pas l'arithmétique d'adresse » ; `722ca03` (lecteur DDR3) ; `86d343b` (banc multi-PE) ;
  `9296f46` (PE événementiel) ; `9f39302` et `4c1cc3b` (§372, synthèse Stratix V) ; puis la
  série outillage/licence/JTAG (`f151184`, `c2f74e8`, `d22b1b8`, `99c5caa`, `81a3cd2`,
  `a5bf139`).
- Le dernier commit est un **essai d'optimisation écarté** : pré-calcul de
  `lists_ptr + (cur >> 2)` → `106,4 MHz` au lieu de `109,9 MHz`, hypothèse rejetée, « version
  validée conservée » (message de `73801af`, `docs/rapport-lecteur-ddr3.md` §6).

### 6.2 Fichiers non suivis / ignorés (présents sur disque)

`qsf/nipada_k1.qsf` (généré depuis le template), `tb/qrun.log` (0 octet),
`tb/sim_build_k1/`, `tb/sim_build_k2/`, `syn/eng/{db,incremental_db,output_files}/`,
`syn/reader/{db,incremental_db,output_files}/`, `qsf/{db,incremental_db,output_files}/`,
`syn/{db,incremental_db}/`, `syn/output_files_dsp{0,1}/*.rpt|*.summary|*.smsg|*.sof`.
Autrement dit : **toutes les mesures du §3 sont dans des fichiers ignorés par git**
(`.gitignore` exclut `output_files/`, `db/`, `incremental_db/`, `*.rpt`, `*.summary`, `*.sof`) :
elles n'existent que sur la machine `Hauru`.

Incohérence inverse : quelques artefacts de sortie **sont** versionnés —
`syn/output_files_dsp{0,1}/event_pe_dsp{0,1}.{done,jdi,pin,sld}` — alors que `.gitignore`
exclut par ailleurs `output_files/` et `*.sof`.

### 6.3 Fini / en chantier

**Fini (adossé à un artefact)** : RTL des 5 modules ; testbench PE autovérifiant ; banc 2 PE +
arbre de réduction ; chaîne lecteur → PE sur image DDR3 simulée ; synthèse de `nipada_k1`,
`event_pe` (2 variantes), `event_engine` (32 PE) et `event_reader`, avec `.sof` pour chacun
(5 fichiers de ~25 Mo) ; documentation carte/outillage/bring-up ; licence d'évaluation ; chaîne
JTAG validée.

**En chantier / non fait** : aucun design ne **ferme le timing** (slack setup négatif partout) ;
`v14_graph_dijkstra` **jamais synthétisé** ; les deux testbenches cocotb **jamais exécutés** ;
contrôleur DDR3, IP PCIe, DMA et chemin retour (« accumulateur → activations de la couche
suivante ») **inexistants** ; aucun brochage (548 pins sans affectation sur `nipada_k1`,
`Critical Warning (169085)`) ; carte jamais programmée ; flash d'usine non sauvegardée ;
`tools/jtag_program_svf.sh` non testé ; `tb/tb_event_reader_dbg.sv` obsolète.

---

## 7. Limites et risques — ce que le dépôt ne prouve pas

1. **Les résultats de simulation « PASS » ne sont pas prouvés par le dépôt.** Aucun log
   iverilog n'est versionné, `tb/qrun.log` est vide, les journaux Questa s'arrêtent sur une
   erreur de licence (`tb/sim_build_k1/sim.log`, `tb/sim_build_k2/sim.log`). « Aucune
   divergence », « 0,86 évt/cycle », « R²=1.000000 », « erreur max 0,096 % » sont **déclarés**
   dans les documents, sans artefact reproductible.
2. **Le device compilé n'est pas la puce réelle** : mesures faites pour `5SGSMD5K1F40C1`
   (commercial C1, rapide) alors que la carte porte un `5SGSKF40I3LNAC` (industriel I3L).
   `docs/toolchain.md` §7 : « compiler pour un grade commercial plus rapide que la puce donne
   une analyse de timing **optimiste** ». Les Fmax du §3 sont des **bornes hautes**.
3. **Aucun design ne tient 200 MHz** (`qsf/nipada_k1.sdc`, `README.md`) : 124,13 MHz (K1),
   112,52 MHz (PE), 177,09 MHz (banc 32 PE), 106,42 MHz (lecteur). Le seul slack positif du
   dépôt est le *hold* de K1 (+0,147 ns).
4. **Divergences entre documents et rapports** (erreurs de documentation, pas des mesures) :
   - `device/5SGSKF40I3LNAC.md` annonce « 251 ALM, setup slack −2,762 ns → fmax ≈ 129 MHz »,
     alors que le rapport donne **238 ALM**, **−3,056 ns**, **124,13 MHz**
     (`qsf/output_files/nipada_k1.fit.summary`, `.sta.summary`) ; « 251 / 129 MHz / −2,762 »
     sont **absents du dépôt**.
   - `docs/rapport-lecteur-ddr3.md` annonce `event_reader` à **1 202 ALM / 109,9 MHz** et une
     « voie complète » à **1 378 ALM / 16 M20K**. Le rapport sur disque (horodaté
     `2026-09-26 09:41`, **avant** le commit `73801af` de 09:43 qui dit conserver la version
     validée) donne **1 176 ALM / 106,42 MHz / 4 M20K** ; la somme mesurée PE + lecteur est
     **1 352 ALM et 9 M20K**.
   - Le README annonce « ~5 min » de compilation (le flow donne 4 min 09 s) et
     `docs/rapport-lecteur-ddr3.md` « 309 020 événements » là où le fichier en contient
     308 919.
   - Le nombre d'**avertissements** K1 (« 6 » dans `README.md` et `docs/journal-bringup.md`)
     **n'est pas vérifiable** : le `flow.rpt` (136 lignes) n'a pas de table de messages, le
     `fit.rpt` contient 1 `Warning (15714)` et 1 `Critical Warning (169085)`, le `sta.rpt`
     4 `Critical Warning (332148)`. Le chiffre 6 est **déclaré**, non reproduit.
5. **Les mesures de débit mémoire et PCIe ne viennent pas de ce projet.** Les 9,66 Go/s DDR3,
   7,82 Go/s écriture, 6,5 Go/s PCIe x8 et 4,8 Go/s QSFP+ sont attribués à une série de blogs
   externe (`docs/carte-storey-peak.md` §3, `docs/journal-bringup.md` §6) ; seul le NVLink
   (25,781 Go/s) est présenté comme mesuré localement. Le **contrôleur DDR3 n'est pas écrit** :
   `tb/ddr3_model.sv` a une latence fixe et un débit idéal.
6. **Rien n'est vérifié sur la carte** : aucun design programmé (`tools/jtag_program_svf.sh`
   « non testé »), aucun brochage défini, flash d'usine non sauvegardée ; seul le scan JTAG est
   validé (IDCODE `0x029070dd`).
7. **Vérification incomplète par construction** : pas de test multi-lecteurs (`N_READER>1`), ni
   d'échappement côté lecteur, ni de *backpressure*, ni des configurations par défaut
   (`ACC_AW=12`, `N_PE=8`), ni de `USE_DSP=1` en simulation ; aucune vérification formelle, aucun
   test de régression automatisé (pas de CI).
8. **Fragilités de lecture dans le RTL** (sans les qualifier de bugs) : le compteur `n_events`
   du lecteur s'incrémente par pas de 4 (d'où « latch » et « pins bloqués à GND »), `wcnt` est
   assigné conditionnellement dans un `always_ff` (`Warning (10240)`), et le paramètre `LATENCY`
   de `v14_l2_distance` ne décrit pas la latence réelle de la chaîne de données.
9. **Risques de reproductibilité** : mesures dans des fichiers ignorés par git ; dépendance à
   deux autres dépôts (`Qtrinet` pour le GGUF, `Panini-Research` pour les oracles) ; chemin GGUF
   par défaut erroné dans `sim/Makefile` ; données `sim/` dans un état mixte ; testbench `_dbg`
   obsolète.
10. **Risque matériel documenté** : aucun exemple public d'utilisation des QSFP+ sur cette
    carte, bifurcation PCIe x8x8 non démontrée sur le T7910, refroidissement actif obligatoire
    (`docs/carte-storey-peak.md`, `docs/multicartes.md`).

---

## 8. Questions ouvertes et prochaines étapes

1. **Fermer le timing.** Le dernier commit écarte l'hypothèse de l'arithmétique d'adresses
   (`106,4` vs `109,9 MHz`) et pointe la « logique d'état et de FIFO ». Pistes écrites dans
   `docs/rapport-lecteur-ddr3.md` §6 : découper la machine à états, sortir le comparateur
   d'occupation du chemin de commande mémoire. Objectif : passer de 106–124 MHz à 200 MHz, ou
   acter une fréquence plus basse et recalculer la roofline.
2. **Rejouer les rapports avec le part industriel `5SGSMD5K2F40I3L`** (`docs/toolchain.md` §7)
   pour un timing réaliste plutôt qu'optimiste.
3. **Rendre les résultats reproductibles** : versionner un log iverilog (PE, lecteur), produire
   un `results.xml` pour les kernels cocotb, corriger le chemin `NIPADA_SIM_DIR`, régénérer
   `sim/` de façon cohérente (un seul flux à la fois), réparer `tb_event_reader_dbg.sv`.
4. **Débloquer la simulation des kernels** : obtenir la ligne SSLC `SW-QUESTA` (feature
   `intelqsimstarter`) ou basculer les kernels V14 sur iverilog.
5. **Synthétiser `v14_graph_dijkstra`** : aucun chiffre de ressources ni de Fmax n'existe ; le
   graphe complet v35 (`N_NODES=1753`, `N_EDGES ≈ 10000` selon `qsf/nipada_k2.qsf.template`,
   `≈ 19967` arêtes selon `docs/bellman_ford_rtl.md`) n'a jamais été tenté.
6. **Écrire le chemin mémoire réel** : contrôleur DDR3 (UniPHY) ou adaptation du design de
   référence (`tools/fetch_reference_design.sh`), puis vérifier le débit réel contre les
   0,86 évt/cycle revendiqués sur modèle idéal.
7. **Brocher et programmer** : affecter les 548 pins de `nipada_k1`, générer le SVF, tester
   `tools/jtag_program_svf.sh`, sauvegarder la flash d'usine avant toute écriture non volatile.
8. **Vérifier la montée en charge et l'intégration** : multi-lecteurs (`PHASE`/`N_READER`),
   projet Quartus lecteur + PE pour la Fmax et les ressources de la « voie complète » réelle,
   puis extrapolation du nombre de voies tenant sur la puce. Le protocole d'effacement/lecture
   (`clear`, `busy`, `rd_addr`) n'est piloté que par des testbenches : aucun hôte (driver PCIe)
   n'existe.
9. **Question ouverte non tranchée** : la cible « 200 MHz » des `.sdc` (`qsf/nipada_k1.sdc`,
   `qsf/nipada_k2.sdc`) n'est justifiée par aucune contrainte système documentée. Les horloges
   de carte connues sont 125 MHz (`CLK_125M`), 100 MHz (PCIe) et 644,53125 MHz (`CLK_QSFP_OSC`) :
   le 200 MHz est une hypothèse de conception, pas une horloge de la carte
   (`docs/carte-storey-peak.md` §3).

---

### Annexe — fichiers lus

**Suivis par git** : `README.md`, `.gitignore`, `device/*.md`, les 7 autres fichiers
`docs/*.md`,
les 5 `rtl/*.sv`, les 6 `tb/*.sv`/`*.py` + `tb/Makefile`, `sim/*` (Makefile, meta.txt et les
5 `.hex`), les 9 `tools/*`, `qsf/*.qsf*|*.sdc|*.qpf` et `syn/**/*.qsf|*.sdc|*.qpf`.
**Rapports et journaux (non suivis)** : tous les `output_files*/*.rpt|*.summary|*.flow.rpt|
*.smsg|*.pin|*.done|*.jdi|*.sld`, les `.lpc.txt|.smp_dump.txt|.smart_action.txt|*.qmsg` et
`altsyncram_*.tdf` des dossiers `db/`, `tb/sim_build_k{1,2}/*`, `tb/qrun.log` (0 octet).
**Hors dépôt, vérifiés** : `../Panini-Research/nipada/fpga/sim/*` et le GGUF de `Qtrinet`.
**Non lus (binaires)** : `.cdb`, `.hdb`, `.rdb`, `.ddb`, `.ammdb`, `.bpm`, `.idb`, `.logdb`,
`.kpt`, `.tdb`, `.hsd`, `.nvd`, `.sci`, `.qdb`, `.qpg`, `.qtl`, `incremental_db/` et les `.sof`.
