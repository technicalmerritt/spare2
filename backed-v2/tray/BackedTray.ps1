# Backed tray (v2). Runs as the signed-in member, with no admin rights, hidden, under
# Windows PowerShell 5.1 with -STA. Delivered to C:\ProgramData\TechnicalMerritt\Backed\
# as a Syncro required file, and started at sign-in by a scheduled task (script 08).
#
# It reads status.ini (written by script 08, UTF-16 with BOM) and writes help requests as
# UTF-8 .txt files in requests\, which script 08 turns into Syncro tickets. The tray never
# holds a Syncro key, and it has no technician mode: technician work is done from Syncro.
#
# Logo: the Technical Merritt mark is drawn from the two paths below (taken from
# assets/technical-merritt-mark.svg), so no image file is delivered.
# Font: Segoe UI throughout (ships with Windows 10 and 11). No font file is needed.
# ASCII ONLY: symbols are written as [char] codes, because Windows PowerShell 5.1 reads a
# UTF-8 file without a BOM as ANSI.
#
# Switches:  -Preview  show the window without the tray icon (testing)
#            -Help     open the help form straight away (used by the Start menu shortcut)

param([switch]$Preview, [switch]$Help)

$ErrorActionPreference = 'Stop'
$PsExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    # WPF needs an STA thread. Start again with -Sta and let this copy end.
    $relaunch = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-Sta', '-WindowStyle', 'Hidden', '-File', ('"' + $PSCommandPath + '"'))
    if ($Preview) { $relaunch += '-Preview' }
    if ($Help)    { $relaunch += '-Help' }
    Start-Process -FilePath $PsExe -ArgumentList $relaunch
    exit
}

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, System.Drawing

$DataDir    = 'C:\ProgramData\TechnicalMerritt\Backed'
$StatusFile = Join-Path $DataDir 'status.ini'
$RequestDir = Join-Path $DataDir 'requests'
$Utf8NoBom  = New-Object System.Text.UTF8Encoding $false
# The member's own notes: a log of errors and the list of messages already announced.
$UserDir    = Join-Path $env:LOCALAPPDATA 'TechnicalMerritt\Backed'
$LogFile    = Join-Path $UserDir 'tray.log'
$SeenFile   = Join-Path $UserDir 'seen.txt'

$Sym = @{
    Tick    = [string][char]0x2713
    Cross   = [string][char]0x2715
    Bang    = '!'
    Info    = 'i'
    Up      = [string][char]0x2191
    Chevron = [string][char]0x203A
    Dash    = [string][char]0x2013
    Dot     = [string][char]0x2022
}

# Technical Merritt mark: the "T" and the envelope, in the logo's own coordinates.
$MarkT   = 'M 216.3 418 L 72.2 418 C 64.5 418 60.8 427.4 66.4 432.6 L 91.1 455.6 C 92.7 457.1 94.8 457.9 96.9 457.9 L 186.7 457.9 C 191.3 457.9 195.1 461.6 195.2 466.3 L 195.8 557.6 C 195.8 559.6 196.4 561.4 197.6 562.9 L 209.7 577.7 C 213.1 581.8 219.4 581.8 222.8 577.7 L 234.8 562.9 C 236.1 561.4 236.7 559.6 236.7 557.6 L 237.3 466.3 C 237.4 461.6 241.2 457.9 245.8 457.9 L 335.6 457.9 C 337.7 457.9 339.8 457.1 341.3 455.6 L 366.1 432.6 C 371.7 427.4 367.9 418 360.3 418 Z'
$MarkEnv = 'M 366.1 463.4 L 222.4 606.7 C 219 610 213.6 610 210.2 606.7 L 66.5 463.4 C 61.1 458 51.8 461.8 51.8 469.4 L 50.8 669.1 C 50.8 673.8 54.7 677.7 59.4 677.7 L 373.1 677.7 C 377.9 677.7 381.7 673.8 381.7 669.1 L 380.7 469.4 C 380.7 461.8 371.5 458.1 366 463.4 Z'

function Write-Log {
    param([string]$Text)
    try {
        if (-not (Test-Path -LiteralPath $UserDir)) { New-Item -ItemType Directory -Path $UserDir -Force | Out-Null }
        if ((Test-Path -LiteralPath $LogFile) -and (Get-Item -LiteralPath $LogFile).Length -gt 200kb) { Remove-Item -LiteralPath $LogFile -Force }
        Add-Content -LiteralPath $LogFile -Value ((Get-Date).ToString('yyyy-MM-dd HH:mm:ss') + '  ' + $Text) -Encoding UTF8
    } catch { }
}

# ---- Status file (the live format written by script 08) ----------------------------
# Sections in [brackets], key=value lines. Checks are item1..itemN = "state|title|detail".
function Read-Status {
    $s = [ordered]@{}
    if (-not (Test-Path -LiteralPath $StatusFile)) { return $s }
    try { $lines = [IO.File]::ReadAllLines($StatusFile) } catch { return $s }
    $sec = ''
    foreach ($line in $lines) {
        $t = $line.Trim()
        if ($t -eq '' -or $t.StartsWith(';')) { continue }
        if ($t -match '^\[(.+)\]$') {
            $sec = $matches[1]
            if (-not $s.Contains($sec)) { $s[$sec] = [ordered]@{} }
            continue
        }
        $i = $t.IndexOf('=')
        if ($i -lt 1) { continue }
        if (-not $s.Contains($sec)) { $s[$sec] = [ordered]@{} }
        $s[$sec][$t.Substring(0, $i)] = $t.Substring($i + 1)
    }
    return $s
}

function Get-Val {
    param($S, [string]$Section, [string]$Key, [string]$Default = '')
    if ($S -and $S.Contains($Section) -and $S[$Section].Contains($Key)) { return [string]$S[$Section][$Key] }
    return $Default
}

# All keys in a section that match a pattern, sorted by their number, as values
function Get-Numbered {
    param($S, [string]$Section, [string]$Prefix)
    if (-not $S -or -not $S.Contains($Section)) { return @() }
    $keys = @($S[$Section].Keys | Where-Object { $_ -match "^$Prefix\d+$" } | Sort-Object { [int]($_ -replace "^$Prefix", '') })
    return @($keys | ForEach-Object { [string]$S[$Section][$_] })
}

# Four levels, as in TM Toolset: alert = action needed, warn = needs a look, info, ok.
function Get-Style {
    param([string]$State)
    switch (($State + '').ToLowerInvariant()) {
        'alert' { return @{ Symbol = $Sym.Cross; Word = 'Action needed';    Fill = '#B42318'; Rank = 3 } }
        'warn'  { return @{ Symbol = $Sym.Bang;  Word = 'Needs a look';     Fill = '#B45309'; Rank = 2 } }
        'info'  { return @{ Symbol = $Sym.Info;  Word = 'For information';  Fill = '#2B6CB0'; Rank = 1 } }
        'busy'  { return @{ Symbol = $Sym.Up;    Word = 'Running now';      Fill = '#2B6CB0'; Rank = 0 } }
        default { return @{ Symbol = $Sym.Tick;  Word = 'OK';               Fill = '#1E7B3A'; Rank = 0 } }
    }
}

# Each check line "state|title|detail" becomes an object
function Get-Checks {
    param($S)
    $items = @()
    foreach ($v in (Get-Numbered $S 'checks' 'item')) {
        $p = $v -split '\|', 3
        if ($p.Count -lt 3) { continue }
        $items += [pscustomobject]@{ State = $p[0]; Title = $p[1]; Text = $p[2] }
    }
    return ,$items
}

# Problems first: action needed, then needs a look, then information, then OK.
# The order inside each level stays as script 08 wrote it.
function Sort-Checks {
    param($Items)
    $out = @()
    foreach ($rank in 3, 2, 1, 0) {
        foreach ($it in @($Items)) { if ((Get-Style $it.State).Rank -eq $rank) { $out += $it } }
    }
    return ,$out
}

