# Docker Swarm Join Diagnostics Script
# This script helps diagnose and fix Docker Swarm join issues on Windows

param(
    [Parameter(Mandatory=$true)]
    [string]$ManagerIP,
    
    [Parameter(Mandatory=$false)]
    [string]$JoinToken = ""
)

Write-Host "==================================" -ForegroundColor Cyan
Write-Host "Docker Swarm Join Diagnostics" -ForegroundColor Cyan
Write-Host "==================================" -ForegroundColor Cyan
Write-Host ""

# Function to run command and capture output
function Run-Command {
    param(
        [string]$Command,
        [string]$Description
    )
    Write-Host "Running: $Description" -ForegroundColor Yellow
    Write-Host "  Command: $Command" -ForegroundColor Gray
    try {
        $output = Invoke-Expression $Command 2>&1
        Write-Host "  Result: Success" -ForegroundColor Green
        if ($output) {
            Write-Host "  Output: $output" -ForegroundColor Gray
        }
        return $true
    } catch {
        Write-Host "  Result: Failed - $_" -ForegroundColor Red
        return $false
    }
}

# 1. Check Docker status
Write-Host "[1/10] Checking Docker Desktop status..." -ForegroundColor Yellow
$dockerRunning = $false
try {
    docker version | Out-Null
    $dockerRunning = $true
    Write-Host "  ✓ Docker is running" -ForegroundColor Green
    
    # Get Docker info
    $dockerInfo = docker info 2>&1
    $swarmStatus = docker info --format '{{.Swarm.LocalNodeState}}' 2>$null
    Write-Host "  Swarm Status: $swarmStatus" -ForegroundColor Gray
    
    if ($swarmStatus -eq "active") {
        Write-Host "  ! Already in swarm. Leaving..." -ForegroundColor Yellow
        docker swarm leave --force
        Start-Sleep -Seconds 2
    }
} catch {
    Write-Host "  ✗ Docker is not running" -ForegroundColor Red
    exit 1
}

# 2. Check network adapters
Write-Host "`n[2/10] Checking network adapters..." -ForegroundColor Yellow
$adapters = Get-NetAdapter | Where-Object { $_.Status -eq "Up" }
foreach ($adapter in $adapters) {
    Write-Host "  - $($adapter.Name): $($adapter.InterfaceDescription)" -ForegroundColor Gray
    $ip = (Get-NetIPAddress -InterfaceIndex $adapter.InterfaceIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue).IPAddress
    if ($ip) {
        Write-Host "    IP: $ip" -ForegroundColor Gray
    }
}

# 3. Test basic connectivity
Write-Host "`n[3/10] Testing basic connectivity to manager..." -ForegroundColor Yellow
$pingResult = Test-Connection -ComputerName $ManagerIP -Count 2 -Quiet
if ($pingResult) {
    Write-Host "  ✓ Manager is reachable via ICMP" -ForegroundColor Green
} else {
    Write-Host "  ✗ Cannot ping manager" -ForegroundColor Red
    Write-Host "  Note: ICMP might be blocked, continuing..." -ForegroundColor Yellow
}

# 4. Test specific ports
Write-Host "`n[4/10] Testing Docker Swarm ports..." -ForegroundColor Yellow
$ports = @(2377, 7946, 4789)
foreach ($port in $ports) {
    Write-Host "  Testing port $port..." -ForegroundColor Gray
    $tcpClient = New-Object System.Net.Sockets.TcpClient
    try {
        $tcpClient.ConnectAsync($ManagerIP, $port).Wait(1000) | Out-Null
        if ($tcpClient.Connected) {
            Write-Host "    ✓ Port $port is open" -ForegroundColor Green
            $tcpClient.Close()
        } else {
            Write-Host "    ✗ Port $port is closed or filtered" -ForegroundColor Red
        }
    } catch {
        Write-Host "    ✗ Port $port is not accessible" -ForegroundColor Red
    }
}

# 5. Check Windows Firewall rules
Write-Host "`n[5/10] Checking Windows Firewall rules..." -ForegroundColor Yellow
$requiredRules = @(
    "Docker Swarm Management",
    "Docker Swarm Discovery TCP", 
    "Docker Swarm Discovery UDP",
    "Docker Swarm Overlay"
)

foreach ($ruleName in $requiredRules) {
    $rule = Get-NetFirewallRule -DisplayName $ruleName -ErrorAction SilentlyContinue
    if ($rule) {
        $enabled = if ($rule.Enabled -eq "True") { "Enabled" } else { "Disabled" }
        Write-Host "  ✓ $ruleName - $enabled" -ForegroundColor Green
    } else {
        Write-Host "  ✗ $ruleName - Missing" -ForegroundColor Red
    }
}

