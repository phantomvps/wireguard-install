#!/usr/bin/env bash
# WireGuard VPN server setup for a fresh Ubuntu 22.04/24.04 or Debian 12/13 server.
# Guide: https://phantomvps.com/blog/wireguard-one-command-install
# Status: tested on fresh Ubuntu 24.04 and Debian 12 servers (9 December 2026). Use it on a fresh server and read it before you run it. Problems: support@phantomvps.com
#
#   bash wireguard.sh                 install the server and create the first client ("phone")
#   bash wireguard.sh add NAME        add another client
#   bash wireguard.sh remove NAME     remove a client
#   bash wireguard.sh list            list clients
#
# Optional settings (environment): WG_PORT (51820), WG_NET (10.8.0), WG_DNS (9.9.9.9),
# WG_ENDPOINT (public IP or host name; needed only if the server sits behind NAT).
#
# What it changes: installs wireguard, qrencode and iptables; writes /etc/wireguard/wg0.conf,
# /etc/sysctl.d/99-wireguard.conf and client files in /root/wireguard-clients; opens the UDP port
# in ufw only if ufw is already active. It does not turn a firewall on and does not touch SSH.
# No telemetry. The only network use is apt downloading packages from your distribution.
set -euo pipefail
umask 077

WG_IF=wg0
WG_DIR=/etc/wireguard
CONF=$WG_DIR/$WG_IF.conf
CLIENTS=/root/wireguard-clients
WG_PORT=${WG_PORT:-51820}
WG_NET=${WG_NET:-10.8.0}
WG_DNS=${WG_DNS:-9.9.9.9}

die() { echo "Error: $*" >&2; exit 1; }
need_root() { [ "$(id -u)" -eq 0 ] || die "run this as root (sudo bash wireguard.sh)"; }
valid_name() { [[ "$1" =~ ^[A-Za-z0-9_-]{1,32}$ ]] || die "client name: 1-32 letters, digits, - or _"; }

check_settings() {
  [[ "$WG_PORT" =~ ^[0-9]{1,5}$ ]] && [ "$WG_PORT" -ge 1 ] && [ "$WG_PORT" -le 65535 ] || die "WG_PORT must be 1-65535"
  [[ "$WG_NET" =~ ^([0-9]{1,3}\.){2}[0-9]{1,3}$ ]] || die "WG_NET must look like 10.8.0"
  [[ "$WG_DNS" =~ ^[0-9a-fA-F.:,\ ]+$ ]] || die "WG_DNS must be IP addresses"
  [[ -z "${WG_ENDPOINT:-}" || "$WG_ENDPOINT" =~ ^[A-Za-z0-9.-]+$ ]] || die "WG_ENDPOINT must be an IPv4 address or host name"
}

check_os() {
  [ -r /etc/os-release ] || die "cannot read /etc/os-release"
  . /etc/os-release
  case "${ID}:${VERSION_ID:-}" in
    ubuntu:22.04|ubuntu:24.04|debian:12|debian:13) ;;
    *) die "supported: Ubuntu 22.04/24.04 and Debian 12/13 (this is ${PRETTY_NAME:-unknown})" ;;
  esac
}

default_if() { ip -4 route show default | awk '{for(i=1;i<NF;i++) if($i=="dev"){print $(i+1); exit}}'; }

endpoint() {
  if [ -n "${WG_ENDPOINT:-}" ]; then echo "$WG_ENDPOINT"; return; fi
  local ip
  ip=$(ip -4 -o addr show dev "$1" scope global | awk '{split($4,a,"/"); print a[1]; exit}')
  [ -n "$ip" ] || die "no IPv4 address found on $1; set WG_ENDPOINT"
  case "$ip" in
    10.*|192.168.*|172.1[6-9].*|172.2[0-9].*|172.3[01].*|100.6[4-9].*|100.[7-9][0-9].*|100.1[01][0-9].*|100.12[0-7].*)
      die "the address $ip is private (server behind NAT); run again with WG_ENDPOINT=your.public.ip" ;;
  esac
  echo "$ip"
}

reload() { wg syncconf "$WG_IF" <(wg-quick strip "$WG_IF"); }

