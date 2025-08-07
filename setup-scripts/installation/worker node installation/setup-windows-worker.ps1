# ============================================
# FDS Docker Swarm Windows Worker Node Setup
# ============================================
# PowerShell script to setup Windows as a Docker Swarm worker node
# Requirements:
# - Windows 10/11 Pro/Enterprise or Windows Server 2019/2022
# - Administrator privileges
# - Network connectivity to manager node
#
# Usage:
# .\setup-windows-worker.ps1 -ManagerIP "192.168.0.5" -JoinToken "SWMTKN-1-xxx..."
# ============================================

param(
    [Parameter(Mandatory=$false)]
    [string]$ManagerIP = "",
    
    [Parameter(Mandatory=$false)]
    [string]$JoinToken = "",
    
    [Parameter(Mandatory=$false)]
    [string]$SMBPath = "\\localhost\FDS_Share",
    
    [Parameter(Mandatory=$false)]
    [switch]$SkipDockerInstall = $false
)

# Set error action preference
$ErrorActionPreference = "Stop"

# Colors for output
function Write-ColorOutput {
    param(
        [string]$Message,
        [string]$Color = "White"
    )
    Write-Host $Message -ForegroundColor $Color
}

# ASCII Art Header
Write-ColorOutput @"
=========================================
 FDS Docker Swarm - Windows Worker Setup
=========================================
"@ -Color Cyan

Write-ColorOutput "Started at: $(Get-Date)" -Color Gray
Write-Host ""

# Function to check if running as Administrator
function Test-Administrator {
    $currentUser = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($currentUser)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# Function to check Windows version
function Test-WindowsVersion {
    Write-ColorOutput "Checking Windows version..." -Color Yellow
    
    $os = Get-WmiObject -Class Win32_OperatingSystem
    $version = $os.Version
    $caption = $os.Caption
    
    Write-ColorOutput "  OS: $caption" -Color Gray
    Write-ColorOutput "  Version: $version" -Color Gray
    
    # Check if Windows version supports Docker
    $build = [System.Environment]::OSVersion.Version.Build
    if ($build -lt 17763) {
        Write-ColorOutput "Error: Windows build $build is too old. Minimum required: 17763 (Windows 10 1809)" -Color Red
        exit 1
    }
    
    # Check for Hyper-V support
    $hyperv = Get-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V-All -ErrorAction SilentlyContinue
    if ($hyperv.State -ne "Enabled") {
        Write-ColorOutput "Warning: Hyper-V is not enabled. Docker Desktop requires Hyper-V or WSL2." -Color Yellow
    }
    
    Write-ColorOutput "✓ Windows version compatible" -Color Green
}

# Function to install Docker Desktop
function Install-DockerDesktop {
    Write-ColorOutput "Installing Docker Desktop..." -Color Yellow
    
    # Check if Docker is already installed
    $dockerPath = Get-Command docker -ErrorAction SilentlyContinue
    if ($dockerPath) {
        Write-ColorOutput "Docker is already installed at: $($dockerPath.Source)" -Color Green
        
        # Check Docker version
        $dockerVersion = docker --version
        Write-ColorOutput "  Version: $dockerVersion" -Color Gray
        return
    }
    
    # Download Docker Desktop installer
    $installerUrl = "https://desktop.docker.com/win/main/amd64/Docker%20Desktop%20Installer.exe"
    $installerPath = "$env:TEMP\DockerDesktopInstaller.exe"
    
    Write-ColorOutput "Downloading Docker Desktop..." -Color Yellow
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        Invoke-WebRequest -Uri $installerUrl -OutFile $installerPath -UseBasicParsing
    } catch {
        Write-ColorOutput "Error downloading Docker Desktop: $_" -Color Red
        Write-ColorOutput "Please download and install manually from: https://www.docker.com/products/docker-desktop" -Color Yellow
        exit 1
    }
    
    # Install Docker Desktop
    Write-ColorOutput "Installing Docker Desktop (this may take several minutes)..." -Color Yellow
    Start-Process -FilePath $installerPath -ArgumentList "install", "--quiet", "--accept-license" -Wait -NoNewWindow
    
    # Clean up installer
    Remove-Item $installerPath -Force
    
    Write-ColorOutput "✓ Docker Desktop installed" -Color Green
    Write-ColorOutput "Note: You may need to restart your computer and start Docker Desktop manually" -Color Yellow
}

