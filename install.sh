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

SCRIPT_VERSION="3.1.0"
SCRIPT_URL="https://raw.githubusercontent.com/Decaded/install-script/refs/heads/main/install.sh"

SSH_CONFIG="/etc/ssh/sshd_config"
SSH_BACKUP_PATTERN="/etc/ssh/sshd_config_decoscript.backup.*"
NETPLAN_CONFIG="/etc/netplan/01-network-manager-all.yaml"
NGINX_DEFAULT_SITE="/etc/nginx/sites-available/default"
NGINX_CERT_DIR="/etc/nginx/cert"
WEB_ROOT="/var/www/html"
OPENVPN_SERVER_CONFIG="/etc/openvpn/server.conf"
OPENVPN_EASYRSA_DIR="/etc/openvpn/easy-rsa"
OPENVPN_CLIENT_DIR="/etc/openvpn/client-configs"
OPENVPN_CRL="/etc/openvpn/crl.pem"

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
  if ! sudo -n true; then
    echo "You need sudo privilege to run this script."
    exit 1
  fi
}

validate_port() {
  local port="$1"
  if ! [[ "$port" =~ ^[0-9]+$ ]] || ((10#$port < 1 || 10#$port > 65535)); then
    echo "Error: Invalid port number. Please enter a valid numeric port between 1 and 65535."
    return 1
  fi
  return 0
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

# ==============================================================================
# Menu and Routing
# ==============================================================================

show_menu() {
  clear
  echo "╔════════════════════════════════════════════════════════╗"
  echo "║   Server Configuration Script v$SCRIPT_VERSION"
  echo "║   Running as: $USER"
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
  read -rp "Enter your choice: " choice
  case $choice in
  1) install_essential_apps ;;
  2) install_web_server_menu ;;
  3) install_nvm ;;
  4) enable_passwordless_sudo "$USER" ;;
  5) setup_ssh_key_authentication ;;
  6) configure_static_ip ;;
  7) configure_fail2ban ;;
  8) openvpn_menu ;;
  r|R) revert_static_ip ;;
  u|U) check_for_updates ;;
  9)
    if has_ssh_config_backup; then
      restore_ssh_config
    else
      echo "Invalid choice. Please select a valid option."
      show_menu
    fi
    ;;
  0)
    clear
    read -rp "Do you want to remove the 'install.sh' script file? (Y/n): " delete_script
    if [[ "$delete_script" =~ ^[Yy]$ || "$delete_script" == "" ]]; then
      echo "Deleting the script file..."
      rm "$0"
    else
      echo
      echo "You chose to keep the script file."
      echo "You can remove this script manually using 'rm install.sh'"
    fi
    echo
    echo "Exiting. Goodbye!"
    exit
    ;;
  *)
    echo "Invalid choice. Please select a valid option."
    show_menu
    ;;
  esac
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
  if [ "$remote_version" != "$SCRIPT_VERSION" ]; then
    echo "================================"
    echo "  UPDATE AVAILABLE!"
    echo "================================"
    echo "Current version:  $SCRIPT_VERSION"
    echo "Latest version:   $remote_version"
    echo
    read -rp "Would you like to update now? (y/N): " update_choice
    
    if [[ "$update_choice" =~ ^[Yy]$ ]]; then
      update_script
    else
      echo "Update skipped. You can update later by selecting option 'u' from the menu."
    fi
  else
    echo "You are running the latest version ($SCRIPT_VERSION)"
    echo "No update needed."
  fi
  
  echo
  read -rp "Press Enter to return to menu..."
  return 0
}

