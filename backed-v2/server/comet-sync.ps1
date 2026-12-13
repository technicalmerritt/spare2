<#
.SYNOPSIS
  Backed Up (Comet) -> Syncro. Runs on John's own always-on machine, NEVER on a member's PC.

  Every run it:
    1. Reads every account, device and backup job from the Comet server.
    2. Matches each Comet device to a Syncro computer by PC name.
    3. Writes one line into that computer's asset field "Comet Backup", such as
         Backing up now, started 13 Dec 2026, 14:05. Last backup 12 Dec 2026, 03:10.
         42 GB stored of 250 GB. Checked 13 Dec 2026, 14:10.
       Script 08 turns that line into the member's Backups line in the tray.

  SAFE BY DEFAULT: without -Write it changes nothing. It only prints what it would write.

.SETUP (once, on the machine that will run this)
  1. Copy comet-sync.ps1 and comet-sync.config.example.json to a folder only you can open,
     for example C:\TM\comet-sync. Rename the example to comet-sync.config.json and fill it in.
  2. Comet: save the admin account's password (or an API token, if your Comet server offers
     them) as the only line of the file named in "CometSecretFile". Use an admin account kept
     for this job, without two-step sign-in, such as the one the install script uses.
  3. Syncro: Admin > API Tokens > New token, with permission to list and edit assets only.
     Save it as the only line of the file named in "SyncroKeyFile".
  4. Syncro: create the asset custom field "Comet Backup" (text) on the computer asset type.
  5. Try it:   powershell -ExecutionPolicy Bypass -File comet-sync.ps1
     Then one PC only:   ... -File comet-sync.ps1 -OnlyPC LAPTOP-G2LH868V -Write
     Then schedule it every 15 minutes with -Write (Task Scheduler).

.NOTES
  The two key files hold secrets. Keep them out of shared folders, backups you share, and email.
  NOT YET RUN against a real Comet server or the real Syncro API. See README, "Backed Up link".
#>
[CmdletBinding()]
param(
    [string]$ConfigPath = (Join-Path $PSScriptRoot 'comet-sync.config.json'),
    [switch]$Write,                 # without this, nothing is changed anywhere
    [string]$OnlyPC = ''            # limit a run to one PC name, for the first trial
)
$ErrorActionPreference = 'Stop'

# ---- Pure helpers (tested without any server) ------------------------------------------
$DateFormat = 'd MMM yyyy, HH:mm'
$Inv = [Globalization.CultureInfo]::InvariantCulture

function ConvertFrom-UnixTime([long]$Seconds) {
    return ([datetime]'1970-01-01T00:00:00Z').ToUniversalTime().AddSeconds($Seconds).ToLocalTime()
}

function Format-Size([double]$Bytes) {
    if ($Bytes -ge 1TB) { return ([Math]::Round($Bytes / 1TB, 1).ToString($Inv) + ' TB') }
    if ($Bytes -ge 10GB) { return ([Math]::Round($Bytes / 1GB).ToString($Inv) + ' GB') }
    if ($Bytes -ge 1GB) { return ([Math]::Round($Bytes / 1GB, 1).ToString($Inv) + ' GB') }
    return ([Math]::Round($Bytes / 1MB).ToString($Inv) + ' MB')
}

