#!/bin/bash

# Server Configuration Script
# This script provides a menu-driven interface to perform various server configuration tasks.
# It allows users to install essential apps, set up a web server, configure NVM, enable passwordless sudo,
# set up SSH key-based authentication and more.

# Author: Decaded (https://github.com/Decaded | https://decaded.dev)

# Sections:
# - Metadata and Constants
# - Common Helpers
# - Menu and Routing
# - Update System
# - Essential Apps
# - Firewalld
# - SSH
# - Passwordless Sudo
# - Web Server
# - NVM
# - Git
# - Fail2ban
# - OpenVPN
# - Static IP / Netplan
# - Main

# ==============================================================================
# Metadata and Constants
# ==============================================================================

SCRIPT_VERSION="3.2.0"
SCRIPT_URL="https://raw.githubusercontent.com/Decaded/install-script/refs/heads/main/install.sh"

SELECTED_PHP_VERSION=""
PHP_SKIP_INSTALL=0

SSH_CONFIG="/etc/ssh/sshd_config"
SSH_BACKUP_PATTERN="/etc/ssh/sshd_config_decoscript.backup.*"
NETPLAN_CONFIG=""
NETPLAN_CONFIG_DIR="/etc/netplan"
NGINX_DEFAULT_SITE="/etc/nginx/sites-available/default"
NGINX_BACKUP_PATH=""
NGINX_CERT_DIR="/etc/nginx/cert"
WEB_ROOT="/var/www/html"
PHP_FPM_SOCKET=""
FAIL2BAN_JAIL_FILE="/etc/fail2ban/jail.local"
FAIL2BAN_IGNORE_FILE="/etc/fail2ban/jail.d/99-decoscript-ignoreip.local"
FAIL2BAN_BACKUP=""
OPENVPN_SERVER_CONFIG="/etc/openvpn/server.conf"
OPENVPN_EASYRSA_DIR="/etc/openvpn/easy-rsa"
OPENVPN_CLIENT_DIR="/etc/openvpn/client-configs"
OPENVPN_CRL="/etc/openvpn/crl.pem"

RUN_USER="${SUDO_USER:-${USER:-}}"
if [ -z "$RUN_USER" ] || ! id -u "$RUN_USER" >/dev/null 2>&1; then
  RUN_USER=$(id -un)
fi

# ==============================================================================
# Common Helpers
# ==============================================================================

command_exists() {
  command -v "$1" >/dev/null 2>&1
}

package_installed() {
  dpkg-query -W -f='${Status}' "$1" 2>/dev/null | grep -q "install ok installed"
}

apt_install() {
  if [ "$#" -eq 0 ]; then
    return 0
  fi

  sudo apt update && sudo apt install "$@" -y
}

check_sudo_privileges() {
  if ! command_exists sudo; then
    echo "Error: sudo is required to run this script."
    exit 1
  fi

  if sudo -n true 2>/dev/null; then
    return 0
  fi

  if [[ -t 0 ]]; then
    echo "Passwordless sudo is not enabled. sudo may prompt for your password."
    if sudo -v; then
      return 0
    fi
    echo "Error: sudo validation failed. Privileged options cannot work."
    return 1
  fi

  echo "Error: passwordless sudo is not available. sudo prompts need an interactive terminal."
  return 1
}

