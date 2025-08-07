#!/bin/bash

# FDS Docker Swarm - Manager Node Setup Helper Script
# This script automates the setup process for the Ubuntu manager node

set -e

# Color definitions
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
MAGENTA='\033[0;35m'
CYAN='\033[0;36m'
NC='\033[0m' # No Color

# Helper functions
print_success() { echo -e "${GREEN}$1${NC}"; }
print_info() { echo -e "${CYAN}$1${NC}"; }
print_warning() { echo -e "${YELLOW}$1${NC}"; }
print_error() { echo -e "${RED}$1${NC}"; }
print_step() { echo -e "\n${MAGENTA}=== $1 ===${NC}"; }

# Banner
echo -e "${CYAN}"
echo "╔════════════════════════════════════════════════════════════════╗"
echo "║       FDS Docker Swarm - Manager Node Setup Helper            ║"
echo "║       Version: 1.0                                            ║"
echo "╚════════════════════════════════════════════════════════════════╝"
echo -e "${NC}"

# Check if running as root
if [[ $EUID -ne 0 ]]; then
   print_error "This script must be run as root (use sudo)"
   exit 1
fi

# Get script directory
SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
INSTALL_DIR="$SCRIPT_DIR/installation/manager node installation"
ENV_FILE="$INSTALL_DIR/generated.env"
FIREWALL_SCRIPT="$INSTALL_DIR/setup-manager-firewall.sh"
ORCHESTRATOR_SCRIPT="$INSTALL_DIR/setup-ubuntu-orchestrator.sh"
DEPLOY_SCRIPT="$INSTALL_DIR/deploy-worker-service.sh"

# Parse arguments
DIAGNOSE=false
SKIP_WAIT=false

while [[ $# -gt 0 ]]; do
    case $1 in
        --diagnose)
            DIAGNOSE=true
            shift
            ;;
        --skip-wait)
            SKIP_WAIT=true
            shift
            ;;
        *)
            shift
            ;;
    esac
done

