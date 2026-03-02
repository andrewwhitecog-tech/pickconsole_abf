# Jellyfin Media Server - Troubleshooting Guide

**Machine:** HP Z4 Workstation
**Local IP:** 192.168.50.70
**Port:** 8790
**Remote Access:** Tailscale VPN (100.x.x.x:8790)

---

## Quick Start

1. Open PowerShell **as Administrator** on the Z4
2. Run: `Set-ExecutionPolicy Bypass -Scope Process -Force`
3. Run: `.\diagnose-jellyfin.ps1` to see what's wrong
4. Run: `.\fix-jellyfin-400.ps1` to auto-fix

---

## HTTP 400 Error - Causes and Fixes

| Cause | Symptom | Fix |
|-------|---------|-----|
| **BaseUrl is set** | Root URL returns 400, but `/baseurl/` works | Clear BaseUrl in network.xml (fix script does this) |
| **Bound to 127.0.0.1** | Works on localhost, fails from other devices | Clear LocalNetworkAddresses (fix script does this) |
| **RequireHttps enabled** | HTTP returns 400 or redirect | Disable RequireHttps (fix script does this) |
| **Remote access disabled** | Local works, remote gets blocked | Enable remote access in Jellyfin settings |
| **Firewall blocks port** | Connection times out | Add firewall rule for port 8790 |
| **Service not running** | Connection refused | Start Jellyfin service |
| **Tailscale disconnected** | 100.x.x.x unreachable | Open Tailscale app, check connection |
| **IP filter active** | Some devices blocked | Clear RemoteIPFilter in network.xml |

**Most common cause:** A `BaseUrl` set in Jellyfin's network configuration. When set
to something like `/jellyfin`, accessing `http://IP:8790/` returns 400 because the
server expects `http://IP:8790/jellyfin/`.

---

## Using the Diagnostic Script

**File:** `diagnose-jellyfin.ps1`

This script is **read-only** and safe to run anytime. It checks 7 things:

1. Is Jellyfin running?
2. Is port 8790 open to all interfaces (not just localhost)?
3. Are there config issues (BaseUrl, HTTPS, IP filters)?
4. Can it connect to Jellyfin locally?
5. Is the firewall configured?
6. Is Tailscale connected?
7. Does the API key work?

**Run it:**
```powershell
.\diagnose-jellyfin.ps1
```

**Custom port:**
```powershell
.\diagnose-jellyfin.ps1 -JellyfinPort 8096
```

---

## Using the Fix Script

**File:** `fix-jellyfin-400.ps1`

This script **modifies Jellyfin configuration**. It:
- Backs up config files before making changes
- Fixes network binding, BaseUrl, HTTPS, IP filter
- Adds firewall rule
- Restarts Jellyfin service
- Verifies the fix worked

**Run it (as Administrator):**
```powershell
Set-ExecutionPolicy Bypass -Scope Process -Force
.\fix-jellyfin-400.ps1
```

**Skip confirmation prompt:**
```powershell
.\fix-jellyfin-400.ps1 -Force
```

---

## Claude Code and Local Networks

**Claude Code runs in the cloud.** It cannot access local/private network addresses:

- `192.168.x.x` (LAN addresses)
- `10.x.x.x` (private networks)
- `172.16.x.x` - `172.31.x.x` (private networks)
- `100.x.x.x` (Tailscale VPN addresses)

**This is why Claude Code crashes** when asked to check `http://192.168.50.70:8790/`.
It's not a bug - the address simply isn't reachable from the cloud.

**Workaround:** Run the diagnostic script on the Z4 locally, then share the output
with Claude Code. Claude can help you interpret the results and suggest fixes.

```powershell
# Run on the Z4, then copy-paste the output to Claude Code:
.\diagnose-jellyfin.ps1
```

---

## Manual Troubleshooting Steps

If you prefer to check things yourself instead of running the scripts:

### Check if Jellyfin is running
```powershell
Get-Service JellyfinServer
# or
Get-Process jellyfin
```

### Check what's listening on port 8790
```powershell
Get-NetTCPConnection -LocalPort 8790 -State Listen
# or
netstat -ano | findstr :8790
```

### Read the network config
```powershell
# Service install:
Get-Content "$env:ProgramData\Jellyfin\Server\config\network.xml"

# Standalone install:
Get-Content "$env:LOCALAPPDATA\jellyfin\config\network.xml"
```

Look for these fields:
- `<BaseUrl>` - should be empty
- `<RequireHttps>` - should be `false`
- `<EnableRemoteAccess>` - should be `true`
- `<LocalNetworkAddresses>` - should be empty (no child elements)

