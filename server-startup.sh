#!/bin/bash
# Written by ATP on 2022-03-21
# Website: https://atpx.com
# Github: https://github.com/scenery/my-scripts

green(){ echo -e "\033[32m\033[01m$1\033[0m"; }
red(){ echo -e "\033[31m\033[01m$1\033[0m"; }
yellow(){ echo -e "\033[33m\033[01m$1\033[0m"; }
blue(){ echo -e "\033[34m\033[01m$1\033[0m"; }

confirm() {
    local prompt="${1:-Are you sure? (y/n, default y): }"
    local response
    while true; do
        read -rp "$prompt" response
        response=${response:-y}
        case "$response" in
            [Yy][Ee][Ss]|[Yy]) return 0 ;;
            [Nn][Oo]|[Nn]) return 1 ;;
            *) red "Invalid option. Please enter yes or no." ;;
        esac
    done
}

install_common_packages() {
    echo "Checking for common packages: vim wget mtr-tiny net-tools dnsutils"
    packages=(vim wget mtr-tiny net-tools dnsutils)
    to_install=()
    for pkg in "${packages[@]}"; do
        if ! dpkg -s "$pkg" &>/dev/null; then
            to_install+=("$pkg")
        fi
    done

    if [ ${#to_install[@]} -eq 0 ]; then
        yellow "All common packages are already installed."
        return
    fi

    echo "The following packages are missing: ${to_install[*]}"
    if confirm "Do you want to install them? (y/n, default y): "; then
        apt update && apt install -y "${to_install[@]}"
        if [ $? -eq 0 ]; then
            green "Common packages installed successfully."
        else
            red "Failed to install some common packages."
        fi
    else
        yellow "Installation cancelled."
        return
    fi
}

change_hostname() {
    echo
    echo "Current hostname: "
    cat /etc/hostname
    echo
    echo "Please note: "
    echo "1. The host name can only contain numbers 0-9, letters a-za-z, hyphens – and. Nothing else is allowed."
    echo "2. Hyphens are not allowed at the beginning and end of the host name."
    echo "3. Use lower case letters instead of upper case letters."
    echo
    read -p "Input a new hostname: " newhostname
    if [[ ! $newhostname =~ ^[a-z0-9][a-z0-9-]*(\.[a-z0-9][a-z0-9-]*)*$ ]]; then
        echo "Invalid hostname format. Please follow the rules."
        return
    fi

    hostnamectl set-hostname "$newhostname"
    echo "$newhostname" > /etc/hostname

    if grep -q "127.0.0.1" /etc/hosts; then
        sed -i "s/127.0.0.1.*/127.0.0.1   localhost $newhostname/" /etc/hosts
    else
        echo "127.0.0.1   localhost $newhostname" >> /etc/hosts
    fi
    if grep -q "::1" /etc/hosts; then
        sed -i "s/::1.*/::1         localhost ip6-localhost ip6-loopback $newhostname/" /etc/hosts
    fi

    green "Success, you will see the effect on the next session."
}

change_ssh_port() {
    while :; do
        echo
        read -rp "Please enter the SSH port [1024-65535, or 22]: " SSHPORT
        if [[ "$SSHPORT" =~ ^[0-9]+$ ]] && { [[ "$SSHPORT" -eq 22 ]] || [[ "$SSHPORT" -ge 1024 && "$SSHPORT" -le 65535 ]]; }; then
            if grep -qE "^\s*#?\s*Port\s+[0-9]+" /etc/ssh/sshd_config; then
                echo "You entered port: $SSHPORT"
                if confirm "Do you want to change the SSH port to $SSHPORT? (y/n, default y): "; then
                    sed -i -E "s|^\s*#?\s*Port\s+[0-9]+|Port $SSHPORT|" /etc/ssh/sshd_config
                    systemctl restart sshd.service
                    echo
                    green "The SSH port has been changed to $SSHPORT."
                    blue "Please login using the new port to test BEFORE ending this session."
                    break
                else
                    yellow "Change aborted by user."
                fi
            else
                yellow "No matching Port line found in sshd_config. Change aborted."
            fi
        else
            red "Invalid port: must be 22, or between 1024 and 65535."
        fi
    done
}

add_ssh_key() {
    echo "Enter your ed25519 public key:" 
    read -r pubkey
    if [[ "$pubkey" =~ ^ssh-ed25519\ [A-Za-z0-9+/=]{50,100}(\ [^[:space:]]+)?$ ]]; then
        mkdir -p /root/.ssh
        chmod 700 /root/.ssh
        echo "$pubkey" >> /root/.ssh/authorized_keys
        chmod 600 /root/.ssh/authorized_keys
        green "Public key added to /root/.ssh/authorized_keys"

        if confirm "Disable password authentication? (y/n, default y): "; then
            sed -i 's/^#\?PubkeyAuthentication.*$/PubkeyAuthentication yes/' /etc/ssh/sshd_config
            sed -i 's/^#\?PasswordAuthentication.*$/PasswordAuthentication no/' /etc/ssh/sshd_config
            systemctl restart sshd.service
            green "Password authentication disabled, PubkeyAuthentication enabled."
        else
            yellow "Password authentication left unchanged."
        fi
    else
        red "Invalid ed25519 public key format."
    fi
}

install_ufw() {
    if ! command -v ufw &>/dev/null; then
        green "Installing UFW..."
        apt update && apt install -y ufw
        if [ $? -ne 0 ]; then
            red "Failed to install UFW."
            return
        fi
        green "UFW installed."
    else
        yellow "UFW is already installed."
        ufw status verbose
        return
    fi

    echo "Setting default rules..."
    echo "  deny incoming"
    echo "  allow outgoing"
    if confirm "Apply default rules? (y/n, default y): "; then
        ufw default deny incoming
        ufw default allow outgoing
        green "Default rules applied."
    else
        yellow "No default rules applied."
        yellow "** You should set default rules first. **"
        return
    fi

    echo
    echo "You can specify which ports to allow through the firewall."
    echo "Examples:"
    echo "  - To allow both TCP and UDP for a port, just enter the port number:"
    echo "    22 443"
    echo "  - To allow only TCP or only UDP, specify the protocol:"
    echo "    53/udp 80/tcp"
    echo "Separate multiple ports with spaces."
    echo
    echo "Choose port opening mode:"
    echo "1) Open specified ports for all"
    echo "2) Open specified ports for target IP only"
    read -rp "Select an option [1/2]: " mode
    case "$mode" in
        1)
            read -rp "Enter ports to allow: " ports 
            client_ip="" ;;
        2)
            read -rp "Enter IP address to allow: " client_ip
            read -rp "Enter ports for $client_ip (e.g. 22 80/tcp): " ports ;;
        *)
            red "Invalid option. Please enter 1 or 2."; return ;;
    esac

    # Preprocess and validate ports
    local invalid_count=0
    declare -a rules=()
    for p in $ports; do
        if [[ "$p" =~ ^([0-9]+)(/([a-zA-Z]+))?$ ]]; then
            port="${BASH_REMATCH[1]}"
            proto="${BASH_REMATCH[3]}"
            if [ -n "$proto" ]; then
                proto_lower="${proto,,}"
                if [[ "$proto_lower" != "tcp" && "$proto_lower" != "udp" ]]; then
                    red "Invalid protocol in: $p"; invalid_count=$((invalid_count+1)); continue
                fi
            fi

            if [ -n "$client_ip" ]; then
                if [ -n "$proto" ]; then
                    rules+=("ufw allow from $client_ip to any port $port proto $proto_lower")
                else
                    rules+=("ufw allow from $client_ip to any port $port")
                fi
            else
                if [ -n "$proto" ]; then
                    rules+=("ufw allow ${port}/${proto_lower}")
                else
                    rules+=("ufw allow $port")
                fi
            fi
        else
            red "Invalid port format: $p"; invalid_count=$((invalid_count+1))
        fi
    done
    if [ $invalid_count -gt 0 ]; then
        red "Aborting due to invalid port entries."
        return
    fi

    echo
    echo "The following UFW rules will be added:"
    for rule in "${rules[@]}"; do
        echo "  $rule"
    done
    echo
    if confirm "Apply these rules? (y/n, default y): "; then
        for rule in "${rules[@]}"; do
            $rule
        done
        ufw enable
    else
        yellow "Configuration cancelled."
        return
    fi
}

