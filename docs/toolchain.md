# Chaîne d'outils — état réel et procédures (2026-09-25)

> Machine : `Hauru` — Dell Precision Tower 7910, 2× Xeon E5-2687W v3, openSUSE Tumbleweed.
> Tout ce qui suit a été **constaté sur la machine**, pas déduit de la documentation.

## 1. Quelle édition de Quartus pour cette carte ?

**Stratix V n'est supporté que par Quartus Prime *Standard*.** Les éditions Lite et Pro ne
connaissent pas cette famille (confirmé par [devops.lol](https://www.devops.lol/azure-fpga/)).
Inventaire des installations présentes :

| Chemin | Version | Édition réelle | Famille `stratixv` | Verdict |
|--------|---------|----------------|--------------------|---------|
| `~/altera_pro/26.1` | 26.1 | Pro | absente | ❌ inutilisable pour Stratix V |
| `~/intelFPGA_std/23.1` | 23.1std.0.991 | **Lite** | absente | ❌ Lite ≠ Stratix V |
| `~/intelFPGA/21.1` | **21.1.1.850** | **Standard** | ✅ **présente** | ✅ **la bonne** |
| `~/intelFPGA/18.1` | 18.1.0.625 | Standard | absente | ❌ famille non installée |

> ⚠️ Le README du dépôt indiquait « Quartus Prime Pro 26.1 » : **c'est une erreur**, cette
> édition ne compilera jamais pour cette carte. Le dossier `~/intelFPGA_std/23.1` est
> trompeur : `version.txt` dit `Edition=lite`.

Le device à mettre dans les `.qsf` est **`5SGSMD5K1F40C1`** (part commercial le plus proche,
celui qu'utilise le design de référence qui fonctionne). Le part custom
`5SGSKF40I3LNAC` n'est pas sélectionnable.

## 2. Blocage n°1 : bibliothèques manquantes (résolu, non invasif)

Symptôme initial :

```
quartus_sh: error while loading shared libraries: libnsl.so.1: cannot open shared object file
quartus_map: error while loading shared libraries: libgthread-2.0.so.0: cannot open shared object file
```

Cause : Tumbleweed (glibc et glib récents) ne fournit plus `libnsl.so.1` (NIS retiré de la
glibc moderne) ni `libgthread-2.0.so.0` (retiré de glib 2.8x), alors que Quartus 21.1 est
bâti pour RHEL/CentOS.

**Solution retenue : extraction locale depuis openSUSE Leap 15.6, sans `sudo`, sans toucher
au gestionnaire de paquets** (mélanger des paquets Leap dans Tumbleweed est déconseillé) :

```bash
bash tools/setup_compat_libs.sh     # crée ~/fpga-compat avec les 2 .so
source tools/quartus_env.sh         # ajoute ~/fpga-compat/... au LD_LIBRARY_PATH
quartus_sh --version
```

Résultat obtenu :

```
Quartus Prime Shell
Version 21.1.1 Build 850 06/23/2022 SJ Standard Edition
```

Détail de ce qui est extrait :

| Paquet Leap 15.6 | Fichier obtenu |
|------------------|----------------|
| `libnsl1-2.38-*` | `~/fpga-compat/lib64/libnsl.so.1` |
| `libgthread-2_0-0-2.78.3-*` | `~/fpga-compat/usr/lib64/libgthread-2.0.so.0` |

## 3. Blocage n°2 : la licence (à traiter par Stéphane)

Une fois les bibliothèques en place, **toute** compilation échoue — y compris un compteur
trivial sur un Cyclone V :

```
Error (292025): License file is not specified.
```

Ce n'est donc pas une limitation Stratix V : **Quartus Prime Standard exige un fichier de
licence**. Le répertoire `~/.altera.quartus/` existe (créé par l'outil) mais est vide, et
aucune variable `LM_LICENSE_FILE` n'est définie.

### Procédure d'obtention — Self Service Licensing Center (SSLC)

> Centre de licences : **<https://www.altera.com/SSLC>**
> Prérequis : un **compte Altera** + un premier enregistrement auprès du SSLC.

**NIC ID de cette machine** (relevé par `lmutil lmhostid`) :

```
64006a551b97  (I210, enp6s0)      64006a551b60  (I217-LM, enp0s25)
```

1. **Se connecter** au SSLC (identifiant + code de vérification reçu par courriel).
2. **Déclarer l'ordinateur** : menu *Computers and License Files* → onglet *All Computers*
   → bouton **New**.
   - *Computer Name* : `Hauru` (libre)
   - *Computer Type* : **NIC ID**
   - *License Type* : **FIXED** (licence locale)
   - *Primary Computer ID* : `64006a551b60` (ou `64006a551b97` — un seul suffit)
   - **Save**
   > ⚠️ Un ordinateur enregistré **ne peut pas être supprimé** du SSLC.
3. **Affecter la licence** : menu *Licenses* → *License Reports* → vue **New Licenses**
   → cliquer sur le nom de licence (`L-…`) → section *Licensing Information* → icône
   crayon à droite de *Primary Computer* → rechercher l'ordinateur créé à l'étape 2 → **Save**.
   *(Si plusieurs licences achetées doivent aller sur ce NIC, il faut les scinder avant.)*
4. **Générer le fichier** : bouton **Generate License** en haut à droite → vérifier que le
   NIC ID apparaît sous *Assign an Existing Computer* → **Generate**.
   Le fichier `.dat` **arrive par courriel**.
5. **Installer** :

```bash
bash tools/install_license.sh ~/Downloads/LR-xxxxxx_License.dat
source tools/quartus_env.sh
```

Le script vérifie le HOSTID avant de copier (c'est l'erreur qui coûte le plus de temps :
`Invalid host`), puis place le fichier au bon endroit.


### Quelle ligne choisir dans le SSLC (relevé du 2026-09-25)

| Ligne | Verdict |
|-------|---------|
| `Quartus® Prime Software 90-Day Evaluation (Standard and Pro Editions)` — `EVALUATION-LIC` | ✅ **à prendre** : couvre l'édition **Standard** (donc Stratix V), 90 jours |
| `Questa* - FPGA Starter Edition` — `SW-QUESTA` | ✅ **à prendre** : porte la feature `intelqsimstarter` exigée par `vsim` |
| `Discontinued – Quartus® II Software` — `SW-QUARTUS-WE-FIX` | ❌ ancienne *Web Edition* (Quartus II) : ne connaît pas Stratix V |
| Agilex, IP Ethernet/Nios V/MIPI/I3C, DSE, VDS… | ❌ hors sujet pour cette carte |

Les deux lignes retenues doivent être affectées à **la même fiche ordinateur**, dont le
*Primary Computer ID* est un NIC actuel de la machine (`64006a551b60` ou `64006a551b97`).

> ⚠️ L'évaluation est limitée à **90 jours** (ici jusqu'au 2026-12-24) : suffisant pour tout
> le bringup, mais pour un usage continu il faudra une licence achetée.

### Cas particuliers utiles

| Besoin | Procédure |
|--------|-----------|
| **Changer le NIC ID** d'une licence existante (re-hébergement) | [Macnica 130069](https://www.macnica.co.jp/business/semiconductor/articles/altera/130069/) — **max 3 changements** pendant la période de maintenance |
| **Réémettre** un fichier de licence | [Macnica 130065](https://www.macnica.co.jp/business/semiconductor/articles/altera/130065/) — réémission illimitée depuis le SSLC |
| **Licence gratuite** Questa - Altera FPGA **Starter** Edition | [Macnica 139706](https://www.macnica.co.jp/business/semiconductor/articles/altera/139706/) |
| Licence Quartus fournie avec un **kit de développement** | [Macnica 130185](https://www.macnica.co.jp/business/semiconductor/articles/altera/130185/) |
| Renouvellement de maintenance | [Macnica 130061](https://www.macnica.co.jp/business/semiconductor/articles/altera/130061/) |

> ⚠️ Une licence **FIXED pour Questa** ne fonctionne **pas en accès distant** (bureau à
> distance, VNC) — limitation connue d'Altera.
>
> ⚠️ Si la licence Standard ne couvre pas Stratix V, le message d'erreur à la première
> compilation nommera la *feature* manquante : le noter dans ce document.

## 4. Chaîne JTAG (FT232H embarqué) — ✅ validée le 2026-09-25

Pas de USB-Blaster : la carte expose un **FTDI FT232H** (USB-B, `0403:6014`).

```
$ bash tools/jtag_scan.sh
Info : JTAG tap: auto0.tap tap/device found: 0x029070dd (mfg: 0x06e (Altera), part: 0x2907, ver: 0x0)
   TapName             Enabled  IdCode     Expected   IrLen IrCap IrMask
-- ------------------- -------- ---------- ---------- ----- ----- ------
 0 auto0.tap              Y     0x029070dd 0x029070dd    10 0x01  0x03
```

Points confirmés par la mesure :

- **Aucun root nécessaire.** OpenOCD (0.12.0, `zypper install openocd`) détache lui-même
  `ftdi_sio` via libusb — inutile de faire `modprobe -r ftdi_sio`. Le FT232H reste
  accessible en UART (`/dev/ttyUSB0`) pour le port série du Nios.
- **Programmation sans driver Quartus** : générer un SVF
  (`quartus_cpf -c design.sof design.svf`) puis `bash tools/jtag_program_svf.sh design.svf`.
  Options utiles pour OpenOCD : `quartus_cpf -c -n p --frequency=<MHz> --voltage=<V>`
  fixe le TCK et la tension du SVF (valeurs à faire confirmer par la carte).
  Écrit dans la **SRAM de configuration (volatile)** → le bitstream d'usine reste intact
  dans la flash : c'est le mode sans risque pour les premiers tests.
- **Plusieurs FTDI sur la machine** (le rig en a quatre) : choisir le FT232H par
  `-c "ftdi_location <bus>-<port>"` (relevé par `lsusb -t`), sinon OpenOCD prend
  le premier trouvé. À ajouter à la ligne `openocd` du script ou dans un `.cfg` local.
- **Quartus Programmer (câble « OTMA FT232H ») — ✅ validé le 2026-12-01.**
  Le greffon [jtag-quartus-ft232h](https://github.com/j-marjanovic/jtag-quartus-ft232h)
  est installé dans `quartus/linux64/libjtag_hw_otma.so`, mais **deux pièges** empêchent
  `jtagconfig`/`quartus_pgm` de le voir :

  1. **`libudev.so.0` manquant** sur Tumbleweed → `jtagd` ne fait aucune détection USB
     (« No USB device change detection ») et n'énumère rien. Contourné par un lien
     `~/fpga-compat/lib64/libudev.so.0 → /lib64/libudev.so.1` (créé par
     `tools/setup_compat_libs.sh`).
  2. **`GLIBCXX_3.4.32` manquant** : le greffon est bâti avec un GCC récent, alors que
     Quartus 21.1 embarque un vieux `libstdc++`. Il faut `LD_PRELOAD=/usr/lib64/libstdc++.so.6`
     dans l'environnement de `jtagd`/`quartus_pgm`.

  Enfin, le MPSSE du FT232H doit être **initialisé par OpenOCD juste avant**, et `jtagd`
  doit être tué (il garde le FT232H ouvert). Les trois étapes sont enchaînées par :

  ```bash
  bash tools/quartus_pgm_otma.sh -m jtag -o "p;output_files/safe_idle.sof"
  ```

  Validé : `jtagconfig` liste `OTMA FT232H [bus-instance]` + `029070DD 5SGSMD5K1`,
  `quartus_pgm -o "p;…sof"` configure le FPGA, et une **lecture de la flash** par
  `-o "e;fichier.jic;EPCQ256"` fonctionne avec le *flash loader* `sfl_enhanced_01_029070dd.sof`
  (présent dans `quartus/common/devinfo/programmer/`).
  ⚠️ La lecture/écriture flash peut demander de **charger d'abord le SFL** en SRAM
  (`-o "p;…/sfl_enhanced_01_029070dd.sof"`).
- **`-l`/`--list`** de `quartus_pgm` est incompatible avec `-c` : `quartus_pgm -l` seul.
- ⚠️ **Piège câble** : un câble USB sans lignes de données produit
  `device descriptor read/64, error -71` et laisse le port bloqué en état `default` — le
  périphérique devient **invisible dans `lsusb`** (le noyau ne réessaie jamais). Toujours
  tester le câble avant de suspecter la carte.
- ⚠️ **Sauvegarder la flash de configuration d'usine** avant toute programmation *de la
  flash* (nécessite un design SFL ou un programmateur EEPROM externe, cf. `docs/journal-bringup.md`).

### 4.1 Deuxième Hard IP PCIe (hack `preload_me.so`)

La carte a **2 Hard IP Gen3 x8**, mais Quartus 21.1 n'en expose qu'un pour
`5SGSMD5K1F40C1` : le second est désactivé par la base device, et le bitstream
d'usine n'en présente qu'un. Le hack communautaire intercepte
`DEV_DIE_INFO::is_global_id_enabled` dans `libddb_dev.so` pour réactiver le bloc
PCIe interdit (global id `1174964`) :

```bash
cd references/storey-peak/sv_second_pcie_hip   # non versionné (cf. fetch_reference_design.sh)
gcc -shared -o preload_me.so -fPIC preload_me.c
LD_PRELOAD=`pwd`/preload_me.so ~/intelFPGA/21.1/quartus/bin/quartus
```

Le HIP supplémentaire se place ensuite dans le design à partir de la contrainte
d'horloge de référence du connecteur. Source et explication :
[`references/storey-peak/sv_second_pcie_hip/README.md`](https://github.com/ruurdk/storey-peak/tree/main/sv_second_pcie_hip)
(récupéré par `tools/fetch_reference_design.sh`, absent de ce dépôt).

## 5. Simulation (inchangée, indépendante)

La simulation ne dépend pas de Stratix V et reste valide :

- **Questa FSE 2025.3** : `~/altera_pro/26.1/questa_fse/bin/`
- **cocotb 2.0.1** (`pip install --user --break-system-packages cocotb==2.0.1 pytest`),
  testbenches dans `tb/` (`make sim`, `make sim2`).

### ⚠️ Piège cocotb ↔ Questa 2025.3 (résolu dans `tb/Makefile`)

cocotb **ne connaît pas** la variable `QUESTA_BIN` du projet. Il localise
`vsim` / `qrun` / `vis` via **`MODELSIM_BIN_DIR`** ou, à défaut, le `PATH`.
Sans l'un des deux :

1. la détection de version part en vrille —
   `bash: - : invalid option` / `test: allexportoff: integer expected` ;
2. cocotb en déduit Questa ≥ 2025.2, choisit le flow QIS/Qrun, puis échoue :
   `Makefile.questa-qisqrun:21: *** Unable to locate command >qrun<.  Stop.`

Correctif appliqué :

```make
export MODELSIM_BIN_DIR := $(QUESTA_BIN)
export PATH := $(QUESTA_BIN):$(PATH)
```

Note : avec Questa ≥ 2025.2, le flow par défaut est **QIS/Qrun** (`qrun`, `vis`) ;
`SIM=questa-compat` force l'ancien flow `vsim`. Les deux binaires sont présents
dans l'installation Altera.

⚠️ `quartus_sh` de l'installation Pro 26.1 ne démarre pas (même `libgthread`
manquant) : si des outils Pro sont nécessaires un jour, le même remède s'applique
(ajouter `~/fpga-compat/usr/lib64` au `LD_LIBRARY_PATH`).

## 6. Démarrage rapide

```bash
# 1. diagnostic complet de la machine et de la carte
bash tools/host_check.sh

# 2. environnement Quartus (bibliothèques + licence + PATH)
source tools/quartus_env.sh

# 3. synthèse d'un kernel NIPADA
cp qsf/nipada_k1.qsf.template nipada_k1.qsf
quartus_sh --flow compile nipada_k1
```

## 7. Intégrité de l'installation — vérifié le 2026-09-25

La question s'est posée après un **changement de disques** postérieur à l'installation.
Vérification faite, l'installation est **saine et complète** — inutile de réinstaller.

| Contrôle | Résultat |
|----------|----------|
| Journal d'installation | `~/intelFPGA/21.1/logs/quartus-21.1.1.850-linux-install.log` : 15/06/2026, *unattended*, **exit code 0** |
| Binaires | `quartus_map`, `quartus_fit`, `quartus_asm`, `quartus_sta`, `quartus_cpf`, `quartus_pgm`, `quartus_sh`, `quartus_cdb`, `jtagconfig` → **tous démarrent** |
| Bibliothèques | **0 manquante** sur les 8 binaires du flux (après `tools/setup_compat_libs.sh`) |
| Famille Stratix V | `common/devinfo/stratixv/` : **2 088 fichiers, 3,1 Go** |
| Parts disponibles | **1 344 parts Stratix V**, dont **42 en 5SGSMD5** et **21 en boîtier F40** |
| Nios II EDS | présent (`nios2eds/` : `eclipse-nios2`, `elf2dat`, `nios2_command_shell.sh`…) |
| Taille installée | 13 Go (sur `/home`, 586 Go libres) |

> ℹ️ `devdata/` est vide : c'est **normal** pour Quartus Prime *Standard* (ce dossier sert
> au flux *Pro*). Les données de programmation sont dans `common/devinfo/programmer/`.

### Variantes F40 disponibles pour le D5 (21 au total)

```
5SGSMD5K1F40C1   ← device du design de référence communautaire (validé en pratique)
5SGSMD5K2F40C1   5SGSMD5K1F40C2   5SGSMD5K1F40C2L  5SGSMD5K1F40I2
5SGSMD5K2F40C2   5SGSMD5K2F40C2L  5SGSMD5K2F40I2   5SGSMD5K2F40I2L
5SGSMD5K3F40C2   5SGSMD5K3F40C2L  5SGSMD5K2F40C3   5SGSMD5K2F40I3
5SGSMD5K2F40I3L  ← le plus proche de la pièce réelle (industrielle, I3, L)
5SGSMD5K3F40C3   5SGSMD5K3F40I3   5SGSMD5K3F40I3YY 5SGSMD5K3F40I3L
5SGSMD5K3F40C4   5SGSMD5K3F40I4   5SGSMD5K3F40M4
```

**Quel device choisir ?**

- `5SGSMD5K1F40C1` — celui du ref design : prouvé sur cette carte (DMA 6,5 Go/s mesuré).
- `5SGSMD5K2F40I3L` — **le plus fidèle au silicium réel** (`5SGSKF40I3LNAC` : industriel,
  suffixe `I3L`). À préférer pour un timing *réaliste* : compiler pour un grade commercial
  plus rapide que la puce donne une analyse de timing optimiste.
- ⚠️ La pièce custom **`5SGSKF40I3LNAC` n'est pas dans la base** : la mettre dans un `.qsf`
  fait échouer la compilation. Toujours utiliser un part commercial ci-dessus.

### Si une réinstallation devenait nécessaire

Tout est dans le home, rien à retélécharger (25 Go) :

```bash
cd /home/stephane/Data13TB/stephane/Downloads
tar -xf Quartus-21.1.1.850-linux-complete.tar     # components/*.qdz + *.run
cd components
./QuartusSetup-21.1.1.850-linux.run --mode unattended \
    --installdir /home/stephane/intelFPGA/21.1     # l'installeur propose les .qdz
./QuartusProgrammerSetup-21.1.1.850-linux.run --mode unattended --installdir <idem>
```

Composants présents dans l'archive : `stratixv`, `stratixiv`, `arriav`, `arriavgz`,
`arria`, `arria10_part1..3`, `cyclone`, `cyclonev`, `cyclone10lp`, `max`, `max10`,
`QuartusProgrammerSetup`, `QuartusHelpSetup`, `FlexlmSetup`, `QuestaSetup`.

> ⚠️ `QuestaSetup-21.1.1.850-linux.run` **n'est pas installé** — la simulation utilise
> Questa FSE 2025.3 fourni avec l'installation Pro 26.1 (`~/altera_pro/26.1/questa_fse`).
> Seule la famille **Stratix V** est installée pour Quartus (les autres `.qdz` sont
> disponibles dans l'archive si un jour nécessaire).

## Voir aussi

- [`carte-storey-peak.md`](carte-storey-peak.md) — matériel, JTAG, flash.
- [`../safe_idle/README.md`](../safe_idle/README.md) — programmation SRAM/flash, SFL, retour usine.
- [`equipment-rig`](https://github.com/stephanedenis/equipment-rig) — slots PCIe, BIOS, NIC sur `PEG0`.
- [`bios-menu-capture`](https://github.com/stephanedenis/bios-menu-capture) — capture VGA-USB + OCR des menus BIOS.

> **Testé sur la carte** : `--frequency=6MHz --voltage=2.5` → SVF de 52 Mo joué par OpenOCD
> (`ftdi_location 2-1.3.1`, 6 MHz) : **42,5 s, 20 commandes, 0 erreur**. Ces valeurs sont mesurées.
