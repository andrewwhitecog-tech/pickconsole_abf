# ============================================================
# Jellyfin HTTP 400 Diagnostic Script
# Run this ON your HP Z4 to find out why the media library
# is returning HTTP 400 errors.
#
# This script is READ-ONLY. It does NOT change anything.
# Safe to run as many times as you want.
#
# Usage:
#   .\diagnose-jellyfin.ps1
#   .\diagnose-jellyfin.ps1 -JellyfinPort 8096
# ============================================================

param(
    [int]$JellyfinPort = 8790,
    [string]$ApiKey = "0e4951ea56444fcea4b3c108c3412c89"
)

# --- Helper functions ---

function Write-Pass($msg) {
    Write-Host "  [PASS] " -ForegroundColor Green -NoNewline
    Write-Host $msg
}

function Write-Fail($msg, $detail) {
    Write-Host "  [FAIL] " -ForegroundColor Red -NoNewline
    Write-Host $msg
    if ($detail) {
        Write-Host "         -> $detail" -ForegroundColor Yellow
    }
}

function Write-Warn($msg, $detail) {
    Write-Host "  [WARN] " -ForegroundColor Yellow -NoNewline
    Write-Host $msg
    if ($detail) {
        Write-Host "         -> $detail" -ForegroundColor Yellow
    }
}

function Write-Info($msg) {
    Write-Host "  [INFO] " -ForegroundColor Cyan -NoNewline
    Write-Host $msg
}

# Track results for summary
$script:passCount = 0
$script:failCount = 0
$script:warnCount = 0

function Add-Pass($msg) { $script:passCount++; Write-Pass $msg }
function Add-Fail($msg, $detail) { $script:failCount++; Write-Fail $msg $detail }
function Add-Warn($msg, $detail) { $script:warnCount++; Write-Warn $msg $detail }

# --- Find Jellyfin data path ---

function Find-JellyfinDataPath {
    $paths = @(
        "$env:ProgramData\Jellyfin\Server",
        "$env:LOCALAPPDATA\jellyfin",
        "$env:LOCALAPPDATA\Jellyfin\Server",
        "$env:APPDATA\Jellyfin\Server",
        "C:\ProgramData\Jellyfin\Server"
    )
    foreach ($p in $paths) {
        $configDir = Join-Path $p "config"
        if (Test-Path $configDir) {
            return $p
        }
        if (Test-Path (Join-Path $p "network.xml")) {
            return $p
        }
    }
    return $null
}

# ============================================================
# START
# ============================================================

Write-Host ""
Write-Host "========================================" -ForegroundColor Cyan
Write-Host "  Jellyfin HTTP 400 Diagnostics" -ForegroundColor Cyan
Write-Host "  Port: $JellyfinPort" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan
Write-Host ""

# ============================================================
# CHECK 1: Jellyfin Service Status
# ============================================================

Write-Host "[1/7] Checking Jellyfin service..." -ForegroundColor Yellow

$service = Get-Service -Name "JellyfinServer" -ErrorAction SilentlyContinue
if (-not $service) {
    $service = Get-Service -Name "Jellyfin" -ErrorAction SilentlyContinue
}

if ($service) {
    if ($service.Status -eq 'Running') {
        Add-Pass "Jellyfin service is running ($($service.Name))"
    } else {
        Add-Fail "Jellyfin service exists but is $($service.Status)" "Start it: Start-Service $($service.Name)"
    }
} else {
    # Check if running as a standalone process
    $proc = Get-Process -Name "jellyfin" -ErrorAction SilentlyContinue
    if ($proc) {
        Add-Warn "Jellyfin running as standalone process (PID $($proc.Id)), not as a service"
    } else {
        Add-Fail "Jellyfin is not running (no service or process found)" "Start Jellyfin first, then re-run this script"
    }
}

Write-Host ""

# ============================================================
# CHECK 2: Port Binding
# ============================================================

Write-Host "[2/7] Checking port $JellyfinPort binding..." -ForegroundColor Yellow