# Diagnostic functions
check_env_file() {
    print_step "Checking Environment File"
    
    if [ -f "$ENV_FILE" ]; then
        print_success "✓ generated.env file found"
        
        # Check required variables
        source "$ENV_FILE"
        local missing_vars=()
        
        [ -z "$SMB_SERVER" ] && missing_vars+=("SMB_SERVER")
        [ -z "$SMB_SHARE" ] && missing_vars+=("SMB_SHARE")
        [ -z "$SMB_USER" ] && missing_vars+=("SMB_USER")
        [ -z "$SMB_PASSWORD" ] && missing_vars+=("SMB_PASSWORD")
        
        if [ ${#missing_vars[@]} -eq 0 ]; then
            print_success "✓ All required environment variables are set"
            return 0
        else
            print_warning "✗ Missing environment variables: ${missing_vars[*]}"
            return 1
        fi
    else
        print_warning "✗ generated.env file not found at: $ENV_FILE"
        return 1
    fi
}

check_smb_connectivity() {
    print_step "Checking SMB Connectivity"
    
    if [ -f "$ENV_FILE" ]; then
        source "$ENV_FILE"
        
        # Test SMB connection
        if timeout 5 smbclient -L "//$SMB_SERVER" -U "$SMB_USER%$SMB_PASSWORD" -N &>/dev/null; then
            print_success "✓ SMB server is reachable at $SMB_SERVER"
            
            # Test specific share
            if echo "exit" | smbclient "//$SMB_SERVER/$SMB_SHARE" -U "$SMB_USER%$SMB_PASSWORD" &>/dev/null; then
                print_success "✓ Can access SMB share: $SMB_SHARE"
                return 0
            else
                print_warning "✗ Cannot access SMB share: $SMB_SHARE"
                return 1
            fi
        else
            print_warning "✗ Cannot reach SMB server at $SMB_SERVER"
            print_info "  Please check:"
            print_info "  - Host PC IP address is correct"
            print_info "  - Host PC firewall allows SMB traffic"
            print_info "  - Network connectivity between Manager and Host"
            return 1
        fi
    else
        print_warning "Cannot test SMB - environment file not found"
        return 1
    fi
}

check_docker() {
    print_step "Checking Docker Installation"
    
    if command -v docker &> /dev/null; then
        print_success "✓ Docker is installed"
        
        if systemctl is-active --quiet docker; then
            print_success "✓ Docker service is running"
            
            # Check Docker Swarm status
            if docker info 2>/dev/null | grep -q "Swarm: active"; then
                print_success "✓ Docker Swarm is initialized"
                
                # Get Swarm info
                local manager_ip=$(docker info 2>/dev/null | grep -A 2 "Manager Addresses" | tail -1 | awk '{print $1}')
                print_info "  Manager IP: $manager_ip"
                
                return 0
            else
                print_warning "✗ Docker Swarm is not initialized"
                return 1
            fi
        else
            print_warning "✗ Docker service is not running"
            return 1
        fi
    else
        print_warning "✗ Docker is not installed"
        return 1
    fi
}

check_firewall_rules() {
    print_step "Checking Firewall Rules"
    
    local ports=(2377 7946 4789)
    local all_ok=true
    
    for port in "${ports[@]}"; do
        if ufw status 2>/dev/null | grep -q "$port"; then
            print_success "✓ Port $port is open"
        else
            print_warning "✗ Port $port is not open"
            all_ok=false
        fi
    done
    
    if [ "$all_ok" = true ]; then
        return 0
    else
        return 1
    fi
}

check_worker_nodes() {
    print_step "Checking Worker Nodes"
    
    if docker info 2>/dev/null | grep -q "Swarm: active"; then
        local node_count=$(docker node ls 2>/dev/null | grep -c "Ready" || echo "0")
        
        if [ "$node_count" -gt 1 ]; then
            print_success "✓ Found $node_count nodes in the swarm"
            docker node ls
            return 0
        else
            print_info "Only manager node found (no workers joined yet)"
            return 1
        fi
    else
        print_warning "Docker Swarm not initialized"
        return 1
    fi
}

get_manager_ip() {
    # Get the primary IP address (excluding localhost and docker interfaces)
    ip -4 addr show | grep -oP '(?<=inet\s)\d+(\.\d+){3}' | grep -v '127.0.0.1' | grep -v '172.17.' | head -1
}

get_worker_token() {
    docker swarm join-token worker 2>/dev/null | grep "docker swarm join" | awk '{print $5}'
}

# Run diagnostics
if [ "$DIAGNOSE" = true ]; then
    print_step "Running Diagnostic Mode"
    
    local issues=()
    
    check_env_file || issues+=("Environment file missing or incomplete")
    check_smb_connectivity || issues+=("SMB connectivity issues")
    check_docker || issues+=("Docker/Swarm not properly configured")
    check_firewall_rules || issues+=("Firewall rules not configured")
    check_worker_nodes || issues+=("No worker nodes joined")
    
    print_step "Diagnostic Summary"
    if [ ${#issues[@]} -eq 0 ]; then
        print_success "All checks passed! System is ready."
    else
        print_warning "Issues found:"
        for issue in "${issues[@]}"; do
            print_warning "  - $issue"
        done
        print_info "\nRun this script without --diagnose flag to fix these issues"
    fi
    
    exit 0
fi

# Main setup execution
print_step "Starting Manager Node Setup"

# Step 1: Check for generated.env
if ! check_env_file; then
    print_error "\nEnvironment file not found or incomplete!"
    print_info "Please:"
    print_info "1. Run the Host PC helper script first"
    print_info "2. Copy the generated.env file to: $ENV_FILE"
    print_info "3. Re-run this script"
    exit 1
fi

# Step 2: Check SMB connectivity
if ! check_smb_connectivity; then
    print_warning "\nSMB connectivity check failed!"
    read -p "Do you want to continue anyway? (y/n): " -n 1 -r
    echo
    if [[ ! $REPLY =~ ^[Yy]$ ]]; then
        exit 1
    fi
fi

# Step 3: Run firewall setup if needed
if ! check_firewall_rules; then
    print_info "Setting up firewall rules..."
    
    if [ -f "$FIREWALL_SCRIPT" ]; then
        bash "$FIREWALL_SCRIPT"
        print_success "✓ Firewall rules configured"
    else
        print_error "Firewall script not found at: $FIREWALL_SCRIPT"
        exit 1
    fi
else
    print_success "✓ Firewall rules already configured"
fi

# Step 4: Run orchestrator setup
if ! check_docker; then
    print_info "Setting up Docker and Swarm orchestrator..."
    
    if [ -f "$ORCHESTRATOR_SCRIPT" ]; then
        bash "$ORCHESTRATOR_SCRIPT"
        print_success "✓ Orchestrator setup completed"
    else
        print_error "Orchestrator script not found at: $ORCHESTRATOR_SCRIPT"
        exit 1
    fi
else
    print_success "✓ Docker Swarm already initialized"
fi

# Step 5: Get manager information
MANAGER_IP=$(get_manager_ip)
WORKER_TOKEN=$(get_worker_token)

if [ -z "$WORKER_TOKEN" ]; then
    print_error "Failed to get worker token!"
    exit 1
fi

print_step "Manager Setup Complete!"

echo -e "${YELLOW}"
echo "════════════════════════════════════════════════════════════════"
echo "                    WORKER NODE SETUP REQUIRED"
echo "════════════════════════════════════════════════════════════════"
echo
echo "Manager node is ready and waiting for worker nodes to join."
echo
echo "On each Windows Worker Node:"
echo "1. Open PowerShell as Administrator"
echo "2. Navigate to the FDSDockerSwarm repository"
echo "3. Run the following command:"
echo
echo -e "${CYAN}   .\\setup-scripts\\setup-worker-helper.ps1 -ManagerIP $MANAGER_IP -Token \"$WORKER_TOKEN\"${NC}"
echo
echo -e "${YELLOW}Important Information:"
echo "  Manager IP: $MANAGER_IP"
echo "  Port: 2377"
echo "  Token: $WORKER_TOKEN"
echo
echo "════════════════════════════════════════════════════════════════"
echo -e "${NC}"

# Step 6: Wait for workers to join
if [ "$SKIP_WAIT" = false ]; then
    print_info "\nWaiting for worker nodes to join..."
    print_info "Press Ctrl+C to skip waiting and deploy manually later"
    
    WORKERS_JOINED=false
    WAIT_COUNT=0
    MAX_WAIT=60  # Wait up to 10 minutes
    
    while [ "$WORKERS_JOINED" = false ] && [ $WAIT_COUNT -lt $MAX_WAIT ]; do
        NODE_COUNT=$(docker node ls 2>/dev/null | grep -c "Ready" || echo "1")
        
        if [ "$NODE_COUNT" -gt 1 ]; then
            WORKERS_JOINED=true
            print_success "\n✓ Worker nodes detected!"
            docker node ls
        else
            echo -n "."
            sleep 10
            WAIT_COUNT=$((WAIT_COUNT + 1))
        fi
    done
    
    if [ "$WORKERS_JOINED" = false ]; then
        print_warning "\nTimeout waiting for workers. You can:"
        print_info "1. Add workers and run: $DEPLOY_SCRIPT"
        print_info "2. Re-run this script with --skip-wait to proceed"
        exit 0
    fi
    
    # Step 7: Deploy worker service
    print_step "Deploying Worker Service"
    
    read -p "Worker nodes have joined. Deploy worker service now? (y/n): " -n 1 -r
    echo
    
    if [[ $REPLY =~ ^[Yy]$ ]]; then
        if [ -f "$DEPLOY_SCRIPT" ]; then
            bash "$DEPLOY_SCRIPT"
            print_success "✓ Worker service deployed successfully!"
            
            print_step "Deployment Complete!"
            print_success "\nFDS Docker Swarm is now fully operational!"
            print_info "Monitor dashboard: http://$MANAGER_IP:8080"
            print_info "View service status: docker service ls"
            print_info "View service logs: docker service logs -f fds-orchestrator_worker"
        else
            print_error "Deploy script not found at: $DEPLOY_SCRIPT"
            print_info "Please run manually: bash $DEPLOY_SCRIPT"
        fi
    else
        print_info "\nTo deploy the worker service later, run:"
        print_info "  sudo bash $DEPLOY_SCRIPT"
    fi
else
    print_info "\nSkipping worker wait. To deploy services after workers join, run:"
    print_info "  sudo bash $DEPLOY_SCRIPT"
fi

print_success "\nManager node setup helper completed!"