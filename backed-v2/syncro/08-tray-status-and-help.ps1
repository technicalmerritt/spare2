<#
.SYNOPSIS
  Backed - Tray status and help requests (v2).

  Based on the live script. The status.ini format, request-file handling, the 15 existing
  script variables and the Syncro module calls are unchanged. Additions are marked "v2".

  1. Installs / starts the Backed tray (BackedTray.ps1, a PowerShell tray) for every user who
     signs in (a scheduled task that runs in each user's session).
  2. Writes C:\ProgramData\TechnicalMerritt\Backed\status.ini for the tray, in plain English,
     from the asset and customer custom fields the other Backed scripts fill in.
  3. Picks up "Get help" and "Is this a scam?" requests the member sent from the tray, creates a
     Syncro ticket for each (details as the first comment), uploads the screenshot to the
     computer's record, and keeps a short history the tray shows under "My requests".

.SYNCRO SETUP
  Run as:   System
  Schedule: Every 15 minutes
  Required file: BackedTray.ps1 -> C:\ProgramData\TechnicalMerritt\Backed\BackedTray.ps1
  Script variables (all type "platform"):
    RemoteTools    asset_custom_field_remote_tools_found
    Backup         asset_custom_field_backup_status
    Battery        asset_custom_field_battery_health
    Win11          asset_custom_field_win11_ready
    LastUpdate     asset_custom_field_last_update_installed
    DriveHealth    asset_custom_field_drive_health
    BitLocker      asset_custom_field_bitlocker_status
    Snapshot       asset_custom_field_health_snapshot
    Message        asset_custom_field_backed_message
    Tier           customer_custom_field_backed
    Since          customer_custom_field_backed_since
    Renewal        customer_custom_field_backed_renewal
    Devices        customer_custom_field_devices_covered
    MemberName     customer_business_name_or_customer_full_name
    PortalLink     customer_custom_field_portal_link
  v2 optional: set $WriteTrayStatusToAsset to $true once the asset field "Tray status" exists
  (see README). Nothing else needs a new variable.
  Also reads health\restart.json (script 11) and health\weekly.json (script 12) on this
  computer, and passes script 11's restart reminder to the tray ([nudge]).
#>

Import-Module $env:SyncroModule -WarningAction SilentlyContinue

# ---- Shop details shown in the tray --------------------------------------------------
$ShopPhone    = '01923 549008'
$ShopWhatsApp = ''                       # e.g. '07700 900123' - leave blank to hide the menu item
$ShopEmail    = 'help@technicalmerritt.com'
$BookingUrl   = ''                       # e.g. 'https://technicalmerritt.com/book' - blank hides it
$Website      = 'https://technicalmerritt.com'
$IssueType    = 'Backed'                 # ticket issue type for tray requests
$WriteTrayStatusToAsset = $false         # v2: $true writes the overall result to the asset field "Tray status"

# ---- v2 settings (John can edit) -----------------------------------------------------
# "Before you ring" lines. {Tier} and {Devices} are filled in from the customer record.
$BeforeRing = @(
    'Opening hours: Monday to Friday 9am to 5pm, Saturday 10am to 2pm, closed Sunday.',
    'Your membership: {Tier}. It covers {Devices} PCs.',
    'To drop off a device: 170 New Road, Croxley Green, WD3 3HD. No appointment needed in opening hours.'
)
# Tips panel. An empty list hides it.
$Tips = @(
    'If someone rings out of the blue and asks for remote access, hang up. Then use "Is this a scam?".',
    'Restart your PC at least once a week. It keeps updates and speed sorted.'
)
# Technician PIN as a salted PBKDF2 hash (never the PIN itself). PLACEHOLDER for 0000.
# Before the first member is invited, run tools\Set-BackedPin.ps1 and paste its one line here.
$PinConfig = '{"algorithm":"PBKDF2-SHA256","iterations":200000,"salt":"QmFja2VkLVBJTi12Mi0xMw==","hash":"1rG54cPikzcYXWRKQS0OTst5cvwbvafoj75nG+81VUo=","placeholder":true}'

$DataDir     = 'C:\ProgramData\TechnicalMerritt\Backed'
$RequestDir  = Join-Path $DataDir 'requests'
$SentDir     = Join-Path $RequestDir 'sent'
$StatusFile  = Join-Path $DataDir 'status.ini'
$HistoryFile = Join-Path $DataDir 'history.txt'
$PinFile     = Join-Path $DataDir 'pin.json'
$TrayScript  = Join-Path $DataDir 'BackedTray.ps1'       # v2: required file, delivered like the old exe
$InstallDir  = Join-Path $env:ProgramFiles 'Technical Merritt\Backed'
$OldExe      = Join-Path $InstallDir 'BackedTray.exe'    # v1 tray, removed once v2 is running
$PsExe       = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$TrayArgs    = "-NoProfile -ExecutionPolicy Bypass -Sta -WindowStyle Hidden -File `"$TrayScript`""
$TaskName    = 'Backed by Technical Merritt - tray'

foreach ($d in @($DataDir, $RequestDir, $SentDir, $InstallDir)) {
    if (-not (Test-Path $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
}
# v2: members can read this folder but not change the status, the PIN or the tray script
& icacls.exe $DataDir /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-32-545:(OI)(CI)RX' /C /Q 2>$null | Out-Null
# Signed-in users may drop requests in, but not change anything else
& icacls.exe $RequestDir /grant '*S-1-5-32-545:(OI)(CI)(M)' /T /C /Q 2>$null | Out-Null
& icacls.exe $SentDir /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' /C /Q 2>$null | Out-Null
# v2: the recursive grant above also reached sent\, so take Users back out of it
& icacls.exe $SentDir /remove:g '*S-1-5-32-545' /C /Q 2>$null | Out-Null

function Clean([string]$s) {
    if (-not $s) { return '' }
    $s = $s -replace '\{\{.*?\}\}', ''         # unfilled platform variable
    return (($s -replace '[\r\n|]+', ' ').Trim())
}

# ---- v2: technician PIN file --------------------------------------------------------
if ($PinConfig -and (-not (Test-Path $PinFile) -or [IO.File]::ReadAllText($PinFile) -ne $PinConfig)) {
    [IO.File]::WriteAllText($PinFile, $PinConfig, (New-Object System.Text.UTF8Encoding($false)))
    & icacls.exe $PinFile /inheritance:r /grant:r '*S-1-5-18:F' '*S-1-5-32-544:F' '*S-1-5-32-545:R' /C /Q 2>$null | Out-Null
}

# ---- 1. Install / start the tray app -------------------------------------------------
# The required file lands in $DataDir, so nothing is copied.
$trayRunning = @(Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -like '*BackedTray.ps1*' })

if (Test-Path $TrayScript) {
    # Scheduled task: one per user at sign-in, hidden, Windows PowerShell 5.1 in STA mode
    $task = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    $current = if ($task) { ($task.Actions | ForEach-Object { "$($_.Execute) $($_.Arguments)" }) -join ' ' } else { '' }
    if ($task -and $current -ne ($PsExe + ' ' + $TrayArgs)) { Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false; $task = $null }
    if (-not $task) {
        $action    = New-ScheduledTaskAction -Execute $PsExe -Argument $TrayArgs
        $trigger   = New-ScheduledTaskTrigger -AtLogOn
        $principal = New-ScheduledTaskPrincipal -GroupId 'S-1-5-32-545' -RunLevel Limited   # BUILTIN\Users
        $settings  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
                        -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew
        Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger `
            -Principal $principal -Settings $settings -Description 'Shows the Backed by Technical Merritt icon by the clock' | Out-Null
    }
    # Start it for anyone already signed in (single-instance per user, so this is safe)
    if ($trayRunning.Count -eq 0) { try { Start-ScheduledTask -TaskName $TaskName } catch { } }

    # Start menu shortcut: "Get help from Technical Merritt" opens the help form
    $lnk = Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs\Get help from Technical Merritt.lnk'
    $ws = New-Object -ComObject WScript.Shell
    $existing = if (Test-Path $lnk) { $ws.CreateShortcut($lnk) } else { $null }
    if (-not $existing -or $existing.TargetPath -ne $PsExe) {
        if (Test-Path $lnk) { Remove-Item $lnk -Force }
        $sc = $ws.CreateShortcut($lnk)
        $sc.TargetPath  = $PsExe
        $sc.Arguments   = "$TrayArgs -Help"
        $sc.Description = 'Send a help request to Technical Merritt'
        $sc.Save()
    }

    # v2: retire the old exe only once the new tray is running for someone
    if ($trayRunning.Count -gt 0 -and (Test-Path $OldExe)) {
        Get-Process BackedTray -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        Start-Sleep -Seconds 1
        Remove-Item $OldExe -Force -ErrorAction SilentlyContinue
        Log-Activity -Message "Backed tray upgraded to the PowerShell version" -EventName 'Backed tray'
    }
}

