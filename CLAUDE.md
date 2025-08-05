# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

FDS Orchestrator is a pilot distributed system for processing Fire Dynamics Simulator (FDS) files generated from Pyrosim using Docker Swarm. This pilot version focuses on core functionality and monitoring without performance optimizations.

## Pilot Scope

### Primary Goals
1. **Working System**: Functional FDS job processing (performance not critical)
2. **Online Dashboard**: Web-based monitoring interface

### Out of Scope for Pilot
- Performance optimizations (compression, bandwidth management)
- Email/Slack notifications
- Advanced security features (AD/LDAP)
- Automated recovery mechanisms
- Log aggregation with Loki

## System Architecture

### Core Components

1. **Main Computer (Windows)**
   - Runs Pyrosim for FDS project creation
   - Provides SMB network shares with folder structure: Input/Calculating/Result
   - Simple username/password authentication

2. **Orchestrator Server (Ubuntu)**
   - **Task Scheduler**: Basic monitoring of Input folder
   - **Queue Manager**: Redis for simple job queue
   - **Monitor Service**: Web dashboard for status viewing

3. **Worker Nodes**
   - Windows hosts with Docker Desktop
   - Basic FDS execution without optimization
   - Simple file movement between folders

### Simplified Storage Flow
1. Input: SMB → Container
2. Processing: Container working directory
3. Output: Container → SMB Result folder

## Key Commands

### Deploy the Stack
```bash
# From fds-orchestrator directory
docker stack deploy -c docker-compose.yml fds-orchestrator
```

### Build Service Images
```bash
# Build individual services
docker-compose build scheduler
docker-compose build worker
docker-compose build monitor
```

### Monitor Services
```bash
# Check service status
docker service ls
docker service ps fds-orchestrator_worker

# View logs
docker service logs -f fds-orchestrator_scheduler
docker service logs -f fds-orchestrator_worker
docker service logs -f fds-orchestrator_monitor
```

### Scale Workers
```bash
docker service scale fds-orchestrator_worker=6
```

## Implementation Details

### Basic Job Processing

1. **Simple File Movement**
   - Monitor Input folder for new project directories
   - Move complete directories to Calculating folder
   - Run FDS on .fds files
   - Move results to Result folder when complete

2. **Job Queue**
   - Redis list for simple FIFO queue
   - Basic job status tracking (pending, running, completed, failed)

3. **Error Handling**
   - Log failures but no automatic retry
   - Failed jobs remain in Calculating folder for manual inspection

### Web Dashboard

1. **Status Display**
   - Current jobs in queue
   - Running jobs with worker assignment
   - Completed and failed job history
   - Simple refresh mechanism (no websockets needed)

2. **Basic Metrics**
   - Number of jobs by status
   - Worker availability
   - Simple job runtime tracking

## Technology Stack (Pilot Version)

- **Container Orchestration**: Docker Swarm (1 Manager + N Workers)
- **File Sharing**: SMB (standard network)
- **Job Queue**: Redis (simple list-based queue)
- **Web Dashboard**: Python Flask/FastAPI + Basic HTML/JS
- **Simulation**: FDS Windows version in containers

## Environment Variables

Required in `.env` file:
- `SMB_SERVER`: Windows host IP
- `SMB_SHARE`: Share name (typically "FDS_Share")
- `SMB_USER`: SMB username
- `SMB_PASSWORD`: SMB password
- `SMB_MOUNT_PATH`: Local mount path (e.g., `/mnt/fds_share`)

## Pilot Implementation

### Minimum Viable Components

1. **services/scheduler/scheduler.py**: 
   - Simple folder polling (every 30 seconds)
   - Move complete directories from Input to Calculating
   - Add jobs to Redis queue

2. **services/monitor/monitor.py**: 
   - Flask web server on port 8080
   - Display job queue and status
   - Manual page refresh

3. **Worker Enhancement**:
   - Already partially implemented in worker.py
   - Needs Dockerfile with FDS installation

4. **Basic Scripts**:
   - `scripts/deploy.sh`: Simple stack deployment
   - `.env.example`: Template with SMB credentials

### Future Enhancements (Post-Pilot)
- Performance optimizations
- Automated failure recovery
- Real-time progress tracking
- Advanced monitoring and alerting