# Function to check Docker Desktop status
function Test-DockerDesktop {
    # Check if Docker Desktop executable exists
    $dockerDesktopPath = "$env:ProgramFiles\Docker\Docker\Docker Desktop.exe"
    if (-not (Test-Path $dockerDesktopPath)) {
        return @{ Installed = $false; Running = $false; ServicesReady = $false }
    }
    
    # Check if Docker Desktop process is running
    $dockerProcess = Get-Process "Docker Desktop" -ErrorAction SilentlyContinue
    $isRunning = $null -ne $dockerProcess
    
    # Check if Docker services are ready
    $servicesReady = $false
    try {
        $null = docker version 2>&1
        if ($LASTEXITCODE -eq 0) {
            $servicesReady = $true
        }
    } catch {
        $servicesReady = $false
    }
    
    return @{ 
        Installed = $true
        Running = $isRunning
        ServicesReady = $servicesReady
        Path = $dockerDesktopPath
    }
}

# Function to start Docker Desktop and wait for services
function Start-DockerDesktop {
    param(
        [int]$TimeoutSeconds = 180
    )
    
    $dockerStatus = Test-DockerDesktop
    
    if (-not $dockerStatus.Installed) {
        Write-ColorOutput "Docker Desktop is not installed" -Color Red
        return $false
    }
    
    if ($dockerStatus.ServicesReady) {
        Write-ColorOutput "Docker Desktop is already running and ready" -Color Green
        return $true
    }
    
    if (-not $dockerStatus.Running) {
        Write-ColorOutput "Starting Docker Desktop..." -Color Yellow
        Write-ColorOutput "  Path: $($dockerStatus.Path)" -Color Gray
        
        # Start Docker Desktop
        try {
            Start-Process -FilePath $dockerStatus.Path
        } catch {
            Write-ColorOutput "  ✗ Failed to start Docker Desktop: $_" -Color Red
            return $false
        }
        
        # Wait for Docker Desktop process to start
        $processTimeout = (Get-Date).AddSeconds(60)
        while ((Get-Date) -lt $processTimeout) {
            Start-Sleep -Seconds 3
            $status = Test-DockerDesktop
            if ($status.Running) {
                Write-ColorOutput "  ✓ Docker Desktop process started" -Color Green
                break
            }
            Write-ColorOutput "  - Waiting for Docker Desktop process..." -Color Gray
        }
        
        if (-not (Test-DockerDesktop).Running) {
            Write-ColorOutput "  ✗ Docker Desktop process failed to start within 60 seconds" -Color Red
            return $false
        }
    }
    
    # Wait for Docker services to be ready
    Write-ColorOutput "Waiting for Docker services to be ready..." -Color Yellow
    $servicesTimeout = (Get-Date).AddSeconds($TimeoutSeconds)
    $attempts = 0
    
    while ((Get-Date) -lt $servicesTimeout) {
        $attempts++
        Start-Sleep -Seconds 5
        
        # Try to connect to Docker
        try {
            $null = docker version 2>&1
            if ($LASTEXITCODE -eq 0) {
                Write-ColorOutput "  ✓ Docker services are ready" -Color Green
                return $true
            }
        } catch {}
        
        if ($attempts % 6 -eq 0) {  # Every 30 seconds
            Write-ColorOutput "  - Still waiting for Docker services... ($([int]((Get-Date) - $servicesTimeout.AddSeconds(-$TimeoutSeconds)).TotalSeconds)s elapsed)" -Color Gray
        }
    }
    
    Write-ColorOutput "  ✗ Docker services not ready within $TimeoutSeconds seconds" -Color Red
    Write-ColorOutput "  Please ensure Docker Desktop is fully started and try again" -Color Yellow
    return $false
}