# The lines that always show. Script 08 can send its own list ([status] core=...).
function Get-CoreTitles {
    param($S)
    $v = Get-Val $S 'status' 'core' ''
    if ($v) { return ,@($v -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
    return ,@('Scam check', 'Antivirus', 'Backups', 'Security updates', 'Storage', 'Restart')
}

# Home screen: Main = the always-shown lines plus anything needing attention (problems first).
# Other = everything else that is fine, gathered under one quiet line.
function Split-Checks {
    param($Items, $Core)
    $main = @(); $other = @()
    foreach ($it in @($Items)) {
        $fine = ((Get-Style $it.State).Rank -eq 0)
        if (-not $fine -or @($Core) -contains $it.Title) { $main += $it } else { $other += $it }
    }
    return @{ Main = (Sort-Checks $main); Other = $other }
}

# "118 GB free of 476 GB" -> how full the drive is, as a whole percentage. -1 when not found.
function Get-StorageUse {
    param([string]$Text)
    if ($Text -match '(\d+) GB free of (\d+) GB') {
        $free = [double]$Matches[1]; $total = [double]$Matches[2]
        if ($total -gt 0 -and $free -le $total) { return [int][Math]::Round(100 * ($total - $free) / $total) }
    }
    return -1
}

function Get-OtherLabel {
    param([int]$Count)
    if ($Count -eq 1) { return '1 other check: all fine' }
    return "$Count other checks: all fine"
}

# Plain-English "what this check is" text, from the [explain] section: eN = "Title|text"
function Get-Explain {
    param($S, [string]$Title)
    foreach ($v in (Get-Numbered $S 'explain' 'e')) {
        $p = $v -split '\|', 2
        if ($p.Count -eq 2 -and $p[0] -eq $Title) { return $p[1] }
    }
    return ''
}

# A small line drawing for each kind of check, shown on the left of its line. These are
# 24 by 24 outlines (the same path language as the logo). An unknown title gets a plain "i".
$Icons = @{
    'Scam check'        = 'M12 3 L19 6 V11 C19 15.5 16 19 12 21 C8 19 5 15.5 5 11 V6 Z M9 12 L11.2 14.2 L15 10'
    'Backups'           = 'M7 18 H17 A4 4 0 0 0 17.5 10.1 A5.5 5.5 0 0 0 7 9.5 A4.3 4.3 0 0 0 7 18 Z M12 16 V11.5 M10 13.2 L12 11.2 L14 13.2'
    'Security updates'  = 'M12 4 V14 M8 10.5 L12 14.5 L16 10.5 M5 18.5 H19'
    'Windows'           = 'M4 4 H11 V11 H4 Z M13 4 H20 V11 H13 Z M4 13 H11 V20 H4 Z M13 13 H20 V20 H13 Z'
    'Antivirus'         = 'M12 3 L19 6 V11 C19 15.5 16 19 12 21 C8 19 5 15.5 5 11 V6 Z M12 8.5 V15.5 M8.5 12 H15.5'
    'Storage'           = 'M5 6 A7 2.5 0 0 0 19 6 A7 2.5 0 0 0 5 6 Z M5 6 V18 A7 2.5 0 0 0 19 18 V6 M5 12 A7 2.5 0 0 0 19 12'
    'Hard drive'        = 'M4 14 H20 V19 H4 Z M4 14 L6.5 5 H17.5 L20 14 M16.5 16.5 H17'
    'Encryption'        = 'M6 11 H18 V20 H6 Z M8.5 11 V8 A3.5 3.5 0 0 1 15.5 8 V11 M12 14.5 V16.5'
    'Battery'           = 'M3 8 H18 V16 H3 Z M21 10.5 V13.5 M6 10.5 V13.5 M9 10.5 V13.5 M12 10.5 V13.5'
    'Restart'           = 'M19 12 A7 7 0 1 1 16.9 7 M17 3 V7.2 H12.8'
    'Drive life'        = 'M4 17 A8 8 0 1 1 20 17 M12 17 L15.5 10.5'
    'Cooling'           = 'M12 4 A2 2 0 0 1 14 6 V13.3 A4 4 0 1 1 10 13.3 V6 A2 2 0 0 1 12 4 Z M12 9 V16'
    'Internet settings' = 'M12 3 A9 9 0 1 0 12 21 A9 9 0 1 0 12 3 Z M3 12 H21 M12 3 C8.5 7 8.5 17 12 21 M12 3 C15.5 7 15.5 17 12 21'
    'Wi-Fi'             = 'M3.5 9.5 A12 12 0 0 1 20.5 9.5 M6.5 13 A8 8 0 0 1 17.5 13 M9.5 16.3 A4 4 0 0 1 14.5 16.3 M12 19.5 H12.01'
    'Broadband'         = 'M8 19 V5 M4.5 8.5 L8 5 L11.5 8.5 M16 5 V19 M12.5 15.5 L16 19 L19.5 15.5'
}
function Get-IconPath {
    param([string]$Title)
    if ($Icons.ContainsKey($Title)) { return $Icons[$Title] }
    return 'M12 4 A8 8 0 1 0 12 20 A8 8 0 1 0 12 4 Z M12 11 V16 M12 8 H12.01'
}

# How many whole days old the status file is. 0 when it is fresh or missing.
function Get-StatusAgeDays {
    param([datetime]$Now = (Get-Date))
    try {
        if (Test-Path -LiteralPath $StatusFile) {
            return [int][Math]::Max(0, [Math]::Floor(($Now - (Get-Item -LiteralPath $StatusFile).LastWriteTime).TotalDays))
        }
    } catch { }
    return 0
}

# Checks older than this many days are not trusted: the tray stops saying "All good".
$StaleDays = 3

function Get-Overall {
    param($S, [int]$AgeDays = 0)
    $o = (Get-Val $S 'status' 'overall' 'unknown').ToLowerInvariant()
    if (-not $S -or $S.Count -eq 0) { return 'unknown' }
    if ($AgeDays -ge $StaleDays) { return 'stale' }
    return $o
}

function Get-Headline {
    param($S, [string]$Overall)
    switch ($Overall) {
        'alert'   { return 'Action needed on this PC' }
        'warn'    { return 'Something needs a look' }
        'ok'      { return 'All good' }
        'stale'   { return 'Checks are out of date' }
        default   { return 'Still setting up' }
    }
}

# The line under the title: "Backed Complete membership - Mrs Example"
function Get-Subtitle {
    param($S)
    $tier   = (Get-Val $S 'plan' 'tier' '').Trim()
    $member = (Get-Val $S 'plan' 'member' '').Trim()
    $plan = if (-not $tier) { 'Backed membership' } elseif ($tier -match '^Backed\b') { "$tier membership" } else { "Backed $tier membership" }
    if ($member) { return ($plan + ' ' + $Sym.Dash + ' ' + $member) }
    return $plan
}

# Text for the tray icon's tooltip (Windows allows 63 characters)
function Get-TrayTip {
    param([string]$Overall)
    switch ($Overall) {
        'alert' { return 'Backed by Technical Merritt: action needed' }
        'warn'  { return 'Backed by Technical Merritt: something needs a look' }
        'ok'    { return 'Backed by Technical Merritt: all good' }
        'stale' { return 'Backed by Technical Merritt: checks are out of date' }
        default { return 'Backed by Technical Merritt' }
    }
}

function Get-DotColour {
    param([string]$Overall)
    switch ($Overall) {
        'alert' { return [Drawing.Color]::FromArgb(180, 35, 24) }
        'warn'  { return [Drawing.Color]::FromArgb(180, 83, 9) }
        'ok'    { return [Drawing.Color]::FromArgb(30, 123, 58) }
        default { return [Drawing.Color]::FromArgb(43, 108, 176) }
    }
}

# Only https links from status.ini are ever opened.
function Test-SafeUrl {
    param([string]$Url)
    return [bool]($Url -match '^https://[A-Za-z0-9][A-Za-z0-9.-]*(:\d+)?(/[^\s"<>]*)?$')
}

# A UK mobile number as a WhatsApp link: "07700 900123" becomes https://wa.me/447700900123
function Get-WhatsAppUrl {
    param([string]$Number)
    $d = ($Number + '') -replace '[^\d+]', ''
    if ($d -match '^\+(\d{8,15})$') { return "https://wa.me/$($Matches[1])" }
    if ($d -match '^0(\d{9,10})$')  { return "https://wa.me/44$($Matches[1])" }
    return ''
}

# Requests are kept to plain ASCII so nothing is garbled on the way into Syncro. Common
# symbols are swapped for words first, and accents are dropped (e-acute becomes e).
function Convert-ToAscii {
    param([string]$Text)
    $t = [string]$Text
    $swap = @{ 0x00A3 = 'GBP '; 0x20AC = 'EUR '; 0x2018 = "'"; 0x2019 = "'"; 0x201C = '"'; 0x201D = '"'
               0x2013 = '-'; 0x2014 = '-'; 0x2026 = '...'; 0x00A0 = ' '; 0x2022 = '*' }
    foreach ($k in $swap.Keys) { $t = $t.Replace([string][char]$k, $swap[$k]) }
    # Accented Latin letters (character codes 192 to 255) and the plain letter each one becomes.
    $plain = 'AAAAAAACEEEEIIIIDNOOOOOxOUUUUY saaaaaaaceeeeiiiidnooooo/ouuuuy y'
    $sb = New-Object System.Text.StringBuilder
    foreach ($ch in $t.ToCharArray()) {
        $c = [int]$ch
        if (($c -ge 32 -and $c -le 126) -or $ch -eq "`n" -or $ch -eq "`r") { [void]$sb.Append($ch) }
        elseif ($c -ge 192 -and $c -le 255) { [void]$sb.Append($plain[$c - 192]) }
        else { [void]$sb.Append(' ') }
    }
    return $sb.ToString()
}

# ---- Quick fixes: the wording, kept apart from the checks themselves so it can be tested --
# What "Check my internet" tells the member. $HasNetwork: an adapter with a router address.
function Get-InternetVerdict {
    param([bool]$HasNetwork, [bool]$RouterOk, [bool]$InternetOk, [bool]$NamesOk)
    if ($InternetOk -and $NamesOk) {
        return @{ State = 'ok'; Text = 'Your internet is working. If one website will not load, the problem is probably at their end. Try again in a little while.' }
    }
    if ($InternetOk) {
        return @{ State = 'warn'; Text = 'This PC is connected, but it cannot look up websites. Restart this PC. If that does not fix it, ask John.' }
    }
    if (-not $HasNetwork) {
        return @{ State = 'alert'; Text = 'This PC is not connected to Wi-Fi or a network cable. Click the network symbol by the clock, check Wi-Fi is on, and choose your network.' }
    }
    if ($RouterOk) {
        return @{ State = 'alert'; Text = 'This PC can reach your router, but the internet is down. Turn the router off, wait 30 seconds, and turn it back on. If it is still down after 5 minutes, ring your broadband provider.' }
    }
    return @{ State = 'alert'; Text = 'This PC cannot reach your router. Move closer to it if you are on Wi-Fi, then turn the router off, wait 30 seconds, and turn it back on.' }
}

# "118 GB free of 476 GB" with a warning when the drive is nearly full
function Get-SpaceVerdict {
    param([double]$FreeBytes, [double]$TotalBytes)
    if ($TotalBytes -le 0) { return @{ State = 'info'; Text = 'The space on this PC could not be read.' } }
    $free = [Math]::Round($FreeBytes / 1GB); $total = [Math]::Round($TotalBytes / 1GB)
    $line = "$free GB free of $total GB."
    if ($FreeBytes -lt 10GB -or ($FreeBytes / $TotalBytes) -lt 0.08) {
        return @{ State = 'warn'; Text = "$line This PC is nearly full, which slows it down and can stop updates. Windows can clear out files it no longer needs." }
    }
    return @{ State = 'ok'; Text = "$line That is plenty." }
}

# Windows 11 reports itself as "Windows 10" in places, so go by the build number.
function Get-WindowsName {
    param([int]$Build, [string]$Version = '')
    $name = if ($Build -ge 22000) { 'Windows 11' } elseif ($Build -ge 10240) { 'Windows 10' } else { 'Windows' }
    if ($Version) { return "$name ($Version)" }
    return $name
}

# What the "Fix my printer" line says: waiting, done, failed, or the plain description.
# $Last is the [fixes] printer value from the status file: "HH:mm|ok|text".
function Get-PrinterNote {
    param([bool]$Waiting, [string]$Last)
    if ($Waiting) { return @{ State = 'busy'; Text = 'Asked. This PC will clear the print queue within 15 minutes. Leave it switched on.' } }
    $p = ($Last + '') -split '\|', 3
    if ($p.Count -eq 3 -and $p[1] -eq 'ok')   { return @{ State = 'ok';   Text = "$($p[2]) at $($p[0]). Turn the printer off and on, then print again. If it still will not print, ask John." } }
    if ($p.Count -eq 3 -and $p[1] -eq 'fail') { return @{ State = 'warn'; Text = "$($p[2]) (tried at $($p[0])). Please ask John." } }
    return @{ State = 'info'; Text = 'Clears stuck print jobs and restarts printing on this PC. Anything waiting to print is cancelled.' }
}

# Makes a file readable only by the person who made it, the system and administrators.
# (The sender owns the file, so no admin rights are needed.) Does nothing where it cannot.
function Protect-OwnFile {
    param([string]$Path)
    try {
        $me = [Security.Principal.WindowsIdentity]::GetCurrent().User
        $sec = New-Object Security.AccessControl.FileSecurity
        $sec.SetAccessRuleProtection($true, $false)
        foreach ($who in @($me, (New-Object Security.Principal.SecurityIdentifier 'S-1-5-18'), (New-Object Security.Principal.SecurityIdentifier 'S-1-5-32-544'))) {
            $sec.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule $who, 'FullControl', 'Allow'))
        }
        [IO.File]::SetAccessControl($Path, $sec)
    } catch { try { Write-Log ('Could not lock ' + $Path + ': ' + $_.Exception.Message) } catch { } }
}

# ---- Requests (the live file format: Urgent line, ---, then the member's words) -----
# scam-*.txt is a scam request. help-*.txt is everything else. Script 08 reads both.
# -Capture is a script block that saves a screenshot to the path it is given. Script 08
# looks for a .png with the same name as the .txt, so the picture is written first.
function Send-Request {
    param([string]$Kind, [string]$Urgency = '', [string]$Text, [scriptblock]$Capture)
    if (-not (Test-Path -LiteralPath $RequestDir)) { New-Item -ItemType Directory -Path $RequestDir -Force | Out-Null }
    $body = (Convert-ToAscii $Text).Trim()
    if ($body.Length -gt 2000) { $body = $body.Substring(0, 2000) }
    $urgentLine = if ($Urgency -eq 'stopping') { 'yes' } else { 'no' }
    $label = switch ($Urgency) {
        'stopping' { "It's stopping me working" }
        'today'    { 'Today please' }
        'later'    { 'It can wait' }
        default    { 'Not stated' }
    }
    $prefix = if ($Kind -eq 'scam') { 'scam' } else { 'help' }
    $ref = ([guid]::NewGuid().ToString('N')).Substring(0, 6).ToUpper()
    $name = '{0}-{1}-{2}' -f $prefix, (Get-Date).ToString('yyyyMMdd-HHmmss'), $ref.ToLower()
    $final = Join-Path $RequestDir ($name + '.txt')
    $tmp   = "$final.tmp"
    $shot = 'no'
    if ($Capture) {
        $png = Join-Path $RequestDir ($name + '.png')
        try {
            # An empty file first, locked to the sender, so no other account on this PC can open
            # the picture while it waits for script 08.
            [IO.File]::WriteAllBytes($png, [byte[]]@())
            Protect-OwnFile $png
            & $Capture $png
            if ((Test-Path -LiteralPath $png) -and (Get-Item -LiteralPath $png).Length -gt 0) { $shot = 'yes' }
            else { Remove-Item -LiteralPath $png -Force -ErrorAction SilentlyContinue }
        }
        catch { Remove-Item -LiteralPath $png -Force -ErrorAction SilentlyContinue }
    }
    $from = ((Convert-ToAscii ([string]$env:USERNAME + ' on ' + [string]$env:COMPUTERNAME)) -replace '[\r\n]', ' ').Trim()
    $content = "Urgent: $urgentLine`r`nUrgency: $label`r`nSent: " + (Get-Date).ToString('d MMM yyyy HH:mm') +
               "`r`nFrom: $from`r`nReference: $ref`r`nScreenshot: $shot`r`n---`r`n$body`r`n"
    [IO.File]::WriteAllText($tmp, $content, $Utf8NoBom)
    Move-Item -LiteralPath $tmp -Destination $final -Force
    return $ref
}

# Requests still waiting in requests\ for script 08 (it runs every 15 minutes while online).
function Get-Pending {
    $out = @()
    if (-not (Test-Path -LiteralPath $RequestDir)) { return ,$out }
    foreach ($f in @(Get-ChildItem -LiteralPath $RequestDir -Filter '*.txt' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)) {
        try { $raw = [IO.File]::ReadAllText($f.FullName, [Text.Encoding]::UTF8) } catch { continue }
        $when = if ($raw -match '(?m)^Sent: (.+?)\s*$') { $Matches[1] } else { $f.LastWriteTime.ToString('d MMM yyyy HH:mm') }
        $desc = ($raw -split "(?m)^---\s*$", 2)[-1].Trim()
        $summary = (($desc -split "`r?`n")[0]).Trim()
        if ($summary.Length -gt 60) { $summary = $summary.Substring(0, 57) + '...' }
        $out += [pscustomobject]@{
            Kind    = if ($f.Name -like 'scam-*') { 'scam' } else { 'help' }
            When    = $when
            Summary = $summary
            Minutes = [int][Math]::Floor(((Get-Date) - $f.LastWriteTime).TotalMinutes)
        }
    }
    return ,$out
}

