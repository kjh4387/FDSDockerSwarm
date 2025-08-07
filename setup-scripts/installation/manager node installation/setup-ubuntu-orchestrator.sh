#!/bin/bash
# FDS Orchestrator - Ubuntu Orchestrator Setup Script

set -e

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
NC='\033[0m' # No Color

# Default values
PROJECT_DIR="/opt/fds-orchestrator"
ENV_FILE=""
CONFIG_FILE=""
SECRETS_METHOD="env"  # env, docker-secrets, or vault

# Try to detect project directory
if [ -d "./fds-orchestrator" ]; then
    DETECTED_PROJECT_DIR="$(pwd)/fds-orchestrator"
elif [ -d "../fds-orchestrator" ]; then
    DETECTED_PROJECT_DIR="$(dirname $(pwd))/fds-orchestrator"
elif [ -f "./docker-compose.yml" ]; then
    DETECTED_PROJECT_DIR="$(pwd)"
fi

echo -e "${CYAN}=================================="
echo "FDS Orchestrator Ubuntu Setup"
echo -e "==================================${NC}\n"

# Function to check if running as root
check_root() {
    if [[ $EUID -eq 0 ]]; then
        echo -e "${YELLOW}This script is running as root${NC}"
    else
        echo -e "${YELLOW}This script requires sudo privileges${NC}"
        sudo -v
    fi
}

# Function to install prerequisites
install_prerequisites() {
    echo -e "${YELLOW}Installing prerequisites...${NC}"
    
    # Update package list
    sudo apt-get update
    
    # Install required packages
    sudo apt-get install -y \
        curl \
        wget \
        git \
        cifs-utils \
        jq \
        openssl
    
    # Install Docker if not present
    if ! command -v docker &> /dev/null; then
        echo -e "${YELLOW}Installing Docker...${NC}"
        curl -fsSL https://get.docker.com -o get-docker.sh
        sudo sh get-docker.sh
        sudo usermod -aG docker $USER
        rm get-docker.sh
        echo -e "${GREEN}Docker installed successfully${NC}"
        echo -e "${YELLOW}Note: You may need to log out and back in for group changes to take effect${NC}"
    else
        echo -e "${GREEN}Docker is already installed${NC}"
    fi
}

# Function to setup SMB mount
setup_smb_mount() {
    echo -e "\n${YELLOW}Setting up SMB mount...${NC}"
    
    # Read configuration
    local smb_server=$(jq -r '.SMB_SERVER' "$CONFIG_FILE" 2>/dev/null || echo "")
    local smb_share=$(jq -r '.SMB_SHARE' "$CONFIG_FILE" 2>/dev/null || echo "")
    local smb_user=$(jq -r '.SMB_USER' "$CONFIG_FILE" 2>/dev/null || echo "")
    local smb_password=$(jq -r '.SMB_PASSWORD' "$CONFIG_FILE" 2>/dev/null || echo "")
    
    # If config file doesn't exist, read from env file
    if [[ -z "$smb_server" && -f "$ENV_FILE" ]]; then
        # Read env file safely
        while IFS='=' read -r line; do
            # Skip comments and empty lines
            [[ "$line" =~ ^[[:space:]]*# ]] && continue
            [[ -z "$line" ]] && continue
            [[ "$line" =~ ^[[:space:]]*$ ]] && continue
            
            # Only process lines with = sign
            if [[ "$line" == *"="* ]]; then
                key="${line%%=*}"
                value="${line#*=}"
                
                # Trim whitespace
                key="${key// /}"
                value="${value#"${value%%[![:space:]]*}"}"
                value="${value%"${value##*[![:space:]]}"}"
                
                # Remove quotes if present
                value="${value%\"}"
                value="${value#\"}"
                
                # Export the variable if key is valid
                if [[ "$key" =~ ^[a-zA-Z_][a-zA-Z0-9_]*$ ]]; then
                    export "$key=$value"
                fi
            fi
        done < "$ENV_FILE"
        
        smb_server=$SMB_SERVER
        smb_share=$SMB_SHARE
        smb_user=$SMB_USER
        smb_password=$SMB_PASSWORD
    fi
    
    # Create mount point
    sudo mkdir -p /mnt/fds_share
    
    # Test mount
    echo -e "${YELLOW}Testing SMB connection...${NC}"
    if sudo mount -t cifs "//${smb_server}/${smb_share}" /mnt/fds_share \
        -o username="${smb_user}",password="${smb_password}",vers=3.0,sec=ntlmssp 2>/dev/null; then
        echo -e "${GREEN}SMB mount successful${NC}"
        
        # Check subdirectories
        for dir in FDS_Input FDS_Calculating FDS_Result; do
            if [[ -d "/mnt/fds_share/$dir" ]]; then
                echo -e "  ${GREEN}✓${NC} $dir directory found"
            else
                echo -e "  ${RED}✗${NC} $dir directory not found"
            fi
        done
        
        sudo umount /mnt/fds_share
    else
        echo -e "${RED}SMB mount failed. Please check credentials and network connectivity${NC}"
        return 1
    fi
    
    # Setup permanent mount based on secrets method
    case "$SECRETS_METHOD" in
        "env")
            setup_smb_credentials_file "$smb_user" "$smb_password"
            ;;
        "docker-secrets")
            echo -e "${YELLOW}SMB credentials will be managed by Docker secrets${NC}"
            ;;
        "vault")
            echo -e "${YELLOW}SMB credentials will be managed by HashiCorp Vault${NC}"
            ;;
    esac
}

