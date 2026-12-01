# Journal — chantier PCIe x1

> Journal versionné des sessions de développement du bitstream x1.
> Plan : [`projet-pcie-x1.md`](projet-pcie-x1.md) · Projet :
> [`../pcie_x1/`](../pcie_x1/README.md).

## Modèle de session

Copier ce bloc pour chaque session :

```text
## AAAA-MM-JJ — titre

- Carte : n° série / emplacement
- Hôte : Hauru | rig GW-B856D
- Slot : PEG0 | PCH x1 n°
- Design : commit / version Quartus
- Objectif :
- Commandes :
- Résultat :
- `lspci` / `LnkSta` / BAR :
- Mesures (W, °C, débit) :
- Échecs / retour arrière :
- Prochaine étape :
```

## 2026-12-01 — cadrage du chantier

- Aucune compilation ni programmation effectuée.
- Création du plan [`projet-pcie-x1.md`](projet-pcie-x1.md) et du squelette
  [`../pcie_x1/`](../pcie_x1/README.md).
- Constat matériel : 4 Storey Peak dans les 4 derniers slots PCH x1 du rig →
  pas de démarrage. Les cartes sont des endpoints x8 ; le rig a 3 slots CPU
  PEG + 5 slots PCH x1.
- Décision : commencer par un bitstream **x1 SRAM** (volatile), testé sur Hauru
  puis sur un slot PCH x1 du rig, avant toute écriture de la flash d'usine.
- Prérequis : licence Quartus valide jusqu'au 2026-12-24, sauvegarde SFL/EEPROM
  de la flash de configuration, redémarrage à chaud après programmation SVF.