# ---- 2. Help requests from the tray -> Syncro tickets --------------------------------
$requests = @(Get-ChildItem -Path $RequestDir -Filter '*.txt' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime)
foreach ($r in $requests) {
    $body = Get-Content -Path $r.FullName -Raw -Encoding UTF8
    if (-not $body) { continue }
    $isScam   = $r.Name -like 'scam-*'
    $isUrgent = $body -match '(?m)^Urgent: yes'

    # The member's own words are everything after the '---' line
    $desc = ($body -split "(?m)^---\s*$", 2)[-1].Trim()
    $summary = (($desc -split "`r?`n")[0]).Trim()
    if ($summary.Length -gt 60) { $summary = $summary.Substring(0, 57) + '...' }
    if (-not $summary) { $summary = 'Help request' }

    $who = Clean $MemberName
    $subject = if ($isScam)   { "Backed: possible scam - ring $who now" }
               elseif ($isUrgent) { "Backed URGENT: $summary" }
               else               { "Backed help: $summary" }

    $png = [IO.Path]::ChangeExtension($r.FullName, '.png')
    $hasShot = Test-Path $png
    $comment = $body
    if ($hasShot) { $comment += "`n`n(Screenshot attached to this computer's record in Syncro: Attachments.)" }

    $ticketNumber = ''
    try {
        $t = Create-Syncro-Ticket -Subject $subject -IssueType $IssueType -Status 'New'
        $ticketId = $t.ticket.id
        $ticketNumber = [string]$t.ticket.number
        if ($ticketId) {
            Create-Syncro-Ticket-Comment -TicketIdOrNumber $ticketId -Subject 'Initial Issue' -Body $comment -Hidden 'false' -DoNotEmail 'true' | Out-Null
        }
    } catch {
        $ticketNumber = ''
    }
    if (-not $ticketNumber) {
        # Fallback so nothing is ever lost: an alert you'll still see
        $cat = if ($isScam) { 'backed_scam_report' } else { 'backed_help_request' }
        Rmm-Alert -Category $cat -Body "$subject (ticket could not be created)`n`n$body"
    }

    if ($hasShot) {
        try { Upload-File -FilePath $png } catch { }
        Move-Item $png $SentDir -Force -ErrorAction SilentlyContinue
    }
    Move-Item $r.FullName $SentDir -Force -ErrorAction SilentlyContinue

    # History line for the tray's "My requests": when|kind|ticket|summary
    $kind = if ($isScam) { 'scam' } else { 'help' }
    $line = '{0}|{1}|{2}|{3}' -f $r.LastWriteTime.ToString('d MMM yyyy HH:mm'), $kind, $ticketNumber, ($summary -replace '\|', '/')
    Add-Content -Path $HistoryFile -Value $line -Encoding UTF8
}
if ((Test-Path $HistoryFile) -and @(Get-Content $HistoryFile).Count -gt 50) {
    $keep = Get-Content $HistoryFile -Encoding UTF8 | Select-Object -Last 50
    Set-Content -Path $HistoryFile -Value $keep -Encoding UTF8
}