try {
    $portBindings = Get-NetTCPConnection -LocalPort $JellyfinPort -State Listen -ErrorAction Stop

    foreach ($binding in $portBindings) {
        $addr = $binding.LocalAddress
        $pid = $binding.OwningProcess
        $procName = (Get-Process -Id $pid -ErrorAction SilentlyContinue).ProcessName

        if ($addr -eq "0.0.0.0" -or $addr -eq "::") {
            Add-Pass "Port $JellyfinPort listening on $addr (all interfaces) - Process: $procName (PID $pid)"
        } elseif ($addr -eq "127.0.0.1" -or $addr -eq "::1") {
            Add-Fail "Port $JellyfinPort listening on $addr (localhost ONLY!)" "Remote clients cannot connect. Fix with fix-jellyfin-400.ps1"
        } else {
            Add-Warn "Port $JellyfinPort listening on $addr (specific interface)" "May not be accessible from all networks"
        }
    }
} catch {
    # Fallback to netstat
    $netstat = netstat -ano 2>$null | Select-String ":$JellyfinPort\s"
    if ($netstat) {
        Add-Warn "Port $JellyfinPort is in use (could not get details without admin privileges)"
        Write-Info "Run as Administrator for full port binding details"
    } else {
        Add-Fail "Nothing is listening on port $JellyfinPort" "Jellyfin may not be running or is on a different port"
    }
}

Write-Host ""

# ============================================================
# CHECK 3: Network Configuration
# ============================================================

Write-Host "[3/7] Checking Jellyfin network configuration..." -ForegroundColor Yellow

$dataPath = Find-JellyfinDataPath

if (-not $dataPath) {
    Add-Fail "Could not find Jellyfin data directory" "Check if Jellyfin is installed"
    Write-Info "Looked in: ProgramData, LocalAppData, AppData"
} else {
    Write-Info "Jellyfin data path: $dataPath"

    $networkXmlPath = Join-Path $dataPath "config\network.xml"
    if (-not (Test-Path $networkXmlPath)) {
        $networkXmlPath = Join-Path $dataPath "network.xml"
    }

    if (Test-Path $networkXmlPath) {
        try {
            [xml]$networkConfig = Get-Content $networkXmlPath -ErrorAction Stop
            $ns = $networkConfig.DocumentElement

            # Check BaseUrl
            $baseUrl = $ns.BaseUrl
            if ($baseUrl -and $baseUrl.Trim() -ne "") {
                Add-Warn "BaseUrl is set to '$baseUrl'" "Access via http://IP:$JellyfinPort$baseUrl/ instead of just http://IP:$JellyfinPort/"
                Write-Host "         This is the #1 cause of HTTP 400 errors!" -ForegroundColor Red
            } else {
                Add-Pass "BaseUrl is empty (no path prefix required)"
            }

            # Check RequireHttps
            $requireHttps = $ns.RequireHttps
            if ($requireHttps -eq "true") {
                Add-Fail "RequireHttps is enabled" "HTTP requests will be rejected. Disable it or use HTTPS"
            } else {
                Add-Pass "RequireHttps is disabled (HTTP access works)"
            }

            # Check EnableRemoteAccess
            $remoteAccess = $ns.EnableRemoteAccess
            if ($remoteAccess -eq "false") {
                Add-Fail "Remote access is DISABLED" "Enable it in Jellyfin Dashboard > Networking"
            } else {
                Add-Pass "Remote access is enabled"
            }

            # Check LocalNetworkAddresses
            $localAddrs = $ns.SelectSingleNode("LocalNetworkAddresses")
            if ($localAddrs -and $localAddrs.HasChildNodes) {
                $addrList = ($localAddrs.ChildNodes | ForEach-Object { $_.InnerText }) -join ", "
                Add-Warn "LocalNetworkAddresses restricted to: $addrList" "May block some network interfaces"
            } else {
                Add-Pass "LocalNetworkAddresses not restricted (listens on all)"
            }

            # Check RemoteIPFilter
            $ipFilter = $ns.SelectSingleNode("RemoteIPFilter")
            if ($ipFilter -and $ipFilter.HasChildNodes) {
                $filterList = ($ipFilter.ChildNodes | ForEach-Object { $_.InnerText }) -join ", "
                Add-Warn "RemoteIPFilter is active: $filterList" "Some IPs may be blocked"
            } else {
                Add-Pass "No IP filtering active"
            }

        } catch {
            Add-Fail "Could not parse network.xml" "File may be corrupted: $networkXmlPath"
        }
    } else {
        Add-Warn "network.xml not found (using defaults)" "Jellyfin may not have been configured yet"
    }
}