validate_port() {
  local port="$1"
  if ! [[ "$port" =~ ^[0-9]+$ ]] || ((10#$port < 1 || 10#$port > 65535)); then
    echo "Error: Invalid port number. Please enter a valid numeric port between 1 and 65535."
    return 1
  fi
  return 0
}

valid_ipv4() {
  local address="$1"
  local a b c d octet

  if ! [[ "$address" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then
    return 1
  fi

  IFS=. read -r a b c d <<<"$address"
  for octet in "$a" "$b" "$c" "$d"; do
    if ((10#$octet > 255)); then
      return 1
    fi
  done

  return 0
}

valid_cidr() {
  local prefix="$1"
  [[ "$prefix" =~ ^[0-9]+$ ]] || return 1
  ((10#$prefix <= 32))
}

ipv4_to_int() {
  local a b c d
  IFS=. read -r a b c d <<<"$1"
  echo $(((10#$a << 24) + (10#$b << 16) + (10#$c << 8) + 10#$d))
}

same_ipv4_subnet() {
  local address="$1"
  local gateway="$2"
  local prefix="$3"
  local address_int gateway_int mask

  address_int=$(ipv4_to_int "$address") || return 1
  gateway_int=$(ipv4_to_int "$gateway") || return 1
  mask=$((0xFFFFFFFF << (32 - 10#$prefix) & 0xFFFFFFFF))

  (( (address_int & mask) == (gateway_int & mask) ))
}

valid_gateway_for_subnet() {
  local address="$1" gateway="$2" prefix="$3"
  local address_int gateway_int mask net_int broadcast_int host_mask

  valid_ipv4 "$address" || return 1
  valid_ipv4 "$gateway" || return 1
  valid_cidr "$prefix" || return 1
  same_ipv4_subnet "$address" "$gateway" "$prefix" || return 1

  address_int=$(ipv4_to_int "$address")
  gateway_int=$(ipv4_to_int "$gateway")
  mask=$((0xFFFFFFFF << (32 - 10#$prefix) & 0xFFFFFFFF))
  net_int=$((address_int & mask))
  host_mask=$((0xFFFFFFFF ^ mask))
  broadcast_int=$((net_int | host_mask))

  [ "$gateway_int" -ne "$address_int" ] &&
    [ "$gateway_int" -ne "$net_int" ] &&
    [ "$gateway_int" -ne "$broadcast_int" ]
}

has_ssh_config_backup() {
  compgen -G "$SSH_BACKUP_PATTERN" >/dev/null
}

latest_ssh_config_backup() {
  find /etc/ssh -maxdepth 1 -name "sshd_config_decoscript.backup.*" -printf "%T@ %p\n" 2>/dev/null |
    sort -rn |
    head -n1 |
    cut -d' ' -f2-
}

valid_username() {
  local username="$1"
  [[ "$username" =~ ^[a-z_][a-z0-9_-]*[$]?$ ]] || return 1
  [ "${#username}" -le 32 ]
}

exit_on_closed_input() {
  echo
  echo "Input closed. Exiting."
  exit 0
}

print_file_restore_hint() {
  local backup="$1" target="$2"
  if [ -n "$backup" ]; then
    echo "Manual restore: sudo cp '$backup' '$target'"
  else
    echo "Manual cleanup: sudo rm -f '$target'"
  fi
}

# ==============================================================================
# Menu and Routing
# ==============================================================================

show_menu() {
  while true; do
    clear
    echo "╔════════════════════════════════════════════════════════╗"
    echo "║   Server Configuration Script v$SCRIPT_VERSION"
    echo "║   Running as: $RUN_USER"
    echo "╚════════════════════════════════════════════════════════╝"
    echo
    echo "1) Install Essential Apps"
    echo "2) Install Web Server (LEMP/NGINX)"
    echo "3) Install Node Version Manager (NVM)"
    echo "4) Enable Passwordless sudo access"
    echo "5) Set up SSH key-based authentication"
    echo "6) Configure Static IP Address"
    echo "7) Configure Fail2ban"
    echo "8) Install/Configure OpenVPN"
    echo
    echo "r) Revert Static IP to DHCP"
    echo "u) Check for script updates"
    echo

    if has_ssh_config_backup; then
      echo "9) Restore SSH Configuration"
    fi

    echo "0) Exit"
    echo
    read -rp "Enter your choice: " choice || exit_on_closed_input

    case $choice in
    1)
      install_essential_apps
      return
      ;;
    2)
      install_web_server_menu
      return
      ;;
    3)
      install_nvm
      return
      ;;
    4)
      enable_passwordless_sudo "$RUN_USER"
      return
      ;;
    5)
      setup_ssh_key_authentication
      return
      ;;
    6)
      configure_static_ip
      return
      ;;
    7)
      configure_fail2ban
      return
      ;;
    8)
      openvpn_menu
      return
      ;;
    r|R)
      revert_static_ip
      return
      ;;
    u|U)
      check_for_updates
      return
      ;;
    9)
      if has_ssh_config_backup; then
        restore_ssh_config
        return
      fi
      echo "Invalid choice. Please select a valid option."
      sleep 2
      ;;
    0)
      clear
      read -rp "Remove install.sh? (y/N): " delete_script
      if [[ "$delete_script" =~ ^[Yy]$ ]]; then
        echo "Deleting the script file..."
        rm "$0"
      else
        echo
        echo "The script file was kept."
        echo "You can remove it manually using 'rm install.sh'"
      fi
      echo
      echo "Exiting. Goodbye!"
      exit
      ;;
    *)
      echo "Invalid choice. Please select a valid option."
      sleep 2
      ;;
    esac
  done
}

# ==============================================================================
# Update System
# ==============================================================================

check_for_updates() {
  clear
  echo "Checking for script updates..."
  echo
  
  # Check if curl is available
  if ! command_exists curl; then
    echo "curl is not installed. Cannot check for updates."
    echo "Install curl to enable update checking: sudo apt install curl"
    return 0
  fi
  
  # Try to fetch remote version (allow failure)
  local remote_version=""
  remote_version=$(curl -fsSL --max-time 5 "$SCRIPT_URL" 2>/dev/null | grep -m1 "^SCRIPT_VERSION=" | cut -d'"' -f2 || true)
  
  # If we couldn't get the remote version, fail gracefully
  if [ -z "$remote_version" ]; then
    echo "Could not check for updates (network issue or GitHub unavailable)."
    echo "Current version: $SCRIPT_VERSION"
    return 0
  fi
  
  # Compare versions
  local newer_version
  newer_version=$(printf '%s\n%s\n' "$remote_version" "$SCRIPT_VERSION" | sort -V | tail -n1)

  if [ "$newer_version" = "$remote_version" ] && [ "$remote_version" != "$SCRIPT_VERSION" ]; then
    echo "================================"
    echo "  UPDATE AVAILABLE!"
    echo "================================"
    echo "Current version:  $SCRIPT_VERSION"
    echo "Latest version:   $remote_version"
    echo
    read -rp "Would you like to update now? (y/N): " update_choice || exit_on_closed_input

    if [[ "$update_choice" =~ ^[Yy]$ ]]; then
      update_script
    else
      echo "Update skipped. You can update later by selecting option 'u' from the menu."
    fi
  elif [ "$remote_version" = "$SCRIPT_VERSION" ]; then
    echo "You are running the latest version ($SCRIPT_VERSION)"
    echo "No update needed."
  else
    echo "The local script is newer than the remote version ($remote_version)."
    echo "No update needed."
  fi
  
  echo
  return 0
}

# Function to update the script
valid_script_download() {
  local file="$1"
  [ -s "$file" ] || return 1
  head -n1 "$file" | grep -q '^#!/bin/bash' || return 1
  grep -q '^SCRIPT_VERSION=' "$file" || return 1
}

update_script() {
  echo
  echo "Downloading latest version..."

  local temp_script backup_script
  temp_script=$(mktemp) || {
    echo "Error: Failed to create a temporary download file."
    return 1
  }

  if ! curl -fsSL --max-time 10 -o "$temp_script" "$SCRIPT_URL" 2>/dev/null; then
    echo "Error: Failed to download update."
    rm -f "$temp_script"
    return 1
  fi

  if ! valid_script_download "$temp_script"; then
    echo "Error: Downloaded file is empty or does not look like this script."
    rm -f "$temp_script"
    return 1
  fi

  backup_script="${0}.backup.$(date +%Y%m%d%H%M%S)"
  if ! cp -- "$0" "$backup_script"; then
    echo "Error: Failed to back up the current script. Update cancelled."
    rm -f "$temp_script"
    return 1
  fi
  chmod -x "$backup_script" 2>/dev/null || true

  if ! mv -f -- "$temp_script" "$0"; then
    echo "Error: Failed to replace the current script. The original is still present."
    rm -f "$temp_script"
    return 1
  fi

  echo "✓ Script updated successfully!"
  echo "  Backup saved as: $backup_script"
  echo
  echo "Please run the script again to use the new version."
  echo "Exiting..."
  exit 0
}

# ==============================================================================
# Essential Apps
# ==============================================================================

install_essential_apps() {
  clear

  if ! command_exists dialog; then
    echo "Dialog is not installed. Installing dialog..."
    if ! apt_install dialog; then
      echo "Error: Failed to install dialog. Exiting."
      return
    fi
  fi

  if ! command_exists curl; then
    echo "Curl is not installed. Installing curl..."
    if ! apt_install curl; then
      echo "Error: Failed to install curl. Exiting."
      return
    fi
  fi

  local app_options=(
    "htop" "Process monitor - htop" off
    "btop" "Process monitor - btop" off
    "screen" "Terminal multiplexer - screen" off
    "tmux" "Terminal multiplexer - tmux" off
    "nload" "Network traffic monitor" off
    "nano" "Text editor - nano" off
    "neovim" "Text editor - Neovim" off
    "firewalld" "Firewall management" off
    "fail2ban" "Intrusion prevention system" off
    "unattended-upgrades" "Automatic updates" off
    "git" "Version control system" off
    "pi-hole" "Ad blocker and DHCP server" off
  )
  local selected_packages=()
  local choices
  local choice
  local install_pihole=false
  local configure_firewalld=false
  local configure_fail2ban_after_install=false
  local configure_unattended_upgrades=false
  local configure_git_after_install=false

  if ! choices=$(dialog --clear --title "Essential Apps Installer" --checklist "Choose which apps to install:" 0 0 0 "${app_options[@]}" 2>&1 >/dev/tty); then
    clear
    echo "Canceled. Returning to the main menu."
    return
  fi

  choices=$(echo "$choices" | tr -d '"')

  for choice in $choices; do
    case $choice in
    htop|btop|screen|tmux|nload|nano|neovim)
      selected_packages+=("$choice")
      ;;
    firewalld)
      selected_packages+=("firewalld")
      configure_firewalld=true
      ;;
    fail2ban)
      selected_packages+=("fail2ban")
      configure_fail2ban_after_install=true
      ;;
    unattended-upgrades)
      selected_packages+=("unattended-upgrades")
      configure_unattended_upgrades=true
      ;;
    git)
      selected_packages+=("git")
      configure_git_after_install=true
      ;;
    pi-hole)
      install_pihole=true
      ;;
    esac
  done

  if [ ${#selected_packages[@]} -eq 0 ] && ! $install_pihole; then
    echo "No apps selected. Returning to the main menu."
    return
  fi

  if $install_pihole; then
    echo "Installing Pi-hole..."
    local pihole_installer
    pihole_installer=$(mktemp) || return 1
    if ! curl -fsSL --max-time 60 -o "$pihole_installer" https://install.pi-hole.net; then
      echo "Error: Failed to download the Pi-hole installer. Please check your internet connection and try again."
      rm -f "$pihole_installer"
      return 1
    fi
    if ! bash "$pihole_installer"; then
      echo "Error: Failed to install Pi-hole. Please check your internet connection and try again."
      rm -f "$pihole_installer"
      return 1
    fi
    rm -f "$pihole_installer"
  fi

  if [ ${#selected_packages[@]} -gt 0 ]; then
    echo "Installing selected apps: ${selected_packages[*]}"
    if ! apt_install "${selected_packages[@]}"; then
      echo "Error: Failed to install some or all of the selected apps. Please check your internet connection and try again."
      return
    fi
  fi

  if $configure_firewalld; then
    if ! configure_firewall; then
      echo "Warning: firewall configuration failed."
    fi
  fi

  if $configure_fail2ban_after_install; then
    if ! configure_fail2ban; then
      echo "Warning: Fail2ban configuration failed."
    fi
  fi

  if $configure_unattended_upgrades; then
    sudo dpkg-reconfigure -plow unattended-upgrades
  fi

  if $configure_git_after_install; then
    configure_git
  fi

  echo "Installation complete."
}

# ==============================================================================
# Firewalld
# ==============================================================================

ensure_firewalld_installed() {
  command_exists firewall-cmd
}

is_firewalld_running() {
  sudo firewall-cmd --state >/dev/null 2>&1
}

# Best-effort: ensure the nf_tables kernel module is loaded before starting
# firewalld. On some minimal SBC/Armbian images the module exists but is not
# auto-loaded, which makes firewalld fail at startup with
# "cache initialization failed: Invalid argument". Harmless no-op when the
# module is already loaded; does nothing when the kernel lacks it entirely.
ensure_netfilter_modules() {
  if lsmod 2>/dev/null | grep -q '^nf_tables'; then
    return 0
  fi

  sudo modprobe nf_tables >/dev/null 2>&1
}

# Probe whether the running kernel can actually service firewalld's backend.
# firewalld uses the nftables backend by default on Debian/Armbian. If the
# 'nft' tool cannot even read the ruleset the kernel lacks working netfilter
# support and firewalld will never start. Returns 0 if usable, 1 otherwise.
check_netfilter_support() {
  ensure_netfilter_modules

  if command_exists nft; then
    sudo nft list ruleset >/dev/null 2>&1
    return $?
  fi

  # nft not present (unusual): let the firewalld start attempt be the judge.
  return 0
}

# Explain that the running kernel cannot run firewalld and how to fix it.
print_unsupported_kernel_recommendation() {
  echo
  echo "Error: this kernel does not provide working netfilter (nftables) support."
  echo "Firewalld cannot be started."
  echo
  echo "  Running kernel: $(uname -r)"
  echo
  echo "Recommended fix: update the kernel and reboot, then re-run this script."
  echo "  sudo apt update && sudo apt full-upgrade"
  echo "  sudo reboot"
  echo
  echo "On Armbian you can also use 'sudo armbian-update' to move to a kernel"
  echo "build that ships nf_tables support."
  echo
}

start_firewalld() {
  echo "Enabling and starting firewalld..."

  if ! sudo systemctl enable firewalld >/dev/null 2>&1; then
    echo "Error: Failed to enable firewalld."
    return 1
  fi

  # Verify the kernel can actually run a netfilter backend before we try.
  # This gives a clear recommendation instead of a cryptic startup failure.
  if ! check_netfilter_support; then
    print_unsupported_kernel_recommendation
    return 1
  fi

  # 'restart' (not 'start') re-executes a previously failed unit; confirm the
  # daemon is actually responsive via firewall-cmd --state.
  if sudo systemctl restart firewalld >/dev/null 2>&1 && is_firewalld_running; then
    return 0
  fi

  echo "Error: Failed to start firewalld."
  echo "Inspect the failure with:"
  echo "  sudo systemctl status firewalld"
  echo "  sudo journalctl -xeu firewalld"
  return 1
}

firewalld_active_zone() {
  local zone=""

  if is_firewalld_running; then
    zone=$(sudo firewall-cmd --get-active-zones 2>/dev/null | awk 'NF && $1 != "interfaces:" {print $1; exit}')
    [ -n "$zone" ] || zone=$(sudo firewall-cmd --get-default-zone 2>/dev/null)
  elif command_exists firewall-offline-cmd; then
    zone=$(sudo firewall-offline-cmd --get-default-zone 2>/dev/null)
  fi

  printf '%s\n' "${zone:-public}"
}

sshd_configured_port() {
  local port
  port=$(sudo sshd -T 2>/dev/null | awk '$1 == "port" {print $2; exit}')
  printf '%s\n' "${port:-22}"
}

add_firewalld_port() {
  local port="$1"
  local proto="${2:-tcp}"
  local proto_label zone
  proto_label=$(echo "$proto" | tr '[:lower:]' '[:upper:]')
  zone=$(firewalld_active_zone)

  if is_firewalld_running; then
    if sudo firewall-cmd --permanent --zone="$zone" --query-port="$port/$proto" >/dev/null 2>&1; then
      echo "Port $port [$proto_label] is already open in zone $zone. Skipping."
      return 0
    fi

    echo "Opening port $port [$proto_label] in zone $zone..."
    sudo firewall-cmd --permanent --zone="$zone" --add-port="$port/$proto"
    return $?
  fi

  if ! command_exists firewall-offline-cmd; then
    echo "Error: firewalld is not running and firewall-offline-cmd is not available."
    return 1
  fi

  if sudo firewall-offline-cmd --zone="$zone" --query-port="$port/$proto" >/dev/null 2>&1; then
    echo "Port $port [$proto_label] is already open in zone $zone. Skipping."
    return 0
  fi

  echo "Firewalld is not running. Opening port $port [$proto_label] in zone $zone in the offline configuration..."
  sudo firewall-offline-cmd --zone="$zone" --add-port="$port/$proto"
}

add_firewalld_tcp_port() {
  add_firewalld_port "$1" tcp
}

configure_firewalld_ports() {
  local firewalld_was_running=false
  local zone ssh_port port failed=0

  if ! ensure_firewalld_installed; then
    echo "Firewalld is not installed. Skipping."
    return 0
  fi

  if is_firewalld_running; then
    firewalld_was_running=true
  fi

  zone=$(firewalld_active_zone)

  if $firewalld_was_running; then
    ssh_port=$(sshd_configured_port)
    if ! sudo firewall-cmd --permanent --zone="$zone" --query-port="$ssh_port/tcp" >/dev/null 2>&1; then
      echo "Ensuring SSH port $ssh_port is permitted in zone $zone before reload."
      if ! sudo firewall-cmd --permanent --zone="$zone" --add-port="$ssh_port/tcp" >/dev/null; then
        echo "Warning: Failed to add SSH port $ssh_port to zone $zone."
        failed=1
      fi
    fi
  fi

  for port in "$@"; do
    if ! add_firewalld_tcp_port "$port"; then
      echo "Warning: Failed to open port $port [TCP]."
      failed=1
    fi
  done

  if $firewalld_was_running; then
    echo "Reload configuration..."
    if ! sudo firewall-cmd --reload; then
      echo "Error: Failed to reload firewall configuration."
      failed=1
    fi
  else
    echo "Firewalld is not running. Rules were saved and will apply when it starts."
  fi

  return "$failed"
}

configure_firewall() {
  clear

  if ! ensure_firewalld_installed; then
    echo "Firewalld is not installed. Please install it before configuring firewall rules."
    return
  fi

  echo "#######################################################"
  echo "Firewall configuration"
  echo "## WARNING ##"
  echo "## THIS CAN CUT YOU OUT OF THE SERVER ##"
  echo "## CHECK TWICE BEFORE PROCEEDING ##"
  echo "## YOU HAVE BEEN WARNED ##"
  echo "#######################################################"

  read -rp "Please provide your current SSH port (default is 22): " sshPort
  sshPort=${sshPort:-22}

  if ! validate_port "$sshPort"; then
    echo "Invalid port input."
    return 1
  fi

  firewalld_was_running=false
  if is_firewalld_running; then
    firewalld_was_running=true
  fi

  if ! add_firewalld_tcp_port "$sshPort"; then
    echo "Error: Failed to open firewall port."
    return 1
  fi

  if $firewalld_was_running; then
    echo "Reload configuration..."
    if ! sudo firewall-cmd --reload; then
      echo "Error: Failed to reload firewall configuration."
      return 1
    fi
  else
    if ! start_firewalld; then
      return 1
    fi
  fi

  echo
}

# ==============================================================================
# SSH
# ==============================================================================

validate_ssh_public_key() {
  local key="$1"
  local tmp_key

  if [ -z "$key" ] || [[ "$key" == "-----BEGIN"* ]]; then
    return 1
  fi

  if ! command_exists ssh-keygen; then
    return 1
  fi

  tmp_key=$(mktemp) || return 1
  printf '%s\n' "$key" >"$tmp_key" || {
    rm -f "$tmp_key"
    return 1
  }

  if ! ssh-keygen -l -f "$tmp_key" >/dev/null 2>&1; then
    rm -f "$tmp_key"
    return 1
  fi

  rm -f "$tmp_key"
  return 0
}

sshd_set_option() {
  local key="$1"
  local value="$2"
  local file="$3"
  local tmp mode

  tmp=$(mktemp) || return 1
  mode=$(stat -c '%a' "$file" 2>/dev/null || printf '644')

  if ! awk -v key="$key" -v value="$value" '
    BEGIN { inserted = 0; replaced = 0 }
    /^[[:space:]]*Match[[:space:]]/ && !inserted && !replaced {
      print key " " value
      inserted = 1
    }
    {
      if (!replaced && $0 ~ "^[[:space:]]*#?[[:space:]]*" key "([[:space:]]|$)") {
        print key " " value
        replaced = 1
        next
      }
      print
    }
    END { if (!inserted && !replaced) print key " " value }
  ' "$file" >"$tmp"; then
    rm -f "$tmp"
    return 1
  fi

  if ! sudo install -m "$mode" "$tmp" "$file"; then
    rm -f "$tmp"
    return 1
  fi

  rm -f "$tmp"
  return 0
}

sshd_supports_option() {
  sudo sshd -T 2>/dev/null | grep -qi "^${1}[[:space:]]"
}

restart_ssh_service() {
  if sudo systemctl restart ssh 2>/dev/null; then
    return 0
  fi

  sudo service ssh restart
}

restore_ssh_from_backup() {
  local backup="$1"

  if [ -z "$backup" ]; then
    echo "Error: no SSH backup was available."
    return 1
  fi

  if ! sudo sshd -t -f "$backup"; then
    echo "Error: backup $backup failed sshd validation. It was not restored."
    print_file_restore_hint "$backup" "$SSH_CONFIG"
    return 1
  fi

  if ! sudo cp "$backup" "$SSH_CONFIG"; then
    echo "Error: Failed to restore $SSH_CONFIG."
    print_file_restore_hint "$backup" "$SSH_CONFIG"
    return 1
  fi

  if ! restart_ssh_service; then
    echo "Error: Failed to restart SSH after restoring the configuration."
    print_file_restore_hint "$backup" "$SSH_CONFIG"
    return 1
  fi

  return 0
}

setup_ssh_key_authentication() {
  clear

  if ! package_installed openssh-server; then
    echo "SSH service (openssh-server) is not installed."
    read -rp "Do you want to install SSH service? (Y/n): " install_ssh_service || exit_on_closed_input

    if [[ "$install_ssh_service" =~ ^[Yy]$ || "$install_ssh_service" == "" ]]; then
      if ! apt_install openssh-server; then
        echo "Error: Failed to install openssh-server."
        return 1
      fi
    else
      echo "SSH service will not be installed. Returning to the main menu."
      return 1
    fi
  fi

  clear
  echo "#######################################################"
  echo "SSH configuration"
  echo "Warning: /etc/ssh/sshd_config is system-wide."
  echo "This change affects every account on this server."
  echo "Accounts that only have a password can be locked out."
  echo "Paste one public key on the line below."
  echo "#######################################################"

  local ssh_public_key
  IFS= read -r ssh_public_key || exit_on_closed_input

  if ! validate_ssh_public_key "$ssh_public_key"; then
    echo "Error: that is not a valid SSH public key."
    return 1
  fi

  echo
  echo "The key will be added for $RUN_USER."
  if [ "$RUN_USER" = "root" ]; then
    echo "Extra warning: the key is added only to /root/.ssh/authorized_keys."
    echo "Other accounts will not receive this key."
    echo "Disabling password authentication globally can lock them out."
    local root_confirm
    read -rp "Type I UNDERSTAND to continue: " root_confirm || exit_on_closed_input
    if [ "$root_confirm" != "I UNDERSTAND" ]; then
      echo "SSH setup cancelled."
      return 1
    fi
  fi

  read -rp "Continue with this global SSH change? (y/N): " confirm_global || exit_on_closed_input
  if [[ ! "$confirm_global" =~ ^[Yy]$ ]]; then
    echo "SSH setup cancelled. Password authentication was left enabled."
    return 1
  fi

  local run_home authorized_keys_file
  run_home=$(getent passwd "$RUN_USER" | cut -d: -f6)
  [ -n "$run_home" ] || run_home="$HOME"
  authorized_keys_file="$run_home/.ssh/authorized_keys"

  if ! sudo -u "$RUN_USER" mkdir -p "$run_home/.ssh" ||
    ! sudo -u "$RUN_USER" chmod 700 "$run_home/.ssh" ||
    ! sudo -u "$RUN_USER" touch "$authorized_keys_file" ||
    ! sudo -u "$RUN_USER" chmod 600 "$authorized_keys_file"; then
    echo "Error: Failed to prepare authorized_keys for $RUN_USER."
    return 1
  fi

  if sudo -u "$RUN_USER" grep -Fxq -- "$ssh_public_key" "$authorized_keys_file"; then
    echo
    echo "The provided public key is already present in authorized_keys."
  else
    if ! printf '%s\n' "$ssh_public_key" | sudo -u "$RUN_USER" tee -a "$authorized_keys_file" >/dev/null; then
      echo "Error: Failed to add the public key to authorized_keys."
      return 1
    fi
    echo
    echo "Public key added to $authorized_keys_file."
  fi

  echo
  echo "Keep this SSH session open."
  echo "From another terminal, connect with the private key for this public key."
  read -rp "Did key-based SSH login work? (y/N): " key_login_confirmed || exit_on_closed_input

  if [[ ! "$key_login_confirmed" =~ ^[Yy]$ ]]; then
    echo "Password authentication was left enabled."
    return 1
  fi

  local max_backups=5
  local backup_name backup_count
  backup_name="${SSH_CONFIG}_decoscript.backup.$(date +%Y%m%d%H%M%S)_$$"

  if ! sudo cp "$SSH_CONFIG" "$backup_name"; then
    echo "Error: Failed to back up $SSH_CONFIG."
    return 1
  fi
  echo "Backup created: $backup_name"

  if ! sshd_set_option "PubkeyAuthentication" "yes" "$SSH_CONFIG" ||
    ! sshd_set_option "PasswordAuthentication" "no" "$SSH_CONFIG"; then
    echo "Error: Failed to update $SSH_CONFIG. Restoring previous configuration."
    restore_ssh_from_backup "$backup_name" || print_file_restore_hint "$backup_name" "$SSH_CONFIG"
    return 1
  fi

  if sshd_supports_option kbdinteractiveauthentication; then
    if ! sshd_set_option "KbdInteractiveAuthentication" "no" "$SSH_CONFIG"; then
      echo "Error: Failed to update $SSH_CONFIG. Restoring previous configuration."
      restore_ssh_from_backup "$backup_name" || print_file_restore_hint "$backup_name" "$SSH_CONFIG"
      return 1
    fi
  fi

  if sshd_supports_option challengeresponseauthentication; then
    if ! sshd_set_option "ChallengeResponseAuthentication" "no" "$SSH_CONFIG"; then
      echo "Error: Failed to update $SSH_CONFIG. Restoring previous configuration."
      restore_ssh_from_backup "$backup_name" || print_file_restore_hint "$backup_name" "$SSH_CONFIG"
      return 1
    fi
  fi

  if ! sudo sshd -t; then
    echo "Error: sshd configuration test failed. Restoring previous configuration."
    restore_ssh_from_backup "$backup_name" || print_file_restore_hint "$backup_name" "$SSH_CONFIG"
    return 1
  fi

  if ! restart_ssh_service; then
    echo "Error: Failed to restart SSH. Restoring previous configuration."
    restore_ssh_from_backup "$backup_name" || print_file_restore_hint "$backup_name" "$SSH_CONFIG"
    return 1
  fi

  backup_count=$(find /etc/ssh -maxdepth 1 -name "sshd_config_decoscript.backup.*" 2>/dev/null | wc -l)
  if [ "$backup_count" -gt "$max_backups" ]; then
    echo "Cleaning old backups (keeping $max_backups most recent)..."
    find /etc/ssh -maxdepth 1 -name "sshd_config_decoscript.backup.*" -printf "%T@ %p\n" 2>/dev/null |
      sort -rn |
      tail -n +$((max_backups + 1)) |
      cut -d' ' -f2- |
      xargs -r sudo rm -f
  fi

  echo "SSH key-based authentication has been enabled."
  echo "Password authentication has been disabled."
  echo "Backup was made to '$backup_name'."
  echo
}

restore_ssh_config() {
  clear

  local backup
  backup=$(latest_ssh_config_backup)

  if [ -z "$backup" ]; then
    echo "Error: No backup files found matching $SSH_BACKUP_PATTERN"
    return 1
  fi

  echo "Found backup: $backup"
  read -rp "Do you want to restore SSH configuration from this backup? (y/N): " confirm_restore || exit_on_closed_input

  if [[ ! "$confirm_restore" =~ ^[Yy]$ ]]; then
    echo "Restore cancelled."
    return 0
  fi

  echo "Restoring SSH configuration..."
  if ! restore_ssh_from_backup "$backup"; then
    return 1
  fi

  echo "SSH configuration has been restored."

  read -rp "Do you want to keep the backup file? (Y/n): " keep_backup || exit_on_closed_input
  if [[ "$keep_backup" =~ ^[Nn]$ ]]; then
    sudo rm "$backup"
    echo "Backup file deleted."
  else
    echo "Backup file kept at: $backup"
  fi
}

# ==============================================================================
# Passwordless Sudo
# ==============================================================================

enable_passwordless_sudo() {
  clear
  local username="$1"
  local dropin tmp

  if [ -z "$username" ]; then
    username="$RUN_USER"
  fi

  if ! valid_username "$username"; then
    echo "Error: '$username' is not a valid sudo username."
    return 1
  fi

  dropin="/etc/sudoers.d/99-decoscript-$username"

  if sudo grep -RqsE "^[[:space:]]*${username}[[:space:]]+ALL=\\(ALL[[:space:]]*\\)[[:space:]]+NOPASSWD:[[:space:]]*ALL" /etc/sudoers /etc/sudoers.d/ 2>/dev/null; then
    echo "Passwordless sudo access is already enabled for '$username'."
    echo
    return 0
  fi

  echo -n "Do you really want to enable passwordless sudo access for '$username'? (y/n): "
  read -r enable_sudo_option || exit_on_closed_input

  if [[ ! "$enable_sudo_option" =~ ^[Yy]$ ]]; then
    echo "Passwordless sudo access will not be enabled."
    echo
    return 0
  fi

  tmp=$(mktemp) || {
    echo "Error: Failed to create a temporary sudoers file."
    return 1
  }
  printf '%s ALL=(ALL) NOPASSWD:ALL\n' "$username" >"$tmp"

  if ! sudo visudo -cf "$tmp"; then
    echo "Error: generated sudoers rule failed validation."
    rm -f "$tmp"
    return 1
  fi

  if ! sudo install -o root -g root -m 0440 "$tmp" "$dropin"; then
    echo "Error: Failed to enable passwordless sudo access."
    rm -f "$tmp"
    return 1
  fi
  rm -f "$tmp"

  echo "Passwordless sudo access has been enabled for '$username'."
  echo "Rule file: $dropin"
  echo "Please log out and log back in for the changes to take effect."
  echo
}

# ==============================================================================
# Web Server
# ==============================================================================

# Function to show web server installation menu
install_web_server_menu() {
  while true; do
    clear
    echo "╔════════════════════════════════════════════════════════╗"
    echo "║          Web Server Installation Menu                  ║"
    echo "╚════════════════════════════════════════════════════════╝"
    echo
    echo "Choose what to install:"
    echo
    echo "1) LEMP Stack (Linux + NGINX + MySQL + PHP)"
    echo "2) NGINX + PHP"
    echo "3) NGINX only"
    echo "0) Back to main menu"
    echo
    read -rp "Enter your choice: " web_choice || exit_on_closed_input

    case $web_choice in
    1)
      install_lemp_stack
      return
      ;;
    2)
      install_nginx_php
      return
      ;;
    3)
      install_nginx_only
      return
      ;;
    0)
      return
      ;;
    *)
      echo "Invalid choice."
      sleep 2
      ;;
    esac
  done
}

