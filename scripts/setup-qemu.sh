#!/usr/bin/env bash
#
# setup-qemu.sh — provisiona o laboratório (Kali + Metasploitable 2) usando QEMU/KVM.
#
# Alternativa ao VirtualBox: cria uma bridge ISOLADA (sem internet), converte o
# disco do Metasploitable para qcow2 e sobe as duas VMs na mesma rede interna.
#
# USO EXCLUSIVO EM AMBIENTE AUTORIZADO / ISOLADO.
#
# Subcomandos:
#   ./setup-qemu.sh deps      # mostra os pacotes necessários
#   ./setup-qemu.sh convert   # converte Metasploitable.vmdk -> qcow2
#   ./setup-qemu.sh net-up    # cria a bridge isolada "labnet"
#   ./setup-qemu.sh net-down  # remove a bridge "labnet"
#   ./setup-qemu.sh target    # sobe a VM Metasploitable 2 (alvo)
#   ./setup-qemu.sh kali      # sobe a VM Kali (atacante)
#
set -euo pipefail

# ---------------------------------------------------------------------------
# Configuração (ajuste os caminhos das imagens conforme o seu ambiente)
# ---------------------------------------------------------------------------
LAB_DIR="${LAB_DIR:-/mnt/dados/akio/qemu-lab}"          # onde ficam os discos .qcow2
BRIDGE="${BRIDGE:-labnet}"                    # nome da rede interna isolada

# Discos
MSF_VMDK="${MSF_VMDK:-$LAB_DIR/Metasploitable.vmdk}"   # original extraído do .zip
MSF_QCOW="${MSF_QCOW:-$LAB_DIR/metasploitable2.qcow2}" # convertido
KALI_QCOW="${KALI_QCOW:-$LAB_DIR/kali.qcow2}"          # disco do Kali

# Pasta do host compartilhada com o Kali via 9p (o próprio repo do laboratório),
# para levar wordlists/scripts à VM sem precisar de rede. Monte dentro do Kali com:
#   sudo mount -t 9p -o trans=virtio,version=9p2000.L lab /mnt/lab
SHARE_DIR="${SHARE_DIR:-$(cd "$(dirname "$0")/.." && pwd)}"

# Recursos das VMs
TARGET_RAM="${TARGET_RAM:-1024}"              # Metasploitable: 512-1024 MB basta
KALI_RAM="${KALI_RAM:-4096}"
KALI_CPUS="${KALI_CPUS:-2}"

# IPs sugeridos (mesma faixa do README) — definidos DENTRO de cada VM, ver net-up
TARGET_IP="192.168.56.20"
KALI_IP="192.168.56.10"

# Caminho do helper varia por distro: Gentoo/Fedora usam /usr/libexec,
# Debian/Ubuntu usam /usr/lib/qemu. Detecta o primeiro que existir.
_find_helper() {
  for p in /usr/libexec/qemu-bridge-helper /usr/lib/qemu/qemu-bridge-helper; do
    [[ -x "$p" ]] && { echo "$p"; return; }
  done
  echo /usr/libexec/qemu-bridge-helper   # padrão Gentoo
}
BRIDGE_HELPER="${BRIDGE_HELPER:-$(_find_helper)}"

# ---------------------------------------------------------------------------
cmd="${1:-help}"

case "$cmd" in

  deps)
    cat <<'EOF'
[*] Gentoo (Portage):
    # Garanta as USE flags do app-emulation/qemu antes de emergir:
    #   QEMU_SOFTMMU_TARGETS="x86_64"  e, para a bridge, a flag "bridge" + qemu habilitado p/ virtio
    # Em /etc/portage/package.use/qemu, por exemplo:
    #   app-emulation/qemu QEMU_SOFTMMU_TARGETS="x86_64" bridge gtk spice usb
    sudo emerge -av app-emulation/qemu sys-apps/iproute2
    # (bridge-utils é opcional; o script usa "ip link", que vem do iproute2)

[*] KVM: ative o módulo e a virtualização por hardware:
    grep -c -E '(vmx|svm)' /proc/cpuinfo   # deve ser > 0 (ative VT-x/AMD-V na BIOS)
    sudo modprobe kvm_intel   # ou: sudo modprobe kvm_amd
    ls -l /dev/kvm                          # deve existir
    sudo gpasswd -a "$USER" kvm             # adicione-se ao grupo kvm (relogue depois)