Write-Host ""

# ============================================================
# CHECK 4: Local HTTP Connection Test
# ============================================================

Write-Host "[4/7] Testing local HTTP connection..." -ForegroundColor Yellow

$localUrl = "http://localhost:$JellyfinPort/"
$publicInfoUrl = "http://localhost:$JellyfinPort/System/Info/Public"

# Test root URL
try {
    $response = Invoke-WebRequest -Uri $localUrl -UseBasicParsing -TimeoutSec 10 -ErrorAction Stop
    Add-Pass "http://localhost:$JellyfinPort/ returns HTTP $($response.StatusCode)"
} catch {
    $statusCode = $null
    if ($_.Exception.Response) {
        $statusCode = [int]$_.Exception.Response.StatusCode
    }

    if ($statusCode -eq 400) {
        Add-Fail "http://localhost:$JellyfinPort/ returns HTTP 400 (Bad Request)" "Likely a BaseUrl or config issue"

        # If BaseUrl was detected, try with it
        if ($baseUrl -and $baseUrl.Trim() -ne "") {
            try {
                $baseUrlTest = "http://localhost:$JellyfinPort$baseUrl/"
                $resp2 = Invoke-WebRequest -Uri $baseUrlTest -UseBasicParsing -TimeoutSec 10 -ErrorAction Stop
                Write-Info "BUT http://localhost:$JellyfinPort$baseUrl/ works! (HTTP $($resp2.StatusCode))"
                Write-Host "         -> The BaseUrl '$baseUrl' is causing the 400." -ForegroundColor Red
                Write-Host "         -> Clear it with fix-jellyfin-400.ps1" -ForegroundColor Yellow
            } catch {}
        }
    } elseif ($statusCode) {
        Add-Warn "http://localhost:$JellyfinPort/ returns HTTP $statusCode"
    } else {
        Add-Fail "Cannot connect to http://localhost:$JellyfinPort/" "Connection refused or timed out"
    }
}

# Test public info endpoint (no auth required)
try {
    $pubResponse = Invoke-WebRequest -Uri $publicInfoUrl -UseBasicParsing -TimeoutSec 10 -ErrorAction Stop
    $pubInfo = $pubResponse.Content | ConvertFrom-Json -ErrorAction SilentlyContinue
    if ($pubInfo) {
        Write-Info "Jellyfin version: $($pubInfo.Version)"
        Write-Info "Server name: $($pubInfo.ServerName)"
    }
    Add-Pass "/System/Info/Public returns 200 (server core is healthy)"
} catch {
    $statusCode2 = $null
    if ($_.Exception.Response) {
        $statusCode2 = [int]$_.Exception.Response.StatusCode
    }
    if ($statusCode2) {
        Add-Warn "/System/Info/Public returns HTTP $statusCode2"
    } else {
        Add-Warn "Could not reach /System/Info/Public"
    }
}

Write-Host ""

# ============================================================
# CHECK 5: Windows Firewall
# ============================================================

Write-Host "[5/7] Checking Windows Firewall..." -ForegroundColor Yellow

try {
    $fwRules = Get-NetFirewallRule -Direction Inbound -Action Allow -Enabled True -ErrorAction Stop |
        Where-Object {
            $portFilter = $_ | Get-NetFirewallPortFilter -ErrorAction SilentlyContinue
            $portFilter -and $portFilter.LocalPort -eq $JellyfinPort -and $portFilter.Protocol -eq "TCP"
        }

    if ($fwRules) {
        $ruleName = ($fwRules | Select-Object -First 1).DisplayName
        Add-Pass "Firewall rule allows inbound TCP $JellyfinPort ($ruleName)"
    } else {
        Add-Fail "No firewall rule found for inbound TCP $JellyfinPort" "Run fix-jellyfin-400.ps1 or: New-NetFirewallRule -DisplayName 'Jellyfin' -Direction Inbound -Protocol TCP -LocalPort $JellyfinPort -Action Allow"
    }
} catch {
    Add-Warn "Could not check firewall rules (need Admin privileges)" "Run as Administrator for firewall check"
}

Write-Host ""

