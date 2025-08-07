# FDS Docker Swarm Worker Node Setup Guide

## Overview
This guide explains how to add worker nodes to the FDS Docker Swarm cluster for distributed FDS simulation processing. Worker nodes can be either **Linux (Ubuntu)** or **Windows** machines.

## Prerequisites

### Linux Worker Requirements
- **OS**: Ubuntu 20.04 or 22.04 LTS
- **CPU**: Minimum 2 cores (4+ recommended)
- **RAM**: Minimum 4GB (8GB+ recommended)
- **Storage**: 20GB free space
- **Network**: Access to manager node and Windows SMB share

### Windows Worker Requirements
- **OS**: Windows 10/11 Pro/Enterprise or Windows Server 2019/2022
- **CPU**: Minimum 2 cores (4+ recommended)
- **RAM**: Minimum 8GB (16GB+ recommended)
- **Storage**: 40GB free space (Docker Desktop needs more space)
- **Features**: Hyper-V or WSL2 enabled
- **Network**: Access to manager node and SMB share

### Network Ports
The following ports must be open between manager and worker nodes:
- `2377/tcp`: Docker Swarm cluster management
- `7946/tcp,udp`: Container network discovery
- `4789/udp`: Overlay network traffic

## Setup Methods

### Method 1: Automated Package Setup (Recommended)

#### On Manager Node:
1. Create the worker setup package:
```bash
cd /opt/fds-orchestrator/setup-scripts
sudo bash worker-setup-package.sh
```

This creates `fds-worker-setup.tar.gz` containing:
- Setup scripts
- Join token (valid 24 hours)
- Configuration files
- SMB mount information

2. Transfer package to worker:
```bash
./transfer-to-worker.sh <WORKER_IP>
# Or manually:
scp fds-worker-setup.tar.gz ubuntu@<WORKER_IP>:~/
```

#### On Worker Node:
1. Extract and run setup:
```bash
tar -xzf fds-worker-setup.tar.gz
cd fds-worker-setup
./auto-setup.sh
```

2. Mount SMB share:
```bash
# Get SMB details from worker-config.txt
cat worker-config.txt

# Mount with your credentials
sudo mount -t cifs //<WINDOWS_IP>/<SHARE_NAME> /mnt/fds_share \
  -o username=<USER>,password=<PASSWORD>,vers=3.0,uid=0,gid=0,file_mode=0777,dir_mode=0777
```

### Method 2: Manual Setup

#### On Manager Node:
1. Get the join token:
```bash
docker swarm join-token worker
```

Output will show:
```
docker swarm join --token SWMTKN-1-xxxxx... <MANAGER_IP>:2377
```

#### On Worker Node:
1. Copy setup script:
```bash
# Download or copy setup-worker-node.sh to the worker
wget https://your-repo/setup-worker-node.sh
# Or
scp manager:/opt/fds-orchestrator/setup-scripts/setup-worker-node.sh ./
```

2. Run setup with manager IP and token:
```bash
sudo bash setup-worker-node.sh <MANAGER_IP> <JOIN_TOKEN>
```

Example:
```bash
sudo bash setup-worker-node.sh 192.168.0.5 "SWMTKN-1-49nj7cm..."
```

3. Mount SMB share:
```bash
sudo mount -t cifs //192.168.0.10/FDS_Share /mnt/fds_share \
  -o username=fds_user,password=your_password,vers=3.0
```

### Method 3: Step-by-Step Manual Setup

If scripts fail, follow these manual steps:

1. **Install Docker**:
```bash
# Update system
sudo apt update && sudo apt upgrade -y

# Install Docker
curl -fsSL https://get.docker.com -o get-docker.sh
sudo sh get-docker.sh

# Start Docker
sudo systemctl start docker
sudo systemctl enable docker
```

2. **Configure System**:
```bash
# Install SMB client
sudo apt install -y cifs-utils

# Create mount directory
sudo mkdir -p /mnt/fds_share

# Set system limits
echo "* soft nofile 65536" | sudo tee -a /etc/security/limits.conf
echo "* hard nofile 65536" | sudo tee -a /etc/security/limits.conf
```

3. **Configure Firewall**:
```bash
# If using UFW
sudo ufw allow 2377/tcp
sudo ufw allow 7946/tcp
sudo ufw allow 7946/udp
sudo ufw allow 4789/udp
```

