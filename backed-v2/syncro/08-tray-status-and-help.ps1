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
  v2 optional, for members with Backed Up (Comet): add one more variable
    CometBackup    asset_custom_field_comet_backup
  The asset field "Comet Backup" is filled in by server\comet-sync.ps1 on John's own machine.
  Leave the variable out and the Backups line works as before, from "Backup status".
  v2: "Fix my printer". When the tray leaves requests\fix-printer.fix, this script clears the
  print queue and restarts the print service, then reports back in a [fixes] section.
  v2 optional: set $WriteTrayStatusToAsset to $true once the asset field "Tray status" exists
  (see README). Nothing else needs a new variable.
  v2 also writes backed.ico (the Technical Merritt logo, held in this script) for the Start-menu
  shortcut, and an [explain] section: the plain-English text shown when a member opens a line.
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
# Lines that always show on the tray's home screen. Every other line shows only when it needs
# attention; the rest are gathered under "other checks: all fine".
$AlwaysShown = @('Scam check', 'Antivirus', 'Backups', 'Security updates', 'Storage', 'Restart')
$BackupWarnDays  = 4      # Backed Up: no finished backup for more than this many days = "Needs a look"
$BackupAlertDays = 14     # ... and more than this many days = "Action needed"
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

# What each line means, shown when the member clicks it. The name on the left must match the
# line's title exactly. Leave a line out and the tray shows a short default instead.
$Explain = [ordered]@{
    'Scam check'        = 'We look for remote-control programs, the kind scammers ask people to install, and for changes to where this PC goes to find websites. If something turns up that John did not put there, open this line and choose Tell John about this.'
    'Antivirus'         = 'Antivirus stops viruses and other harmful programs. We check that it is switched on and still getting its updates.'
    'Backups'           = 'A backup is a second copy of your files kept away from this PC. If the PC breaks, is lost or is stolen, your photos and documents are still safe.'
    'Security updates'  = 'Windows updates close the gaps that viruses and scammers use. We check they are still arriving. They finish installing when you restart.'
    'Windows'           = 'Microsoft only fixes security problems in versions of Windows it still supports.'
    'Hard drive'        = 'The drive holds everything on this PC. It reports on its own health, wear and heat, and we read that report for early signs of trouble.'
    'Storage'           = 'How much room is left on this PC, and how fast it is filling up. A drive that is more than nine-tenths full runs slowly, and updates and backups can start to fail. Keeping about a tenth free is the safe level.'
    'Encryption'        = 'Encryption scrambles the drive so nobody can read your files if the PC is lost or stolen. The recovery key is the spare key that gets you back in.'
    'Battery'           = 'Batteries hold less charge as they age. Below about 60% of the original capacity, you will notice it running out sooner.'
    'Restart'           = 'A proper restart finishes updates and clears out the things that slow a PC down. Closing the lid, or Shut down, does not always count. Use Restart.'
    'Wi-Fi'             = 'We check that your Wi-Fi is secured and that the signal here is strong enough to be reliable.'
    'Broadband'         = 'The speed measured from this PC. It can be lower than your package if the Wi-Fi signal is weak here.'
}

