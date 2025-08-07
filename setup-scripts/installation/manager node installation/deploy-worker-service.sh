#!/bin/bash

# ============================================
# Deploy Worker Service to Worker Nodes Only
# ============================================
# This script deploys only the worker service to worker nodes in the swarm

set -e

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m' # No Color

print_color() {
    local color=$1
    local message=$2
    echo -e "${color}${message}${NC}"
}

print_color "$CYAN" "=========================================="
print_color "$CYAN" " Worker Service Deployment"
print_color "$CYAN" "=========================================="
echo ""

# Check if running on manager node
IS_MANAGER=$(docker info --format '{{.Swarm.ControlAvailable}}' 2>/dev/null)
if [[ "$IS_MANAGER" != "true" ]]; then
    print_color "$RED" "This script must be run on a Swarm manager node"
    exit 1
fi

# 1. Check worker nodes
print_color "$YELLOW" "[1/5] Checking worker nodes..."
WORKER_COUNT=$(docker node ls --filter role=worker -q | wc -l)

if [[ $WORKER_COUNT -eq 0 ]]; then
    print_color "$RED" "No worker nodes found in the swarm!"
    print_color "$YELLOW" "Current nodes:"
    docker node ls
    exit 1
fi

print_color "$GREEN" "  ✓ Found $WORKER_COUNT worker node(s)"
docker node ls --filter role=worker
echo ""

# 2. Create overlay network if not exists
print_color "$YELLOW" "[2/5] Creating overlay network..."
NETWORK_EXISTS=$(docker network ls --format "{{.Name}}" | grep -E "^fds_network$" || true)
if [[ -z "$NETWORK_EXISTS" ]]; then
    docker network create --driver overlay --attachable fds_network
    print_color "$GREEN" "  ✓ Created overlay network: fds_network"
else
    print_color "$GREEN" "  ✓ Network already exists: fds_network"
fi

# 3. Check/Build worker image
print_color "$YELLOW" "[3/5] Checking worker image..."

# Find the worker Dockerfile
WORKER_DIR=""
POSSIBLE_DIRS=(
    "$HOME/FDSDockerSwarm/fds-orchestrator/services/worker"
    "$HOME/FDSDockerSwarm_test/FDSDockerSwarm/fds-orchestrator/services/worker"
    "./fds-orchestrator/services/worker"
    "../fds-orchestrator/services/worker"
)

for dir in "${POSSIBLE_DIRS[@]}"; do
    if [[ -f "$dir/Dockerfile" ]]; then
        WORKER_DIR="$dir"
        break
    fi
done

if [[ -z "$WORKER_DIR" ]]; then
    print_color "$RED" "Could not find worker Dockerfile"
    exit 1
fi

print_color "$BLUE" "  Worker directory: $WORKER_DIR"

# Build the image if needed
cd "$WORKER_DIR"
if [[ ! "$(docker images -q fds-worker:latest 2>/dev/null)" ]]; then
    print_color "$BLUE" "  Building worker image..."
    docker build -t fds-worker:latest .
    print_color "$GREEN" "  ✓ Worker image built"
else
    print_color "$GREEN" "  ✓ Worker image already exists"
    read -p "  Rebuild image? (y/n): " -n 1 -r
    echo
    if [[ $REPLY =~ ^[Yy]$ ]]; then
        docker build -t fds-worker:latest .
        print_color "$GREEN" "  ✓ Worker image rebuilt"
    fi
fi

# 4. Get configuration
print_color "$YELLOW" "[4/5] Setting up configuration..."

# Check for .env file
ENV_FILE=""
POSSIBLE_ENV=(
    "$HOME/FDSDockerSwarm/fds-orchestrator/.env"
    "$HOME/FDSDockerSwarm_test/FDSDockerSwarm/fds-orchestrator/.env"
    "../../.env"
)

for file in "${POSSIBLE_ENV[@]}"; do
    if [[ -f "$file" ]]; then
        ENV_FILE="$file"
        break
    fi