# Function to update the script
update_script() {
  echo
  echo "Downloading latest version..."
  local temp_script="/tmp/install_sh_update_$$"
  
  if curl -fsSL --max-time 10 -o "$temp_script" "$SCRIPT_URL" 2>/dev/null; then
    # Verify the download
    if [ -f "$temp_script" ] && [ -s "$temp_script" ]; then
      chmod +x "$temp_script"
      
      # Backup current script and remove execute permissions from backup
      if cp "$0" "${0}.backup" 2>/dev/null; then
        chmod -x "${0}.backup" 2>/dev/null || true
      fi
      
      # Replace with new version
      mv "$temp_script" "$0"
      
      echo "✓ Script updated successfully!"
      echo "  Backup saved as: ${0}.backup"
      echo
      echo "Please run the script again to use the new version."
      echo "Exiting..."
      exit 0
    else
      echo "Error: Downloaded file is empty or invalid."
      rm -f "$temp_script" 2>/dev/null
      return 1
    fi
  else
    echo "Error: Failed to download update."
    rm -f "$temp_script" 2>/dev/null
    return 1
  fi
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
    if ! curl -sSL https://install.pi-hole.net | bash; then
      echo "Error: Failed to install Pi-hole. Please check your internet connection and try again."
      return
    fi
  fi

  if [ ${#selected_packages[@]} -gt 0 ]; then
    echo "Installing selected apps: ${selected_packages[*]}"
    if ! apt_install "${selected_packages[@]}"; then
      echo "Error: Failed to install some or all of the selected apps. Please check your internet connection and try again."
      return
    fi
  fi

  if $configure_firewalld; then
    configure_firewall
  fi

  if $configure_fail2ban_after_install; then
    configure_fail2ban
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
# firewalld uses the nftables backend by default on Debian/Armbian, so if the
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
  echo "Error: this kernel does not provide working netfilter (nftables) support,"
  echo "so firewalld cannot be started."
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

  # Verify the kernel can actually run a netfilter backend before we try, so we
  # can give a clear recommendation instead of a cryptic startup failure.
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

add_firewalld_port() {
  local port="$1"
  local proto="${2:-tcp}"
  local proto_label
  proto_label=$(echo "$proto" | tr '[:lower:]' '[:upper:]')

  if is_firewalld_running; then
    if sudo firewall-cmd --permanent --zone=public --query-port="$port/$proto" >/dev/null 2>&1; then
      echo "Port $port [$proto_label] is already open. Skipping."
      return 0
    fi

    echo "Opening port $port [$proto_label]..."
    sudo firewall-cmd --permanent --zone=public --add-port="$port/$proto"
    return $?
  fi

  if ! command_exists firewall-offline-cmd; then
    echo "Error: firewalld is not running and firewall-offline-cmd is not available."
    return 1
  fi

  if sudo firewall-offline-cmd --zone=public --query-port="$port/$proto" >/dev/null 2>&1; then
    echo "Port $port [$proto_label] is already open. Skipping."
    return 0
  fi

  echo "Firewalld is not running. Opening port $port [$proto_label] in the offline configuration..."
  sudo firewall-offline-cmd --zone=public --add-port="$port/$proto"
}

add_firewalld_tcp_port() {
  add_firewalld_port "$1" tcp
}

configure_firewalld_ports() {
  local firewalld_was_running=false
  local port

  if ! ensure_firewalld_installed; then
    echo "Firewalld is not installed. Skipping."
    return 0
  fi

  if is_firewalld_running; then
    firewalld_was_running=true
  fi

  for port in "$@"; do
    if ! add_firewalld_tcp_port "$port"; then
      echo "Warning: Failed to open port $port [TCP]."
    fi
  done

  if $firewalld_was_running; then
    echo "Reload configuration..."
    sudo firewall-cmd --reload
  else
    echo "Firewalld is not running. Rules were saved and will apply when it starts."
  fi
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
    echo "Invalid port input. Exiting."
    exit 1
  fi

  firewalld_was_running=false
  if is_firewalld_running; then
    firewalld_was_running=true
  fi

  if ! add_firewalld_tcp_port "$sshPort"; then
    echo "Error: Failed to open firewall port."
    exit 1
  fi

  if $firewalld_was_running; then
    echo "Reload configuration..."
    if ! sudo firewall-cmd --reload; then
      echo "Error: Failed to reload firewall configuration."
      exit 1
    fi
  else
    if ! start_firewalld; then
      exit 1
    fi
  fi

  echo
}

# ==============================================================================
# SSH
# ==============================================================================

setup_ssh_key_authentication() {
  clear

  # Check if SSH service is installed
  if ! package_installed openssh-server; then
    echo "SSH service (openssh-server) is not installed."

    # Ask the user if they want to install SSH service
    read -rp "Do you want to install SSH service? (Y/n): " install_ssh_service

    if [[ "$install_ssh_service" =~ ^[Yy]$ || "$install_ssh_service" == "" ]]; then
      if ! apt_install openssh-server; then
        echo "Error: Failed to install openssh-server."
        return
      fi
    else
      echo "SSH service will not be installed. Returning to the main menu."
      return
    fi
  fi

  clear
  
  # Backup with max 5 kept
  local max_backups=5
  local backup_name
  backup_name="${SSH_CONFIG}_decoscript.backup.$(date +%Y%m%d%H%M%S)"

  # Create a backup of the sshd_config file
  sudo cp "$SSH_CONFIG" "$backup_name"
  echo "Backup created: $backup_name"

  # Clean old backups, keep only the most recent $max_backups
  local backup_count
  backup_count=$(find /etc/ssh -maxdepth 1 -name "sshd_config_decoscript.backup.*" 2>/dev/null | wc -l)
  if [ "$backup_count" -gt "$max_backups" ]; then
    echo "Cleaning old backups (keeping $max_backups most recent)..."
    find /etc/ssh -maxdepth 1 -name "sshd_config_decoscript.backup.*" -printf "%T@ %p\n" 2>/dev/null |
      sort -rn |
      tail -n +$((max_backups + 1)) |
      cut -d' ' -f2- |
      xargs -r sudo rm -f
  fi

  echo "#######################################################"
  echo "SSH configuration"
  echo "Backup was made to '$backup_name'."
  echo "You can restore it using restore function in this script."
  echo "Please provide your public key below."
  echo "#######################################################"

  # Read the user-provided public key and save it to a variable
  IFS= read -r ssh_public_key

  # Create the ~/.ssh directory if it doesn't exist
  mkdir -p "$HOME/.ssh"

  authorized_keys_file="$HOME/.ssh/authorized_keys"

  # Check if the authorized_keys file exists and the key is not already present
  if [ -f "$authorized_keys_file" ] && ! grep -q "$ssh_public_key" "$authorized_keys_file"; then
    if ! echo "$ssh_public_key" >>"$authorized_keys_file"; then
      echo "Error: Failed to save the public key to authorized_keys file."
      exit 1
    fi
    echo
    echo "Public key added to authorized_keys."
  elif [ ! -f "$authorized_keys_file" ]; then
    echo "Creating authorized_keys file..."
    if ! echo "$ssh_public_key" >"$authorized_keys_file"; then
      echo "Error: Failed to create authorized_keys file."
      exit 1
    fi
    echo
    echo "Public key added to authorized_keys."
  else
    echo
    echo "The provided public key is already present in authorized_keys. No changes were made."
  fi

  # Enable key-based authentication and disable password-based authentication for SSH
  sudo sed -i 's/^#PasswordAuthentication yes/PasswordAuthentication no/' "$SSH_CONFIG"
  sudo sed -i 's/^PasswordAuthentication yes/PasswordAuthentication no/' "$SSH_CONFIG"
  sudo sed -i 's/^#PubkeyAuthentication yes/PubkeyAuthentication yes/' "$SSH_CONFIG"
  sudo sed -i 's/^#PubkeyAuthentication no/PubkeyAuthentication yes/' "$SSH_CONFIG"
  sudo sed -i 's/^PubkeyAuthentication no/PubkeyAuthentication yes/' "$SSH_CONFIG"

  # Restart the SSH service for changes to take effect
  if ! sudo service ssh restart; then
    echo "Error: Failed to restart the SSH service."
    exit 1
  fi

  echo "SSH key-based authentication has been enabled, and password-based authentication has been disabled."

  echo "#######################################################"
  echo
}

restore_ssh_config() {
  clear

  local backup
  backup=$(latest_ssh_config_backup)

  if [ -z "$backup" ]; then
    echo "Error: No backup files found matching $SSH_BACKUP_PATTERN"
    return
  fi

  echo "Found backup: $backup"
  read -rp "Do you want to restore SSH configuration from this backup? (y/N): " confirm_restore

  if [[ ! "$confirm_restore" =~ ^[Yy]$ ]]; then
    echo "Restore cancelled."
    return
  fi

  echo "Restoring SSH configuration..."
  if ! sudo cp "$backup" "$SSH_CONFIG"; then
    echo "Error: Failed to restore SSH configuration."
    exit 1
  fi

  if ! sudo service ssh restart; then
    echo "Error: Failed to restart the SSH service."
    exit 1
  fi

  echo "SSH configuration has been restored."

  read -rp "Do you want to keep the backup file? (Y/n): " keep_backup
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

  if sudo grep -qE "^\s*$username\s+ALL=\(ALL\) NOPASSWD:ALL\s*$" /etc/sudoers; then
    echo "Passwordless sudo access is already enabled for '$username'."
  else
    echo -n "Do you really want to enable passwordless sudo access for '$username'? (y/n): "
    read -r enable_sudo_option

    if [[ "$enable_sudo_option" =~ ^[Yy]$ ]]; then
      # Append to /etc/sudoers using echo and sudo
      if ! echo "$username ALL=(ALL) NOPASSWD:ALL" | sudo EDITOR='tee -a' visudo; then
        echo "Error: Failed to enable passwordless sudo access."
        exit 1
      fi
      echo "Passwordless sudo access has been enabled for '$username'."
      echo "Please log out and log back in for the changes to take effect."
    else
      echo "Passwordless sudo access will not be enabled."
    fi
  fi
  echo
}

# ==============================================================================
# Web Server
# ==============================================================================

# Function to show web server installation menu
install_web_server_menu() {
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
  read -rp "Enter your choice: " web_choice
  
  case $web_choice in
    1) install_lemp_stack ;;
    2) install_nginx_php ;;
    3) install_nginx_only ;;
    0) return ;;
    *)
      echo "Invalid choice."
      sleep 2
      install_web_server_menu
      ;;
  esac
}