# Messages and reminders are announced by the clock once each. The ids are kept per user.
function Test-Seen {
    param([string]$Id)
    if (-not (Test-Path -LiteralPath $SeenFile)) { return $false }
    try { return [bool](@(Get-Content -LiteralPath $SeenFile -ErrorAction Stop) -contains $Id) } catch { return $false }
}
function Add-Seen {
    param([string]$Id)
    try {
        if (-not (Test-Path -LiteralPath $UserDir)) { New-Item -ItemType Directory -Path $UserDir -Force | Out-Null }
        $keep = @()
        if (Test-Path -LiteralPath $SeenFile) { $keep = @(Get-Content -LiteralPath $SeenFile | Select-Object -Last 40) }
        Set-Content -LiteralPath $SeenFile -Value (@($keep) + $Id) -Encoding UTF8
    } catch { }
}

# ---- Window layout ------------------------------------------------------------------
# Segoe UI throughout. Navy and the logo's orange. See backed-v2/mockups.
$Xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Backed by Technical Merritt" Width="667" SizeToContent="Height"
        ResizeMode="NoResize" ShowInTaskbar="True" WindowStartupLocation="CenterScreen"
        FontFamily="Segoe UI" FontSize="14" Background="White" Foreground="#1A202C">
  <DockPanel>
    <Border DockPanel.Dock="Top" Background="#193661" BorderBrush="#FF6600" BorderThickness="0,0,0,4" Padding="20,14">
      <StackPanel Orientation="Horizontal">
        <Viewbox Width="50" Height="46" Margin="0,0,14,0">
          <Canvas Width="432.6" Height="399.2">
            <Canvas>
              <Canvas.RenderTransform><TranslateTransform X="0" Y="-347.3"/></Canvas.RenderTransform>
              <Rectangle Canvas.Left="0.72" Canvas.Top="347.94" Width="431.09" Height="397.91" RadiusX="50" RadiusY="50" Fill="#FF6600" Stroke="Black" StrokeThickness="14.2"/>
              <Path Fill="Black" Data="{MARKT}"/>
              <Path Fill="Black" Data="{MARKENV}"/>
            </Canvas>
          </Canvas>
        </Viewbox>
        <StackPanel VerticalAlignment="Center">
          <TextBlock Text="Backed by Technical Merritt" Foreground="White" FontSize="20" FontWeight="Bold"/>
          <TextBlock x:Name="TxtSubtitle" Text="" Foreground="#C9D6EA" FontSize="13"/>
        </StackPanel>
      </StackPanel>
    </Border>

    <Border DockPanel.Dock="Bottom" Background="#F7F9FC" BorderBrush="#E2E8F0" BorderThickness="0,1,0,0" Padding="20,12">
      <DockPanel>
        <StackPanel x:Name="FooterHome" Orientation="Horizontal" DockPanel.Dock="Right">
          <Button x:Name="BtnClose" Content="Close" Padding="16,7" Margin="8,0,0,0" MinWidth="76"/>
        </StackPanel>
        <StackPanel x:Name="FooterHomeLeft" Orientation="Horizontal">
          <Button x:Name="BtnHelp" Content="Get help from John" Padding="12,7" Background="White" BorderBrush="#2B6CB0" Foreground="#193661" FontWeight="SemiBold"/>
          <Button x:Name="BtnScamHome" Content="Is this a scam?" Padding="12,7" Margin="8,0,0,0" Background="White" BorderBrush="#B42318" Foreground="#7A1A12" FontWeight="SemiBold"/>
          <Button x:Name="BtnTools" Content="Quick fixes" Padding="12,7" Margin="8,0,0,0" Background="White" BorderBrush="#CBD5E0"/>
          <Button x:Name="BtnMyRequests" Content="My requests" Padding="12,7" Margin="8,0,0,0" Background="White" BorderBrush="#CBD5E0"/>
        </StackPanel>
        <Button x:Name="BtnBack" Content="Back" Padding="18,7" MinWidth="90" HorizontalAlignment="Left" Visibility="Collapsed"/>
      </DockPanel>
    </Border>

    <ScrollViewer VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
    <Grid>
      <!-- Home -->
      <StackPanel x:Name="PanelHome" Margin="20,14">
        <DockPanel>
          <TextBlock x:Name="TxtChecked" DockPanel.Dock="Right" Foreground="#4A5568" FontSize="12" VerticalAlignment="Bottom"/>
          <StackPanel Orientation="Horizontal">
            <Border x:Name="DotHeadline" Width="20" Height="20" CornerRadius="10" Background="#1E7B3A" Margin="0,0,10,0">
              <TextBlock x:Name="SymHeadline" Text="" Foreground="White" FontSize="12" FontWeight="Bold" HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <TextBlock x:Name="TxtHeadline" Text="" FontSize="19" FontWeight="SemiBold" Foreground="#193661"/>
          </StackPanel>
        </DockPanel>
        <TextBlock x:Name="TxtInfo" Text="" Foreground="#4A5568" TextWrapping="Wrap" Margin="0,6,0,0" Visibility="Collapsed"/>
        <TextBlock x:Name="TxtHint" Text="Click any line for more" Foreground="#4A5568" FontSize="12" HorizontalAlignment="Right" Margin="0,4,0,8"/>
        <StackPanel x:Name="RowsHost"/>
        <Border x:Name="AnnounceBox" Background="#EEF4FB" BorderBrush="#2B6CB0" BorderThickness="1" CornerRadius="4" Padding="12,10" Margin="0,14,0,0" Visibility="Collapsed">
          <StackPanel>
            <TextBlock x:Name="TxtAnnounceTitle" FontWeight="SemiBold" Foreground="#193661"/>
            <TextBlock x:Name="TxtAnnounceText" TextWrapping="Wrap" Margin="0,4,0,0"/>
          </StackPanel>
        </Border>
        <Border x:Name="NudgeBox" Background="#FFF7ED" BorderBrush="#B45309" BorderThickness="1" CornerRadius="4" Padding="12,10" Margin="0,14,0,0" Visibility="Collapsed">
          <DockPanel>
            <Button x:Name="BtnRestartNudge" DockPanel.Dock="Right" Content="Restart now" Padding="12,5" Margin="12,0,0,0" Background="White" BorderBrush="#B45309" VerticalAlignment="Center"/>
            <StackPanel>
              <TextBlock Text="Restart reminder" FontWeight="SemiBold" Foreground="#7C2D12"/>
              <TextBlock x:Name="TxtNudgeText" TextWrapping="Wrap" Foreground="#7C2D12" Margin="0,4,0,0"/>
            </StackPanel>
          </DockPanel>
        </Border>
        <Border x:Name="TipsBox" Background="#EEF4FB" BorderBrush="#2B6CB0" BorderThickness="1" CornerRadius="4" Padding="12,10" Margin="0,14,0,0" Visibility="Collapsed">
          <StackPanel>
            <TextBlock Text="Tips from John" FontWeight="SemiBold" Foreground="#193661"/>
            <StackPanel x:Name="TipsHost" Margin="0,4,0,0"/>
          </StackPanel>
        </Border>
        <Border x:Name="AllowanceBox" Background="#F7F9FC" BorderBrush="#E2E8F0" BorderThickness="1" CornerRadius="4" Padding="12,10" Margin="0,14,0,0" Visibility="Collapsed">
          <DockPanel>
            <Button x:Name="BtnAddDevice" DockPanel.Dock="Right" Content="Add a device" Padding="12,5" Background="White" BorderBrush="#CBD5E0" VerticalAlignment="Center"/>
            <StackPanel VerticalAlignment="Center">
              <TextBlock x:Name="TxtAllowance" Foreground="#193661" FontWeight="SemiBold"/>
              <TextBlock x:Name="TxtDates" Foreground="#4A5568" FontSize="12" Margin="0,2,0,0" Visibility="Collapsed"/>
            </StackPanel>
          </DockPanel>
        </Border>
        <TextBlock x:Name="TxtNote" Text="" Foreground="#1E5E2E" Margin="0,12,0,0" TextWrapping="Wrap"/>
      </StackPanel>

      <!-- Before you ring -->
      <StackPanel x:Name="PanelBefore" Margin="20,14" Visibility="Collapsed">
        <TextBlock Text="Before you ring" FontSize="19" FontWeight="SemiBold" Foreground="#193661"/>
        <StackPanel x:Name="BeforeLines" Margin="0,8,0,0"/>
        <TextBlock x:Name="TxtContact" TextWrapping="Wrap" Foreground="#193661" FontWeight="SemiBold" Margin="0,4,0,0"/>
        <StackPanel Orientation="Horizontal" Margin="0,16,0,0">
          <Button x:Name="BtnScam" Content="Is this a scam?" Padding="16,7" Background="White" BorderBrush="#B42318" Foreground="#7A1A12" FontWeight="SemiBold"/>
          <Button x:Name="BtnAskHelp" Content="Get help from John" Padding="16,7" Margin="10,0,0,0" Background="White" BorderBrush="#2B6CB0" Foreground="#193661" FontWeight="SemiBold"/>
        </StackPanel>
      </StackPanel>

      <!-- Help request (also used for "Is this a scam?") -->
      <StackPanel x:Name="PanelHelp" Margin="20,14" Visibility="Collapsed">
        <TextBlock x:Name="TxtHelpTitle" Text="Get help from John" FontSize="19" FontWeight="SemiBold" Foreground="#193661"/>
        <TextBlock x:Name="TxtHelpIntro" Text="" TextWrapping="Wrap" Foreground="#2D3748" Margin="0,6,0,0"/>
        <Border x:Name="ScamBox" Background="#FEF2F2" BorderBrush="#B42318" BorderThickness="1" CornerRadius="4" Padding="10" Margin="0,10,0,0" Visibility="Collapsed">
          <TextBlock x:Name="TxtScamLine" TextWrapping="Wrap" Foreground="#7A1A12"/>
        </Border>
        <TextBlock x:Name="TxtMessageLabel" Text="What is going on?" FontWeight="SemiBold" Margin="0,12,0,4"/>
        <TextBox x:Name="TxtMessage" MinHeight="90" MaxHeight="200" AcceptsReturn="True" TextWrapping="Wrap" MaxLength="2000" VerticalScrollBarVisibility="Auto" Padding="6"/>
        <StackPanel x:Name="UrgencyBox">
          <TextBlock Text="How urgent is it?" FontWeight="SemiBold" Margin="0,12,0,4"/>
          <RadioButton x:Name="RadWait" GroupName="Urgency" Content="It can wait" Margin="0,3"/>
          <RadioButton x:Name="RadToday" GroupName="Urgency" Content="Today please" Margin="0,3"/>
          <RadioButton x:Name="RadStop" GroupName="Urgency" Content="It's stopping me working" Margin="0,3"/>
        </StackPanel>
        <Border x:Name="ShopBox" Background="#FFF7ED" BorderBrush="#B45309" BorderThickness="1" CornerRadius="4" Padding="10" Margin="0,10,0,0" Visibility="Collapsed">
          <TextBlock x:Name="TxtShopLine" TextWrapping="Wrap" Foreground="#7C2D12"/>
        </Border>
        <CheckBox x:Name="ChkShot" Margin="0,14,0,0">
          <TextBlock TextWrapping="Wrap" Text="Include a picture of my screen, so John can see what I see"/>
        </CheckBox>
        <TextBlock Text="The picture shows everything on your screen, so close anything private first. It goes only to John, with your request. This window is hidden while it is taken." Foreground="#4A5568" FontSize="12" TextWrapping="Wrap" Margin="20,2,0,0"/>
        <TextBlock x:Name="TxtHelpError" Text="" Foreground="#B42318" Margin="0,10,0,0" TextWrapping="Wrap"/>
        <StackPanel Orientation="Horizontal" Margin="0,12,0,0">
          <Button x:Name="BtnSend" Content="Send to John" Padding="16,7" Background="White" BorderBrush="#2B6CB0" Foreground="#193661" FontWeight="SemiBold"/>
        </StackPanel>
      </StackPanel>

      <!-- Sent: what happens next -->
      <StackPanel x:Name="PanelSent" Margin="20,14" Visibility="Collapsed">
        <StackPanel Orientation="Horizontal">
          <Border Width="20" Height="20" CornerRadius="10" Background="#1E7B3A" Margin="0,0,10,0">
            <TextBlock x:Name="SymSent" Text="" Foreground="White" FontSize="12" FontWeight="Bold" HorizontalAlignment="Center" VerticalAlignment="Center"/>
          </Border>
          <TextBlock Text="Sent to John" FontSize="19" FontWeight="SemiBold" Foreground="#193661"/>
        </StackPanel>
        <TextBlock x:Name="TxtSentText" TextWrapping="Wrap" Foreground="#2D3748" Margin="0,10,0,0"/>
        <Border x:Name="SentUrgentBox" Background="#FFF7ED" BorderBrush="#B45309" BorderThickness="1" CornerRadius="4" Padding="10" Margin="0,12,0,0" Visibility="Collapsed">
          <TextBlock x:Name="TxtSentUrgent" TextWrapping="Wrap" Foreground="#7C2D12"/>
        </Border>
        <TextBlock x:Name="TxtSentRef" Foreground="#4A5568" FontSize="12" Margin="0,12,0,0" TextWrapping="Wrap"/>
      </StackPanel>

      <!-- Quick fixes: safe things a member can do without John -->
      <StackPanel x:Name="PanelTools" Margin="20,14" Visibility="Collapsed">
        <TextBlock Text="Quick fixes" FontSize="19" FontWeight="SemiBold" Foreground="#193661"/>
        <TextBlock Text="Safe things you can try yourself. None of these can harm your PC or your files." TextWrapping="Wrap" Foreground="#2D3748" Margin="0,6,0,2"/>
        <Border BorderBrush="#E2E8F0" BorderThickness="0,0,0,1" Padding="0,12">
          <StackPanel>
            <DockPanel>
              <Button x:Name="BtnNetCheck" DockPanel.Dock="Right" Content="Check now" Padding="12,6" MinWidth="132" Margin="12,0,0,0" Background="White" BorderBrush="#2B6CB0" Foreground="#193661" VerticalAlignment="Top"/>
              <StackPanel>
                <TextBlock Text="Check my internet" FontWeight="Bold" FontSize="15" Foreground="#193661"/>
                <TextBlock x:Name="TxtNetDesc" Text="Finds out whether the problem is this PC, your router or your broadband." TextWrapping="Wrap" Foreground="#4A5568"/>
              </StackPanel>
            </DockPanel>
            <Border x:Name="NetBox" BorderThickness="1" CornerRadius="4" Padding="10" Margin="0,10,0,0" Visibility="Collapsed">
              <StackPanel>
                <TextBlock x:Name="TxtNetResult" TextWrapping="Wrap"/>
                <Button x:Name="BtnNetAsk" Content="Tell John about this" Padding="12,5" Margin="0,8,0,0" HorizontalAlignment="Left" Background="White" BorderBrush="#2B6CB0" Visibility="Collapsed"/>
              </StackPanel>
            </Border>
          </StackPanel>
        </Border>
        <Border BorderBrush="#E2E8F0" BorderThickness="0,0,0,1" Padding="0,12">
          <StackPanel>
            <DockPanel>
              <Button x:Name="BtnToolRestart" DockPanel.Dock="Right" Content="Restart now" Padding="12,6" MinWidth="132" Margin="12,0,0,0" Background="White" BorderBrush="#2B6CB0" Foreground="#193661" VerticalAlignment="Top"/>
              <StackPanel>
                <TextBlock Text="Restart this PC" FontWeight="Bold" FontSize="15" Foreground="#193661"/>
                <TextBlock x:Name="TxtRestartDesc" Text="Fixes most slow-downs and odd behaviour. Save your work first." TextWrapping="Wrap" Foreground="#4A5568"/>
              </StackPanel>
            </DockPanel>
          </StackPanel>
        </Border>
        <Border BorderBrush="#E2E8F0" BorderThickness="0,0,0,1" Padding="0,12">
          <StackPanel>
            <DockPanel>
              <Button x:Name="BtnFixPrinter" DockPanel.Dock="Right" Content="Fix printer" Padding="12,6" MinWidth="132" Margin="12,0,0,0" Background="White" BorderBrush="#2B6CB0" Foreground="#193661" VerticalAlignment="Top"/>
              <StackPanel>
                <TextBlock Text="Fix my printer" FontWeight="Bold" FontSize="15" Foreground="#193661"/>
                <TextBlock x:Name="TxtPrinter" Text="" TextWrapping="Wrap" Foreground="#4A5568"/>
              </StackPanel>
            </DockPanel>
          </StackPanel>
        </Border>
        <Border BorderBrush="#E2E8F0" BorderThickness="0,0,0,1" Padding="0,12">
          <StackPanel>
            <DockPanel>
              <Button x:Name="BtnStorage" DockPanel.Dock="Right" Content="Open clean-up" Padding="12,6" MinWidth="132" Margin="12,0,0,0" Background="White" BorderBrush="#2B6CB0" Foreground="#193661" VerticalAlignment="Top"/>
              <StackPanel>
                <TextBlock Text="Free up space" FontWeight="Bold" FontSize="15" Foreground="#193661"/>
                <TextBlock x:Name="TxtSpace" Text="" TextWrapping="Wrap" Foreground="#4A5568"/>
              </StackPanel>
            </DockPanel>
          </StackPanel>
        </Border>
        <Border BorderBrush="#E2E8F0" BorderThickness="0,0,0,1" Padding="0,12">
          <StackPanel>
            <DockPanel>
              <Button x:Name="BtnUpdates" DockPanel.Dock="Right" Content="Open updates" Padding="12,6" MinWidth="132" Margin="12,0,0,0" Background="White" BorderBrush="#2B6CB0" Foreground="#193661" VerticalAlignment="Top"/>
              <StackPanel>
                <TextBlock Text="Windows updates" FontWeight="Bold" FontSize="15" Foreground="#193661"/>
                <TextBlock x:Name="TxtUpdatesDesc" Text="See whether Windows has updates waiting to install." TextWrapping="Wrap" Foreground="#4A5568"/>
              </StackPanel>
            </DockPanel>
          </StackPanel>
        </Border>
        <Border BorderBrush="#E2E8F0" BorderThickness="0,0,0,1" Padding="0,12">
          <StackPanel>
            <DockPanel>
              <Button x:Name="BtnCopyPc" DockPanel.Dock="Right" Content="Copy details" Padding="12,6" MinWidth="132" Margin="12,0,0,0" Background="White" BorderBrush="#2B6CB0" Foreground="#193661" VerticalAlignment="Top"/>
              <StackPanel>
                <TextBlock Text="About this PC" FontWeight="Bold" FontSize="15" Foreground="#193661"/>
                <TextBlock x:Name="TxtPcDetails" Text="" TextWrapping="Wrap" Foreground="#4A5568"/>
              </StackPanel>
            </DockPanel>
            <TextBlock x:Name="TxtPcCopied" Text="" Foreground="#1E5E2E" FontSize="12" Margin="0,4,0,0"/>
          </StackPanel>
        </Border>
        <TextBlock Text="Not fixed? Go back and choose Get help from John." Foreground="#4A5568" Margin="0,12,0,0" TextWrapping="Wrap"/>
      </StackPanel>

      <!-- My requests -->
      <StackPanel x:Name="PanelRequests" Margin="20,14" Visibility="Collapsed">
        <TextBlock Text="My requests" FontSize="19" FontWeight="SemiBold" Foreground="#193661"/>
        <Border x:Name="PendingBox" Background="#FFF7ED" BorderBrush="#B45309" BorderThickness="1" CornerRadius="4" Padding="10" Margin="0,10,0,0" Visibility="Collapsed">
          <TextBlock x:Name="TxtPendingNote" TextWrapping="Wrap" Foreground="#7C2D12"/>
        </Border>
        <StackPanel x:Name="RequestsHost" Margin="0,10,0,0"/>
      </StackPanel>
    </Grid>
    </ScrollViewer>
  </DockPanel>
