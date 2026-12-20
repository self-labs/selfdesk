#!/usr/bin/env bash
#
# tela-local.sh
# Monitor ligado no servidor pede senha; o SelfDesk continua sem senha.
# Guia: homeassistant docs/debian-server.md (Secao 5.1) e README deste repositorio.
#
# Antes: a sessao XFCE do rd-session@ rodava no Xorg do tty7, na placa de video.
# Quem ligasse um monitor no HDMI caia nela ja logado, com teclado e mouse.
# Depois: a sessao roda num X virtual (Xvfb :0), sem seat, sem tty, sem placa de
# video e sem teclado/mouse fisicos. So o SelfDesk ve essa tela. O monitor mostra
# o login de texto do tty1, que pede usuario e senha.
#
# Instalar e rodar (como o usuario da sessao, pelo SSH, nunca pelo SelfDesk):
#   ssh -t CLIENTE 'curl -fsSLo ~/tela-local.sh https://raw.githubusercontent.com/self-labs/selfdesk/master/client/tela-local.sh && bash ~/tela-local.sh aplicar'
#   bash ~/tela-local.sh estado         # so mostra o estado (e a tela que o SelfDesk pegou)
#   bash ~/tela-local.sh remover-google # tira o Google Remote Desktop (o aplicar ja chama)
#   bash ~/tela-local.sh desfazer       # volta ao Xorg no tty7
#   bash ~/tela-local.sh grub           # senha no GRUB, sem modo de recuperacao
#   bash ~/tela-local.sh grub-desfazer
# Conferir com reboot (tres seguidos), nunca so com restart.
#
# Limite: o disco nao e criptografado. Quem tirar o disco ou dar boot por pendrive
# le os arquivos. Senha na BIOS e boot travado no disco interno fecham o pendrive.
set -uo pipefail
export DEBIAN_FRONTEND=noninteractive
U=$(id -un)
UNIT=/etc/systemd/system/rd-session@.service
BKP=/var/backups/tela-local
XINITRC=/usr/local/bin/rd-xinitrc

confirma() { read -r -p "$1 Digite SIM: " ok; [ "$ok" = "SIM" ]; }

reinicia_sessao() { # $1 = tty que o monitor fisico deve mostrar
  sudo systemctl daemon-reload
  sudo systemctl stop "rd-session@$U"
  # O X da sessao anterior mora no session-N.scope do logind, fora do cgroup do servico:
  # o stop nao o mata, ele segura o :0 e a sessao nova entra em loop (visto em dois servidores).
  # Encerra as sessoes graficas (Type=x11, Service=login) que sobraram deste usuario.
  local s
  for s in $(loginctl list-sessions --no-legend | awk -v u="$U" '$3==u {print $1}'); do
    if [ "$(loginctl show-session "$s" -p Type --value)" = x11 ] && [ "$(loginctl show-session "$s" -p Service --value)" = login ]; then
      sudo loginctl terminate-session "$s"
    fi
  done
  sleep 3
  sudo systemctl start "rd-session@$U"
  sleep 5
  sudo systemctl restart SelfDesk
  sudo chvt "$1"
  sleep 8
}

estado() {
  echo "rd-session=$(systemctl is-active "rd-session@$U") SelfDesk=$(systemctl is-active SelfDesk) X0=$([ -S /tmp/.X11-unix/X0 ] && echo ok || echo FALTA) tty_na_tela=$(cat /sys/class/tty/tty0/active)"
  pgrep -a 'Xvfb|Xorg' || echo "nenhum X rodando"
  if command -v xset >/dev/null; then
    DISPLAY=:0 XAUTHORITY=/dev/null xset q >/dev/null 2>&1 && echo "X :0 SEM cookie (qualquer conta local conecta)" || echo "X :0 pede cookie: ok"
  fi
  local p dono
  for p in $(pgrep -f '^/usr/share/SelfDesk/selfdesk --server'); do
    dono=$(ps -o user= -p "$p")
    if [ "$dono" = "$U" ]; then
      echo "SelfDesk --server $p: usuario $dono, $(tr '\0' '\n' < "/proc/$p/environ" | grep '^DISPLAY=') (o certo e DISPLAY=:0)"
    else
      echo "SelfDesk --server $p: usuario $dono ERRADO (o certo e $U): rode bash ~/tela-local.sh aplicar"
    fi
  done
  pgrep -f '^/usr/share/SelfDesk/selfdesk --server' >/dev/null || echo "SelfDesk --server: nao esta rodando"
  for s in $(loginctl list-sessions --no-legend | awk -v u="$U" '$3==u {print $1}'); do
    echo "sessao $s: $(loginctl show-session "$s" -p Seat -p TTY -p Type -p State | paste -sd' ')"
  done
}

