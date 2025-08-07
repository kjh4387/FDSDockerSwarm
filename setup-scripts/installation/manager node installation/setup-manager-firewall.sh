#!/bin/bash

# ============================================
# Docker Swarm Manager Node Firewall Setup
# ============================================
# This script diagnoses and configures firewall rules for Docker Swarm manager node
# Run this on the Ubuntu manager node

set -e

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m' # No Color

# Function to print colored output
print_color() {
    local color=$1
    local message=$2
    echo -e "${color}${message}${NC}"
}

# ASCII Art Header
print_color "$CYAN" "=========================================="
print_color "$CYAN" " Docker Swarm Manager Firewall Setup"
print_color "$CYAN" "=========================================="
echo ""

# Check if running as root
if [[ $EUID -ne 0 ]]; then
   print_color "$RED" "This script must be run as root (use sudo)"
   exit 1
fi

# Function to check if a command exists
command_exists() {
    command -v "$1" >/dev/null 2>&1
}

# Function to get the firewall backend
detect_firewall() {
    if command_exists ufw && ufw status | grep -q "Status: active"; then
        echo "ufw"
    elif command_exists firewall-cmd && systemctl is-active firewalld >/dev/null 2>&1; then
        echo "firewalld"
    elif command_exists iptables; then
        echo "iptables"
    else
        echo "none"
    fi
}

# Function to check port accessibility
check_port() {
    local port=$1
    local protocol=$2
    
    if command_exists netstat; then
        netstat -tuln | grep -q ":$port " && return 0
    elif command_exists ss; then
        ss -tuln | grep -q ":$port " && return 0
    fi
    return 1
}

# Function to open ports in UFW
configure_ufw() {
    print_color "$YELLOW" "Configuring UFW firewall..."
    
    # Enable UFW if not already enabled
    if ! ufw status | grep -q "Status: active"; then
        print_color "$YELLOW" "  Enabling UFW..."
        ufw --force enable
    fi
    
    # Docker Swarm required ports
    local ports=(
        "2376/tcp:Docker Remote API (optional)"
        "2377/tcp:Docker Swarm management"
        "7946/tcp:Docker Swarm node communication"
        "7946/udp:Docker Swarm node communication"
        "4789/udp:Docker overlay network"
    )
    
    for port_desc in "${ports[@]}"; do
        IFS=':' read -r port description <<< "$port_desc"
        print_color "$BLUE" "  Opening port $port - $description"
        ufw allow $port >/dev/null 2>&1
    done
    
    # Allow Docker subnet (default Docker bridge)
    ufw allow from 172.16.0.0/12 to any >/dev/null 2>&1
    print_color "$GREEN" "  ✓ Allowed Docker subnet 172.16.0.0/12"
    
    # Reload UFW
    ufw reload >/dev/null 2>&1
    print_color "$GREEN" "✓ UFW configuration complete"
}

# Function to open ports in firewalld
configure_firewalld() {
    print_color "$YELLOW" "Configuring firewalld..."
    
    # Add Docker Swarm services
    firewall-cmd --permanent --add-port=2376/tcp >/dev/null 2>&1
    firewall-cmd --permanent --add-port=2377/tcp >/dev/null 2>&1
    firewall-cmd --permanent --add-port=7946/tcp >/dev/null 2>&1
    firewall-cmd --permanent --add-port=7946/udp >/dev/null 2>&1
    firewall-cmd --permanent --add-port=4789/udp >/dev/null 2>&1
    
    # Add Docker zone if it doesn't exist
    if ! firewall-cmd --get-zones | grep -q docker; then
        firewall-cmd --permanent --new-zone=docker >/dev/null 2>&1
        firewall-cmd --permanent --zone=docker --add-source=172.16.0.0/12 >/dev/null 2>&1
    fi
    
    # Reload firewalld
    firewall-cmd --reload >/dev/null 2>&1
    print_color "$GREEN" "✓ firewalld configuration complete"
}