# Comet job codes (docs.cometbackup.com, API constants):
#   Classification 4001 = a backup job.
#   Status 5000 = finished and successful. 7001 = finished with a warning.
#   Status 6001 / 6002 / 6003 = running (active, revived, waiting to retry).
#   Status 7000-7007 otherwise = stopped without finishing (7006 = skipped, one was already running).
function Get-DeviceSummary {
    param($Jobs, [string]$DeviceId, [datetime]$Now)
    $mine = @($Jobs | Where-Object { $_.DeviceID -eq $DeviceId -and [int]$_.Classification -eq 4001 })
    $good = @($mine | Where-Object { [int]$_.Status -in 5000, 7001 -and [long]$_.EndTime -gt 0 } | Sort-Object { [long]$_.EndTime } -Descending)
    $running = @($mine | Where-Object { [int]$_.Status -in 6001, 6002, 6003 -and [long]$_.EndTime -eq 0 } | Sort-Object { [long]$_.StartTime } -Descending)
    $failed = @($mine | Where-Object { [int]$_.Status -ge 7000 -and [int]$_.Status -notin 7001, 7006 -and [long]$_.EndTime -gt 0 } | Sort-Object { [long]$_.EndTime } -Descending)
    $out = @{ Last = $null; Started = $null; FailedAt = $null }
    if ($good.Count) { $out.Last = ConvertFrom-UnixTime $good[0].EndTime }
    if ($running.Count) {
        $st = ConvertFrom-UnixTime $running[0].StartTime
        # A job "running" for more than two days is a leftover, not a backup in progress.
        if (($Now - $st).TotalHours -le 48) { $out.Started = $st }
    }
    if ($failed.Count) {
        $f = ConvertFrom-UnixTime $failed[0].EndTime
        if (-not $out.Last -or $f -gt $out.Last) { $out.FailedAt = $f }
    }
    return $out
}

# Space used across the account's storage, and its limit if one is set.
function Get-AccountSpace {
    param($Profile)
    $used = 0.0; $limit = 0.0
    if ($Profile.Destinations) {
        foreach ($d in $Profile.Destinations.PSObject.Properties) {
            $v = $d.Value
            if ($v.Statistics -and $v.Statistics.ClientProvidedSize) { $used += [double]$v.Statistics.ClientProvidedSize.Size }
            if ($v.StorageLimitEnabled -and [double]$v.StorageLimitBytes -gt 0) { $limit += [double]$v.StorageLimitBytes }
        }
    }
    return @{ Used = $used; Limit = $limit }
}

function Format-BackupLine {
    param($Summary, $Space, [datetime]$Now)
    $parts = @()
    if ($Summary.Started) { $parts += 'Backing up now, started ' + $Summary.Started.ToString($DateFormat, $Inv) + '.' }
    if ($Summary.Last)    { $parts += 'Last backup ' + $Summary.Last.ToString($DateFormat, $Inv) + '.' }
    else                  { $parts += 'No backup yet.' }
    if ($Space -and $Space.Used -gt 0) {
        $s = (Format-Size $Space.Used) + ' stored'
        if ($Space.Limit -gt 0) { $s += ' of ' + (Format-Size $Space.Limit) }
        $parts += $s + '.'
    }
    if ($Summary.FailedAt) { $parts += 'Last try ' + $Summary.FailedAt.ToString($DateFormat, $Inv) + ' did not finish.' }
    $parts += 'Checked ' + $Now.ToString($DateFormat, $Inv) + '.'
    return ($parts -join ' ')
}

# The line without its "Checked ..." stamp, to tell whether anything real has changed.
function Get-LineCore([string]$Line) { return (($Line + '') -replace '\s*Checked [^.]+\.\s*$', '').Trim() }

# Write when the facts changed, or when the stamp is old enough that "running now" would go stale.
function Test-NeedsWrite {
    param([string]$Old, [string]$New, [datetime]$Now, [int]$RefreshMinutes = 45)
    if ((Get-LineCore $Old) -ne (Get-LineCore $New)) { return $true }
    if ($New -notmatch '^Backing up now') { return $false }
    if ($Old -match 'Checked (\d{1,2} \w{3} \d{4}, \d{2}:\d{2})') {
        try { return (($Now - [datetime]::ParseExact($Matches[1], $DateFormat, $Inv)).TotalMinutes -ge $RefreshMinutes) } catch { return $true }
    }
    return $true
}