# ---- 3. Build the member-friendly status ---------------------------------------------
$checks = New-Object System.Collections.Generic.List[string]
function Add-Check([string]$state, [string]$title, [string]$detail) {
    $checks.Add(('{0}|{1}|{2}' -f $state, $title, (Clean $detail)))
}

# Scam check
$rt = Clean $RemoteTools
if ($rt -and $rt -notmatch '^None') { Add-Check 'alert' 'Scam check' 'Remote-control software found. John will be in touch.' }
elseif ($rt)                         { Add-Check 'ok'    'Scam check' 'No remote-control tools found' }

# Backups
$bk = Clean $Backup
if ($bk) {
    $bkShort = ($bk -replace '\s*\(\d{2} \w{3} \d{4}\)$', '')
    if ($bk -match 'no backup found|No user profiles') { Add-Check 'alert' 'Backups' 'No backup found. Ask John about setting one up.' }
    elseif ($bk -match 'not (being )?backed up|signed in, but') { Add-Check 'warn' 'Backups' 'OneDrive is signed in, but your folders aren''t being backed up yet.' }
    else                                               { Add-Check 'ok'    'Backups' $bkShort }
}

# Windows updates
$lu = Clean $LastUpdate
if ($lu -match '(\d+) days? ago') {
    $days = [int]$Matches[1]
    if ($days -gt 45) { Add-Check 'warn' 'Security updates' "Last update was $days days ago. John is looking into it." }
    else              { Add-Check 'ok'   'Security updates' ("Up to date (last installed {0} day{1} ago)" -f $days, $(if ($days -eq 1) { '' } else { 's' })) }
}

