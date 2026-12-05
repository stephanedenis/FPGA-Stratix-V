# Journal de bring-up — 2026-09-25 → 2026-12-01

> Trace datée des constats faits sur `Hauru` (Dell Precision Tower 7910, openSUSE
> Tumbleweed, 2× Xeon E5-2687W v3, 2× Quadro RTX 5000, 1 carte Stratix V installée).
> Sert de mémoire de dépannage : chaque entrée dit **ce qui a été observé**, pas ce qui
> est supposé.

## 1. Carte présente et fonctionnelle côté PCIe

```
a1:00.0 Unassigned class [ff00]: Microsoft Corporation Device [1414:b101] (rev 01)
  Region 0: Memory at e0000000 (32-bit, non-prefetchable) [disabled] [size=256M]
  Region 2: Memory at f0000000 (32-bit, non-prefetchable) [disabled] [size=1K]
  Capabilities: [50] MSI: Enable- Count=1/4 Maskable- 64bit+
  LnkCap: Port #1, Speed 8GT/s, Width x8
  LnkSta: Speed 8GT/s, Width x8
  DevSta: CorrErr+ NonFatalErr- FatalErr- UnsupReq+ ...
  NUMA node: 1
```

- **Firmware d'usine Microsoft** (vendor `1414`), pas le design communautaire (qui
  présenterait `1172:...` avec le subsystem `01a2`).
- **Aucun driver lié** → BAR désactivés, MSI désactivé, IRQ 255. C'est normal.
- `CorrErr+` / `UnsupReq+` : bits collants à acquitter lors du bind d'un driver.
- Port amont `a0:02.0` : `LnkCap Width x16`, `LnkSta Width x8` → **le ×8 vient de
  l'endpoint d'usine** (un seul Hard IP exposé), pas nécessairement du câblage du slot.

## 2. Slots du T7910 (`dmidecode -t slot`)

| Slot | Type | Largeur | Occupation |
|------|------|---------|------------|
| Slot1 | PCIe 3 | x16 | NVMe MAP1602 (`02:00.0`) |
| Slot2 | PCIe 3 | x16 | GPU0 (`03:00.0`) |
| Slot3 | PCIe 2 | x4 | libre |
| Slot4 | PCIe 3 | x16 | GPU1 (`04:00.0`) |
| Slot5 | PCI | court | libre |
| Slot1_CPU2 | PCIe 3 | x16 | **carte FPGA** (`a1:00.0`) |
| **Slot2_CPU2** | PCIe 3 | **x16** | **libre → 2ᵉ carte** |

Root complexes : CPU1 = bus `00`–`7f` (GPU + NVMe, NUMA 0) ; CPU2 = bus `9f`–`ff`
(cartes FPGA, NUMA 1).

## 3. GPUs et NVLink

```
0, Quadro RTX 5000, 16384 MiB, 2, 16
1, Quadro RTX 5000, 16384 MiB, 1, 16
GPU 0: Link 0: 25.781 GB/s
GPU 1: Link 0: 25.781 GB/s
GPU0 <-> GPU1 : NV1
```

- **NVLink bien présent** : 1 lien par GPU à **25,781 Go/s** (le lien est monté, mais
  « Link 0 » indique un seul lien par GPU).
- Les 2 GPU sont sur le **NUMA 0** ; les cartes FPGA sur le **NUMA 1** → tout échange
  GPU↔FPGA traverse le QPI.
- `pcie.link.gen.current` = 2 et 1 : simple économie d'énergie à l'inactivité.

## 4. Quartus : de « ne démarre pas » à « attend une licence »

