## Device — Stratix V GS `5SGSKF40I3LNAC` (Microsoft Storey Peak)

### Identification

| Champ | Valeur |
|-------|--------|
| Famille | Stratix V GS |
| Référence exacte | `5SGSKF40I3LNAC` |
| QSF device (synthesis) | `5SGSMD5K1F40C1` (ref design Microsoft) |
| PCIe | Gen3 ×8 (1 HIP actif sur T3600 sans bifurcation BIOS) |
| JTAG | USB-Blaster II (groupes `plugdev` requis) |

### Ressources (Stratix V GS D5)

| Ressource | Quantité |
|-----------|---------|
| ALMs | ~622 000 |
| Registres | ~2.5M |
| DSP (18×18) | ~256 blocs |
| M20K BRAM | ~2 567 blocs (50 Mb) |
| Transceiver | 66× 12.5 Gbps |

### Outils requis

| Outil | Version | Chemin |
|-------|---------|--------|
| Quartus Prime Pro | 26.1.0 Build 110 | `~/altera_pro/26.1/quartus/bin/` |
| Questa FSE | 2025.3 (Sep 2025) | `~/altera_pro/26.1/questa_fse/bin/` |
| cocotb | 2.0.1 | `pip install cocotb --break-system-packages` |

### Setup PATH (`~/.bashrc`)

```bash
export QUARTUS_ROOTDIR=$HOME/altera_pro/26.1/quartus
export PATH=$QUARTUS_ROOTDIR/bin:$HOME/altera_pro/26.1/questa_fse/bin:$PATH
```

### JTAG / udev

```bash
# Ajouter l'utilisateur au groupe plugdev (fait une fois)
sudo groupadd plugdev
sudo usermod -aG plugdev $USER
sudo udevadm control --reload-rules && sudo udevadm trigger
# Vérifier : jtagconfig → doit identifier 5SGSKF40I3LNAC
```

### Notes spécifiques Storey Peak

- **2e PCIe HIP** : nécessite `LD_PRELOAD=sv_second_pcie_hip.so` si besoin
- **Factory bitstream** : sauvegarder AVANT tout via JTAG (SFL ou Active Serial)
- **Bifurcation BIOS T3600** : pas de bifurcation → seul le 1er slot x8 actif
- **Multi-cartes** : riser PLX PEX8747 (~30 € eBay) pour ×4 cartes via 1 slot PCIe

### Plan bringup physique (dès réception de la carte)

```
Jour 1 — JTAG check
  jtagconfig → identifie 5SGSKF40I3LNAC
  Sauvegarde factory bitstream
  Premier "Hello LED" via reference design Microsoft

Jours 2-5 — Adapter reference design
  Remplacer DEVICE 5SGSMD5K1F40C1 → 5SGSKF40I3LNAC dans QSF
  Compiler otma_bringup → programmer via USB JTAG

Semaines 2-4 — Kernels NIPADA
  Kernel 1 : batch V14 L2 distance (pipeline 1 paire/cycle, DSP)
  Kernel 2 : Bellman-Ford graphe complet v35 (1753 nœuds, 19967 arêtes)
  Host driver : Python ctypes ou OpenCL pour échange hôte↔FPGA
```