</Window>
'@
$Xaml = $Xaml.Replace('{MARKT}', $MarkT).Replace('{MARKENV}', $MarkEnv)

$Win = [Windows.Markup.XamlReader]::Parse($Xaml)
$app = New-Object Windows.Application     # created early: the -Help path needs it before the tray starts
function G { param([string]$Name) return $Win.FindName($Name) }
$Brush = { param([string]$hex) return (New-Object Windows.Media.SolidColorBrush ([Windows.Media.ColorConverter]::ConvertFromString($hex))) }

# An error in a button or timer must never take the tray down: note it and carry on.
$app.add_DispatcherUnhandledException({
    param($s, $e)
    Write-Log ('Error: ' + $e.Exception.Message)
    $e.Handled = $true
})

# ---- State -----------------------------------------------------------------------------
$script:Panel        = 'home'
$script:S            = [ordered]@{}
$script:Overall      = 'unknown'
$script:HelpKind     = 'help'
$script:HelpOnly     = $false     # true when a -Help launch found the tray already running
$script:Stamp        = ''         # status.ini's time and size when it was last read
$script:Open         = @{}        # check titles the member has opened, kept across refreshes
$script:Asked        = @{}        # one-click requests already sent in this session
$script:Ni           = $null      # the tray icon, once it exists
$script:IconState    = ''

function Show-Panel {
    param([string]$Name)
    $script:Panel = $Name
    foreach ($p in 'Home', 'Before', 'Help', 'Sent', 'Tools', 'Requests') {
        (G "Panel$p").Visibility = if ($p.ToLower() -eq $Name) { 'Visible' } else { 'Collapsed' }
    }
    $isHome = ($Name -eq 'home')
    (G 'FooterHome').Visibility     = if ($isHome) { 'Visible' } else { 'Collapsed' }
    (G 'FooterHomeLeft').Visibility = if ($isHome) { 'Visible' } else { 'Collapsed' }
    (G 'BtnBack').Visibility        = if ($isHome) { 'Collapsed' } else { 'Visible' }
    (G 'BtnBack').Content           = if ($Name -eq 'sent') { 'Done' } else { 'Back' }
}

function Set-Msg {
    param([string]$Name, [string]$Text, [string]$Colour = '#1E5E2E')
    $tb = G $Name
    $tb.Text = $Text
    $tb.Foreground = & $Brush $Colour
}

function Get-Phone { return (Get-Val $script:S 'plan' 'phone' '') }

function Close-Window { if ($script:HelpOnly -or $Preview) { $Win.Close() } else { $Win.Hide() } }
function Go-Back      { if ($script:HelpOnly) { $Win.Close() } else { Show-Panel 'home' } }

# Sits just above the clock, like other tray windows. Preview and help-only windows stay centred.
function Set-WindowPlace {
    if ($Preview -or $script:HelpOnly) { return }
    $wa = [Windows.SystemParameters]::WorkArea
    $Win.Left = [Math]::Max($wa.Left + 8, $wa.Right - $Win.ActualWidth - 12)
    $Win.Top  = [Math]::Max($wa.Top + 8, $wa.Bottom - $Win.ActualHeight - 12)
}

function Open-Link {
    param([string]$Url)
    if (Test-SafeUrl $Url) { try { Start-Process $Url } catch { Write-Log "Could not open $Url" } }
}

# ---- Restart -------------------------------------------------------------------------
function Request-Restart {
    $answer = [Windows.MessageBox]::Show($Win, "Restart this PC now?`n`nSave your work first. Anything that is not saved will be lost.", 'Backed by Technical Merritt', 'YesNo', 'Question')
    if ($answer -ne 'Yes') { return }
    try {
        Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\shutdown.exe') -ArgumentList '/r /t 10 /c "Restarting, as you asked in Backed by Technical Merritt."' -WindowStyle Hidden
        Set-Msg 'TxtNote' 'Restarting in a few seconds.' '#1E5E2E'
    } catch {
        Write-Log ('Restart failed: ' + $_.Exception.Message)
        Set-Msg 'TxtNote' 'That did not work. Use Start, Power, Restart instead.' '#B42318'
    }
}

# ---- Quick fixes -----------------------------------------------------------------------
function Set-NetResult {
    param([string]$State, [string]$Text)
    $st = Get-Style $State
    $tint = switch ($State) { 'alert' { '#FEF2F2' } 'warn' { '#FFF7ED' } 'ok' { '#F0FDF4' } default { '#EEF4FB' } }
    (G 'NetBox').Background = & $Brush $tint
    (G 'NetBox').BorderBrush = & $Brush $st.Fill
    (G 'TxtNetResult').Text = $Text
    (G 'BtnNetAsk').Visibility = if ($State -eq 'alert' -or $State -eq 'warn') { 'Visible' } else { 'Collapsed' }
    (G 'NetBox').Visibility = 'Visible'
}