# Function to install LEMP stack
install_lemp_stack() {
  clear
  echo "Installing LEMP Stack (NGINX + MySQL + PHP)..."
  echo
  
  # Install NGINX
  if ! install_nginx_base; then
    return 1
  fi
  
  # Install MySQL or the distro default database server
  echo
  local db_package="mysql-server"
  if apt-cache policy mysql-server 2>/dev/null | grep -q 'Candidate: (none)'; then
    db_package="default-mysql-server"
  fi
  echo "Installing $db_package..."
  if ! sudo apt install "$db_package" -y; then
    echo "Error: Failed to install the database server."
    return 1
  fi

  # Secure MySQL installation prompt
  echo
  echo "Database server installed. It's recommended to run mysql_secure_installation."
  read -rp "Do you want to run mysql_secure_installation now? (Y/n): " run_secure || exit_on_closed_input

  if [[ "$run_secure" =~ ^[Nn]$ ]]; then
    echo "You can run 'sudo mysql_secure_installation' manually later."
  else
    sudo mysql_secure_installation
  fi
  
  # Install PHP
  echo
  if ! install_php_with_extensions; then
    return 1
  fi
  
  # Configure NGINX for PHP
  if ! configure_nginx_php; then
    return 1
  fi
  
  # Final setup
  finalize_web_server_install
  
  echo
  echo "═══════════════════════════════════════════════════════"
  echo "LEMP Stack installation completed!"
  echo "═══════════════════════════════════════════════════════"
  echo "Services installed:"
  echo "  - NGINX web server"
  echo "  - MySQL database server"
  echo "  - PHP with PHP-FPM"
  echo
  echo "Next steps:"
  echo "  1. Place your website files in $WEB_ROOT/"
  echo "  2. Configure NGINX sites in /etc/nginx/sites-available/"
  echo "  3. SSL certificates go in $NGINX_CERT_DIR/"
  echo "  4. MySQL: sudo mysql -u root -p"
  echo "═══════════════════════════════════════════════════════"
}

# Function to install NGINX + PHP
install_nginx_php() {
  clear
  echo "Installing NGINX + PHP..."
  echo
  
  if ! install_nginx_base; then
    return 1
  fi
  echo
  if ! install_php_with_extensions; then
    return 1
  fi
  if ! configure_nginx_php; then
    return 1
  fi
  finalize_web_server_install
  
  echo
  echo "═══════════════════════════════════════════════════════"
  echo "NGINX + PHP installation completed!"
  echo "═══════════════════════════════════════════════════════"
  echo "Services installed:"
  echo "  - NGINX web server"
  echo "  - PHP with PHP-FPM"
  echo
  echo "Next steps:"
  echo "  1. Place your website files in $WEB_ROOT/"
  echo "  2. Configure NGINX sites in /etc/nginx/sites-available/"
  echo "  3. SSL certificates go in $NGINX_CERT_DIR/"
  echo "═══════════════════════════════════════════════════════"
}

# Function to install NGINX only
install_nginx_only() {
  clear
  echo "Installing NGINX only..."
  echo
  
  if ! install_nginx_base; then
    return 1
  fi
  if ! configure_nginx_static; then
    return 1
  fi
  finalize_web_server_install
  
  echo
  echo "═══════════════════════════════════════════════════════"
  echo "NGINX installation completed!"
  echo "═══════════════════════════════════════════════════════"
  echo "Service installed:"
  echo "  - NGINX web server"
  echo
  echo "Next steps:"
  echo "  1. Place your static files in $WEB_ROOT/"
  echo "  2. Configure NGINX sites in /etc/nginx/sites-available/"
  echo "  3. SSL certificates go in $NGINX_CERT_DIR/"
  echo "═══════════════════════════════════════════════════════"
}

# Helper: Install NGINX base
nginx_installed() {
  command_exists nginx || dpkg-query -W -f='${Status}' nginx 2>/dev/null | grep -q "install ok installed"
}

