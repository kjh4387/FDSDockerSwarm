#!/bin/bash

# ============================================
# Docker Swarm Connectivity Diagnostics
# ============================================
# This script performs comprehensive network diagnostics for Docker Swarm
# Can be run on both manager and worker nodes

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

# Function to check if a command exists
command_exists() {
    command -v "$1" >/dev/null 2>&1
}

# ASCII Art Header
print_color "$CYAN" "=========================================="
print_color "$CYAN" " Docker Swarm Connectivity Diagnostics"
print_color "$CYAN" "=========================================="
echo ""

# Parse arguments
REMOTE_HOST=""
while [[ $# -gt 0 ]]; do
    case $1 in
        --remote)
            REMOTE_HOST="$2"
            shift 2
            ;;
        --help)
            print_color "$BLUE" "Usage: $0 [--remote <manager-or-worker-ip>]"
            print_color "$BLUE" "  --remote: IP address of remote node to test connectivity"
            exit 0
            ;;
        *)
            shift
            ;;
    esac
done

# ============================================
# Local System Information
# ============================================

print_color "$YELLOW" "[1/10] System Information"
print_color "$BLUE" "  Hostname: $(hostname)"
print_color "$BLUE" "  OS: $(lsb_release -ds 2>/dev/null || cat /etc/os-release | grep PRETTY_NAME | cut -d'"' -f2)"
print_color "$BLUE" "  Kernel: $(uname -r)"
print_color "$BLUE" "  Date: $(date)"

# ============================================
# Docker Information
# ============================================

print_color "$YELLOW" "[2/10] Docker Status"
if command_exists docker; then
    DOCKER_VERSION=$(docker version --format '{{.Server.Version}}' 2>/dev/null || echo "unknown")
    print_color "$GREEN" "  ✓ Docker installed: $DOCKER_VERSION"
    
    # Check if Docker daemon is running
    if docker info >/dev/null 2>&1; then
        print_color "$GREEN" "  ✓ Docker daemon is running"
        
        # Get Swarm status
        SWARM_STATUS=$(docker info --format '{{.Swarm.LocalNodeState}}' 2>/dev/null)
        if [[ "$SWARM_STATUS" == "active" ]]; then
            print_color "$GREEN" "  ✓ Swarm mode: active"
            IS_MANAGER=$(docker info --format '{{.Swarm.ControlAvailable}}' 2>/dev/null)
            NODE_ID=$(docker info --format '{{.Swarm.NodeID}}' 2>/dev/null)
            if [[ "$IS_MANAGER" == "true" ]]; then
                print_color "$BLUE" "  Role: Manager"
            else
                print_color "$BLUE" "  Role: Worker"
            fi
            print_color "$BLUE" "  Node ID: $NODE_ID"
        else
            print_color "$YELLOW" "  ! Swarm mode: $SWARM_STATUS"
        fi
    else
        print_color "$RED" "  ✗ Docker daemon is not running"
    fi
else
    print_color "$RED" "  ✗ Docker is not installed"
fi

# ============================================
# Network Interfaces
# ============================================

print_color "$YELLOW" "[3/10] Network Interfaces"
# Get primary IP
PRIMARY_IP=$(ip route get 1 | awk '{print $NF;exit}' 2>/dev/null || hostname -I | awk '{print $1}')
print_color "$BLUE" "  Primary IP: $PRIMARY_IP"

# List all interfaces with IPs
ip -4 addr show | grep -E "inet " | while read line; do
    IP=$(echo $line | awk '{print $2}' | cut -d/ -f1)
    IFACE=$(echo $line | awk '{print $NF}')
    print_color "$BLUE" "  $IFACE: $IP"
done

# ============================================
# Docker Networks
# ============================================

print_color "$YELLOW" "[4/10] Docker Networks"
if docker info >/dev/null 2>&1; then
    docker network ls --format "table {{.Name}}\t{{.Driver}}\t{{.Scope}}" | while read line; do
        print_color "$BLUE" "  $line"
    done
    
    # Check overlay network
    if docker network ls | grep -q overlay; then
        print_color "$GREEN" "  ✓ Overlay network driver is available"
    else
        print_color "$YELLOW" "  ! No overlay networks found"
    fi
fi

# ============================================
# Port Listening Status
# ============================================

print_color "$YELLOW" "[5/10] Port Listening Status"
SWARM_PORTS=("2376" "2377" "7946" "4789")