add_client() {
  local name=$1 n ip key pub psk
  valid_name "$name"
  [ -f "$CONF" ] || die "server is not installed yet"
  grep -qxF "# client: $name" "$CONF" && die "client '$name' already exists"
  for n in $(seq 2 254); do
    grep -qE "^AllowedIPs = ${WG_NET//./\\.}\.$n/32$" "$CONF" || break
    [ "$n" -lt 254 ] || die "no free address left"
  done
  ip=$WG_NET.$n
  key=$(wg genkey); pub=$(printf '%s' "$key" | wg pubkey); psk=$(wg genpsk)
  printf '\n# client: %s\n[Peer]\nPublicKey = %s\nPresharedKey = %s\nAllowedIPs = %s/32\n' "$name" "$pub" "$psk" "$ip" >>"$CONF"
  mkdir -p "$CLIENTS"
  cat >"$CLIENTS/$name.conf" <<EOF
[Interface]
PrivateKey = $key
Address = $ip/32
DNS = $WG_DNS

[Peer]
PublicKey = $(wg pubkey <"$WG_DIR/server.key")
PresharedKey = $psk
Endpoint = $(cat "$WG_DIR/endpoint"):$(awk '/^ListenPort/{print $3}' "$CONF")
AllowedIPs = 0.0.0.0/0, ::/0
PersistentKeepalive = 25
EOF
  if systemctl is-active --quiet "wg-quick@$WG_IF"; then reload; fi
  echo
  echo "Client '$name' saved to $CLIENTS/$name.conf"
  echo "Phone: open the WireGuard app, add a tunnel, scan this code:"
  qrencode -t ansiutf8 <"$CLIENTS/$name.conf"
}

remove_client() {
  local name=$1 tmp
  valid_name "$name"
  grep -qxF "# client: $name" "$CONF" 2>/dev/null || die "no client called '$name'"
  tmp=$(mktemp "$WG_DIR/.wg0.XXXXXX")
  awk -v m="# client: $name" '$0==m{skip=1; next} skip && /^# client: /{skip=0} !skip' "$CONF" >"$tmp"
  mv "$tmp" "$CONF"
  rm -f "$CLIENTS/$name.conf"
  if systemctl is-active --quiet "wg-quick@$WG_IF"; then reload; fi
  echo "Client '$name' removed."
}

install_server() {
  check_os
  [ ! -e "$CONF" ] || die "$CONF already exists. Use 'add NAME' for another client."
  local nif ep
  nif=$(default_if)
  [ -n "$nif" ] || die "no default network interface found"
  ep=$(endpoint "$nif")
  if ip -4 route show | grep -q "^${WG_NET//./\\.}\."; then die "the network $WG_NET.0/24 is already in use; set WG_NET"; fi

  export DEBIAN_FRONTEND=noninteractive
  apt-get update -q
  apt-get install -y -q wireguard qrencode iptables

  mkdir -p "$WG_DIR" "$CLIENTS"
  chmod 700 "$WG_DIR" "$CLIENTS"
  wg genkey >"$WG_DIR/server.key"
  echo "$ep" >"$WG_DIR/endpoint"
  cat >"$CONF" <<EOF
[Interface]
Address = $WG_NET.1/24
ListenPort = $WG_PORT
PrivateKey = $(cat "$WG_DIR/server.key")
PostUp = iptables -I FORWARD -i %i -j ACCEPT; iptables -I FORWARD -o %i -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT; iptables -t nat -A POSTROUTING -s $WG_NET.0/24 -o $nif -j MASQUERADE
PostDown = iptables -D FORWARD -i %i -j ACCEPT; iptables -D FORWARD -o %i -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT; iptables -t nat -D POSTROUTING -s $WG_NET.0/24 -o $nif -j MASQUERADE
EOF
  echo 'net.ipv4.ip_forward = 1' >/etc/sysctl.d/99-wireguard.conf
  chmod 644 /etc/sysctl.d/99-wireguard.conf
  sysctl -q -w net.ipv4.ip_forward=1

  if command -v ufw >/dev/null && ufw status | grep -q '^Status: active'; then
    ufw allow "$WG_PORT/udp" >/dev/null
    echo "ufw is active: opened UDP port $WG_PORT."
  fi

  if ! systemctl enable --quiet --now "wg-quick@$WG_IF"; then
    systemctl disable --quiet "wg-quick@$WG_IF" || true
    mv "$CONF" "$CONF.failed"
    die "WireGuard did not start. See: journalctl -u wg-quick@$WG_IF  (settings kept in $CONF.failed)"
  fi
  add_client "${CLIENT_NAME:-phone}"
  echo
  echo "Done. WireGuard is running on UDP port $WG_PORT."
  echo "If your provider has its own firewall, allow UDP $WG_PORT there too."
}

main() {
  need_root
  check_settings
  case "${1:-install}" in
    install) install_server ;;
    add) add_client "${2:?usage: wireguard.sh add NAME}" ;;
    remove) remove_client "${2:?usage: wireguard.sh remove NAME}" ;;
    list) sed -n 's/^# client: //p' "$CONF" ;;
    *) die "usage: wireguard.sh [install|add NAME|remove NAME|list]" ;;
  esac
}

# The whole file is read before anything runs, so a half-finished download does nothing.
main "$@"