# Function to open ports in iptables
configure_iptables() {
    print_color "$YELLOW" "Configuring iptables..."
    
    # Docker Swarm ports
    iptables -A INPUT -p tcp --dport 2376 -j ACCEPT
    iptables -A INPUT -p tcp --dport 2377 -j ACCEPT
    iptables -A INPUT -p tcp --dport 7946 -j ACCEPT
    iptables -A INPUT -p udp --dport 7946 -j ACCEPT
    iptables -A INPUT -p udp --dport 4789 -j ACCEPT
    
    # Allow Docker subnet
    iptables -A INPUT -s 172.16.0.0/12 -j ACCEPT
    
    # Save iptables rules
    if command_exists netfilter-persistent; then
        netfilter-persistent save >/dev/null 2>&1
    elif command_exists iptables-save; then
        iptables-save > /etc/iptables/rules.v4 2>/dev/null || \
        iptables-save > /etc/sysconfig/iptables 2>/dev/null
    fi
    
    print_color "$GREEN" "✓ iptables configuration complete"
}

# ============================================
# Main Execution
# ============================================

# 1. Check Docker installation
print_color "$YELLOW" "[1/7] Checking Docker installation..."
if ! command_exists docker; then
    print_color "$RED" "  ✗ Docker is not installed"
    print_color "$YELLOW" "  Please install Docker first using:"
    print_color "$CYAN" "  curl -fsSL https://get.docker.com | sh"
    exit 1
fi
print_color "$GREEN" "  ✓ Docker is installed"

# 2. Check Docker Swarm status
print_color "$YELLOW" "[2/7] Checking Docker Swarm status..."
SWARM_STATUS=$(docker info --format '{{.Swarm.LocalNodeState}}' 2>/dev/null)
if [[ "$SWARM_STATUS" == "active" ]]; then
    IS_MANAGER=$(docker info --format '{{.Swarm.ControlAvailable}}' 2>/dev/null)
    if [[ "$IS_MANAGER" == "true" ]]; then
        print_color "$GREEN" "  ✓ This node is a Swarm manager"
        NODE_ID=$(docker info --format '{{.Swarm.NodeID}}' 2>/dev/null)
        print_color "$BLUE" "  Node ID: $NODE_ID"
    else
        print_color "$YELLOW" "  ! This node is a Swarm worker"
    fi
else
    print_color "$YELLOW" "  ! Docker Swarm is not initialized"
    print_color "$BLUE" "  Initialize with: docker swarm init --advertise-addr <IP>"
fi

# 3. Get network interfaces
print_color "$YELLOW" "[3/7] Detecting network interfaces..."
PRIMARY_IP=$(ip route get 1 | awk '{print $NF;exit}' 2>/dev/null || hostname -I | awk '{print $1}')
print_color "$BLUE" "  Primary IP: $PRIMARY_IP"

# List all network interfaces
print_color "$BLUE" "  Available interfaces:"
ip -4 addr show | grep -E "^[0-9]+:|inet " | while read line; do
    if [[ $line == *":"* ]]; then
        IFACE=$(echo $line | cut -d: -f2)
        echo -n "    - $IFACE:"
    else
        IP=$(echo $line | awk '{print $2}' | cut -d/ -f1)
        echo " $IP"
    fi
done

# 4. Detect firewall
print_color "$YELLOW" "[4/7] Detecting firewall..."
FIREWALL=$(detect_firewall)
print_color "$BLUE" "  Detected firewall: $FIREWALL"

# 5. Check current port status
print_color "$YELLOW" "[5/7] Checking current port status..."
PORTS_TO_CHECK=("2377:tcp:Swarm Management" "7946:tcp:Node Communication" "7946:udp:Node Communication" "4789:udp:Overlay Network")