remover_google() {
  # O Google Remote Desktop abre outro XFCE do mesmo usuario (:20). Fora do seat0 o
  # SelfDesk segue o xfce4-panel mais novo do usuario e pularia para o :20 (visto num
  # cliente em 20/12/2026). Decisao de 20/12/2026: acesso remoto so por SSH + SelfDesk.
  if ! dpkg -s chrome-remote-desktop >/dev/null 2>&1 && ! systemctl cat chrome-remote-desktop@.service >/dev/null 2>&1; then
    echo "Google Remote Desktop nao instalado."; return 0
  fi
  confirma "Remover o Google Remote Desktop (o acesso fica SSH + SelfDesk)?" || return 1
  local home; home=$(getent passwd "$U" | cut -d: -f6)
  # Guarda so os drop-ins (consulta). O registro do host (chave privada e token da conta
  # Google) NAO e guardado: nao serve sozinho e nao deve sobrar no disco.
  sudo install -d -m 700 -o root -g root "$BKP"
  sudo sh -c 'umask 077; tar -czf "$0" --ignore-failed-read -C / etc/systemd/system/chrome-remote-desktop@.service.d 2>/dev/null' "$BKP/google-remote-desktop-dropins.tgz"
  sudo systemctl disable --now "chrome-remote-desktop@$U" 2>/dev/null
  # O Xvfb da sessao do SelfDesk nao pode sair num autoremove futuro.
  sudo apt-mark manual xvfb >/dev/null 2>&1
  sudo apt-get purge -y chrome-remote-desktop || return 1
  sudo rm -rf /etc/systemd/system/chrome-remote-desktop@.service.d "$home/.config/chrome-remote-desktop" "$home/.chrome-remote-desktop-session"
  sudo systemctl daemon-reload
  echo "Google Remote Desktop removido (drop-ins em $BKP/google-remote-desktop-dropins.tgz)."
  echo "Falta, na conta Google do cliente: remotedesktop.google.com > este computador > Remover."
}