# Function to install LEMP stack
install_lemp_stack() {
  clear
  echo "Installing LEMP Stack (NGINX + MySQL + PHP)..."
  echo
  
  # Install NGINX
  install_nginx_base
  
  # Install MySQL
  echo
  echo "Installing MySQL Server..."
  sudo apt install mysql-server -y
  
  # Secure MySQL installation prompt
  echo
  echo "MySQL installed. It's recommended to run mysql_secure_installation."
  read -rp "Do you want to run mysql_secure_installation now? (Y/n): " run_secure
  
  if [[ "$run_secure" =~ ^[Nn]$ ]]; then
    echo "You can run 'sudo mysql_secure_installation' manually later."
  else
    sudo mysql_secure_installation
  fi
  
  # Install PHP
  echo
  install_php_with_extensions
  
  # Configure NGINX for PHP
  configure_nginx_php
  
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
  read -rp "Press Enter to continue..."
}

# Function to install NGINX + PHP
install_nginx_php() {
  clear
  echo "Installing NGINX + PHP..."
  echo
  
  install_nginx_base
  echo
  install_php_with_extensions
  configure_nginx_php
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
  read -rp "Press Enter to continue..."
}

# Function to install NGINX only
install_nginx_only() {
  clear
  echo "Installing NGINX only..."
  echo
  
  install_nginx_base
  configure_nginx_static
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
  read -rp "Press Enter to continue..."
}

