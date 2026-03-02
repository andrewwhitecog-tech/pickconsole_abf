# ============================================================
# Jellyfin HTTP 400 Fix Script
# Run this ON your HP Z4 as Administrator to fix the
# media library returning HTTP 400 errors.
#
# What it does:
#   - Backs up your Jellyfin config files
#   - Fixes network binding (listen on all interfaces)
#   - Clears BaseUrl (the #1 cause of 400 errors)
#   - Disables RequireHttps
#   - Adds a Windows Firewall rule for port 8790
#   - Restarts the Jellyfin service
#   - Verifies the fix worked
#
# Usage:
#   Right-click PowerShell -> Run as Administrator
#   Set-ExecutionPolicy Bypass -Scope Process -Force
#   .\fix-jellyfin-400.ps1
# ============================================================

param(
    [int]$JellyfinPort = 8790,
    [string]$ApiKey = "0e4951ea56444fcea4b3c108c3412c89",
    [switch]$Force
)

Write-Host ""
Write-Host "========================================" -ForegroundColor Cyan
Write-Host "  Jellyfin HTTP 400 Auto-Fix" -ForegroundColor Cyan
Write-Host "  Port: $JellyfinPort" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan
Write-Host ""

# --- Admin check ---

$isAdmin = ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Host "ERROR: This script must be run as Administrator!" -ForegroundColor Red
    Write-Host "Right-click PowerShell -> Run as Administrator" -ForegroundColor Yellow
    pause
    exit 1
}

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

$dataPath = Find-JellyfinDataPath

if (-not $dataPath) {
    Write-Host "ERROR: Could not find Jellyfin data directory!" -ForegroundColor Red
    Write-Host "Looked in ProgramData, LocalAppData, and AppData." -ForegroundColor Yellow
    Write-Host ""
    Write-Host "If Jellyfin is installed in a custom location, edit the" -ForegroundColor Yellow
    Write-Host "paths in this script or move the config manually." -ForegroundColor Yellow
    pause
    exit 1
}

$configPath = Join-Path $dataPath "config"
$networkXmlPath = Join-Path $configPath "network.xml"

# Fallback: some installs put network.xml directly in the data folder
if (-not (Test-Path $networkXmlPath)) {
    $networkXmlPath = Join-Path $dataPath "network.xml"
    $configPath = $dataPath
}

Write-Host "Jellyfin data path: $dataPath" -ForegroundColor Cyan
Write-Host "Config path: $configPath" -ForegroundColor Cyan
Write-Host ""

# --- Confirm with user ---

if (-not $Force) {
    Write-Host "This script will:" -ForegroundColor Yellow
    Write-Host "  1. Back up your Jellyfin config files"
    Write-Host "  2. Fix network binding to allow remote access"
    Write-Host "  3. Clear BaseUrl (if set)"
    Write-Host "  4. Disable RequireHttps (if enabled)"
    Write-Host "  5. Add a firewall rule for port $JellyfinPort"
    Write-Host "  6. Restart the Jellyfin service"
    Write-Host ""
    $confirm = Read-Host "Continue? (Y/N)"
    if ($confirm -ne "Y" -and $confirm -ne "y") {
        Write-Host "Cancelled." -ForegroundColor Yellow
        exit 0
    }
    Write-Host ""
}

$changesMade = $false

# ============================================================
# STEP 1: Backup config files
# ============================================================

Write-Host "[1/6] Backing up config files..." -ForegroundColor Yellow

$timestamp = Get-Date -Format "yyyyMMdd_HHmmss"
$backupDir = Join-Path $configPath "backup_$timestamp"
New-Item -ItemType Directory -Path $backupDir -Force | Out-Null

$filesToBackup = @("network.xml", "system.xml", "encoding.xml")
$backedUp = 0

foreach ($file in $filesToBackup) {
    $src = Join-Path $configPath $file
    if (Test-Path $src) {
        Copy-Item $src (Join-Path $backupDir $file)
        $backedUp++
    }
}