$DataDir     = 'C:\ProgramData\TechnicalMerritt\Backed'
$RequestDir  = Join-Path $DataDir 'requests'
$SentDir     = Join-Path $RequestDir 'sent'
$StatusFile  = Join-Path $DataDir 'status.ini'
$HistoryFile = Join-Path $DataDir 'history.txt'
$TrayScript  = Join-Path $DataDir 'BackedTray.ps1'       # v2: required file, delivered like the old exe
$InstallDir  = Join-Path $env:ProgramFiles 'Technical Merritt\Backed'
$OldExe      = Join-Path $InstallDir 'BackedTray.exe'    # v1 tray, removed once v2 is running
$PsExe       = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$TrayArgs    = "-NoProfile -ExecutionPolicy Bypass -Sta -WindowStyle Hidden -File `"$TrayScript`""
$TaskName    = 'Backed by Technical Merritt - tray'
$IconFile    = Join-Path $DataDir 'backed.ico'           # v2: logo for the Start-menu shortcut
# The Technical Merritt mark as a small .ico file (16, 24, 32 and 48 pixels), base64.
$IconB64 = @(
    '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'
) -join ''

# v2 hardening: C:\ProgramData lets any user create folders, so someone (or something running
# as them) could have made these folders first, or planted a link that points somewhere else.
# A link is removed (only the link, never what it points to) and a real folder is made.
function Remove-FolderLink([string]$Path) {
    try {
        $item = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
            [IO.Directory]::Delete($Path, $false)
            Write-Output "Removed a folder link at $Path."
        }
    } catch { }
}
$TmDir = Split-Path -Parent $DataDir
foreach ($d in @($TmDir, $DataDir, $RequestDir, $SentDir)) { Remove-FolderLink $d }
foreach ($d in @($DataDir, $RequestDir, $SentDir, $InstallDir)) {
    if (-not (Test-Path $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
}
# Links a user may have put inside requests\ (it is the one folder they can write to).
Get-ChildItem -LiteralPath $RequestDir -Directory -Force -ErrorAction SilentlyContinue |
    Where-Object { $_.Attributes -band [IO.FileAttributes]::ReparsePoint } |
    ForEach-Object { try { [IO.Directory]::Delete($_.FullName, $false) } catch { } }
# The folders belong to the system, whoever made them first (an owner can rewrite permissions).
& icacls.exe $TmDir /setowner '*S-1-5-18' /C /Q 2>$null | Out-Null
& icacls.exe $DataDir /setowner '*S-1-5-18' /C /Q 2>$null | Out-Null
& icacls.exe $RequestDir /setowner '*S-1-5-18' /C /Q 2>$null | Out-Null
# v2: members can read this folder but not change the status or the tray script
& icacls.exe $DataDir /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-32-545:(OI)(CI)RX' /C /Q 2>$null | Out-Null
# Signed-in users may drop request FILES in, and nothing else: they cannot make folders or
# links in requests\. Never applied with /T, so a planted link is never followed.
& icacls.exe $RequestDir /remove:g '*S-1-5-32-545' /C /Q 2>$null | Out-Null
& icacls.exe $RequestDir /grant '*S-1-5-32-545:(WD)' /C /Q 2>$null | Out-Null
& icacls.exe $RequestDir /grant '*S-1-5-32-545:(OI)(IO)(M)' /C /Q 2>$null | Out-Null
& icacls.exe $SentDir /setowner '*S-1-5-18' /C /Q 2>$null | Out-Null
& icacls.exe $SentDir /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' /C /Q 2>$null | Out-Null
& icacls.exe $SentDir /remove:g '*S-1-5-32-545' /C /Q 2>$null | Out-Null

# v2: write the logo icon next to the tray script (only when it is missing or different)
try {
    $iconBytes = [Convert]::FromBase64String($IconB64)
    if (-not (Test-Path $IconFile) -or (Get-Item $IconFile).Length -ne $iconBytes.Length) { [IO.File]::WriteAllBytes($IconFile, $iconBytes) }
} catch { }

function Clean([string]$s) {
    if (-not $s) { return '' }
    $s = $s -replace '\{\{.*?\}\}', ''         # unfilled platform variable
    return (($s -replace '[\r\n|]+', ' ').Trim())
}

# ---- v2: the Backed Up (Comet) line ----------------------------------------------------
# The line is written by server\comet-sync.ps1. Its parts, any of which may be missing:
#   "Backing up now, started 13 Dec 2026, 14:05. Last backup 12 Dec 2026, 03:10.
#    42 GB stored of 250 GB. Last try 13 Dec 2026, 03:10 did not finish. Checked 13 Dec 2026, 14:10."
# or "No backup yet." in place of "Last backup ...". Returns $null when the line is not one of ours.
function Read-CometDate([string]$s) {
    try { return [datetime]::ParseExact($s, 'd MMM yyyy, HH:mm', [Globalization.CultureInfo]::InvariantCulture) } catch { return $null }
}
function Format-CometWhen($d, [datetime]$Now) {
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $t = $d.ToString('HH:mm', $inv)
    if ($d.Date -eq $Now.Date) { return "today at $t" }
    if ($d.Date -eq $Now.Date.AddDays(-1)) { return "yesterday at $t" }
    return ($d.ToString('d MMM', $inv) + " at $t")
}
function Get-CometCheck([string]$Line, [datetime]$Now, [int]$WarnDays = 4, [int]$AlertDays = 14) {
    $date = '\d{1,2} \w{3} \d{4}, \d{2}:\d{2}'
    if ($Line -notmatch "Last backup $date|No backup yet|Backing up now") { return $null }
    $last = $null; $started = $null; $checked = $null
    if ($Line -match "Last backup ($date)")              { $last = Read-CometDate $Matches[1] }
    if ($Line -match "Backing up now, started ($date)")  { $started = Read-CometDate $Matches[1] }
    if ($Line -match "Checked ($date)")                  { $checked = Read-CometDate $Matches[1] }
    # "Backing up now" is only believed while the figures are fresh (checked in the last hour).
    $running = ($started -and $checked -and ($Now - $checked).TotalMinutes -le 60 -and ($Now - $checked).TotalMinutes -ge -10)
    $space = ''; $nearlyFull = $false
    if ($Line -match '(([\d.]+) (MB|GB|TB) stored(?: of ([\d.]+) (MB|GB|TB))?)') {
        $space = ' ' + $Matches[1] + '.'
        if ($Matches[4]) {
            $unit = @{ MB = 1; GB = 1024; TB = 1048576 }
            $inv = [Globalization.CultureInfo]::InvariantCulture
            $used = [double]::Parse($Matches[2], $inv) * $unit[$Matches[3]]
            $limit = [double]::Parse($Matches[4], $inv) * $unit[$Matches[5]]
            if ($limit -gt 0 -and ($used / $limit) -ge 0.9) { $nearlyFull = $true }
        }
    }
    if (-not $last) {
        if ($running) { return @{ State = 'busy'; Text = 'Your first backup is running now. It can take a day or more. You can keep using this PC.' } }
        return @{ State = 'warn'; Text = 'Backed Up is set up, but the first backup has not finished yet. Leave this PC on and connected to the internet. If this is still here tomorrow, ask John.' }
    }
    $when = Format-CometWhen $last $Now
    $days = [int][Math]::Floor(($Now - $last).TotalDays)
    if ($running) { return @{ State = 'busy'; Text = "Backing up now. You can keep using this PC. Last finished backup: $when.$space" } }
    if ($days -gt $AlertDays) { return @{ State = 'alert'; Text = "No backup for $days days. Your newer files are not protected. Please ask John." } }
    if ($days -gt $WarnDays)  { return @{ State = 'warn';  Text = "No backup for $days days. Leave this PC on and connected to the internet for a few hours. If it does not catch up, ask John." } }
    if ($nearlyFull)          { return @{ State = 'warn';  Text = "Last backup $when. Your backup space is nearly full:$space Ask John about more space." } }
    return @{ State = 'ok'; Text = "Last backup $when.$space" }
}

# v2: antivirus, from what each product reports to Windows Security (works for any make).
# productState: 0x1000 = switched on, 0x10 = its updates are out of date.
function Get-AntivirusCheck($Products) {
    $list = @($Products | Where-Object { $_ -and $_.displayName })
    if ($list.Count -eq 0) { return $null }
    $on = @()
    foreach ($p in $list) {
        $st = [int]$p.productState
        if (($st -band 0x1000) -ne 0) { $on += [pscustomobject]@{ Name = ([string]$p.displayName -replace '[\r\n|]+', ' ').Trim(); Old = (($st -band 0x10) -ne 0) } }
    }
    if ($on.Count -eq 0) { return @{ State = 'alert'; Text = 'No antivirus protection is switched on. Please ask John.' } }
    # Where two are on, name the one John installed, not the one built into Windows.
    $pick = @($on | Where-Object { $_.Name -notmatch 'Defender' }) + @($on) | Select-Object -First 1
    if ($pick.Old) { return @{ State = 'warn'; Text = "$($pick.Name) is on, but its updates are behind. Leave this PC online for an hour. If this stays, ask John." } }
    return @{ State = 'ok'; Text = "$($pick.Name) is on and up to date" }
}

# v2: room left on the Windows drive. The tray draws a bar from "N GB free of M GB".
# v2: how fast the Windows drive is filling, from readings kept on this PC (storage-history.csv,
# one reading about every six hours, the last 120 days). Pure functions, so they can be tested.
$StorageWindowDays = 14
function Format-StorageSize([double]$Bytes) {
    $inv = [Globalization.CultureInfo]::InvariantCulture
    if ($Bytes -ge 1GB) { return ([Math]::Round($Bytes / 1GB, 1)).ToString('0.#', $inv) + ' GB' }
    return ([Math]::Max(1, [Math]::Round($Bytes / 1MB))).ToString('0', $inv) + ' MB'
}

function Add-StorageSample {
    param($Samples, [datetime]$At, [double]$UsedBytes)
    $list = @($Samples | Where-Object { $_ -and $_.At -ge $At.AddDays(-120) } | Sort-Object At)
    $last = if ($list.Count) { $list[-1] } else { $null }
    if ($last -and ($At - $last.At).TotalHours -lt 6) { return ,$list }
    return ,@($list + @([pscustomobject]@{ At = $At; Used = $UsedBytes }))
}

# Returns Known (enough readings to forecast), the growth per week, the date the drive would be
# full (or $null), and a sentence for the member.
function Get-StorageTrend {
    param($Samples, [datetime]$Now, [double]$FreeBytes)
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $win = @($Samples | Where-Object { $_ -and $_.At -ge $Now.AddDays(-$StorageWindowDays) -and $_.At -le $Now.AddMinutes(5) } | Sort-Object At)
    $span = if ($win.Count -ge 2) { ($win[-1].At - $win[0].At).TotalDays } else { 0 }
    if ($win.Count -lt 3 -or $span -lt 3) {
        return @{ Known = $false; WeekBytes = $null; FullOn = $null; Text = 'Keeping track of how fast this fills. A forecast appears after about three days.' }
    }
    $xs = @($win | ForEach-Object { ($_.At - $Now).TotalDays })
    $ys = @($win | ForEach-Object { [double]$_.Used })
    $mx = ($xs | Measure-Object -Average).Average; $my = ($ys | Measure-Object -Average).Average
    $num = 0.0; $den = 0.0
    for ($i = 0; $i -lt $xs.Count; $i++) { $num += ($xs[$i] - $mx) * ($ys[$i] - $my); $den += ($xs[$i] - $mx) * ($xs[$i] - $mx) }
    $perDay = if ($den -gt 0) { $num / $den } else { 0 }
    $week = $perDay * 7
    $days = [Math]::Round($span)
    if ($week -lt 100MB) {
        return @{ Known = $true; WeekBytes = $week; FullOn = $null; Text = "Not filling up. Over the last $days days its use has stayed about the same." }
    }
    $rate = Format-StorageSize $week
    $daysToFull = $FreeBytes / $perDay
    if ($daysToFull -gt 3650) {
        return @{ Known = $true; WeekBytes = $week; FullOn = $null; Text = "Filling at about $rate a week. At this rate it will not fill for many years." }
    }
    $fullOn = $Now.AddDays($daysToFull)
    return @{ Known = $true; WeekBytes = $week; FullOn = $fullOn; Text = "Filling at about $rate a week. At this rate it is full around $($fullOn.ToString('d MMM yyyy', $inv))." }
}

# The member's line. Under 10% free is not advised; under 3% is urgent. A forecast of full within
# 60 days is a warning too, even while there is still room.
function Get-StorageCheck {
    param([double]$FreeBytes, [double]$TotalBytes, [string]$Trend = '', $FullInDays = $null)
    if ($TotalBytes -le 0) { return $null }
    $free = [Math]::Floor($FreeBytes / 1GB); $total = [Math]::Round($TotalBytes / 1GB)
    $share = $FreeBytes / $TotalBytes
    $pct = [int][Math]::Floor($share * 100)
    $line = "$free GB free of $total GB ($pct% free)"
    $tail = if ($Trend) { " $Trend" } else { '' }
    if ($FreeBytes -lt 3GB -or $share -lt 0.03) {
        return @{ State = 'alert'; Text = "Almost full: $line. Updates and backups can fail. Free up space now, or ask John.$tail" }
    }
    if ($FreeBytes -lt 10GB -or $share -lt 0.10) {
        return @{ State = 'warn';  Text = "Getting full: $line. It is not advised to let a drive drop below 10% free, because Windows and updates slow down and can fail. Free up space soon.$tail" }
    }
    if ($null -ne $FullInDays -and $FullInDays -le 60) {
        return @{ State = 'warn';  Text = "Filling up: $line.$tail Worth freeing space before then." }
    }
    return @{ State = 'ok'; Text = "$line.$tail" }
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
    $wantIcon = (Test-Path $IconFile)
    # v2: also refreshed when the arguments or the logo icon are out of date
    if (-not $existing -or $existing.TargetPath -ne $PsExe -or $existing.Arguments -ne "$TrayArgs -Help" -or
        ($wantIcon -and $existing.IconLocation -notlike "$IconFile*")) {
        if (Test-Path $lnk) { Remove-Item $lnk -Force }
        $sc = $ws.CreateShortcut($lnk)
        $sc.TargetPath  = $PsExe
        $sc.Arguments   = "$TrayArgs -Help"
        $sc.Description = 'Send a help request to Technical Merritt'
        if ($wantIcon) { $sc.IconLocation = "$IconFile,0" }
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
# v2: limits, so a fault (or something misusing the folder) cannot flood the help desk. At most
# $MaxRequestsPerRun tickets a run; the rest wait for the next run. Over-size files are not read.
$MaxRequestsPerRun = 10
$MaxRequestBytes   = 64KB
$MaxShotBytes      = 25MB
$waiting = @(Get-ChildItem -Path $RequestDir -Filter '*.txt' -File -ErrorAction SilentlyContinue |
    Where-Object { -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) } | Sort-Object LastWriteTime)
$requests = @($waiting | Select-Object -First $MaxRequestsPerRun)
if ($waiting.Count -gt $requests.Count) { Write-Output ("{0} more request(s) are waiting for the next run." -f ($waiting.Count - $requests.Count)) }
$ticketsMade = 0
foreach ($r in $requests) {
    $body = ''
    if ($r.Length -le $MaxRequestBytes) { $body = Get-Content -LiteralPath $r.FullName -Raw -Encoding UTF8 }
    if (-not $body -or -not $body.Trim()) {
        # Empty or over-size: not a real request. Set it aside so it does not sit here for ever.
        Move-Item -LiteralPath $r.FullName -Destination $SentDir -Force -ErrorAction SilentlyContinue
        continue
    }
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
    $hasShot = $false
    if (Test-Path -LiteralPath $png -PathType Leaf) {
        $pngItem = Get-Item -LiteralPath $png -Force
        if ($pngItem.Length -le $MaxShotBytes -and -not ($pngItem.Attributes -band [IO.FileAttributes]::ReparsePoint)) { $hasShot = $true }
        else { Remove-Item -LiteralPath $png -Force -ErrorAction SilentlyContinue }
    }
    $comment = $body
    if ($hasShot) { $comment += "`n`n(Screenshot attached to this computer's record in Syncro: Attachments.)" }

    $ticketNumber = ''
    try {
        $t = Create-Syncro-Ticket -Subject $subject -IssueType $IssueType -Status 'New'
        $ticketId = $t.ticket.id
        $ticketNumber = [string]$t.ticket.number
    } catch {
        $ticketNumber = ''
    }
    # v2: the comment has its own try, so a ticket that was made is never counted as lost
    $commentOk = $false
    if ($ticketNumber -and $ticketId) {
        try {
            Create-Syncro-Ticket-Comment -TicketIdOrNumber $ticketId -Subject 'Initial Issue' -Body $comment -Hidden 'false' -DoNotEmail 'true' | Out-Null
            $commentOk = $true
        } catch { }
    }
    if ($ticketNumber) { $ticketsMade++ }
    if (-not $ticketNumber -or -not $commentOk) {
        # Fallback so nothing is ever lost: an alert you'll still see
        $cat = if ($isScam) { 'backed_scam_report' } else { 'backed_help_request' }
        $why = if ($ticketNumber) { "ticket $ticketNumber was created, but its details could not be added" } else { 'ticket could not be created' }
        Rmm-Alert -Category $cat -Body "$subject ($why)`n`n$body"
    }

    if ($hasShot) {
        try { Upload-File -FilePath $png } catch { }
        Move-Item $png $SentDir -Force -ErrorAction SilentlyContinue
    }
    Move-Item -LiteralPath $r.FullName -Destination $SentDir -Force -ErrorAction SilentlyContinue

    # History line for the tray's "My requests": when|kind|ticket|summary
    $kind = if ($isScam) { 'scam' } else { 'help' }
    $line = '{0}|{1}|{2}|{3}' -f $r.LastWriteTime.ToString('d MMM yyyy HH:mm'), $kind, $ticketNumber, ($summary -replace '\|', '/')
    Add-Content -Path $HistoryFile -Value $line -Encoding UTF8
}
if ((Test-Path $HistoryFile) -and @(Get-Content $HistoryFile).Count -gt 50) {
    $keep = Get-Content $HistoryFile -Encoding UTF8 | Select-Object -Last 50
    Set-Content -Path $HistoryFile -Value $keep -Encoding UTF8
}

# ---- v2: "Fix my printer" from the tray's Quick fixes -----------------------------------
# The tray leaves an empty file called fix-printer.fix. Nothing in the file is read: its name
# is the whole request, and this is the only fix there is. It clears stuck print jobs and
# restarts the Windows print service. Waiting print jobs are lost; no documents are touched.
$FixFile   = Join-Path $RequestDir 'fix-printer.fix'
$FixResult = Join-Path $DataDir 'fix-printer.result'
if (Test-Path -LiteralPath $FixFile) {
    Remove-Item -LiteralPath $FixFile -Force -ErrorAction SilentlyContinue
    $fixState = 'ok'; $fixText = 'The print queue was cleared and the print service restarted'
    try {
        Stop-Service -Name Spooler -Force -ErrorAction Stop
        $spool = Join-Path $env:SystemRoot 'System32\spool\PRINTERS'
        if (Test-Path -LiteralPath $spool) {
            Get-ChildItem -LiteralPath $spool -File -ErrorAction SilentlyContinue |
                Where-Object { $_.Extension -in '.spl', '.shd' } |
                Remove-Item -Force -ErrorAction SilentlyContinue
        }
    } catch { $fixState = 'fail'; $fixText = 'The printer fix could not be run' }
    try { Start-Service -Name Spooler -ErrorAction Stop } catch { $fixState = 'fail'; $fixText = 'The print service did not start again. Please restart this PC' }
    $fixLine = '{0}|{1}|{2}' -f (Get-Date).ToString('o'), $fixState, $fixText
    [IO.File]::WriteAllText($FixResult, $fixLine, (New-Object System.Text.UTF8Encoding($false)))
    Write-Output "Printer fix requested from the tray: $fixState."
}

# ---- 3. Build the member-friendly status ---------------------------------------------
$checks = New-Object System.Collections.Generic.List[string]
function Add-Check([string]$state, [string]$title, [string]$detail) {
    $checks.Add(('{0}|{1}|{2}' -f $state, $title, (Clean $detail)))
}

# Checks from scripts 11 (restart) and 12 (weekly) are read from this computer. weekly.json is
# read here, early, because its internet-settings and drive findings now sit in other lines.
$HealthDir = Join-Path $DataDir 'health'
function Read-Health($name) {
    $f = Join-Path $HealthDir $name
    if (Test-Path $f) { try { return (Get-Content $f -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { } }
    return $null
}
$wk = Read-Health 'weekly.json'

# Scam check: remote-control tools, and tampering with how this PC finds websites
$rt = Clean $RemoteTools
$dnsKnown = [bool]($wk -and $wk.internet)
$dnsBad = ($dnsKnown -and $wk.internet.state -eq 'alert')
if ($rt -and $rt -notmatch '^None') { Add-Check 'alert' 'Scam check' 'Remote-control software was found on this PC. If you did not expect that, tell John now.' }
elseif ($dnsBad)                     { Add-Check 'alert' 'Scam check' 'Something has changed how this PC finds websites. Please tell John.' }
elseif ($rt -and $dnsKnown)          { Add-Check 'ok'    'Scam check' 'No remote-control tools found, and no signs of tampering' }
elseif ($rt)                         { Add-Check 'ok'    'Scam check' 'No remote-control tools found' }

# Antivirus
try {
    $avCheck = Get-AntivirusCheck @(Get-CimInstance -Namespace root/SecurityCenter2 -ClassName AntiVirusProduct -ErrorAction Stop)
    if ($avCheck) { Add-Check $avCheck.State 'Antivirus' $avCheck.Text }
} catch { }

# Backups. A Backed Up (Comet) line wins when there is one; otherwise as before.
$bk = Clean $Backup
$cometCheck = Get-CometCheck (Clean $CometBackup) (Get-Date) $BackupWarnDays $BackupAlertDays
if ($cometCheck) { Add-Check $cometCheck.State 'Backups' $cometCheck.Text }
elseif ($bk) {
    $bkShort = ($bk -replace '\s*\(\d{2} \w{3} \d{4}\)$', '')
    if ($bk -match 'no backup found|No user profiles') { Add-Check 'alert' 'Backups' 'No backup found. Ask John about setting one up.' }
    elseif ($bk -match 'not (being )?backed up|signed in, but') { Add-Check 'warn' 'Backups' 'OneDrive is signed in, but your folders aren''t being backed up yet.' }
    else                                               { Add-Check 'ok'    'Backups' $bkShort }
}

# Windows updates
$lu = Clean $LastUpdate
if ($lu -match '(\d+) days? ago') {
    $days = [int]$Matches[1]
    if ($days -gt 45) { Add-Check 'warn' 'Security updates' "Last update was $days days ago. That is too long. Please tell John." }
    else              { Add-Check 'ok'   'Security updates' ("Up to date (last installed {0} day{1} ago)" -f $days, $(if ($days -eq 1) { '' } else { 's' })) }
}

# Storage space on the Windows drive, with how fast it is filling
try {
    $sysDrive = if ($env:SystemDrive) { $env:SystemDrive } else { [IO.Path]::GetPathRoot($DataDir) }
    $di = New-Object IO.DriveInfo $sysDrive
    $histFile = Join-Path $DataDir 'storage-history.csv'
    $inv = [Globalization.CultureInfo]::InvariantCulture
    $hist = @()
    if (Test-Path -LiteralPath $histFile) {
        $hist = @(Get-Content -LiteralPath $histFile -Encoding UTF8 | ForEach-Object {
            $f = $_ -split ','
            try { [pscustomobject]@{ At = [datetime]::Parse($f[0], $inv, [Globalization.DateTimeStyles]::RoundtripKind); Used = [double]$f[1] } } catch { }
        } | Where-Object { $_ })
    }
    $now = Get-Date
    $used = [double]($di.TotalSize - $di.AvailableFreeSpace)
    $hist = Add-StorageSample $hist $now $used
    try { Set-Content -LiteralPath $histFile -Value @($hist | ForEach-Object { $_.At.ToString('o', $inv) + ',' + [long]$_.Used }) -Encoding UTF8 } catch { }
    $trend = Get-StorageTrend $hist $now $di.AvailableFreeSpace
    $fullDays = if ($trend.FullOn) { ($trend.FullOn - $now).TotalDays } else { $null }
    $stCheck = Get-StorageCheck $di.AvailableFreeSpace $di.TotalSize $trend.Text $fullDays
    if ($stCheck) { Add-Check $stCheck.State 'Storage' $stCheck.Text }
} catch { }

# Windows 10 / 11
# v2: read from this PC first (build 22000 and up is Windows 11), so the line is right even when
# the asset field is empty or worded differently. The field is the fallback.
$w11 = Clean $Win11
$winBuild = 0
try { $winBuild = [int](Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop).CurrentBuildNumber } catch { $winBuild = 0 }
if ($winBuild -ge 22000)                     { Add-Check 'ok' 'Windows' 'Windows 11, still supported' }
elseif ($winBuild -ge 10240)                 { Add-Check 'warn' 'Windows' 'Windows 10 is no longer supported. Have a chat with John about upgrading.' }
elseif ($w11 -match 'Already on Windows 11') { Add-Check 'ok' 'Windows' 'Windows 11, still supported' }
elseif ($w11)                                { Add-Check 'warn' 'Windows' 'Windows 10 is no longer supported. Have a chat with John about upgrading.' }

# Hard drive: health, wear and heat in one line
$dh = Clean $DriveHealth
$wear = if ($wk -and $wk.drive -and $null -ne $wk.drive.wearPct) { [int]$wk.drive.wearPct } else { $null }
$hot = [bool]($wk -and $wk.drive -and $wk.drive.hot)
if ($dh -or $null -ne $wear -or $hot) {
    $dState = 'ok'; $dNotes = @()
    if ($dh -match 'Warning|Unhealthy|Unknown') { $dState = 'alert'; $dNotes += 'Showing signs of wear. Please tell John, and make sure your files are backed up.' }
    if ($null -ne $wear -and $wear -ge 80)     { $dState = 'alert'; $dNotes += "$wear% of its working life used. Please tell John, so it can be replaced before it fails." }
    elseif ($null -ne $wear -and $wear -ge 60) { if ($dState -eq 'ok') { $dState = 'warn' }; $dNotes += "$wear% of its working life used." }
    if ($hot) { if ($dState -eq 'ok') { $dState = 'warn' }; $dNotes += 'It has been running hot. A dust clean usually fixes it.' }
    if ($dNotes.Count -eq 0) { $dNotes += $(if ($null -ne $wear) { "Healthy, $wear% of its working life used" } else { 'Healthy' }) }
    Add-Check $dState 'Hard drive' ($dNotes -join ' ')
}

# Encryption / BitLocker
$bl = Clean $BitLocker
if ($bl) {
    if ($bl -match 'NO KEY')            { Add-Check 'alert' 'Encryption' 'Encrypted, but John doesn''t hold a recovery key yet. Please tell John.' }
    elseif ($bl -match 'protection OFF') { Add-Check 'warn'  'Encryption' 'Partly set up. Please tell John, so it can be finished.' }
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
$rs = Read-Health 'restart.json'
try { $bootNow = (Get-CimInstance Win32_OperatingSystem).LastBootUpTime } catch { $bootNow = $null }
if ($bootNow) {
    # Read live on this PC every run, so it resets as soon as they restart. Script 11 is not
    # needed for this line; it only supplies the restart reminder ([nudge]).
    $d = [int][Math]::Floor(((Get-Date) - $bootNow).TotalDays)
    $dw = if ($d -eq 1) { 'day' } else { 'days' }
    if ($d -ge 14)    { Add-Check 'warn' 'Restart' "$d $dw since a proper restart. Click to restart." }
    elseif ($d -ge 7) { Add-Check 'ok'   'Restart' "Last proper restart $d $dw ago. A restart soon would help." }
    else              { Add-Check 'ok'   'Restart' $(if ($d -eq 0) { 'Restarted today' } else { "Last proper restart $d $dw ago" }) }
}
if ($wk) {
    if ($wk.wifi -and $wk.wifi.state -ne 'none') {
        if ($wk.wifi.problems -match 'password|outdated') { Add-Check 'warn' 'Wi-Fi' "Your Wi-Fi ($($wk.wifi.ssid)) uses old or no security." }
        elseif ($wk.wifi.problems -match 'weak signal')   { Add-Check 'warn' 'Wi-Fi' "Weak signal here ($($wk.wifi.signal)%)." }
    }
    if ($wk.broadband -and $wk.broadband.downMbps) {
        $bbt = "$($wk.broadband.downMbps) Mbps down" + $(if ($wk.broadband.upMbps) { ", $($wk.broadband.upMbps) up" } else { '' })
        if ($wk.broadband.downMbps -lt 10) { Add-Check 'warn' 'Broadband' "Slow: $bbt" } else { Add-Check 'ok' 'Broadband' $bbt }
    }
}

# A line that always shows but has nothing to report yet says so, rather than vanishing.
# It is blue ("For information"), so it does not change the overall result.
foreach ($t in $AlwaysShown) {
    $have = @($checks | Where-Object { ($_ -split '\|', 3)[1] -eq $t }).Count -gt 0
    if (-not $have) { Add-Check 'info' $t 'Not checked yet. This fills in after the first full check, usually within a day.' }
}

$overall = 'ok'
if ($checks | Where-Object { $_ -like 'warn|*' })  { $overall = 'warn' }
if ($checks | Where-Object { $_ -like 'alert|*' }) { $overall = 'alert' }
if (@($checks | Where-Object { $_ -notlike 'info|*' }).Count -eq 0) { $overall = 'unknown' }

$msg = Clean $Message
$msgId = ''
if ($msg) {
    $sha = [System.Security.Cryptography.SHA1]::Create()
    $msgId = ([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($msg))) -replace '-', '').Substring(0, 12)
}

$tierText = Clean $Tier
if ($tierText -match '^\d+$') { $tierText = '' }   # an option ID rather than its name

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
    "core=$($AlwaysShown -join ',')"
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
    if ($stillDue) { $nId = Clean $rs.nudgeId; $nTitle = Clean $rs.nudgeTitle; $nText = Clean $rs.nudgeText }
}
$lines += "id=$nId"
$lines += 'kind=restart'
$lines += "title=$nTitle"
$lines += "text=$nText"
# v2 sections: tips and before-you-ring
$lines += '[tips]'
for ($i = 0; $i -lt $Tips.Count; $i++) { $lines += "tip$($i + 1)=$(Clean $Tips[$i])" }
$lines += '[beforering]'
for ($i = 0; $i -lt $BeforeRing.Count; $i++) {
    $devText = Clean $Devices
    if ($devText -notmatch '^\d+$') { $devText = 'your' }      # field not filled in: "It covers your PCs."
    $text = $BeforeRing[$i].Replace('{Tier}', $(if ($tierText) { $tierText } else { 'your membership' })).Replace('{Devices}', $devText)
    $lines += "line$($i + 1)=$(Clean $text)"
}
# v2: what each line means, as eN=Title|text
$lines += '[explain]'
$n = 0
foreach ($k in $Explain.Keys) { $n++; $lines += "e$n=$(Clean $k)|$(Clean $Explain[$k])" }

# v2: the last printer fix, shown on the tray's Quick fixes screen for a day
$lines += '[fixes]'
if (Test-Path -LiteralPath $FixResult) {
    try {
        $fx = ([IO.File]::ReadAllText($FixResult)).Trim() -split '\|', 3
        $fxAt = [datetime]::Parse($fx[0], [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind)
        if (((Get-Date) - $fxAt).TotalHours -lt 24) { $lines += ('printer={0}|{1}|{2}' -f $fxAt.ToString('HH:mm'), $fx[1], (Clean $fx[2])) }
        else { Remove-Item -LiteralPath $FixResult -Force -ErrorAction SilentlyContinue }
    } catch { }
}

# UTF-16 with BOM so the tray reads accents and symbols correctly
$tmp = "$StatusFile.tmp"
[IO.File]::WriteAllLines($tmp, [string[]]$lines, (New-Object System.Text.UnicodeEncoding($false, $true)))
Move-Item $tmp $StatusFile -Force

# v2 (optional): the overall result on the asset, when the TraySummary variable is set
if ($WriteTrayStatusToAsset) {
    try { Set-Asset-Field -Name 'Tray status' -Value "$overall, $($checks.Count) checks, $(Get-Date -Format 'd MMM yyyy HH:mm')" } catch { }
}

# Keep 14 days of sent requests (and their pictures) on this PC. The ticket in Syncro is the record.
Get-ChildItem $SentDir -File -ErrorAction SilentlyContinue |
    Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-14) } |
    Remove-Item -Force -ErrorAction SilentlyContinue

Write-Output ("Tray status: {0}, {1} checks, {2} request(s) turned into tickets." -f $overall, $checks.Count, $ticketsMade)