1. **Aucun Quartus ne démarrait** :
   - `~/intelFPGA/21.1` (Standard) → `libnsl.so.1` manquant
   - `~/intelFPGA/18.1` → `libicudata.so.34` + *executable stack*
   - `~/intelFPGA_std/23.1` → `libnsl.so.1` manquant (et c'est une édition **Lite**)
   - `~/altera_pro/26.1` (Pro) → `libgthread-2.0.so.0` manquant
2. **Corrigé sans sudo** : extraction de `libnsl.so.1` et `libgthread-2.0.so.0` depuis
   openSUSE **Leap 15.6** dans `~/fpga-compat` (`tools/setup_compat_libs.sh`).
   → `Quartus Prime Shell 21.1.1 Build 850 Standard Edition` démarre.
3. **Seule édition exploitable** : 21.1 Standard, seul dossier `common/devinfo/stratixv`
   présent sur la machine.
4. **Blocage suivant** : `Error (292025): License file is not specified.` — y compris pour
   un compteur trivial sur Cyclone V ⇒ exigence au niveau de l'outil, pas du device.
5. **Licence trouvée mais non valide pour cette machine** :
   `~/Data13TB/stephane/Downloads/LR-171690_License.dat` porte `HOSTID=b8ca3a840e66`,
   alors que `lmutil lmhostid` renvoie `64006a551b97 64006a551b60` pour `Hauru`.
   Features d'ancienne génération (`quartus_red_black`, `6AF7_*`), expiration 2026.09.
6. **Piste** : `~/Data13TB/stephane/.altera.quartus/quartus2.ini` contient
   `LICENSE_FREE_MODE = on` (mécanisme *no-cost* / auto-refresh) — mais pour la section
   `26.1_pro`, édition qui **ne supporte pas Stratix V**.
   ⚠️ Note : `~/.altera.quartus` (lu par Quartus) est **vide** ; la config peuplée est dans
   `Data13TB`, qui n'est pas lié symboliquement (contrairement à `altera_pro`, `intelFPGA`,
   `intelFPGA_std`).

## 5. JTAG USB : périphérique détecté mais non énuméré

- Aucun FTDI dans `lsusb` (recherche VID `0403` + scan complet `/sys/bus/usb/devices`).
- Le **22 sept à 13:20**, le port `usb3-port13` a échoué en boucle :

```
usb 3-13: device descriptor read/64, error -71
usb 3-13: device not accepting address 50, error -71
usb usb3-port13: unable to enumerate USB device
```

- `-71` = `EPROTO` (erreur de protocole) : câble « charge seule », câble abîmé, port
  défectueux, ou périphérique qui ne répond pas.
- **Le noyau ne réessaie jamais après un abandon** : le périphérique reste invisible dans
  `lsusb` même branché. Son état reste `default` dans
  `/sys/bus/usb/devices/usb3/3-0:1.0/usb3-port13/state`
  (tous les autres ports libres affichent `not attached`).
- **Cycle d'alimentation du port tenté** (`echo 1 > disable; sleep 2; echo 0 > disable`) :
  **sans effet**, l'état reste `default`.

### ✅ Résolu le 2026-09-25 : c'était bien le câble

Avec un **câble neuf**, le périphérique s'énumère immédiatement, **sur le même port 13** :

```
Bus 003 Device 044: ID 0403:6014 Future Technology Devices International, Ltd
                    FT232H Single HS USB-UART/FIFO IC
usb3-port13: state=configured
ftdi_sio → /dev/ttyUSB0
```

Conclusion : l'ancien câble était un câble **sans lignes de données** (ou abîmé).
`-71` (`EPROTO`) + état `default` figé = signature d'un problème **physique**, pas d'un
problème FPGA. Le réflexe à garder : tester le câble **avant** de suspecter la carte.

## 5bis. ✅ Chaîne JTAG validée (OpenOCD + FT232H)

```
$ openocd -f interface/ftdi/um232h.cfg -c "adapter speed 2000" -c "transport select jtag" \
      -c "jtag newtap auto0 tap -irlen 10 -expected-id 0x029070dd" \
      -c "init" -c "scan_chain" -c "shutdown"

Info : JTAG tap: auto0.tap tap/device found: 0x029070dd (mfg: 0x06e (Altera), part: 0x2907, ver: 0x0)
   TapName             Enabled  IdCode     Expected   IrLen IrCap IrMask
-- ------------------- -------- ---------- ---------- ----- ----- ------
 0 auto0.tap              Y     0x029070dd 0x029070dd    10 0x01  0x03
```