# Three quick tests: the router, the internet (by number), and looking a website up by name.
function Test-Internet {
    $router = $null
    try {
        foreach ($nic in [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
            if ($nic.OperationalStatus -ne 'Up' -or $nic.NetworkInterfaceType -eq 'Loopback') { continue }
            foreach ($gw in $nic.GetIPProperties().GatewayAddresses) {
                if ($gw.Address -and $gw.Address.AddressFamily -eq 'InterNetwork' -and $gw.Address.ToString() -ne '0.0.0.0') { $router = $gw.Address; break }
            }
            if ($router) { break }
        }
    } catch { }
    $ping = New-Object Net.NetworkInformation.Ping
    $answers = { param($addr) try { return ($ping.Send($addr, 1500).Status -eq 'Success') } catch { return $false } }
    $routerOk = $false
    if ($router) { $routerOk = (& $answers $router) }
    $internetOk = (& $answers '1.1.1.1')
    if (-not $internetOk) { $internetOk = (& $answers '8.8.8.8') }
    $namesOk = $false
    try {
        $look = [Net.Dns]::BeginGetHostAddresses('www.microsoft.com', $null, $null)
        if ($look.AsyncWaitHandle.WaitOne(3000)) { $namesOk = (@([Net.Dns]::EndGetHostAddresses($look)).Count -gt 0) }
    } catch { }
    $ping.Dispose()
    return (Get-InternetVerdict -HasNetwork ([bool]$router) -RouterOk $routerOk -InternetOk $internetOk -NamesOk $namesOk)
}

function Get-PcDetails {
    $lines = @()
    $lines += 'PC name: ' + $env:COMPUTERNAME
    $lines += 'Signed in as: ' + $env:USERNAME
    try {
        $cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
        $lines += 'Windows: ' + (Get-WindowsName ([int]$cv.CurrentBuildNumber) ([string]$cv.DisplayVersion))
    } catch { }
    try {
        $cs = Get-CimInstance Win32_ComputerSystem
        $lines += 'Make and model: ' + (($cs.Manufacturer + ' ' + $cs.Model).Trim())
        $lines += 'Memory: ' + [Math]::Round($cs.TotalPhysicalMemory / 1GB) + ' GB'
    } catch { }
    try {
        $ip = @([Net.Dns]::GetHostAddresses($env:COMPUTERNAME) | Where-Object { $_.AddressFamily -eq 'InterNetwork' })[0]
        if ($ip) { $lines += 'Network address: ' + $ip.ToString() }
    } catch { }
    return ($lines -join "`r`n")
}

function Update-PrinterLine {
    $waiting = Test-Path -LiteralPath (Join-Path $RequestDir 'fix-printer.fix')
    $note = Get-PrinterNote $waiting (Get-Val $script:S 'fixes' 'printer')
    (G 'TxtPrinter').Text = $note.Text
    (G 'BtnFixPrinter').IsEnabled = (-not $waiting)
}

function Open-Tools {
    Update-PrinterLine
    (G 'NetBox').Visibility = 'Collapsed'
    (G 'TxtPcCopied').Text = ''
    try {
        $drive = New-Object IO.DriveInfo ($env:SystemDrive)
        (G 'TxtSpace').Text = (Get-SpaceVerdict $drive.AvailableFreeSpace $drive.TotalSize).Text
    } catch { (G 'TxtSpace').Text = 'Opens the Windows screen that clears out files it no longer needs.' }
    try { (G 'TxtPcDetails').Text = Get-PcDetails } catch { (G 'TxtPcDetails').Text = 'PC name: ' + $env:COMPUTERNAME }
    Show-Panel 'tools'
    if (-not $Win.IsVisible) { $Win.Show(); Set-WindowPlace }
    [void]$Win.Activate()
}

function Open-Settings {
    param([string]$Page)      # a Windows Settings page, such as ms-settings:windowsupdate
    if ($Page -notmatch '^ms-settings:[a-z-]+$') { return }
    try { Start-Process $Page } catch { Write-Log "Could not open $Page" }
}

# ---- One-click requests (Add Backed Up, Add a device) -------------------------------
function Send-Quick {
    param([string]$Key, [string]$Question, [string]$Text)
    if ($script:Asked.ContainsKey($Key)) { Set-Msg 'TxtNote' 'You have already asked. It is with John.' '#1E5E2E'; return }
    $answer = [Windows.MessageBox]::Show($Win, $Question, 'Backed by Technical Merritt', 'YesNo', 'Question')
    if ($answer -ne 'Yes') { return }
    try {
        $ref = Send-Request -Kind 'help' -Urgency 'later' -Text $Text
        $script:Asked[$Key] = $true
        Show-Sent 'help' $ref 'later' $false
    } catch {
        Write-Log ('Request failed: ' + $_.Exception.Message)
        $phone = Get-Phone
        Set-Msg 'TxtNote' ('That could not be sent. Please ring the shop' + $(if ($phone) { " on $phone" } else { '' }) + '.') '#B42318'
    }
}

# ---- Home rows -----------------------------------------------------------------------
function Set-RowOpen {
    param($Row, [bool]$IsOpen)
    $Row.Tag.Detail.Visibility = if ($IsOpen) { 'Visible' } else { 'Collapsed' }
    $Row.Tag.Chev.RenderTransform = New-Object Windows.Media.RotateTransform $(if ($IsOpen) { 90 } else { 0 })
    if ($IsOpen) { $script:Open[$Row.Tag.Item.Title] = $true } else { $script:Open.Remove($Row.Tag.Item.Title) }
}

function New-Row {
    param($Item)
    $style = Get-Style $Item.State
    $border = New-Object Windows.Controls.Border
    $border.BorderBrush = & $Brush '#E2E8F0'
    $border.BorderThickness = '0,0,0,1'
    $border.Padding = '4,10'
    $border.Background = [Windows.Media.Brushes]::Transparent     # so the whole line takes the click
    $border.Cursor = [Windows.Input.Cursors]::Hand
    $border.Focusable = $true

    $grid = New-Object Windows.Controls.Grid
    foreach ($w in @('Auto', '*', 'Auto', 'Auto')) {
        $cd = New-Object Windows.Controls.ColumnDefinition
        $cd.Width = if ($w -eq '*') { New-Object Windows.GridLength 1, ([Windows.GridUnitType]::Star) } else { [Windows.GridLength]::Auto }
        [void]$grid.ColumnDefinitions.Add($cd)
    }

    # Left: a picture of what the check is about
    $pic = New-Object Windows.Shapes.Path
    $pic.Stroke = & $Brush '#193661'; $pic.StrokeThickness = 1.8
    $pic.StrokeStartLineCap = 'Round'; $pic.StrokeEndLineCap = 'Round'; $pic.StrokeLineJoin = 'Round'
    try { $pic.Data = [Windows.Media.Geometry]::Parse((Get-IconPath $Item.Title)) } catch { Write-Log ('Icon failed: ' + $Item.Title) }
    $cv = New-Object Windows.Controls.Canvas
    $cv.Width = 24; $cv.Height = 24
    [void]$cv.Children.Add($pic)
    $vb = New-Object Windows.Controls.Viewbox
    $vb.Width = 28; $vb.Height = 28; $vb.Margin = '0,2,12,0'; $vb.VerticalAlignment = 'Top'
    $vb.Child = $cv
    [Windows.Controls.Grid]::SetColumn($vb, 0)
    [void]$grid.Children.Add($vb)

    $mid = New-Object Windows.Controls.StackPanel
    $t = New-Object Windows.Controls.TextBlock
    $t.Text = $Item.Title; $t.FontWeight = 'Bold'; $t.FontSize = 15; $t.Foreground = & $Brush '#193661'
    $x = New-Object Windows.Controls.TextBlock
    $x.Text = $Item.Text; $x.TextWrapping = 'Wrap'; $x.Foreground = & $Brush '#4A5568'
    $detail = New-Object Windows.Controls.StackPanel
    $detail.Visibility = 'Collapsed'; $detail.Margin = '0,6,0,0'
    $why = Get-Explain $script:S $Item.Title
    $explain = New-Object Windows.Controls.TextBlock
    $explain.TextWrapping = 'Wrap'; $explain.Foreground = & $Brush '#2D3748'
    $explain.Text = if ($why) { $why } elseif ($Item.State -eq 'ok' -or $Item.State -eq 'busy') { 'Nothing for you to do here.' } else { 'Ask John if you would like to know more.' }
    [void]$detail.Children.Add($explain)

    $btns = New-Object Windows.Controls.StackPanel
    $btns.Orientation = 'Horizontal'; $btns.Margin = '0,8,0,0'
    $gap = '0,0,8,0'
    if ($Item.Title -eq 'Storage') {
        $sb = New-Object Windows.Controls.Button
        $sb.Content = 'Free up space'; $sb.Padding = '12,5'; $sb.Margin = $gap
        $sb.Background = [Windows.Media.Brushes]::White; $sb.BorderBrush = & $Brush '#CBD5E0'
        $sb.Add_Click({ Open-Settings 'ms-settings:storagesense' })
        [void]$btns.Children.Add($sb)
    }
    if ($Item.Title -eq 'Restart') {
        $rb = New-Object Windows.Controls.Button
        $rb.Content = 'Restart now'; $rb.Padding = '12,5'; $rb.Margin = $gap
        $rb.Background = [Windows.Media.Brushes]::White; $rb.BorderBrush = & $Brush '#CBD5E0'
        $rb.Add_Click({ Request-Restart })
        [void]$btns.Children.Add($rb)
    }
    $fine = ($Item.State -eq 'ok' -or $Item.State -eq 'busy')
    # Only offer Backed Up to someone who does not have it yet.
    if ($Item.Title -eq 'Backups' -and -not $fine -and $Item.Text -match 'No backup found|OneDrive') {
        # Neutral button, never amber or red: it is an offer, not a warning.
        $add = New-Object Windows.Controls.Button
        $add.Content = 'Add Backed Up'; $add.Padding = '12,5'; $add.Margin = $gap
        $add.Background = [Windows.Media.Brushes]::White; $add.BorderBrush = & $Brush '#CBD5E0'
        $add.Add_Click({
            Send-Quick 'backedup' "Ask John about adding Backed Up to this PC?`n`nBacked Up keeps a copy of your files away from this PC. Your request goes to John as a help request." 'Please add Backed Up to this PC.'
        })
        [void]$btns.Children.Add($add)
    }
    if (-not $fine) {
        $ask = New-Object Windows.Controls.Button
        $ask.Content = 'Tell John about this'; $ask.Padding = '12,5'; $ask.Margin = $gap
        $ask.Background = [Windows.Media.Brushes]::White; $ask.BorderBrush = & $Brush '#2B6CB0'
        $ask.Tag = $Item
        $ask.Add_Click({ param($s, $e) Open-Help 'help' ('About "' + $s.Tag.Title + '": ' + $s.Tag.Text + "`r`n") })
        [void]$btns.Children.Add($ask)
    }
    if ($btns.Children.Count -gt 0) { [void]$detail.Children.Add($btns) }
    [void]$mid.Children.Add($t)
    [void]$mid.Children.Add($x)
    # Storage: a bar showing how full the drive is
    $use = if ($Item.Title -eq 'Storage') { Get-StorageUse $Item.Text } else { -1 }
    if ($use -ge 0) {
        $bar = New-Object Windows.Controls.Grid
        $bar.Height = 10; $bar.Margin = '0,6,0,2'; $bar.MaxWidth = 360; $bar.HorizontalAlignment = 'Left'; $bar.Width = 360
        foreach ($part in @([Math]::Max($use, 1), [Math]::Max(100 - $use, 1))) {
            $cd = New-Object Windows.Controls.ColumnDefinition
            $cd.Width = New-Object Windows.GridLength $part, ([Windows.GridUnitType]::Star)
            [void]$bar.ColumnDefinitions.Add($cd)
        }
        $track = New-Object Windows.Controls.Border
        $track.Background = & $Brush '#E2E8F0'; $track.CornerRadius = '5'
        [Windows.Controls.Grid]::SetColumnSpan($track, 2)
        $fill = New-Object Windows.Controls.Border
        $fill.Background = & $Brush $(if ($Item.State -eq 'ok') { '#2B6CB0' } else { $style.Fill }); $fill.CornerRadius = '5'
        [void]$bar.Children.Add($track)
        [void]$bar.Children.Add($fill)
        $cap = New-Object Windows.Controls.TextBlock
        $cap.Text = "$use% used"; $cap.FontSize = 12; $cap.Foreground = & $Brush '#4A5568'
        [void]$mid.Children.Add($bar)
        [void]$mid.Children.Add($cap)
    }
    [void]$mid.Children.Add($detail)
    [Windows.Controls.Grid]::SetColumn($mid, 1)
    [void]$grid.Children.Add($mid)

    # Right: the result, as a tick, "!" or cross in a coloured circle, with the word beside it
    $result = New-Object Windows.Controls.StackPanel
    $result.Orientation = 'Horizontal'; $result.Margin = '10,2,10,0'; $result.VerticalAlignment = 'Top'
    $dot = New-Object Windows.Controls.Border
    $dot.Width = 22; $dot.Height = 22; $dot.CornerRadius = '11'; $dot.Background = & $Brush $style.Fill
    $dot.Margin = '0,0,7,0'
    $sym = New-Object Windows.Controls.TextBlock
    $sym.Text = $style.Symbol; $sym.Foreground = [Windows.Media.Brushes]::White; $sym.FontWeight = 'Bold'
    $sym.HorizontalAlignment = 'Center'; $sym.VerticalAlignment = 'Center'; $sym.FontSize = 12
    $dot.Child = $sym
    $word = New-Object Windows.Controls.TextBlock
    $word.Text = $style.Word; $word.FontSize = 13; $word.FontWeight = 'SemiBold'
    $word.Foreground = & $Brush $style.Fill; $word.VerticalAlignment = 'Center'
    [void]$result.Children.Add($dot)
    [void]$result.Children.Add($word)
    [Windows.Controls.Grid]::SetColumn($result, 2)
    [void]$grid.Children.Add($result)

    $chev = New-Object Windows.Controls.TextBlock
    $chev.Text = $Sym.Chevron; $chev.FontSize = 20; $chev.Foreground = & $Brush '#4A5568'; $chev.VerticalAlignment = 'Top'
    $chev.RenderTransformOrigin = '0.5,0.6'
    [Windows.Controls.Grid]::SetColumn($chev, 3)
    [void]$grid.Children.Add($chev)

    $border.Child = $grid
    $border.Tag = @{ Detail = $detail; Chev = $chev; Item = $Item }
    $border.Add_MouseLeftButtonUp({
        param($s, $e)
        Set-RowOpen $s ($s.Tag.Detail.Visibility -ne 'Visible')
    })
    $border.Add_KeyDown({
        param($s, $e)
        if ($e.OriginalSource -ne $s) { return }      # a key pressed on a button inside the line
        if ($e.Key -eq [Windows.Input.Key]::Return -or $e.Key -eq [Windows.Input.Key]::Space) {
            Set-RowOpen $s ($s.Tag.Detail.Visibility -ne 'Visible')
            $e.Handled = $true
        }
    })
    if ($script:Open.ContainsKey($Item.Title)) { Set-RowOpen $border $true }
    return $border
}

# One quiet line for everything else that is fine. Click it to see the list.
function New-OtherRow {
    param($Items)
    $border = New-Object Windows.Controls.Border
    $border.Padding = '4,10'; $border.Background = [Windows.Media.Brushes]::Transparent
    $border.Cursor = [Windows.Input.Cursors]::Hand; $border.Focusable = $true
    $outer = New-Object Windows.Controls.StackPanel
    $head = New-Object Windows.Controls.DockPanel
    $chev = New-Object Windows.Controls.TextBlock
    $chev.Text = $Sym.Chevron; $chev.FontSize = 20; $chev.Foreground = & $Brush '#4A5568'
    $chev.RenderTransformOrigin = '0.5,0.6'
    [Windows.Controls.DockPanel]::SetDock($chev, 'Right')
    [void]$head.Children.Add($chev)
    $tick = New-Object Windows.Controls.TextBlock
    $tick.Text = $Sym.Tick; $tick.FontWeight = 'Bold'; $tick.Foreground = & $Brush '#1E7B3A'; $tick.Width = 40
    $tick.TextAlignment = 'Center'; $tick.VerticalAlignment = 'Center'
    [void]$head.Children.Add($tick)
    $label = New-Object Windows.Controls.TextBlock
    $label.Text = Get-OtherLabel @($Items).Count; $label.Foreground = & $Brush '#2D3748'; $label.VerticalAlignment = 'Center'
    [void]$head.Children.Add($label)
    [void]$outer.Children.Add($head)
    $list = New-Object Windows.Controls.StackPanel
    $list.Visibility = 'Collapsed'; $list.Margin = '40,6,0,0'
    foreach ($it in @($Items)) {
        $line = New-Object Windows.Controls.TextBlock
        $line.TextWrapping = 'Wrap'; $line.Margin = '0,3,0,3'; $line.Foreground = & $Brush '#4A5568'
        $name = New-Object Windows.Documents.Run ($it.Title + ': ')
        $name.FontWeight = 'SemiBold'; $name.Foreground = & $Brush '#193661'
        [void]$line.Inlines.Add($name)
        [void]$line.Inlines.Add((New-Object Windows.Documents.Run $it.Text))
        [void]$list.Children.Add($line)
    }
    [void]$outer.Children.Add($list)
    $border.Child = $outer
    $border.Tag = @{ Detail = $list; Chev = $chev; Item = @{ Title = '(other checks)' } }
    $border.Add_MouseLeftButtonUp({ param($s, $e) Set-RowOpen $s ($s.Tag.Detail.Visibility -ne 'Visible') })
    $border.Add_KeyDown({
        param($s, $e)
        if ($e.Key -eq [Windows.Input.Key]::Return -or $e.Key -eq [Windows.Input.Key]::Space) {
            Set-RowOpen $s ($s.Tag.Detail.Visibility -ne 'Visible'); $e.Handled = $true
        }
    })
    if ($script:Open.ContainsKey('(other checks)')) { Set-RowOpen $border $true }
    return $border
}

function Update-Home {
    $ageDays = Get-StatusAgeDays
    $script:Overall = Get-Overall $script:S $ageDays
    (G 'TxtHeadline').Text = Get-Headline $script:S $script:Overall
    $level = switch ($script:Overall) { 'alert' { 'alert' } 'warn' { 'warn' } 'ok' { 'ok' } default { 'info' } }
    $hs = Get-Style $level
    (G 'DotHeadline').Background = & $Brush $hs.Fill
    (G 'SymHeadline').Text = $hs.Symbol
    (G 'TxtSubtitle').Text = Get-Subtitle $script:S

    $checked = Get-Val $script:S 'status' 'updated' ''
    (G 'TxtChecked').Text = if ($checked) { "Last checked $checked" } else { '' }

    $items = Get-Checks $script:S
    $split = Split-Checks $items (Get-CoreTitles $script:S)
    $box = G 'RowsHost'
    $box.Children.Clear()
    foreach ($item in $split.Main) { [void]$box.Children.Add((New-Row $item)) }
    if (@($split.Other).Count -gt 0) { [void]$box.Children.Add((New-OtherRow $split.Other)) }
    (G 'TxtHint').Visibility = if ($items.Count -gt 0) { 'Visible' } else { 'Collapsed' }

    # A plain note when there is nothing to show yet, or when the checks are old
    $info = ''
    if ($items.Count -eq 0) {
        $info = 'Your checks will show here soon after this PC is next online. If this message is still here tomorrow, please tell John.'
    } elseif ($ageDays -ge $StaleDays) {
        $info = "These checks are $ageDays days old, so they may not be right any more. They update by themselves when this PC is online. If they are still old in an hour, please tell John."
    }
    (G 'TxtInfo').Text = $info
    (G 'TxtInfo').Visibility = if ($info) { 'Visible' } else { 'Collapsed' }

    # Message from John (only when script 08 has one)
    $msgText = Get-Val $script:S 'message' 'text' ''
    $msgId   = Get-Val $script:S 'message' 'id' ''
    (G 'AnnounceBox').Visibility = if ($msgId -and $msgText) { 'Visible' } else { 'Collapsed' }
    (G 'TxtAnnounceTitle').Text = Get-Val $script:S 'message' 'title' 'A message from John'
    (G 'TxtAnnounceText').Text = $msgText

    # Restart reminder from script 11
    $nudgeText = Get-Val $script:S 'nudge' 'text' ''
    $nudgeId   = Get-Val $script:S 'nudge' 'id' ''
    (G 'NudgeBox').Visibility = if ($nudgeId -and $nudgeText) { 'Visible' } else { 'Collapsed' }
    (G 'TxtNudgeText').Text = $nudgeText

    $tipsHost = G 'TipsHost'
    $tipsHost.Children.Clear()
    $tips = Get-Numbered $script:S 'tips' 'tip'
    foreach ($tip in $tips) {
        $tt = New-Object Windows.Controls.TextBlock
        $tt.Text = $Sym.Dot + ' ' + $tip; $tt.TextWrapping = 'Wrap'; $tt.Margin = '0,2,0,2'
        [void]$tipsHost.Children.Add($tt)
    }
    (G 'TipsBox').Visibility = if ($tips.Count -gt 0) { 'Visible' } else { 'Collapsed' }

    $devices = Get-Val $script:S 'plan' 'devices' ''
    if ($devices -match '^\d+$' -and [int]$devices -gt 0) {
        (G 'TxtAllowance').Text = "Your membership covers $devices device" + $(if ([int]$devices -eq 1) { '' } else { 's' })
        $dates = @()
        $since = Get-Val $script:S 'plan' 'since' ''
        $renew = Get-Val $script:S 'plan' 'renewal' ''
        if ($since) { $dates += "Member since $since" }
        if ($renew) { $dates += "Renews $renew" }
        (G 'TxtDates').Text = ($dates -join '. ')
        (G 'TxtDates').Visibility = if ($dates.Count -gt 0) { 'Visible' } else { 'Collapsed' }
        (G 'AllowanceBox').Visibility = 'Visible'
    } else { (G 'AllowanceBox').Visibility = 'Collapsed' }
}

function Update-Before {
    $box = G 'BeforeLines'
    $box.Children.Clear()
    foreach ($line in (Get-Numbered $script:S 'beforering' 'line')) {
        $tb = New-Object Windows.Controls.TextBlock
        $tb.Text = $line; $tb.TextWrapping = 'Wrap'; $tb.Margin = '0,0,0,8'
        [void]$box.Children.Add($tb)
    }
    $phone = Get-Phone
    $email = Get-Val $script:S 'plan' 'email' ''
    $parts = @()
    if ($phone) { $parts += "Phone the shop on $phone" }
    if ($email) { $parts += "Email $email" }
    (G 'TxtContact').Text = ($parts -join '. ')
}

function Update-Requests {
    $box = G 'RequestsHost'
    $box.Children.Clear()
    $pending = Get-Pending
    $hist = Get-Numbered $script:S 'history' 'h'

    # Tell the member plainly when something has not got through.
    $late = @($pending | Where-Object { $_.Minutes -ge 30 })
    if ($late.Count -gt 0) {
        $phone = Get-Phone
        (G 'TxtPendingNote').Text = 'A request has not reached John yet. It goes when this PC is online. If it is urgent, ring the shop' + $(if ($phone) { " on $phone" } else { '' }) + '.'
        (G 'PendingBox').Visibility = 'Visible'
    } else { (G 'PendingBox').Visibility = 'Collapsed' }

    if ($pending.Count -eq 0 -and $hist.Count -eq 0) {
        $tb = New-Object Windows.Controls.TextBlock; $tb.Text = 'No requests yet.'; [void]$box.Children.Add($tb); return
    }
    foreach ($p in $pending) {
        $kind = if ($p.Kind -eq 'scam') { 'Is this a scam?' } else { 'Help request' }
        $head = New-Object Windows.Controls.TextBlock
        $head.FontWeight = 'SemiBold'; $head.TextWrapping = 'Wrap'
        $head.Text = "$($p.When)  $kind  (on its way to John)"
        $sum = New-Object Windows.Controls.TextBlock
        $sum.TextWrapping = 'Wrap'; $sum.Margin = '0,0,0,10'; $sum.Foreground = & $Brush '#4A5568'
        $sum.Text = $p.Summary
        [void]$box.Children.Add($head); [void]$box.Children.Add($sum)
    }
    foreach ($h in $hist) {
        $p = $h -split '\|', 4
        if ($p.Count -lt 4) { continue }
        $kind = if ($p[1] -eq 'scam') { 'Is this a scam?' } else { 'Help request' }
        $ticket = if ($p[2]) { "  (with John, ticket $($p[2]))" } else { '  (with John)' }
        $head = New-Object Windows.Controls.TextBlock
        $head.FontWeight = 'SemiBold'; $head.TextWrapping = 'Wrap'
        $head.Text = "$($p[0])  $kind$ticket"
        $sum = New-Object Windows.Controls.TextBlock
        $sum.TextWrapping = 'Wrap'; $sum.Margin = '0,0,0,10'; $sum.Foreground = & $Brush '#4A5568'
        $sum.Text = $p[3]
        [void]$box.Children.Add($head); [void]$box.Children.Add($sum)
    }
}

# Reads status.ini when it has changed. If the file is being rewritten at that moment, the
# last good status stays on screen.
function Load-Status {
    param([switch]$Force)
    $stamp = ''
    if (Test-Path -LiteralPath $StatusFile) {
        try { $f = Get-Item -LiteralPath $StatusFile; $stamp = '{0}|{1}' -f $f.LastWriteTimeUtc.Ticks, $f.Length } catch { }
    }
    if (-not $Force -and $stamp -eq $script:Stamp -and $script:S.Count -gt 0) { return $false }
    $new = Read-Status
    if ($new.Count -eq 0 -and $script:S.Count -gt 0 -and $stamp) { return $false }
    $script:S = $new
    $script:Stamp = $stamp
    Update-Home
    Update-Before
    return $true
}

function Show-Home {
    if (-not $Win.IsVisible) { $script:Open = @{} }      # a fresh open starts with every line closed
    [void](Load-Status -Force)
    Set-Msg 'TxtNote' ''
    Show-Panel 'home'
    $Win.Show()
    if ($Win.WindowState -eq 'Minimized') { $Win.WindowState = 'Normal' }
    Set-WindowPlace
    [void]$Win.Activate()
}

# ---- Help and scam forms ------------------------------------------------------------
function Update-ShopLine {
    $phone = Get-Phone
    if ($script:HelpKind -ne 'scam' -and (G 'RadStop').IsChecked -eq $true) {
        $line = if ($phone) { "If it is stopping you working, ring the shop on $phone now. Do not wait for a reply." } else { 'If it is stopping you working, ring the shop now. Do not wait for a reply.' }
        (G 'TxtShopLine').Text = $line
        (G 'ShopBox').Visibility = 'Visible'
    } else {
        (G 'ShopBox').Visibility = 'Collapsed'
    }
}

function Open-Help {
    param([string]$Kind = 'help', [string]$Prefill = '')
    $script:HelpKind = $Kind
    (G 'TxtMessage').Text = $Prefill
    (G 'TxtHelpError').Text = ''
    (G 'ChkShot').IsChecked = $false
    (G 'RadWait').IsChecked = $false; (G 'RadToday').IsChecked = $false; (G 'RadStop').IsChecked = $false
    $phone = Get-Phone
    if ($Kind -eq 'scam') {
        (G 'TxtHelpTitle').Text = 'Is this a scam?'
        (G 'TxtHelpIntro').Text = 'Not sure about a phone call, an email, a text or something on your screen? Tell John and he will check it for you. You are right to ask.'
        (G 'TxtScamLine').Text = 'Until John has looked: do not click any links, do not install anything, and do not give anyone a code or a password. If someone is connected to this PC right now, switch it off and ring the shop' + $(if ($phone) { " on $phone" } else { '' }) + '.'
        (G 'ScamBox').Visibility = 'Visible'
        (G 'TxtMessageLabel').Text = 'What did they say, or what did they ask you to do?'
        (G 'UrgencyBox').Visibility = 'Collapsed'      # every scam check is treated as "today"
        (G 'RadToday').IsChecked = $true
    } else {
        (G 'TxtHelpTitle').Text = 'Get help from John'
        (G 'TxtHelpIntro').Text = 'Tell John what is going on, in your own words. Your message goes straight to him.'
        (G 'ScamBox').Visibility = 'Collapsed'
        (G 'TxtMessageLabel').Text = 'What is going on?'
        (G 'UrgencyBox').Visibility = 'Visible'
    }
    Update-ShopLine
    Show-Panel 'help'
    if (-not $Win.IsVisible) { $Win.Show(); Set-WindowPlace }
    [void]$Win.Activate()
    [void](G 'TxtMessage').Focus()
    (G 'TxtMessage').CaretIndex = (G 'TxtMessage').Text.Length
}

function Get-Urgency {
    if ((G 'RadWait').IsChecked -eq $true)  { return 'later' }
    if ((G 'RadToday').IsChecked -eq $true) { return 'today' }
    if ((G 'RadStop').IsChecked -eq $true)  { return 'stopping' }
    return ''
}

# A picture of the whole screen (all monitors), saved as a PNG.
function Save-Screenshot {
    param([string]$Path)
    $b = [Windows.Forms.SystemInformation]::VirtualScreen
    $bmp = New-Object Drawing.Bitmap $b.Width, $b.Height
    $g = [Drawing.Graphics]::FromImage($bmp)
    try {
        $g.CopyFromScreen($b.Left, $b.Top, 0, 0, $bmp.Size)
        $bmp.Save($Path, [Drawing.Imaging.ImageFormat]::Png)
    } finally { $g.Dispose(); $bmp.Dispose() }
}

function Show-Sent {
    param([string]$Kind, [string]$Ref, [string]$Urgency, [bool]$WithPicture)
    $phone = Get-Phone
    (G 'SymSent').Text = $Sym.Tick
    $text = 'Your message is on its way. It normally reaches John within 15 minutes, as long as this PC stays on and online. He will get back to you as soon as he can.'
    if ($Kind -eq 'scam') { $text += ' Until then, do not click any links, install anything, or give anyone a code or a password.' }
    if ($WithPicture) { $text += ' A picture of your screen went with it.' }
    (G 'TxtSentText').Text = $text
    if ($Urgency -eq 'stopping' -or $Kind -eq 'scam') {
        $lead = if ($Kind -eq 'scam') { 'Worried right now?' } else { 'Stopping you working?' }
        (G 'TxtSentUrgent').Text = "$lead Ring the shop" + $(if ($phone) { " on $phone" } else { '' }) + '. Do not wait for a reply.'
        (G 'SentUrgentBox').Visibility = 'Visible'
    } else { (G 'SentUrgentBox').Visibility = 'Collapsed' }
    (G 'TxtSentRef').Text = "Your reference is $Ref. You can see this request under My requests."
    Show-Panel 'sent'
}

(G 'RadStop').Add_Checked({ Update-ShopLine })
(G 'RadStop').Add_Unchecked({ Update-ShopLine })
(G 'RadWait').Add_Checked({ Update-ShopLine })
(G 'RadToday').Add_Checked({ Update-ShopLine })

(G 'BtnSend').Add_Click({
    $msg = (G 'TxtMessage').Text.Trim()
    $urg = Get-Urgency
    if (-not $msg) { (G 'TxtHelpError').Text = 'Tell us what is going on, in a sentence or two.'; return }
    if (-not $urg) { (G 'TxtHelpError').Text = 'Choose how urgent it is.'; return }
    $kind = if ($script:HelpKind -eq 'scam') { 'scam' } else { 'help' }
    $wantShot = ((G 'ChkShot').IsChecked -eq $true)
    $capture = $null
    if ($wantShot) {
        # Hide this window first, and give Windows a moment to take it off the screen.
        $capture = { param($path) Save-Screenshot $path }
        $Win.Hide()
        try { [Windows.Forms.Application]::DoEvents() } catch { }
        Start-Sleep -Milliseconds 450
    }
    try {
        $ref = Send-Request -Kind $kind -Urgency $urg -Text $msg -Capture $capture
    } catch {
        Write-Log ('Request failed: ' + $_.Exception.Message)
        if ($wantShot) { $Win.Show() }
        $phone = Get-Phone
        (G 'TxtHelpError').Text = 'That could not be sent. Please ring the shop' + $(if ($phone) { " on $phone" } else { '' }) + '.'
        return
    }
    $gotShot = $false
    if ($wantShot) {
        $gotShot = [bool](@(Get-ChildItem -LiteralPath $RequestDir -Filter ('*-' + $ref.ToLower() + '.png') -File -ErrorAction SilentlyContinue).Count -gt 0)
        $Win.Show(); [void]$Win.Activate()
    }
    (G 'TxtMessage').Text = ''
    Show-Sent $kind $ref $urg $gotShot
})

(G 'BtnHelp').Add_Click({ Update-Before; Show-Panel 'before' })
(G 'BtnAskHelp').Add_Click({ Open-Help 'help' })
(G 'BtnScam').Add_Click({ Open-Help 'scam' })
(G 'BtnScamHome').Add_Click({ Open-Help 'scam' })
(G 'BtnRestartNudge').Add_Click({ Request-Restart })
(G 'BtnAddDevice').Add_Click({
    Send-Quick 'device' "Ask John about adding another device to your membership?`n`nYour request goes to John as a help request." 'Please add a device to my Backed membership.'
})
(G 'BtnMyRequests').Add_Click({ Update-Requests; Show-Panel 'requests' })
(G 'BtnTools').Add_Click({ Open-Tools })
(G 'BtnNetCheck').Add_Click({
    # Show "Checking" first, then run the tests once the screen has caught up.
    Set-NetResult 'info' 'Checking. This takes a few seconds.'
    (G 'BtnNetCheck').IsEnabled = $false
    [void]$Win.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::Background, [Action]{
        try { $v = Test-Internet; Set-NetResult $v.State $v.Text }
        catch { Write-Log ('Internet check: ' + $_.Exception.Message); Set-NetResult 'info' 'The check could not be run. Please ask John.' }
        (G 'BtnNetCheck').IsEnabled = $true
    })
})
(G 'BtnNetAsk').Add_Click({ Open-Help 'help' ('I ran "Check my internet" and it said: ' + (G 'TxtNetResult').Text + "`r`n") })
(G 'BtnToolRestart').Add_Click({ Request-Restart })
(G 'BtnFixPrinter').Add_Click({
    $q = "Clear the print queue on this PC?`n`nAnything waiting to print will be cancelled, so you will need to print it again. Your documents are not touched.`n`nIt happens within 15 minutes."
    if ([Windows.MessageBox]::Show($Win, $q, 'Fix my printer', 'YesNo', 'Question') -ne 'Yes') { return }
    try {
        if (-not (Test-Path -LiteralPath $RequestDir)) { New-Item -ItemType Directory -Path $RequestDir -Force | Out-Null }
        [IO.File]::WriteAllText((Join-Path $RequestDir 'fix-printer.fix'), '')
    } catch {
        Write-Log ('Printer fix: ' + $_.Exception.Message)
        (G 'TxtPrinter').Text = 'That could not be asked for. Please use Get help from John.'
        return
    }
    Update-PrinterLine
})
(G 'BtnStorage').Add_Click({ Open-Settings 'ms-settings:storagesense' })
(G 'BtnUpdates').Add_Click({ Open-Settings 'ms-settings:windowsupdate' })
(G 'BtnCopyPc').Add_Click({
    try { [Windows.Clipboard]::SetText((G 'TxtPcDetails').Text); (G 'TxtPcCopied').Text = 'Copied. You can now paste it into an email or a message.' }
    catch { (G 'TxtPcCopied').Text = 'That could not be copied. Read the details out instead.' }
})
(G 'BtnBack').Add_Click({ Go-Back })
(G 'BtnClose').Add_Click({ Close-Window })
$Win.Add_PreviewKeyDown({
    param($s, $e)
    if ($e.Key -eq [Windows.Input.Key]::Escape) {
        if ($script:Panel -eq 'home') { Close-Window } else { Go-Back }
        $e.Handled = $true
    }
})
$Win.Add_SizeChanged({ if ($Win.IsVisible) { Set-WindowPlace } })

