# Backed script 08: "Tray status and help requests" (v2)
# Runs as SYSTEM every 15 minutes from the Backed - Home policy.
#
# 1. Turns the asset fields and health files into status.ini for the tray.
# 2. Turns requests from the tray into Syncro tickets (once each).
# 3. Keeps the tray program and its sign-in task in place.
#
# Syncro script variables this script expects (set them on the script in Syncro,
# never in this file): ApiKey (secret, the Syncro API key), AssetId, CustomerId.
# ASCII ONLY (PowerShell 5.1 reads UTF-8 without a BOM as ANSI).
# Status: UNTESTED on Windows. Parse-checked only. See ../TEST-CHECKLIST.md.

#region ===== EDIT HERE (John can change these in Syncro) =====================
# Shop phone number for "It's stopping me working". Blank = the tray says
# "ring the shop now" without a number. Fill in before launch.
$ShopPhone = ''

# "Before you ring" lines. Keep each one short. Lines 2 and 3 fill in automatically.
$BeforeRing = @(
    'Opening hours: Monday to Friday 9am to 5pm, Saturday 10am to 2pm, closed Sunday.',
    'Your membership: {Tier}. It covers {Allowance} PCs.',
    'To drop off a device: 170 New Road, Croxley Green, WD3 3HD. No appointment needed in opening hours.'
)

# Tips panel. Empty list hides the panel. Each tip shows on every member's tray within 15 minutes.
$Tips = @(
    'If someone rings out of the blue and asks for remote access, hang up. Then use "Is this a scam?".',
    'Restart your PC at least once a week. It keeps updates and speed sorted.'
)
# Technician PIN, stored as a salted PBKDF2 hash (never the PIN itself).
# This is the PLACEHOLDER for 0000. Replace it before the first member is invited:
# run tools/Set-BackedPin.ps1, then paste the one line it prints here.
$PinConfig = '{"algorithm":"PBKDF2-SHA256","iterations":200000,"salt":"QmFja2VkLVBJTi12Mi0xMw==","hash":"1rG54cPikzcYXWRKQS0OTst5cvwbvafoj75nG+81VUo=","placeholder":true}'
#endregion

#region ===== Fixed settings (do not change without a test) ====================
$Subdomain     = 'technicalmerritt'
$SyncroBase    = "https://$Subdomain.syncromsp.com/api/v1"
$SyncroHome    = "https://$Subdomain.syncromsp.com/"
$Root          = 'C:\ProgramData\TechnicalMerritt\Backed'
$RequestDir    = Join-Path $Root 'requests'
$ProcessedDir  = Join-Path $Root 'processed'        # SYSTEM and Admins only
$HistoryFile   = Join-Path $Root 'history.json'
$StatusFile    = Join-Path $Root 'status.ini'
$PinFile       = Join-Path $Root 'pin.json'
$TrayFile      = Join-Path $Root 'BackedTray.ps1'
$TrayFileName  = 'BackedTray.ps1'                    # uploaded to Syncro as a required file
# Where Syncro puts that required file on this PC. Copy the path the current
# script 08 uses for BackedTray.exe. The script stops if it is still this placeholder.
$TraySourceDir = 'SET-ME-TO-THE-REQUIRED-FILE-FOLDER'
$BackedPolicyId = 235956                             # policy "Backed - Home"
$OldExe        = Join-Path $Root 'BackedTray.exe'
$TaskName      = 'Backed tray (per user)'
$Utf8NoBom     = New-Object System.Text.UTF8Encoding $false
$AllowedKinds  = @('help', 'scam', 'device', 'backup-add', 'run-script')
$AllowedScripts = @('01','02','03','04','05','06','07','08','09','10','11','12')
$ErrorActionPreference = 'Stop'
#endregion

#region Helpers
function Clean-Line { param([string]$s, [int]$max = 300)
    if ($null -eq $s) { return '' }
    $sb = New-Object System.Text.StringBuilder
    foreach ($ch in ([string]$s).ToCharArray()) { $c = [int]$ch; if ($c -ge 32 -and $c -le 126) { [void]$sb.Append($ch) } else { [void]$sb.Append(' ') } }
    $r = ($sb.ToString() -replace '\s+', ' ').Trim()
    if ($r.Length -gt $max) { $r = $r.Substring(0, $max) }
    return $r
}