- **Fonctionne en utilisateur normal, sans root** : OpenOCD détache lui-même `ftdi_sio`
  (auto-detach libusb). `modprobe -r ftdi_sio` est inutile.
- OpenOCD **0.12.0** installé via `zypper install openocd`.
- Part `0x2907` identifié comme **Altera** → IDCODE attendu confirmé.
- Conséquence pratique : **le driver JTAG maison pour Quartus n'est pas indispensable**.
  On peut programmer via un fichier **SVF** (`tools/jtag_program_svf.sh`), ce qui évite
  `jtagd` et toute compilation de driver.
- Outil : `bash tools/jtag_scan.sh`.

### Reste à faire côté JTAG
- **Sauvegarder la flash de configuration d'usine** (nécessite un design SFL ou un
  programmateur EEPROM externe — pas faisable tant qu'on ne peut pas compiler).
- Rappel : programmer en **SVF** écrit dans la SRAM de configuration (volatile) — le
  bitstream d'usine reste intact dans la flash. C'est le mode sans risque pour débuter.

## 6. Ce que la carte sait faire (repères de performance)

| Chemin | Débit | Source |
|--------|-------|--------|
| DDR3 lecture | **9,66 Go/s** | mesuré (blog part 6) |
| DDR3 écriture | 7,82 Go/s | mesuré |
| PCIe x8 (un Hard IP) | **6,5 Go/s** | mesuré (blog part 8) |
| PCIe x8 + x8 | 11–12 Go/s | mesuré |
| QSFP+ 40GbE | ~4,8 Go/s utiles | théorique (jamais démontré publiquement) |
| NVLink GPU↔GPU | 25,78 Go/s | mesuré ici |
| M20K (total) | 4,9 Mo | fiche device |

Repère : à 2 bits/poids, la DDR3 ne peut nourrir que **~193 voies de MAC à 200 MHz**.
Le calcul n'est pas le facteur limitant de cette carte : **c'est la mémoire**.

## 7. ✅ Licence Quartus obtenue et première synthèse Stratix V (2026-09-25)

**Licence** : `LR-193822_License.dat`, émise le 25/09/2026 pour la fiche SSLC `Hauru2`
(NIC `64006A551B60`) — *Quartus Prime Software 90-Day Evaluation (Standard and Pro
Editions)*, valide jusqu'au **2026-12-24**. Installée par `tools/install_license.sh`
dans `~/.altera.quartus/license.dat`. L'ancienne (`LR-171690`, NIC `b8ca3a840e66`,
expirée le 12/09) est à jeter.

> ⚠️ La licence d'évaluation **ne contient pas** la feature `intelqsimstarter` : la
> simulation réclame en plus la ligne SSLC **`SW-QUESTA`** (Questa* - FPGA Starter
> Edition). L'ancien `questa_lic.dat` (mauvais NIC) a été mis de côté sous
> `questa_lic.dat.old-b8ca3a840e66`.

**Première compilation complète** (`quartus_sh --flow compile nipada_k1`, ~5 min, **0 erreur**) :

| Mesure | Résultat |
|--------|----------|
| Device | `5SGSMD5K1F40C1` (Stratix V) |
| ALM | 238 / 172 600 (< 1 %) |
| Registres | 131 |
| DSP | 13 / **1 590** |
| M20K | 0 / **2 014** |
| Pins | 548 / 864 (63 %) |
| Bitstream | **`nipada_k1.sof` produit (25 Mo)** |
| Avertissements | **6** (2 205 avant correction des `.sdc`) |
| Setup slack | **−3,056 ns** sur `clk` (cible 200 MHz) → fmax ≈ **124 MHz** |
| Hold slack | +0,147 ns ✅ |