install_nginx_base() {
  if nginx_installed; then
    echo "NGINX is already installed."
  else
    echo "Installing NGINX..."
    if ! apt_install nginx; then
      echo "Error: Failed to install NGINX."
      return 1
    fi
  fi

  local -a apache_packages=()
  if dpkg-query -W -f='${Status}' apache2 2>/dev/null | grep -q "install ok installed"; then
    echo "Apache2 detected. It uses port 80 and can conflict with NGINX."
    local remove_apache
    read -rp "Remove Apache2 packages now? (y/N): " remove_apache || exit_on_closed_input

    if [[ "$remove_apache" =~ ^[Yy]$ ]]; then
      sudo systemctl stop apache2 2>/dev/null || true
      mapfile -t apache_packages < <(dpkg-query -W -f='${binary:Package}\n' 2>/dev/null | grep '^apache2' || true)

      if [ ${#apache_packages[@]} -gt 0 ]; then
        if ! sudo apt remove --purge -y "${apache_packages[@]}"; then
          echo "Error: Failed to remove Apache packages."
          return 1
        fi
      fi
      echo "Apache2 was removed. A blanket apt autoremove was not run."
      echo "Run 'sudo apt autoremove' manually if you want orphan packages removed."
    else
      echo "Apache2 was kept. You may need to resolve the port conflict manually."
    fi
  fi

  if ! sudo systemctl enable nginx || ! sudo systemctl start nginx; then
    echo "Error: Failed to enable or start NGINX."
    return 1
  fi

  return 0
}

available_php_versions() {
  local version candidate
  local -a versions=()

  for version in 8.5 8.4 8.3 8.2 8.1 8.0 7.4; do
    candidate=$(apt-cache policy "php$version" 2>/dev/null | awk '/^[[:space:]]*Candidate:/ {print $2; exit}')
    if [[ -n "$candidate" && "$candidate" != "(none)" ]]; then
      versions+=("$version")
    fi
  done

  if [ ${#versions[@]} -gt 0 ]; then
    printf '%s\n' "${versions[@]}"
  fi
}

php_meta_candidate() {
  apt-cache policy php 2>/dev/null | awk '/^[[:space:]]*Candidate:/ {print $2; exit}'
}

installed_php_fpm_version() {
  local socket version
  socket=$(find /run/php -maxdepth 1 -name 'php*-fpm.sock' -print -quit 2>/dev/null)
  [ -n "$socket" ] || return 1

  version=$(basename "$socket" | sed -E 's/^php([0-9]+\.[0-9]+)-fpm\.sock$/\1/')
  [ -n "$version" ] || return 1
  printf '%s\n' "$version"
}

php_fpm_service_for_version() {
  local version="$1" service=""

  if [ "$version" = "default" ]; then
    service=$(systemctl list-unit-files --type=service --no-legend 'php*-fpm.service' 2>/dev/null | awk '{print $1; exit}')
    [ -n "$service" ] || service="php-fpm"
  else
    service="php${version}-fpm"
  fi

  printf '%s\n' "$service"
}

php_fpm_socket_for_version() {
  local version="$1" socket=""

  if [ "$version" != "default" ] && [ -S "/run/php/php${version}-fpm.sock" ]; then
    socket="/run/php/php${version}-fpm.sock"
  else
    socket=$(find /run/php -maxdepth 1 -name 'php*-fpm.sock' -print -quit 2>/dev/null)
  fi

  if [ -n "$socket" ] && [ -S "$socket" ]; then
    printf '%s\n' "$socket"
    return 0
  fi

  return 1
}

php_fpm_ready() {
  local version="$1" service socket

  service=$(php_fpm_service_for_version "$version")
  [ -n "$service" ] || {
    echo "Error: could not determine the PHP-FPM service."
    return 1
  }

  if ! sudo systemctl enable "$service"; then
    echo "Error: Failed to enable $service."
    return 1
  fi

  if ! sudo systemctl is-active --quiet "$service" && ! sudo systemctl start "$service"; then
    echo "Error: Failed to start $service."
    return 1
  fi

  if ! socket=$(php_fpm_socket_for_version "$version"); then
    echo "Error: no PHP-FPM socket was found for PHP $version."
    echo "Check 'sudo systemctl status $service' before using NGINX with PHP."
    return 1
  fi

  PHP_FPM_SOCKET="$socket"
  echo "PHP-FPM socket: $PHP_FPM_SOCKET"
  return 0
}

select_php_version() {
  SELECTED_PHP_VERSION=""
  PHP_SKIP_INSTALL=0

  local -a versions=()
  mapfile -t versions < <(available_php_versions)

  local current
  current=$(installed_php_fpm_version 2>/dev/null || true)

  if [ ${#versions[@]} -eq 0 ]; then
    local meta
    meta=$(php_meta_candidate)

    if [ -z "$meta" ] || [ "$meta" = "(none)" ]; then
      echo "Error: no installable PHP package was found."
      return 1
    fi

    echo "No version-specific PHP packages are available."
    echo "The distro PHP meta package is available."
    read -rp "Install distro PHP? (Y/n): " php_confirm

    if [[ "$php_confirm" =~ ^[Nn]$ ]]; then
      return 1
    fi

    SELECTED_PHP_VERSION="default"
    return 0
  fi

  echo "Available PHP versions:"
  local default_version="${versions[0]}"
  local i number marker version
  for i in "${!versions[@]}"; do
    number=$((i + 1))
    marker=""
    if [ "${versions[$i]}" = "$default_version" ]; then
      marker=" (latest)"
    fi
    printf "  %d) %s%s\n" "$number" "${versions[$i]}" "$marker"
  done

  if [ -n "$current" ]; then
    printf "  c) Keep current PHP %s\n" "$current"
  fi

  local php_choice choice_number
  while true; do
    read -rp "Select PHP version [$default_version]: " php_choice || exit_on_closed_input

    if [ -z "$php_choice" ]; then
      SELECTED_PHP_VERSION="$default_version"
      return 0
    fi

    if [ "$php_choice" = "c" ] || [ "$php_choice" = "C" ] || [ "$php_choice" = "current" ]; then
      if [ -n "$current" ]; then
        SELECTED_PHP_VERSION="$current"
        PHP_SKIP_INSTALL=1
        return 0
      fi
    fi

    if [[ "$php_choice" =~ ^[0-9]+$ ]]; then
      choice_number=$((10#$php_choice))
      if ((choice_number >= 1 && choice_number <= ${#versions[@]})); then
        SELECTED_PHP_VERSION="${versions[$((choice_number - 1))]}"
        return 0
      fi
    fi

    for version in "${versions[@]}"; do
      if [ "$php_choice" = "$version" ]; then
        SELECTED_PHP_VERSION="$version"
        return 0
      fi
    done

    echo "Invalid selection."
  done
}

install_php_with_extensions() {
  if ! sudo apt update; then
    echo "Error: Failed to refresh the package index before selecting PHP."
    return 1
  fi

  if ! select_php_version; then
    return 1
  fi

  local php_version="$SELECTED_PHP_VERSION"

  if [ "$PHP_SKIP_INSTALL" -eq 1 ]; then
    echo "Keeping installed PHP version $php_version."
  elif [ "$php_version" = "default" ]; then
    echo "Installing distro PHP packages..."
    if ! sudo apt install php php-fpm php-mysql php-cli php-common php-curl php-gd php-mbstring php-xml php-zip -y; then
      echo "Error: Failed to install PHP packages."
      return 1
    fi
  else
    echo "Installing PHP $php_version with extensions..."
    if ! sudo apt install "php$php_version" "php$php_version-fpm" "php$php_version-mysql" \
      "php$php_version-cli" "php$php_version-common" "php$php_version-curl" \
      "php$php_version-gd" "php$php_version-mbstring" "php$php_version-xml" \
      "php$php_version-zip" -y; then
      echo "Error: Failed to install PHP $php_version packages."
      return 1
    fi
  fi

  php_fpm_ready "$php_version"
}

backup_nginx_default_site() {
  local backup
  NGINX_BACKUP_PATH=""

  if [ ! -f "$NGINX_DEFAULT_SITE" ]; then
    return 0
  fi

  backup="${NGINX_DEFAULT_SITE}.backup.$(date +%Y%m%d%H%M%S)_$$"
  if sudo cp "$NGINX_DEFAULT_SITE" "$backup"; then
    NGINX_BACKUP_PATH="$backup"
    echo "Backup created: $backup"
    return 0
  fi

  echo "Error: Failed to back up $NGINX_DEFAULT_SITE."
  return 1
}

restore_nginx_default_site() {
  if [ -n "$NGINX_BACKUP_PATH" ] && [ -f "$NGINX_BACKUP_PATH" ]; then
    sudo cp "$NGINX_BACKUP_PATH" "$NGINX_DEFAULT_SITE"
    return $?
  fi

  sudo rm -f "$NGINX_DEFAULT_SITE"
}

confirm_nginx_replace() {
  echo "Warning: this replaces $NGINX_DEFAULT_SITE."
  echo "Any custom settings in that file will be lost."
  local confirm
  read -rp "Continue? (Y/n): " confirm || exit_on_closed_input
  [[ -z "$confirm" || "$confirm" =~ ^[Yy]$ ]]
}

# Helper: Configure NGINX for PHP
configure_nginx_php() {
  echo
  echo "Configuring NGINX for PHP..."

  confirm_nginx_replace || return 1
  backup_nginx_default_site || return 1

  local php_version="${SELECTED_PHP_VERSION:-}"
  local php_socket tmp
  if [ -n "$PHP_FPM_SOCKET" ] && [ -S "$PHP_FPM_SOCKET" ]; then
    php_socket="$PHP_FPM_SOCKET"
  elif ! php_socket=$(php_fpm_socket_for_version "$php_version"); then
    echo "Error: no usable PHP-FPM socket was found. NGINX was not changed."
    print_file_restore_hint "$NGINX_BACKUP_PATH" "$NGINX_DEFAULT_SITE"
    return 1
  fi

  tmp=$(mktemp) || return 1
  cat >"$tmp" <<EOF
server {
    listen 80 default_server;
    listen [::]:80 default_server;

    root $WEB_ROOT;
    index index.php index.html index.htm;

    server_name _;

    location / {
        try_files \$uri \$uri/ =404;
    }

    location ~ \.php$ {
        include snippets/fastcgi-php.conf;
        fastcgi_pass unix:$php_socket;
    }

    location ~ /\.ht {
        deny all;
    }
}
EOF

  if ! sudo cp "$tmp" "$NGINX_DEFAULT_SITE"; then
    echo "Error: Failed to write $NGINX_DEFAULT_SITE."
    restore_nginx_default_site || true
    print_file_restore_hint "$NGINX_BACKUP_PATH" "$NGINX_DEFAULT_SITE"
    rm -f "$tmp"
    return 1
  fi
  rm -f "$tmp"

  if ! sudo nginx -t; then
    echo "Error: NGINX configuration test failed. Restoring the previous site config."
    restore_nginx_default_site || true
    print_file_restore_hint "$NGINX_BACKUP_PATH" "$NGINX_DEFAULT_SITE"
    return 1
  fi

  if ! sudo systemctl reload nginx; then
    echo "Error: Failed to reload NGINX. Restoring the previous site config."
    restore_nginx_default_site || true
    sudo systemctl reload nginx 2>/dev/null || true
    print_file_restore_hint "$NGINX_BACKUP_PATH" "$NGINX_DEFAULT_SITE"
    return 1
  fi

  echo "NGINX configured for PHP successfully."

  echo
  echo "PHP is configured. No public test page was created."
  echo "Do not leave phpinfo() files on a public server."
}

# Helper: Configure NGINX for static files only
configure_nginx_static() {
  echo
  echo "Configuring NGINX for static content..."

  confirm_nginx_replace || return 1
  backup_nginx_default_site || return 1

  local tmp
  tmp=$(mktemp) || return 1
  cat >"$tmp" <<EOF
server {
    listen 80 default_server;
    listen [::]:80 default_server;

    root $WEB_ROOT;
    index index.html index.htm;

    server_name _;

    location / {
        try_files \$uri \$uri/ =404;
    }

    location ~ /\.ht {
        deny all;
    }
}
EOF

  if ! sudo cp "$tmp" "$NGINX_DEFAULT_SITE"; then
    echo "Error: Failed to write $NGINX_DEFAULT_SITE."
    restore_nginx_default_site || true
    print_file_restore_hint "$NGINX_BACKUP_PATH" "$NGINX_DEFAULT_SITE"
    rm -f "$tmp"
    return 1
  fi
  rm -f "$tmp"

  if ! sudo nginx -t; then
    echo "Error: NGINX configuration test failed. Restoring the previous site config."
    restore_nginx_default_site || true
    print_file_restore_hint "$NGINX_BACKUP_PATH" "$NGINX_DEFAULT_SITE"
    return 1
  fi

  if ! sudo systemctl reload nginx; then
    echo "Error: Failed to reload NGINX. Restoring the previous site config."
    restore_nginx_default_site || true
    sudo systemctl reload nginx 2>/dev/null || true
    print_file_restore_hint "$NGINX_BACKUP_PATH" "$NGINX_DEFAULT_SITE"
    return 1
  fi

  echo "NGINX configured successfully."
}

# Helper: Finalize web server installation
finalize_web_server_install() {
  echo
  echo "Finalizing installation..."
  
  # Create cert directory
  if [ ! -d "$NGINX_CERT_DIR" ]; then
    sudo mkdir -p "$NGINX_CERT_DIR"
    sudo chmod 700 "$NGINX_CERT_DIR"
    echo "Created $NGINX_CERT_DIR for SSL certificates."
  fi
  
  # Ensure the default site is enabled
  if [ ! -d /etc/nginx/sites-enabled ]; then
    sudo mkdir -p /etc/nginx/sites-enabled || return 1
  fi
  if [ ! -e /etc/nginx/sites-enabled/default ]; then
    if ! sudo ln -s "$NGINX_DEFAULT_SITE" /etc/nginx/sites-enabled/default; then
      echo "Error: Failed to enable the default NGINX site."
      return 1
    fi
    echo "Enabled the default NGINX site."
  fi

  # Ensure web root exists with correct permissions
  if [ ! -d "$WEB_ROOT" ]; then
    sudo mkdir -p "$WEB_ROOT" || return 1
    sudo chown www-data:www-data "$WEB_ROOT" || return 1
  else
    local chown_webroot
    read -rp "Set owner of $WEB_ROOT and all files to www-data? (y/N): " chown_webroot || exit_on_closed_input
    if [[ "$chown_webroot" =~ ^[Yy]$ ]]; then
      sudo chown -R www-data:www-data "$WEB_ROOT" || return 1
    else
      echo "Web root ownership was left unchanged."
    fi
  fi

  # Create a simple index.html if none exists
  if [ ! -f "$WEB_ROOT/index.html" ] && [ ! -f "$WEB_ROOT/index.php" ]; then
    sudo tee "$WEB_ROOT/index.html" >/dev/null <<EOF
<!DOCTYPE html>
<html>
<head>
    <title>Welcome to NGINX</title>
    <style>
        body { font-family: Arial, sans-serif; text-align: center; padding: 50px; }
        h1 { color: #009639; }
    </style>
</head>
<body>
    <h1>NGINX is working!</h1>
    <p>If you see this page, the web server is successfully installed and working.</p>
</body>
</html>
EOF
    sudo chown www-data:www-data "$WEB_ROOT/index.html"
  fi
  
  # Configure firewall if available
  echo
  echo "Configuring firewall..."
  if ! configure_firewalld_ports 80 443; then
    echo "Warning: some firewall rules were not applied. Check the firewalld configuration."
  fi

  echo "Setup complete!"
}

# ==============================================================================
# NVM
# ==============================================================================

install_nvm() {
  clear

  if ! command_exists curl; then
    echo "Error: curl is required to install NVM."
    return 1
  fi

  local installer
  installer=$(mktemp) || return 1

  if ! curl -fsSL --max-time 30 -o "$installer" https://raw.githubusercontent.com/nvm-sh/nvm/master/install.sh; then
    echo "Error: Failed to download the NVM installer."
    rm -f "$installer"
    return 1
  fi

  if ! bash "$installer"; then
    echo "Error: NVM installer failed."
    rm -f "$installer"
    return 1
  fi

  rm -f "$installer"

  export NVM_DIR="$HOME/.nvm"
  # shellcheck source=/dev/null
  if [ ! -s "$NVM_DIR/nvm.sh" ] || ! \. "$NVM_DIR/nvm.sh"; then
    echo "Error: Failed to load NVM."
    return 1
  fi
  # shellcheck source=/dev/null
  [ -s "$NVM_DIR/bash_completion" ] && \. "$NVM_DIR/bash_completion"

  if ! declare -F nvm >/dev/null; then
    echo "Error: NVM is not available in this shell."
    return 1
  fi

  local versions_file
  versions_file=$(mktemp) || return 1

  echo "Fetching available NodeJS versions (showing latest 20)..."
  if ! nvm ls-remote >"$versions_file"; then
    echo "Error: Failed to fetch NodeJS versions."
    rm -f "$versions_file"
    return 1
  fi

  tail -20 "$versions_file"
  rm -f "$versions_file"

  echo
  echo "Above you can see a list of the latest available NodeJS versions."
  echo "Choose NodeJS version to install (e.g., 18.17.0):"
  local versionToInstall
  read -r versionToInstall || exit_on_closed_input

  if [ -n "$versionToInstall" ]; then
    if ! nvm install "$versionToInstall"; then
      echo "Error: Failed to install NodeJS $versionToInstall."
      return 1
    fi
  else
    echo "No version specified, skipping Node installation."
  fi

  echo
}

# ==============================================================================
# Git
# ==============================================================================

configure_git() {
  while true; do
    clear
    echo "Git Configuration"

    # Check if there is already a defined Git user
    current_git_name=$(git config --global user.name 2>/dev/null)

    if [ -n "$current_git_name" ]; then
      echo "Git user '$current_git_name' is already defined."
      read -rp "Do you want to change the Git user configuration? (y/N): " git_change_config

      case "$git_change_config" in
      [yY])
        configure_git_user
        ;;
      *)
        echo "Skipping Git configuration."
        break
        ;;
      esac
    else
      configure_git_user
    fi

    # Ask the user to confirm the changes
    read -rp "Are these changes correct? (y/N): " confirm_changes

    case "$confirm_changes" in
    [yY])
      echo
      echo "Remember, You can always check your configuration by running 'git config --list' in the console."
      echo
      break
      ;;
    *)
      echo "Reconfiguring Git..."
      ;;
    esac
  done
}

# Function to configure Git user
configure_git_user() {
  clear
  echo "Git User Configuration"
  read -rp "Enter your Git name: " git_name
  read -rp "Enter your Git email: " git_email
  read -rp "Enter the default Git branch (default is 'master'): " git_default_branch

  # Set default branch to 'master' if input is empty
  git_default_branch=${git_default_branch:-"master"}

  # Set Git configurations
  git config --global user.name "$git_name"
  git config --global user.email "$git_email"
  git config --global init.defaultBranch "$git_default_branch"

  # Display the changes
  echo
  echo "Git has been configured with name: $git_name, email: $git_email, and default branch: $git_default_branch."
}

# ==============================================================================
# Fail2ban
# ==============================================================================

fail2ban_client_ip() {
  local ip=""

  if [ -n "${SSH_CLIENT:-}" ]; then
    ip=$(printf '%s\n' "$SSH_CLIENT" | awk '{print $1; exit}')
  elif [ -n "${SSH_CONNECTION:-}" ]; then
    ip=$(printf '%s\n' "$SSH_CONNECTION" | awk '{print $1; exit}')
  fi

  if valid_ipv4 "$ip"; then
    printf '%s\n' "$ip"
    return 0
  fi

  return 1
}

backup_fail2ban_jail() {
  local backup
  FAIL2BAN_BACKUP=""

  if [ ! -f "$FAIL2BAN_JAIL_FILE" ]; then
    return 0
  fi

  backup="${FAIL2BAN_JAIL_FILE}.decoscript.backup.$(date +%Y%m%d%H%M%S)_$$"
  if sudo cp "$FAIL2BAN_JAIL_FILE" "$backup"; then
    FAIL2BAN_BACKUP="$backup"
    echo "Backup created: $backup"
    return 0
  fi

  echo "Error: Failed to back up $FAIL2BAN_JAIL_FILE."
  return 1
}

restore_fail2ban_jail() {
  if [ -n "$FAIL2BAN_BACKUP" ] && [ -f "$FAIL2BAN_BACKUP" ]; then
    sudo cp "$FAIL2BAN_BACKUP" "$FAIL2BAN_JAIL_FILE"
  else
    sudo rm -f "$FAIL2BAN_JAIL_FILE"
  fi
  sudo rm -f "$FAIL2BAN_IGNORE_FILE"
}

configure_fail2ban() {
  clear
  echo "Choose the Fail2ban configuration to use:"
  echo "1) Default configuration"
  echo "2) User custom configuration (provide link)"

  local fail2ban_config_choice
  read -rp "Enter your choice (1/2): " fail2ban_config_choice || exit_on_closed_input

  echo "Installing Fail2ban..."
  if ! apt_install fail2ban; then
    echo "Error: Failed to install Fail2ban."
    return 1
  fi

  case $fail2ban_config_choice in
  1)
    echo "Using default Fail2ban configuration."
    ;;
  2)
    local fail2ban_custom_config_url custom_config_tmp client_ip confirm_custom
    read -rp "Enter the URL of the user custom configuration: " fail2ban_custom_config_url || exit_on_closed_input

    if [[ ! "$fail2ban_custom_config_url" =~ ^https?:// ]]; then
      echo "Error: the URL must start with http:// or https://. Using the default configuration."
    else
      custom_config_tmp=$(mktemp) || {
        echo "Error: Failed to create a temporary configuration file."
        return 1
      }

      if ! wget -qO "$custom_config_tmp" --timeout=15 --tries=2 -- "$fail2ban_custom_config_url" || [ ! -s "$custom_config_tmp" ]; then
        echo "Warning: Invalid URL or unable to reach the URL. Using the default configuration."
        rm -f "$custom_config_tmp"
      else
        echo "Downloaded configuration preview:"
        head -n 20 "$custom_config_tmp"
        echo "..."
        read -rp "Apply this configuration to $FAIL2BAN_JAIL_FILE? (y/N): " confirm_custom || exit_on_closed_input

        if [[ ! "$confirm_custom" =~ ^[Yy]$ ]]; then
          echo "Custom configuration was not applied. Using the default configuration."
          rm -f "$custom_config_tmp"
        else
          backup_fail2ban_jail || {
            rm -f "$custom_config_tmp"
            return 1
          }

          if ! sudo cp "$custom_config_tmp" "$FAIL2BAN_JAIL_FILE"; then
            echo "Error: Failed to write the custom Fail2ban configuration."
            restore_fail2ban_jail || true
            print_file_restore_hint "$FAIL2BAN_BACKUP" "$FAIL2BAN_JAIL_FILE"
            rm -f "$custom_config_tmp"
            return 1
          fi
          rm -f "$custom_config_tmp"

          if client_ip=$(fail2ban_client_ip); then
            echo "Adding current SSH client IP $client_ip to the ignore list."
            sudo mkdir -p "$(dirname "$FAIL2BAN_IGNORE_FILE")"
            if ! printf '[DEFAULT]\nignoreip = %s\n' "$client_ip" | sudo tee "$FAIL2BAN_IGNORE_FILE" >/dev/null; then
              echo "Error: Failed to write the Fail2ban ignore list."
              restore_fail2ban_jail || true
              return 1
            fi
          else
            echo "Warning: could not detect the current SSH client IP."
            echo "Review ignoreip in the custom configuration before relying on it."
          fi

          if ! sudo fail2ban-client -t; then
            echo "Error: Fail2ban configuration test failed. Restoring the previous configuration."
            restore_fail2ban_jail || true
            print_file_restore_hint "$FAIL2BAN_BACKUP" "$FAIL2BAN_JAIL_FILE"
            return 1
          fi
          echo "User custom Fail2ban configuration applied."
        fi
      fi
    fi
    ;;
  *)
    echo "Invalid choice. Using the default configuration."
    ;;
  esac

  if ! sudo systemctl enable fail2ban; then
    echo "Error: Failed to enable Fail2ban."
    return 1
  fi

  if ! sudo systemctl restart fail2ban; then
    echo "Error: Failed to restart Fail2ban."
    return 1
  fi

  if ! sudo systemctl is-active --quiet fail2ban; then
    echo "Error: Fail2ban is not active. Check 'sudo systemctl status fail2ban'."
    return 1
  fi

  if command_exists fail2ban-client; then
    local enabled_jails
    enabled_jails=$(sudo fail2ban-client status 2>/dev/null | sed -n 's/^Jail list:[[:space:]]*//p')
    if [ -z "$enabled_jails" ]; then
      echo "Warning: Fail2ban is active but no jails are enabled."
      echo "Add an enabled jail such as [sshd] to /etc/fail2ban/jail.local."
    else
      echo "Enabled jails: $enabled_jails"
    fi
  fi

  echo "Fail2ban configuration completed."
}

# ==============================================================================
# OpenVPN
# ==============================================================================

openvpn_menu() {
  while true; do
    clear
    echo "╔════════════════════════════════════════════════════════╗"
    echo "║             OpenVPN Server Menu                       ║"
    echo "╚════════════════════════════════════════════════════════╝"
    echo
    echo "1) Set up OpenVPN server"
    echo "2) Generate client configuration"
    echo "3) Revoke client certificate"
    echo "4) Show service status"
    echo "5) Usage how-to"
    echo "0) Back to main menu"
    echo
    read -rp "Enter your choice: " openvpn_choice || exit_on_closed_input

    case $openvpn_choice in
    1)
      openvpn_setup_server
      openvpn_pause
      ;;
    2)
      openvpn_generate_client
      openvpn_pause
      ;;
    3)
      openvpn_revoke_client
      openvpn_pause
      ;;
    4)
      openvpn_status
      openvpn_pause
      ;;
    5)
      openvpn_usage_guide
      openvpn_pause
      ;;
    0) return ;;
    *)
      echo "Invalid choice."
      sleep 2
      ;;
    esac
  done
}

