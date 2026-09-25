#!/usr/bin/env bash
# =============================================================================
# host_check.sh — diagnostic de l'hôte et de la carte Stratix V « Storey Peak »
#
# Lecture seule. Utilise sudo uniquement si `sudo -n` est déjà autorisé
# (aucune invite de mot de passe ne sera déclenchée).
#
# Usage :  bash tools/host_check.sh [> rapport.txt]
# =============================================================================
set -uo pipefail

have_sudo=0; sudo -n true 2>/dev/null && have_sudo=1
asroot() { if [ "$have_sudo" = 1 ]; then sudo -n "$@"; else "$@"; fi; }
hr() { printf '\n=== %s ===\n' "$1"; }
has() { command -v "$1" >/dev/null 2>&1; }

hr "MACHINE"
cat /sys/class/dmi/id/product_name 2>/dev/null
cat /sys/class/dmi/id/board_name 2>/dev/null
grep -E "^(Model name|Socket|CPU\(s\)|NUMA node\(s\))" <<<"$(lscpu)" 2>/dev/null
echo "kernel: $(uname -r)   distro: $(. /etc/os-release 2>/dev/null; echo "$PRETTY_NAME")"

hr "CARTES FPGA (Microsoft 1414: / Altera 1172:)"
found=0
for dev in /sys/bus/pci/devices/*/; do
    v=$(cat "$dev/vendor" 2>/dev/null)
    case "$v" in
      0x1414|0x1172)
        found=1
        printf '%s  %s:%s\n' "$(basename "$dev")" "$v" "$(cat "$dev/device" 2>/dev/null)"
        for f in current_link_speed current_link_width max_link_speed max_link_width numa_node enable; do
            printf '    %-20s = %s\n' "$f" "$(cat "$dev/$f" 2>/dev/null)"
        done
        drv=$(basename "$(readlink "$dev/driver" 2>/dev/null)" 2>/dev/null)
        printf '    %-20s = %s\n' "driver" "${drv:-aucun}"
        ;;
    esac
done
[ "$found" = 1 ] || echo "aucune carte FPGA détectée"

hr "SLOTS PCIe"
DMIDECODE=$(command -v dmidecode || command -v /usr/sbin/dmidecode || true)
if [ -n "$DMIDECODE" ]; then
    asroot "$DMIDECODE" -t slot 2>/dev/null | grep -E "Designation|Type:|Data Bus Width|Current Usage|Bus Address" || echo "(dmidecode nécessite root)"
else echo "dmidecode absent"; fi

hr "GPUs ET NVLINK"
if has nvidia-smi; then
    nvidia-smi --query-gpu=index,name,memory.total,pcie.link.gen.current,pcie.link.width.current --format=csv 2>/dev/null
    nvidia-smi nvlink -s 2>/dev/null | head -20
    nvidia-smi topo -m 2>/dev/null | head -8
else echo "nvidia-smi absent"; fi

hr "USB / FTDI (JTAG embarqué)"
lsusb 2>/dev/null | grep -iE "0403|ftdi|future technology" || echo "aucun FTDI visible dans lsusb"
for d in /sys/bus/usb/devices/*/; do
    v=$(cat "$d/idVendor" 2>/dev/null)
    [ "$v" = "0403" ] && echo "trouvé: $(basename "$d") $v:$(cat "$d/idProduct" 2>/dev/null) $(cat "$d/product" 2>/dev/null)"
done
lsmod 2>/dev/null | grep -E "^ftdi_sio|^usbserial" || echo "ftdi_sio non chargé"
ls /dev/ttyUSB* /dev/ttyACM* 2>/dev/null || echo "aucun port série USB"
if has journalctl && journalctl -k -n 1 >/dev/null 2>&1; then
    echo "--- derniers échecs d'énumération USB ---"
    journalctl -k --no-pager 2>/dev/null | grep -iE "unable to enumerate|device descriptor read|not accepting address" | tail -5 || echo "(aucun)"
fi

hr "INSTALLATIONS QUARTUS"
for q in "$HOME"/intelFPGA/*/quartus "$HOME"/intelFPGA_std/*/quartus "$HOME"/altera_pro/*/quartus; do
    [ -d "$q" ] || continue
    ed=$(grep -m1 -iE "^Edition=" "$q/version.txt" 2>/dev/null | cut -d= -f2)
    ver=$(grep -m1 -iE "^Version=" "$q/version.txt" 2>/dev/null | cut -d= -f2)
    fam=$([ -d "$q/common/devinfo/stratixv" ] && echo "stratixv OK" || echo "stratixv ABSENT")
    printf '%-42s %-10s %-9s %s\n' "${q/#$HOME/~}" "$ver" "$ed" "$fam"
done

hr "BIBLIOTHÈQUES DE COMPATIBILITÉ"
D="${FPGA_COMPAT_DIR:-$HOME/fpga-compat}"
for so in lib64/libnsl.so.1 usr/lib64/libgthread-2.0.so.0; do
    [ -e "$D/$so" ] && echo "OK       $so" || echo "MANQUANT $so  (→ bash tools/setup_compat_libs.sh)"
done

hr "LICENCE QUARTUS"
if [ -n "${LM_LICENSE_FILE:-}" ]; then echo "LM_LICENSE_FILE=$LM_LICENSE_FILE"
elif [ -f "$HOME/.altera.quartus/license.dat" ]; then echo "présente mais non exportée (~/.altera.quartus/license.dat)"
else echo "AUCUNE licence → 'Error (292025): License file is not specified.'"; fi
[ -f "$HOME/Data13TB/stephane/Downloads/LR-"*"_License.dat" ] 2>/dev/null && \
    echo "⚠ un fichier LR-*_License.dat existe dans Downloads/ : vérifier son HOSTID contre 'lmutil lmhostid'"

hr "INSTALLEUR QUARTUS (réinstallation éventuelle)"
INST=$(ls -1 "$HOME"/Data13TB/stephane/Downloads/Quartus-*-linux-complete.tar "$HOME"/Downloads/Quartus-*-linux-complete.tar 2>/dev/null | head -1)
if [ -n "$INST" ]; then
    echo "OK  $INST ($(du -h "$INST" 2>/dev/null | cut -f1))"
    echo "    → contient components/stratixv-*.qdz — cf. docs/toolchain.md §7"
else
    echo "aucune archive Quartus-*-linux-complete.tar dans Downloads/"
fi

hr "SIMULATION"
for b in "$HOME/altera_pro/26.1/questa_fse/bin/vsim"; do
    [ -x "$b" ] && echo "OK  $b" || echo "--  $b"
done
# cocotb peut être installé hors PATH (~/.local, venv, pip --break-system-packages)
CV=$(python3 -c "import cocotb; print(cocotb.__version__)" 2>/dev/null)
if [ -n "$CV" ]; then echo "OK  cocotb $CV"
elif has cocotb-config; then echo "OK  cocotb $(cocotb-config --version 2>/dev/null)"
else echo "--  cocotb non importable par python3"; fi
