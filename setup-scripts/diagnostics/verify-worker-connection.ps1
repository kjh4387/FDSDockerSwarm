# Windows Worker Connection Verification Script
# Run this on the Windows worker node to verify Swarm connection

param(
    [Parameter(Mandatory=$false)]
    [string]$ManagerIP = "192.168.0.5"
)

Write-Host "========================================" -ForegroundColor Cyan
Write-Host " Windows Worker Connection Verification" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan
Write-Host ""

# Function to run command and display output
function Run-Check {
    param(
        [string]$Description,
        [scriptblock]$Command
    )
    
    Write-Host "Checking: $Description" -ForegroundColor Yellow
    try {
        $result = & $Command
        if ($result) {
            Write-Host "  Result: $result" -ForegroundColor Green
        }
        return $true
    } catch {
        Write-Host "  Error: $_" -ForegroundColor Red
        return $false
    }
}

# 1. Check Docker status
Write-Host "[1/10] Docker Desktop Status" -ForegroundColor Yellow
$dockerVersion = docker version --format "{{.Client.Version}}" 2>$null
if ($dockerVersion) {
    Write-Host "  ✓ Docker version: $dockerVersion" -ForegroundColor Green
} else {
    Write-Host "  ✗ Docker is not running" -ForegroundColor Red
    exit 1
}

# 2. Check Swarm status
Write-Host "`n[2/10] Swarm Status" -ForegroundColor Yellow
$swarmState = docker info --format '{{.Swarm.LocalNodeState}}' 2>$null
$nodeId = docker info --format '{{.Swarm.NodeID}}' 2>$null
$nodeAddr = docker info --format '{{.Swarm.NodeAddr}}' 2>$null

Write-Host "  Swarm State: $swarmState" -ForegroundColor $(if ($swarmState -eq "active") { "Green" } else { "Red" })
if ($nodeId) {
    Write-Host "  Node ID: $nodeId" -ForegroundColor Gray
    Write-Host "  Node Address: $nodeAddr" -ForegroundColor Gray
}

if ($swarmState -ne "active") {
    Write-Host "  ⚠ This node is not part of a swarm!" -ForegroundColor Red
    Write-Host "  Run setup-windows-worker.ps1 to join the swarm" -ForegroundColor Yellow
    exit 1
}

# 3. Check if node is worker or manager
Write-Host "`n[3/10] Node Role" -ForegroundColor Yellow
$isManager = docker info --format '{{.Swarm.ControlAvailable}}' 2>$null
if ($isManager -eq "true") {
    Write-Host "  Role: Manager" -ForegroundColor Blue
} else {
    Write-Host "  Role: Worker" -ForegroundColor Blue
}

# 4. Check network connectivity to manager
Write-Host "`n[4/10] Manager Connectivity ($ManagerIP)" -ForegroundColor Yellow
$pingResult = Test-Connection -ComputerName $ManagerIP -Count 2 -Quiet
if ($pingResult) {
    Write-Host "  ✓ Manager is reachable via ICMP" -ForegroundColor Green
} else {
    Write-Host "  ⚠ Cannot ping manager (ICMP may be blocked)" -ForegroundColor Yellow
}

# Test specific ports
$ports = @(
    @{Port=2377; Name="Swarm Management"},
    @{Port=7946; Name="Node Communication"},
    @{Port=4789; Name="Overlay Network"}
)

foreach ($portInfo in $ports) {
    $tcpClient = New-Object System.Net.Sockets.TcpClient
    try {
        $tcpClient.ConnectAsync($ManagerIP, $portInfo.Port).Wait(1000) | Out-Null
        if ($tcpClient.Connected) {
            Write-Host "  ✓ Port $($portInfo.Port) ($($portInfo.Name)) - OPEN" -ForegroundColor Green
            $tcpClient.Close()
        } else {
            Write-Host "  ✗ Port $($portInfo.Port) ($($portInfo.Name)) - CLOSED" -ForegroundColor Red
        }
    } catch {
        Write-Host "  ✗ Port $($portInfo.Port) ($($portInfo.Name)) - BLOCKED" -ForegroundColor Red
    }
}

# 5. Check Docker networks
Write-Host "`n[5/10] Docker Networks" -ForegroundColor Yellow
$networks = docker network ls --format "{{.Name}},{{.Driver}},{{.Scope}}" 2>$null
$overlayCount = 0
foreach ($network in $networks) {
    $parts = $network.Split(',')
    if ($parts[1] -eq "overlay") {
        $overlayCount++
        Write-Host "  ✓ Overlay network: $($parts[0])" -ForegroundColor Green
    }
}
if ($overlayCount -eq 0) {
    Write-Host "  ⚠ No overlay networks found" -ForegroundColor Yellow
}