aplicar() {
  [ "$U" != root ] || { echo "Rode como o usuario da sessao (ex.: hubb), nao como root."; exit 1; }
  systemctl cat "rd-session@$U" >/dev/null 2>&1 || { echo "ABORTADO: rd-session@$U nao existe."; exit 1; }
  # Com o Google Remote Desktop (outro XFCE do mesmo usuario, :20) o SelfDesk pularia
  # para o :20: ele sai antes (ver remover_google).
  remover_google || { echo "ABORTADO: com o Google Remote Desktop o SelfDesk passaria para a tela :20."; exit 1; }

  echo ">> 1/4 instalar Xvfb (sem recommends)"
  sudo apt-get install -y --no-install-recommends xvfb xauth || exit 1
  sudo apt-mark manual xvfb >/dev/null

  echo ">> 2/4 guardar a unit atual em $BKP"
  sudo install -d -m 700 -o root -g root "$BKP"
  sudo test -f "$BKP/rd-session@.service" || sudo cp -a "$UNIT" "$BKP/rd-session@.service"

  echo ">> 3/4 escrever a sessao virtual"
  sudo tee "$XINITRC" >/dev/null <<'XRC'
#!/bin/sh
# Sessao XFCE do rd-session@ (Xvfb). O Xvfb sobe com teclado "us": aplica o do sistema.
[ -r /etc/default/keyboard ] && . /etc/default/keyboard
setxkbmap -model "${XKBMODEL:-pc105}" -layout "${XKBLAYOUT:-us}" ${XKBVARIANT:+-variant "$XKBVARIANT"} ${XKBOPTIONS:+-option "$XKBOPTIONS"} 2>/dev/null
# stdin = /dev/null: nada da sessao pode ler de um terminal (evita o congelamento por SIGTTIN).
exec /etc/xdg/xfce4/xinitrc "$@" </dev/null
XRC
  sudo chmod 755 "$XINITRC"
  sudo tee "$UNIT" >/dev/null <<'UNITXT'
[Unit]
Description=Sessao grafica XFCE virtual (Xvfb :0) para o SelfDesk (%i)
After=systemd-user-sessions.service

[Service]
User=%i
# Sessao SEM seat e SEM tty: o Xvfb nao usa placa de video, teclado nem mouse
# fisicos. O monitor HDMI mostra o login do tty1 (pede senha); so o SelfDesk ve
# esta tela. PAMName cria a sessao no logind; Type=x11 vem do drop-in 10-session-type.
PAMName=login
StandardInput=null
StandardOutput=journal
StandardError=journal
Type=simple
# Cookie MIT novo a cada partida: so quem le /home/%i/.Xauthority (o usuario e o root)
# conecta no :0. Sem -auth qualquer conta local conectava. -nolisten local fecha o
# socket abstrato (fica so o /tmp/.X11-unix/X0).
Environment=XAUTHORITY=/home/%i/.Xauthority
ExecStartPre=/bin/sh -c 'umask 077; f="$HOME/.Xauthority"; touch "$f"; xauth -q -f "$f" remove :0 2>/dev/null; xauth -q -f "$f" add :0 . "$(mcookie)"'
ExecStart=/usr/bin/dbus-run-session -- /usr/bin/xinit /usr/local/bin/rd-xinitrc -- /usr/bin/Xvfb :0 -auth /home/%i/.Xauthority -screen 0 1920x1080x24 -nolisten tcp -nolisten local
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
UNITXT
  sudo mkdir -p /etc/systemd/system/rd-session@.service.d
  printf '[Service]\nEnvironment=XDG_SESSION_TYPE=x11\n' | sudo tee /etc/systemd/system/rd-session@.service.d/10-session-type.conf >/dev/null
  # Fora do seat0 o SelfDesk pega a PRIMEIRA sessao ativa do loginctl que nao seja tty.
  # No systemd 256+ (Debian 13) um usuario com linger (ex.: o do UniFi OS Server) tem uma
  # sessao "manager" (Type=unspecified) que pode vir antes; o SelfDesk trata unspecified
  # pelo XDG_SESSION_TYPE do proprio servico (x11 se vazio), escolhe esse usuario e o
  # --server sem o cookie do :0 nao conecta (visto num cliente em 20/12/2026). Com tty, as
  # sessoes sem tipo e as de SSH sao puladas e sobra a Type=x11 desta sessao.
  sudo mkdir -p /etc/systemd/system/SelfDesk.service.d
  printf '[Service]\nEnvironment=XDG_SESSION_TYPE=tty\n' | sudo tee /etc/systemd/system/SelfDesk.service.d/20-escolhe-sessao-x11.conf >/dev/null

  echo ">> 4/4 trocar agora (a tela do SelfDesk cai uns 20 s e volta; SSH e containers seguem)"
  confirma "Trocar agora?" || { sudo systemctl daemon-reload; echo "Troca adiada: vale no proximo boot."; return; }
  reinicia_sessao 1
  estado
  echo
  echo "Esperado: Xvfb rodando, --server com usuario $U e DISPLAY=:0, sessao com Seat= vazio e Type=x11, tty_na_tela=1."
  echo "Agora conecte pelo SelfDesk. Se nao abrir: bash ~/tela-local.sh desfazer"
}

desfazer() {
  sudo test -f "$BKP/rd-session@.service" || { echo "Sem backup em $BKP: nada a desfazer."; exit 1; }
  sudo cp -a "$BKP/rd-session@.service" "$UNIT"
  sudo rm -f /etc/systemd/system/SelfDesk.service.d/20-escolhe-sessao-x11.conf
  reinicia_sessao 7
  estado
  echo "Voltou ao Xorg no tty7 (monitor HDMI mostra a sessao aberta, sem senha)."
}