# Helper: Install NGINX base
install_nginx_base() {
  if dpkg -l | grep -q "^ii.*nginx"; then
    echo "NGINX is already installed."
  else
    echo "Installing NGINX..."
    sudo apt install nginx -y
  fi
  
  # Remove apache2 if it exists
  if dpkg -l | grep -q "^ii.*apache2"; then
    echo "Apache2 detected. Removing to avoid conflicts..."
    sudo systemctl stop apache2 2>/dev/null || true
    sudo apt remove --purge apache2 apache2-utils apache2-bin apache2.2-common -y
    sudo apt autoremove -y
  fi
  
  # Ensure NGINX is enabled and started
  sudo systemctl enable nginx
  sudo systemctl start nginx
}

# Helper: Install PHP with common extensions
install_php_with_extensions() {
  echo "Detecting latest available PHP version..."
  local php_versions=(8.4 8.3 8.2 8.1 8.0)
  local php_version=""
  
  for ver in "${php_versions[@]}"; do
    if apt-cache policy "php$ver" 2>/dev/null | grep -q 'Candidate:'; then
      php_version="$ver"
      break
    fi
  done
  
  if [ -z "$php_version" ]; then
    echo "Using default PHP packages..."
    sudo apt install php php-fpm php-mysql php-cli php-common php-curl php-gd php-mbstring php-xml php-zip -y
  else
    echo "Installing PHP $php_version with extensions..."
    sudo apt install "php$php_version" "php$php_version-fpm" "php$php_version-mysql" \
      "php$php_version-cli" "php$php_version-common" "php$php_version-curl" \
      "php$php_version-gd" "php$php_version-mbstring" "php$php_version-xml" \
      "php$php_version-zip" -y
  fi
  
  # Enable and start PHP-FPM
  sudo systemctl enable php*-fpm
  sudo systemctl start php*-fpm
}