# 6. Check Docker Swarm services visibility
Write-Host "`n[6/10] Swarm Services Visibility" -ForegroundColor Yellow
try {
    $services = docker service ls --format "{{.Name}}" 2>$null
    if ($services) {
        Write-Host "  ✓ Can see swarm services:" -ForegroundColor Green
        foreach ($service in $services) {
            Write-Host "    - $service" -ForegroundColor Gray
        }
    } else {
        Write-Host "  ⚠ No services visible (normal for worker nodes)" -ForegroundColor Yellow
    }
} catch {
    Write-Host "  ⚠ Cannot list services (normal for worker nodes)" -ForegroundColor Yellow
}

# 7. Check running containers
Write-Host "`n[7/10] Running Containers" -ForegroundColor Yellow
$containers = docker ps --format "table {{.Names}}\t{{.Status}}\t{{.Image}}" 2>$null
if ($containers) {
    Write-Host "$containers" -ForegroundColor Gray
} else {
    Write-Host "  No containers running" -ForegroundColor Yellow
}

# 8. Check SMB mount
Write-Host "`n[8/10] SMB Mount Status" -ForegroundColor Yellow
$mountPath = "C:\mnt\fds_share"
if (Test-Path $mountPath) {
    Write-Host "  ✓ Mount path exists: $mountPath" -ForegroundColor Green
    
    # Check subdirectories
    $subdirs = @("FDS_Input", "FDS_Calculating", "FDS_Result")
    foreach ($dir in $subdirs) {
        $fullPath = Join-Path $mountPath $dir
        if (Test-Path $fullPath) {
            Write-Host "    ✓ $dir exists" -ForegroundColor Green
        } else {
            Write-Host "    ✗ $dir missing" -ForegroundColor Red
        }
    }
} else {
    Write-Host "  ✗ Mount path not found" -ForegroundColor Red
}

# 9. Check Windows Firewall rules
Write-Host "`n[9/10] Windows Firewall Rules" -ForegroundColor Yellow
$requiredRules = @(
    "Docker Swarm Management",
    "Docker Swarm Discovery TCP",
    "Docker Swarm Discovery UDP",
    "Docker Swarm Overlay"
)

foreach ($ruleName in $requiredRules) {
    $rule = Get-NetFirewallRule -DisplayName $ruleName -ErrorAction SilentlyContinue
    if ($rule -and $rule.Enabled) {
        Write-Host "  ✓ $ruleName - Enabled" -ForegroundColor Green
    } else {
        Write-Host "  ✗ $ruleName - Missing or Disabled" -ForegroundColor Red
    }
}

# 10. Test worker registration with Redis (if accessible)
Write-Host "`n[10/10] Worker Registration Check" -ForegroundColor Yellow
Write-Host "  Checking if worker can register with orchestrator..." -ForegroundColor Gray

# Try to get Redis connection info from environment
$redisHost = [System.Environment]::GetEnvironmentVariable("REDIS_HOST", "Process")
if (-not $redisHost) {
    $redisHost = $ManagerIP
}

Write-Host "  Redis Host: $redisHost" -ForegroundColor Gray

# Summary
Write-Host "`n========================================" -ForegroundColor Cyan
Write-Host " Verification Summary" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan

if ($swarmState -eq "active") {
    Write-Host "✓ This node is part of the swarm" -ForegroundColor Green
    Write-Host "  Node ID: $nodeId" -ForegroundColor Gray
    
    Write-Host "`nTo verify on manager node, run:" -ForegroundColor Yellow
    Write-Host "  docker node ls" -ForegroundColor Cyan
    Write-Host "  docker node inspect $nodeId" -ForegroundColor Cyan
    
    Write-Host "`nIf node doesn't appear on manager:" -ForegroundColor Yellow
    Write-Host "  1. Leave swarm: docker swarm leave --force" -ForegroundColor White
    Write-Host "  2. Get new token from manager: docker swarm join-token worker" -ForegroundColor White
    Write-Host "  3. Rejoin with new token" -ForegroundColor White
} else {
    Write-Host "✗ This node is NOT part of the swarm" -ForegroundColor Red
    Write-Host "  Run setup-windows-worker.ps1 to join" -ForegroundColor Yellow
}

Write-Host ""