# Windows 10 / 11
$w11 = Clean $Win11
if ($w11 -match 'Already on Windows 11') { Add-Check 'ok' 'Windows' 'Windows 11, still supported' }
elseif ($w11)                            { Add-Check 'warn' 'Windows' 'Windows 10 is no longer supported. Have a chat with John about upgrading.' }

# Drive
$dh = Clean $DriveHealth
if ($dh) {
    if ($dh -match 'Warning|Unhealthy|Unknown') { Add-Check 'alert' 'Hard drive' 'Showing signs of wear. Your files are being checked.' }
    else                                         { Add-Check 'ok'    'Hard drive' 'Healthy' }
}

# Encryption / BitLocker
$bl = Clean $BitLocker
if ($bl) {
    if ($bl -match 'NO KEY')            { Add-Check 'alert' 'Encryption' 'Encrypted, but John doesn''t hold a recovery key yet. He''s on it.' }
    elseif ($bl -match 'protection OFF') { Add-Check 'warn'  'Encryption' 'Partly set up. John will finish this with you.' }
    elseif ($bl -match 'key held')       { Add-Check 'ok'    'Encryption' 'On, and John holds your recovery key' }
    elseif ($bl -match 'not encrypted|No BitLocker') { Add-Check 'ok' 'Encryption' 'Not encrypted (normal for many home PCs)' }
}

# Battery
$bt = Clean $Battery
if ($bt -match '^(\d+)%') {
    $pct = [int]$Matches[1]
    if ($pct -lt 60) { Add-Check 'warn' 'Battery' "Down to $pct% of its original capacity. A new battery would help." }
    else             { Add-Check 'ok'   'Battery' "$pct% of original capacity" }
}

