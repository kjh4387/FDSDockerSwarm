# FDS Docker Swarm - Worker Node Setup Helper Script
# This script automates the setup process for Windows worker nodes

param(
    [string]$ManagerIP,
    [string]$Token,
    [switch]$Diagnose,
    [switch]$Leave
)

$ErrorActionPreference = "Stop"

# Colors for output
function Write-Success { Write-Host $args -ForegroundColor Green }
function Write-Info { Write-Host $args -ForegroundColor Cyan }
function Write-Warning { Write-Host $args -ForegroundColor Yellow }
function Write-Error { Write-Host $args -ForegroundColor Red }
function Write-Step { Write-Host "`n=== $args ===" -ForegroundColor Magenta }

# Banner
Write-Host @"
╔════════════════════════════════════════════════════════════════╗
║       FDS Docker Swarm - Worker Node Setup Helper             ║
║       Version: 1.0                                            ║
╚════════════════════════════════════════════════════════════════╝
"@ -ForegroundColor Cyan

# Check if running as Administrator
if (-NOT ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole] "Administrator")) {
    Write-Error "This script must be run as Administrator!"
    Write-Info "Please right-click and select 'Run as Administrator'"
    exit 1
}

# Get script directory
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$installDir = Join-Path $scriptDir "installation\worker node installation"
$workerSetupScript = Join-Path $installDir "setup-windows-worker.ps1"

# Diagnostic functions
function Test-DockerDesktop {
    Write-Step "Checking Docker Desktop"
    
    try {
        $dockerVersion = docker version 2>&1
        if ($LASTEXITCODE -eq 0) {
            Write-Success "✓ Docker is installed and running"
            
            # Check if Docker Desktop is in Windows containers mode
            $dockerInfo = docker info 2>&1 | Out-String
            if ($dockerInfo -match "OSType:\s+windows") {
                Write-Warning "✗ Docker is in Windows containers mode"
                Write-Info "  Please switch to Linux containers in Docker Desktop"
                return $false
            } else {
                Write-Success "✓ Docker is in Linux containers mode"
                return $true
            }
        } else {
            Write-Warning "✗ Docker is not running or not installed"
            return $false
        }
    } catch {
        Write-Warning "✗ Docker Desktop is not installed"
        Write-Info "  Please install Docker Desktop from: https://www.docker.com/products/docker-desktop"
        return $false
    }
}

function Test-SwarmStatus {
    Write-Step "Checking Swarm Status"
    
    try {
        $swarmInfo = docker info 2>&1 | Out-String
        
        if ($swarmInfo -match "Swarm: active") {
            Write-Success "✓ Node is part of a Docker Swarm"
            
            # Get node role
            if ($swarmInfo -match "Is Manager: true") {
                Write-Warning "This node is configured as a Manager"
                return "manager"
            } else {
                Write-Success "✓ This node is configured as a Worker"
                return "worker"
            }
        } elseif ($swarmInfo -match "Swarm: inactive") {
            Write-Info "Node is not part of any Docker Swarm"
            return "inactive"
        } else {
            Write-Warning "Unable to determine Swarm status"
            return "unknown"
        }
    } catch {
        Write-Error "Error checking Swarm status: $_"
        return "error"
    }
}

function Test-NetworkConnectivity {
    param([string]$IP, [int]$Port = 2377)
    
    Write-Step "Testing Network Connectivity to Manager"
    
    if ([string]::IsNullOrWhiteSpace($IP)) {
        Write-Warning "No Manager IP provided"
        return $false
    }
    
    Write-Info "Testing connection to $IP`:$Port"
    
    try {
        $tcpClient = New-Object System.Net.Sockets.TcpClient
        $asyncResult = $tcpClient.BeginConnect($IP, $Port, $null, $null)
        $waitHandle = $asyncResult.AsyncWaitHandle
        
        if ($waitHandle.WaitOne(5000, $false)) {
            $tcpClient.EndConnect($asyncResult)
            $tcpClient.Close()
            Write-Success "✓ Manager node is reachable at $IP`:$Port"
            return $true
        } else {
            Write-Warning "✗ Cannot reach Manager node at $IP`:$Port"
            Write-Info "  Please check:"
            Write-Info "  - Manager IP address is correct"
            Write-Info "  - Manager node is running"
            Write-Info "  - Firewall allows connection on port $Port"
            return $false
        }
    } catch {
        Write-Warning "✗ Connection test failed: $_"
        return $false
    } finally {
        if ($tcpClient) { $tcpClient.Close() }
    }
}