openvpn_pause() {
  echo
  read -rp "Press Enter to return to the OpenVPN menu..." || exit_on_closed_input
}

openvpn_usage_guide() {
  clear
  echo "OpenVPN usage guide"
  echo
  echo "The VPN is split tunnel. Your internet keeps using the normal route."
  echo "The OS chooses the path by destination address."
  echo
  echo "1. SSH to this server over the VPN"
  echo "   ssh $RUN_USER@10.8.0.1"
  echo "   Do not use the public server IP if you want the VPN path."
  echo
  echo "2. Reach a NAS or another service on the server LAN"
  echo "   Run setup option 1 and answer yes to pushing a LAN route."
  echo "   Example subnet: 192.168.1.0/24"
  echo "   Use the private NAS address, for example 192.168.1.50."
  echo "   Your LAN router must send 10.8.0.0/24 back to this server."
  echo "   Add a static route, for example: 10.8.0.0/24 via <server LAN IP>"
  echo "   Without that route, LAN replies will not return to VPN clients."
  echo
  echo "3. Check the route from the client"
  echo "   ip route get 10.8.0.1"
  echo "   ip route get 192.168.1.50"
  echo "   The output should show dev tun0 for VPN destinations."
  echo
  echo "4. Hostnames and server address"
  echo "   Use a dynamic DNS hostname if this server IP can change."
  echo "   A name that resolves to a public IP will not use the VPN."
  echo "   Use the private IP or add a hosts entry on the client."
}

openvpn_config_value() {
  grep -E "^$1 " "$OPENVPN_SERVER_CONFIG" 2>/dev/null | head -n1 | awk '{print $2}'
}

