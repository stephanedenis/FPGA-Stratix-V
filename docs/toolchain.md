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

## 4. Chaîne JTAG (FT232H embarqué)

Pas de USB-Blaster : la carte expose un **FTDI FT232H** (USB-B). Points de vigilance :

- **`ftdi_sio` s'accapare le FT232H** (`/dev/ttyUSB0`). Pour le JTAG :
  `sudo modprobe -r ftdi_sio` (ou règle udev qui l'ignore), puis rebrancher.
- **OpenOCD autonome** (pas celui livré avec Quartus) :

```bash
openocd -f interface/ftdi/um232h.cfg \
        -c "adapter speed 2000; transport select jtag; \
            jtag newtap auto0 tap -irlen 10 -expected-id 0x029070dd; init; exit;"
```

- **Quartus Programmer** : compiler le driver
  [jtag-quartus-ft232h](https://github.com/j-marjanovic/jtag-quartus-ft232h) et le copier
  dans `quartus/bin64/` ; arrêter *et désactiver* le serveur JTAG de Quartus, tuer les
  `jtagserver` résiduels.
- **Sauvegarder le firmware d'usine (EEPROM) avant toute programmation** (dump `.jic` +
  lecture directe au programmateur EEPROM).
- L'utilisateur n'est pas dans le groupe `plugdev` → prévoir une règle udev pour l'accès
  FTDI en tant qu'utilisateur.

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
