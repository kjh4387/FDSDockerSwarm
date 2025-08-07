# FDS Orchestrator - Windows Host Setup Script
# Run as Administrator

param(
    [Parameter(Mandatory=$false)]
    [string]$SharePath,
    
    [Parameter(Mandatory=$false)]
    [string]$ShareName = "FDS_Share",
    
    [Parameter(Mandatory=$false)]
    [string]$ServiceAccountName = "FDS_Service",
    
    [Parameter(Mandatory=$false)]
    [switch]$UseCurrentUser
)

# Ensure running as Administrator
if (-NOT ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole] "Administrator")) {
    Write-Host "This script must be run as Administrator. Relaunching..." -ForegroundColor Yellow
    Start-Process PowerShell -Verb RunAs -ArgumentList "-File `"$PSCommandPath`""
    exit
}

Write-Host "==================================" -ForegroundColor Cyan
Write-Host "FDS Orchestrator Windows Host Setup" -ForegroundColor Cyan
Write-Host "==================================" -ForegroundColor Cyan
Write-Host ""

# Function to generate secure password
function New-SecurePassword {
    $length = 16
    $chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789!@#$%^&*()"
    $password = -join (1..$length | ForEach-Object { $chars[(Get-Random -Maximum $chars.Length)] })
    return $password
}

# 1. Select directory if not provided
if (-not $SharePath) {
    Add-Type -AssemblyName System.Windows.Forms
    $folderBrowser = New-Object System.Windows.Forms.FolderBrowserDialog
    $folderBrowser.Description = "Select the directory to share for FDS Orchestrator"
    $folderBrowser.RootFolder = [System.Environment+SpecialFolder]::MyComputer
    
    if ($folderBrowser.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        $SharePath = $folderBrowser.SelectedPath
    } else {
        Write-Host "No directory selected. Exiting..." -ForegroundColor Red
        exit
    }
}

Write-Host "Selected directory: $SharePath" -ForegroundColor Green

# 2. Create subdirectories
Write-Host "`nCreating FDS subdirectories..." -ForegroundColor Yellow
$directories = @("FDS_Input", "FDS_Calculating", "FDS_Result")
foreach ($dir in $directories) {
    $fullPath = Join-Path $SharePath $dir
    if (-not (Test-Path $fullPath)) {
        New-Item -ItemType Directory -Path $fullPath -Force | Out-Null
        Write-Host "  Created: $fullPath" -ForegroundColor Green
    } else {
        Write-Host "  Exists: $fullPath" -ForegroundColor Gray
    }
}

# 3. Configure user account
$credentials = @{}

if ($UseCurrentUser) {
    Write-Host "`nUsing current user account for sharing..." -ForegroundColor Yellow
    $credentials.Username = $env:USERNAME
    $credentials.Domain = $env:USERDOMAIN
    $credentials.FullUsername = "$($env:USERDOMAIN)\$($env:USERNAME)"
    Write-Host "  Current user: $($credentials.FullUsername)" -ForegroundColor Green
} else {
    Write-Host "`nCreating dedicated service account..." -ForegroundColor Yellow
    
    # Check if user already exists
    $existingUser = Get-LocalUser -Name $ServiceAccountName -ErrorAction SilentlyContinue
    
    if ($existingUser) {
        Write-Host "  User '$ServiceAccountName' already exists" -ForegroundColor Yellow
        $resetPassword = Read-Host "Do you want to reset the password? (y/n)"
        
        if ($resetPassword -eq 'y') {
            $password = New-SecurePassword
            $securePassword = ConvertTo-SecureString $password -AsPlainText -Force
            Set-LocalUser -Name $ServiceAccountName -Password $securePassword
            Write-Host "  Password reset successfully" -ForegroundColor Green
        } else {
            Write-Host "  Please enter the existing password for $ServiceAccountName" -ForegroundColor Yellow
            $securePassword = Read-Host -AsSecureString "Password"
            $password = [Runtime.InteropServices.Marshal]::PtrToStringAuto([Runtime.InteropServices.Marshal]::SecureStringToBSTR($securePassword))
        }
    } else {
        # Create new user
        $password = New-SecurePassword
        $securePassword = ConvertTo-SecureString $password -AsPlainText -Force
        
        try {
            New-LocalUser -Name $ServiceAccountName `
                         -Password $securePassword `
                         -Description "FDS Orchestrator Service Account" `
                         -PasswordNeverExpires `
                         -UserMayNotChangePassword | Out-Null
            
            # Add to Users group
            Add-LocalGroupMember -Group "Users" -Member $ServiceAccountName -ErrorAction SilentlyContinue
            
            Write-Host "  Created user: $ServiceAccountName" -ForegroundColor Green
        } catch {
            Write-Host "  Error creating user: $_" -ForegroundColor Red
            exit
        }
    }
    
    $credentials.Username = $ServiceAccountName
    $credentials.Domain = $env:COMPUTERNAME
    $credentials.FullUsername = "$($env:COMPUTERNAME)\$ServiceAccountName"
    $credentials.Password = $password
}

# 4. Remove existing share if exists
Write-Host "`nConfiguring SMB share..." -ForegroundColor Yellow
$existingShare = Get-SmbShare -Name $ShareName -ErrorAction SilentlyContinue
if ($existingShare) {
    Remove-SmbShare -Name $ShareName -Force
    Write-Host "  Removed existing share" -ForegroundColor Yellow
}

# 5. Create SMB share
try {
    if ($UseCurrentUser) {
        New-SmbShare -Name $ShareName `
                     -Path $SharePath `
                     -FullAccess $credentials.FullUsername `
                     -Description "FDS Orchestrator Share" | Out-Null
    } else {
        New-SmbShare -Name $ShareName `
                     -Path $SharePath `
                     -FullAccess $credentials.FullUsername, "Administrators" `
                     -Description "FDS Orchestrator Share" | Out-Null
    }
    Write-Host "  Created SMB share: $ShareName" -ForegroundColor Green
} catch {
    Write-Host "  Error creating share: $_" -ForegroundColor Red
    exit
}

# 6. Set NTFS permissions
Write-Host "`nSetting NTFS permissions..." -ForegroundColor Yellow
try {
    $acl = Get-Acl $SharePath
    
    # Remove inheritance
    $acl.SetAccessRuleProtection($true, $true)
    
    # Add full control for service account or current user
    $permission = New-Object System.Security.AccessControl.FileSystemAccessRule(
        $credentials.FullUsername,
        "FullControl",
        "ContainerInherit,ObjectInherit",
        "None",
        "Allow"
    )
    $acl.AddAccessRule($permission)
    
    # Apply ACL
    Set-Acl -Path $SharePath -AclObject $acl
    Write-Host "  Permissions set successfully" -ForegroundColor Green
} catch {
    Write-Host "  Error setting permissions: $_" -ForegroundColor Red
}

# 7. Configure firewall
Write-Host "`nConfiguring Windows Firewall..." -ForegroundColor Yellow
$firewallRule = Get-NetFirewallRule -DisplayName "FDS Orchestrator SMB" -ErrorAction SilentlyContinue
if (-not $firewallRule) {
    New-NetFirewallRule -DisplayName "FDS Orchestrator SMB" `
                        -Direction Inbound `
                        -Protocol TCP `
                        -LocalPort 445 `
                        -Action Allow `
                        -Profile Any | Out-Null
    Write-Host "  Firewall rule created" -ForegroundColor Green
} else {
    Write-Host "  Firewall rule already exists" -ForegroundColor Gray
}

# 8. Test share access
Write-Host "`nTesting share access..." -ForegroundColor Yellow
try {
    if ($UseCurrentUser) {
        $testPath = "\\$env:COMPUTERNAME\$ShareName"
        if (Test-Path $testPath) {
            Write-Host "  Share is accessible" -ForegroundColor Green
        }
    } else {
        # Test with net use
        $testResult = net use "\\$env:COMPUTERNAME\$ShareName" /user:$($credentials.FullUsername) $password 2>&1
        if ($LASTEXITCODE -eq 0) {
            Write-Host "  Authentication successful" -ForegroundColor Green
            net use "\\$env:COMPUTERNAME\$ShareName" /delete | Out-Null
        } else {
            Write-Host "  Authentication failed" -ForegroundColor Red
        }
    }
} catch {
    Write-Host "  Test failed: $_" -ForegroundColor Red
}

# 9. Generate configuration file
Write-Host "`nGenerating configuration..." -ForegroundColor Yellow
$configPath = Join-Path $PSScriptRoot "windows-host-config.json"
$config = @{
    SharePath = $SharePath
    ShareName = $ShareName
    ServerIP = (Get-NetIPAddress -AddressFamily IPv4 | Where-Object {$_.InterfaceAlias -notlike "*Loopback*"} | Select-Object -First 1).IPAddress
    Credentials = @{
        Username = $credentials.Username
        Domain = $credentials.Domain
        FullUsername = $credentials.FullUsername
    }
}

if (-not $UseCurrentUser) {
    $config.Credentials.Password = $password
}

$config | ConvertTo-Json -Depth 3 | Out-File -FilePath $configPath -Encoding UTF8
Write-Host "  Configuration saved to: $configPath" -ForegroundColor Green

# 10. Generate .env template
$envPath = Join-Path $PSScriptRoot "generated.env"
$envContent = @"
# Generated by Windows Host Setup Script
# Date: $(Get-Date -Format "yyyy-MM-dd HH:mm:ss")

# SMB Configuration
SMB_SERVER=$($config.ServerIP)
SMB_SHARE=$ShareName
SMB_USER=$($credentials.Username)
$(if (-not $UseCurrentUser) { "SMB_PASSWORD=$password" } else { "SMB_PASSWORD=# Enter your Windows password here" })

# Mount path (for Linux systems)
SMB_MOUNT_PATH=/mnt/fds_share

# Redis Configuration
REDIS_PORT=6379

# Worker Configuration
WORKER_REPLICAS=2
WORKER_CPU_LIMIT=2
WORKER_MEMORY_LIMIT=4G

# FDS Configuration
FDS_EXECUTABLE=fds
FDS_PATH=/usr/local/bin
"@

$envContent | Out-File -FilePath $envPath -Encoding UTF8
Write-Host "  .env template saved to: $envPath" -ForegroundColor Green

# Summary
Write-Host "`n==================================" -ForegroundColor Cyan
Write-Host "Setup Complete!" -ForegroundColor Green
Write-Host "==================================" -ForegroundColor Cyan
Write-Host ""
Write-Host "Share Information:" -ForegroundColor Yellow
Write-Host "  Network Path: \\$($config.ServerIP)\$ShareName" -ForegroundColor White
Write-Host "  Local Path: $SharePath" -ForegroundColor White
Write-Host ""
Write-Host "Credentials:" -ForegroundColor Yellow
Write-Host "  Username: $($credentials.FullUsername)" -ForegroundColor White
if (-not $UseCurrentUser) {
    Write-Host "  Password: $password" -ForegroundColor White
    Write-Host ""
    Write-Host "  IMPORTANT: Save these credentials securely!" -ForegroundColor Red
}
Write-Host ""
Write-Host "Next Steps:" -ForegroundColor Yellow
Write-Host "  1. Copy 'generated.env' to your Ubuntu orchestrator" -ForegroundColor White
Write-Host "  2. Run the Ubuntu setup script" -ForegroundColor White
Write-Host "  3. Deploy the Docker stack" -ForegroundColor White
Write-Host ""

# Optionally open the share folder
$openFolder = Read-Host "Do you want to open the share folder? (y/n)"
if ($openFolder -eq 'y') {
    Start-Process explorer.exe -ArgumentList $SharePath
}