4. **Join Swarm**:
```bash
# Run the join command from manager
docker swarm join --token <TOKEN> <MANAGER_IP>:2377
```

## Verification

### On Manager Node:
Check that the worker has joined:
```bash
docker node ls
```

Expected output:
```
ID                            HOSTNAME    STATUS    AVAILABILITY   MANAGER STATUS
xxxxxxxxxxxxxxxxxxxx          manager     Ready     Active         Leader
yyyyyyyyyyyyyyyyyyyy    *     worker1     Ready     Active
```

### On Worker Node:
Verify setup:
```bash
# Check Docker Swarm status
docker info | grep Swarm
# Output: Swarm: active

# Check worker info
cat /opt/fds-worker-info.txt

# Verify SMB mount
df -h | grep fds_share
```

## Deploy Services

After workers join, deploy services on manager:

1. **Multi-node deployment**:
```bash
cd /opt/fds-orchestrator
sudo ./scripts/deploy-mode.sh multi
```

2. **Scale workers based on nodes**:
```bash
# Check node count
docker node ls

# Scale workers (e.g., 2 per node)
docker service scale fds-orchestrator_worker=4
```

## Persistent SMB Mount

To mount SMB share automatically on boot:

1. Create credentials file:
```bash
sudo nano /etc/samba/credentials

# Add:
username=fds_user
password=your_password
domain=WORKGROUP
```

2. Secure the file:
```bash
sudo chmod 600 /etc/samba/credentials
```

3. Add to fstab:
```bash
echo "//192.168.0.10/FDS_Share /mnt/fds_share cifs credentials=/etc/samba/credentials,vers=3.0,uid=0,gid=0,file_mode=0777,dir_mode=0777,_netdev 0 0" | sudo tee -a /etc/fstab
```

4. Test mount:
```bash
sudo mount -a
```

## Monitoring

### Check Worker Performance:
```bash
# On worker node
docker stats

# Check nice levels
ps aux | grep fds
```

### View Worker Logs:
```bash
# On manager
docker service logs -f fds-orchestrator_worker
```

### Monitor Resources:
```bash
# On manager
cd /opt/fds-orchestrator
sudo ./scripts/monitor-resources.sh
```

## Troubleshooting

### Worker Not Joining
- Check network connectivity: `ping <MANAGER_IP>`
- Verify firewall ports are open
- Ensure token hasn't expired (24 hour limit)
- Check Docker is running: `sudo systemctl status docker`

### SMB Mount Fails
- Verify Windows share permissions
- Check credentials are correct
- Try different SMB versions: `vers=2.0` or `vers=3.1.1`
- Test with smbclient: `smbclient -L //<WINDOWS_IP> -U <USER>`

### Worker Shows as Down
- Check Docker service: `sudo systemctl restart docker`
- Verify network connectivity
- Check system resources: `free -h`, `df -h`
- Review logs: `journalctl -u docker -f`

### Removing a Worker

On worker node:
```bash
docker swarm leave
```

On manager node (force remove):
```bash
docker node rm <NODE_ID> --force
```

## Security Considerations

1. **Join Token Security**:
   - Tokens expire after 24 hours
   - Rotate tokens regularly: `docker swarm join-token --rotate worker`

2. **SMB Credentials**:
   - Never commit credentials to version control
   - Use secure credential storage
   - Consider using SMB encryption

3. **Network Security**:
   - Use firewall rules to restrict access
   - Consider VPN for cross-network deployment
   - Enable TLS for Docker API if exposed

## Performance Tuning

Workers are configured with lowest priority to avoid impacting other workloads:
- **Nice Level**: 19 (lowest CPU priority)
- **CPU Shares**: 128 (1/8 default priority)
- **I/O Priority**: Idle class
- **Memory**: Can use all available with aggressive swapping

To adjust worker resources:
```bash
# Edit docker-compose.yml on manager
# Modify cpu_shares, reservations, etc.
# Redeploy:
sudo ./scripts/deploy-mode.sh multi
```

## Support

For issues:
- Setup logs: `/var/log/fds-worker-setup.log`
- Docker logs: `journalctl -u docker -f`
- Worker info: `/opt/fds-worker-info.txt`
- Dashboard: `http://<MANAGER_IP>:8080`