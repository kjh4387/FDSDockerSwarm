#!/bin/bash

# ============================================
# Docker Swarm Status Check Script
# ============================================
# Run this on the manager node to check swarm and worker status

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
print_color "$CYAN" " Docker Swarm Status Check"
print_color "$CYAN" "=========================================="
echo ""

# Check if this is a manager node
IS_MANAGER=$(docker info --format '{{.Swarm.ControlAvailable}}' 2>/dev/null)
if [[ "$IS_MANAGER" != "true" ]]; then
    print_color "$RED" "This script must be run on a manager node"
    exit 1
fi

# 1. Basic Swarm Info
print_color "$YELLOW" "[1/8] Swarm Information"
print_color "$BLUE" "  Swarm ID: $(docker info --format '{{.Swarm.Cluster.ID}}' 2>/dev/null)"
print_color "$BLUE" "  Node ID: $(docker info --format '{{.Swarm.NodeID}}' 2>/dev/null)"
print_color "$BLUE" "  Manager Status: $(docker info --format '{{.Swarm.ManagerStatus}}' 2>/dev/null || echo 'N/A')"

# 2. List all nodes
print_color "$YELLOW" "[2/8] Nodes in Swarm"
docker node ls
echo ""

# Count nodes by status
TOTAL_NODES=$(docker node ls -q | wc -l)
READY_NODES=$(docker node ls --filter "status=ready" -q | wc -l)
MANAGER_NODES=$(docker node ls --filter "role=manager" -q | wc -l)
WORKER_NODES=$(docker node ls --filter "role=worker" -q | wc -l)

print_color "$BLUE" "  Total Nodes: $TOTAL_NODES"
print_color "$BLUE" "  Ready Nodes: $READY_NODES"
print_color "$BLUE" "  Managers: $MANAGER_NODES"
print_color "$BLUE" "  Workers: $WORKER_NODES"

# 3. Check for Windows nodes
print_color "$YELLOW" "[3/8] Windows Worker Detection"
WINDOWS_NODES=$(docker node ls --format "{{.ID}}" | while read node_id; do
    OS=$(docker node inspect $node_id --format '{{.Description.Platform.OS}}' 2>/dev/null)
    if [[ "$OS" == "windows" ]]; then
        echo $node_id
    fi
done | wc -l)

if [[ $WINDOWS_NODES -gt 0 ]]; then
    print_color "$GREEN" "  ✓ Found $WINDOWS_NODES Windows node(s)"
else
    print_color "$YELLOW" "  ! No Windows nodes detected"
fi

# 4. Detailed node information
print_color "$YELLOW" "[4/8] Detailed Node Information"
docker node ls --format "{{.ID}}" | while read node_id; do
    NODE_INFO=$(docker node inspect $node_id --format 'Hostname: {{.Description.Hostname}}, Status: {{.Status.State}}, Platform: {{.Description.Platform.OS}}/{{.Description.Platform.Architecture}}, IP: {{.Status.Addr}}' 2>/dev/null)
    print_color "$BLUE" "  $NODE_INFO"
done

# 5. Check services
print_color "$YELLOW" "[5/8] Services Status"
SERVICE_COUNT=$(docker service ls -q 2>/dev/null | wc -l)
if [[ $SERVICE_COUNT -gt 0 ]]; then
    docker service ls
    echo ""
    
    # Check FDS orchestrator services specifically
    print_color "$BLUE" "  FDS Orchestrator Services:"
    docker service ls | grep -E "fds-orchestrator|scheduler|worker|monitor" || print_color "$YELLOW" "    No FDS orchestrator services found"
else
    print_color "$YELLOW" "  No services deployed"
fi