# 6. Check Docker daemon configuration
Write-Host "`n[6/10] Checking Docker daemon configuration..." -ForegroundColor Yellow
$dockerConfigPath = "$env:ProgramData\Docker\config\daemon.json"
if (Test-Path $dockerConfigPath) {
    Write-Host "  Docker daemon config found" -ForegroundColor Green
    $config = Get-Content $dockerConfigPath -Raw | ConvertFrom-Json
    if ($config.'hosts') {
        Write-Host "  ! Custom hosts configured: $($config.'hosts')" -ForegroundColor Yellow
    }
    if ($config.'insecure-registries') {
        Write-Host "  ! Insecure registries: $($config.'insecure-registries')" -ForegroundColor Yellow
    }
} else {
    Write-Host "  No custom daemon configuration" -ForegroundColor Gray
}

# 7. Check NAT/Hyper-V network
Write-Host "`n[7/10] Checking Docker networks..." -ForegroundColor Yellow
try {
    $networks = docker network ls --format "table {{.Name}}\t{{.Driver}}\t{{.Scope}}"
    Write-Host $networks -ForegroundColor Gray
    
    # Check for nat network
    $natNetwork = docker network inspect nat 2>$null | ConvertFrom-Json
    if ($natNetwork) {
        Write-Host "  NAT network subnet: $($natNetwork.IPAM.Config.Subnet)" -ForegroundColor Gray
    }
} catch {
    Write-Host "  Could not inspect Docker networks" -ForegroundColor Red
}

# 8. Check time synchronization
Write-Host "`n[8/10] Checking time synchronization..." -ForegroundColor Yellow
$w32tmStatus = w32tm /query /status 2>&1
if ($w32tmStatus -like "*Source:*") {
    $timeSource = ($w32tmStatus | Select-String "Source:").ToString().Split(":")[1].Trim()
    Write-Host "  Time source: $timeSource" -ForegroundColor Green
    
    # Compare time with manager (rough check)
    Write-Host "  Local time: $(Get-Date)" -ForegroundColor Gray
} else {
    Write-Host "  Could not determine time sync status" -ForegroundColor Yellow
}

# 9. Try alternative join methods
Write-Host "`n[9/10] Attempting to join swarm..." -ForegroundColor Yellow

if ($JoinToken) {
    # Method 1: Standard join
    Write-Host "  Method 1: Standard join..." -ForegroundColor Gray
    $joinCmd = "docker swarm join --token $JoinToken ${ManagerIP}:2377"
    $result = Invoke-Expression $joinCmd 2>&1
    Write-Host "  Result: $result" -ForegroundColor Gray
    
    # Wait and check status
    Start-Sleep -Seconds 5
    $swarmStatus = docker info --format '{{.Swarm.LocalNodeState}}' 2>$null
    
    if ($swarmStatus -ne "active") {
        Write-Host "  Method 1 failed, trying with advertise-addr..." -ForegroundColor Yellow
        
        # Get local IP
        $localIP = (Get-NetIPAddress -AddressFamily IPv4 | Where-Object { 
            $_.IPAddress -notlike "127.*" -and 
            $_.IPAddress -notlike "169.254.*" 
        }).IPAddress | Select-Object -First 1
        
        # Method 2: Join with advertise address
        Write-Host "  Method 2: Join with advertise-addr $localIP..." -ForegroundColor Gray
        docker swarm leave --force 2>$null
        Start-Sleep -Seconds 2
        
        $joinCmd = "docker swarm join --advertise-addr $localIP --token $JoinToken ${ManagerIP}:2377"
        $result = Invoke-Expression $joinCmd 2>&1
        Write-Host "  Result: $result" -ForegroundColor Gray
    }
} else {
    Write-Host "  No join token provided" -ForegroundColor Yellow
}

# 10. Final status check
Write-Host "`n[10/10] Final status check..." -ForegroundColor Yellow
Start-Sleep -Seconds 3

$finalStatus = docker info --format '{{.Swarm.LocalNodeState}}' 2>$null
if ($finalStatus -eq "active") {
    Write-Host "  ✓ Successfully joined swarm!" -ForegroundColor Green
    $nodeId = docker info --format '{{.Swarm.NodeID}}' 2>$null
    Write-Host "  Node ID: $nodeId" -ForegroundColor Gray
} else {
    Write-Host "  ✗ Failed to join swarm" -ForegroundColor Red
    Write-Host "`nTroubleshooting suggestions:" -ForegroundColor Yellow
    Write-Host "  1. Ensure manager node has ports 2377, 7946, 4789 open" -ForegroundColor White
    Write-Host "  2. Check if Windows Defender or antivirus is blocking" -ForegroundColor White
    Write-Host "  3. Try disabling Windows Firewall temporarily" -ForegroundColor White
    Write-Host "  4. Ensure both nodes are on same network subnet" -ForegroundColor White
    Write-Host "  5. Check manager logs: docker logs" -ForegroundColor White
    Write-Host "  6. On manager, check: docker node ls" -ForegroundColor White
    Write-Host "  7. Try restarting Docker Desktop on both machines" -ForegroundColor White
}

Write-Host "`n==================================" -ForegroundColor Cyan
Write-Host "Diagnostics Complete" -ForegroundColor Cyan
Write-Host "==================================`n" -ForegroundColor Cyan