for port in "${SWARM_PORTS[@]}"; do
    if netstat -tuln 2>/dev/null | grep -q ":$port " || ss -tuln 2>/dev/null | grep -q ":$port "; then
        print_color "$GREEN" "  ✓ Port $port is listening"
        
        # Get process using the port
        if command_exists lsof; then
            PROCESS=$(lsof -i :$port 2>/dev/null | grep LISTEN | awk '{print $1}' | head -1)
            [[ ! -z "$PROCESS" ]] && print_color "$BLUE" "    Process: $PROCESS"
        fi
    else
        print_color "$YELLOW" "  ! Port $port is not listening"
    fi
done

# ============================================
# Firewall Status
# ============================================

print_color "$YELLOW" "[6/10] Firewall Status"

# Check UFW
if command_exists ufw; then
    UFW_STATUS=$(ufw status | grep "Status:" | awk '{print $2}')
    if [[ "$UFW_STATUS" == "active" ]]; then
        print_color "$BLUE" "  UFW: active"
        # Check Docker rules
        if ufw status | grep -q "2377\|7946\|4789"; then
            print_color "$GREEN" "    ✓ Docker Swarm rules found"
        else
            print_color "$YELLOW" "    ! Docker Swarm rules not found"
        fi
    else
        print_color "$BLUE" "  UFW: inactive"
    fi
fi

# Check firewalld
if command_exists firewall-cmd; then
    if systemctl is-active firewalld >/dev/null 2>&1; then
        print_color "$BLUE" "  firewalld: active"
        if firewall-cmd --list-ports 2>/dev/null | grep -q "2377\|7946\|4789"; then
            print_color "$GREEN" "    ✓ Docker Swarm ports configured"
        else
            print_color "$YELLOW" "    ! Docker Swarm ports not configured"
        fi
    else
        print_color "$BLUE" "  firewalld: inactive"
    fi
fi

# Check iptables
if command_exists iptables; then
    DOCKER_RULES=$(iptables -L -n 2>/dev/null | grep -c "DOCKER\|2377\|7946\|4789" || echo "0")
    if [[ $DOCKER_RULES -gt 0 ]]; then
        print_color "$GREEN" "  iptables: $DOCKER_RULES Docker-related rules found"
    else
        print_color "$YELLOW" "  iptables: No Docker rules found"
    fi
fi

# ============================================
# Remote Connectivity Test
# ============================================

if [[ ! -z "$REMOTE_HOST" ]]; then
    print_color "$YELLOW" "[7/10] Testing Connectivity to $REMOTE_HOST"
    
    # Ping test
    print_color "$BLUE" "  Testing ICMP ping..."
    if ping -c 2 -W 2 $REMOTE_HOST >/dev/null 2>&1; then
        print_color "$GREEN" "    ✓ Ping successful"
    else
        print_color "$YELLOW" "    ! Ping failed (ICMP may be blocked)"
    fi
    
    # Test Docker Swarm ports
    print_color "$BLUE" "  Testing Docker Swarm ports..."
    
    test_port() {
        local host=$1
        local port=$2
        local desc=$3
        
        if timeout 2 bash -c "cat < /dev/null > /dev/tcp/$host/$port" 2>/dev/null; then
            print_color "$GREEN" "    ✓ Port $port ($desc) - OPEN"
        else
            print_color "$RED" "    ✗ Port $port ($desc) - CLOSED/FILTERED"
        fi
    }
    
    test_port $REMOTE_HOST 2377 "Swarm Management"
    test_port $REMOTE_HOST 7946 "Node Communication TCP"
    test_port $REMOTE_HOST 4789 "Overlay Network"
    
    # Test with nc if available
    if command_exists nc; then
        print_color "$BLUE" "  Testing UDP port 7946..."
        if echo "test" | nc -u -w1 $REMOTE_HOST 7946 2>/dev/null; then
            print_color "$GREEN" "    ✓ UDP 7946 reachable"
        else
            print_color "$YELLOW" "    ! UDP 7946 may be blocked"
        fi
    fi
    
    # Traceroute
    if command_exists traceroute; then
        print_color "$BLUE" "  Network path to $REMOTE_HOST:"
        traceroute -m 10 -w 2 $REMOTE_HOST 2>/dev/null | head -15 | while read line; do
            print_color "$BLUE" "    $line"
        done
    fi
fi

# ============================================
# Docker Daemon Configuration
# ============================================