function Test-SMBAccess {
    Write-Step "Checking SMB Share Access"
    
    # Try to find SMB shares on the network
    Write-Info "Scanning for SMB shares on the network..."
    
    $smbFound = $false
    
    # Check common private network ranges
    $localIP = (Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.InterfaceAlias -notmatch "Loopback" -and $_.IPAddress -notmatch "^169\.254\." })[0].IPAddress
    $subnet = $localIP.Substring(0, $localIP.LastIndexOf('.'))
    
    # Quick scan for SMB shares (simplified)
    for ($i = 1; $i -le 254; $i++) {
        $testIP = "$subnet.$i"
        if (Test-Connection -ComputerName $testIP -Count 1 -Quiet -TimeoutSeconds 1) {
            try {
                $shares = net view "\\$testIP" 2>&1
                if ($LASTEXITCODE -eq 0) {
                    if ($shares -match "FDS_Share") {
                        Write-Success "✓ Found FDS_Share on $testIP"
                        $smbFound = $true
                        break
                    }
                }
            } catch {
                # Silently continue
            }
        }
    }
    
    if (-not $smbFound) {
        Write-Warning "✗ Could not find FDS_Share on the network"
        Write-Info "  This may be normal if the Host PC is on a different subnet"
    }
    
    return $smbFound
}

function Get-WorkerInfo {
    $info = @{
        Hostname = $env:COMPUTERNAME
        IP = (Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.InterfaceAlias -notmatch "Loopback" -and $_.IPAddress -notmatch "^169\.254\." })[0].IPAddress
        DockerVersion = (docker version --format '{{.Server.Version}}' 2>$null)
        SwarmStatus = Test-SwarmStatus
    }
    
    return $info
}

# Handle Leave operation
if ($Leave) {
    Write-Step "Leaving Docker Swarm"
    
    $swarmStatus = Test-SwarmStatus
    
    if ($swarmStatus -eq "worker" -or $swarmStatus -eq "manager") {
        Write-Warning "This will remove the node from the Docker Swarm."
        $confirm = Read-Host "Are you sure? (yes/no)"
        
        if ($confirm -eq "yes") {
            docker swarm leave --force
            if ($LASTEXITCODE -eq 0) {
                Write-Success "✓ Successfully left the Docker Swarm"
            } else {
                Write-Error "Failed to leave the swarm"
            }
        } else {
            Write-Info "Operation cancelled"
        }
    } else {
        Write-Info "This node is not part of any Docker Swarm"
    }
    
    exit 0
}

# Run diagnostics
if ($Diagnose) {
    Write-Step "Running Diagnostic Mode"
    
    $issues = @()
    
    # Check Docker
    if (-not (Test-DockerDesktop)) {
        $issues += "Docker Desktop issues detected"
    }
    
    # Check Swarm status
    $swarmStatus = Test-SwarmStatus
    if ($swarmStatus -eq "manager") {
        $issues += "Node is configured as Manager (should be Worker)"
    } elseif ($swarmStatus -eq "error") {
        $issues += "Error checking Swarm status"
    }
    
    # Check network connectivity if Manager IP provided
    if ($ManagerIP) {
        if (-not (Test-NetworkConnectivity -IP $ManagerIP)) {
            $issues += "Cannot reach Manager node"
        }
    }
    
    # Check SMB
    Test-SMBAccess | Out-Null
    
    # Get worker info
    Write-Step "Worker Node Information"
    $info = Get-WorkerInfo
    Write-Info "Hostname: $($info.Hostname)"
    Write-Info "IP Address: $($info.IP)"
    Write-Info "Docker Version: $($info.DockerVersion)"
    Write-Info "Swarm Status: $($info.SwarmStatus)"
    
    Write-Step "Diagnostic Summary"
    if ($issues.Count -eq 0) {
        if ($swarmStatus -eq "worker") {
            Write-Success "Worker node is properly configured and joined to swarm!"
        } elseif ($swarmStatus -eq "inactive") {
            Write-Info "Worker node is ready to join a swarm"
            Write-Info "Run this script with -ManagerIP and -Token parameters to join"
        }
    } else {
        Write-Warning "Issues found:"
        foreach ($issue in $issues) {
            Write-Warning "  - $issue"
        }
    }
    
    exit 0
}

# Main setup execution
Write-Step "Starting Worker Node Setup"