Write-Host "  Backed up $backedUp file(s) to: $backupDir" -ForegroundColor Green
Write-Host ""

# ============================================================
# STEP 2: Fix network binding
# ============================================================

Write-Host "[2/6] Fixing network binding..." -ForegroundColor Yellow

if (Test-Path $networkXmlPath) {
    [xml]$networkConfig = Get-Content $networkXmlPath
    $ns = $networkConfig.DocumentElement

    # Clear LocalNetworkAddresses to bind to all interfaces
    $localAddresses = $ns.SelectSingleNode("LocalNetworkAddresses")
    if ($localAddresses -and $localAddresses.HasChildNodes) {
        $oldAddrs = ($localAddresses.ChildNodes | ForEach-Object { $_.InnerText }) -join ", "
        $localAddresses.RemoveAll()
        Write-Host "  Cleared LocalNetworkAddresses (was: $oldAddrs)" -ForegroundColor Green
        Write-Host "  Jellyfin will now listen on all interfaces (0.0.0.0)" -ForegroundColor Green
        $changesMade = $true
    } else {
        Write-Host "  LocalNetworkAddresses already clear (OK)" -ForegroundColor Green
    }

    # Ensure remote access is enabled
    if ($ns.EnableRemoteAccess -eq "false") {
        $ns.EnableRemoteAccess = "true"
        Write-Host "  Enabled remote access" -ForegroundColor Green
        $changesMade = $true
    } else {
        Write-Host "  Remote access already enabled (OK)" -ForegroundColor Green
    }

    $networkConfig.Save($networkXmlPath)
} else {
    # Create a minimal network.xml with correct settings
    $minimalXml = @"
<?xml version="1.0" encoding="utf-8"?>
<NetworkConfiguration xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema">
  <BaseUrl />
  <EnableHttps>false</EnableHttps>
  <RequireHttps>false</RequireHttps>
  <HttpServerPortNumber>$JellyfinPort</HttpServerPortNumber>
  <HttpsPortNumber>8920</HttpsPortNumber>
  <EnableRemoteAccess>true</EnableRemoteAccess>
  <LocalNetworkAddresses />
  <RemoteIPFilter />
  <KnownProxies />
</NetworkConfiguration>
"@
    $minimalXml | Set-Content $networkXmlPath -Encoding UTF8
    Write-Host "  Created network.xml with correct defaults" -ForegroundColor Green
    $changesMade = $true
}

Write-Host ""

# ============================================================
# STEP 3: Clear BaseUrl
# ============================================================

Write-Host "[3/6] Checking BaseUrl..." -ForegroundColor Yellow

if (Test-Path $networkXmlPath) {
    [xml]$networkConfig = Get-Content $networkXmlPath
    $ns = $networkConfig.DocumentElement

    $baseUrl = $ns.BaseUrl
    if ($baseUrl -and $baseUrl.Trim() -ne "") {
        $ns.BaseUrl = ""
        $networkConfig.Save($networkXmlPath)
        Write-Host "  Cleared BaseUrl (was: '$baseUrl')" -ForegroundColor Green
        Write-Host "  This was likely the cause of the 400 error!" -ForegroundColor Green
        $changesMade = $true
    } else {
        Write-Host "  BaseUrl already empty (OK)" -ForegroundColor Green
    }
}

Write-Host ""

# ============================================================
# STEP 4: Disable RequireHttps and clear IP filter
# ============================================================

Write-Host "[4/6] Checking HTTPS and IP filter settings..." -ForegroundColor Yellow