# ---- Logo and tray icon ---------------------------------------------------------------
Add-Type -Namespace TMNative -Name Icons -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern bool DestroyIcon(System.IntPtr hIcon);
[System.Runtime.InteropServices.DllImport("shell32.dll")] public static extern int SetCurrentProcessExplicitAppUserModelID([System.Runtime.InteropServices.MarshalAs(System.Runtime.InteropServices.UnmanagedType.LPWStr)] string AppID);
'@

# Windows names the program behind every pop-up message. Without this it says "Windows
# PowerShell", which looks like a scam. This gives the tray its own name and logo, for this user
# only (no admin rights needed), and tells Windows this process goes by that name.
$AppId = 'TechnicalMerritt.Backed'
function Register-AppName {
    try {
        # One small entry in this user's own part of the registry: the name and logo to show.
        $key = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey("Software\Classes\AppUserModelId\$AppId")
        $key.SetValue('DisplayName', 'Backed by Technical Merritt')
        $ico = Join-Path $DataDir 'backed.ico'
        if (Test-Path -LiteralPath $ico) { $key.SetValue('IconUri', $ico) }
        $key.Close()
    } catch { Write-Log ('App name not registered: ' + $_.Exception.Message) }
    try { [void][TMNative.Icons]::SetCurrentProcessExplicitAppUserModelID($AppId) } catch { Write-Log ('App name not set: ' + $_.Exception.Message) }
}
Register-AppName