backup_nginx_default_site() {
  if [ -f "$NGINX_DEFAULT_SITE" ]; then
    sudo cp "$NGINX_DEFAULT_SITE" "${NGINX_DEFAULT_SITE}.backup"
  fi
}

# Helper: Configure NGINX for PHP
configure_nginx_php() {
  echo
  echo "Configuring NGINX for PHP..."
  
  # Backup default config
  backup_nginx_default_site
  
  # Detect PHP-FPM socket
  local php_socket
  php_socket=$(find /run/php -maxdepth 1 -name "php*-fpm.sock" -print -quit 2>/dev/null)

  if [ -z "$php_socket" ]; then
    echo "Warning: Could not detect PHP-FPM socket. Using default."
    php_socket="/run/php/php-fpm.sock"
  fi
  
  # Create a working default config
  sudo tee "$NGINX_DEFAULT_SITE" >/dev/null <<EOF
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

  # Test and reload NGINX
  if sudo nginx -t 2>/dev/null; then
    sudo systemctl reload nginx
    echo "NGINX configured for PHP successfully."
  else
    echo "Warning: NGINX configuration test failed. Please check manually."
  fi
  
  # Create a test PHP file
  echo "<?php phpinfo(); ?>" | sudo tee "$WEB_ROOT/info.php" >/dev/null
  echo
  echo "Test PHP installation: http://your-server-ip/info.php"
  echo "Remember to delete $WEB_ROOT/info.php after testing!"
}

# Helper: Configure NGINX for static files only
configure_nginx_static() {
  echo
  echo "Configuring NGINX for static content..."
  
  # Backup default config
  backup_nginx_default_site
  
  # Create a clean static config
  sudo tee "$NGINX_DEFAULT_SITE" >/dev/null <<EOF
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

  # Test and reload NGINX
  if sudo nginx -t 2>/dev/null; then
    sudo systemctl reload nginx
    echo "NGINX configured successfully."
  else
    echo "Warning: NGINX configuration test failed. Please check manually."
  fi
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
  
  # Ensure web root exists with correct permissions
  if [ ! -d "$WEB_ROOT" ]; then
    sudo mkdir -p "$WEB_ROOT"
  fi
  sudo chown -R www-data:www-data "$WEB_ROOT"
  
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
  configure_firewalld_ports 80 443
  
  echo "Setup complete!"
}

# ==============================================================================
# NVM
# ==============================================================================

install_nvm() {
  clear
  # Using master branch to always get latest NVM
  curl -o- https://raw.githubusercontent.com/nvm-sh/nvm/master/install.sh | bash
  export NVM_DIR="$HOME/.nvm"
  # shellcheck source=/dev/null
  [ -s "$NVM_DIR/nvm.sh" ] && \. "$NVM_DIR/nvm.sh"
  # shellcheck source=/dev/null
  [ -s "$NVM_DIR/bash_completion" ] && \. "$NVM_DIR/bash_completion"
  
  echo "Fetching available NodeJS versions (showing latest 20)..."
  nvm ls-remote | tail -20
  echo
  echo "Above you can see a list of the latest available NodeJS versions."
  echo "Choose NodeJS version to install (e.g., 18.17.0):"
  read -r versionToInstall
  
  if [ -n "$versionToInstall" ]; then
    nvm install "$versionToInstall"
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

configure_fail2ban() {
  clear
  echo "Choose the Fail2ban configuration to use:"
  echo "1) Default configuration"
  echo "2) User custom configuration (provide link)"

  # Read user input
  read -rp "Enter your choice (1/2): " fail2ban_config_choice

  echo "Installing Fail2ban..."
  apt_install fail2ban

  case $fail2ban_config_choice in
  1)
    echo "Using default Fail2ban configuration."
    ;;
  2)
    read -rp "Enter the URL of the user custom configuration: " fail2ban_custom_config_url

    # Check if the URL is valid and accessible
    if wget --spider "$fail2ban_custom_config_url" 2>/dev/null; then
      sudo wget -O /etc/fail2ban/jail.local "$fail2ban_custom_config_url"
      echo "User custom Fail2ban configuration applied."
    else
      echo "Warning: Invalid URL or unable to reach the URL. Using the default configuration."
    fi
    ;;
  *)
    echo "Invalid choice. Using the default configuration."
    ;;
  esac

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
    read -rp "Enter your choice: " openvpn_choice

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
  read -rp "Press Enter to return to the OpenVPN menu..."
}

