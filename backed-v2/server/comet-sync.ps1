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

    4. With a "Plans" table in the config: sets each Comet account's storage limit from the
       customer's "Backed Up plan" field (never below what is stored), and checks the recurring
       invoice carries that plan's product. A mismatch raises one ticket. Invoices are only read.

  SAFE BY DEFAULT: without -Write it changes nothing anywhere. It only prints what it would do.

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
# ---- Plans: the customer's "Backed Up plan" field decides the storage limit ---------------
# Turns what Syncro returned for the field into a plan name from the config.
# Returns '' for None or blank, the plan name when known, or '?<value>' when not recognised.
function Resolve-PlanName {
    param([string]$Value, $Plans, $Aliases)
    $v = ($Value + '').Trim()
    if ($Aliases -and $v -and $Aliases.PSObject.Properties[$v]) { $v = ([string]$Aliases.$v).Trim() }
    if (-not $v -or $v -ieq 'None') { return '' }
    if ($Plans) { foreach ($p in $Plans.PSObject.Properties) { if ($p.Name -ieq $v) { return $p.Name } } }
    return '?' + $v
}

# What to do about one Comet account's storage limit. Never lowers it below what is stored.
# Action: none (no plan) | unknown | same | set | refuse | skip
function Get-QuotaDecision {
    param($Profile, [string]$Plan, $Plans)
    if (-not $Plan) { return @{ Action = 'none'; Message = 'Plan is None or blank. Nothing changed in Comet.' } }
    if ($Plan.StartsWith('?')) { return @{ Action = 'unknown'; Message = "Plan value '$($Plan.Substring(1))' is not in the config. Nothing changed in Comet." } }
    $gb = [double]$Plans.$Plan.QuotaGB
    if ($gb -le 0) { return @{ Action = 'unknown'; Message = "Plan '$Plan' has no QuotaGB in the config. Nothing changed in Comet." } }
    $target = [long]($gb * 1GB)
    $dests = @(); if ($Profile.Destinations) { $dests = @($Profile.Destinations.PSObject.Properties) }
    if ($dests.Count -eq 0) { return @{ Action = 'skip'; Message = 'The Comet account has no storage vault yet. Nothing changed.' } }
    if ($dests.Count -gt 1) { return @{ Action = 'skip'; Message = "The Comet account has $($dests.Count) storage vaults. Set the limit by hand; nothing changed." } }
    $d = $dests[0].Value
    if ($d.StorageLimitID) { return @{ Action = 'skip'; Message = 'The vault uses a shared limit set on the Comet server. Nothing changed.' } }
    $current = if ($d.StorageLimitEnabled) { [long]$d.StorageLimitBytes } else { 0 }
    if ($d.StorageLimitEnabled -and $current -eq $target) { return @{ Action = 'same'; Message = "Limit already $(Format-Size $target)." } }
    $stored = 0.0
    if ($d.Statistics -and $d.Statistics.ClientProvidedSize) { $stored = [double]$d.Statistics.ClientProvidedSize.Size }
    if ($stored -gt $target) {
        return @{ Action = 'refuse'; Message = "NOT lowered: plan is $Plan ($(Format-Size $target)) but $(Format-Size $stored) is already stored. Sort this out with the customer." }
    }
    $from = if ($d.StorageLimitEnabled) { Format-Size $current } else { 'no limit' }
    return @{ Action = 'set'; DestId = $dests[0].Name; TargetBytes = $target; Message = "Limit $from -> $(Format-Size $target) for plan $Plan." }
}

# Every place two pieces of parsed JSON differ, as a list of paths. Used to prove that a
# profile written back to Comet changed in the limit fields and nowhere else.
function Get-JsonDiff {
    param($A, $B, [string]$Path = '')
    if ($null -eq $A -and $null -eq $B) { return @() }
    if ($null -eq $A -or $null -eq $B) { return @($Path) }
    # A date here means PowerShell re-read a text value as a date, and would write it back in
    # another form. Treat it as a difference so nothing is written.
    if ($A -is [datetime] -or $B -is [datetime]) { return @("$Path (date value)") }
    $aObj = $A -is [Management.Automation.PSCustomObject]; $bObj = $B -is [Management.Automation.PSCustomObject]
    if ($aObj -or $bObj) {
        if (-not ($aObj -and $bObj)) { return @($Path) }
        $out = @(); $names = @($A.PSObject.Properties.Name) + @($B.PSObject.Properties.Name) | Select-Object -Unique
        foreach ($n in $names) {
            $pa = $A.PSObject.Properties[$n]; $pb = $B.PSObject.Properties[$n]
            $sub = if ($Path) { "$Path.$n" } else { $n }
            if (-not $pa -or -not $pb) { $out += $sub } else { $out += @(Get-JsonDiff $pa.Value $pb.Value $sub) }
        }
        return $out
    }
    $aArr = $A -is [array]; $bArr = $B -is [array]
    if ($aArr -or $bArr) {
        if (-not ($aArr -and $bArr) -or $A.Count -ne $B.Count) { return @($Path) }
        $out = @()
        for ($i = 0; $i -lt $A.Count; $i++) { $out += @(Get-JsonDiff $A[$i] $B[$i] "$Path[$i]") }
        return $out
    }
    $sa = [Convert]::ToString($A, $Inv); $sb = [Convert]::ToString($B, $Inv)
    if ($sa -cne $sb) { return @($Path) }
    return @()
}