grub() {
  local G10=/etc/grub.d/10_linux SENHA=/etc/grub.d/01_senha p1 p2 hash
  grep -q '^CLASS="--class gnu-linux --class gnu --class os' "$G10" || { echo "ABORTADO: linha CLASS do $G10 diferente do esperado."; exit 1; }
  echo "Senha do GRUB (usuario 'admin'). Guarde no Bitwarden: so serve para editar o boot."
  read -r -s -p "Senha: " p1; echo
  read -r -s -p "De novo: " p2; echo
  [ -n "$p1" ] && [ "$p1" = "$p2" ] || { echo "Senhas vazias ou diferentes."; exit 1; }
  hash=$(printf '%s\n%s\n' "$p1" "$p1" | grub-mkpasswd-pbkdf2 | grep -o 'grub\.pbkdf2\.[^ ]*')
  unset p1 p2
  [ -n "$hash" ] || { echo "ABORTADO: grub-mkpasswd-pbkdf2 nao gerou o hash."; exit 1; }

  sudo install -d -m 700 -o root -g root "$BKP"
  sudo test -f "$BKP/10_linux" || sudo cp -a "$G10" "$BKP/10_linux"
  sudo test -f "$BKP/grub.default" || sudo cp -a /etc/default/grub "$BKP/grub.default"

  # superusuario: editar entradas (tecla e) e abrir o console do GRUB pedem senha.
  printf '#!/bin/sh\ncat <<EOF\nset superusers="admin"\npassword_pbkdf2 admin %s\nEOF\n' "$hash" | sudo tee "$SENHA" >/dev/null
  sudo chmod 700 "$SENHA"
  # --unrestricted: o boot normal NAO pede senha (o servidor volta sozinho apos queda de luz).
  grep -q -- '--unrestricted' "$G10" || sudo sed -i 's/^CLASS="--class gnu-linux --class gnu --class os/& --unrestricted/' "$G10"
  # Sem "modo de recuperacao": no Ubuntu ele abre um shell de root sem senha.
  if grep -q '^GRUB_DISABLE_RECOVERY=' /etc/default/grub; then
    sudo sed -i 's/^GRUB_DISABLE_RECOVERY=.*/GRUB_DISABLE_RECOVERY="true"/' /etc/default/grub
  else
    echo 'GRUB_DISABLE_RECOVERY="true"' | sudo tee -a /etc/default/grub >/dev/null
  fi
  sudo update-grub || { echo "update-grub falhou: desfazendo"; grub_desfazer; exit 1; }

  local cfg=/boot/grub/grub.cfg primeira
  # Com senha no grub.cfg ele fica legivel so pelo root: ler com sudo.
  primeira=$(sudo grep -m1 '^menuentry ' "$cfg")
  if ! sudo grep -q '^set superusers="admin"' "$cfg" || ! echo "$primeira" | grep -q -- '--unrestricted' || sudo grep -Eq '^[[:space:]]*linux[[:space:]].*[[:space:]](recovery|single)([[:space:]]|$)' "$cfg"; then
    echo "ABORTADO: grub.cfg nao ficou como esperado (o boot podia travar pedindo senha). Desfazendo."
    grub_desfazer; exit 1
  fi
  echo "OK: boot normal sem senha; editar o boot, console do GRUB e menus avancados pedem senha; sem modo de recuperacao."
  echo "Primeira entrada: $primeira"
}

grub_desfazer() {
  sudo test -f "$BKP/10_linux" && sudo cp -a "$BKP/10_linux" /etc/grub.d/10_linux
  sudo test -f "$BKP/grub.default" && sudo cp -a "$BKP/grub.default" /etc/default/grub
  sudo rm -f /etc/grub.d/01_senha
  sudo update-grub
  echo "GRUB voltou ao original."
}

case "${1:-}" in
  aplicar) aplicar ;;
  desfazer) desfazer ;;
  estado) estado ;;
  remover-google) remover_google ;;
  grub) grub ;;
  grub-desfazer) grub_desfazer ;;
  *) echo "Uso: bash $0 aplicar|desfazer|estado|remover-google|grub|grub-desfazer"; exit 1 ;;
esac