function Ensure-Folder { param([string]$p) if (-not (Test-Path -LiteralPath $p)) { New-Item -ItemType Directory -Path $p -Force | Out-Null } }

# Syncro call. Never logs the URL (it carries the key) or the body.
function Invoke-Syncro {
    param([string]$Method, [string]$Path, $Body = $null)
    $sep = if ($Path.Contains('?')) { '&' } else { '?' }
    $uri = "$SyncroBase$Path${sep}api_key=$ApiKey"
    $p = @{ Uri = $uri; Method = $Method; UseBasicParsing = $true }
    if ($null -ne $Body) { $p.Body = ($Body | ConvertTo-Json -Depth 5); $p.ContentType = 'application/json' }
    try { return Invoke-RestMethod @p }
    catch { throw "Syncro $Method $Path failed (no details logged)." }
}

function Get-Field {
    # Looks a custom field up by name on a Syncro record. Confirm the path on the test asset:
    # this reads record.properties (name -> value). See SCRIPT-CHANGES.md.
    param($Record, [string]$Name)
    if (-not $Record) { return '' }
    $props = $Record.properties
    if (-not $props) { return '' }
    $hit = $props.PSObject.Properties | Where-Object { $_.Name -eq $Name } | Select-Object -First 1
    if ($hit -and $null -ne $hit.Value) { return Clean-Line ([string]$hit.Value) 300 }
    return ''
}

function Read-Json { param([string]$p) if (Test-Path -LiteralPath $p) { try { return ([IO.File]::ReadAllText($p, [Text.Encoding]::UTF8) | ConvertFrom-Json) } catch { return $null } } return $null }
#endregion

#region Level rules (same bands as TM Toolset battery-grade.js; other rules are defaults)
function Get-DaysAgo { param([string]$text)
    if ($text -match '(\d+)\s*day') { return [int]$matches[1] }
    if ($text -match 'today|just now') { return 0 }
    return $null
}

function Get-ScamRow {
    param([string]$v)
    if (-not $v -or $v -match '^(none|no remote)') { return @{ Level = 'ok'; Text = 'No remote-control tools found'; Detail = '' } }
    return @{ Level = 'critical'; Text = 'Remote-control tools may be installed'; Detail = (Clean-Line $v 200) }
}

function Get-BackupRow {
    # The server job (server/comet-sync.ps1) writes e.g. "Last backup 12 Dec 2026, 03:10. 42 GB stored of 250 GB."
    param([string]$v)
    if ($v -match 'not being backed|not backed|no backup|none') { return @{ Level = 'warning'; Text = 'Your folders are not backed up yet'; Detail = (Clean-Line $v 200) } }
    if ($v -match 'Last backup (\d{1,2} \w{3} \d{4})') {
        $when = [datetime]::ParseExact($matches[1], 'd MMM yyyy', [Globalization.CultureInfo]::InvariantCulture)
        $days = [int]((Get-Date).Date - $when.Date).TotalDays
        if ($days -le 2) { return @{ Level = 'ok'; Text = 'Backed up, last backup '+ $(if ($days -eq 0) { 'today' } else { "$days days ago" }); Detail = (Clean-Line $v 200) } }
        return @{ Level = 'warning'; Text = "Last backup was $days days ago"; Detail = (Clean-Line $v 200) }
    }
    if ($v -match 'backed up') { return @{ Level = 'ok'; Text = (Clean-Line $v 200); Detail = '' } }
    if (-not $v) { return @{ Level = 'warning'; Text = 'Backup status is not known yet'; Detail = '' } }
    return @{ Level = 'info'; Text = (Clean-Line $v 200); Detail = '' }
}