# After a limit change, only these paths may differ: the two limit fields of that vault,
# and any "ModifyTime" stamp Comet updates by itself.
function Get-UnexpectedChanges {
    param([string[]]$Paths, [string]$DestId)
    $ok = @("Destinations.$DestId.StorageLimitEnabled", "Destinations.$DestId.StorageLimitBytes")
    return @($Paths | Where-Object { $_ -and $ok -notcontains $_ -and $_ -notmatch '(^|\.)ModifyTime$' })
}

# Billing: does the recurring invoice carry the product for the plan? Returns '' when it
# matches, otherwise the ticket subject. $BilledIds = product ids on the recurring invoices.
function Get-BillingVerdict {
    param([string]$Plan, $Plans, $BilledIds)
    $billed = @()
    foreach ($p in $Plans.PSObject.Properties) { if (@($BilledIds) -contains [long]$p.Value.ProductId) { $billed += $p.Name } }
    if ($Plan.StartsWith('?')) { return '' }      # an unknown plan value is reported, not ticketed
    if (-not $Plan) {
        if ($billed.Count) { return "Backed Up billing: billed for $($billed -join ' and ') but plan is None" }
        return ''
    }
    if ($billed.Count -eq 0) { return "Backed Up billing: plan is $Plan but it is not on the recurring invoice" }
    $wrong = @($billed | Where-Object { $_ -ne $Plan })
    if ($billed -notcontains $Plan) { return "Backed Up billing: plan is $Plan but billed for $($wrong -join ' and ')" }
    if ($wrong.Count) { return "Backed Up billing: plan is $Plan but also billed for $($wrong -join ' and ')" }
    return ''
}