# ============================================================
# CHECK 6: Tailscale Status
# ============================================================

Write-Host "[6/7] Checking Tailscale..." -ForegroundColor Yellow

$tailscalePath = "C:\Program Files\Tailscale\tailscale.exe"

if (Test-Path $tailscalePath) {
    try {
        $tsIP = & $tailscalePath ip -4 2>&1
        if ($tsIP -match "^\d+\.\d+\.\d+\.\d+$") {
            Add-Pass "Tailscale is connected (IP: $tsIP)"
            Write-Info "Remote access URL: http://${tsIP}:$JellyfinPort/"
        } else {
            Add-Warn "Tailscale installed but may not be connected" "Open Tailscale and sign in"
        }
    } catch {
        Add-Warn "Tailscale installed but could not get status"
    }
} else {
    Add-Warn "Tailscale is not installed" "See setup-z4-tailscale.ps1 for installation"
}

Write-Host ""

# ============================================================
# CHECK 7: API Key Test
# ============================================================

Write-Host "[7/7] Testing Jellyfin API key..." -ForegroundColor Yellow

if ($ApiKey) {
    $apiUrl = "http://localhost:$JellyfinPort/System/Info"
    $headers = @{ "X-Emby-Token" = $ApiKey }

    try {
        $apiResponse = Invoke-WebRequest -Uri $apiUrl -Headers $headers -UseBasicParsing -TimeoutSec 10 -ErrorAction Stop
        $sysInfo = $apiResponse.Content | ConvertFrom-Json -ErrorAction SilentlyContinue
        if ($sysInfo) {
            Add-Pass "API key is valid - Jellyfin $($sysInfo.Version) responding"
            Write-Info "Operating System: $($sysInfo.OperatingSystem)"
            if ($sysInfo.HasPendingRestart) {
                Add-Warn "Jellyfin has a pending restart" "Restart the service to apply changes"
            }
        } else {
            Add-Pass "API key accepted (HTTP 200)"
        }
    } catch {
        $statusCode3 = $null
        if ($_.Exception.Response) {
            $statusCode3 = [int]$_.Exception.Response.StatusCode
        }
        if ($statusCode3 -eq 401) {
            Add-Fail "API key is invalid (HTTP 401 Unauthorized)" "Generate a new key in Jellyfin Dashboard > API Keys"
        } elseif ($statusCode3 -eq 400) {
            Add-Fail "API endpoint returns 400 (same BaseUrl issue)" "The 400 error affects API calls too"
        } elseif ($statusCode3) {
            Add-Warn "API returned HTTP $statusCode3"
        } else {
            Add-Warn "Could not reach API endpoint" "Server may not be running"
        }
    }
} else {
    Write-Info "No API key provided, skipping API test"
}

Write-Host ""

# ============================================================
# SUMMARY
# ============================================================

Write-Host "========================================" -ForegroundColor Cyan
Write-Host "  DIAGNOSTIC SUMMARY" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan
Write-Host ""

if ($script:failCount -gt 0) {
    Write-Host "  $($script:failCount) issue(s) found" -ForegroundColor Red -NoNewline
} else {
    Write-Host "  0 issues found" -ForegroundColor Green -NoNewline
}
if ($script:warnCount -gt 0) {
    Write-Host ", $($script:warnCount) warning(s)" -ForegroundColor Yellow
} else {
    Write-Host ""
}
Write-Host "  $($script:passCount) check(s) passed" -ForegroundColor Green
Write-Host ""

if ($script:failCount -gt 0) {
    Write-Host "  NEXT STEP: Run fix-jellyfin-400.ps1 as Administrator" -ForegroundColor Yellow
    Write-Host "  to auto-fix the issues above." -ForegroundColor Yellow
} elseif ($script:warnCount -gt 0) {
    Write-Host "  Some warnings found. Review them above." -ForegroundColor Yellow
    Write-Host "  If you're still getting 400 errors, try fix-jellyfin-400.ps1" -ForegroundColor Yellow
} else {
    Write-Host "  Everything looks good! If you're still having issues," -ForegroundColor Green
    Write-Host "  check TROUBLESHOOTING.md for more help." -ForegroundColor Green
}

Write-Host ""
Write-Host "========================================" -ForegroundColor Cyan
pause
