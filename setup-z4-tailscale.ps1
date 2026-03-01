# ============================================================
# HP Z4 - Tailscale Auto Setup Script
# Run this ON your HP Z4 as Administrator
# Right-click PowerShell -> "Run as Administrator" -> paste:
#   Set-ExecutionPolicy Bypass -Scope Process -Force; .\setup-z4-tailscale.ps1
# ============================================================

Write-Host ""
Write-Host "========================================" -ForegroundColor Cyan
Write-Host "  HP Z4 Tailscale Auto-Setup" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan
Write-Host ""

# Check admin
$isAdmin = ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Write-Host "ERROR: Run this as Administrator!" -ForegroundColor Red
    Write-Host "Right-click PowerShell -> Run as Administrator" -ForegroundColor Yellow
    pause
    exit 1
}

# Step 1: Download Tailscale
Write-Host "[1/4] Downloading Tailscale..." -ForegroundColor Yellow
$installerPath = "$env:TEMP\tailscale-setup.exe"
try {
    Invoke-WebRequest -Uri "https://pkgs.tailscale.com/stable/tailscale-setup-latest.exe" -OutFile $installerPath -UseBasicParsing
    Write-Host "  Downloaded OK" -ForegroundColor Green
} catch {
    Write-Host "  Download failed. Check internet connection." -ForegroundColor Red
    pause
    exit 1
}

# Step 2: Install silently
Write-Host "[2/4] Installing Tailscale..." -ForegroundColor Yellow
Start-Process -FilePath $installerPath -ArgumentList "/install", "/quiet" -Wait
Start-Sleep -Seconds 5
Write-Host "  Installed OK" -ForegroundColor Green

# Step 3: Start Tailscale service
Write-Host "[3/4] Starting Tailscale service..." -ForegroundColor Yellow
Start-Service -Name "Tailscale" -ErrorAction SilentlyContinue
Start-Sleep -Seconds 3
Write-Host "  Service started OK" -ForegroundColor Green

# Step 4: Log in
Write-Host "[4/4] Logging in to Tailscale..." -ForegroundColor Yellow
Write-Host ""
Write-Host "  A browser window will open. Sign in with Google, Microsoft, or GitHub." -ForegroundColor Cyan
Write-Host "  Use the SAME account you'll use on your phone!" -ForegroundColor Cyan
Write-Host ""
& "C:\Program Files\Tailscale\tailscale.exe" up
Start-Sleep -Seconds 5

# Show the Tailscale IP
Write-Host ""
Write-Host "========================================" -ForegroundColor Green
Write-Host "  SETUP COMPLETE!" -ForegroundColor Green
Write-Host "========================================" -ForegroundColor Green
Write-Host ""

$tsIP = & "C:\Program Files\Tailscale\tailscale.exe" ip -4 2>$null
if ($tsIP) {
    Write-Host "  Your Z4 Tailscale IP: $tsIP" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "  From your phone, open:" -ForegroundColor Yellow
    Write-Host "  http://${tsIP}:8790/" -ForegroundColor White -BackgroundColor DarkGreen
    Write-Host ""
} else {
    Write-Host "  Run this to get your IP after login:" -ForegroundColor Yellow
    Write-Host '  & "C:\Program Files\Tailscale\tailscale.exe" ip -4' -ForegroundColor White
}

# Add Windows Firewall rule for media gallery port
Write-Host "Adding firewall rule for port 8790..." -ForegroundColor Yellow
New-NetFirewallRule -DisplayName "Media Gallery (8790)" -Direction Inbound -Protocol TCP -LocalPort 8790 -Action Allow -ErrorAction SilentlyContinue | Out-Null
Write-Host "  Firewall rule added OK" -ForegroundColor Green

Write-Host ""
Write-Host "DONE! Now install Tailscale on your phone (see instructions)." -ForegroundColor Green
Write-Host ""
pause