# ---- Checks from scripts 11 (restart) and 12 (weekly), read from this computer -------
$HealthDir = Join-Path $DataDir 'health'
function Read-Health($name) {
    $f = Join-Path $HealthDir $name
    if (Test-Path $f) { try { return (Get-Content $f -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { } }
    return $null
}
$rs = Read-Health 'restart.json'
if ($rs -and $null -ne $rs.days) {
    # live figure, so it resets as soon as they restart (script 11 only runs daily)
    $bootNow = (Get-CimInstance Win32_OperatingSystem).LastBootUpTime
    $d = [int][Math]::Floor(((Get-Date) - $bootNow).TotalDays)
    $dw = if ($d -eq 1) { 'day' } else { 'days' }
    if ($d -ge 14)    { Add-Check 'warn' 'Restart' "$d $dw since a proper restart. Click to restart." }
    elseif ($d -ge 7) { Add-Check 'ok'   'Restart' "Last proper restart $d $dw ago. A restart soon would help." }
    else              { Add-Check 'ok'   'Restart' $(if ($d -eq 0) { 'Restarted today' } else { "Last proper restart $d $dw ago" }) }
}
$wk = Read-Health 'weekly.json'
if ($wk) {
    if ($wk.drive -and $null -ne $wk.drive.wearPct) {
        if ($wk.drive.wearPct -ge 80) { Add-Check 'alert' 'Drive life' "$($wk.drive.wearPct)% of the drive's working life used. John will be in touch about a replacement." }
        elseif ($wk.drive.wearPct -ge 60) { Add-Check 'warn' 'Drive life' "$($wk.drive.wearPct)% of the drive's working life used" }
    }
    if ($wk.drive -and $wk.drive.hot) { Add-Check 'warn' 'Cooling' 'Your computer has been running hot. A dust clean usually fixes it.' }
    if ($wk.internet) {
        if ($wk.internet.state -eq 'alert') { Add-Check 'alert' 'Internet settings' 'Something has changed how your computer finds websites. John has been told.' }
        else                                { Add-Check 'ok'    'Internet settings' 'No signs of tampering' }
    }
    if ($wk.wifi -and $wk.wifi.state -ne 'none') {
        if ($wk.wifi.problems -match 'password|outdated') { Add-Check 'warn' 'Wi-Fi' "Your Wi-Fi ($($wk.wifi.ssid)) uses old or no security." }
        elseif ($wk.wifi.problems -match 'weak signal')   { Add-Check 'warn' 'Wi-Fi' "Weak signal here ($($wk.wifi.signal)%)." }
    }
    if ($wk.broadband -and $wk.broadband.downMbps) {
        $bbt = "$($wk.broadband.downMbps) Mbps down" + $(if ($wk.broadband.upMbps) { ", $($wk.broadband.upMbps) up" } else { '' })
        if ($wk.broadband.downMbps -lt 10) { Add-Check 'warn' 'Broadband' "Slow: $bbt" } else { Add-Check 'ok' 'Broadband' $bbt }
    }
}

$overall = 'ok'
if ($checks | Where-Object { $_ -like 'warn|*' })  { $overall = 'warn' }
if ($checks | Where-Object { $_ -like 'alert|*' }) { $overall = 'alert' }
if ($checks.Count -eq 0) { $overall = 'unknown' }

$msg = Clean $Message
$msgId = ''
if ($msg) {
    $sha = [System.Security.Cryptography.SHA1]::Create()
    $msgId = ([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($msg))) -replace '-', '').Substring(0, 12)
}

$tierText = Clean $Tier
if ($tierText -match '^\d+$') { $tierText = '' }   # an option ID rather than its name

# ---- v2: technician detail (drive, crashes, network, antivirus). Read-only. -----------
$StopNames = @{
    '0x0000000A' = 'IRQL_NOT_LESS_OR_EQUAL'; '0x000000D1' = 'DRIVER_IRQL_NOT_LESS_OR_EQUAL'
    '0x0000001E' = 'KMODE_EXCEPTION_NOT_HANDLED'; '0x0000003B' = 'SYSTEM_SERVICE_EXCEPTION'
    '0x00000050' = 'PAGE_FAULT_IN_NONPAGED_AREA'; '0x0000007E' = 'SYSTEM_THREAD_EXCEPTION_NOT_HANDLED'
    '0x0000001A' = 'MEMORY_MANAGEMENT'; '0x00000024' = 'NTFS_FILE_SYSTEM'
    '0x0000007A' = 'KERNEL_DATA_INPAGE_ERROR'; '0x00000077' = 'KERNEL_STACK_INPAGE_ERROR'
    '0x0000007B' = 'INACCESSIBLE_BOOT_DEVICE'; '0x000000ED' = 'UNMOUNTABLE_BOOT_VOLUME'
    '0x000000F4' = 'CRITICAL_OBJECT_TERMINATION'; '0x000000EF' = 'CRITICAL_PROCESS_DIED'
    '0x0000009F' = 'DRIVER_POWER_STATE_FAILURE'; '0x00000133' = 'DPC_WATCHDOG_VIOLATION'
    '0x00000124' = 'WHEA_UNCORRECTABLE_ERROR'; '0x000000C2' = 'BAD_POOL_CALLER'
    '0x00000019' = 'BAD_POOL_HEADER'; '0x000000C5' = 'DRIVER_CORRUPTED_EXPOOL'
    '0x000000BE' = 'ATTEMPTED_WRITE_TO_READONLY_MEMORY'; '0x000000FC' = 'ATTEMPTED_EXECUTE_OF_NOEXECUTE_MEMORY'
    '0x00000139' = 'KERNEL_SECURITY_CHECK_FAILURE'; '0x0000004A' = 'IRQL_GT_ZERO_AT_SYSTEM_SERVICE'
}
$tech = New-Object System.Collections.Generic.List[string]
function Add-Tech([string]$state, [string]$label, [string]$detail) { $tech.Add(('{0}|{1}|{2}' -f $state, $label, (Clean $detail))) }

# Drive: health, wear and temperature of each physical disk
foreach ($disk in @(Get-PhysicalDisk -ErrorAction SilentlyContinue)) {
    $rel = $null
    try { $rel = $disk | Get-StorageReliabilityCounter -ErrorAction Stop } catch { }
    $wear = if ($rel -and $null -ne $rel.Wear) { "$($rel.Wear)% worn" } else { 'wear not reported' }
    $temp = if ($rel -and $null -ne $rel.Temperature) { "$($rel.Temperature) C" } else { 'temperature not reported' }
    $st = switch ("$($disk.HealthStatus)") {
        'Healthy'   { if ($rel -and $rel.Wear -ge 80) { 'alert' } elseif ($rel -and $rel.Wear -ge 60) { 'warn' } else { 'ok' } }
        'Warning'   { 'warn' }
        'Unhealthy' { 'alert' }
        default     { 'info' }
    }
    Add-Tech $st "Drive: $($disk.FriendlyName)" "$($disk.HealthStatus), $wear, $temp"
}

# Crashes (last 30 days): stop code decoded from the event text, and unexpected restarts
$since = (Get-Date).AddDays(-30)
$bugchecks  = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WER-SystemErrorReporting'; Id = 1001; StartTime = $since } -ErrorAction SilentlyContinue)
$unexpected = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Power'; Id = 41; StartTime = $since } -ErrorAction SilentlyContinue)
$lastCode = ''
if ($bugchecks.Count -gt 0) {
    $newest = $bugchecks | Sort-Object TimeCreated -Descending | Select-Object -First 1
    if ("$($newest.Message)" -match '0x([0-9a-fA-F]{1,8})') {
        $code = '0x{0:X8}' -f [Convert]::ToUInt32($Matches[1], 16)
        $name = if ($StopNames.ContainsKey($code)) { $StopNames[$code] } else { 'not in the list' }
        $lastCode = "last $code $name on $($newest.TimeCreated.ToString('d MMM yyyy'))"
    } else { $lastCode = "last on $($newest.TimeCreated.ToString('d MMM yyyy'))" }
}
$cst = if ($bugchecks.Count -ge 3) { 'alert' } elseif ($bugchecks.Count -ge 1) { 'warn' } else { 'ok' }
$crashDetail = if ($bugchecks.Count -eq 0) { 'No blue screens in the last 30 days' } else { "$($bugchecks.Count) blue screen(s) in 30 days, $lastCode" }
if ($unexpected.Count -gt 0) { $crashDetail += "; $($unexpected.Count) unexpected restart(s)" }
Add-Tech $cst 'Crashes' $crashDetail

# Network: default gateway, router reachable, names resolve
$gw = (Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue | Sort-Object RouteMetric | Select-Object -First 1).NextHop
$gwOk  = [bool]($gw -and (Test-Connection -ComputerName $gw -Count 1 -Quiet -ErrorAction SilentlyContinue))
$dnsOk = [bool](Resolve-DnsName -Name 'www.microsoft.com' -Type A -DnsOnly -ErrorAction SilentlyContinue)
if (-not $gw)       { Add-Tech 'alert' 'Network' 'No network connection (no default gateway)' }
elseif (-not $gwOk) { Add-Tech 'warn'  'Network' 'Cannot reach the router' }
elseif (-not $dnsOk){ Add-Tech 'warn'  'Network' 'Router reached, but website names do not resolve (DNS)' }
else                { Add-Tech 'ok'    'Network' 'Router and internet names reachable' }
$hostsLines = @(Get-Content "$env:SystemRoot\System32\drivers\etc\hosts" -ErrorAction SilentlyContinue | Where-Object { $_ -match '^\s*[^#\s]' })
if ($hostsLines.Count -gt 2) { Add-Tech 'warn' 'Hosts file' "$($hostsLines.Count) custom entries (check for tampering)" }

# Antivirus: active product (SecurityCenter2 productState bit 0x1000 = active, as in TM Toolset)
$avs = @(Get-CimInstance -Namespace root/SecurityCenter2 -ClassName AntiVirusProduct -ErrorAction SilentlyContinue)
if ($avs.Count -eq 0) { Add-Tech 'alert' 'Antivirus' 'No antivirus reported to Windows' }
else {
    $parts = foreach ($a in $avs) {
        $active = (([int]$a.productState) -band 0x1000) -ne 0
        "$($a.displayName) (" + $(if ($active) { 'active' } else { 'inactive' }) + ')'
    }
    $anyActive = @($avs | Where-Object { (([int]$_.productState) -band 0x1000) -ne 0 }).Count -gt 0
    Add-Tech $(if ($anyActive) { 'ok' } else { 'alert' }) 'Antivirus' ($parts -join ', ')
}

# ---- Write status.ini as UTF-16 with BOM (the live format) ---------------------------
$lines = @(
    '[plan]'
    "member=$(Clean $MemberName)"
    "tier=$tierText"
    "since=$(Clean $Since)"
    "renewal=$(Clean $Renewal)"
    "devices=$(Clean $Devices)"
    "phone=$ShopPhone"
    "whatsapp=$ShopWhatsApp"
    "email=$ShopEmail"
    "booking=$BookingUrl"
    "website=$Website"
    "portal=$(Clean $PortalLink)"
    '[status]'
    "overall=$overall"
    "updated=$(Get-Date -Format 'd MMM yyyy, HH:mm')"
    '[checks]'
    "count=$($checks.Count)"
)
for ($i = 0; $i -lt $checks.Count; $i++) { $lines += "item$($i + 1)=$($checks[$i])" }
$lines += '[history]'
$hist = @()
if (Test-Path $HistoryFile) { $hist = @(Get-Content $HistoryFile -Encoding UTF8 | Where-Object { $_ } | Select-Object -Last 10) }
$lines += "count=$($hist.Count)"
for ($i = 0; $i -lt $hist.Count; $i++) { $lines += "h$($i + 1)=$($hist[$hist.Count - 1 - $i])" }   # newest first
$lines += '[message]'
$lines += "id=$msgId"
$lines += 'title=A message from John'
$lines += "text=$msg"
$lines += '[nudge]'
$nId = ''; $nTitle = ''; $nText = ''
if ($rs -and $rs.nudgeId -and $rs.nudgeText) {
    # only while the computer still hasn't restarted since the reminder was set
    try { $stillDue = ([datetime]::Parse($rs.nudgeAt) -gt (Get-CimInstance Win32_OperatingSystem).LastBootUpTime) } catch { $stillDue = $true }
    if ($stillDue) { $nId = $rs.nudgeId; $nTitle = $rs.nudgeTitle; $nText = Clean $rs.nudgeText }
}
$lines += "id=$nId"
$lines += 'kind=restart'
$lines += "title=$nTitle"
$lines += "text=$nText"
# v2 sections: tips, before-you-ring and the technician detail
$lines += '[tips]'
for ($i = 0; $i -lt $Tips.Count; $i++) { $lines += "tip$($i + 1)=$(Clean $Tips[$i])" }
$lines += '[beforering]'
for ($i = 0; $i -lt $BeforeRing.Count; $i++) {
    $text = $BeforeRing[$i].Replace('{Tier}', $(if ($tierText) { $tierText } else { 'your membership' })).Replace('{Devices}', (Clean $Devices))
    $lines += "line$($i + 1)=$(Clean $text)"
}
$lines += '[technician]'
$lines += "count=$($tech.Count)"
for ($i = 0; $i -lt $tech.Count; $i++) { $lines += "item$($i + 1)=$($tech[$i])" }

# UTF-16 with BOM so the tray reads accents and symbols correctly
$tmp = "$StatusFile.tmp"
[IO.File]::WriteAllLines($tmp, [string[]]$lines, (New-Object System.Text.UnicodeEncoding($false, $true)))
Move-Item $tmp $StatusFile -Force

# v2 (optional): the overall result on the asset, when the TraySummary variable is set
if ($WriteTrayStatusToAsset) {
    try { Set-Asset-Field -Name 'Tray status' -Value "$overall, $($checks.Count) checks, $(Get-Date -Format 'd MMM yyyy HH:mm')" } catch { }
}

# Keep 60 days of sent requests
Get-ChildItem $SentDir -File -ErrorAction SilentlyContinue |
    Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-60) } |
    Remove-Item -Force -ErrorAction SilentlyContinue

Write-Output ("Tray status: {0}, {1} checks, {2} technician line(s), {3} request(s) turned into tickets." -f $overall, $checks.Count, $tech.Count, $requests.Count)
