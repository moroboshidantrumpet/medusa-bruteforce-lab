# 🔐 Ataques de Força Bruta com Medusa e Kali Linux

> Projeto prático do desafio da **DIO**: implementar, documentar e compartilhar um laboratório de **ataques de força bruta** usando **Kali Linux** e a ferramenta **Medusa**, contra ambientes vulneráveis (**Metasploitable 2** / **DVWA**), simulando cenários de ataque e exercitando **medidas de prevenção**.

> ⚠️ **Aviso legal / ético:** Todo o conteúdo deste repositório foi produzido em **ambiente de laboratório isolado**, com VMs sob meu controle e em rede fechada. Ataques de força bruta contra sistemas de terceiros, sem autorização explícita por escrito, são **ilegais**. Use este material **apenas para estudo e em ambientes autorizados**.

---

## 📑 Índice

1. [Objetivos](#-objetivos)
2. [Topologia do laboratório](#-topologia-do-laboratório)
3. [Configuração do ambiente](#-configuração-do-ambiente)
4. [Reconhecimento (Nmap)](#-reconhecimento-nmap)
5. [Cenário 1 — Força bruta em FTP](#-cenário-1--força-bruta-em-ftp)
6. [Cenário 2 — Formulário web (DVWA)](#-cenário-2--formulário-web-dvwa)
7. [Cenário 3 — Password spraying em SMB](#-cenário-3--password-spraying-em-smb)
8. [Wordlists](#-wordlists)
9. [Medidas de mitigação](#-medidas-de-mitigação)
10. [Conclusão e aprendizados](#-conclusão-e-aprendizados)
11. [Referências](#-referências)

---

## 🎯 Objetivos

- Compreender ataques de força bruta em diferentes serviços (FTP, Web, SMB).
- Utilizar o **Kali Linux** e o **Medusa** para auditoria de segurança em ambiente controlado.
- Documentar processos técnicos de forma clara e estruturada.
- Reconhecer vulnerabilidades comuns e propor medidas de mitigação.
- Usar o **GitHub** como portfólio técnico.

---

## 🗺️ Topologia do laboratório

| Máquina           | Papel      | Sistema            | IP (exemplo)     |
|-------------------|------------|--------------------|------------------|
| Kali Linux        | Atacante   | Kali Rolling       | `192.168.56.10`  |
| Metasploitable 2  | Alvo       | Ubuntu vulnerável  | `192.168.56.20`  |

- **Virtualizador:** **QEMU/KVM** (host **Gentoo Linux**) — alternativa ao VirtualBox, mais leve e com aceleração por hardware. O desafio é flexível quanto à ferramenta.
- **Rede:** bridge interna isolada `labnet`, **sem rota para a internet**.

> 📷 _Sugestão: coloque em `images/topologia.png` um diagrama simples das duas VMs na rede interna._

---

## ⚙️ Configuração do ambiente (QEMU/KVM no Gentoo)

Optei por **QEMU/KVM** em vez do VirtualBox: é mais leve, usa aceleração por hardware (KVM) e
permite automatizar todo o laboratório por linha de comando. Toda a configuração está no script
[`scripts/setup-qemu.sh`](scripts/setup-qemu.sh).

> O desafio permite adaptar as ferramentas à sua realidade — por isso o ambiente roda em QEMU,
> mas as VMs (**Kali** e **Metasploitable 2**) e os cenários de ataque são exatamente os propostos.
> Para quem preferir o VirtualBox, basta importar as mesmas imagens e usar uma **Rede Interna**.

### 1. Dependências (Portage)

No Gentoo, garanta o QEMU com o alvo `x86_64` e o suporte a bridge:

```bash
# /etc/portage/package.use/qemu
app-emulation/qemu QEMU_SOFTMMU_TARGETS="x86_64" bridge gtk spice usb
```
```bash
sudo emerge -av app-emulation/qemu sys-apps/iproute2
```

Confirme o KVM e entre no grupo `kvm`:

```bash
grep -c -E '(vmx|svm)' /proc/cpuinfo    # > 0 (VT-x/AMD-V ativo na BIOS)
sudo modprobe kvm_intel                 # ou: sudo modprobe kvm_amd
ls -l /dev/kvm                          # deve existir
sudo gpasswd -a "$USER" kvm             # relogue após isso
```

> O `qemu-bridge-helper` no Gentoo fica em `/usr/libexec/qemu-bridge-helper`. Como o script sobe
> as VMs via `sudo`, não é preciso `setuid`; para rodar sem `sudo`, use `sudo chmod u+s` nele.

### 2. Preparar os discos

```bash
# imagens em ~/qemu-lab/ : Metasploitable.vmdk (extraído do .zip) e kali.qcow2
./scripts/setup-qemu.sh deps       # mostra/confere as dependências
./scripts/setup-qemu.sh convert    # Metasploitable.vmdk -> metasploitable2.qcow2
```

### 3. Rede isolada e subir as VMs

```bash
./scripts/setup-qemu.sh net-up     # cria a bridge interna "labnet" (sem internet)
./scripts/setup-qemu.sh target     # terminal 1: Metasploitable 2 (alvo)
./scripts/setup-qemu.sh kali       # terminal 2: Kali (atacante)
```

Como a bridge não tem DHCP, defina IPs estáticos na mesma faixa **dentro de cada VM**:

```bash
# Kali (atacante)
sudo ip addr add 192.168.56.10/24 dev eth0 && sudo ip link set eth0 up
# Metasploitable 2 (alvo)
sudo ifconfig eth0 192.168.56.20 netmask 255.255.255.0 up
```

### 4. Validar a conectividade (a partir do Kali)

```bash
ping -c 3 192.168.56.20
```

Ao encerrar o laboratório, remova a bridge: `./scripts/setup-qemu.sh net-down`.

> 📷 _Sugestão: salve em `images/` um print das duas janelas do QEMU e do `ping` entre elas._

---

## 🔍 Reconhecimento (Nmap)

Antes de atacar, enumere os serviços expostos no alvo:

```bash
nmap -sV -p- 192.168.56.20
```

Serviços esperados no Metasploitable 2:

| Porta | Serviço | Usado em        |
|-------|---------|-----------------|
| 21    | FTP     | Cenário 1       |
| 80    | HTTP    | Cenário 2 (DVWA)|
| 139/445 | SMB   | Cenário 3       |

![Scan nmap -sV do alvo Metasploitable 2](images/nmap.jpg)

---

## 🧨 Cenário 1 — Força bruta em FTP

Ataque de força bruta contra o serviço FTP usando um usuário conhecido e uma wordlist de senhas:

```bash
medusa -h 192.168.56.20 -u msfadmin -P wordlists/senhas.txt -M ftp
```

Parâmetros:
- `-h` → host alvo
- `-u` → usuário único (use `-U wordlists/usuarios.txt` para vários)
- `-P` → arquivo de senhas
- `-M ftp` → módulo FTP

**Validação do acesso** (após encontrar a credencial):
```bash
ftp 192.168.56.20
# login com a credencial descoberta
```

**Evidência** — Medusa encontrando `msfadmin:msfadmin` no FTP:

![Medusa FTP encontrando a senha msfadmin](images/ftp-medusa.jpg)

Variação testando uma **lista de usuários × senhas** (`-U wordlists/usuarios.txt`):

![Medusa FTP com lista de usuários e senhas](images/ftp-medusa-matriz.jpg)

---

## 🌐 Cenário 2 — Formulário web (DVWA)

O DVWA já vem instalado no Metasploitable 2 e é servido pelo Apache em
`http://192.168.56.20/dvwa/` (porta 80). O login padrão é `admin` / `password`
— mas esses usuários só existem **após** inicializar o banco em
`http://192.168.56.20/dvwa/setup.php` (**Create / Reset Database**).

### Por que não bastou "rodar a ferramenta"

Este cenário rendeu as melhores lições do laboratório:

- **Medusa (`-M http`)** → só faz **HTTP Basic auth**, não login por formulário.
  Rodando contra o `login.php`, ele recebe `200 OK` para qualquer requisição e
  marca a **primeira senha como sucesso** (falso positivo):

  ![Medusa http marcando a primeira senha como falso positivo](images/dvwa-medusa-falso-positivo.jpg)
- **Hydra (`http-post-form`)** → sem manter a sessão, a mensagem de falha se perde
  no redirect e ele marca **todas** as senhas como válidas (falso positivo oposto).
  Além disso, o parser do Hydra 9.7 deste ambiente não aceitou as condições `F=`/`S=`
  junto do cookie.

Diagnóstico com `curl` mostrou o critério real de sucesso/falha:

```bash
curl -s -c /tmp/ck "http://192.168.56.20/dvwa/login.php" -o /dev/null
# senha errada → corpo contém:  <div class="message">Login failed</div>
# senha certa  → redireciona para index.php: "<title>... :: Welcome</title>"
```

![Diagnóstico com curl: Login failed na senha errada vs página Welcome na certa](images/dvwa-curl-diagnostico.jpg)

**Descoberta-chave:** o nível `security=low` **não afeta o `login.php`** — ele só muda as
páginas de vulnerabilidade internas. O que o ataque precisa é apenas de uma **sessão
válida (`PHPSESSID`)**.

### Solução — script próprio com `curl`

Mantendo o mesmo cookie entre as tentativas e checando a string `Login failed`:

```bash
./scripts/dvwa_bruteforce.sh 192.168.56.20 admin wordlists/senhas.txt
```
```text
[-] falhou: ...
[+] SENHA ENCONTRADA → admin : password
```

O script [`scripts/dvwa_bruteforce.sh`](scripts/dvwa_bruteforce.sh) inicia a sessão,
percorre a wordlist reaproveitando o `PHPSESSID` e para no primeiro sucesso.

**Evidência** — script encontrando `admin:password`:

![dvwa_bruteforce.sh encontrando admin:password](images/dvwa-bruteforce.jpg)

---

## 🖧 Cenário 3 — Password spraying em SMB

Em vez de muitas senhas contra um usuário, testamos **uma senha** contra **vários usuários** (reduz bloqueios).

1. **Enumere usuários:**
   ```bash
   enum4linux -U 192.168.56.20
   ```
2. **Password spraying:**
   ```bash
   medusa -H wordlists/alvos.txt -U wordlists/usuarios.txt -p "senha123" -M smbnt
   ```
   - `-H` → hosts alvo
   - `-U` → lista de usuários
   - `-p` → senha única (spraying)

**Evidência** — enumeração de usuários com `enum4linux`:

![Enumeração de usuários SMB com enum4linux](images/smb-enum4linux-1.jpg)

Password spraying com Medusa (`-M smbnt`, uma senha para vários usuários):

![Password spraying SMB com Medusa](images/smb-spraying.jpg)

---

## 📝 Wordlists

Wordlists simples usadas no laboratório (em `wordlists/`):

- [`senhas.txt`](wordlists/senhas.txt) — senhas comuns/fracas.
- [`usuarios.txt`](wordlists/usuarios.txt) — usuários típicos do Metasploitable 2.
- [`alvos.txt`](wordlists/alvos.txt) — IP(s) do(s) alvo(s).

Para cenários maiores, o Kali já inclui `rockyou.txt` em `/usr/share/wordlists/`.

---

## 🛡️ Medidas de mitigação

| Vetor            | Mitigação                                                                 |
|------------------|---------------------------------------------------------------------------|
| Senhas fracas    | Política de senhas fortes + gerenciador de senhas                         |
| Tentativas infinitas | Bloqueio de conta após N falhas; **fail2ban**; rate limiting           |
| Credenciais padrão | Remover/trocar contas e senhas default (ex.: `msfadmin`)                |
| Falta de 2º fator | Habilitar **MFA / 2FA**                                                   |
| Serviços expostos | Desativar serviços não usados; firewall; segmentação de rede             |
| Sem monitoramento | Logs centralizados e alertas de múltiplas falhas de login (SIEM)         |
| FTP/SMB legados   | Preferir SFTP/FTPS; desativar SMBv1; restringir por IP                   |

---

## 🎓 Conclusão e aprendizados

- Ataques de força bruta exploram **senhas fracas** e **ausência de bloqueio** — não falhas sofisticadas.
- O **reconhecimento (Nmap)** é tão importante quanto o ataque em si.
- **Password spraying** é uma técnica furtiva que contorna bloqueios por usuário.
- A defesa mais eficaz combina **senhas fortes + MFA + bloqueio + monitoramento**.

> _Descreva aqui, com suas palavras, o que você aprendeu e as dificuldades que encontrou — essa reflexão é o que mais valoriza o portfólio._

---

## 📚 Referências

- [Kali Linux — Site Oficial](https://www.kali.org/)
- [DVWA — Damn Vulnerable Web Application](https://github.com/digininja/DVWA)
- [Medusa — Documentação](http://foofus.net/goons/jmk/medusa/medusa.html)
- [Nmap — Manual Oficial](https://nmap.org/book/man.html)
- [GitHub Markdown — Guia de sintaxe](https://docs.github.com/pt/get-started/writing-on-github)

---

> Projeto desenvolvido para o desafio da [DIO](https://www.dio.me/).