keep_ssh_alive() {
    echo "Your 'sshd_config' file will be update to the following parameters:"
    echo "ClientAliveInterval 45"
    echo "ClientAliveCountMax 5"
    if confirm "Still continue?? (y/n, default y): "; then
        sed -i "/#TCPKeepAlive /c\TCPKeepAlive yes" /etc/ssh/sshd_config
        sed -i "/#ClientAliveInterval /c\ClientAliveInterval 45" /etc/ssh/sshd_config
        sed -i "/#ClientAliveCountMax /c\ClientAliveCountMax 5" /etc/ssh/sshd_config
        systemctl restart sshd.service
    else
        yellow "Configuration cancelled."
        return
    fi
}

optimize_tcp() {
    local bbr_conf="/etc/sysctl.d/99-tcp-bbr.conf"
    local buf_conf="/etc/sysctl.d/99-tcp-buffer.conf"

    mkdir -p /etc/sysctl.d

    # 1. Check and enable TCP BBR + fq qdisc
    local current_cc current_qdisc
    current_cc=$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null)
    current_qdisc=$(sysctl -n net.core.default_qdisc 2>/dev/null)

    if [[ "$current_cc" == "bbr" && "$current_qdisc" == "fq" ]]; then
        yellow "TCP BBR and fq qdisc are already enabled."
    else
        modprobe tcp_bbr 2>/dev/null || true
        if ! grep -qw "bbr" /proc/sys/net/ipv4/tcp_available_congestion_control 2>/dev/null; then
            red "Current kernel ($(uname -r)) does not support TCP BBR. Please upgrade the kernel first."
            return 1
        fi

        echo "Enabling TCP BBR and fq qdisc..."
        cat > "$bbr_conf" <<'EOF'