function Get-UpdatesRow {
    param([string]$v)
    $d = Get-DaysAgo $v
    $txt = if ($null -eq $d) { 'Update status is not known yet' } else { "Up to date (last installed $d days ago)" }
    if ($null -eq $d) { return @{ Level = 'warning'; Text = $txt; Detail = (Clean-Line $v 200) } }
    if ($d -le 30) { return @{ Level = 'ok'; Text = $txt; Detail = '' } }
    if ($d -le 60) { return @{ Level = 'warning'; Text = "Updates are $d days old"; Detail = 'Restart and check Windows Update.' } }
    return @{ Level = 'critical'; Text = "Updates are $d days old"; Detail = 'Ask John to fix this.' }
}

function Get-WindowsRow {
    param([string]$v)
    if ($v -match 'not supported|unsupported|cannot') { return @{ Level = 'critical'; Text = (Clean-Line $v 200); Detail = 'Ask John about an upgrade.' } }
    if ($v -match 'windows 10') { return @{ Level = 'warning'; Text = (Clean-Line $v 200); Detail = '' } }
    if ($v -match 'windows 11|still supported') { return @{ Level = 'ok'; Text = (Clean-Line $v 200); Detail = '' } }
    return @{ Level = 'info'; Text = (Clean-Line $v 200); Detail = '' }
}

function Get-DriveRow {
    param([string]$v)
    if ($v -match 'healthy|good|ok') { return @{ Level = 'ok'; Text = 'Healthy'; Detail = '' } }
    if ($v -match 'fail|bad|replace|critical') { return @{ Level = 'critical'; Text = 'The drive is showing signs of failing'; Detail = (Clean-Line $v 200) } }
    if ($v -match 'warn|caution|check') { return @{ Level = 'warning'; Text = 'The drive needs a look'; Detail = (Clean-Line $v 200) } }
    return @{ Level = 'info'; Text = (Clean-Line $v 200); Detail = '' }
}

function Get-EncryptionRow {
    param([string]$v)
    if ($v -match '^on|encrypted$|^encrypted|turned on') { return @{ Level = 'ok'; Text = 'Encrypted'; Detail = '' } }
    return @{ Level = 'ok'; Text = 'Not encrypted (normal for many home PCs)'; Detail = '' }
}

function Get-BatteryRow {
    param([string]$v)
    # Field holds the health percentage (what the battery still holds), e.g. "97%".
    if ($v -match '(\d+(\.\d+)?)') {
        $health = [double]$matches[1]; $wear = 100 - $health
        if ($wear -lt 25) { return @{ Level = 'ok'; Text = "$([int][Math]::Round($health))% of original capacity"; Detail = '' } }
        if ($wear -lt 40) { return @{ Level = 'warning'; Text = 'Worn: worth offering a replacement'; Detail = "$([int][Math]::Round($health))% of original capacity" } }
        return @{ Level = 'warning'; Text = 'Replace soon'; Detail = "$([int][Math]::Round($health))% of original capacity" }
    }
    return @{ Level = 'info'; Text = 'Battery health could not be read'; Detail = (Clean-Line $v 200) }
}

function Get-RestartRow {
    param($r)
    $d = $null
    if ($r -and $null -ne $r.daysSinceRestart) { $d = [int]$r.daysSinceRestart }
    if ($null -eq $d) { return @{ Level = 'info'; Text = 'Restart status is not known yet'; Detail = '' } }
    $txt = if ($d -le 1) { 'Last proper restart 1 day ago' } else { "Last proper restart $d days ago" }
    if ($d -le 7) { return @{ Level = 'ok'; Text = $txt; Detail = '' } }
    if ($d -le 14) { return @{ Level = 'warning'; Text = $txt; Detail = 'Please restart this PC when you can.' } }
    return @{ Level = 'critical'; Text = $txt; Detail = 'Restart this PC today, then ring the shop if it is slow.' }
}
#endregion

