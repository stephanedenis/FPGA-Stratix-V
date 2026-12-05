# Multi-cartes : mise à l'échelle locale et externe

> Objectif : passer de 1 carte à 2 cartes dans `Hauru`, puis à 4, puis à des cartes
> déportées dans une autre machine. Ce document fixe les contraintes réelles (slots,
> voies PCIe, NUMA, liens 40G) et les architectures possibles.

## 1. Inventaire des slots du T7910 (relevé `dmidecode -t slot`, 2026-09-25)

| Slot | Type | Largeur | Occupation |
|------|------|---------|------------|
| Slot1 | PCIe 3 | x16 | NVMe MAP1602 (`02:00.0`) |
| Slot2 | PCIe 3 | x16 | **Quadro RTX 5000 n°1** (`03:00.0`) |
| Slot3 | PCIe **2** | **x4** | libre |
| Slot4 | PCIe 3 | x16 | **Quadro RTX 5000 n°2** (`04:00.0`) |
| Slot5 | PCI | court | libre (inutilisable) |
| **Slot1_CPU2** | PCIe 3 | **x16** | **carte Stratix V** (`a1:00.0`, NUMA node 1) |
| **Slot2_CPU2** | PCIe 3 | **x16** | **LIBRE** ← emplacement pour la 2ᵉ carte |

Deux root complexes distincts :
- **CPU1** (bus `00`–`7f`, NUMA node 0) : NVMe + les 2 GPU ;
- **CPU2** (bus `9f`–`ff`, NUMA node 1) : les 2 slots ×16 pour les cartes FPGA.

### Conséquences NUMA
- Les cartes FPGA sont sur le **node 1** → épingler les threads de transfert et allouer
  les buffers DMA sur le node 1 (`numactl --cpunodebind=1 --membind=1`), sinon on perd
  une partie du débit PCIe en traversant le QPI.
- Les GPU sont sur le node 0 → tout échange GPU↔FPGA traverse le QPI (≈ 2×16 GT/s).

## 2. Voies PCIe disponibles

- Xeon E5-2687W v3 : **40 voies Gen3 par socket**, soit **80 au total**.
- La carte consomme **x8** (un Hard IP) — le port amont du slot est ×16.
- **Bifurcation x8x8 : non démontrée sur le T7910.** Sur un T3600 et un PowerEdge R720,
  aucun des deux endpoints n'apparaissait. Test à faire (cf. §5) avant d'espérer
  exploiter les deux Hard IP sur une même carte.
- Sans bifurcation : **1 endpoint x8 par carte = 6,5 Go/s par carte** (mesuré).

### Capacité locale réaliste

| Config | Emplacements | Débit PCIe agrégé | Remarque |
|--------|--------------|-------------------|----------|
| 1 carte | Slot1_CPU2 | 6,5 Go/s | état actuel |
| **2 cartes** | Slot1_CPU2 + Slot2_CPU2 | **13 Go/s** | recommandé, aucun compromis |
| 3 cartes | + Slot3 (x4 Gen2) | 13 + 2 Go/s | la 3ᵉ carte est bridée à ×4 |
| 4 cartes | riser PLX PEX8747 | 13 + partagé | l'upstream ×16 du riser (≈ 15,75 Go/s) devient le goulot |