# Managed by optimize_tcp: BBR & Fair Queueing
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
EOF

        if ! sysctl -p "$bbr_conf" >/dev/null 2>&1; then
            red "Failed to apply $bbr_conf."
            return 1
        fi

        if [[ "$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null)" == "bbr" ]]; then
            green "TCP BBR has been successfully enabled."
        else
            red "Failed to enable TCP BBR."
            return 1
        fi
    fi

    # Apply fq immediately on the default egress interface
    if command -v tc >/dev/null 2>&1 && command -v ip >/dev/null 2>&1; then
        local default_iface
        default_iface=$(ip route show default 2>/dev/null | awk '/default/ {print $5; exit}')
        if [[ -n "$default_iface" ]]; then
            if ! tc qdisc show dev "$default_iface" 2>/dev/null | grep -q 'qdisc fq '; then
                if tc qdisc replace dev "$default_iface" root fq 2>/dev/null; then
                    green "Applied fq qdisc immediately on interface: $default_iface"
                else
                    yellow "Could not replace qdisc on $default_iface live; fq will take effect after reboot."
                fi
            fi
        fi
    fi

    # 2. Balanced TCP buffer tuning (throughput vs. retransmission)
    if ! confirm "Do you want to optimize TCP buffer settings? (y/n, default y): "; then
        yellow "Skipped TCP buffer optimization."
        return 0
    fi

    # Set tcp_adv_win_scale=2 only on kernels < 6.6 (deprecated in >= 6.6)
    local kernel_ver adv_win_scale_line=""
    kernel_ver=$(uname -r | grep -oE '^[0-9]+\.[0-9]+')
    if [[ -n "$kernel_ver" ]] && [[ "$(printf '%s\n6.6\n' "$kernel_ver" | sort -V | head -n 1)" != "6.6" ]]; then
        adv_win_scale_line="net.ipv4.tcp_adv_win_scale = 2"
    fi

    local mem_mb
    mem_mb=$(awk '/MemTotal/ {printf "%d", $2/1024}' /proc/meminfo)

    echo
    echo "Kernel: $(uname -r) | RAM: ${mem_mb}MB"
    echo
    echo "Choose a balanced profile (Throughput vs. Retransmission):"
    echo " 1)  8MB - Stability-first: low RTT (<80ms) or congested/lossy routes"
    echo " 2) 16MB - Balanced (recommended): general high-RTT (100-200ms) & low-RAM VPS"
    echo " 3) 24MB - Higher throughput: clean high-RTT routes (150-200ms)"
    echo " 4) 32MB - High-speed 1Gbps: low-loss high-RTT routes (160-200ms)"
    echo " 5) 48MB - Max throughput: clean links targeting full 1Gbps+ single-stream"
    echo " 6) Manual input (4M - 128M)"
    echo " 0) Cancel"
    echo
    read -rp "Choose an option [0-6]: " choice

    local max_mb max_bytes
    case "$choice" in
        1) max_mb=8 ;;
        2) max_mb=16 ;;
        3) max_mb=24 ;;
        4) max_mb=32 ;;
        5) max_mb=48 ;;
        6)
            while true; do
                read -rp "Enter max TCP buffer size (4M - 128M, e.g. 16M): " input
                if [[ "$input" =~ ^([0-9]+)[Mm]$ ]]; then
                    max_mb="${BASH_REMATCH[1]}"
                    if (( max_mb >= 4 && max_mb <= 128 )); then
                        break
                    fi
                fi
                echo "Invalid value. Enter a number between 4M and 128M."
            done
            ;;
        0) yellow "Cancelled TCP buffer optimization."; return 0 ;;
        *) red "Invalid selection."; return 1 ;;
    esac

    if (( mem_mb <= 1024 && max_mb > 32 )); then
        yellow "Note: ${max_mb}MB on ${mem_mb}MB RAM may increase retransmissions or hit tcp_mem pressure under high concurrency."
        if ! confirm "Continue anyway? (y/n): "; then
            yellow "Cancelled TCP buffer optimization."
            return 0
        fi
    fi

    max_bytes=$((max_mb * 1024 * 1024))

    echo "Writing configuration to: $buf_conf"
    {
        echo "# Managed by optimize_tcp: Balanced Throughput & Low-Retransmit (${max_mb}MB)"
        echo "net.ipv4.tcp_sack = 1"
        echo "net.ipv4.tcp_dsack = 1"
        echo "net.ipv4.tcp_timestamps = 1"
        echo "net.ipv4.tcp_window_scaling = 1"
        echo "net.ipv4.tcp_moderate_rcvbuf = 1"
        if [[ -n "$adv_win_scale_line" ]]; then
            echo "$adv_win_scale_line"
        fi
        echo "net.ipv4.tcp_mtu_probing = 1"
        echo "net.ipv4.tcp_slow_start_after_idle = 0"
        echo "net.ipv4.tcp_notsent_lowat = 131072"
        echo "net.ipv4.tcp_fastopen = 3"
        echo ""
        echo "net.core.netdev_max_backlog = 8192"
        echo "net.core.somaxconn = 4096"
        echo "net.ipv4.tcp_max_syn_backlog = 4096"
        echo ""
        echo "net.core.rmem_max = $max_bytes"
        echo "net.core.wmem_max = $max_bytes"
        echo "net.ipv4.tcp_rmem = 4096 131072 $max_bytes"
        echo "net.ipv4.tcp_wmem = 4096 65536 $max_bytes"
    } > "$buf_conf"

    if sysctl -p "$buf_conf"; then
        green "TCP buffer settings (${max_mb}MB) applied successfully."
    else
        red "Failed to apply TCP buffer settings."
        return 1
    fi
}

