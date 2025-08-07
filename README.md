# FDS Docker Swarm - Distributed FDS Simulation System

> **⚠️ IMPORTANT DISCLAIMER**
> 
> This project was developed using AI-assisted coding (Anthropic Claude) as a pilot implementation for internal network use only.
> 
> **Security Notice:**
> - This system is designed for **isolated, trusted internal networks only**
> - **DO NOT expose this system to the internet or untrusted networks**
> - Simple username/password authentication is used for SMB shares
> - No enterprise security features (AD/LDAP, encryption, etc.) are implemented
> - Security vulnerabilities may exist and are not guaranteed to be addressed
> 
> **Use at your own risk.** The authors assume no responsibility for security breaches or data loss.

## Overview

A Docker Swarm-based distributed system for processing Fire Dynamics Simulator (FDS) files generated from Pyrosim. This pilot version focuses on core functionality with basic monitoring capabilities.

## System Architecture

```
┌─────────────────┐     ┌──────────────────┐     ┌─────────────────┐
│  Host PC        │────▶│ Manager Node     │────▶│ Worker Nodes    │
│  (Windows+SMB)  │     │ (Ubuntu+Swarm)   │     │ (Windows+FDS)   │
└─────────────────┘     └──────────────────┘     └─────────────────┘
         │                       │                         │
         └───────────────────────┴─────────────────────────┘
                          SMB Network Share
                    (Input/Calculating/Result)
```

### Core Components

- **Host PC**: Windows machine with Pyrosim and SMB shared folders
- **Manager Node**: Ubuntu server orchestrating the Docker Swarm
- **Worker Nodes**: Windows machines with Docker Desktop running FDS
- **Services**:
  - Scheduler: Monitors Input folder and queues jobs
  - Worker: Processes FDS simulations
  - Monitor: Web dashboard (http://manager-ip:8080)
  - Redis: Job queue management

## Quick Start Installation

### Prerequisites

- **Host PC**: Windows 10/11 with administrative privileges
- **Manager**: Ubuntu 20.04+ with sudo access
- **Workers**: Windows 10/11 with Docker Desktop installed
- All machines must be on the same network

### Installation Steps

#### Step 1: Host PC Setup (Windows)

Open PowerShell as Administrator and run:

```powershell
# Clone or download the repository
git clone [repository-url]
cd FDSDockerSwarm

# Run the host helper script
.\setup-scripts\setup-host-helper.ps1

# The script will:
# - Create SMB share with required folders
# - Configure firewall rules
# - Generate environment file (generated.env)
# - Provide instructions for next steps
```

#### Step 2: Manager Node Setup (Ubuntu)

```bash
# Clone the repository
git clone [repository-url]
cd FDSDockerSwarm

# Copy generated.env from Host PC to:
# setup-scripts/installation/manager node installation/generated.env

# Run the manager helper script
sudo bash setup-scripts/setup-manager-helper.sh

# The script will:
# - Verify SMB connectivity
# - Initialize Docker Swarm
# - Display worker join token
# - Wait for workers to join
# - Deploy services when ready
```

#### Step 3: Worker Node Setup (Windows)

On each worker machine, open PowerShell as Administrator:

```powershell
# Navigate to repository
cd FDSDockerSwarm

# Run worker helper script with Manager IP and Token
.\setup-scripts\setup-worker-helper.ps1 -ManagerIP <MANAGER_IP> -Token "<SWARM_TOKEN>"

# Get these values from the Manager setup output
```

#### Step 4: Verify Installation

After all workers have joined:

```bash
# On Manager node - check nodes
docker node ls

# Check services
docker service ls

# Access web dashboard
http://<manager-ip>:8080
```

## Usage

### Submitting FDS Jobs

1. Export FDS project from Pyrosim
2. Copy project folder to `\\host-pc\FDS_Share\Input\`
3. System automatically detects and processes the job
4. Monitor progress via web dashboard
5. Results appear in `\\host-pc\FDS_Share\Result\`

### Diagnostic Tools

Each helper script includes diagnostic capabilities:

```powershell
# Host PC diagnostics
.\setup-scripts\setup-host-helper.ps1 -Diagnose

# Worker diagnostics
.\setup-scripts\setup-worker-helper.ps1 -Diagnose
```

```bash
# Manager diagnostics
sudo bash setup-scripts/setup-manager-helper.sh --diagnose
```

### Scaling Workers

```bash
# Adjust number of worker containers
docker service scale fds-orchestrator_worker=6
```

## Operational Commands

### Service Management

```bash
# View service status
docker service ls
docker service ps fds-orchestrator_worker

# View logs
docker service logs -f fds-orchestrator_scheduler
docker service logs -f fds-orchestrator_worker
docker service logs -f fds-orchestrator_monitor

# Update service
docker service update --force fds-orchestrator_worker
```

### Troubleshooting

#### Worker Not Processing Jobs
1. Check worker logs: `docker service logs fds-orchestrator_worker`
2. Verify SMB mount: Test access to `\\host-pc\FDS_Share`
3. Check Redis connectivity

#### Network Issues
1. Verify firewall ports:
   - Manager: 2377, 7946, 4789
   - Host: 445 (SMB)
2. Test connectivity between nodes
3. Run diagnostic scripts

#### Docker Swarm Issues
```bash
# Check swarm status
docker info

# Reinitialize if needed (Manager)
docker swarm leave --force
docker swarm init

# Rejoin worker
docker swarm leave --force
docker swarm join --token <TOKEN> <MANAGER_IP>:2377
```

## Environment Variables

Required in `.env` file (generated automatically by host setup):
- `SMB_SERVER`: Host PC IP address
- `SMB_SHARE`: Share name (FDS_Share)
- `SMB_USER`: SMB username
- `SMB_PASSWORD`: SMB password

## Limitations and Known Issues

### Pilot Version Limitations
- No performance optimizations (compression, bandwidth management)
- Basic error handling without automatic recovery
- Simple authentication (username/password only)
- No email/Slack notifications
- Manual intervention required for failed jobs

### Security Considerations
- **Internal use only** - not suitable for internet-facing deployments
- No encryption for SMB traffic
- Credentials stored in plain text in .env file
- No audit logging or access control
- No protection against malicious FDS files

### Future Enhancements (Post-Pilot)
- Performance optimizations
- Advanced monitoring and alerting
- Automated failure recovery
- Enterprise authentication (AD/LDAP)
- Log aggregation with Loki/Grafana
- Real-time progress tracking

## Support and Contribution

This is a pilot project developed with AI assistance. For issues or questions:
1. Run diagnostic scripts first
2. Check logs for error messages
3. Verify network connectivity
4. Ensure all prerequisites are met

## License

This project must be used in compliance with FDS license terms. The FDS software itself is not included and must be obtained separately.

## Credits

- Developed with assistance from Anthropic Claude
- FDS by NIST (National Institute of Standards and Technology)
- Pyrosim by Thunderhead Engineering

---

**Remember**: This is a pilot system for internal use only. Always maintain proper backups and test in a safe environment before production use.