> Un riser à switch PLX **PEX8747** permet de mettre plusieurs cartes derrière un seul
> slot ×16. Vérifier que ses slots aval sont **câblés ×16** (beaucoup ne le sont qu'en ×8),
> ce qui permettrait alors la bifurcation x8x8 par le switch.

## 3. Topologie GPU (corrigée)

| Lien | Débit | Commentaire |
|------|-------|-------------|
| NVLink (GPU0↔GPU1) | **25,781 Go/s par lien**, 1 lien par GPU | **mesuré** (`nvidia-smi nvlink -s`) |
| PCIe Gen3 ×16 | ≈ 12–13 Go/s utiles | |
| PCIe Gen3 ×8 (carte FPGA) | **6,5 Go/s** | mesuré par Jan Marjanovic |
| QSFP+ 40GbE | ≈ 4,8 Go/s utiles | |

**Hiérarchie réelle : NVLink > PCIe ×16 > QSFP+ 40G ≈ PCIe ×8.**
Conséquence : pour deux cartes **dans la même machine**, le ring 40G n'apporte rien en
débit (4,8 < 6,5 Go/s) — il n'a de sens que **pour des cartes déportées**, ou comme banc
d'essai du ring avant de sortir les cartes du châssis.

## 4. Architectures de distribution de charge

### A. Data-parallel (le plus simple, à faire en premier)
Chaque carte exécute **son propre jeu de données** ; aucune communication inter-cartes.
- 2 cartes = 2× le débit sur des charges indépendantes (batch de requêtes, partitions de graphe).
- C'est déjà utile pour NIPADA : le graphe v35 complet (1753 nœuds) se partitionne, et
  K1 (L2 distance) est massivement parallèle par paires.
- **Aucun besoin du ring.** C'est la première étape à valider avec la 2ᵉ carte.

### B. Tensor-parallel / modèle partitionné (nécessite l'interconnexion)
Chaque carte détient une **partie des données/du modèle** et les sommes partielles
circulent.
- Sur 2 cartes **locales** : utiliser le **PCIe P2P** ou un aller-retour par l'hôte
  (13 Go/s agrégés) plutôt que le 40G.
- Sur cartes **déportées** : le ring QSFP+ devient la seule option → c'est là que
  l'architecture anneau se justifie.

### C. Ring 40G (préparation)
- Chaque carte a **exactement 2 ports QSFP+** : un pour l'entrée, un pour la sortie.
- Câblage : **DAC 40GBASE-CR4 passif** (QSFP+ vers QSFP+, 1–3 m) pour les liaisons courtes ;
  SR4 + fibre MTP au-delà.
- Refclk disponible : `CLK_QSFP_OSC` = **644,53125 MHz** (période 1,551 ns, `PIN_T7/T6`).
- ⚠️ **Aucun exemple public d'utilisation des QSFP+ sur cette carte.** C'est le principal
  risque technique : prévoir un test de lien (PRBS / compteur) avant toute architecture
  qui en dépend.

## 5. Tests à faire lors de l'ajout de la 2ᵉ carte

1. Insérer la carte dans **Slot2_CPU2**, vérifier `lspci -d 1414:` → **2 entrées** attendues
   (une par carte), chacune en **Gen3 ×8**.
2. Vérifier la **bifurcation** : programmer un design avec les **deux** Hard IP
   (`LD_PRELOAD` du hack) → si `lspci` montre **4 entrées** (2 par carte), la bifurcation
   fonctionne ; sinon, s'en tenir à un endpoint par carte.
3. Mesurer le débit DMA par carte **en parallèle** (`pp_sp_test` sur les deux) : attendu
   ≈ 6,5 Go/s chacun ; vérifier qu'il n'y a pas d'effondrement (QPI, IOMMU).
4. Épingler la mémoire/threads sur le **node 1** et refaire la mesure.
5. Brancher un **DAC QSFP+ entre les deux cartes** et valider un lien (test de lien
   transceiver, puis compteur incrémental de bout en bout).

## 6. Mise à l'échelle externe

- Une carte dans une **autre machine** = un nœud de plus dans l'anneau (QSFP+).
- Prévoir un **protocole de trame** minimal : en-tête (nœud source, destination, type),
  CRC, crédits par lien, et un mécanisme de *store-and-forward* vs *cut-through*.
- Le ring impose un **ID de nœud** par carte (strapping en flash ou registre écrit par le
  driver).
- Dimensionnement indicatif du ring à 4 nœuds : 4,8 Go/s utiles par lien ; le trafic
  d'activations typique (quelques centaines de Ko par itération) reste très en dessous du
  débit — **le ring n'est quasi jamais le goulot**, c'est la DDR3 (9,7 Go/s) qui l'est.

## Voir aussi

- [`projet-pcie-auto.md`](projet-pcie-auto.md) — multi-largeur et repli inerte.
- [`projet-pcie-x1.md`](projet-pcie-x1.md) — bitstream x1 pour les slots PCH.
- [`equipment-rig/docs/pcie-slots.md`](https://github.com/stephanedenis/equipment-rig/blob/main/docs/pcie-slots.md) — les 3 PEG + 5 PCH du rig GW-B856D.
- [`equipment-rig/docs/stratix-pcie.md`](https://github.com/stephanedenis/equipment-rig/blob/main/docs/stratix-pcie.md) — placement des cartes dans le rig.