set_timezone() {
    echo "Current timezone: "
    timedatectl show --property=Timezone --value
    echo
    echo "Please choose a timezone:"
    echo "1. Asia/Singapore"
    echo "2. Asia/Hong_Kong"
    echo "3. Asia/Shanghai"
    echo "4. America/Los_Angeles"
    echo "5. UTC"
    echo "6. Manually input timezone (e.g., Europe/London, Europe/Berlin, etc.)"
    read -rp "Enter your choice [1-6]: " choice
    case $choice in
        1) timezone="Asia/Singapore" ;;
        2) timezone="Asia/Hong_Kong" ;;
        3) timezone="Asia/Shanghai" ;;
        4) timezone="America/Los_Angeles" ;;
        5) timezone="UTC" ;;
        6) 
            echo "Please enter a valid timezone, following the format: Region/City"
            echo "Refer: https://en.wikipedia.org/wiki/List_of_tz_database_time_zones"
            read -p "Enter the timezone: " timezone
            ;;
        *) echo "Invalid choice, please try again."; return 1 ;;
    esac

    timedatectl set-timezone "$timezone"
    green "Timezone has been successfully set to $timezone."
    timedatectl
}

enable_ntp() {
    echo "Current NTP status: "
    timedatectl show --property=NTP --value
    echo "Setting up NTP..."

    if ! dpkg -l | grep -q systemd-timesyncd; then
        apt install systemd-timesyncd -y
        green "systemd-timesyncd installed successfully."
    else
        yellow "systemd-timesyncd is already installed."
    fi

    sed -i 's/^#\?NTP=.*/NTP=time.cloudflare.com time.google.com/' /etc/systemd/timesyncd.conf
    sed -i 's/^#\?FallbackNTP=.*/FallbackNTP=time.windows.com time.apple.com 0.debian.pool.ntp.org 1.debian.pool.ntp.org/' /etc/systemd/timesyncd.conf

    systemctl restart systemd-timesyncd
    green "NTP servers have been configured."
    echo "Configured NTP servers:"
    grep -E '^NTP=|^FallbackNTP=' /etc/systemd/timesyncd.conf
}