Enseignements :

1. Les compteurs du device annoncés par TheRetroWeb étaient approximatifs : Quartus
   annonce **2 014 M20K** et **1 590 DSP** pour ce part.
2. Les 2 205 avertissements venaient des délais d'E/S `-min` non déclarés (un
   `Warning (332070)` par port et par front) → **6** après correction des deux `.sdc`.
   Piège : dans un SDC, `-min` et `-max` sont des **drapeaux** — une commande par borne,
   sinon `Error (332000): More than 2 positional arguments specified`.
3. **Le chemin critique ne tient pas 200 MHz** : il faut soit retravailler le pipeline
   du Kernel 1, soit acter ~124 MHz. C'est le premier vrai résultat de timing du projet.
4. `Critical Warning (169085)` sur les 548 pins sans affectation : **normal**, ces kernels
   n'ont pas encore de brochage (ils ne sont pas câblés au matériel).

### Pièges de flow rencontrés

- `quartus_sh --flow compile <projet>` exige un **`.qpf`** : sans lui, la commande échoue.
  Les deux `.qpf` sont désormais versionnés (`qsf/nipada_k1.qpf`, `nipada_k2.qpf`).
- Le `.qsf` de travail doit se trouver dans `qsf/` (le template référence `../rtl/…`).
- `tb/qrun.log` est un artefact de run : désuivi et ajouté au `.gitignore`.

## 8. 2026-12-01 — bitstream inerte `safe_idle` : la carte ne bloque plus le POST

