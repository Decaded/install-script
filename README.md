# Hello There, internet traveler

## Overview

This is a menu-driven server utility script for Ubuntu and other Debian-based systems. It helps automate common setup tasks without forcing one fixed stack. You choose what to install or configure:
essential tools, Nginx, PHP, MySQL, NVM, SSH hardening, Fail2ban, OpenVPN, static IP profiles, and more.

Ubuntu is the primary target environment. Other Debian derivatives should work, but some minimal images, SBC images, and custom kernels may need extra care. If you encounter an issue,
open an [issue](https://github.com/Decaded/install-script/issues) and include your OS, kernel version, and the menu option that failed.

<div align="center">
  <a href="https://github.com/Decaded/install-script">
    <img src="https://img.shields.io/github/languages/code-size/Decaded/install-script" alt="Code Size">
  </a>
  <a href="https://github.com/Decaded/install-script/issues">
    <img src="https://img.shields.io/github/issues/Decaded/install-script" alt="Open Issues">
  </a>
  <a href="https://github.com/Decaded/install-script/pulls">
    <img src="https://img.shields.io/github/issues-pr/Decaded/install-script" alt="Open PRs">
  </a>
  <a href="https://github.com/Decaded/install-script/commits">
    <img src="https://img.shields.io/github/last-commit/Decaded/install-script" alt="Last Commit">
  </a>
</div>

---

## Installation and Usage

1. Download the script:

   ```bash
   wget https://raw.githubusercontent.com/Decaded/install-script/main/install.sh
   ```

2. Make it executable:

   ```bash
   sudo chmod +x install.sh
   ```

3. Run it:

   ```bash
   ./install.sh
   ```

The script requires sudo privileges and checks for them on startup. A menu will appear with the available actions.

<div align="center">
  <img src="images/main_menu.png" alt="Script Menu Preview">
</div>

---

## Features

### Main Menu

- Install selected essential apps
- Install a web server stack
- Install Node Version Manager (NVM)
- Enable passwordless sudo
- Configure SSH key-only authentication
- Configure a static IP address
- Configure Fail2ban
- Set up an OpenVPN server for external clients
- Revert static IP configuration to DHCP
- Check for script updates
- Restore SSH configuration when a backup exists

### Essential Tools

Install any combination of common utilities from a checklist:

- **[htop](https://htop.dev/)** and **[btop](https://github.com/aristocratos/btop)** - process viewers
- **[screen](https://www.gnu.org/software/screen/)** and **[tmux](https://github.com/tmux/tmux/wiki)** - terminal multiplexers
- **[nload](https://github.com/rolandriegel/nload)** - network traffic monitor
- **[nano](https://www.nano-editor.org/)** and **[Neovim](https://neovim.io/)** - text editors
- **[firewalld](https://firewalld.org/)** - firewall management
- **[fail2ban](https://github.com/fail2ban/fail2ban)** - intrusion prevention
- **[git](https://git-scm.com/)** - version control
- **[unattended-upgrades](https://wiki.debian.org/UnattendedUpgrades)** - automatic security updates
- **[Pi-hole](https://pi-hole.net/)** - ad blocker and optional DHCP server

When selected, some tools offer follow-up configuration. Firewalld asks for the current SSH port, opens that port, and checks for working netfilter/nftables support before trying to start
the service. Fail2ban can use the default setup or a custom `jail.local` URL. Git can configure global name, email, and default branch.

### SSH Configuration

Switch to key-only SSH authentication. The script:

- Disables password-based logins
- Enables public key authentication
- Adds the provided public key to `~/.ssh/authorized_keys`
- Creates a backup of your SSH config
- Provides a restore option when a backup exists

Backup file location:

```bash
/etc/ssh/sshd_config_decoscript.backup.*
```

The script keeps the five most recent SSH config backups.

### Passwordless Sudo

Enables password-free sudo access if desired. If your system already uses this configuration, the script leaves it unchanged.

### Web Server Setup

Choose one of three web server paths:

- Full **LEMP** stack: **[Nginx](https://nginx.org/)**, **[MySQL](https://www.mysql.com/)**, and **[PHP](https://www.php.net/)**
- **Nginx + PHP**
- **Nginx only**

The web server setup can:

- Remove Apache2 if it is installed, to avoid port conflicts
- Enable and start Nginx
- Install common PHP/FPM packages and configure Nginx for PHP
- Create `/etc/nginx/cert` for SSL certificates
- Create a simple default page if the web root is empty
- Open HTTP and HTTPS ports when firewalld is available

### Node.js via NVM

Installs the latest **[NVM](https://github.com/nvm-sh/nvm)** version and lets you choose a Node.js version to install:

- Lists recent remote Node.js versions
- Installs the version you enter

### OpenVPN Server

The main menu has an optional OpenVPN server setup. It installs `openvpn` and `easy-rsa`, creates a PKI under `/etc/openvpn/easy-rsa`, and writes `/etc/openvpn/server.conf`. The service drops privileges to the account that ran the setup. The server listens on UDP port 1194 by default and uses a `10.8.0.0/24` tunnel. You can choose another protocol and port during setup. An existing `server.conf` is backed up before it is replaced.

The OpenVPN menu can:

- Run the guided server setup
- Create a client `.ovpn` bundle with the certificate and key inline
- Revoke a client certificate and refresh the CRL
- Show service status
- Show a short usage and routing guide

Client bundles are written to `/etc/openvpn/client-configs/` with permissions `600` and owned by the user who ran the helper. Copy the file to the client device and import it into an OpenVPN client. On Ubuntu NetworkManager, edit the imported connection and set IPv4 Method to **Automatic (VPN) addresses only**. A fresh import otherwise adds a default route through the tunnel and removes normal internet access. The helper first tries to detect the server public IPv4 address through public lookup services. When detection succeeds, it offers that address and accepts an override, including a hostname. When detection fails, it asks for the public address or hostname that clients will connect to. A dynamic DNS hostname is useful when the server IP can change.

Traffic uses the VPN based on destination address. Use `ssh <installer>@10.8.0.1` to reach the server over the VPN. For a NAS or another LAN service, push that LAN subnet during setup and use its private IP. The LAN router must route `10.8.0.0/24` back to the server. Check the path from the client with `ip route get <address>`. A hostname that resolves to a public IP will not use the VPN.

This setup does not redirect client internet traffic and does not configure NAT on the server. Clients reach the server and any networks that you explicitly push to them. If you choose to push a local LAN route, the LAN router must route `10.8.0.0/24` back to the server. The helper enables IPv4 forwarding for that case and adds forwarding rules when firewalld or iptables is available. When iptables is used, the script saves those rules with iptables-persistent if it is installed. Otherwise it prints a message explaining that the rules will not survive reboot.

When firewalld is available, the helper opens the chosen UDP or TCP port in the public zone. When iptables is available, it adds an INPUT rule for that port and saves it with iptables-persistent if that package is installed. Otherwise it prints a message explaining that the rule will not survive reboot. If neither tool is available, the helper prints the port that must be opened manually.

### Static IP Configuration

Configure a static IP address using **Netplan**.

Supports:

- IP address
- Subnet
- Gateway
- DNS servers

If Netplan is not present, the script installs `netplan.io` before writing the configuration. It also installs `net-tools` when needed to list network interfaces.

Before changing an existing Netplan file, the script creates a backup under:

```bash
/etc/netplan/backups_decoscript/
```

A revert option is available from the main menu to switch an interface back to DHCP.

---

## Notes

- Firewalld depends on working kernel netfilter/nftables support. On some minimal Armbian or SBC images, firewalld may not be usable until the kernel is updated and the system is rebooted.
- SSH and network changes can disconnect you from a remote server if incorrect values are entered. Keep another access path available when possible.
- OpenVPN needs the chosen UDP or TCP port reachable from the client network. A pushed LAN route also needs a return route on your LAN router and permission in the server firewall.

---

## Contributing and Issues

If you notice unexpected behavior or have a suggestion, [open an issue](https://github.com/Decaded/install-script/issues).

Pull requests are welcome.

---

## License

This project is available under the [MIT License](LICENSE).

---

## Disclaimer

This script performs operations that modify system configuration. Use it responsibly, review options before applying them, and keep backups of important files.

> This script comes as is, without any guarantees. It's your adventure, so be mindful.