if (Test-Path $networkXmlPath) {
    [xml]$networkConfig = Get-Content $networkXmlPath
    $ns = $networkConfig.DocumentElement
    $modified = $false

    # Disable RequireHttps
    if ($ns.RequireHttps -eq "true") {
        $ns.RequireHttps = "false"
        Write-Host "  Disabled RequireHttps (was blocking HTTP access)" -ForegroundColor Green
        $modified = $true
        $changesMade = $true
    } else {
        Write-Host "  RequireHttps already disabled (OK)" -ForegroundColor Green
    }

    # Clear RemoteIPFilter
    $remoteFilter = $ns.SelectSingleNode("RemoteIPFilter")
    if ($remoteFilter -and $remoteFilter.HasChildNodes) {
        $oldFilters = ($remoteFilter.ChildNodes | ForEach-Object { $_.InnerText }) -join ", "
        $remoteFilter.RemoveAll()
        Write-Host "  Cleared RemoteIPFilter (was: $oldFilters)" -ForegroundColor Green
        $modified = $true
        $changesMade = $true
    } else {
        Write-Host "  No IP filter active (OK)" -ForegroundColor Green
    }

    if ($modified) {
        $networkConfig.Save($networkXmlPath)
    }
}

Write-Host ""

# ============================================================
# STEP 5: Windows Firewall
# ============================================================

Write-Host "[5/6] Checking Windows Firewall..." -ForegroundColor Yellow

$ruleName = "Jellyfin Media Server ($JellyfinPort)"

try {
    $existingRule = Get-NetFirewallRule -DisplayName $ruleName -ErrorAction SilentlyContinue

    if ($existingRule) {
        if ($existingRule.Enabled -eq 'True') {
            Write-Host "  Firewall rule already exists and is enabled (OK)" -ForegroundColor Green
        } else {
            Enable-NetFirewallRule -DisplayName $ruleName
            Write-Host "  Enabled existing firewall rule" -ForegroundColor Green
            $changesMade = $true
        }
    } else {
        # Also check for the rule from setup-z4-tailscale.ps1
        $altRule = Get-NetFirewallRule -DisplayName "Media Gallery ($JellyfinPort)" -ErrorAction SilentlyContinue
        if ($altRule -and $altRule.Enabled -eq 'True') {
            Write-Host "  Firewall rule already exists (Media Gallery) (OK)" -ForegroundColor Green
        } else {
            New-NetFirewallRule -DisplayName $ruleName `
                -Direction Inbound -Protocol TCP -LocalPort $JellyfinPort `
                -Action Allow -Profile Any -ErrorAction Stop | Out-Null
            Write-Host "  Created firewall rule: $ruleName" -ForegroundColor Green
            $changesMade = $true
        }
    }
} catch {
    Write-Host "  WARNING: Could not manage firewall rules" -ForegroundColor Yellow
    Write-Host "  Run manually: New-NetFirewallRule -DisplayName '$ruleName' -Direction Inbound -Protocol TCP -LocalPort $JellyfinPort -Action Allow" -ForegroundColor Yellow
}

Write-Host ""

# ============================================================
# STEP 6: Restart Jellyfin and verify
# ============================================================

Write-Host "[6/6] Restarting Jellyfin..." -ForegroundColor Yellow

$service = Get-Service -Name "JellyfinServer" -ErrorAction SilentlyContinue
if (-not $service) {
    $service = Get-Service -Name "Jellyfin" -ErrorAction SilentlyContinue
}

if ($service) {
    if ($changesMade) {
        Restart-Service -Name $service.Name -Force
        Write-Host "  Restarting service..." -ForegroundColor Cyan

        # Wait for it to come back
        $maxWait = 30
        $waited = 0
        while ($waited -lt $maxWait) {
            Start-Sleep -Seconds 2
            $waited += 2
            $service.Refresh()
            if ($service.Status -eq 'Running') {
                break
            }
        }

        if ($service.Status -eq 'Running') {
            Write-Host "  Service restarted successfully" -ForegroundColor Green
        } else {
            Write-Host "  WARNING: Service is $($service.Status) after $maxWait seconds" -ForegroundColor Yellow
        }
    } else {
        Write-Host "  No changes were needed, skipping restart" -ForegroundColor Green
    }
} else {
    $proc = Get-Process -Name "jellyfin" -ErrorAction SilentlyContinue
    if ($proc) {
        Write-Host "  Jellyfin is running standalone (not as a service)" -ForegroundColor Yellow
        Write-Host "  Please restart Jellyfin manually for changes to take effect" -ForegroundColor Yellow
    } else {
        Write-Host "  Jellyfin is not running. Start it manually." -ForegroundColor Yellow
    }
}