openvpn_usage_guide() {
  clear
  echo "OpenVPN usage guide"
  echo
  echo "The VPN is split tunnel. Your internet keeps using the normal route."
  echo "The OS chooses the path by destination address."
  echo
  echo "1. SSH to this server over the VPN"
  echo "   ssh $USER@10.8.0.1"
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
      return 0
    fi

    if $firewalld_was_running && ! sudo firewall-cmd --reload >/dev/null; then
      echo "Warning: failed to reload firewalld. The new port rule may not be active yet."
    fi
    return 0
  fi

  if command_exists iptables; then
    if ! sudo iptables -C INPUT -p "$proto" --dport "$port" -j ACCEPT >/dev/null 2>&1; then
      if ! sudo iptables -I INPUT 1 -p "$proto" --dport "$port" -j ACCEPT; then
        echo "Warning: failed to add iptables rule for $proto port $port."
        return 0
      fi
      echo "iptables rule added for $proto port $port."
    fi
    openvpn_persist_iptables
    return 0
  fi

  echo "No supported firewall tool found. Open $proto port $port manually on this server."
}

openvpn_remove_firewall_port() {
  local port="$1"
  local proto="$2"
  local firewalld_was_running=false

  if command_exists firewall-cmd; then
    if is_firewalld_running; then
      firewalld_was_running=true
    else
      if ! command_exists firewall-offline-cmd; then
        return 0
      fi
      if sudo firewall-offline-cmd --zone=public --query-port="$port/$proto" >/dev/null 2>&1; then
        sudo firewall-offline-cmd --zone=public --remove-port="$port/$proto" >/dev/null
        echo "Closed old OpenVPN port $proto/$port."
      fi
      return 0
    fi

    if sudo firewall-cmd --permanent --zone=public --query-port="$port/$proto" >/dev/null 2>&1; then
      sudo firewall-cmd --permanent --zone=public --remove-port="$port/$proto" >/dev/null
      echo "Closed old OpenVPN port $proto/$port."
      if ! sudo firewall-cmd --reload >/dev/null; then
        echo "Warning: failed to reload firewalld after removing the old port rule."
      fi
    fi
    return 0
  fi

  if command_exists iptables; then
    if sudo iptables -C INPUT -p "$proto" --dport "$port" -j ACCEPT >/dev/null 2>&1; then
      sudo iptables -D INPUT -p "$proto" --dport "$port" -j ACCEPT
      echo "Removed old iptables rule for $proto port $port."
      openvpn_persist_iptables
    fi
  fi
}