# The XML for a Windows pop-up message. Kept apart so it can be tested.
function Get-ToastXml {
    param([string]$Title, [string]$Text)
    $t = [Security.SecurityElement]::Escape(($Title + '').Trim())
    $b = [Security.SecurityElement]::Escape(($Text + '').Trim())
    return "<toast><visual><binding template=`"ToastGeneric`"><text>$t</text><text>$b</text></binding></visual></toast>"
}

# A pop-up by the clock, under the tray's own name. If Windows will not show it that way, the
# old tray balloon is used, so the message is never lost.
function Show-Toast {
    param([string]$Title, [string]$Text)
    try {
        [void][Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]
        [void][Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime]
        $xml = New-Object Windows.Data.Xml.Dom.XmlDocument
        $xml.LoadXml((Get-ToastXml $Title $Text))
        $toast = New-Object Windows.UI.Notifications.ToastNotification $xml
        [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($AppId).Show($toast)
        return
    } catch { Write-Log ('Toast failed, using the tray balloon: ' + $_.Exception.Message) }
    try { $script:Ni.ShowBalloonTip(15000, $Title, $Text, [Windows.Forms.ToolTipIcon]::None) } catch { }
}

# The logo mark as a square picture, drawn from the same paths as the header.
function New-MarkImage {
    param([int]$Size)
    $dv = New-Object Windows.Media.DrawingVisual
    $dc = $dv.RenderOpen()
    $scale = $Size / 432.6
    $dc.PushTransform((New-Object Windows.Media.ScaleTransform $scale, $scale))
    $dc.PushTransform((New-Object Windows.Media.TranslateTransform -ArgumentList @(0.0, -330.6)))     # centres the mark in the square
    $pen = New-Object Windows.Media.Pen ([Windows.Media.Brushes]::Black), 14.2
    $dc.DrawRoundedRectangle((& $Brush '#FF6600'), $pen, (New-Object Windows.Rect 7.82, 355.04, 416.89, 383.71), 45.8, 45.8)
    $dc.DrawGeometry([Windows.Media.Brushes]::Black, $null, [Windows.Media.Geometry]::Parse($MarkT))
    $dc.DrawGeometry([Windows.Media.Brushes]::Black, $null, [Windows.Media.Geometry]::Parse($MarkEnv))
    $dc.Pop(); $dc.Pop()
    $dc.Close()
    $rtb = New-Object Windows.Media.Imaging.RenderTargetBitmap $Size, $Size, 96, 96, ([Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($dv)
    $rtb.Freeze()
    return $rtb
}

$script:MarkBytes = $null     # the 32-pixel mark as PNG bytes, made once
function New-TrayIcon {
    param([System.Drawing.Color]$Dot)
    $bmp = $null
    try {
        if (-not $script:MarkBytes) {
            $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder
            $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create((New-MarkImage 32)))
            $ms = New-Object IO.MemoryStream
            $enc.Save($ms)
            $script:MarkBytes = $ms.ToArray()
            $ms.Dispose()
        }
        $src = New-Object IO.MemoryStream (, $script:MarkBytes)
        $loaded = [Drawing.Image]::FromStream($src)
        $bmp = New-Object Drawing.Bitmap 32, 32
        $g = [Drawing.Graphics]::FromImage($bmp)
        $g.Clear([Drawing.Color]::Transparent)
        $g.DrawImage($loaded, 0, 0, 32, 32)
        $loaded.Dispose(); $src.Dispose()
    } catch {
        # Fallback if the logo cannot be drawn: a plain orange square. The tray still works.
        Write-Log ('Logo icon failed: ' + $_.Exception.Message)
        $bmp = New-Object Drawing.Bitmap 32, 32
        $g = [Drawing.Graphics]::FromImage($bmp)
        $g.Clear([Drawing.Color]::Transparent)
        $g.FillRectangle((New-Object Drawing.SolidBrush ([Drawing.Color]::FromArgb(255, 102, 0))), 1, 3, 30, 26)
    }
    $g.SmoothingMode = [Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.FillEllipse((New-Object Drawing.SolidBrush ([Drawing.Color]::White)), 17, 17, 15, 15)
    $g.FillEllipse((New-Object Drawing.SolidBrush $Dot), 19, 19, 11, 11)
    $h = $bmp.GetHicon()
    $icon = [Drawing.Icon]::FromHandle($h).Clone()
    [TMNative.Icons]::DestroyIcon($h) | Out-Null
    $g.Dispose(); $bmp.Dispose()
    return $icon
}

function Update-TrayIcon {
    if (-not $script:Ni) { return }
    if ($script:IconState -eq $script:Overall) { return }
    $old = $script:Ni.Icon
    $script:Ni.Icon = New-TrayIcon (Get-DotColour $script:Overall)
    $script:Ni.Text = Get-TrayTip $script:Overall
    $script:IconState = $script:Overall
    if ($old) { $old.Dispose() }
}

# A new message from John, or a new restart reminder, is announced by the clock once.
function Show-News {
    if (-not $script:Ni) { return }
    $mid = Get-Val $script:S 'message' 'id' ''
    $mtx = Get-Val $script:S 'message' 'text' ''
    $nid = Get-Val $script:S 'nudge' 'id' ''
    $ntx = Get-Val $script:S 'nudge' 'text' ''
    $title = ''; $text = ''; $key = ''
    if ($mid -and $mtx -and -not (Test-Seen "m:$mid")) {
        $key = "m:$mid"; $title = Get-Val $script:S 'message' 'title' 'A message from John'; $text = $mtx
    } elseif ($nid -and $ntx -and -not (Test-Seen "n:$nid")) {
        $key = "n:$nid"; $title = 'Restart reminder'; $text = $ntx
    }
    if (-not $key) { return }
    if ($text.Length -gt 180) { $text = $text.Substring(0, 177) + '...' }
    Add-Seen $key
    if ($text -notmatch '[.!?]$') { $text += '.' }
    Show-Toast $title ($text + ' Click the Backed icon by the clock to read more.')
}

# ---- Start-up -----------------------------------------------------------------------
$Win.Add_Closing({
    param($s, $e)
    if (-not $Preview -and -not $script:HelpOnly) { $e.Cancel = $true; $Win.Hide() }
})

$app.ShutdownMode = 'OnExplicitShutdown'
$Win.MaxHeight = [Math]::Max(420, [Windows.SystemParameters]::WorkArea.Height - 24)
try { $Win.Icon = New-MarkImage 64 } catch { Write-Log ('Window icon failed: ' + $_.Exception.Message) }

[void](Load-Status -Force)
Show-Panel 'home'

if ($Preview) {
    if ($Help) { Open-Help 'help' }
    $Win.Show()
    [void]$app.Run($Win)
    exit
}

$created = $false
$mutex = New-Object Threading.Mutex($true, 'Local\TM-Backed-Tray-v2', [ref]$created)
if (-not $created) {
    # The tray is already running. The Start-menu "Get help" shortcut (-Help) still gets
    # its own help window, which closes when it is done. Any other launch just exits.
    if (-not $Help) { exit }
    $script:HelpOnly = $true
    $app.ShutdownMode = 'OnMainWindowClose'
    Open-Help 'help'
    [void]$app.Run($Win)
    exit
}

$Win.WindowStartupLocation = 'Manual'

$ni = New-Object Windows.Forms.NotifyIcon
$script:Ni = $ni
Update-TrayIcon
if (-not $ni.Icon) { $ni.Icon = [Drawing.SystemIcons]::Information }
$ni.Visible = $true

# Right-click menu. Links come from status.ini and are only shown when they are https.
$menu = New-Object Windows.Forms.ContextMenuStrip
function Add-MenuItem {
    param([string]$Text, [scriptblock]$Action)
    $mi = New-Object Windows.Forms.ToolStripMenuItem $Text
    $mi.Add_Click($Action)
    [void]$menu.Items.Add($mi)
}
function Build-Menu {
    $menu.Items.Clear()
    Add-MenuItem 'Open Backed' { try { Show-Home } catch { Write-Log $_.Exception.Message } }
    Add-MenuItem 'Get help from John' { try { [void](Load-Status); Open-Help 'help' } catch { Write-Log $_.Exception.Message } }
    Add-MenuItem 'Is this a scam?' { try { [void](Load-Status); Open-Help 'scam' } catch { Write-Log $_.Exception.Message } }
    Add-MenuItem 'Quick fixes' { try { [void](Load-Status); Open-Tools } catch { Write-Log $_.Exception.Message } }
    [void]$menu.Items.Add((New-Object Windows.Forms.ToolStripSeparator))
    $phone = Get-Phone
    if ($phone) { Add-MenuItem "Ring the shop: $phone" { try { [void](Load-Status); Update-Before; Show-Panel 'before'; $Win.Show(); Set-WindowPlace; [void]$Win.Activate() } catch { Write-Log $_.Exception.Message } } }
    if (Get-WhatsAppUrl (Get-Val $script:S 'plan' 'whatsapp' '')) { Add-MenuItem 'Message us on WhatsApp' { Open-Link (Get-WhatsAppUrl (Get-Val $script:S 'plan' 'whatsapp' '')) } }
    if (Test-SafeUrl (Get-Val $script:S 'plan' 'booking' '')) { Add-MenuItem 'Book a visit' { Open-Link (Get-Val $script:S 'plan' 'booking' '') } }
    if (Test-SafeUrl (Get-Val $script:S 'plan' 'website' '')) { Add-MenuItem 'Technical Merritt website' { Open-Link (Get-Val $script:S 'plan' 'website' '') } }
    if (Test-SafeUrl (Get-Val $script:S 'plan' 'portal' '')) { Add-MenuItem 'My account and invoices' { Open-Link (Get-Val $script:S 'plan' 'portal' '') } }
}
Build-Menu
$ni.ContextMenuStrip = $menu

$ni.Add_MouseClick({
    param($s, $e)
    if ($e.Button -eq [Windows.Forms.MouseButtons]::Left) { try { Show-Home } catch { Write-Log $_.Exception.Message } }
})
$ni.Add_BalloonTipClicked({ try { Show-Home } catch { Write-Log $_.Exception.Message } })

# When Syncro delivers a newer BackedTray.ps1, the tray starts itself again with it. The new
# file must be the same on two checks running and must have no syntax errors.
$script:SelfHash  = ''
$script:SelfStamp = [datetime]::MinValue
$script:Candidate = ''
try {
    $script:SelfHash  = (Get-FileHash -LiteralPath $PSCommandPath -Algorithm SHA256).Hash
    $script:SelfStamp = (Get-Item -LiteralPath $PSCommandPath).LastWriteTimeUtc
} catch { }
function Test-NewVersion {
    if (-not $script:SelfHash) { return $false }
    try {
        $f = Get-Item -LiteralPath $PSCommandPath
        if ($f.LastWriteTimeUtc -eq $script:SelfStamp) { return $false }
        $h = (Get-FileHash -LiteralPath $PSCommandPath -Algorithm SHA256).Hash
        if ($h -eq $script:SelfHash) { $script:SelfStamp = $f.LastWriteTimeUtc; $script:Candidate = ''; return $false }
        if ($h -ne $script:Candidate) { $script:Candidate = $h; return $false }
        $tok = $null; $errs = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($PSCommandPath, [ref]$tok, [ref]$errs)
        return ($errs.Count -eq 0)
    } catch { return $false }
}
function Restart-Tray {
    Write-Log 'A newer BackedTray.ps1 was found. Starting it.'
    $script:Ni.Visible = $false
    # Let go of the name completely, so the new copy does not think one is still running.
    try { $mutex.ReleaseMutex() } catch { }
    try { $mutex.Dispose() } catch { }
    Start-Process -FilePath $PsExe -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-Sta', '-WindowStyle', 'Hidden', '-File', ('"' + $PSCommandPath + '"'))
    $app.Shutdown()
}

# Every minute: pick up a new status.ini, the icon colour, and any new message.
$timer = New-Object Windows.Threading.DispatcherTimer
$timer.Interval = [TimeSpan]::FromSeconds(60)
$timer.Add_Tick({
    try {
        if (Load-Status) { Build-Menu }
        elseif ((Get-Overall $script:S (Get-StatusAgeDays)) -ne $script:Overall) { Update-Home }     # the checks have gone out of date
        Update-TrayIcon
        Show-News
        if ($script:Panel -eq 'requests' -and $Win.IsVisible) { Update-Requests }
        if ($script:Panel -eq 'tools' -and $Win.IsVisible) { Update-PrinterLine }
        if (-not $Win.IsVisible -and (Test-NewVersion)) { Restart-Tray }
    } catch { Write-Log ('Timer: ' + $_.Exception.Message) }
})
$timer.Start()

try { Show-News } catch { Write-Log ('News: ' + $_.Exception.Message) }
if ($Help) { Open-Help 'help' }

[void]$app.Run()
$ni.Visible = $false
$ni.Dispose()