for port_info in "${PORTS_TO_CHECK[@]}"; do
    IFS=':' read -r port proto desc <<< "$port_info"
    
    # Check if port is listening
    if check_port $port $proto; then
        print_color "$GREEN" "  ✓ Port $port/$proto is listening - $desc"
    else
        print_color "$YELLOW" "  ! Port $port/$proto is not listening - $desc"
    fi
    
    # Check firewall rules
    case $FIREWALL in
        ufw)
            if ufw status | grep -q "$port"; then
                print_color "$GREEN" "    Firewall: Allowed"
            else
                print_color "$RED" "    Firewall: Not configured"
            fi
            ;;
        firewalld)
            if firewall-cmd --list-ports | grep -q "$port/$proto"; then
                print_color "$GREEN" "    Firewall: Allowed"
            else
                print_color "$RED" "    Firewall: Not configured"
            fi
            ;;
        iptables)
            if iptables -L INPUT -n | grep -q "dpt:$port"; then
                print_color "$GREEN" "    Firewall: Allowed"
            else
                print_color "$RED" "    Firewall: Not configured"
            fi
            ;;
    esac
done

# 6. Configure firewall
print_color "$YELLOW" "[6/7] Configuring firewall rules..."
case $FIREWALL in
    ufw)
        configure_ufw
        ;;
    firewalld)
        configure_firewalld
        ;;
    iptables)
        configure_iptables
        ;;
    none)
        print_color "$YELLOW" "  No firewall detected, skipping configuration"
        ;;
esac

# 7. Verify configuration
print_color "$YELLOW" "[7/7] Verifying configuration..."

# Test Docker daemon connectivity
if docker version >/dev/null 2>&1; then
    print_color "$GREEN" "  ✓ Docker daemon is accessible"
else
    print_color "$RED" "  ✗ Cannot connect to Docker daemon"
fi

# Show firewall status
case $FIREWALL in
    ufw)
        print_color "$BLUE" "  Current UFW rules for Docker Swarm:"
        ufw status numbered | grep -E "2377|7946|4789" | head -10
        ;;
    firewalld)
        print_color "$BLUE" "  Current firewalld rules for Docker Swarm:"
        firewall-cmd --list-ports | grep -E "2377|7946|4789"
        ;;
    iptables)
        print_color "$BLUE" "  Current iptables rules for Docker Swarm:"
        iptables -L INPUT -n | grep -E "2377|7946|4789" | head -10
        ;;
esac

# ============================================
# Summary and Next Steps
# ============================================

print_color "$CYAN" ""
print_color "$CYAN" "=========================================="
print_color "$GREEN" " Firewall Configuration Complete!"
print_color "$CYAN" "=========================================="

# Generate join token if this is a manager
if [[ "$IS_MANAGER" == "true" ]]; then
    print_color "$YELLOW" ""
    print_color "$YELLOW" "Manager node is ready to accept workers!"
    print_color "$YELLOW" ""
    print_color "$BLUE" "To add worker nodes, run this command on the manager:"
    print_color "$CYAN" "  docker swarm join-token worker"
    print_color "$BLUE" ""
    print_color "$BLUE" "Current swarm nodes:"
    docker node ls
elif [[ "$SWARM_STATUS" != "active" ]]; then
    print_color "$YELLOW" ""
    print_color "$YELLOW" "To initialize this node as a Swarm manager:"
    print_color "$CYAN" "  docker swarm init --advertise-addr $PRIMARY_IP"
fi

print_color "$YELLOW" ""
print_color "$YELLOW" "Additional commands:"
print_color "$BLUE" "  Check firewall status:"
case $FIREWALL in
    ufw)
        print_color "$CYAN" "    sudo ufw status verbose"
        ;;
    firewalld)
        print_color "$CYAN" "    sudo firewall-cmd --list-all"
        ;;
    iptables)
        print_color "$CYAN" "    sudo iptables -L -n -v"
        ;;
esac

print_color "$BLUE" "  Check listening ports:"
print_color "$CYAN" "    sudo netstat -tulpn | grep docker"
print_color "$BLUE" "  Test connectivity from worker:"
print_color "$CYAN" "    telnet $PRIMARY_IP 2377"

echo ""