#region Step 1: status.ini
function Build-StatusIni {
    param($Asset, $Customer, $Restart, [int]$CoveredCount)
    $L = New-Object System.Collections.Generic.List[string]
    $L.Add('; Written by Backed script 08. Read by BackedTray.ps1. Do not edit by hand.')

    $tier   = Get-Field $Customer 'Backed'
    $since  = Get-Field $Customer 'Backed since'
    $renew  = Get-Field $Customer 'Backed renewal'
    $cov    = Get-Field $Customer 'Devices covered'
    $name   = Clean-Line ([string]$Customer.business_then_name) 80
    if (-not $name) { $name = Clean-Line ([string]$Customer.fullname) 80 }
    $headline = Get-Field $Asset 'Health snapshot'

    $L.Add('[Summary]')
    if ($headline) { $L.Add("Headline=$headline") }
    $L.Add("Member=$name")
    $L.Add("Tier=$(if ($tier) { "Backed $tier" } else { 'Backed membership' })")
    $L.Add("LastChecked=$((Get-Date).ToString('dd MMM yyyy, HH:mm'))")
    $L.Add("Message=$(Get-Field $Asset 'Backed message')")

    $L.Add('[Device]')
    $L.Add("AssetUrl=$SyncroHome" + 'assets/' + $AssetId)

    $L.Add('[Shop]')
    $L.Add("Phone=$(Clean-Line $ShopPhone 40)")

    # "Devices covered" (customer field) is the allowance for the tier: 4, 8 or 15.
    # "Covered" is how many of this customer's assets sit on the Backed - Home policy.
    $allowance = if ($cov -match '^\d+$') { $cov } else { '' }
    $L.Add('[Membership]')
    $L.Add("Since=$since")
    $L.Add("Renewal=$renew")
    $L.Add("Covered=$CoveredCount")
    $L.Add("Allowance=$allowance")
    $L.Add('')

    $L.Add('[BeforeRing]')
    $i = 0
    foreach ($line in $BeforeRing) {
        $i++
        $text = $line.Replace('{Tier}', $(if ($tier) { $tier } else { 'your membership' })).Replace('{Allowance}', [string]$allowance)
        $L.Add("Line$i=$(Clean-Line $text 200)")
    }
    $L.Add('')

    $L.Add('[Tips]')
    $i = 0
    foreach ($t in $Tips) { $i++; $L.Add("Tip$i=$(Clean-Line $t 200)") }
    $L.Add('')

    $rows = [ordered]@{
        scam       = Get-ScamRow     (Get-Field $Asset 'Remote tools found')
        backup     = Get-BackupRow   (Get-Field $Asset 'Backup status')
        updates    = Get-UpdatesRow  (Get-Field $Asset 'Last update installed')
        windows    = Get-WindowsRow  (Get-Field $Asset 'Win11 ready')
        drive      = Get-DriveRow    (Get-Field $Asset 'Drive health')
        encryption = Get-EncryptionRow (Get-Field $Asset 'BitLocker status')
        battery    = Get-BatteryRow  (Get-Field $Asset 'Battery health')
        restart    = Get-RestartRow  $Restart
    }
    $L.Add('[Rows]')
    $L.Add('Order=' + ($rows.Keys -join ','))
    $L.Add('')
    foreach ($k in $rows.Keys) {
        $r = $rows[$k]
        $title = @{ scam = 'Scam check'; backup = 'Backups'; updates = 'Security updates'; windows = 'Windows'; drive = 'Hard drive'; encryption = 'Encryption'; battery = 'Battery'; restart = 'Restart' }[$k]
        $L.Add("[Row.$k]")
        $L.Add("Title=$title")
        $L.Add("Level=$($r.Level)")
        $L.Add("Text=$(Clean-Line $r.Text 200)")
        $L.Add("Detail=$(Clean-Line $r.Detail 200)")
        $L.Add('')
    }
    return ($L -join "`r`n")
}
#endregion

#region Step 2: requests to tickets
function Get-Subject {
    param($req)
    $prefix = switch ($req.urgency) {
        'later'    { '[Can wait]' }
        'today'    { '[Today please]' }
        'stopping' { "[Stopping work]" }
        default    { '' }
    }
    switch ($req.kind) {
        'scam'       { return "[Scam check] $($req.subject)" }
        'device'     { return '[Add a device] Member asked to add a device' }
        'backup-add' { return '[Add Backed Up] Member asked to add Backed Up' }
        'run-script' { return "[Run script $($req.script)] Requested from the tray" }
        default      { return ("$prefix $($req.subject)").Trim() }
    }
}