# Function to setup SMB credentials file
setup_smb_credentials_file() {
    local username=$1
    local password=$2
    
    echo -e "${YELLOW}Creating SMB credentials file...${NC}"
    
    # Create samba directory if it doesn't exist
    sudo mkdir -p /etc/samba
    
    # Create credentials file (properly escape special characters)
    # Use printf to handle special characters correctly
    printf "username=%s\npassword=%s\ndomain=WORKGROUP\n" "$username" "$password" | sudo tee /etc/samba/credentials > /dev/null
    
    # Secure the file
    sudo chmod 600 /etc/samba/credentials
    sudo chown root:root /etc/samba/credentials
    
    # Add to fstab for automatic mounting
    local fstab_entry="//${SMB_SERVER}/${SMB_SHARE} /mnt/fds_share cifs credentials=/etc/samba/credentials,uid=1000,gid=1000,vers=3.0,iocharset=utf8,_netdev 0 0"
    
    if ! grep -q "/mnt/fds_share" /etc/fstab; then
        echo "$fstab_entry" | sudo tee -a /etc/fstab > /dev/null
        echo -e "${GREEN}Added SMB mount to /etc/fstab${NC}"
    fi
    
    # Mount
    sudo mount -a
}

# Function to initialize Docker Swarm
init_docker_swarm() {
    echo -e "\n${YELLOW}Initializing Docker Swarm...${NC}"
    
    if docker info 2>/dev/null | grep -q "Swarm: active"; then
        echo -e "${GREEN}Docker Swarm is already initialized${NC}"
    else
        docker swarm init
        echo -e "${GREEN}Docker Swarm initialized${NC}"
    fi
    
    # Get join token
    echo -e "\n${YELLOW}Worker join command:${NC}"
    docker swarm join-token worker | grep "docker swarm join"
}