openvpn_drop_user() {
  if [ -n "$USER" ] && id -u "$USER" >/dev/null 2>&1; then
    echo "$USER"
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

  if [ -f "$OPENVPN_SERVER_CONFIG" ]; then
    local backup_name="${OPENVPN_SERVER_CONFIG}.decoscript.backup.$(date +%Y%m%d%H%M%S)"
    local replace_config

    old_port=$(openvpn_config_value port)
    old_proto=$(openvpn_config_value proto)

    read -rp "An existing server configuration was found. Replace it? (y/N): " replace_config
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

  sudo tee "$OPENVPN_SERVER_CONFIG" >/dev/null <<EOF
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

  if [ -n "$openvpn_user" ] && [ -n "$openvpn_group" ]; then
    echo "user $openvpn_user" | sudo tee -a "$OPENVPN_SERVER_CONFIG" >/dev/null
    echo "group $openvpn_group" | sudo tee -a "$OPENVPN_SERVER_CONFIG" >/dev/null
  else
    echo "Warning: no unprivileged user and group found. OpenVPN will run as root."
  fi

  if [ "$openvpn_proto" = "udp" ]; then
    echo "explicit-exit-notify 1" | sudo tee -a "$OPENVPN_SERVER_CONFIG" >/dev/null
  fi

  if $push_lan_route; then
    echo "push \"route $lan_network\"" | sudo tee -a "$OPENVPN_SERVER_CONFIG" >/dev/null
    echo "net.ipv4.ip_forward=1" | sudo tee /etc/sysctl.d/99-decoscript-openvpn.conf >/dev/null
    sudo sysctl -w net.ipv4.ip_forward=1 >/dev/null
    echo "IP forwarding enabled for the pushed LAN route."
    echo "Your LAN router must route 10.8.0.0/24 back to this server."
  elif [ -f /etc/sysctl.d/99-decoscript-openvpn.conf ]; then
    sudo rm -f /etc/sysctl.d/99-decoscript-openvpn.conf
    sudo sysctl -w net.ipv4.ip_forward=0 >/dev/null
    echo "Removed the IPv4 forwarding setting from the previous setup."
  fi

  if sudo test -f "$OPENVPN_CRL"; then
    echo "crl-verify $OPENVPN_CRL" | sudo tee -a "$OPENVPN_SERVER_CONFIG" >/dev/null
  fi

  sudo chown root:root "$OPENVPN_SERVER_CONFIG"
  sudo chmod 644 "$OPENVPN_SERVER_CONFIG"

  echo "Enabling and starting openvpn@server..."
  sudo systemctl enable openvpn@server >/dev/null 2>&1
  if ! sudo systemctl restart openvpn@server; then
    echo "Error: OpenVPN failed to start."
    sudo journalctl -xeu openvpn@server --no-pager | tail -n 20
    return 1
  fi

  openvpn_open_firewall_port "$openvpn_port" "$openvpn_proto"

  if [ -n "$old_port" ] && [ -n "$old_proto" ] &&
    { [ "$old_port" != "$openvpn_port" ] || [ "$old_proto" != "$openvpn_proto" ]; }; then
    openvpn_remove_firewall_port "$old_port" "$old_proto"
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

  if [ -z "$server_address" ]; then
    echo "Error: server address is required."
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

  sudo mkdir -p "$OPENVPN_CLIENT_DIR"
  sudo sh -c 'umask 077; tee "$1" >/dev/null' sh "$client_config" <<EOF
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

  local owner_group
  owner_group=$(id -gn "$USER")
  sudo chown "$USER:$owner_group" "$client_config"
  sudo chmod 600 "$client_config"

  echo
  echo "Client bundle created: $client_config"
  echo "Copy it to your client device, for example:"
  echo "  scp $USER@<server>:$client_config ./$client_name.ovpn"
  echo "Keep this file private. It contains the client private key."
  echo "On Ubuntu NetworkManager, set IPv4 Method to Automatic (VPN) addresses only after import."
  echo "A fresh import otherwise adds a default route through the tunnel and removes normal internet access."
  echo
  echo "Using the VPN:"
  echo "  SSH to this server: ssh $USER@10.8.0.1"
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

create_netplan_backup() {
  local backup_dir="/etc/netplan/backups_decoscript"
  local backup_timestamp

  if [ ! -d "$backup_dir" ]; then
    sudo mkdir -p "$backup_dir"
  fi

  backup_timestamp=$(date +%Y%m%d%H%M%S)
  sudo cp "$NETPLAN_CONFIG" "$backup_dir/01-network-manager-all.yaml.$backup_timestamp"
  echo "Backup created: $backup_dir/01-network-manager-all.yaml.$backup_timestamp"
}

detect_netplan_renderer() {
  if systemctl is-active --quiet NetworkManager 2>/dev/null; then
    echo "NetworkManager"
  else
    echo "networkd"
  fi
}

configure_static_ip() {
  clear
  echo "Configuring a static IP address using Netplan."

  # Check if Netplan is installed, and if not, install it
  if ! command_exists netplan; then
    echo "Netplan is not installed. Installing..."
    apt_install netplan.io
  fi

  # Check if ifconfig is installed, and if not, install it
  if ! command_exists ifconfig; then
    echo "Ifconfig (net-tools) is not installed. Installing..."
    apt_install net-tools
  fi

  # Get network device information from 'ifconfig -a'
  device_info=$(sudo ifconfig -a)

  # Display available network devices
  echo "Available network devices:"
  echo "$device_info"

  # Prompt the user to enter the desired network device
  read -rp "Enter the network device name (e.g., enp5s0): " network_device

  # Check if the selected device exists in the device information
  if ! echo "$device_info" | grep -q "$network_device:"; then
    echo "Error: The selected network device '$network_device' does not exist. Please enter a valid device name."
    return
  fi

  # Prompt the user for IP address, net mask, gateway, and DNS servers
  read -rp "Enter the static IP address (e.g., 192.168.1.100): " static_ip_address
  read -rp "Enter the CIDR prefix (e.g., 24): " net_mask
  read -rp "Enter the gateway (e.g., 192.168.1.1): " gateway
  read -rp "Enter DNS server 1 (e.g., 8.8.8.8): " dns_server_1
  read -rp "Enter DNS server 2 (optional, press Enter to skip): " dns_server_2

  # Check if any of the mandatory fields are empty
  if [ -z "$static_ip_address" ] || [ -z "$net_mask" ] || [ -z "$gateway" ] || [ -z "$dns_server_1" ]; then
    echo "Error: All mandatory fields must be filled. Aborting static IP configuration."
    return
  fi

  # Backup existing netplan configs before making changes
  if [ -f "$NETPLAN_CONFIG" ]; then
    create_netplan_backup
  fi

  # Determine renderer based on what's actually being used
  local renderer
  renderer=$(detect_netplan_renderer)
  if [ "$renderer" = "NetworkManager" ]; then
    echo "NetworkManager is active, using NetworkManager renderer."
  else
    echo "Using networkd renderer (systemd-networkd)."
  fi

  # Create a Netplan configuration file for the static IP address
  cat <<EOL | sudo tee "$NETPLAN_CONFIG" >/dev/null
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
        addresses: [$dns_server_1${dns_server_2:+, $dns_server_2}]
EOL

  # Set correct permissions (netplan requires 600 or 640)
  sudo chmod 600 "$NETPLAN_CONFIG"
  echo "Set netplan file permissions to 600 (owner read/write only)."

  # Apply the Netplan configuration
  sudo netplan apply

  echo "Static IP address configuration completed for $network_device."
}

# Function to revert static IP configuration to DHCP
revert_static_ip() {
  clear
  echo "Revert Static IP to DHCP"
  echo "========================================"
  
  # Check if the netplan file exists
  if [ ! -f "$NETPLAN_CONFIG" ]; then
    echo "No static IP configuration found at $NETPLAN_CONFIG"
    echo "Nothing to revert."
    return
  fi
  
  echo "This will remove the static IP configuration and revert to DHCP."
  echo "Current configuration file: $NETPLAN_CONFIG"
  echo
  read -rp "Do you want to proceed? (y/N): " confirm_revert
  
  if [[ ! "$confirm_revert" =~ ^[Yy]$ ]]; then
    echo "Revert cancelled."
    return
  fi
  
  # Get network device information
  if command_exists ifconfig; then
    device_info=$(sudo ifconfig -a)
    echo "Available network devices:"
    echo "$device_info"
  else
    echo "Available network devices:"
    ip -brief link show
  fi
  
  read -rp "Enter the network device name to configure DHCP (e.g., enp5s0): " network_device
  
  if [ -z "$network_device" ]; then
    echo "Error: Network device name is required."
    return
  fi
  
  create_netplan_backup
  
  # Determine renderer
  local renderer
  renderer=$(detect_netplan_renderer)
  if [ "$renderer" = "NetworkManager" ]; then
    echo "NetworkManager is active, using NetworkManager renderer."
  else
    echo "Using networkd renderer (systemd-networkd)."
  fi
  
  # Create DHCP configuration
  cat <<EOL | sudo tee "$NETPLAN_CONFIG" >/dev/null
network:
  version: 2
  renderer: $renderer
  ethernets:
    $network_device:
      dhcp4: true
      dhcp6: false
EOL

  # Set correct permissions
  sudo chmod 600 "$NETPLAN_CONFIG"
  
  # Apply the configuration
  echo "Applying DHCP configuration..."

  if sudo netplan apply; then
    echo
    echo "Successfully reverted to DHCP configuration."
    echo "Your network device '$network_device' will now obtain IP address automatically."
  else
    echo
    echo "Error: Failed to apply netplan configuration."
    echo "You can restore from the backup shown above."
  fi
}

# ==============================================================================
# Main
# ==============================================================================

check_sudo_privileges

while true; do
  show_menu
  read -rp "Press Enter to continue..."
done