# Function to configure Docker
function Configure-Docker {
    Write-ColorOutput "Configuring Docker..." -Color Yellow
    
    # Check and start Docker Desktop if needed
    if (-not (Start-DockerDesktop)) {
        Write-ColorOutput "Failed to start Docker Desktop. Please:" -Color Red
        Write-ColorOutput "1. Start Docker Desktop manually" -Color Yellow
        Write-ColorOutput "2. Wait for it to fully load" -Color Yellow
        Write-ColorOutput "3. Run this script again with -SkipDockerInstall" -Color Yellow
        exit 1
    }
    
    # Verify Docker is working
    try {
        docker info | Out-Null
        Write-ColorOutput "  ✓ Docker is running and accessible" -Color Gray
    } catch {
        Write-ColorOutput "Docker services are not responding properly" -Color Red
        Write-ColorOutput "Please restart Docker Desktop and try again" -Color Yellow
        exit 1
    }
    
    # Switch to Linux containers if needed
    Write-ColorOutput "Checking container mode..." -Color Yellow
    try {
        $dockerInfo = docker version --format '{{.Server.Os}}' 2>$null
        if ($dockerInfo -eq "windows") {
            Write-ColorOutput "  Switching to Linux containers..." -Color Yellow
            
            # Try to switch using DockerCli
            $dockerCliPath = "$env:ProgramFiles\Docker\Docker\DockerCli.exe"
            if (Test-Path $dockerCliPath) {
                & $dockerCliPath -SwitchLinuxEngine
            } else {
                Write-ColorOutput "  DockerCli.exe not found, trying alternative method..." -Color Yellow
                # Alternative: restart Docker Desktop in Linux mode
                Stop-Process -Name "Docker Desktop" -Force -ErrorAction SilentlyContinue
                Start-Sleep -Seconds 5
                if (-not (Start-DockerDesktop -TimeoutSeconds 60)) {
                    Write-ColorOutput "  Failed to restart Docker Desktop" -Color Red
                    exit 1
                }
            }
            
            # Wait and verify the switch
            $switchTimeout = (Get-Date).AddSeconds(30)
            $switched = $false
            while ((Get-Date) -lt $switchTimeout) {
                Start-Sleep -Seconds 3
                try {
                    $newMode = docker version --format '{{.Server.Os}}' 2>$null
                    if ($newMode -eq "linux") {
                        Write-ColorOutput "  ✓ Successfully switched to Linux containers" -Color Gray
                        $switched = $true
                        break
                    }
                } catch {
                    # Docker services not ready yet, continue waiting
                }
            }
            
            if (-not $switched) {
                Write-ColorOutput "  ✗ Failed to switch to Linux containers" -Color Red
                Write-ColorOutput "  Please manually switch Docker Desktop to Linux containers" -Color Yellow
                exit 1
            }
        } else {
            Write-ColorOutput "  ✓ Already using Linux containers" -Color Gray
        }
    } catch {
        Write-ColorOutput "  Warning: Could not determine container mode" -Color Yellow
        Write-ColorOutput "  Please ensure Docker Desktop is set to Linux containers" -Color Yellow
    }
    
    # Configure Docker daemon for swarm
    $daemonConfig = @{
        "experimental" = $true
        "log-driver" = "json-file"
        "log-opts" = @{
            "max-size" = "10m"
            "max-file" = "3"
        }
        "metrics-addr" = "0.0.0.0:9323"
        "storage-driver" = "overlay2"
    }
    
    $daemonPath = "$env:USERPROFILE\.docker\daemon.json"
    $daemonConfig | ConvertTo-Json -Depth 10 | Set-Content $daemonPath
    
    Write-ColorOutput "✓ Docker configured" -Color Green
}

