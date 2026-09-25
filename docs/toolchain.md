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

### Procédure (licence FIXED, liée au NIC ID de la machine)

1. Créer un compte sur le **centre de licences Altera** et demander la licence
   « Quartus Prime Standard Edition » (voie *no-cost* si elle est proposée).
2. Récupérer le fichier `*.dat` (lié au **NIC ID** de `Hauru`).
3. L'installer :

```bash
mkdir -p ~/.altera.quartus
cp LR-xxxxxx_License.dat ~/.altera.quartus/license.dat
source tools/quartus_env.sh     # positionne LM_LICENSE_FILE automatiquement
```

Variante graphique : au lancement de Quartus, la boîte « License Setup Required » propose
aussi « *Alternatively, acquire no-cost licenses for the products below* ».

Références : [procédure FIXED (Macnica)](https://www.macnica.co.jp/en/business/semiconductor/articles/altera/119037/),
[centre de licences Altera](https://www.altera.com/support/support-resources/licensing/support-center).

> ⚠️ Si la licence Standard gratuite ne couvre pas Stratix V, le message d'erreur à la
> première compilation nommera la *feature* manquante : le noter dans ce document.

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
- **`jtagconfig` de Quartus ne voit rien** sans le driver maison : OpenOCD est le chemin
  recommandé.
- **Programmation sans driver Quartus** : générer un SVF
  (`quartus_cpf -c design.sof design.svf`) puis `bash tools/jtag_program_svf.sh design.svf`.
  Écrit dans la **SRAM de configuration (volatile)** → le bitstream d'usine reste intact
  dans la flash : c'est le mode sans risque pour les premiers tests.
- **`jtagd` de Quartus** (si vraiment nécessaire) : compiler
  [jtag-quartus-ft232h](https://github.com/j-marjanovic/jtag-quartus-ft232h), le copier dans
  `quartus/bin64/`, arrêter *et désactiver* le serveur JTAG, tuer les `jtagserver` résiduels.
- ⚠️ **Piège câble** : un câble USB sans lignes de données produit
  `device descriptor read/64, error -71` et laisse le port bloqué en état `default` — le
  périphérique devient **invisible dans `lsusb`** (le noyau ne réessaie jamais). Toujours
  tester le câble avant de suspecter la carte.
- ⚠️ **Sauvegarder la flash de configuration d'usine** avant toute programmation *de la
  flash* (nécessite un design SFL ou un programmateur EEPROM externe, cf. `docs/journal-bringup.md`).

## 5. Simulation (inchangée, indépendante)

La simulation ne dépend pas de Stratix V et reste valide :

- **Questa FSE 2025.3** : `~/altera_pro/26.1/questa_fse/bin/`
- **cocotb 2.0.1**, testbenches dans `tb/` (`make sim`, `make sim2`).

⚠️ `quartus_sh` de l'installation Pro 26.1 ne démarre pas non plus (même `libgthread`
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