print_color "$YELLOW" "[8/10] Docker Daemon Configuration"
DAEMON_JSON="/etc/docker/daemon.json"
if [[ -f "$DAEMON_JSON" ]]; then
    print_color "$BLUE" "  daemon.json exists"
    if command_exists jq; then
        # Pretty print with jq if available
        cat $DAEMON_JSON | jq '.' | head -20 | while read line; do
            print_color "$BLUE" "    $line"
        done
    else
        cat $DAEMON_JSON | head -20 | while read line; do
            print_color "$BLUE" "    $line"
        done
    fi
else
    print_color "$BLUE" "  No custom daemon.json configuration"
fi

# ============================================
# System Resources
# ============================================

print_color "$YELLOW" "[9/10] System Resources"
print_color "$BLUE" "  CPU Cores: $(nproc)"
print_color "$BLUE" "  Total Memory: $(free -h | grep Mem | awk '{print $2}')"
print_color "$BLUE" "  Available Memory: $(free -h | grep Mem | awk '{print $7}')"
print_color "$BLUE" "  Disk Usage:"
df -h / | tail -1 | awk '{print "    Root: "$3" used of "$2" ("$5")"}'

# ============================================
# Docker Swarm Cluster Status
# ============================================

print_color "$YELLOW" "[10/10] Swarm Cluster Status"
if [[ "$IS_MANAGER" == "true" ]]; then
    print_color "$BLUE" "  Nodes in cluster:"
    docker node ls --format "table {{.ID}}\t{{.Hostname}}\t{{.Status}}\t{{.Availability}}\t{{.ManagerStatus}}" | while read line; do
        print_color "$BLUE" "    $line"
    done
    
    print_color "$BLUE" "  Services:"
    SERVICE_COUNT=$(docker service ls -q | wc -l)
    if [[ $SERVICE_COUNT -gt 0 ]]; then
        docker service ls --format "table {{.Name}}\t{{.Mode}}\t{{.Replicas}}\t{{.Image}}" | while read line; do
            print_color "$BLUE" "    $line"
        done
    else
        print_color "$BLUE" "    No services deployed"
    fi
elif [[ "$SWARM_STATUS" == "active" ]]; then
    print_color "$BLUE" "  This is a worker node"
    print_color "$BLUE" "  Run diagnostics on manager node for cluster status"
fi

# ============================================
# Recommendations
# ============================================

print_color "$CYAN" ""
print_color "$CYAN" "=========================================="
print_color "$CYAN" " Diagnostics Complete"
print_color "$CYAN" "=========================================="

print_color "$YELLOW" ""
print_color "$YELLOW" "Recommendations:"

# Check for common issues
ISSUES_FOUND=0

# Check if Swarm is initialized
if [[ "$SWARM_STATUS" != "active" ]]; then
    print_color "$YELLOW" "  • Initialize Swarm: docker swarm init --advertise-addr $PRIMARY_IP"
    ISSUES_FOUND=$((ISSUES_FOUND + 1))
fi

# Check if ports are listening
for port in 2377 7946 4789; do
    if ! netstat -tuln 2>/dev/null | grep -q ":$port " && ! ss -tuln 2>/dev/null | grep -q ":$port "; then
        print_color "$YELLOW" "  • Port $port is not listening - check Docker configuration"
        ISSUES_FOUND=$((ISSUES_FOUND + 1))
    fi
done

# Check firewall
if command_exists ufw && [[ "$(ufw status | grep 'Status:' | awk '{print $2}')" == "active" ]]; then
    if ! ufw status | grep -q "2377\|7946\|4789"; then
        print_color "$YELLOW" "  • Configure UFW for Docker Swarm: sudo ./setup-manager-firewall.sh"
        ISSUES_FOUND=$((ISSUES_FOUND + 1))
    fi
fi

if [[ $ISSUES_FOUND -eq 0 ]]; then
    print_color "$GREEN" "  ✓ No major issues detected"
else
    print_color "$YELLOW" "  Found $ISSUES_FOUND potential issues"
fi

print_color "$BLUE" ""
print_color "$BLUE" "Useful commands:"
print_color "$CYAN" "  • Test from worker: $0 --remote <manager-ip>"
print_color "$CYAN" "  • Show join token: docker swarm join-token worker"
print_color "$CYAN" "  • List nodes: docker node ls"
print_color "$CYAN" "  • Inspect node: docker node inspect <node-id>"

echo ""