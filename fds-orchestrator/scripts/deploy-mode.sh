#!/bin/bash

# FDS Orchestrator Deployment Mode Selector
# Usage: ./deploy-mode.sh [single|multi]

set -e

MODE=${1:-single}
STACK_NAME="fds-orchestrator"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

echo -e "${GREEN}FDS Orchestrator Deployment Script${NC}"
echo "======================================"

# Check if running as root or with sudo
if [[ $EUID -ne 0 ]]; then
   echo -e "${RED}This script must be run as root or with sudo${NC}" 
   exit 1
fi

# Check if Docker Swarm is initialized
if ! docker info | grep -q "Swarm: active"; then
    echo -e "${YELLOW}Docker Swarm is not initialized. Initializing...${NC}"
    docker swarm init
fi

# Function to deploy single-node configuration
deploy_single_node() {
    echo -e "${GREEN}Deploying in SINGLE-NODE mode...${NC}"
    
    # Check if .env file exists
    if [ ! -f .env ]; then
        echo -e "${RED}.env file not found!${NC}"
        echo "Please create .env file with required configuration"
        exit 1
    fi
    
    # Build images
    echo "Building Docker images..."
    docker-compose -f docker-compose.single-node.yml build
    
    # Deploy stack
    echo "Deploying stack..."
    docker stack deploy -c docker-compose.single-node.yml $STACK_NAME
    
    echo -e "${GREEN}Single-node deployment complete!${NC}"
    echo "Workers will run on the manager node with low priority"
}

# Function to deploy multi-node configuration  
deploy_multi_node() {
    echo -e "${GREEN}Deploying in MULTI-NODE mode...${NC}"
    
    # Check if .env file exists
    if [ ! -f .env ]; then
        echo -e "${RED}.env file not found!${NC}"
        echo "Please create .env file with required configuration"
        exit 1
    fi
    
    # Check if worker nodes are available
    WORKER_COUNT=$(docker node ls --filter role=worker -q | wc -l)
    if [ $WORKER_COUNT -eq 0 ]; then
        echo -e "${YELLOW}Warning: No worker nodes found!${NC}"
        echo "Workers will fail to deploy until worker nodes are added"
        echo "Add worker nodes using: docker swarm join-token worker"
        read -p "Continue anyway? (y/n): " -n 1 -r
        echo
        if [[ ! $REPLY =~ ^[Yy]$ ]]; then
            exit 1
        fi
    else
        echo -e "${GREEN}Found $WORKER_COUNT worker node(s)${NC}"
    fi
    
    # Build images
    echo "Building Docker images..."
    docker-compose build
    
    # Deploy stack
    echo "Deploying stack..."
    docker stack deploy -c docker-compose.yml $STACK_NAME
    
    echo -e "${GREEN}Multi-node deployment complete!${NC}"
    echo "Workers will run on worker nodes with low priority"
}

# Function to remove stack
remove_stack() {
    echo -e "${YELLOW}Removing existing stack...${NC}"
    docker stack rm $STACK_NAME
    
    # Wait for stack to be removed
    echo "Waiting for stack removal..."
    while docker stack ps $STACK_NAME >/dev/null 2>&1; do
        sleep 2
    done
    echo "Stack removed"
}

# Function to show status
show_status() {
    echo -e "${GREEN}Current Deployment Status:${NC}"
    echo "=========================="
    
    # Show nodes
    echo -e "\n${YELLOW}Swarm Nodes:${NC}"
    docker node ls
    
    # Show services
    echo -e "\n${YELLOW}Services:${NC}"
    docker service ls | grep $STACK_NAME || echo "No services deployed"
    
    # Show stack
    echo -e "\n${YELLOW}Stack Tasks:${NC}"
    docker stack ps $STACK_NAME --no-trunc 2>/dev/null || echo "No stack deployed"
}

# Main logic
case $MODE in
    single)
        # Check if stack exists
        if docker stack ls | grep -q $STACK_NAME; then
            remove_stack
        fi
        deploy_single_node
        ;;
    multi)
        # Check if stack exists
        if docker stack ls | grep -q $STACK_NAME; then
            remove_stack
        fi
        deploy_multi_node
        ;;
    status)
        show_status
        ;;
    remove)
        remove_stack
        ;;
    *)
        echo -e "${RED}Invalid mode: $MODE${NC}"
        echo "Usage: $0 [single|multi|status|remove]"
        echo ""
        echo "Modes:"
        echo "  single  - Deploy all services on manager node (testing)"
        echo "  multi   - Deploy workers on worker nodes (production)"
        echo "  status  - Show current deployment status"
        echo "  remove  - Remove the stack"
        exit 1
        ;;
esac

# Show final status
if [[ "$MODE" == "single" ]] || [[ "$MODE" == "multi" ]]; then
    echo ""
    echo "Waiting for services to start..."
    sleep 5
    show_status
    
    echo ""
    echo -e "${GREEN}Deployment Summary:${NC}"
    echo "==================="
    echo "Dashboard URL: http://$(hostname -I | awk '{print $1}'):8080"
    echo "Mode: $MODE"
    echo ""
    echo "Commands:"
    echo "  View logs:        docker service logs -f ${STACK_NAME}_worker"
    echo "  Scale workers:    docker service scale ${STACK_NAME}_worker=N"
    echo "  Check status:     $0 status"
    echo "  Remove stack:     $0 remove"
fi