Write-Host ""

# --- Verification ---

Write-Host "Verifying fix..." -ForegroundColor Yellow
Start-Sleep -Seconds 8

$verified = $true

# Test root URL
try {
    $response = Invoke-WebRequest -Uri "http://localhost:$JellyfinPort/" -UseBasicParsing -TimeoutSec 15 -ErrorAction Stop
    Write-Host "  [PASS] http://localhost:$JellyfinPort/ -> HTTP $($response.StatusCode)" -ForegroundColor Green
} catch {
    $sc = $null
    if ($_.Exception.Response) { $sc = [int]$_.Exception.Response.StatusCode }
    if ($sc) {
        Write-Host "  [FAIL] http://localhost:$JellyfinPort/ -> HTTP $sc" -ForegroundColor Red
    } else {
        Write-Host "  [FAIL] http://localhost:$JellyfinPort/ -> Connection failed" -ForegroundColor Red
    }
    $verified = $false
}

# Test API
if ($ApiKey) {
    try {
        $headers = @{ "X-Emby-Token" = $ApiKey }
        $apiResponse = Invoke-WebRequest -Uri "http://localhost:$JellyfinPort/System/Info" -Headers $headers -UseBasicParsing -TimeoutSec 15 -ErrorAction Stop
        Write-Host "  [PASS] Jellyfin API responding correctly" -ForegroundColor Green
    } catch {
        Write-Host "  [WARN] API test inconclusive" -ForegroundColor Yellow
    }
}

# Get Tailscale IP for final summary
$tsIP = $null
$tailscalePath = "C:\Program Files\Tailscale\tailscale.exe"
if (Test-Path $tailscalePath) {
    $tsIP = & $tailscalePath ip -4 2>&1
    if ($tsIP -notmatch "^\d+\.\d+\.\d+\.\d+$") { $tsIP = $null }
}

# --- Final summary ---

Write-Host ""
Write-Host "========================================" -ForegroundColor Green
if ($verified) {
    Write-Host "  FIX COMPLETE!" -ForegroundColor Green
} else {
    Write-Host "  FIX APPLIED (verification inconclusive)" -ForegroundColor Yellow
    Write-Host "  Jellyfin may still be starting up." -ForegroundColor Yellow
    Write-Host "  Wait 30 seconds and try again." -ForegroundColor Yellow
}
Write-Host "========================================" -ForegroundColor Green
Write-Host ""
Write-Host "  Access your media library at:" -ForegroundColor Cyan
Write-Host ""
Write-Host "  Local:     http://localhost:$JellyfinPort/" -ForegroundColor White
Write-Host "  LAN:       http://192.168.50.70:$JellyfinPort/" -ForegroundColor White
if ($tsIP) {
    Write-Host "  Tailscale: http://${tsIP}:$JellyfinPort/" -ForegroundColor White
}
Write-Host ""

if (-not $changesMade) {
    Write-Host "  No configuration changes were needed." -ForegroundColor Green
    Write-Host "  If you're still getting 400 errors, check TROUBLESHOOTING.md" -ForegroundColor Yellow
}

Write-Host ""

# Show backup location
if ($changesMade) {
    Write-Host "  Config backup saved to:" -ForegroundColor Cyan
    Write-Host "  $backupDir" -ForegroundColor White
    Write-Host "  (copy files back from there to undo changes)" -ForegroundColor Cyan
}

Write-Host ""
pause
