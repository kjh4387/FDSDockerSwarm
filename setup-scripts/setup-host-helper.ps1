# FDS Docker Swarm - Host PC Setup Helper Script
# This script automates the setup process for the Windows host machine

param(
    [switch]$Diagnose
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
║       FDS Docker Swarm - Host PC Setup Helper                 ║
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
$installDir = Join-Path $scriptDir "installation\host installation"
$hostSetupScript = Join-Path $installDir "setup-windows-host.ps1"
$envFile = Join-Path $installDir "generated.env"

# Diagnostic functions
function Test-SMBShare {
    param([string]$ShareName = "FDS_Share")
    
    Write-Step "Checking SMB Share Configuration"
    
    try {
        $share = Get-SmbShare -Name $ShareName -ErrorAction SilentlyContinue
        if ($share) {
            Write-Success "✓ SMB Share '$ShareName' found"
            Write-Info "  Path: $($share.Path)"
            
            # Check folder structure
            $requiredFolders = @("Input", "Calculating", "Result")
            $missingFolders = @()
            
            foreach ($folder in $requiredFolders) {
                $folderPath = Join-Path $share.Path $folder
                if (-not (Test-Path $folderPath)) {
                    $missingFolders += $folder
                }
            }
            
            if ($missingFolders.Count -eq 0) {
                Write-Success "✓ All required folders exist"
                return $true
            } else {
                Write-Warning "✗ Missing folders: $($missingFolders -join ', ')"
                return $false
            }
        } else {
            Write-Warning "✗ SMB Share '$ShareName' not found"
            return $false
        }
    } catch {
        Write-Error "✗ Error checking SMB share: $_"
        return $false
    }
}

function Test-FirewallRules {
    Write-Step "Checking Firewall Rules"
    
    $rules = @(
        @{Name="SMB-In"; Port=445; Protocol="TCP"},
        @{Name="NetBIOS-NS"; Port=137; Protocol="UDP"},
        @{Name="NetBIOS-DGM"; Port=138; Protocol="UDP"},
        @{Name="NetBIOS-SSN"; Port=139; Protocol="TCP"}
    )
    
    $allRulesOk = $true
    foreach ($rule in $rules) {
        $fwRule = Get-NetFirewallRule -DisplayName "*$($rule.Port)*" -ErrorAction SilentlyContinue | 
                  Where-Object { $_.Enabled -eq 'True' -and $_.Direction -eq 'Inbound' }
        
        if ($fwRule) {
            Write-Success "✓ Firewall rule for port $($rule.Port) ($($rule.Protocol)) is enabled"
        } else {
            Write-Warning "✗ Firewall rule for port $($rule.Port) ($($rule.Protocol)) not found or disabled"
            $allRulesOk = $false
        }
    }
    
    return $allRulesOk
}

function Test-NetworkDiscovery {
    Write-Step "Checking Network Discovery"
    
    $netsh = netsh advfirewall firewall show rule name="Network Discovery (NB-Name-In)" 2>$null
    if ($netsh -match "Enabled:\s+Yes") {
        Write-Success "✓ Network Discovery is enabled"
        return $true
    } else {
        Write-Warning "✗ Network Discovery is not fully enabled"
        return $false
    }
}

function Get-HostIP {
    $adapters = Get-NetIPAddress -AddressFamily IPv4 | 
                Where-Object { $_.InterfaceAlias -notmatch "Loopback" -and $_.IPAddress -notmatch "^169\.254\." }
    
    if ($adapters) {
        $ip = $adapters[0].IPAddress
        Write-Info "Host IP Address: $ip"
        return $ip
    } else {
        Write-Error "Could not determine host IP address"
        return $null
    }
}

# Main execution
if ($Diagnose) {
    Write-Step "Running Diagnostic Mode"
    
    $issues = @()
    
    if (-not (Test-SMBShare)) {
        $issues += "SMB Share is not properly configured"
    }
    
    if (-not (Test-FirewallRules)) {
        $issues += "Some firewall rules are missing"
    }
    
    if (-not (Test-NetworkDiscovery)) {
        $issues += "Network Discovery is not enabled"
    }
    
    if (Test-Path $envFile) {
        Write-Success "✓ generated.env file exists"
    } else {
        Write-Warning "✗ generated.env file not found"
        $issues += "Environment file has not been generated yet"
    }
    
    Write-Step "Diagnostic Summary"
    if ($issues.Count -eq 0) {
        Write-Success "All checks passed! System is ready."
    } else {
        Write-Warning "Issues found:"
        foreach ($issue in $issues) {
            Write-Warning "  - $issue"
        }
        Write-Info "`nRun this script without -Diagnose flag to fix these issues"
    }
    
    exit 0
}

# Setup execution
Write-Step "Starting Host PC Setup"

# Check if setup script exists
if (-not (Test-Path $hostSetupScript)) {
    Write-Error "Setup script not found at: $hostSetupScript"
    Write-Info "Please ensure you're running this from the FDSDockerSwarm repository root"
    exit 1
}

# Check current status
$shareExists = Test-SMBShare
$firewallOk = Test-FirewallRules
$networkOk = Test-NetworkDiscovery
$envExists = Test-Path $envFile

if ($shareExists -and $firewallOk -and $networkOk -and $envExists) {
    Write-Success "`nHost PC is already configured!"
    Write-Info "generated.env file location: $envFile"
} else {
    Write-Info "Running host setup script..."
    
    try {
        # Execute the setup script
        & $hostSetupScript
        
        # Verify setup was successful
        Start-Sleep -Seconds 2
        
        if (Test-Path $envFile) {
            Write-Success "`n✓ Host setup completed successfully!"
            Write-Success "✓ generated.env file created at: $envFile"
        } else {
            Write-Error "Setup script completed but generated.env was not created"
            exit 1
        }
    } catch {
        Write-Error "Error during setup: $_"
        exit 1
    }
}

# Display next steps
Write-Step "Next Steps"

$hostIP = Get-HostIP

Write-Host @"

Host PC setup is complete! Please follow these steps:

1. Copy the generated.env file to your Manager node:
   Source: $envFile
   
2. On your Ubuntu Manager server:
   a. Clone the repository (if not already done):
      git clone [your-repository-url]
      cd FDSDockerSwarm
      
   b. Transfer the generated.env file using one of these methods:
      
      Option 1 - Using SCP from Manager:
      scp $env:USERNAME@${hostIP}:"$($envFile.Replace('\', '/'))" ./setup-scripts/installation/manager\ node\ installation/
      
      Option 2 - Using PowerShell from this Host:
      scp "$envFile" [manager-user]@[manager-ip]:/path/to/FDSDockerSwarm/setup-scripts/installation/manager\ node\ installation/
      
   c. Run the Manager helper script:
      cd setup-scripts
      sudo bash setup-manager-helper.sh

3. Important information for Manager setup:
   - Host IP: $hostIP
   - SMB Share: FDS_Share
   - The generated.env contains all necessary credentials

"@ -ForegroundColor Yellow

Write-Success "Host PC configuration complete!"
Write-Info "Run this script with -Diagnose flag anytime to check system status"