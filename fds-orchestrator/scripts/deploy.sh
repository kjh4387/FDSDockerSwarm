#!/bin/bash

# FDS Orchestrator Deployment Script

set -e

echo "FDS Orchestrator Deployment Script"
echo "=================================="

# Check if .env file exists
if [ ! -f .env ]; then
    echo "Error: .env file not found!"
    echo "Please copy .env.example to .env and configure it:"
    echo "  cp .env.example .env"
    exit 1
fi

# Load environment variables
export $(grep -v '^#' .env | xargs)

# Check if running in Docker Swarm mode
if ! docker info | grep -q "Swarm: active"; then
    echo "Error: Docker is not in Swarm mode!"
    echo "Please initialize Swarm first:"
    echo "  docker swarm init"
    exit 1
fi

echo ""
echo "Building Docker images..."
echo "------------------------"

# Build images
echo "Building scheduler image..."
docker build -t fds-scheduler:latest ./services/scheduler/

echo "Building worker image..."
docker build -t fds-worker:latest ./services/worker/

echo "Building monitor image..."
docker build -t fds-monitor:latest ./services/monitor/

echo ""
echo "Deploying stack..."
echo "-----------------"

# Deploy the stack
docker stack deploy -c docker-compose.yml fds-orchestrator

echo ""
echo "Deployment complete!"
echo ""
echo "Services status:"
docker service ls | grep fds-orchestrator

echo ""
echo "To view logs:"
echo "  docker service logs -f fds-orchestrator_scheduler"
echo "  docker service logs -f fds-orchestrator_worker"
echo "  docker service logs -f fds-orchestrator_monitor"

echo ""
echo "Monitor dashboard will be available at:"
echo "  http://localhost:8080"

echo ""
echo "To scale workers:"
echo "  docker service scale fds-orchestrator_worker=4"

echo ""
echo "To remove the stack:"
echo "  docker stack rm fds-orchestrator"