# One billing ticket at a time: is there one for this customer that is not closed yet?
function Test-OpenBillingTicket {
    param($Tickets, [string[]]$ClosedStatuses = @('Resolved'))
    foreach ($t in @($Tickets)) {
        if (([string]$t.subject) -like 'Backed Up billing:*' -and $ClosedStatuses -notcontains ([string]$t.status)) { return $true }
    }
    return $false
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

# ---- 3. Plans: storage limit follows the customer's "Backed Up plan"; billing is checked ----
# Skipped entirely unless the config has a "Plans" table.
$onlyName = $OnlyPC.Trim().ToUpperInvariant()
if ($cfg.Plans) {
    $planField = if ($cfg.PlanField) { [string]$cfg.PlanField } else { 'Backed Up plan' }
    $closed = if ($cfg.ClosedTicketStatuses) { @($cfg.ClosedTicketStatuses) } else { @('Resolved') }
    # Which customer owns each matched Comet account
    $acct = @{}
    foreach ($a in $assets) {
        $pc = ([string]$a.name).Trim().ToUpperInvariant()
        if (-not $pc -or -not $dm.Map.ContainsKey($pc)) { continue }
        if ($onlyName -and $pc -ne $onlyName) { continue }
        $u = $dm.Map[$pc].User
        if (-not $acct.ContainsKey($u)) { $acct[$u] = @{ Customers = @(); PCs = @() } }
        if ($a.customer_id -and $acct[$u].Customers -notcontains $a.customer_id) { $acct[$u].Customers += $a.customer_id }
        $acct[$u].PCs += $pc
    }
    $doneCustomers = @{}
    foreach ($u in @($acct.Keys | Sort-Object)) {
        $who = "Comet account $u ($($acct[$u].PCs -join ', '))"
        if ($acct[$u].Customers.Count -ne 1) { Say "Plan: $who belongs to $($acct[$u].Customers.Count) Syncro customers. Skipped."; continue }
        $custId = $acct[$u].Customers[0]
        try {
            $cust = (Invoke-Syncro 'Get' "/customers/$custId").customer
            $raw = ''
            if ($cust.properties -and $cust.properties.PSObject.Properties[$planField]) { $raw = [string]$cust.properties.$planField }
            $plan = Resolve-PlanName $raw $cfg.Plans $cfg.PlanAliases
        } catch { Say "Plan: $who, customer $custId could not be read ($($_.Exception.Message)). Skipped."; continue }

        # -- storage limit
        $dec = Get-QuotaDecision $profiles.$u $plan $cfg.Plans
        if ($dec.Action -ne 'set') { Say "Plan: $who, customer ${custId}: $($dec.Message)" }
        elseif (-not $Write) { Say "Plan: $who, customer ${custId}: would change. $($dec.Message)" }
        else {
            # Work from a fresh copy of the profile, change two fields, send it back, read it again.
            $fresh = Invoke-Comet '/api/v1/admin/get-user-profile' @{ TargetUser = $u }
            $dec = Get-QuotaDecision $fresh $plan $cfg.Plans
            if ($dec.Action -ne 'set') { Say "Plan: $who, customer ${custId}: $($dec.Message)" }
            else {
                $json = $fresh | ConvertTo-Json -Depth 100 -Compress
                $before = $json | ConvertFrom-Json
                $trip = @(Get-JsonDiff $fresh $before)
                if ($trip.Count) { throw "STOPPED before writing. The Comet profile for $u does not survive being read and re-written unchanged (" + (($trip | Select-Object -First 5) -join ', ') + '). Nothing was changed.' }
                $fresh.Destinations.($dec.DestId).StorageLimitEnabled = $true
                $fresh.Destinations.($dec.DestId).StorageLimitBytes = $dec.TargetBytes
                $res = Invoke-Comet '/api/v1/admin/set-user-profile' @{ TargetUser = $u; ProfileData = ($fresh | ConvertTo-Json -Depth 100 -Compress) }
                if ($res.Status -and [int]$res.Status -ne 200) { throw "STOPPED. Comet refused the limit change for ${u}: $($res.Message)" }
                $after = Invoke-Comet '/api/v1/admin/get-user-profile' @{ TargetUser = $u }
                $odd = @(Get-UnexpectedChanges @(Get-JsonDiff $before $after) $dec.DestId)
                $got = $after.Destinations.($dec.DestId)
                if (-not $got.StorageLimitEnabled -or [long]$got.StorageLimitBytes -ne $dec.TargetBytes) { throw "STOPPED. The limit for $u did not take: Comet now shows $($got.StorageLimitBytes) bytes." }
                if ($odd.Count) { throw "STOPPED. Changing the limit for $u also changed: " + (($odd | Select-Object -First 10) -join ', ') + '. Check that account in Comet before running this again.' }
                $profiles.$u = $after
                foreach ($k in @($dm.Map.Keys)) { if ($dm.Map[$k].User -eq $u) { $dm.Map[$k].Profile = $after } }
                Say "Plan: $who, customer ${custId}: changed and confirmed. $($dec.Message)"
            }
        }

        # -- billing: read-only check, one ticket on a mismatch
        if ($doneCustomers.ContainsKey($custId)) { continue }
        $doneCustomers[$custId] = $true
        try {
            $billed = @(); $pg = 1
            do {
                $sr = Invoke-Syncro 'Get' "/schedules?customer_id=$custId&page=$pg"
                foreach ($sch in @($sr.schedules)) {
                    if ($sch.paused) { continue }
                    $lines = @($sch.lines)
                    if ($lines.Count -eq 0) { $lines = @((Invoke-Syncro 'Get' "/schedules/$($sch.id)").schedule.lines) }
                    foreach ($ln in $lines) { if ($ln -and $ln.product_id) { $billed += [long]$ln.product_id } }
                }
                $pgs = if ($sr.meta -and $sr.meta.total_pages) { [int]$sr.meta.total_pages } else { 1 }
                $pg++
            } while ($pg -le $pgs -and $pg -le 20)
            $subject = Get-BillingVerdict $plan $cfg.Plans $billed
            if (-not $subject) { Say "Billing: customer ${custId}: matches the plan."; continue }
            $tk = @(); foreach ($tp in 1..3) { $tr = Invoke-Syncro 'Get' "/tickets?customer_id=$custId&page=$tp"; $tk += @($tr.tickets); if (-not $tr.meta -or $tp -ge [int]$tr.meta.total_pages) { break } }
            if (Test-OpenBillingTicket $tk $closed) { Say "Billing: customer ${custId}: $subject. A ticket is already open."; continue }
            if (-not $Write) { Say "Billing: customer ${custId}: would raise a ticket: $subject"; continue }
            $body = "Raised by the Backed Up link (comet-sync). The customer's 'Backed Up plan' field and their recurring invoice do not agree. Nothing has been changed on any invoice. Fix the plan field or the recurring invoice, then resolve this ticket."
            $new = @{ customer_id = $custId; subject = $subject; status = 'New'
                      comments_attributes = @(@{ subject = 'Billing check'; body = $body; hidden = $true; do_not_email = $true; tech = 'Backed Up link' }) }
            if ($cfg.TicketProblemType) { $new.problem_type = [string]$cfg.TicketProblemType }
            [void](Invoke-Syncro 'Post' '/tickets' $new)
            Say "Billing: customer ${custId}: ticket raised: $subject"
        } catch { Say "Billing: customer ${custId} could not be checked ($($_.Exception.Message)). No ticket raised." }
    }
}

# ---- 4. Work out each line, and write the ones that changed ----------------------------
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
    [void](Invoke-Syncro 'Put' "/customer_assets/$($a.id)" @{ name = $a.name; properties = @{ $field = $line } })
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
        [void](Invoke-Syncro 'Put' "/customer_assets/$($a.id)" @{ name = $a.name; properties = $restore })
        throw ("STOPPED. Writing '$field' on $pc cleared other fields (" + ($lost -join ', ') + '). They have been put back. Do not schedule this script; tell whoever maintains it.')
    }
    $written++
    Say "Written, ${pc}: $line"
}
Say ("Done. Written: $written. Unchanged: $same." + $(if (-not $Write) { " Would write: $would. Run again with -Write to make the changes." } else { '' }))