# One Comet device per PC name. Returns a table: PC name (upper case) -> @{ User; DeviceId; Profile },
# and lists the names that could not be matched safely.
function Get-DeviceMap {
    param($Profiles, $Overrides)
    $map = @{}; $clash = @{}
    foreach ($u in $Profiles.PSObject.Properties) {
        if (-not $u.Value.Devices) { continue }
        foreach ($d in $u.Value.Devices.PSObject.Properties) {
            $name = ([string]$d.Value.FriendlyName).Trim().ToUpperInvariant()
            if (-not $name) { continue }
            if ($map.ContainsKey($name)) { $clash[$name] = $true; continue }
            $map[$name] = @{ User = $u.Name; DeviceId = $d.Name; Profile = $u.Value }
        }
    }
    foreach ($n in @($clash.Keys)) { $map.Remove($n) }
    # Overrides from the config: "PC NAME": "comet-username" (for a PC whose Comet device has another name)
    if ($Overrides) {
        foreach ($o in $Overrides.PSObject.Properties) {
            $prof = $Profiles.PSObject.Properties[[string]$o.Value]
            if (-not $prof -or -not $prof.Value.Devices) { continue }
            $devs = @($prof.Value.Devices.PSObject.Properties)
            $pick = @($devs | Where-Object { ([string]$_.Value.FriendlyName).Trim() -ieq $o.Name })
            if (-not $pick.Count -and $devs.Count -eq 1) { $pick = $devs }
            if ($pick.Count -eq 1) {
                $map[$o.Name.ToUpperInvariant()] = @{ User = $prof.Name; DeviceId = $pick[0].Name; Profile = $prof.Value }
                $clash.Remove($o.Name.ToUpperInvariant())
            }
        }
    }
    return @{ Map = $map; Clashes = @($clash.Keys) }
}
# ---- End of pure helpers ---------------------------------------------------------------

function Say([string]$Text) {
    $line = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss') + '  ' + $Text
    Write-Output $line
    if ($script:LogFile) { try { Add-Content -Path $script:LogFile -Value $line -Encoding UTF8 } catch { } }
}

function Read-Secret([string]$Path, [string]$What) {
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { throw "$What file not found: $Path" }
    $v = ([IO.File]::ReadAllText($Path)).Trim()
    if (-not $v) { throw "$What file is empty: $Path" }
    return $v
}

if (-not (Test-Path -LiteralPath $ConfigPath)) { throw "Config file not found: $ConfigPath. Copy comet-sync.config.example.json and fill it in." }
$cfg = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json
$script:LogFile = $cfg.LogFile
$field = if ($cfg.FieldName) { [string]$cfg.FieldName } else { 'Comet Backup' }
foreach ($need in 'CometUrl', 'CometAdminUser', 'SyncroSubdomain', 'SyncroKeyFile') {
    if (-not $cfg.$need) { throw "Config is missing '$need'." }
}
$cometSecretFile = if ($cfg.CometSecretFile) { $cfg.CometSecretFile } else { $cfg.CometTokenFile }
if (-not $cometSecretFile) { throw "Config is missing 'CometSecretFile'." }
if ($cfg.CometUrl -notmatch '^https://') { throw 'CometUrl must start with https://' }
if ($cfg.SyncroSubdomain -notmatch '^[a-z0-9-]+$') { throw 'SyncroSubdomain is the first part of your Syncro address only, such as "technicalmerritt".' }