# Function to setup Docker secrets
setup_docker_secrets() {
    if [[ "$SECRETS_METHOD" != "docker-secrets" ]]; then
        return
    fi
    
    echo -e "\n${YELLOW}Setting up Docker secrets...${NC}"
    
    # Read credentials from env file safely
    while IFS='=' read -r key value; do
        [[ "$key" =~ ^#.*$ ]] && continue
        [[ -z "$key" ]] && continue
        value="${value%\"}"
        value="${value#\"}"
        export "$key=$value"
    done < "$ENV_FILE"
    
    # Create secrets
    echo -n "$SMB_PASSWORD" | docker secret create smb_password - 2>/dev/null || \
        echo -e "${YELLOW}Secret 'smb_password' already exists${NC}"
    
    # Create combined credentials secret
    cat > /tmp/smb_credentials << EOF
username=${SMB_USER}
password=${SMB_PASSWORD}
EOF
    
    docker secret create smb_credentials /tmp/smb_credentials 2>/dev/null || \
        echo -e "${YELLOW}Secret 'smb_credentials' already exists${NC}"
    
    rm -f /tmp/smb_credentials
    
    echo -e "${GREEN}Docker secrets created${NC}"
}

# Function to setup project files
setup_project_files() {
    echo -e "\n${YELLOW}Setting up project files...${NC}"
    
    # Use detected project directory if available
    if [[ -n "$DETECTED_PROJECT_DIR" ]]; then
        echo -e "${GREEN}Using detected project directory: $DETECTED_PROJECT_DIR${NC}"
        PROJECT_DIR="$DETECTED_PROJECT_DIR"
    fi
    
    # If project files are in parent directory
    if [[ -d "../fds-orchestrator" ]] && [[ ! -f "$PROJECT_DIR/docker-compose.yml" ]]; then
        echo -e "${YELLOW}Found project files in parent directory${NC}"
        if [[ "$PROJECT_DIR" != "$(realpath ../fds-orchestrator)" ]]; then
            # Create directory and copy files
            sudo mkdir -p "$PROJECT_DIR"
            sudo chown $USER:$USER "$PROJECT_DIR"
            echo -e "${YELLOW}Copying project files to $PROJECT_DIR...${NC}"
            cp -r ../fds-orchestrator/* "$PROJECT_DIR/"
        fi
    elif [[ -f "./docker-compose.yml" ]] && [[ "$PWD" != "$PROJECT_DIR" ]]; then
        # We're in the project directory but not at default location
        echo -e "${YELLOW}Using current directory as project directory${NC}"
        PROJECT_DIR="$PWD"
    elif [[ -f "$PROJECT_DIR/docker-compose.yml" ]]; then
        echo -e "${GREEN}Project files already in place${NC}"
    else
        echo -e "${RED}Project files not found!${NC}"
        echo -e "Please ensure fds-orchestrator directory is accessible"
        return 1
    fi
    
    # Copy env file if it doesn't exist
    if [[ -f "$ENV_FILE" ]] && [[ ! -f "$PROJECT_DIR/.env" ]]; then
        cp "$ENV_FILE" "$PROJECT_DIR/.env"
        # Fix IP address if needed
        sed -i 's/169.254.186.14/192.168.0.218/g' "$PROJECT_DIR/.env"
        echo -e "${GREEN}Environment file copied and updated${NC}"
    fi
    
    # Make scripts executable
    if [[ -d "$PROJECT_DIR/scripts" ]]; then
        chmod +x "$PROJECT_DIR/scripts"/*.sh 2>/dev/null || true
    fi
}

# Function to generate systemd service
create_systemd_service() {
    echo -e "\n${YELLOW}Creating systemd service...${NC}"
    
    sudo tee /etc/systemd/system/fds-orchestrator.service > /dev/null << EOF
[Unit]
Description=FDS Orchestrator Stack
After=docker.service
Requires=docker.service

[Service]
Type=oneshot
RemainAfterExit=yes
WorkingDirectory=$PROJECT_DIR
ExecStart=/usr/bin/docker stack deploy -c docker-compose.yml fds-orchestrator
ExecStop=/usr/bin/docker stack rm fds-orchestrator
User=$USER

[Install]
WantedBy=multi-user.target
EOF

    sudo systemctl daemon-reload
    echo -e "${GREEN}Systemd service created${NC}"
}

# Function to deploy stack
deploy_stack() {
    echo -e "\n${YELLOW}Deploying FDS Orchestrator stack...${NC}"
    
    cd "$PROJECT_DIR"
    
    # Build images
    echo -e "${YELLOW}Building Docker images...${NC}"
    docker build -t fds-scheduler:latest ./services/scheduler/
    docker build -t fds-worker:latest ./services/worker/
    docker build -t fds-monitor:latest ./services/monitor/
    
    # Deploy stack
    if [[ "$SECRETS_METHOD" == "docker-secrets" ]]; then
        # Use modified compose file with secrets
        docker stack deploy -c docker-compose.secrets.yml fds-orchestrator
    else
        docker stack deploy -c docker-compose.yml fds-orchestrator
    fi
    
    echo -e "${GREEN}Stack deployed${NC}"
    
    # Wait for services
    echo -e "${YELLOW}Waiting for services to start...${NC}"
    sleep 10
    
    # Check services
    docker service ls | grep fds-orchestrator
}

# Function to generate secrets management scripts
generate_secrets_scripts() {
    echo -e "\n${YELLOW}Generating secrets management scripts...${NC}"
    
    # Script to rotate secrets
    cat > "$PROJECT_DIR/scripts/rotate-secrets.sh" << 'EOF'
#!/bin/bash
# Rotate SMB password

set -e

echo "Rotating SMB password..."

# Generate new password
NEW_PASSWORD=$(openssl rand -base64 32)

# Update Windows (manual step)
echo "1. Update password on Windows host for SMB user"
echo "   New password: $NEW_PASSWORD"
read -p "Press enter when Windows password is updated..."

# Update Docker secret
echo "$NEW_PASSWORD" | docker secret create smb_password_new -
docker service update --secret-rm smb_password --secret-add smb_password_new fds-orchestrator_worker
docker service update --secret-rm smb_password --secret-add smb_password_new fds-orchestrator_scheduler
docker secret rm smb_password
docker secret mv smb_password_new smb_password

echo "Secret rotation complete"
EOF

    chmod +x "$PROJECT_DIR/scripts/rotate-secrets.sh"
    
    # Script to backup secrets
    cat > "$PROJECT_DIR/scripts/backup-secrets.sh" << 'EOF'
#!/bin/bash
# Backup secrets securely

set -e

BACKUP_DIR="$HOME/.fds-secrets-backup"
mkdir -p "$BACKUP_DIR"
chmod 700 "$BACKUP_DIR"

# Backup env file (encrypted)
if [[ -f .env ]]; then
    openssl enc -aes-256-cbc -salt -in .env -out "$BACKUP_DIR/env.enc" -k "$BACKUP_PASSPHRASE"
    echo "Secrets backed up to $BACKUP_DIR/env.enc"
fi
EOF

    chmod +x "$PROJECT_DIR/scripts/backup-secrets.sh"
}

# Main menu
show_menu() {
    echo -e "\n${CYAN}Select setup options:${NC}"
    echo "1) Full setup (recommended for first time)"
    echo "2) Update configuration only"
    echo "3) Deploy/redeploy stack only"
    echo "4) Setup secrets management"
    echo "5) Exit"
    
    read -p "Enter choice [1-5]: " choice
    
    case $choice in
        1)
            full_setup
            ;;
        2)
            update_config
            ;;
        3)
            deploy_only
            ;;
        4)
            setup_secrets
            ;;
        5)
            exit 0
            ;;
        *)
            echo -e "${RED}Invalid choice${NC}"
            show_menu
            ;;
    esac
}

# Full setup function
full_setup() {
    check_root
    
    # Get configuration file
    read -p "Enter path to .env or config file (or press enter to create): " config_path
    if [[ -n "$config_path" && -f "$config_path" ]]; then
        ENV_FILE="$config_path"
    else
        echo -e "${YELLOW}Please create .env file first using Windows setup script${NC}"
        exit 1
    fi
    
    # Choose secrets method
    echo -e "\n${CYAN}Select secrets management method:${NC}"
    echo "1) Environment variables (simple)"
    echo "2) Docker secrets (recommended)"
    echo "3) HashiCorp Vault (advanced)"
    read -p "Enter choice [1-3]: " secrets_choice
    
    case $secrets_choice in
        1) SECRETS_METHOD="env" ;;
        2) SECRETS_METHOD="docker-secrets" ;;
        3) SECRETS_METHOD="vault" ;;
        *) SECRETS_METHOD="env" ;;
    esac
    
    install_prerequisites
    setup_smb_mount
    init_docker_swarm
    setup_docker_secrets
    setup_project_files
    create_systemd_service
    generate_secrets_scripts
    deploy_stack
    
    echo -e "\n${GREEN}==================================="
    echo "Setup Complete!"
    echo -e "===================================${NC}"
    echo ""
    echo -e "${CYAN}Service Status:${NC}"
    docker service ls | grep fds-orchestrator
    echo ""
    echo -e "${CYAN}Access Points:${NC}"
    echo "  Web Dashboard: http://$(hostname -I | awk '{print $1}'):8080"
    echo "  Logs: docker service logs -f fds-orchestrator_scheduler"
    echo ""
    echo -e "${CYAN}Management Commands:${NC}"
    echo "  Start services: sudo systemctl start fds-orchestrator"
    echo "  Stop services: sudo systemctl stop fds-orchestrator"
    echo "  View logs: docker service logs -f [service_name]"
    echo "  Scale workers: docker service scale fds-orchestrator_worker=N"
}

# Update configuration only
update_config() {
    read -p "Enter path to new .env file: " new_env
    if [[ -f "$new_env" ]]; then
        cp "$new_env" "$PROJECT_DIR/.env"
        echo -e "${GREEN}Configuration updated${NC}"
        echo -e "${YELLOW}Run option 3 to redeploy with new configuration${NC}"
    else
        echo -e "${RED}File not found${NC}"
    fi
}

# Deploy only
deploy_only() {
    # Auto-detect project directory if not set
    if [[ -n "$DETECTED_PROJECT_DIR" ]]; then
        PROJECT_DIR="$DETECTED_PROJECT_DIR"
        echo -e "${GREEN}Using detected project directory: $PROJECT_DIR${NC}"
    elif [[ -d "../fds-orchestrator" ]]; then
        PROJECT_DIR="$(realpath ../fds-orchestrator)"
        echo -e "${GREEN}Using parent directory project: $PROJECT_DIR${NC}"
    fi
    
    if [[ ! -d "$PROJECT_DIR" ]] || [[ ! -f "$PROJECT_DIR/docker-compose.yml" ]]; then
        echo -e "${RED}Error: Project directory not found or invalid${NC}"
        echo -e "Expected location: $PROJECT_DIR"
        echo -e "Please run from setup-scripts directory or specify correct path"
        return 1
    fi
    
    cd "$PROJECT_DIR"
    
    # Ensure .env file exists
    if [[ ! -f ".env" ]]; then
        if [[ -f "../setup-scripts/generated.env" ]]; then
            cp ../setup-scripts/generated.env .env
            sed -i 's/169.254.186.14/192.168.0.218/g' .env
            echo -e "${GREEN}Created .env file from generated.env${NC}"
        else
            echo -e "${RED}Error: .env file not found${NC}"
            return 1
        fi
    fi
    
    deploy_stack
}

# Setup secrets management
setup_secrets() {
    echo -e "${CYAN}Advanced Secrets Management Setup${NC}"
    echo "This will convert your current setup to use Docker secrets"
    
    setup_docker_secrets
    generate_secrets_scripts
    
    # Generate modified docker-compose file
    python3 - << 'EOF'
import yaml
import sys

with open('docker-compose.yml', 'r') as f:
    compose = yaml.safe_load(f)

# Add secrets section
compose['secrets'] = {
    'smb_password': {'external': True},
    'smb_credentials': {'external': True}
}

# Update services to use secrets
for service in ['scheduler', 'worker']:
    if service in compose['services']:
        # Add secrets
        compose['services'][service]['secrets'] = ['smb_password', 'smb_credentials']
        
        # Update environment
        env = compose['services'][service].get('environment', [])
        new_env = []
        for e in env:
            if 'SMB_PASSWORD=' not in e:
                new_env.append(e)
            else:
                new_env.append('SMB_PASSWORD_FILE=/run/secrets/smb_password')
        compose['services'][service]['environment'] = new_env

# Save modified compose file
with open('docker-compose.secrets.yml', 'w') as f:
    yaml.dump(compose, f, default_flow_style=False)

print("Generated docker-compose.secrets.yml")
EOF
    
    echo -e "${GREEN}Secrets management setup complete${NC}"
}

# Start the script
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    show_menu
fi