# Validate parameters
if ([string]::IsNullOrWhiteSpace($ManagerIP) -or [string]::IsNullOrWhiteSpace($Token)) {
    Write-Error "Missing required parameters!"
    Write-Info ""
    Write-Info "Usage:"
    Write-Info "  .\setup-worker-helper.ps1 -ManagerIP <IP> -Token <TOKEN>"
    Write-Info ""
    Write-Info "Example:"
    Write-Info "  .\setup-worker-helper.ps1 -ManagerIP 192.168.1.100 -Token SWMTKN-1-xxx..."
    Write-Info ""
    Write-Info "Other options:"
    Write-Info "  -Diagnose    Run diagnostic checks"
    Write-Info "  -Leave       Leave the Docker Swarm"
    Write-Info ""
    Write-Info "Get these values from the Manager node by running:"
    Write-Info "  docker swarm join-token worker"
    exit 1
}

# Step 1: Check Docker Desktop
if (-not (Test-DockerDesktop)) {
    Write-Error "Docker Desktop is not properly configured!"
    Write-Info "Please:"
    Write-Info "1. Install Docker Desktop if not installed"
    Write-Info "2. Ensure Docker Desktop is running"
    Write-Info "3. Switch to Linux containers mode"
    exit 1
}

# Step 2: Check current swarm status
$swarmStatus = Test-SwarmStatus

if ($swarmStatus -eq "worker") {
    Write-Warning "This node is already part of a swarm as a worker"
    $confirm = Read-Host "Do you want to leave the current swarm and join a new one? (yes/no)"
    
    if ($confirm -ne "yes") {
        Write-Info "Operation cancelled"
        exit 0
    }
    
    Write-Info "Leaving current swarm..."
    docker swarm leave --force
    if ($LASTEXITCODE -ne 0) {
        Write-Error "Failed to leave current swarm"
        exit 1
    }
    Write-Success "✓ Left previous swarm"
} elseif ($swarmStatus -eq "manager") {
    Write-Error "This node is configured as a Swarm Manager!"
    Write-Info "Worker nodes cannot be managers. Please use a different machine or reset this node."
    exit 1
}

# Step 3: Test connectivity to manager
if (-not (Test-NetworkConnectivity -IP $ManagerIP)) {
    Write-Warning "Cannot reach Manager node!"
    $confirm = Read-Host "Do you want to continue anyway? (yes/no)"
    
    if ($confirm -ne "yes") {
        Write-Info "Please check network connectivity and try again"
        exit 1
    }
}

# Step 4: Check SMB access (informational only)
Test-SMBAccess | Out-Null

# Step 5: Run worker setup script
Write-Step "Joining Docker Swarm"

if (Test-Path $workerSetupScript) {
    Write-Info "Executing worker setup script..."
    
    try {
        & $workerSetupScript -SwarmManagerIP $ManagerIP -SwarmToken $Token
        
        if ($LASTEXITCODE -eq 0) {
            Write-Success "✓ Worker setup script executed successfully"
        } else {
            Write-Error "Worker setup script failed with exit code: $LASTEXITCODE"
            exit 1
        }
    } catch {
        Write-Error "Error executing worker setup script: $_"
        exit 1
    }
} else {
    # Fallback: Join swarm directly
    Write-Info "Setup script not found, joining swarm directly..."
    
    $joinCommand = "docker swarm join --token $Token ${ManagerIP}:2377"
    Write-Info "Executing: $joinCommand"
    
    Invoke-Expression $joinCommand
    
    if ($LASTEXITCODE -eq 0) {
        Write-Success "✓ Successfully joined the Docker Swarm"
    } else {
        Write-Error "Failed to join the swarm"
        Write-Info "Please check the token and manager IP"
        exit 1
    }
}

# Step 6: Verify join was successful
Start-Sleep -Seconds 3
$newSwarmStatus = Test-SwarmStatus

if ($newSwarmStatus -eq "worker") {
    Write-Success "✓ Worker node successfully joined the swarm!"
    
    # Get worker info
    $info = Get-WorkerInfo
    
    Write-Step "Worker Node Configuration Complete"
    
    Write-Host @"

Worker node has been successfully configured!

Node Information:
  Hostname: $($info.Hostname)
  IP Address: $($info.IP)
  Docker Version: $($info.DockerVersion)
  Role: Worker

Next Steps:
1. Return to the Manager node
2. Check that this worker appears in: docker node ls
3. If all workers have joined, the Manager will deploy the worker service

To verify this node's status anytime, run:
  .\setup-worker-helper.ps1 -Diagnose

To leave the swarm if needed, run:
  .\setup-worker-helper.ps1 -Leave

"@ -ForegroundColor Green
    
} else {
    Write-Error "Failed to verify swarm join status"
    Write-Info "Status: $newSwarmStatus"
    Write-Info "Please run diagnostics: .\setup-worker-helper.ps1 -Diagnose"
    exit 1
}

Write-Success "Worker node setup helper completed!"