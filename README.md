# WireGuard one-command install

Turns a fresh Ubuntu 22.04/24.04 or Debian 12/13 server into your own WireGuard VPN and shows a QR code for your phone.

**Status: tested** on fresh Ubuntu 24.04 and Debian 12 servers on 9 December 2026 (install, a working client connection, a second run and a reboot). Use it on a fresh server and read it before you run it.

```
wget https://phantomvps.com/blog/wireguard.sh
less wireguard.sh
sudo bash wireguard.sh
```

More clients: `sudo bash wireguard.sh add laptop` (also `list` and `remove NAME`).
Settings: `WG_PORT`, `WG_NET`, `WG_DNS`, `WG_ENDPOINT`.

It installs wireguard, qrencode and iptables, enables IPv4 forwarding, and opens its port in ufw only if ufw is already on. No telemetry.

Full guide: https://phantomvps.com/blog/wireguard-one-command-install?ref=github

Made by the PhantomVPS team. Works with any provider. Use it lawfully.

Related: [server-install-scripts](https://github.com/phantomvps/server-install-scripts) (Docker, Fail2ban, Xray REALITY and more), [amneziawg-install](https://github.com/phantomvps/amneziawg-install) (WireGuard with obfuscation, for networks that block plain WireGuard), [ready apps](https://phantomvps.com/ready-apps?ref=github). MIT license.

## Docs and mirrors

- Docs: [WireGuard ready app docs](https://phantomvps.com/docs/app-wireguard?ref=github)
- Primary repository: [GitHub](https://github.com/phantomvps/wireguard-install). Read-only mirror: [GitLab](https://gitlab.com/phantomvps/wireguard-install), synced daily. Please open issues and pull requests on GitHub.