function Get-Priority {
    param($req)
    switch ($req.kind) {
        'scam'       { return 'High' }
        'run-script' { return 'Normal' }
        default      {
            switch ($req.urgency) { 'stopping' { return 'High' } 'today' { return 'Normal' } default { return 'Low' } }
        }
    }
}

function Get-Stage {
    # Plain words for "My requests". Syncro status -> what the member sees.
    param([string]$status)
    switch -Regex ($status) {
        '^(Resolved|Invoiced|Service|Hidden)' { return 'Finished' }
        '^(In Progress|Customer Reply|Returned Repair)$' { return 'John is working on it' }
        '^(Waiting on Customer|We need to hear from you)$' { return 'John needs to hear from you' }
        default { return 'Waiting for John' }
    }
}

function Process-Requests {
    param([string]$AssetId, [string]$CustomerId)
    Ensure-Folder $RequestDir
    Ensure-Folder $ProcessedDir
    $mapFile = Join-Path $ProcessedDir 'ticket-map.json'
    $map = @{}
    $old = Read-Json $mapFile
    if ($old) { foreach ($p in $old.PSObject.Properties) { $map[$p.Name] = $p.Value } }
    $history = @(); $oldHistory = Read-Json $HistoryFile
    if ($oldHistory) { $history = @($oldHistory) }

    foreach ($file in Get-ChildItem -LiteralPath $RequestDir -Filter '*.json' -File -ErrorAction SilentlyContinue) {
        $req = Read-Json $file.FullName
        if (-not $req -or -not $req.id -or $req.id -notmatch '^[0-9a-fA-F-]{36}$') {
            Move-Item -LiteralPath $file.FullName -Destination (Join-Path $ProcessedDir ("bad-" + $file.Name)) -Force
            continue
        }
        if ($AllowedKinds -notcontains $req.kind) { Move-Item -LiteralPath $file.FullName -Destination (Join-Path $ProcessedDir ("bad-" + $file.Name)) -Force; continue }
        if ($req.kind -eq 'run-script' -and $AllowedScripts -notcontains [string]$req.script) { Move-Item -LiteralPath $file.FullName -Destination (Join-Path $ProcessedDir ("bad-" + $file.Name)) -Force; continue }

        # Never two tickets for one request: a ticket already made is reused.
        if (-not $map.ContainsKey($req.id)) {
            try {
                $subject = Get-Subject $req
                $ticket = Invoke-Syncro -Method Post -Path '/tickets' -Body @{
                    customer_id = [int]$CustomerId
                    asset_id    = [int]$AssetId
                    subject     = (Clean-Line $subject 200)
                    priority    = (Get-Priority $req)
                }
                $ticketId = $ticket.ticket.id
                $map[$req.id] = $ticketId
                $map | ConvertTo-Json | Set-Content -LiteralPath $mapFile -Encoding UTF8
                if ($req.message) {
                    Invoke-Syncro -Method Post -Path "/tickets/$ticketId/comments" -Body @{ body = (Clean-Line $req.message 2000); hidden = $false; do_not_email = $true } | Out-Null
                }
            } catch {
                # Leave the file in place; the next run tries again.
                continue
            }
        }
        $history = @([pscustomobject]@{
            created = ([datetime]$req.created).ToString('dd MMM yyyy, HH:mm')
            subject = (Clean-Line (Get-Subject $req) 120)
            stage   = 'Waiting for John'
            ticket  = $map[$req.id]
        }) + $history
        Move-Item -LiteralPath $file.FullName -Destination (Join-Path $ProcessedDir $file.Name) -Force
    }

    # Refresh stages for open requests, then keep the newest 10 for the tray.
    foreach ($h in $history) {
        if ($h.stage -eq 'Finished' -or -not $h.ticket) { continue }
        try { $t = Invoke-Syncro -Method Get -Path "/tickets/$($h.ticket)"; $h.stage = Get-Stage ([string]$t.ticket.status) } catch { }
    }
    $trim = @($history | Select-Object -First 10 | ForEach-Object { [pscustomobject]@{ created = $_.created; subject = $_.subject; stage = $_.stage } })
    [IO.File]::WriteAllText($HistoryFile, (ConvertTo-Json -InputObject $trim -Depth 3), $Utf8NoBom)
}
#endregion

