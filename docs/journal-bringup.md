# Journal de bring-up — 2026-09-25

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

### À tester (nécessite des mains)
1. **Changer de câble** (le suspect n°1) — un câble de données, pas de charge.
2. **Changer de port** : préférer un port USB 2.0 **arrière** (bus 5 ou 7, libres).
3. Valider le port 13 avec un autre périphérique (clé USB) : s'il échoue aussi, le port est
   en cause.
4. Une fois énuméré : `lsusb | grep 0403`, puis décharger `ftdi_sio` avant OpenOCD.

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
