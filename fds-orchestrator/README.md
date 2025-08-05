# FDS Orchestrator - Pilot Deployment Guide

## System Architecture

1. **Main Computer (Windows)**: Pyrosim + SMB File Share
2. **Orchestrator (Ubuntu Server)**: Docker Swarm Manager
3. **Worker Nodes**: Any OS with Docker (Linux recommended for performance)

## Prerequisites

### Windows Main Computer
- Pyrosim installed
- SMB file sharing enabled
- Folders: FDS_Input, FDS_Calculating, FDS_Result

### Ubuntu Orchestrator Server
- Docker installed
- Docker Swarm initialized
- SMB client tools (cifs-utils)

### Worker Nodes
- Docker installed
- FDS installed locally
- Access to SMB shares

## Setup Instructions

### 1. Windows Main Computer Setup

Create and share the FDS folders:

```powershell
# Create folders
New-Item -ItemType Directory -Path "C:\FDS_Share\FDS_Input" -Force
New-Item -ItemType Directory -Path "C:\FDS_Share\FDS_Calculating" -Force
New-Item -ItemType Directory -Path "C:\FDS_Share\FDS_Result" -Force

# Create SMB share (run as Administrator)
New-SmbShare -Name "FDS_Share" -Path "C:\FDS_Share" -FullAccess "Everyone"

# Or create a dedicated user for security
$Password = ConvertTo-SecureString "YourSecurePassword" -AsPlainText -Force
New-LocalUser -Name "FDS_User" -Password $Password
New-SmbShare -Name "FDS_Share" -Path "C:\FDS_Share" -FullAccess "FDS_User"
```

### 2. Ubuntu Orchestrator Setup

```bash
# Install Docker
curl -fsSL https://get.docker.com -o get-docker.sh
sudo sh get-docker.sh

# Install SMB client
sudo apt update
sudo apt install -y cifs-utils

# Create mount point
sudo mkdir -p /mnt/fds_share

# Mount SMB share
sudo mount -t cifs //WINDOWS_IP/FDS_Share /mnt/fds_share \
  -o username=FDS_User,password=YourPassword,uid=1000,gid=1000

# Clone/copy the orchestrator files
cd /opt
git clone [repository] fds-orchestrator
cd fds-orchestrator

# Configure environment
cp .env.example .env
nano .env  # Edit with your settings

# Initialize Docker Swarm
docker swarm init
```

### 3. Worker Node Setup

#### For Linux Workers:

```bash
# Install Docker
curl -fsSL https://get.docker.com -o get-docker.sh
sudo sh get-docker.sh

# Install FDS
# Download FDS Linux version from NIST
wget https://github.com/firemodels/fds/releases/download/FDS6.7.9/FDS6.7.9_SMV6.7.21_lnx.sh
chmod +x FDS6.7.9_SMV6.7.21_lnx.sh
sudo ./FDS6.7.9_SMV6.7.21_lnx.sh

# Mount SMB share
sudo mkdir -p /mnt/fds_share
sudo mount -t cifs //WINDOWS_IP/FDS_Share /mnt/fds_share \
  -o username=FDS_User,password=YourPassword

# Join Docker Swarm
docker swarm join --token SWMTKN-1-xxxxx ORCHESTRATOR_IP:2377
```

#### For Windows Workers:

```powershell
# Install Docker Desktop for Windows

# Install FDS (if not already installed)
# Download and install from NIST website

# Mount SMB share
net use Z: \\WINDOWS_MAIN_IP\FDS_Share /user:FDS_User YourPassword

# Create mount point for Docker
New-Item -ItemType Directory -Path "C:\mnt" -Force
cmd /c mklink /D C:\mnt\fds_share Z:\

# Join Docker Swarm
docker swarm join --token SWMTKN-1-xxxxx ORCHESTRATOR_IP:2377
```

### 4. Deploy the Stack

On the Ubuntu Orchestrator:

```bash
cd /opt/fds-orchestrator

# Make deploy script executable
chmod +x scripts/deploy.sh

# Deploy the stack
./scripts/deploy.sh
```

## Configuration (.env file)

Key settings to configure:

```bash
# SMB Configuration
SMB_SERVER=192.168.1.100     # Windows main computer IP
SMB_SHARE=FDS_Share
SMB_USER=FDS_User
SMB_PASSWORD=YourPassword

# Mount paths
SMB_MOUNT_PATH=/mnt/fds_share

# FDS Configuration (adjust based on worker OS)
# For Linux workers:
FDS_EXECUTABLE=fds
FDS_PATH=/usr/local/bin

# For Windows workers:
# FDS_EXECUTABLE=fds.exe
# FDS_PATH=C:\Program Files\FDS\FDS6\bin

# Worker settings
WORKER_REPLICAS=2
```

## Usage

### Submit Jobs

1. Export FDS project from Pyrosim on Windows main computer
2. Save/copy the project folder to `C:\FDS_Share\FDS_Input\`
3. The scheduler will automatically detect and process it

### Monitor Progress

Open browser on any computer:
```
http://UBUNTU_ORCHESTRATOR_IP:8080
```

### Collect Results

Completed simulations appear in `C:\FDS_Share\FDS_Result\` on Windows main computer

## Management Commands

### Check Services
```bash
docker service ls
docker service ps fds-orchestrator_worker
```

### View Logs
```bash
docker service logs -f fds-orchestrator_scheduler
docker service logs -f fds-orchestrator_worker
docker service logs -f fds-orchestrator_monitor
```

### Scale Workers
```bash
docker service scale fds-orchestrator_worker=5
```

### Update Services
```bash
docker service update --image fds-worker:latest fds-orchestrator_worker
```

### Remove Stack
```bash
docker stack rm fds-orchestrator
```

## Troubleshooting

### Worker Can't Find FDS
- Verify FDS is installed on worker nodes
- Check FDS_PATH in .env file
- For containers, ensure FDS directory is mounted

### SMB Mount Issues
- Check network connectivity
- Verify credentials
- Test manual mount first

### Jobs Stuck in Queue
- Check worker logs
- Verify Redis connectivity
- Ensure workers are running

## Notes

- Failed jobs remain in FDS_Calculating for manual inspection
- Workers can be any OS with Docker and FDS installed
- Linux workers generally perform better than Windows
- The system uses simple polling (30 seconds) for job detection