# 6. Check Redis for worker registration
print_color "$YELLOW" "[6/8] Redis Worker Registry"
if docker service ps fds-orchestrator_redis 2>/dev/null | grep -q Running; then
    # Get Redis container ID
    REDIS_CONTAINER=$(docker ps --filter "label=com.docker.swarm.service.name=fds-orchestrator_redis" --format "{{.ID}}" | head -1)
    
    if [[ ! -z "$REDIS_CONTAINER" ]]; then
        print_color "$BLUE" "  Checking Redis for registered workers..."
        
        # Check worker registry in Redis
        docker exec $REDIS_CONTAINER redis-cli SMEMBERS "workers:available" 2>/dev/null | while read worker; do
            if [[ ! -z "$worker" ]]; then
                print_color "$GREEN" "    ✓ Worker: $worker"
            fi
        done
        
        # Check job queue
        QUEUE_LENGTH=$(docker exec $REDIS_CONTAINER redis-cli LLEN "fds:job:queue" 2>/dev/null || echo "0")
        print_color "$BLUE" "  Job Queue Length: $QUEUE_LENGTH"
    else
        print_color "$YELLOW" "  Redis container not found"
    fi
else
    print_color "$YELLOW" "  Redis service not running"
fi

# 7. Network check
print_color "$YELLOW" "[7/8] Overlay Networks"
docker network ls --filter driver=overlay --format "table {{.Name}}\t{{.ID}}\t{{.Scope}}"

# 8. Troubleshooting checks
print_color "$YELLOW" "[8/8] Troubleshooting Information"

# Check for pending nodes
PENDING_NODES=$(docker node ls --filter "status=down" -q | wc -l)
if [[ $PENDING_NODES -gt 0 ]]; then
    print_color "$RED" "  ⚠ Found $PENDING_NODES node(s) in DOWN state"
    docker node ls --filter "status=down"
fi

# Check for unreachable nodes
UNREACHABLE_NODES=$(docker node ls --format "{{.ID}} {{.Status}}" | grep -i "unreachable" | wc -l)
if [[ $UNREACHABLE_NODES -gt 0 ]]; then
    print_color "$RED" "  ⚠ Found $UNREACHABLE_NODES unreachable node(s)"
fi

# Check join tokens
print_color "$BLUE" "  Current join tokens:"
print_color "$CYAN" "    Worker token: $(docker swarm join-token -q worker)"
print_color "$CYAN" "    Manager token: $(docker swarm join-token -q manager)"

# ============================================
# Recommendations
# ============================================

print_color "$CYAN" ""
print_color "$CYAN" "=========================================="
print_color "$CYAN" " Diagnostic Summary"
print_color "$CYAN" "=========================================="

if [[ $WORKER_NODES -eq 0 ]]; then
    print_color "$YELLOW" ""
    print_color "$YELLOW" "No worker nodes found. Possible issues:"
    print_color "$YELLOW" "  1. Worker failed to join - check worker logs"
    print_color "$YELLOW" "  2. Network connectivity issues between nodes"
    print_color "$YELLOW" "  3. Firewall blocking ports 2377, 7946, 4789"
    print_color "$YELLOW" ""
    print_color "$YELLOW" "To debug Windows worker:"
    print_color "$CYAN" "  On Windows: docker info"
    print_color "$CYAN" "  On Windows: docker swarm leave --force"
    print_color "$CYAN" "  Then rejoin with correct token"
elif [[ $READY_NODES -lt $TOTAL_NODES ]]; then
    print_color "$YELLOW" ""
    print_color "$YELLOW" "Some nodes are not ready. Check:"
    print_color "$CYAN" "  docker node inspect <node-id>"
    print_color "$CYAN" "  docker node update --availability active <node-id>"
else
    print_color "$GREEN" ""
    print_color "$GREEN" "✓ Swarm cluster appears healthy"
    print_color "$GREEN" "  Total nodes: $TOTAL_NODES (Managers: $MANAGER_NODES, Workers: $WORKER_NODES)"
fi

print_color "$BLUE" ""
print_color "$BLUE" "Useful commands:"
print_color "$CYAN" "  Remove stale node: docker node rm <node-id>"
print_color "$CYAN" "  Promote to manager: docker node promote <node-id>"
print_color "$CYAN" "  Demote to worker: docker node demote <node-id>"
print_color "$CYAN" "  Update availability: docker node update --availability <active|pause|drain> <node-id>"

echo ""