openvpn_valid_ipv4() {
  local address="$1"
  local a b c d octet

  if ! [[ "$address" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then
    return 1
  fi

  IFS=. read -r a b c d <<<"$address"
  for octet in "$a" "$b" "$c" "$d"; do
    if ((10#$octet > 255)); then
      return 1
    fi
  done

  return 0
}

openvpn_valid_server_address() {
  local address="$1"

  if openvpn_valid_ipv4 "$address"; then
    return 0
  fi

  [[ "$address" =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$ ]] || return 1
  [[ "$address" != *..* ]] || return 1
  [[ ${#address} -le 253 ]] || return 1
  return 0
}

openvpn_detect_public_ip() {
  local urls=(
    "https://api.ipify.org"
    "https://ifconfig.me/ip"
    "https://icanhazip.com"
  )
  local url address

  if command_exists curl; then
    for url in "${urls[@]}"; do
      address=$(curl -fsSL --max-time 5 "$url" 2>/dev/null | tr -d '[:space:]')
      if openvpn_valid_ipv4 "$address"; then
        echo "$address"
        return 0
      fi
    done
  fi

  if command_exists wget; then
    for url in "${urls[@]}"; do
      address=$(wget -qO- --timeout=5 "$url" 2>/dev/null | tr -d '[:space:]')
      if openvpn_valid_ipv4 "$address"; then
        echo "$address"
        return 0
      fi
    done
  fi

  return 1
}

openvpn_valid_client_name() {
  local name="$1"

  if ! [[ "$name" =~ ^[A-Za-z0-9_-]+$ ]]; then
    return 1
  fi

  case "$name" in
  server|ca|dh|ta|crl) return 1 ;;
  esac

  return 0
}

openvpn_valid_cidr() {
  local cidr="$1"
  local network mask a b c d octet
  local ip_int host_bits host_mask net_int

  if [[ "$cidr" != */* ]]; then
    return 1
  fi

  network=${cidr%/*}
  mask=${cidr#*/}

  if ! [[ "$network" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || ! [[ "$mask" =~ ^[0-9]+$ ]]; then
    return 1
  fi

  if ((10#$mask > 32)); then
    return 1
  fi

  IFS=. read -r a b c d <<<"$network"
  for octet in "$a" "$b" "$c" "$d"; do
    if ((10#$octet > 255)); then
      return 1
    fi
  done

  ip_int=$(((10#$a * 16777216) + (10#$b * 65536) + (10#$c * 256) + 10#$d))
  host_bits=$((32 - 10#$mask))
  host_mask=$(((1 << host_bits) - 1))
  net_int=$((ip_int & ~host_mask))

  [ "$ip_int" -eq "$net_int" ]
}

openvpn_validate_pki() {
  local pki="$OPENVPN_EASYRSA_DIR/pki"
  local file

  for file in ca.crt private/ca.key issued/server.crt private/server.key dh.pem ta.key; do
    if ! sudo test -f "$pki/$file"; then
      echo "Error: missing PKI file $pki/$file."
      return 1
    fi
  done

  if ! sudo openssl verify -CAfile "$pki/ca.crt" "$pki/issued/server.crt" >/dev/null 2>&1; then
    echo "Error: server certificate does not verify against the CA at $pki/ca.crt."
    return 1
  fi

  return 0
}

openvpn_client_cert_usable() {
  local name="$1"
  local pki="$OPENVPN_EASYRSA_DIR/pki"

  if ! sudo test -f "$pki/issued/$name.crt" || ! sudo test -f "$pki/private/$name.key"; then
    return 1
  fi

  if ! sudo openssl verify -CAfile "$pki/ca.crt" "$pki/issued/$name.crt" >/dev/null 2>&1; then
    return 1
  fi

  if ! sudo openssl x509 -in "$pki/issued/$name.crt" -noout -ext extendedKeyUsage 2>/dev/null | grep -q 'TLS Web Client Authentication'; then
    return 1
  fi

  if sudo test -f "$pki/index.txt" && sudo grep -qE "^R[[:space:]].*/CN=$name([[:space:]]|$)" "$pki/index.txt"; then
    return 1
  fi

  return 0
}

openvpn_ensure_ready() {
  if ! package_installed openvpn; then
    echo "OpenVPN is not installed. Run setup first."
    return 1
  fi

  if [ ! -f "$OPENVPN_SERVER_CONFIG" ]; then
    echo "No server configuration found at $OPENVPN_SERVER_CONFIG. Run setup first."
    return 1
  fi

  if ! sudo test -f "$OPENVPN_EASYRSA_DIR/pki/ca.crt"; then
    echo "No OpenVPN PKI found at $OPENVPN_EASYRSA_DIR. Run setup first."
    return 1
  fi

  openvpn_validate_pki
}

openvpn_generate_tls_crypt_key() {
  local key_path="$1"

  if sudo sh -c 'umask 077; openvpn --genkey --secret "$1"' sh "$key_path" >/dev/null 2>&1; then
    return 0
  fi

  sudo rm -f "$key_path"
  sudo sh -c 'umask 077; openvpn --genkey secret "$1"' sh "$key_path" >/dev/null 2>&1
}

openvpn_ensure_pki() {
  if [ ! -x "$OPENVPN_EASYRSA_DIR/easyrsa" ]; then
    if [ ! -d /usr/share/easy-rsa ]; then
      echo "Error: easy-rsa files were not found in /usr/share/easy-rsa."
      return 1
    fi

    sudo mkdir -p "$OPENVPN_EASYRSA_DIR"
    sudo cp -a /usr/share/easy-rsa/. "$OPENVPN_EASYRSA_DIR/"
  fi

  if sudo test -d "$OPENVPN_EASYRSA_DIR/pki" && ! sudo test -f "$OPENVPN_EASYRSA_DIR/pki/ca.crt"; then
    echo "Error: incomplete PKI found at $OPENVPN_EASYRSA_DIR/pki."
    echo "Move that directory aside and run setup again."
    return 1
  fi

  if ! sudo test -f "$OPENVPN_EASYRSA_DIR/pki/ca.crt"; then
    echo "Initializing PKI..."
    (cd "$OPENVPN_EASYRSA_DIR" && sudo sh -c 'umask 077; ./easyrsa init-pki && ./easyrsa --batch build-ca nopass') || return 1
  fi

  if ! sudo test -f "$OPENVPN_EASYRSA_DIR/pki/dh.pem"; then
    echo "Generating DH parameters..."
    (cd "$OPENVPN_EASYRSA_DIR" && sudo ./easyrsa gen-dh) || return 1
  fi

  if ! sudo test -f "$OPENVPN_EASYRSA_DIR/pki/issued/server.crt" || ! sudo test -f "$OPENVPN_EASYRSA_DIR/pki/private/server.key"; then
    echo "Creating server certificate..."
    (cd "$OPENVPN_EASYRSA_DIR" && sudo sh -c 'umask 077; ./easyrsa --batch build-server-full server nopass') || return 1
  fi

  if ! sudo test -f "$OPENVPN_EASYRSA_DIR/pki/ta.key"; then
    echo "Creating tls-crypt key..."
    openvpn_generate_tls_crypt_key "$OPENVPN_EASYRSA_DIR/pki/ta.key" || return 1
  fi

  sudo chmod 600 "$OPENVPN_EASYRSA_DIR"/pki/private/*.key "$OPENVPN_EASYRSA_DIR/pki/ta.key" 2>/dev/null
  openvpn_validate_pki
}

openvpn_persist_iptables() {
  if ! command_exists netfilter-persistent; then
    echo "iptables-persistent is not installed. These iptables rules will not survive reboot."
    echo "Install iptables-persistent if you need them restored after reboot."
    return 0
  fi

  sudo systemctl enable netfilter-persistent >/dev/null 2>&1 || true
  if ! sudo netfilter-persistent save >/dev/null; then
    echo "Warning: failed to save iptables rules. They may not survive reboot."
    return 1
  fi

  echo "iptables rules saved and will be restored after reboot."
}

openvpn_open_firewall_port() {
  local port="$1"
  local proto="$2"
  local firewalld_was_running=false

  if command_exists firewall-cmd; then
    if is_firewalld_running; then
      firewalld_was_running=true
    fi

    if ! add_firewalld_port "$port" "$proto"; then
      echo "Warning: failed to add the firewall rule for $proto port $port."
      return 1
    fi

    if $firewalld_was_running && ! sudo firewall-cmd --reload >/dev/null; then
      echo "Warning: failed to reload firewalld. The new port rule may not be active yet."
      return 1
    fi
    return 0
  fi

  if command_exists iptables; then
    if ! sudo iptables -C INPUT -p "$proto" --dport "$port" -j ACCEPT >/dev/null 2>&1; then
      if ! sudo iptables -I INPUT 1 -p "$proto" --dport "$port" -j ACCEPT; then
        echo "Warning: failed to add iptables rule for $proto port $port."
        return 1
      fi
      echo "iptables rule added for $proto port $port."
    fi
    openvpn_persist_iptables || return 1
    return 0
  fi

  echo "No supported firewall tool found. Open $proto port $port manually on this server."
  return 0
}

openvpn_remove_firewall_port() {
  local port="$1"
  local proto="$2"
  local firewalld_was_running=false zone

  if command_exists firewall-cmd; then
    zone=$(firewalld_active_zone)
    if is_firewalld_running; then
      firewalld_was_running=true
    else
      if ! command_exists firewall-offline-cmd; then
        return 0
      fi
      if sudo firewall-offline-cmd --zone="$zone" --query-port="$port/$proto" >/dev/null 2>&1; then
        sudo firewall-offline-cmd --zone="$zone" --remove-port="$port/$proto" >/dev/null
        echo "Closed old OpenVPN port $proto/$port in zone $zone."
      fi
      return 0
    fi

    if sudo firewall-cmd --permanent --zone="$zone" --query-port="$port/$proto" >/dev/null 2>&1; then
      sudo firewall-cmd --permanent --zone="$zone" --remove-port="$port/$proto" >/dev/null
      echo "Closed old OpenVPN port $proto/$port in zone $zone."
      if ! sudo firewall-cmd --reload >/dev/null; then
        echo "Warning: failed to reload firewalld after removing the old port rule."
        return 1
      fi
    fi
    return 0
  fi

  if command_exists iptables; then
    if sudo iptables -C INPUT -p "$proto" --dport "$port" -j ACCEPT >/dev/null 2>&1; then
      sudo iptables -D INPUT -p "$proto" --dport "$port" -j ACCEPT
      echo "Removed old iptables rule for $proto port $port."
      openvpn_persist_iptables || return 1
    fi
  fi
  return 0
}

openvpn_drop_user() {
  if [ -n "$RUN_USER" ] && id -u "$RUN_USER" >/dev/null 2>&1; then
    echo "$RUN_USER"
  elif id -u nobody >/dev/null 2>&1; then
    echo nobody
  fi
}

openvpn_drop_group() {
  local user="$1"

  if [ -n "$user" ] && id -gn "$user" >/dev/null 2>&1; then
    id -gn "$user"
  elif getent group nogroup >/dev/null 2>&1; then
    echo nogroup
  fi
}

openvpn_allow_lan_forwarding() {
  local lan_network="$1"
  local lan_iface

  lan_iface=$(ip route show default 2>/dev/null | awk '{print $5; exit}')
  if [ -z "$lan_iface" ]; then
    echo "Warning: could not detect the LAN interface. Allow forwarding to $lan_network manually."
    return 0
  fi

  echo "Detected LAN interface: $lan_iface"

  if command_exists firewall-cmd && is_firewalld_running; then
    if ! sudo firewall-cmd --permanent --direct --query-rule ipv4 filter FORWARD 0 -i tun0 -o "$lan_iface" -d "$lan_network" -j ACCEPT >/dev/null 2>&1; then
      sudo firewall-cmd --permanent --direct --add-rule ipv4 filter FORWARD 0 -i tun0 -o "$lan_iface" -d "$lan_network" -j ACCEPT
    fi
    if ! sudo firewall-cmd --permanent --direct --query-rule ipv4 filter FORWARD 0 -i "$lan_iface" -o tun0 -s "$lan_network" -j ACCEPT >/dev/null 2>&1; then
      sudo firewall-cmd --permanent --direct --add-rule ipv4 filter FORWARD 0 -i "$lan_iface" -o tun0 -s "$lan_network" -j ACCEPT
    fi
    if ! sudo firewall-cmd --reload >/dev/null; then
      echo "Warning: failed to reload firewalld after adding forwarding rules."
    fi
    return 0
  fi

  if command_exists iptables; then
    sudo iptables -C FORWARD -i tun0 -o "$lan_iface" -d "$lan_network" -j ACCEPT 2>/dev/null ||
      sudo iptables -I FORWARD -i tun0 -o "$lan_iface" -d "$lan_network" -j ACCEPT
    sudo iptables -C FORWARD -i "$lan_iface" -o tun0 -s "$lan_network" -j ACCEPT 2>/dev/null ||
      sudo iptables -I FORWARD -i "$lan_iface" -o tun0 -s "$lan_network" -j ACCEPT
    echo "iptables forwarding rules added for $lan_network."
    openvpn_persist_iptables
    return 0
  fi

  echo "Warning: no firewall tool was found for forwarding to $lan_network. Add rules manually."
}

openvpn_append_config() {
  printf '%s\n' "$1" | sudo tee -a "$OPENVPN_SERVER_CONFIG" >/dev/null
}

openvpn_restore_server_config() {
  local backup="$1"
  if [ -n "$backup" ] && [ -f "$backup" ]; then
    sudo cp "$backup" "$OPENVPN_SERVER_CONFIG"
    return $?
  fi

  sudo rm -f "$OPENVPN_SERVER_CONFIG"
}

openvpn_setup_server() {
  clear
  echo "OpenVPN server setup"
  echo

  if ! apt_install openvpn easy-rsa; then
    echo "Error: failed to install OpenVPN packages."
    return 1
  fi

  local old_port=""
  local old_proto=""
  local backup_name=""
  local replace_config

  if [ -f "$OPENVPN_SERVER_CONFIG" ]; then
    backup_name="${OPENVPN_SERVER_CONFIG}.decoscript.backup.$(date +%Y%m%d%H%M%S)"

    old_port=$(openvpn_config_value port)
    old_proto=$(openvpn_config_value proto)

    read -rp "An existing server configuration was found. Replace it? (y/N): " replace_config || exit_on_closed_input
    if [[ ! "$replace_config" =~ ^[Yy]$ ]]; then
      echo "Setup cancelled. Existing configuration was kept."
      return 0
    fi

    if ! sudo cp "$OPENVPN_SERVER_CONFIG" "$backup_name"; then
      echo "Error: failed to back up $OPENVPN_SERVER_CONFIG."
      return 1
    fi
    echo "Backup created: $backup_name"
  fi

  local openvpn_proto="udp"
  local proto_input
  read -rp "Protocol [udp/tcp] (default: udp): " proto_input
  if [ -n "$proto_input" ]; then
    openvpn_proto=$(echo "$proto_input" | tr '[:upper:]' '[:lower:]')
  fi
  if [ "$openvpn_proto" != "udp" ] && [ "$openvpn_proto" != "tcp" ]; then
    echo "Error: protocol must be udp or tcp."
    return 1
  fi

  local openvpn_port="1194"
  local port_input
  read -rp "Port (default: 1194): " port_input
  if [ -n "$port_input" ]; then
    openvpn_port="$port_input"
  fi
  if ! validate_port "$openvpn_port"; then
    return 1
  fi

  local push_lan_route=false
  local lan_network=""
  local push_route_answer
  read -rp "Push a route to the server's local LAN? (y/N): " push_route_answer
  if [[ "$push_route_answer" =~ ^[Yy]$ ]]; then
    read -rp "LAN network in CIDR form (example: 192.168.1.0/24): " lan_network
    if [ -z "$lan_network" ]; then
      echo "No LAN network provided. The route will not be pushed."
    elif ! openvpn_valid_cidr "$lan_network"; then
      echo "Error: invalid network address or CIDR prefix."
      return 1
    else
      push_lan_route=true
    fi
  fi

  if ! openvpn_ensure_pki; then
    return 1
  fi

  local openvpn_user
  local openvpn_group
  openvpn_user=$(openvpn_drop_user)
  if [ -n "$openvpn_user" ]; then
    openvpn_group=$(openvpn_drop_group "$openvpn_user")
  fi

  sudo mkdir -p /var/log/openvpn
  if [ -n "$openvpn_user" ] && [ -n "$openvpn_group" ]; then
    sudo chown "$openvpn_user:$openvpn_group" /var/log/openvpn
  fi

  local config_tmp
  config_tmp=$(mktemp) || return 1
  cat >"$config_tmp" <<EOF
port $openvpn_port
proto $openvpn_proto
dev tun
ca $OPENVPN_EASYRSA_DIR/pki/ca.crt
cert $OPENVPN_EASYRSA_DIR/pki/issued/server.crt
key $OPENVPN_EASYRSA_DIR/pki/private/server.key
dh $OPENVPN_EASYRSA_DIR/pki/dh.pem
tls-crypt $OPENVPN_EASYRSA_DIR/pki/ta.key
topology subnet
server 10.8.0.0 255.255.255.0
ifconfig-pool-persist /var/log/openvpn/ipp.txt
keepalive 10 120
persist-tun
status /var/log/openvpn/openvpn-status.log
log-append /var/log/openvpn/openvpn.log
verb 3
EOF

  if ! sudo cp "$config_tmp" "$OPENVPN_SERVER_CONFIG"; then
    echo "Error: Failed to write $OPENVPN_SERVER_CONFIG."
    openvpn_restore_server_config "$backup_name" || true
    print_file_restore_hint "$backup_name" "$OPENVPN_SERVER_CONFIG"
    rm -f "$config_tmp"
    return 1
  fi
  rm -f "$config_tmp"

  if [ -n "$openvpn_user" ] && [ -n "$openvpn_group" ]; then
    if ! openvpn_append_config "user $openvpn_user" || ! openvpn_append_config "group $openvpn_group"; then
      echo "Error: Failed to write the OpenVPN user and group directives."
      openvpn_restore_server_config "$backup_name" || true
      print_file_restore_hint "$backup_name" "$OPENVPN_SERVER_CONFIG"
      return 1
    fi
  else
    echo "Warning: no unprivileged user and group found. OpenVPN will run as root."
  fi

  if [ "$openvpn_proto" = "udp" ] && ! openvpn_append_config "explicit-exit-notify 1"; then
    echo "Error: Failed to write the OpenVPN protocol directives."
    openvpn_restore_server_config "$backup_name" || true
    print_file_restore_hint "$backup_name" "$OPENVPN_SERVER_CONFIG"
    return 1
  fi

  if $push_lan_route; then
    if ! openvpn_append_config "push \"route $lan_network\""; then
      echo "Error: Failed to write the LAN route directive."
      openvpn_restore_server_config "$backup_name" || true
      print_file_restore_hint "$backup_name" "$OPENVPN_SERVER_CONFIG"
      return 1
    fi
    if ! printf 'net.ipv4.ip_forward=1\n' | sudo tee /etc/sysctl.d/99-decoscript-openvpn.conf >/dev/null; then
      echo "Error: Failed to write the OpenVPN sysctl setting."
      openvpn_restore_server_config "$backup_name" || true
      print_file_restore_hint "$backup_name" "$OPENVPN_SERVER_CONFIG"
      return 1
    fi
    if ! sudo sysctl -w net.ipv4.ip_forward=1 >/dev/null; then
      echo "Warning: failed to enable IPv4 forwarding at runtime."
    fi
    echo "IP forwarding enabled for the pushed LAN route."
    echo "Your LAN router must route 10.8.0.0/24 back to this server."
  elif [ -f /etc/sysctl.d/99-decoscript-openvpn.conf ]; then
    sudo rm -f /etc/sysctl.d/99-decoscript-openvpn.conf
    echo "Removed the IPv4 forwarding file created by a previous setup."
    echo "Runtime IPv4 forwarding was left unchanged."
  fi

  if sudo test -f "$OPENVPN_CRL" && ! openvpn_append_config "crl-verify $OPENVPN_CRL"; then
    echo "Error: Failed to write the CRL directive."
    openvpn_restore_server_config "$backup_name" || true
    print_file_restore_hint "$backup_name" "$OPENVPN_SERVER_CONFIG"
    return 1
  fi

  if ! sudo chown root:root "$OPENVPN_SERVER_CONFIG" || ! sudo chmod 644 "$OPENVPN_SERVER_CONFIG"; then
    echo "Error: Failed to set permissions on $OPENVPN_SERVER_CONFIG."
    openvpn_restore_server_config "$backup_name" || true
    print_file_restore_hint "$backup_name" "$OPENVPN_SERVER_CONFIG"
    return 1
  fi

  echo "Enabling and starting openvpn@server..."
  sudo systemctl enable openvpn@server >/dev/null 2>&1
  if ! sudo systemctl restart openvpn@server; then
    echo "Error: OpenVPN failed to start. Restoring the previous configuration."
    sudo journalctl -xeu openvpn@server --no-pager | tail -n 20
    openvpn_restore_server_config "$backup_name" || true
    print_file_restore_hint "$backup_name" "$OPENVPN_SERVER_CONFIG"
    sudo systemctl restart openvpn@server >/dev/null 2>&1 || true
    return 1
  fi

  if ! openvpn_open_firewall_port "$openvpn_port" "$openvpn_proto"; then
    echo "Warning: the OpenVPN firewall rule was not applied. Open $openvpn_proto port $openvpn_port manually."
  fi

  if [ -n "$old_port" ] && [ -n "$old_proto" ] &&
    { [ "$old_port" != "$openvpn_port" ] || [ "$old_proto" != "$openvpn_proto" ]; }; then
    if ! openvpn_remove_firewall_port "$old_port" "$old_proto"; then
      echo "Warning: failed to remove the old OpenVPN firewall rule."
    fi
  fi

  if $push_lan_route; then
    openvpn_allow_lan_forwarding "$lan_network"
    echo
    echo "Important: LAN devices must send 10.8.0.0/24 back to this server."
    echo "Add a static route on your router, for example: 10.8.0.0/24 via <server LAN IP>"
    echo "Without that route, LAN replies will not return to VPN clients."
  fi

  echo
  echo "OpenVPN server setup completed."
  echo "Config: $OPENVPN_SERVER_CONFIG"
  echo "PKI: $OPENVPN_EASYRSA_DIR/pki"
  echo "Use option 2 to create a client configuration."
}

openvpn_generate_client() {
  clear
  if ! openvpn_ensure_ready; then
    return 1
  fi

  local server_address
  local detected_address

  echo "Tip: use a dynamic DNS hostname if this server IP can change."
  echo "Detecting the public server address..."
  detected_address=$(openvpn_detect_public_ip)
  if [ -n "$detected_address" ]; then
    echo "Detected public server address: $detected_address"
    read -rp "Use this address, or enter a different public address or hostname [Enter uses $detected_address]: " server_address
    if [ -z "$server_address" ]; then
      server_address="$detected_address"
    fi
  else
    echo "Could not detect the public server address."
    read -rp "Public server address or hostname clients connect to (not the client address): " server_address
  fi

  if ! openvpn_valid_server_address "$server_address"; then
    echo "Error: server address must be a public IPv4 address or a hostname."
    return 1
  fi

  local client_name
  read -rp "Client name: " client_name
  if ! openvpn_valid_client_name "$client_name"; then
    echo "Error: choose a name with letters, numbers, dashes, or underscores. The names server, ca, dh, ta, and crl are reserved."
    return 1
  fi

  local client_config="$OPENVPN_CLIENT_DIR/$client_name.ovpn"
  if [ -f "$client_config" ]; then
    local replace_client
    read -rp "Client '$client_name' already exists. Replace it? (y/N): " replace_client
    if [[ ! "$replace_client" =~ ^[Yy]$ ]]; then
      echo "Cancelled."
      return 0
    fi
  fi

  if openvpn_client_cert_usable "$client_name"; then
    echo "Reusing existing certificate for '$client_name'."
  else
    if sudo test -f "$OPENVPN_EASYRSA_DIR/pki/issued/$client_name.crt" || sudo test -f "$OPENVPN_EASYRSA_DIR/pki/private/$client_name.key"; then
      echo "Error: an invalid or revoked certificate already exists for '$client_name'. Choose another name."
      return 1
    fi
    echo "Creating certificate for '$client_name'..."
    (cd "$OPENVPN_EASYRSA_DIR" && sudo sh -c 'umask 077; ./easyrsa --batch build-client-full "$1" nopass' sh "$client_name") || return 1
  fi

  local openvpn_proto
  local openvpn_port
  openvpn_proto=$(openvpn_config_value proto)
  openvpn_port=$(openvpn_config_value port)
  if [ -z "$openvpn_proto" ] || [ -z "$openvpn_port" ]; then
    echo "Error: could not read protocol or port from $OPENVPN_SERVER_CONFIG."
    return 1
  fi

  if ! sudo mkdir -p "$OPENVPN_CLIENT_DIR"; then
    echo "Error: Failed to create $OPENVPN_CLIENT_DIR."
    return 1
  fi

  if ! sudo sh -c 'umask 077; tee "$1" >/dev/null' sh "$client_config" <<EOF
client
dev tun
proto $openvpn_proto
remote $server_address $openvpn_port
resolv-retry infinite
nobind
persist-tun
remote-cert-tls server
verb 3
<ca>
$(sudo cat "$OPENVPN_EASYRSA_DIR/pki/ca.crt")
</ca>
<cert>
$(sudo cat "$OPENVPN_EASYRSA_DIR/pki/issued/$client_name.crt")
</cert>
<key>
$(sudo cat "$OPENVPN_EASYRSA_DIR/pki/private/$client_name.key")
</key>
<tls-crypt>
$(sudo cat "$OPENVPN_EASYRSA_DIR/pki/ta.key")
</tls-crypt>
EOF
  then
    echo "Error: Failed to write the client bundle."
    return 1
  fi

  local owner_group
  owner_group=$(id -gn "$RUN_USER")
  if ! sudo chown "$RUN_USER:$owner_group" "$client_config" || ! sudo chmod 600 "$client_config"; then
    echo "Error: Failed to set ownership and permissions on the client bundle."
    return 1
  fi

  echo
  echo "Client bundle created: $client_config"
  echo "Copy it to your client device, for example:"
  echo "  scp $RUN_USER@<server>:$client_config ./$client_name.ovpn"
  echo "Keep this file private. It contains the client private key."
  echo "On Ubuntu NetworkManager, set IPv4 Method to Automatic (VPN) addresses only after import."
  echo "A fresh import otherwise adds a default route through the tunnel and removes normal internet access."
  echo
  echo "Using the VPN:"
  echo "  SSH to this server: ssh $RUN_USER@10.8.0.1"
  echo "  For a NAS, push the LAN subnet during setup and use its private IP."
  echo "  The LAN router must route 10.8.0.0/24 back to this server."
  echo "  Check the path with: ip route get 192.168.1.50"
  echo "  A hostname that resolves to a public IP will not use the VPN."
}

openvpn_revoke_client() {
  clear
  if ! openvpn_ensure_ready; then
    return 1
  fi

  local client_name
  local confirm_revoke
  read -rp "Client name to revoke: " client_name
  if ! openvpn_valid_client_name "$client_name"; then
    echo "Error: choose a valid client name. The names server, ca, dh, ta, and crl are reserved."
    return 1
  fi

  if ! sudo test -f "$OPENVPN_EASYRSA_DIR/pki/issued/$client_name.crt"; then
    echo "No certificate found for '$client_name'."
    return 1
  fi

  if ! openvpn_client_cert_usable "$client_name"; then
    echo "The certificate for '$client_name' is already revoked or invalid."
    return 1
  fi

  read -rp "Revoke '$client_name'? The existing certificate cannot be restored. (y/N): " confirm_revoke
  if [[ ! "$confirm_revoke" =~ ^[Yy]$ ]]; then
    echo "Revoke cancelled."
    return 0
  fi

  (cd "$OPENVPN_EASYRSA_DIR" && sudo ./easyrsa --batch revoke "$client_name" && sudo ./easyrsa gen-crl) || return 1

  sudo cp "$OPENVPN_EASYRSA_DIR/pki/crl.pem" "$OPENVPN_CRL"
  sudo chmod 644 "$OPENVPN_CRL"

  if ! grep -q '^crl-verify ' "$OPENVPN_SERVER_CONFIG"; then
    echo "crl-verify $OPENVPN_CRL" | sudo tee -a "$OPENVPN_SERVER_CONFIG" >/dev/null
  fi

  if sudo systemctl restart openvpn@server; then
    echo "Certificate for '$client_name' was revoked."
    echo "CRL updated at $OPENVPN_CRL."
    echo "Existing client bundles for this name will no longer connect."
  else
    echo "Certificate revoked, but OpenVPN failed to restart."
    sudo journalctl -xeu openvpn@server --no-pager | tail -n 20
    return 1
  fi
}

openvpn_status() {
  clear
  if ! package_installed openvpn; then
    echo "OpenVPN is not installed."
    return 1
  fi

  echo "OpenVPN service status"
  sudo systemctl status openvpn@server --no-pager || true

  echo
  echo "Config summary"
  if [ -f "$OPENVPN_SERVER_CONFIG" ]; then
    grep -E '^(port|proto|server|push|crl-verify) ' "$OPENVPN_SERVER_CONFIG" || true
  else
    echo "No config found at $OPENVPN_SERVER_CONFIG."
  fi

  echo
  echo "Client bundles"
  if [ -d "$OPENVPN_CLIENT_DIR" ]; then
    sudo find "$OPENVPN_CLIENT_DIR" -maxdepth 1 -name '*.ovpn' -printf '%f\n' 2>/dev/null || true
  else
    echo "No client bundles found."
  fi
}

# ==============================================================================
# Static IP / Netplan
# ==============================================================================

validate_netplan_path() {
  local path="$1"
  local parent

  if [[ "$path" != /* ]]; then
    echo "Error: Netplan path must be absolute."
    return 1
  fi

  if [[ "$path" != "$NETPLAN_CONFIG_DIR"/*.yaml ]]; then
    echo "Error: Netplan path must be $NETPLAN_CONFIG_DIR/*.yaml."
    return 1
  fi

  if [[ "$path" == *".."* ]]; then
    echo "Error: Netplan path must not contain '..'."
    return 1
  fi

  if [ -L "$path" ]; then
    echo "Error: Netplan path must not be a symlink."
    return 1
  fi

  if [ -e "$path" ] && [ ! -f "$path" ]; then
    echo "Error: Netplan path is not a regular file."
    return 1
  fi

  parent=$(dirname "$path")
  if [ ! -d "$parent" ] || [ -L "$parent" ]; then
    echo "Error: Netplan parent directory must be a real directory."
    return 1
  fi

  return 0
}

create_netplan_backup() {
  local backup_dir="$NETPLAN_CONFIG_DIR/backups_decoscript"
  local backup_timestamp base backup_path

  if [ ! -f "$NETPLAN_CONFIG" ]; then
    return 1
  fi

  sudo mkdir -p "$backup_dir" || return 1
  base=$(basename "$NETPLAN_CONFIG")
  backup_timestamp="$(date +%Y%m%d%H%M%S%N)"
  backup_path="$backup_dir/${base}.${backup_timestamp}"

  sudo cp "$NETPLAN_CONFIG" "$backup_path" || return 1
  sudo chmod 600 "$backup_path" || return 1

  find "$backup_dir" -maxdepth 1 -type f -printf '%T@ %p\n' 2>/dev/null |
    sort -rn |
    tail -n +11 |
    cut -d' ' -f2- |
    xargs -r sudo rm -f

  printf '%s\n' "$backup_path"
}

restore_netplan_config() {
  local backup="$1"

  if [ -n "$backup" ]; then
    sudo cp "$backup" "$NETPLAN_CONFIG" || return 1
  else
    sudo rm -f "$NETPLAN_CONFIG" || return 1
  fi

  sudo netplan apply
}

netplan_apply_config() {
  local backup="$1"
  local timeout=120

  if sudo netplan try --help 2>&1 | grep -q -- '--timeout'; then
    echo "Confirm the trial configuration within $timeout seconds when prompted."
    if sudo netplan try --timeout "$timeout"; then
      return 0
    fi
  elif sudo netplan try --help >/dev/null 2>&1; then
    echo "Confirm the trial configuration when prompted."
    if sudo netplan try; then
      return 0
    fi
  elif sudo netplan apply; then
    return 0
  fi

  echo "Error: Failed to apply the Netplan configuration."
  if ! restore_netplan_config "$backup"; then
    echo "Error: Failed to restore the previous Netplan configuration."
  fi
  print_file_restore_hint "$backup" "$NETPLAN_CONFIG"
  return 1
}

select_netplan_config() {
  local -a configs=()
  local file custom_path choice choice_number i

  while IFS= read -r file; do
    [ -n "$file" ] && configs+=("$file")
  done < <(find "$NETPLAN_CONFIG_DIR" -maxdepth 1 -type f -name '*.yaml' -printf '%p\n' 2>/dev/null | sort)

  if [ ${#configs[@]} -eq 0 ]; then
    echo "No Netplan YAML files were found in $NETPLAN_CONFIG_DIR."
    while true; do
      read -rp "Netplan config path to create [$NETPLAN_CONFIG_DIR/01-network-manager-all.yaml]: " custom_path || exit_on_closed_input
      custom_path="${custom_path:-$NETPLAN_CONFIG_DIR/01-network-manager-all.yaml}"
      if validate_netplan_path "$custom_path"; then
        NETPLAN_CONFIG="$custom_path"
        break
      fi
    done
    return 0
  fi

  if [ ${#configs[@]} -eq 1 ]; then
    NETPLAN_CONFIG="${configs[0]}"
    echo "Using Netplan config: $NETPLAN_CONFIG"
    return 0
  fi

  echo "Available Netplan config files:"
  for i in "${!configs[@]}"; do
    printf "  %d) %s\n" "$((i + 1))" "${configs[$i]}"
  done
  echo "  c) Enter a different path"

  while true; do
    read -rp "Select Netplan config [1]: " choice || exit_on_closed_input

    if [ -z "$choice" ] || [ "$choice" = "1" ]; then
      NETPLAN_CONFIG="${configs[0]}"
      break
    fi

    if [ "$choice" = "c" ] || [ "$choice" = "C" ]; then
      read -rp "Enter Netplan config path: " custom_path || exit_on_closed_input
      if [ -n "$custom_path" ] && validate_netplan_path "$custom_path"; then
        NETPLAN_CONFIG="$custom_path"
        break
      fi
      continue
    fi

    if [[ "$choice" =~ ^[0-9]+$ ]]; then
      choice_number=$((10#$choice))
      if ((choice_number >= 1 && choice_number <= ${#configs[@]})); then
        NETPLAN_CONFIG="${configs[$((choice_number - 1))]}"
        break
      fi
    fi

    echo "Invalid selection."
  done

  echo "Using Netplan config: $NETPLAN_CONFIG"
}

detect_netplan_renderer() {
  local renderer=""

  if [ -f "$NETPLAN_CONFIG" ]; then
    renderer=$(sudo grep -E '^[[:space:]]*renderer:' "$NETPLAN_CONFIG" 2>/dev/null | head -n1 | awk '{print $2}')
  fi

  if [ -z "$renderer" ]; then
    if systemctl is-active --quiet NetworkManager 2>/dev/null; then
      renderer="NetworkManager"
    else
      renderer="networkd"
    fi
  fi

  printf '%s\n' "$renderer"
}

confirm_netplan_renderer() {
  local renderer="$1" device="$2" confirm

  if [ "$renderer" = "NetworkManager" ] && command_exists nmcli; then
    if ! nmcli -t -f DEVICE,TYPE,STATE device status 2>/dev/null | grep -q "^$device:ethernet:connected"; then
      echo "Warning: the saved renderer is NetworkManager, but nmcli does not show $device as a connected ethernet device."
      read -rp "Keep the NetworkManager renderer anyway? (y/N): " confirm || exit_on_closed_input
      [[ "$confirm" =~ ^[Yy]$ ]] || return 1
    fi
  fi

  if [ "$renderer" = "networkd" ] && command_exists networkctl; then
    if ! networkctl status "$device" 2>/dev/null | grep -Eq 'State: *(routable|configured)'; then
      echo "Warning: the saved renderer is networkd, but networkctl does not show $device as configured."
      read -rp "Keep the networkd renderer anyway? (y/N): " confirm || exit_on_closed_input
      [[ "$confirm" =~ ^[Yy]$ ]] || return 1
    fi
  fi

  return 0
}

configure_static_ip() {
  clear
  echo "Configuring a static IP address using Netplan."

  if [[ ! -t 0 ]]; then
    echo "Error: an interactive terminal is required for network changes."
    return 1
  fi

  if ! select_netplan_config; then
    return 1
  fi

  if ! command_exists netplan; then
    echo "Netplan is not installed. Installing..."
    if ! apt_install netplan.io; then
      echo "Error: Failed to install netplan.io."
      return 1
    fi
  fi

  if ! command_exists ifconfig; then
    echo "Ifconfig (net-tools) is not installed. Installing..."
    if ! apt_install net-tools; then
      echo "Error: Failed to install net-tools."
      return 1
    fi
  fi

  local device_info network_device
  device_info=$(sudo ifconfig -a 2>/dev/null || ip -brief link show)

  echo "Available network devices:"
  echo "$device_info"

  while true; do
    read -rp "Enter the network device name (e.g., enp5s0): " network_device
    if [ -n "$network_device" ] && ip -o link show dev "$network_device" >/dev/null 2>&1; then
      break
    fi
    echo "Error: '$network_device' is not a valid network device."
  done

  local static_ip_address net_mask gateway dns_server_1 dns_server_2
  while true; do
    read -rp "Enter the static IP address (e.g., 192.168.1.100): " static_ip_address
    read -rp "Enter the CIDR prefix (e.g., 24): " net_mask

    if valid_ipv4 "$static_ip_address" && valid_cidr "$net_mask"; then
      break
    fi

    echo "Error: enter a valid IPv4 address and CIDR prefix between 0 and 32."
  done

  while true; do
    read -rp "Enter the gateway (e.g., 192.168.1.1): " gateway
    if valid_gateway_for_subnet "$static_ip_address" "$gateway" "$net_mask"; then
      break
    fi
    echo "Error: gateway must be a usable host address inside $static_ip_address/$net_mask."
  done

  while true; do
    read -rp "Enter DNS server 1 (e.g., 8.8.8.8): " dns_server_1
    if valid_ipv4 "$dns_server_1"; then
      break
    fi
    echo "Error: enter a valid IPv4 address for DNS server 1."
  done

  while true; do
    read -rp "Enter DNS server 2 (optional, press Enter to skip): " dns_server_2
    if [ -z "$dns_server_2" ] || valid_ipv4 "$dns_server_2"; then
      break
    fi
    echo "Error: enter a valid IPv4 address or leave DNS server 2 empty."
  done

  local renderer
  renderer=$(detect_netplan_renderer)
  if [ "$renderer" = "NetworkManager" ]; then
    echo "Using the saved NetworkManager renderer."
  else
    echo "Using the saved networkd renderer (systemd-networkd)."
  fi
  if ! confirm_netplan_renderer "$renderer" "$network_device"; then
    echo "Static IP configuration was cancelled."
    return 1
  fi

  local dns_addresses="$dns_server_1${dns_server_2:+, $dns_server_2}"
  echo
  echo "Planned netplan configuration for $network_device:"
  cat <<EOL
network:
  version: 2
  renderer: $renderer
  ethernets:
    $network_device:
      addresses: [$static_ip_address/$net_mask]
      routes:
        - to: default
          via: $gateway
      nameservers:
        addresses: [$dns_addresses]
EOL

  echo
  echo "Changing the server IP can disconnect SSH. Keep this session open."
  read -rp "Apply this configuration? (y/N): " confirm_static || exit_on_closed_input

  if [[ ! "$confirm_static" =~ ^[Yy]$ ]]; then
    echo "Static IP configuration was not applied."
    return 1
  fi

  local netplan_backup=""
  if [ -f "$NETPLAN_CONFIG" ]; then
    netplan_backup=$(create_netplan_backup) || {
      echo "Error: Failed to back up $NETPLAN_CONFIG."
      return 1
    }
    echo "Backup created: $netplan_backup"
  fi

  local netplan_tmp
  netplan_tmp=$(mktemp) || return 1
  cat >"$netplan_tmp" <<EOL
network:
  version: 2
  renderer: $renderer
  ethernets:
    $network_device:
      addresses: [$static_ip_address/$net_mask]
      routes:
        - to: default
          via: $gateway
      nameservers:
        addresses: [$dns_addresses]
EOL

  if ! sudo cp "$netplan_tmp" "$NETPLAN_CONFIG"; then
    echo "Error: Failed to write $NETPLAN_CONFIG."
    restore_netplan_config "$netplan_backup" || true
    print_file_restore_hint "$netplan_backup" "$NETPLAN_CONFIG"
    rm -f "$netplan_tmp"
    return 1
  fi
  rm -f "$netplan_tmp"

  if ! sudo chmod 600 "$NETPLAN_CONFIG"; then
    echo "Error: Failed to set permissions on $NETPLAN_CONFIG."
    restore_netplan_config "$netplan_backup" || true
    print_file_restore_hint "$netplan_backup" "$NETPLAN_CONFIG"
    return 1
  fi

  if ! sudo netplan generate; then
    echo "Error: Failed to generate Netplan configuration."
    restore_netplan_config "$netplan_backup" || true
    print_file_restore_hint "$netplan_backup" "$NETPLAN_CONFIG"
    return 1
  fi

  if ! netplan_apply_config "$netplan_backup"; then
    return 1
  fi

  echo "Static IP address configuration completed for $network_device."
  ip -brief address show dev "$network_device" || true
}

revert_static_ip() {
  clear
  echo "Revert Static IP to DHCP"
  echo "========================================"

  if [[ ! -t 0 ]]; then
    echo "Error: an interactive terminal is required for network changes."
    return 1
  fi

  if ! select_netplan_config; then
    return 1
  fi

  if [ ! -f "$NETPLAN_CONFIG" ]; then
    echo "No Netplan configuration found at $NETPLAN_CONFIG"
    echo "Nothing to revert."
    return 1
  fi

  echo "This will write a DHCP configuration to $NETPLAN_CONFIG."
  echo "Changing the server IP can disconnect SSH. Keep this session open."
  read -rp "Do you want to proceed? (y/N): " confirm_revert || exit_on_closed_input

  if [[ ! "$confirm_revert" =~ ^[Yy]$ ]]; then
    echo "Revert cancelled."
    return 1
  fi

  local device_info network_device
  device_info=$(sudo ifconfig -a 2>/dev/null || ip -brief link show)
  echo "Available network devices:"
  echo "$device_info"

  while true; do
    read -rp "Enter the network device name to configure DHCP (e.g., enp5s0): " network_device || exit_on_closed_input
    if [ -n "$network_device" ] && ip -o link show dev "$network_device" >/dev/null 2>&1; then
      break
    fi
    echo "Error: '$network_device' is not a valid network device."
  done

  local netplan_backup
  netplan_backup=$(create_netplan_backup) || {
    echo "Error: Failed to back up $NETPLAN_CONFIG."
    return 1
  }
  echo "Backup created: $netplan_backup"

  local renderer
  renderer=$(detect_netplan_renderer)
  if [ "$renderer" = "NetworkManager" ]; then
    echo "Using the saved NetworkManager renderer."
  else
    echo "Using the saved networkd renderer (systemd-networkd)."
  fi
  if ! confirm_netplan_renderer "$renderer" "$network_device"; then
    echo "Revert cancelled."
    return 1
  fi

  local netplan_tmp
  netplan_tmp=$(mktemp) || return 1
  cat >"$netplan_tmp" <<EOL
network:
  version: 2
  renderer: $renderer
  ethernets:
    $network_device:
      dhcp4: true
      dhcp6: false
EOL

  if ! sudo cp "$netplan_tmp" "$NETPLAN_CONFIG"; then
    echo "Error: Failed to write $NETPLAN_CONFIG."
    restore_netplan_config "$netplan_backup" || true
    print_file_restore_hint "$netplan_backup" "$NETPLAN_CONFIG"
    rm -f "$netplan_tmp"
    return 1
  fi
  rm -f "$netplan_tmp"

  if ! sudo chmod 600 "$NETPLAN_CONFIG"; then
    echo "Error: Failed to set permissions on $NETPLAN_CONFIG."
    restore_netplan_config "$netplan_backup" || true
    print_file_restore_hint "$netplan_backup" "$NETPLAN_CONFIG"
    return 1
  fi

  if ! sudo netplan generate; then
    echo "Error: Failed to generate Netplan configuration."
    restore_netplan_config "$netplan_backup" || true
    print_file_restore_hint "$netplan_backup" "$NETPLAN_CONFIG"
    return 1
  fi

  echo "Applying DHCP configuration..."
  if ! netplan_apply_config "$netplan_backup"; then
    return 1
  fi

  echo
  echo "Successfully reverted to DHCP configuration."
  echo "Network device '$network_device' will now obtain an IP address automatically."
}

# ==============================================================================
# Main
# ==============================================================================

if ! check_sudo_privileges; then
  echo "Error: sudo validation failed. Exiting."
  exit 1
fi

while true; do
  show_menu
  read -rp "Press Enter to continue..." || exit_on_closed_input
done