### Test local connection
```powershell
Invoke-WebRequest http://localhost:8790/ -UseBasicParsing
Invoke-WebRequest http://localhost:8790/System/Info/Public -UseBasicParsing
```

### Check firewall
```powershell
Get-NetFirewallRule -Direction Inbound | Where-Object {
    ($_ | Get-NetFirewallPortFilter).LocalPort -eq 8790
} | Select-Object DisplayName, Enabled, Action
```

### Add firewall rule manually
```powershell
New-NetFirewallRule -DisplayName "Jellyfin (8790)" -Direction Inbound -Protocol TCP -LocalPort 8790 -Action Allow
```

### Check Tailscale
```powershell
& "C:\Program Files\Tailscale\tailscale.exe" status
& "C:\Program Files\Tailscale\tailscale.exe" ip -4
```

---

## Using the Jellyfin API Key

Your API key: `0e4951ea56444fcea4b3c108c3412c89`

This key grants admin access to the Jellyfin API. Keep it private.

### Using the API key in requests

**As a header (recommended):**
```powershell
$headers = @{ "X-Emby-Token" = "0e4951ea56444fcea4b3c108c3412c89" }
Invoke-WebRequest http://localhost:8790/System/Info -Headers $headers
```

**As a query parameter:**
```powershell
Invoke-WebRequest "http://localhost:8790/System/Info?api_key=0e4951ea56444fcea4b3c108c3412c89"
```

### Useful API endpoints

| Endpoint | Auth Required | Description |
|----------|:---:|-------------|
| `/System/Info/Public` | No | Basic server info, version |
| `/System/Info` | Yes | Full system info |
| `/Library/VirtualFolders` | Yes | List media libraries |
| `/System/Configuration` | Yes | Full server configuration |
| `/System/Logs` | Yes | List server log files |
| `/System/Restart` | Yes | Restart the server (POST) |

### Regenerate the API key

If the key is compromised, generate a new one:
1. Open Jellyfin in a browser (http://localhost:8790/)
2. Go to Dashboard > API Keys
3. Delete the old key
4. Click "+" to create a new one

---

## Common Configuration Issues

### Jellyfin config file locations

**Service install (most common):**
```
C:\ProgramData\Jellyfin\Server\config\network.xml
C:\ProgramData\Jellyfin\Server\config\system.xml
```

**Standalone/tray install:**
```
%LOCALAPPDATA%\jellyfin\config\network.xml
%LOCALAPPDATA%\jellyfin\config\system.xml
```

### Key network.xml settings

```xml
<NetworkConfiguration>
  <!-- Must be empty for root URL to work -->
  <BaseUrl />

  <!-- Set to false for HTTP access -->
  <RequireHttps>false</RequireHttps>

  <!-- Must be true for remote access -->
  <EnableRemoteAccess>true</EnableRemoteAccess>

  <!-- Must be empty to listen on all interfaces -->
  <LocalNetworkAddresses />

  <!-- Must be empty to allow all IPs -->
  <RemoteIPFilter />

  <!-- Your custom port -->
  <HttpServerPortNumber>8790</HttpServerPortNumber>
</NetworkConfiguration>
```

---

## Restoring from Backup

The fix script creates timestamped backups before making changes. To undo:

1. Find the backup folder:
   ```powershell
   dir "$env:ProgramData\Jellyfin\Server\config\backup_*"
   ```

2. Copy the backup files back:
   ```powershell
   $backup = "$env:ProgramData\Jellyfin\Server\config\backup_YYYYMMDD_HHMMSS"
   Copy-Item "$backup\network.xml" "$env:ProgramData\Jellyfin\Server\config\network.xml" -Force
   ```

3. Restart Jellyfin:
   ```powershell
   Restart-Service JellyfinServer
   ```

---

## Tailscale-Specific Issues

### Tailscale shows "disconnected"
- Open the Tailscale app and toggle it on
- Make sure you're signed in with the same account on all devices

### Can reach Tailscale IP but Jellyfin returns 400
- The 400 is from Jellyfin, not Tailscale
- Run `diagnose-jellyfin.ps1` to identify the Jellyfin config issue

### Tailscale IP changed
- Tailscale IPs (100.x.x.x) are stable and don't normally change
- Check your current IP: `& "C:\Program Files\Tailscale\tailscale.exe" ip -4`

### Subnet routing (access LAN devices through Tailscale)
- By default, Tailscale only connects to the device itself
- To access other LAN devices (like NAS drives) through the Z4:
  ```powershell
  & "C:\Program Files\Tailscale\tailscale.exe" up --advertise-routes=192.168.50.0/24
  ```
- Then approve the route in the Tailscale admin console (https://login.tailscale.com/admin)