[*] qemu-bridge-helper no Gentoo costuma ficar em /usr/libexec/ e precisa do setuid:
    ls -l /usr/libexec/qemu-bridge-helper
    sudo chmod u+s /usr/libexec/qemu-bridge-helper   # se ainda não estiver setuid
EOF
    ;;

  convert)
    [[ -f "$MSF_VMDK" ]] || { echo "[!] Não encontrei $MSF_VMDK" >&2; exit 1; }
    mkdir -p "$LAB_DIR"
    echo "[*] Convertendo $MSF_VMDK -> $MSF_QCOW (qcow2)"
    qemu-img convert -p -f vmdk -O qcow2 "$MSF_VMDK" "$MSF_QCOW"
    echo "[+] Pronto: $MSF_QCOW"
    ;;

  net-up)
    echo "[*] Criando bridge isolada '$BRIDGE' (sem rota para a internet)"
    sudo ip link add "$BRIDGE" type bridge 2>/dev/null || echo "    (bridge já existe)"
    sudo ip link set "$BRIDGE" up
    # Permite ao qemu-bridge-helper usar esta bridge
    if ! grep -q "allow $BRIDGE" /etc/qemu/bridge.conf 2>/dev/null; then
      sudo mkdir -p /etc/qemu
      echo "allow $BRIDGE" | sudo tee -a /etc/qemu/bridge.conf >/dev/null
    fi
    echo "[+] Bridge '$BRIDGE' pronta."
    echo "    Dentro das VMs, use IPs estáticos na mesma faixa, por exemplo:"
    echo "      Kali           -> ip addr add ${KALI_IP}/24 dev eth0 && ip link set eth0 up"
    echo "      Metasploitable -> ifconfig eth0 ${TARGET_IP} netmask 255.255.255.0 up"
    ;;

  net-down)
    echo "[*] Removendo bridge '$BRIDGE'"
    sudo ip link set "$BRIDGE" down 2>/dev/null || true
    sudo ip link delete "$BRIDGE" type bridge 2>/dev/null || true
    echo "[+] Removida."
    ;;

  target)
    [[ -f "$MSF_QCOW" ]] || { echo "[!] $MSF_QCOW não existe. Rode: $0 convert" >&2; exit 1; }
    echo "[*] Subindo Metasploitable 2 (alvo) na bridge '$BRIDGE'"
    sudo qemu-system-x86_64 \
      -enable-kvm -m "$TARGET_RAM" \
      -drive file="$MSF_QCOW",format=qcow2 \
      -netdev tap,id=net0,br="$BRIDGE",helper="$BRIDGE_HELPER" \
      -device e1000,netdev=net0,mac=52:54:00:12:34:20 \
      -display gtk -name "Metasploitable2 (ALVO)"
    ;;

  kali)
    [[ -f "$KALI_QCOW" ]] || { echo "[!] $KALI_QCOW não existe (coloque o disco do Kali aqui)." >&2; exit 1; }
    echo "[*] Subindo Kali (atacante) na bridge '$BRIDGE'"
    echo "    Repo compartilhado (9p, tag 'lab'): $SHARE_DIR"
    echo "    Dentro do Kali, monte com:"
    echo "      sudo mkdir -p /mnt/lab && sudo mount -t 9p -o trans=virtio,version=9p2000.L lab /mnt/lab"
    sudo qemu-system-x86_64 \
      -enable-kvm -m "$KALI_RAM" -smp "$KALI_CPUS" \
      -drive file="$KALI_QCOW",format=qcow2 \
      -netdev tap,id=net0,br="$BRIDGE",helper="$BRIDGE_HELPER" \
      -device e1000,netdev=net0,mac=52:54:00:12:34:10 \
      -virtfs local,path="$SHARE_DIR",mount_tag=lab,security_model=mapped-xattr,id=lab \
      -display gtk -name "Kali (ATACANTE)"
    ;;

  help|*)
    sed -n '2,20p' "$0"
    ;;
esac