done

if [[ -z "$ENV_FILE" ]]; then
    print_color "$YELLOW" "  No .env file found. Using defaults..."
    # Set default values
    SMB_SERVER="192.168.0.5"
    SMB_SHARE="FDS_Share"
    SMB_USER="fdsuser"
    SMB_PASSWORD="changeme"
    REDIS_HOST="192.168.0.5"
else
    print_color "$GREEN" "  ✓ Loading configuration from $ENV_FILE"
    source "$ENV_FILE"
fi

# Get manager IP for Redis connection
MANAGER_IP=$(docker node inspect self --format '{{.Status.Addr}}' 2>/dev/null || hostname -I | awk '{print $1}')
REDIS_HOST=${REDIS_HOST:-$MANAGER_IP}

print_color "$BLUE" "  Configuration:"
print_color "$BLUE" "    Redis Host: $REDIS_HOST"
print_color "$BLUE" "    SMB Server: $SMB_SERVER"
print_color "$BLUE" "    SMB Share: $SMB_SHARE"

# 5. Deploy worker service
print_color "$YELLOW" "[5/5] Deploying worker service..."

# Check if service already exists
if docker service ls --format "{{.Name}}" | grep -q "^fds-worker$"; then
    print_color "$YELLOW" "  Service 'fds-worker' already exists"
    read -p "  Update existing service? (y/n): " -n 1 -r
    echo
    if [[ $REPLY =~ ^[Yy]$ ]]; then
        docker service rm fds-worker
        sleep 3
    else
        print_color "$BLUE" "  Keeping existing service"
        exit 0
    fi
fi

# Create the worker service with placement constraint for worker nodes only
print_color "$BLUE" "  Creating worker service..."

docker service create \
    --name fds-worker \
    --replicas $WORKER_COUNT \
    --network fds_network \
    --constraint 'node.role==worker' \
    --mount type=bind,source=/mnt/fds_share,target=/mnt/smb \
    --env REDIS_HOST=$REDIS_HOST \
    --env REDIS_PORT=6379 \
    --env SMB_SERVER=$SMB_SERVER \
    --env SMB_SHARE=$SMB_SHARE \
    --env SMB_USER=$SMB_USER \
    --env SMB_PASSWORD=$SMB_PASSWORD \
    --env CALCULATING_DIR=/mnt/smb/FDS_Calculating \
    --env RESULT_DIR=/mnt/smb/FDS_Result \
    --env FDS_EXECUTABLE=fds \
    --env FDS_PATH=/opt/FDS6/bin \
    --with-registry-auth \
    fds-worker:latest

print_color "$GREEN" "✓ Worker service created successfully!"

# Wait and show status
sleep 5
print_color "$CYAN" ""
print_color "$CYAN" "=========================================="
print_color "$GREEN" " Worker Service Status"
print_color "$CYAN" "=========================================="

# Show service status
docker service ls --filter name=fds-worker

# Show tasks (where the service is running)
print_color "$YELLOW" ""
print_color "$YELLOW" "Service tasks (showing which nodes are running workers):"
docker service ps fds-worker

# Show logs command
print_color "$YELLOW" ""
print_color "$YELLOW" "Useful commands:"
print_color "$CYAN" "  View logs:        docker service logs -f fds-worker"
print_color "$CYAN" "  Scale service:    docker service scale fds-worker=3"
print_color "$CYAN" "  Update service:   docker service update fds-worker"
print_color "$CYAN" "  Remove service:   docker service rm fds-worker"
print_color "$CYAN" "  Inspect service:  docker service inspect fds-worker"

print_color "$YELLOW" ""
print_color "$YELLOW" "To verify on worker nodes:"
print_color "$CYAN" "  Windows:  docker ps"
print_color "$CYAN" "  Windows:  docker logs \$(docker ps -q -f name=fds-worker)"

echo ""