**Contexte.** Les 4 Storey Peak installées dans les 4 slots PCH x1 du rig GW-B856D
empêchent le démarrage (cf. [`equipment-rig/docs/stratix-pcie.md`](https://github.com/stephanedenis/equipment-rig/blob/main/docs/stratix-pcie.md)). Une carte
d'usine se configure en **endpoint PCIe x8** (BAR0 256 Mo) : ce n'est pas ce qu'un
slot x1 attend, et le BIOS B85 n'a pas de repli. Objectif : une image qui ne présente
**rien** au bus, persistante d'un démarrage à l'autre.

**Décision.** Bitstream `safe_idle` (`safe_idle/`) : aucun Hard IP PCIe, aucun
transceiver, aucune E/S affectée (`RESERVE_ALL_UNUSED_PINS = AS INPUT TRI-STATED`).
Seules sorties : LED0/LED7, pilotées par l'oscillateur local `CLK_125M` (`PIN_M23`).
Aucune dépendance au refclk PCIe.

**Compilation** (`quartus_sh --flow compile safe_idle`, 1 min 48 s, 0 erreur) :

| Mesure | Résultat |
|--------|----------|
| ALM | **14 / 172 600** |
| Registres | 27 |
| Broches | **3 / 864** |
| HSSI (PCS/PMA, 8 lignes du rapport) | **0 / 36** |
| PLL / DSP / M20K | 0 / 0 / 0 |
| Setup / hold | **+6,891 ns / +0,054 ns** (125 MHz) |
| Images | `safe_idle.sof` (25 Mo), `safe_idle.jic` (32 Mo + en-tête, EPCQ256) |

**Quartus Programmer / câble « OTMA FT232H » — ce qui bloquait.** Le greffon
`libjtag_hw_otma.so` était installé depuis juin, mais `jtagconfig` répondait
« No JTAG hardware available ». Trois causes empilées :

1. **`libudev.so.0` absent** (Tumbleweed ne fournit que `.so.1`) → `jtagd` démarre avec
   « No USB device change detection » et n'énumère **aucun** greffon. Contourné par
   `~/fpga-compat/lib64/libudev.so.0 → /lib64/libudev.so.1`.
2. **`GLIBCXX_3.4.32` absent** du `libstdc++` livré avec Quartus 21.1 → le `dlopen` du
   greffon échoue silencieusement. Contourné par
   `LD_PRELOAD=/usr/lib64/libstdc++.so.6`.
3. Le **MPSSE du FT232H doit être initialisé par OpenOCD juste avant**, et `jtagd` tué
   (il garde le périphérique ouvert).

Les trois étapes sont enchaînées par `bash tools/quartus_pgm_otma.sh …`.
Résultat : `jtagconfig` liste `OTMA FT232H [bus-instance]` + `029070DD 5SGSMD5K1`.

**Validé sur la carte au banc (alimentée par riser, hors PCIe).**

- **SRAM** : `quartus_pgm -m jtag -o "p;output_files/safe_idle.sof"` →
  « Configuration succeeded — 1 device(s) configured », **3 min 52 s** (25 Mo à 2 MHz).
  Témoin visuel : **LED7 fixe + LED0 qui clignote**.
- **Flash** : conversion `.sof → .jic` en `-d EPCQ256 -s 5SGSMD5K1F40C1` (0 erreur).
  Le *flash loader* de ce device existe bien :
  `quartus/common/devinfo/programmer/sfl_enhanced_01_029070dd.sof`.
  Sans lui, `quartus_pgm` échoue immédiatement sur
  « Flash Loader IP not loaded on device 1 » ; en le chargeant d'abord en SRAM
  (`-o "p;…/sfl_enhanced_01_029070dd.sof"`, 3 min 42 s), la lecture/l'écriture flash
  démarre.
  **Sauvegarde de cette carte** : `-o "e;backups/storey-peak-factory-<date>.jic;EPCQ256"`,
  **17 min** pour 32 Mo (`Device 1 silicon ID is 0x19`). Fichier obtenu :
  `backups/storey-peak-factory-20261201-1521.jic`,
  sha256 `d309759d9acecf8a91ff49bcf4e5a04605aa42d196968b58422fd04a0b3cca9d`.
  ⚠️ Son contenu **diffère** de l'image publique `N25Q256A83E40.bin` de
  `~/GitHub/storey-peak/firmware/` (versions d'usine différentes) — d'où
  l'intérêt de garder la sauvegarde **de cette carte**, pas seulement l'image
  publique.

**Écriture dans la flash — ✅ faite le 2026-12-01.**

```
quartus_pgm -o "pv;safe_idle/safe_idle.jic"    # Erasing → Programming → CRC verification
→ Successfully performed operation(s), 0 erreur, 24 min 02 s
```

La carte boote désormais sur `safe_idle` à chaque mise sous tension : **aucun
endpoint PCIe**. Vérification finale = **couper puis remettre l'alimentation**
(pas un reboot, qui garderait la SRAM) : LED7 fixe + LED0 clignotante, sans
aucun câble JTAG. Puis, dans un slot du rig : `lspci -Dnn | grep -i 1414` doit
être vide et le POST doit passer.

**Deuxième carte — même préparation (2026-12-01, 18:26 → 19:11).**

| Étape | Résultat |
|---|---|
| JTAG | FT232H renuméroté (bus 3, dev 93), IDCODE `0x029070dd` |
| SFL | configuré en **3 min 45** |
| Sauvegarde | `backups/storey-peak-factory-carte2-20261201-1826.jic`, **17 min** |
| Écriture `safe_idle` | erase + program + CRC, 0 erreur, **23 min 26 s** |

Les deux cartes ont une image d'usine **identique** (sha256 `d309759d…`) :
même révision. Le SFL reste en SRAM entre les étapes, il n'y a donc pas à le
recharger entre la lecture et l'écriture.

**Troisième carte (2026-12-01, 19:56 → 20:41).** Même procédure : SFL
(3 min 48), sauvegarde `backups/storey-peak-factory-carte3-20261201-1956.jic`
(16 min 18), **sha256 identique aux deux premières**, écriture `safe_idle`
(erase + program + CRC, 0 erreur, 23 min 11 s).

**Quatrième carte (2026-12-01, 22:24 → 23:09).** SFL 3 min 46 ; sauvegarde
`backups/storey-peak-factory-carte4-20261201-2224.jic` (16 min 26) —
**image d'usine DIFFÉRENTE** des trois autres (sha256 `327f099e…` contre
`d309759d…`) : même structure de flash, mêmes zones effacées, mais bitstream
différent (autre révision d'usine). Écriture `safe_idle` : erase + program +
CRC, 0 erreur, 23 min 33 s.

**Récapitulatif du lot (2026-12-01).**

| Carte | Sauvegarde | sha256 usine | Écriture flash |
|---|---|---|---|
| 1 | 15:21, 17 min | `d309759d…` | 15:45, 24 min 02 |
| 2 | 18:47, 17 min | `d309759d…` | 19:11, 23 min 26 |
| 3 | 20:16, 16 min 18 | `d309759d…` | 20:41, 23 min 11 |
| 4 | 22:44, 16 min 26 | `327f099e…` | 23:09, 23 min 33 |

Soit ~45 min par carte (SFL 4 min + lecture 17 min + écriture 24 min), et
**une révision d'usine différente sur quatre** : la sauvegarde par carte n'est
pas une précaution de principe.

**Vérification dans le rig (première carte) — 2026-12-01 18:59.**

- `uptime` = **1 h 40** → le rig a booté normalement avec la carte dans un slot
  (PXE, sans blocage).
- Aucun device de vendor `0x1414` dans `/sys/bus/pci/devices` → **la carte
  n'est pas sur le bus**, exactement le comportement voulu.
- `dmesg` : aucune erreur PCIe, AER ou link training.

**Pièges.**

- Deux `quartus_pgm` simultanés se tuent mutuellement (même `jtagd`) et laissent le
  processus bloqué sur un socket mort → un verrou `flock` a été ajouté au script.
- `quartus_pgm -l` est incompatible avec `-c` (utiliser `quartus_pgm -l` seul).
- Une programmation SRAM prend **~4 min** : le `.sof` est décompressé en 25 Mo et poussé
  à 2 MHz. Prévoir le temps, ne pas interrompre.
- L'écriture flash (32 Mo) est plus longue encore : la lancer en arrière-plan et
  surveiller, sans lancer d'autre opération JTAG en parallèle.

## 2026-12-05 — Programmation SRAM des 4 cartes + énumération PCIe

- **4/4 programmées** (SVF `work/x1/otma_bringup.svf`, 53 874 245 o, md5 `a067f1ea…c4e490`, OpenOCD 6 MHz,
  `ftdi_location 1-3.1..4`) : 20 commandes, **0 erreur**, **42,84–42,88 s** chacune (total 171,5 s).
- **0/4 énumérées** : les 4 root ports des slots FPGA sont **absents** de l'espace de configuration
  (le BIOS ne crée un port PCH que si un endpoint a répondu au POST) ; rescan = 22→22 devices,
  aucune ligne PCIe dans `dmesg`. Seul pont toujours présent : `00:01.0` (PEG x16), occupé par la NIC.
- **Largeurs** : 0/4 mesurées. Design vérifié : **2 × HIP x8 Gen2** ; attendu **x8 en PEG0**, **x1 en slot PCH x1**.
- **Preuve du mécanisme** : 02/12 = 11 devices, 0 port PCH ; 05/12 = 22 devices, 4 ports (les 4 devices
  présents au POST). `00:1c.4–7` et `00:01.1/.2` absents (`setpci` : No devices selected).
- **Recommandations** : carte FPGA dans **J6B2/PEG0** + NIC dans un slot PCH libéré (test x8, risque réseau) ;
  activer **Root Ports 5–8** au BIOS (x1) ; **ne pas graver la flash** (`safe_idle` protège le POST).
- **État** : SRAM chargée (volatile), flash intacte, `ftdi_sio` déchargé, aucun reboot.
