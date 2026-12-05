# Carte Microsoft « Storey Peak » — référence matérielle vérifiée

> Consolidation des connaissances sur la carte, vérifiées sur sources (constructeur,
> rétro-ingénierie publique) et par mesure sur la machine `Hauru` (T7910) le 2026-09-25.
> Tout ce qui n'est pas vérifié est explicitement marqué **[à vérifier]**.

## 1. Identité

| Champ | Valeur |
|-------|--------|
| Désignations | `X930613-001` (Microsoft), HP `X930613`, Microsoft `DAT6MTHUEB0`, « Storey Peak » |
| Variante | « Pikes Peak » = même carte en version PCIe seule (sans QSFP) |
| Type | SmartNIC / accélérateur FPGA (Catapult v2, Microsoft Azure) |
| FPGA | Altera **Stratix V GS** `5SGSKF40I3LNAC` — **pièce custom Microsoft** |
| Die de référence | `5SGSMD5` (D5), boîtier F40 (1517-FBGA, 40×40 mm), température industrielle |
| PCI ID | `1414:b100` et `1414:b101` (vendor = Microsoft) |
| Format | 111 mm × 168 mm, hauteur pleine, demi-longueur, **refroidissement actif obligatoire** |
| Date | ~2014, End of Life |

Sources : [TheRetroWeb](https://theretroweb.com/expansioncards/s/microsoft-azure-x930613-001-fpga-card),
[TechInfoDepot](https://techinfodepot.shoutwiki.com/wiki/Microsoft_Azure_X930613-001),
[série de blogs Jan Marjanovic](https://j-marjanovic.io/stratix-v-accelerator-card-from-ebay-part-8.html).

## 2. Ressources du FPGA (Stratix V GS D5)

| Ressource | Valeur **vérifiée** | Remarque |
|-----------|--------------------|----------|
| ALM | **172 600** | ≈ 457 000 LE équivalents |
| Blocs M20K | **1 963** | 20 Kb chacun → **39,9 Mb ≈ 4,9 Mo** de RAM embarquée |
| DSP 18×18 | **[à vérifier]** (ordre de 1 000+) | non utilisé par les kernels « zéro DSP » |
| Transceivers | **60** au total : **30 ≤ 12,5 Gbps** + **30 ≤ 6,5536 Gbps** | ⚠️ **aucun transceiver à 40 Gbps** |
| PLL | 20 | |
| I/O utilisateur | 696 max | |

> ⚠️ **Correction d'une erreur fréquente** : les chiffres « ~622 000 ALM / 2 567 M20K / 66
> transceivers » qui circulent (et figuraient dans la première version de
> `device/5SGSKF40I3LNAC.md`) ne correspondent **pas** au D5. Le D5 = 172 600 ALM, 1 963 M20K.

**Conséquence directe** : 4,9 Mo de RAM embarquée = ~19,6 M poids en 2 bits. Tout modèle ou
jeu de données sérieux vit en **DDR3**, pas en M20K.

## 3. Mémoires et E/S

| Interface | Détail | Débit |
|-----------|--------|-------|
| DDR3 | **4 Go**, DIMM 240 broches, **72 bits avec ECC**, 1600 MT/s | **9 662 Mo/s lecture / 7 816 Mo/s écriture** (mesuré, [blog part 6](https://j-marjanovic.io/stratix-v-accelerator-card-from-ebay-part-6.html)) |
| PCIe | Connecteur x16, **2 Hard IP PCIe Gen3 x8 distincts** (pièce custom) | **6,5 Go/s par interface**, **11–12 Go/s** avec les deux ([blog part 8](https://j-marjanovic.io/stratix-v-accelerator-card-from-ebay-part-8.html)) |
| Réseau | **2 × QSFP+ 40GbE** (SFF-8436) | 40GBASE-CR4/SR4 = **4 voies × 10,3125 Gbps** par port, ≈ 5 Go/s brut, ≈ 4,8 Go/s utiles |
| USB | **FTDI FT232H** sur connecteur USB-B (bracket), + 1 EEPROM de configuration | JTAG / UART / I2C / SPI |
| I2C | Chaîne I2C vers QSFP0/QSFP1 (SCL/SDA) et horloges | outil `mini_i2cdetect` dans le ref design |
| Horloge | Générateur programmable **IDT8NxQ001** (4 canaux, 24 registres) | pilotable en I2C |

### Horloges de référence (relevées dans `constraints/timing.sdc` du ref design)

| Signal | Pin | Fréquence | Usage |
|--------|-----|-----------|-------|
| `CLK_125M` | `PIN_M23` | 125 MHz | horloge générale |
| `CLK_PCIE1` | `PIN_AF6/AF5` | 100 MHz (période 10 ns) | refclk Hard IP PCIe n°1 |
| `CLK_PCIE2` | `PIN_AF34/AF35` | 100 MHz | refclk Hard IP PCIe n°2 |
| `CLK_QSFP_OSC` | `PIN_T7/T6` | **644,53125 MHz** (période 1,551 ns) | **refclk des transceivers 40G** |

> Le 644,53125 MHz est la refclk standard du 10,3125 Gbps : la chaîne QSFP+ dispose donc
> bien de son horloge, fournie par un oscillateur dédié (`QSFP_OSC`) et/ou l'IDT8NxQ001.

## 4. Pièce custom `5SGSKF40I3LNAC` : ce qui change

1. **Deux Hard IP PCIe** au lieu d'un seul sur la pièce commerciale.
2. Le part number custom **n'est pas sélectionnable dans Quartus** (absent de la base
   devices). On compile pour le part commercial le plus proche : **`5SGSMD5K1F40C1`**
   (c'est le device utilisé par le design de référence qui fonctionne).
3. Pour utiliser **les deux** Hard IP, il faut un *hack* : surcharger
   `DEV_DIE_INFO::is_global_id_enabled` → `true`, via `LD_PRELOAD` sous Linux
   ([gist de rombik_su](https://gist.github.com/wirebond/9e75db58112bb49c6b2debad7dc13cb2))
   ou une DLL shim sous Windows ([ruurdk](https://github.com/ruurdk/sv_second_pcie_hip_windows)).
   **Inutile si un seul endpoint x8 suffit** — ce qui est le cas du flux NIPADA actuel.
4. ⚠️ **Bifurcation** : la carte apparaît comme **deux fonctions PCIe x8** sur les voies 0-7
   et 8-15. Le slot hôte **doit supporter la bifurcation x8x8** pour voir les deux.
   Sans elle, un seul endpoint est visible (constaté sur T3600, sur PowerEdge R720, et sur
   le T7910 — voir §6).

## 5. JTAG / configuration

- **Pas de USB-Blaster** : la carte utilise son **FT232H embarqué** sur USB-B.
- Deux voies d'accès :
  - **OpenOCD** : `openocd -f interface/ftdi/um232h.cfg -c "adapter speed 2000; transport select jtag; jtag newtap auto0 tap -irlen 10 -expected-id 0x029070dd; init; exit;"`
    (IDCODE attendu **`0x029070dd`**, IRLEN 10).
  - **Quartus Programmer** : nécessite le driver JTAG maison
    ([jtag-quartus-ft232h](https://github.com/j-marjanovic/jtag-quartus-ft232h), version
    Windows [ici](https://github.com/ruurdk/jtag-quartus-ft323h-windows)) — il doit être
    compilé et copié dans `quartus/linux64`. **Utiliser l'OpenOCD autonome, pas celui livré
    avec Quartus.**

    ✅ **Validé le 2026-12-01** : `jtagconfig` voit `OTMA FT232H [bus-instance]` +
    `029070DD 5SGSMD5K1`, et `quartus_pgm` configure le FPGA. Deux prérequis
    (détail dans [`toolchain.md`](toolchain.md) §4) : lien `libudev.so.0` dans
    `~/fpga-compat/lib64`, et `LD_PRELOAD=/usr/lib64/libstdc++.so.6`
    (`GLIBCXX_3.4.32` exigé par le greffon). Le tout est enchaîné par
    `bash tools/quartus_pgm_otma.sh …`.
- ⚠️ Sur Linux, le module `ftdi_sio` s'accapare le FT232H (il crée un `/dev/ttyUSB*`).
  OpenOCD le détache tout seul via libusb ; **inutile de décharger le module**.
- ⚠️ **Sauvegarder le firmware d'usine (flash 25Q256A) avant toute programmation.**
  La lecture se fait par `quartus_pgm -m jtag -o "e;<sortie>.jic;EPCQ256"`, après
  avoir chargé le *flash loader* `sfl_enhanced_01_029070dd.sof`
  (`quartus/common/devinfo/programmer/`) si le programmateur se plaint de
  « Flash Loader IP not loaded ». Voir [`../safe_idle/README.md`](../safe_idle/README.md).
- **Flash de configuration** : Micron **N25Q256A83E40**, 256 Mbit (32 Mo), SOIC-16,
  compatible **EPCQ256** pour Quartus. Image d'usine publique (sauvegarde de secours) :
  `~/GitHub/storey-peak/firmware/N25Q256A83E40.bin`
  (sha256 `cd5f7f235a4821fd48a5da029291c69df5fe40be0b924f785380ecb278cf8274`).
- Le ref design possède aussi un `signal_tap/forty_gig.stp` : la chaîne 40G a été sondée,
  mais **aucun exemple d'utilisation des connecteurs QSFP+ n'est publié** à ce jour.

## 6. État observé sur `Hauru` (T7910) — 2026-09-25

| Constat | Valeur |
|---------|--------|
| Présence | `a1:00.0` — Microsoft `1414:b101`, classe `ff0000`, **firmware d'usine** |
| Driver | **aucun** (BAR désactivés, MSI désactivé, IRQ 255) |
| BAR | Region 0 = **256 Mo**, Region 2 = 1 Ko |
| Lien | **Gen3 8 GT/s, largeur ×8** ; le port amont du slot est **×16** → c'est l'endpoint d'usine qui ne présente qu'un x8 |
| Erreurs | `CorrErr+` et `UnsupReq+` positionnés (bits collants, à acquitter à l'activation) |
| NUMA | node 1 (CPU2) |
| USB JTAG | **non visible** (voir §7) |

Le T7910 dispose de **Slot1_CPU2** (occupé par la carte) et **Slot2_CPU2** (libre), tous deux
**×16 Gen3**, sur le root complex du CPU2 → **une seconde carte est possible localement**
(cf. `docs/multicartes.md`).

## 7. Pièges USB constatés

Le 2026-09-22, le port `usb3-port13` a échoué en boucle à énumérer un périphérique :

```
usb 3-13: device descriptor read/64, error -71
usb 3-13: device not accepting address 50, error -71
usb usb3-port13: unable to enumerate USB device
```

`-71` = `EPROTO`. Causes typiques, par ordre de probabilité :
1. **câble « charge seule »** (sans lignes D+/D−) ;
2. port hôte défectueux ou en façade mal câblée ;
3. FT232H de la carte non alimenté / en reset.

Diagnostic : `tools/host_check.sh` + surveillance `journalctl -k -f` pendant un
débranchement/rebranchement. Essayer un **autre câble** et un **port USB 2.0 arrière**.

## 8. Ressources communautaires

| Ressource | Contenu |
|-----------|---------|
| [pp-sp-reference-design](https://github.com/j-marjanovic/pp-sp-reference-design) | Design de référence complet : pins, DDR3 UniPHY, 2 PCIe HIP, I2C, Nios II, SignalTap |
| [pp-sp-linux-driver](https://github.com/j-marjanovic/pp-sp-linux-driver) | Driver Linux (char device, mmap BAR, ioctl DMA, IRQ) + TUI |
| [chisel-stuff / pcie-endpoint](https://github.com/j-marjanovic/chisel-stuff/tree/master/example-14-pcie-endpoint) | Endpoint PCIe + DMA écrit en Chisel (6,5 Go/s par x8) |
| [storey-peak](https://github.com/ruurdk/storey-peak) | Ressources et bring-up (Windows), pinouts |
| [devops.lol/azure-fpga](https://www.devops.lol/azure-fpga/) | Bring-up Quartus, JTAG FT232H, Nios, LiteX |
| [série de blogs part 1→8](https://j-marjanovic.io/stratix-v-accelerator-card-from-ebay-part-8.html) | Rétro-ingénierie complète : flash, DDR3, PCIe |

## Voir aussi

- [`../safe_idle/README.md`](../safe_idle/README.md) — bitstream inerte et programmation flash.
- [`inventaire-cartes.md`](inventaire-cartes.md) — registre des quatre cartes.
- [`equipment-rig/docs/pcie-slots.md`](https://github.com/stephanedenis/equipment-rig/blob/main/docs/pcie-slots.md) — slots du rig, NIC sur `PEG0`.
- [`equipment-rig/docs/stratix-pcie.md`](https://github.com/stephanedenis/equipment-rig/blob/main/docs/stratix-pcie.md) — réglages BIOS et diagnostic.
- [`bios-menu-capture`](https://github.com/stephanedenis/bios-menu-capture) — capture des menus BIOS.