# Function to configure Windows Firewall
function Configure-Firewall {
    Write-ColorOutput "Configuring Windows Firewall..." -Color Yellow
    
    # Docker Swarm ports
    $rules = @(
        @{Name="Docker Swarm Management"; Protocol="TCP"; Port=2377},
        @{Name="Docker Swarm Discovery TCP"; Protocol="TCP"; Port=7946},
        @{Name="Docker Swarm Discovery UDP"; Protocol="UDP"; Port=7946},
        @{Name="Docker Swarm Overlay"; Protocol="UDP"; Port=4789},
        @{Name="Docker Metrics"; Protocol="TCP"; Port=9323}
    )
    
    foreach ($rule in $rules) {
        $ruleName = $rule.Name
        $exists = Get-NetFirewallRule -DisplayName $ruleName -ErrorAction SilentlyContinue
        
        if (-not $exists) {
            New-NetFirewallRule -DisplayName $ruleName `
                -Direction Inbound `
                -Protocol $rule.Protocol `
                -LocalPort $rule.Port `
                -Action Allow `
                -Profile Any | Out-Null
            Write-ColorOutput "  ✓ Added firewall rule: $ruleName" -Color Gray
        } else {
            Write-ColorOutput "  - Firewall rule exists: $ruleName" -Color Gray
        }
    }
    
    Write-ColorOutput "✓ Firewall configured" -Color Green
}

# Function to join Docker Swarm
function Join-DockerSwarm {
    param(
        [string]$ManagerIP,
        [string]$Token
    )
    
    Write-ColorOutput "Joining Docker Swarm..." -Color Yellow
    
    # Check if already in swarm
    $swarmStatus = docker info --format '{{.Swarm.LocalNodeState}}' 2>$null
    if ($swarmStatus -eq "active") {
        Write-ColorOutput "This node is already part of a swarm" -Color Yellow
        $response = Read-Host "Leave current swarm and join new one? (y/n)"
        if ($response -eq 'y') {
            docker swarm leave --force
            Start-Sleep -Seconds 2
        } else {
            return
        }
    }
    
    # Test connectivity to manager
    Write-ColorOutput "Testing connectivity to manager ($ManagerIP)..." -Color Yellow
    if (Test-Connection -ComputerName $ManagerIP -Count 1 -Quiet) {
        Write-ColorOutput "  ✓ Manager is reachable" -Color Gray
    } else {
        Write-ColorOutput "  ✗ Cannot reach manager at $ManagerIP" -Color Red
        Write-ColorOutput "  Please check network connectivity" -Color Yellow
        return
    }
    
    # Join swarm
    if ($Token -and $ManagerIP) {
        try {
            $joinCmd = "docker swarm join --token $Token ${ManagerIP}:2377"
            Invoke-Expression $joinCmd
            Write-ColorOutput "✓ Successfully joined Docker Swarm" -Color Green
        } catch {
            Write-ColorOutput "Error joining swarm: $_" -Color Red
            Write-ColorOutput "Please check the token and try again" -Color Yellow
        }
    } else {
        Write-ColorOutput "Join token not provided" -Color Yellow
        Write-ColorOutput "To join the swarm, run this command on the manager node:" -Color Yellow
        Write-ColorOutput "  docker swarm join-token worker" -Color Cyan
        Write-ColorOutput "Then run the displayed command on this worker node" -Color Yellow
    }
}

# Function to setup SMB mount
function Setup-SMBMount {
    param(
        [string]$SMBPath
    )
    
    Write-ColorOutput "Setting up SMB mount..." -Color Yellow
    
    # Create symbolic link for Linux-style path
    $mountPath = "C:\mnt\fds_share"
    
    # Create directory if it doesn't exist
    if (-not (Test-Path $mountPath)) {
        New-Item -ItemType Directory -Path $mountPath -Force | Out-Null
        Write-ColorOutput "  Created mount directory: $mountPath" -Color Gray
    }
    
    # If SMB path is local, set up sharing
    if ($SMBPath -like "*localhost*" -or $SMBPath -like "*127.0.0.1*") {
        Write-ColorOutput "Local SMB share detected. Setting up folders..." -Color Yellow
        
        $fdsRoot = "C:\FDS_Share"
        $folders = @("FDS_Input", "FDS_Calculating", "FDS_Result")
        
        foreach ($folder in $folders) {
            $path = Join-Path $fdsRoot $folder
            if (-not (Test-Path $path)) {
                New-Item -ItemType Directory -Path $path -Force | Out-Null
                Write-ColorOutput "  Created: $path" -Color Gray
            }
        }
        
        # Create a junction point
        if (Test-Path $mountPath) {
            Remove-Item $mountPath -Force -Recurse
        }
        cmd /c mklink /J $mountPath $fdsRoot 2>&1 | Out-Null
        Write-ColorOutput "  ✓ Created junction: $mountPath -> $fdsRoot" -Color Gray
    } else {
        Write-ColorOutput "For remote SMB share, mount manually:" -Color Yellow
        Write-ColorOutput "  net use Z: $SMBPath /persistent:yes" -Color Cyan
        Write-ColorOutput "  Then create junction: mklink /J $mountPath Z:\" -Color Cyan
    }
    
    Write-ColorOutput "✓ SMB mount configured" -Color Green
}

# Function to create worker info file
function New-WorkerInfo {
    $infoPath = "C:\ProgramData\fds-worker-info.txt"
    
    $info = @"
FDS Docker Swarm Windows Worker Node
=====================================
Setup Date: $(Get-Date)
Hostname: $env:COMPUTERNAME
IP Address: $((Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -notlike "127.*" -and $_.IPAddress -notlike "169.254.*" }).IPAddress | Select-Object -First 1)
Docker Version: $(docker --version)
Node ID: $(docker info --format '{{.Swarm.NodeID}}' 2>$null)
Manager IP: $ManagerIP
SMB Path: $SMBPath
Mount Path: C:\mnt\fds_share

To check node status:
  docker node ls (run on manager)

To leave swarm:
  docker swarm leave

To check Docker status:
  docker info

Setup completed at: $(Get-Date)
"@
    
    $info | Set-Content $infoPath
    Write-ColorOutput "✓ Worker info saved to: $infoPath" -Color Green
}

# Function to verify setup
function Test-Setup {
    Write-ColorOutput "`nVerifying setup..." -Color Yellow
    
    $success = $true
    
    # Check Docker
    try {
        docker info | Out-Null
        Write-ColorOutput "  ✓ Docker is running" -Color Green
    } catch {
        Write-ColorOutput "  ✗ Docker is not running" -Color Red
        $success = $false
    }
    
    # Check Swarm status
    $swarmStatus = docker info --format '{{.Swarm.LocalNodeState}}' 2>$null
    if ($swarmStatus -eq "active") {
        Write-ColorOutput "  ✓ Node is part of a swarm" -Color Green
        $nodeId = docker info --format '{{.Swarm.NodeID}}' 2>$null
        Write-ColorOutput "    Node ID: $nodeId" -Color Gray
    } else {
        Write-ColorOutput "  ⚠ Node is not part of a swarm" -Color Yellow
    }
    
    # Check mount
    if (Test-Path "C:\mnt\fds_share") {
        Write-ColorOutput "  ✓ Mount directory exists" -Color Green
    } else {
        Write-ColorOutput "  ✗ Mount directory not found" -Color Red
        $success = $false
    }
    
    return $success
}

# Main execution
function Main {
    Write-ColorOutput "Starting Windows Worker Node Setup..." -Color Cyan
    Write-Host ""
    
    # Check administrator privileges
    if (-not (Test-Administrator)) {
        Write-ColorOutput "Error: This script must be run as Administrator" -Color Red
        Write-ColorOutput "Right-click and select 'Run as Administrator'" -Color Yellow
        exit 1
    }
    
    # Run setup steps
    Test-WindowsVersion
    
    if (-not $SkipDockerInstall) {
        Install-DockerDesktop
    }
    
    # Check and start Docker Desktop if needed
    $dockerStatus = Test-DockerDesktop
    if (-not $dockerStatus.ServicesReady) {
        Write-ColorOutput "`nDocker Desktop is not running. Attempting to start it..." -Color Yellow
        if (-not (Start-DockerDesktop)) {
            Write-ColorOutput "`nDocker Desktop could not be started automatically." -Color Red
            Write-ColorOutput "Please:" -Color Yellow
            Write-ColorOutput "  1. Start Docker Desktop manually from the Start Menu" -Color White
            Write-ColorOutput "  2. Wait for it to fully initialize (check system tray)" -Color White
            Write-ColorOutput "  3. Run this script again with -SkipDockerInstall flag" -Color White
            exit 1
        }
    }
    
    Configure-Docker
    Configure-Firewall
    
    if ($ManagerIP -and $JoinToken) {
        Join-DockerSwarm -ManagerIP $ManagerIP -Token $JoinToken
    } else {
        Write-ColorOutput "`nNo join credentials provided" -Color Yellow
        Write-ColorOutput "To join swarm later, use:" -Color Yellow
        Write-ColorOutput "  .\setup-windows-worker.ps1 -ManagerIP <IP> -JoinToken <TOKEN>" -Color Cyan
    }
    
    Setup-SMBMount -SMBPath $SMBPath
    New-WorkerInfo
    
    # Verify setup
    if (Test-Setup) {
        Write-ColorOutput "`n========================================" -Color Green
        Write-ColorOutput " Windows Worker Setup Complete!" -Color Green
        Write-ColorOutput "========================================" -Color Green
    } else {
        Write-ColorOutput "`nSetup completed with warnings" -Color Yellow
    }
    
    # Show next steps
    Write-ColorOutput "`nNext Steps:" -Color Cyan
    Write-ColorOutput "1. If Docker Desktop was just installed, restart your computer" -Color White
    Write-ColorOutput "2. Ensure Docker Desktop is running (check system tray)" -Color White
    Write-ColorOutput "3. Verify node on manager: docker node ls" -Color White
    if (-not $JoinToken) {
        Write-ColorOutput "4. Get join token from manager: docker swarm join-token worker" -Color White
        Write-ColorOutput "5. Join swarm: .\setup-windows-worker.ps1 -ManagerIP <IP> -JoinToken <TOKEN>" -Color White
    }
    
    Write-ColorOutput "`nUseful Commands:" -Color Cyan
    Write-ColorOutput "  Check swarm status: docker info" -Color Gray
    Write-ColorOutput "  View worker info: type C:\ProgramData\fds-worker-info.txt" -Color Gray
    Write-ColorOutput "  Monitor resources: docker stats" -Color Gray
    Write-ColorOutput "  Leave swarm: docker swarm leave" -Color Gray
}

# Run main function
Main