[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$cometSecret = Read-Secret $cometSecretFile 'Comet password'
$syncroKey  = Read-Secret $cfg.SyncroKeyFile 'Syncro key'
$cometBase  = ([string]$cfg.CometUrl).TrimEnd('/')
$syncroBase = "https://$($cfg.SyncroSubdomain).syncromsp.com/api/v1"
$now = Get-Date

function Invoke-Comet([string]$Path, [hashtable]$Extra = @{}) {
    # Comet accepts either the account's password or an API token in the Password field.
    $body = @{ Username = [string]$cfg.CometAdminUser; AuthType = 'Password'; Password = $cometSecret } + $Extra
    return Invoke-RestMethod -Method Post -Uri ($cometBase + $Path) -Body $body -TimeoutSec 120
}
function Invoke-Syncro([string]$Method, [string]$Path, $Body = $null) {
    $p = @{ Method = $Method; Uri = ($syncroBase + $Path); Headers = @{ Authorization = "Bearer $syncroKey"; Accept = 'application/json' }; TimeoutSec = 120 }
    if ($null -ne $Body) { $p.Body = ($Body | ConvertTo-Json -Depth 6); $p.ContentType = 'application/json' }
    return Invoke-RestMethod @p
}

Say ("Start. " + $(if ($Write) { 'WRITE mode.' } else { 'Dry run: nothing will be changed.' }) + $(if ($OnlyPC) { " Only PC: $OnlyPC." } else { '' }))

# ---- 1. Comet: accounts, devices, jobs -------------------------------------------------
$profiles = Invoke-Comet '/api/v1/admin/list-users-full'
$start = [long]([DateTimeOffset]$now.AddDays(-45)).ToUnixTimeSeconds()
$end   = [long]([DateTimeOffset]$now.AddDays(1)).ToUnixTimeSeconds()
$byId = @{}
foreach ($j in @(Invoke-Comet '/api/v1/admin/get-jobs-for-date-range' @{ Start = $start; End = $end })) { if ($j.GUID) { $byId[$j.GUID] = $j } }
# Jobs still running may not be in a date range, so ask for the recent and unfinished ones too.
try { foreach ($j in @(Invoke-Comet '/api/v1/admin/get-jobs-recent')) { if ($j.GUID) { $byId[$j.GUID] = $j } } }
catch { Say ('Note: the recent-jobs call failed (' + $_.Exception.Message + '). Carrying on with the date range only.') }
$jobs = @($byId.Values)
$dm = Get-DeviceMap $profiles $cfg.Map
Say ("Comet: {0} accounts, {1} devices matched by name, {2} jobs in the last 45 days." -f @($profiles.PSObject.Properties).Count, $dm.Map.Count, $jobs.Count)
foreach ($c in $dm.Clashes) { Say "Skipped: more than one Comet device is called $c. Add it to Map in the config." }

# ---- 2. Syncro: computers --------------------------------------------------------------
$assets = @(); $page = 1
do {
    $r = Invoke-Syncro 'Get' "/customer_assets?page=$page"
    $assets += @($r.assets)
    $pages = if ($r.meta -and $r.meta.total_pages) { [int]$r.meta.total_pages } else { 1 }
    $page++
} while ($page -le $pages -and $page -le 200)
Say ("Syncro: {0} assets read." -f $assets.Count)

# ---- 3. Work out each line, and write the ones that changed ----------------------------
$written = 0; $same = 0; $would = 0
foreach ($a in $assets) {
    $pc = ([string]$a.name).Trim().ToUpperInvariant()
    if (-not $pc -or -not $dm.Map.ContainsKey($pc)) { continue }
    if ($OnlyPC -and $pc -ne $OnlyPC.Trim().ToUpperInvariant()) { continue }
    $m = $dm.Map[$pc]
    $line = Format-BackupLine (Get-DeviceSummary $jobs $m.DeviceId $now) (Get-AccountSpace $m.Profile) $now
    $old = ''
    if ($a.properties -and $a.properties.PSObject.Properties[$field]) { $old = [string]$a.properties.$field }
    if (-not (Test-NeedsWrite $old $line $now)) { $same++; continue }
    if (-not $Write) { $would++; Say "Would write, $pc (Comet account $($m.User)): $line"; continue }

    # Send only the one field, then read the computer back and make sure nothing else moved.
    [void](Invoke-Syncro 'Put' "/customer_assets/$($a.id)" @{ properties = @{ $field = $line } })
    $after = (Invoke-Syncro 'Get' "/customer_assets/$($a.id)").asset
    $lost = @()
    if ($a.properties) {
        foreach ($p in $a.properties.PSObject.Properties) {
            if ($p.Name -eq $field) { continue }
            $nowVal = if ($after.properties -and $after.properties.PSObject.Properties[$p.Name]) { [string]$after.properties.($p.Name) } else { $null }
            if ($null -eq $nowVal -and [string]$p.Value -ne '') { $lost += $p.Name }
        }
    }
    if ($lost.Count) {
        $restore = @{}
        foreach ($n in $lost) { $restore[$n] = $a.properties.$n }
        [void](Invoke-Syncro 'Put' "/customer_assets/$($a.id)" @{ properties = $restore })
        throw ("STOPPED. Writing '$field' on $pc cleared other fields (" + ($lost -join ', ') + '). They have been put back. Do not schedule this script; tell whoever maintains it.')
    }
    $written++
    Say "Written, ${pc}: $line"
}
Say ("Done. Written: $written. Unchanged: $same." + $(if (-not $Write) { " Would write: $would. Run again with -Write to make the changes." } else { '' }))