set_journal_log_size() {
    local default_size="500M"
    echo "This will update the 'SystemMaxUse' parameter in '/etc/systemd/journald.conf'."
    echo "The default value is ${default_size}. You can use units like M (megabytes), G (gigabytes), etc."

    echo -n "Enter the desired log size (or press Enter to use default ${default_size}): "
    read log_size

    if [ -z "$log_size" ]; then
        log_size=$default_size
    fi

    if [[ ! "$log_size" =~ ^[0-9]+[M|G]?$ ]]; then
        echo "Invalid input. Please enter a valid size (e.g., 500M, 1G)."
        return
    fi

    echo "Your 'SystemMaxUse' will be updated to '${log_size}'."
    if confirm "Still continue? (y/n, default y): "; then
        sed -i "s/^#SystemMaxUse=.*$/SystemMaxUse=${log_size}/" /etc/systemd/journald.conf
        if ! grep -q "^SystemMaxUse=" /etc/systemd/journald.conf; then
            echo "SystemMaxUse=${log_size}" >> /etc/systemd/journald.conf
        fi
        systemctl restart systemd-journald
        green "Log size updated to ${log_size} and journald service restarted."
    else
        yellow "Configuration cancelled."
        return
    fi
}

colorize_bash() {
    echo "Customize Bash Colors in Linux Terminal Prompt"
    echo "This operation will modify your '~/.bashrc' file"
    if confirm "Still continue? (y/n, default y): "; then
        cat >> ~/.bashrc << 'EOF'

# Customize Bash Colors in Terminal Prompt
if [ -z "$PS1" ]; then
    return
fi

if [ "$(id -u)" -eq 0 ]; then
    PS1='\[\033[01;31m\]\u\[\033[01;33m\]@\[\033[01;36m\]\h:\[\033[01;33m\]\w\[\033[01;35m\]# \[\033[00m\]'
else
    PS1='\u@\h:\w\$ '
fi

alias ls='ls --color=auto'
alias ll='ls --color=auto -lAF'

EOF
        green "Configuration complete. Changes will take effect in the next SSH session."
    else
        yellow "Configuration cancelled."
    fi
}

install_nginx() {
    if ! command -v nginx &>/dev/null; then
        bash <(curl -Ls https://raw.githubusercontent.com/scenery/my-scripts/main/install-nginx.sh) -i
    else
        if confirm "Nginx already installed, still continue? (y/n, default y): "; then
            bash <(curl -Ls https://raw.githubusercontent.com/scenery/my-scripts/main/install-nginx.sh) -i
        else
            yellow "Installation cancelled."
            return
        fi
    fi
}

main() {
    # Check if user is root
    if [ $(id -u) != "0" ]; then
        red "Error: You must be root to run this script."
        exit 1
    fi   
    if [ ! -f /etc/debian_version ]; then
        red "Error: This script only supports Debian GNU/Linux Operating System."
        exit 1
    fi
    clear
    green "+---------------------------------------------------+"
    green "| Initialization Script for Managing Servers        |"
    green "| Written by ATP <https://atpx.com>                 |"
    green "| Github : https://github.com/scenery/my-scripts    |"
    green "+---------------------------------------------------+"
    while :; do
        echo
        green "  1. Install Common Packages"
        green "  2. Change Hostname"
        green "  3. Change SSH Port"
        green "  4. Add SSH Key"
        green "  5. Install UFW"
        green "  6. Keep SSH Alive"
        green "  7. Optimize TCP"
        green "  8. Set Timezone"
        green "  9. Enable NTP Servers"
        green " 10. Set Journal Log Max Size"
        green " 11. Colorize Bash Prompt"
        green " 12. Install Nginx"
        yellow " *0. Exit"
        echo
        read -rp "Enter your menu choice [0-12]: " num
        echo
        case "$num" in
            1) install_common_packages ;; 
            2) change_hostname ;; 
            3) change_ssh_port ;; 
            4) add_ssh_key ;; 
            5) install_ufw ;; 
            6) keep_ssh_alive ;; 
            7) optimize_tcp ;; 
            8) set_timezone ;; 
            9) enable_ntp ;; 
            10) set_journal_log_size ;; 
            11) colorize_bash ;; 
            12) install_nginx ;; 
            0) echo "Bye ~ (^_^)v"; echo; exit 0 ;;
            *) red "Error: Invalid number." ;; 
        esac
    done
}

# Run
main