#region Step 3: tray program, sign-in task, PIN file, folder rights
function Set-Rights {
    Ensure-Folder $Root
    # Members can read everything here and write only to requests\.
    & icacls.exe $Root /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-32-545:(OI)(CI)RX' | Out-Null
    Ensure-Folder $RequestDir
    & icacls.exe $RequestDir /grant '*S-1-5-32-545:(OI)(CI)M' | Out-Null
    Ensure-Folder $ProcessedDir
    & icacls.exe $ProcessedDir /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' | Out-Null
}

function Install-Tray {
    # The tray program is a required file on this asset, like BackedTray.exe was.
    if ($TraySourceDir -like 'SET-ME*') { throw 'Script 08 needs TraySourceDir set to the required-file folder.' }
    $source = Join-Path $TraySourceDir $TrayFileName
    if (-not (Test-Path -LiteralPath $source)) { throw 'BackedTray.ps1 is not in the required-file folder. Check the required file in Syncro.' }
    $new = [IO.File]::ReadAllText($source, [Text.Encoding]::UTF8)
    $old = if (Test-Path -LiteralPath $TrayFile) { [IO.File]::ReadAllText($TrayFile, [Text.Encoding]::UTF8) } else { '' }
    if ($new -ne $old) { [IO.File]::WriteAllText($TrayFile, $new, $Utf8NoBom) }

    # Per-user task at sign-in, hidden, Windows PowerShell 5.1 in STA mode, no admin rights.
    $action    = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -ExecutionPolicy Bypass -Sta -WindowStyle Hidden -File `"$TrayFile`""
    $trigger   = New-ScheduledTaskTrigger -AtLogOn
    $principal = New-ScheduledTaskPrincipal -GroupId 'S-1-5-32-545' -RunLevel Limited
    $settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Hours 0)
    Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force | Out-Null
}

function Remove-OldExe {
    # Only once the new tray is running for someone.
    $running = Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -like '*BackedTray.ps1*' }
    if ($running -and (Test-Path -LiteralPath $OldExe)) { Remove-Item -LiteralPath $OldExe -Force -ErrorAction SilentlyContinue }
}

function Write-Pin {
    # Copies the PIN hash from this script into pin.json on the PC, so every PC
    # matches. Members can read the file but cannot change it (see Set-Rights).
    $new = $PinConfig
    $old = if (Test-Path -LiteralPath $PinFile) { [IO.File]::ReadAllText($PinFile, [Text.Encoding]::UTF8) } else { '' }
    if ($new -ne $old) { [IO.File]::WriteAllText($PinFile, $new, $Utf8NoBom) }
}
#endregion

#region Main
try {
    Set-Rights
    Write-Pin
    Install-Tray

    $asset    = Invoke-Syncro -Method Get -Path "/customer_assets/$AssetId"
    $asset    = if ($asset.asset) { $asset.asset } else { $asset }
    $customer = (Invoke-Syncro -Method Get -Path "/customers/$CustomerId")
    $customer = if ($customer.customer) { $customer.customer } else { $customer }

    # Count this customer's assets that sit on the Backed - Home policy.
    $assets = Invoke-Syncro -Method Get -Path "/customer_assets?customer_id=$CustomerId"
    $list = if ($assets.assets) { @($assets.assets) } else { @($assets) }
    $covered = @($list | Where-Object { [int]$_.policy_id -eq $BackedPolicyId }).Count

    $restart = Read-Json (Join-Path $Root 'health\restart.json')
    $weekly  = Read-Json (Join-Path $Root 'health\weekly.json')   # read for Phase 2; not shown yet

    $ini = Build-StatusIni -Asset $asset -Customer $customer -Restart $restart -CoveredCount $covered
    [IO.File]::WriteAllText($StatusFile, $ini, $Utf8NoBom)

    Process-Requests -AssetId $AssetId -CustomerId $CustomerId
    Remove-OldExe
    Write-Output '{"ok":true,"step":"script 08 finished"}'
} catch {
    Write-Output ('{"ok":false,"error":"' + (Clean-Line $_.Exception.Message 200).Replace('"', "'") + '"}')
    exit 1
}
#endregion
