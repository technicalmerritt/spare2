# Logic tests for BackedTray.ps1 and script 08 (live-format version).
#
# Part A loads the real tray functions (status reader, request writer) and checks
# them, plus source-level checks (font, colours, names in the XAML).
# Part B runs the real script 08 in a child PowerShell with stubs for the Syncro module and
# the Windows-only cmdlets. It writes real status.ini and request files, then the tray's own
# reader reads them back. Nothing is sent to Syncro, and nothing is written outside a temp folder.
#
# Run:  pwsh -NoProfile -File tests/logic-tests.ps1      (Windows PowerShell 5.1 also works)
# Exit code 0 = all passed.
#
# NOT covered here (needs Windows): the scheduled task, the Start-menu shortcut, icacls on real
# folders, the WPF window and tray icon, Get-PhysicalDisk / SMART values, real Event Log entries,
# and the real Syncro module. See TEST-CHECKLIST.md.

$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $PSScriptRoot
$tray = Join-Path $here 'tray\BackedTray.ps1'
$s08  = Join-Path $here 'syncro\08-tray-status-and-help.ps1'
$tmp  = Join-Path ([IO.Path]::GetTempPath()) ('backed-tests-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmp | Out-Null
$exe  = (Get-Process -Id $PID).Path
$Utf8NoBom = New-Object System.Text.UTF8Encoding $false
$Unicode   = New-Object System.Text.UnicodeEncoding($false, $true)
$script:pass = 0; $script:fail = 0
function Check {
    param([string]$name, [bool]$ok, [string]$detail = '')
    if ($ok) { $script:pass++; Write-Output "PASS  $name" } else { $script:fail++; Write-Output "FAIL  $name  $detail" }
}

$trayText = [IO.File]::ReadAllText($tray, [Text.Encoding]::UTF8)
$s08Text  = [IO.File]::ReadAllText($s08, [Text.Encoding]::UTF8)

# ============================================================================================
# Part A: tray functions
# ============================================================================================
$Sym = @{ Tick = [string][char]0x2713; Cross = [string][char]0x2715; Bang = '!'; Info = 'i'
          Chevron = [string][char]0x203A; Dash = [string][char]0x2013; Dot = [string][char]0x2022 }
$StatusFile = Join-Path $tmp 'status.ini'
$RequestDir = Join-Path $tmp 'requests'
$UserDir    = Join-Path $tmp 'user'
$LogFile    = Join-Path $UserDir 'tray.log'
$SeenFile   = Join-Path $UserDir 'seen.txt'
# Load the status, request functions from the real tray file (not copies).
$a = $trayText.IndexOf('# ---- Status file'); $b = $trayText.IndexOf('# ---- Window layout')
if ($a -lt 0 -or $b -le $a) { throw 'Could not find the status and request section in BackedTray.ps1' }
Invoke-Expression $trayText.Substring($a, $b - $a)

# --- status.ini in the live format (UTF-16 with BOM, as script 08 writes it)
$ini = @'
[plan]
member=Backed Test Customer
tier=Backed Complete
since=01 Nov 2026
renewal=01 Nov 2027
devices=4
phone=01923 549008
email=help@technicalmerritt.com
portal=https://technicalmerritt.syncromsp.com/portal/x
[status]
overall=warn
updated=13 Dec 2026, 15:46
[checks]
count=2
item1=warn|Backups|OneDrive is signed in, but your folders aren't being backed up yet.
item2=ok|Scam check|No remote-control tools found
[history]
count=2
h1=13 Dec 2026 10:02|help||Printer FAILTEST
h2=12 Dec 2026 09:00|scam|4321|Call from someone claiming to be Microsoft
[message]
id=ab12cd34ef56
title=A message from John
text=We are closed on Monday 21 December.
[nudge]
id=
kind=restart
title=
text=
[tips]
tip1=Hang up on remote-access calls.
[beforering]
line1=Opening hours: Monday to Friday 9am to 5pm.
[explain]
e1=Scam check|We look for remote-control programs.
e2=Backups|A backup is a second copy of your files.
'@
[IO.File]::WriteAllText($StatusFile, $ini, $Unicode)
$st = Read-Status
Check 'reader: UTF-16 status read' ($st.Count -gt 0)
Check 'reader: plan member and tier' ((Get-Val $st 'plan' 'member') -eq 'Backed Test Customer' -and (Get-Val $st 'plan' 'tier') -eq 'Backed Complete')
Check 'reader: plan phone is the shop number' ((Get-Val $st 'plan' 'phone') -eq '01923 549008')
Check 'reader: overall warn' ((Get-Overall $st) -eq 'warn')
Check 'reader: checks parse as state|title|detail' ((Get-Checks $st).Count -eq 2 -and (Get-Checks $st)[0].Title -eq 'Backups' -and (Get-Checks $st)[0].State -eq 'warn')
Check 'reader: apostrophe kept in detail' ((Get-Checks $st)[0].Text -match "aren't")
Check 'reader: history numbered, newest first' ((Get-Numbered $st 'history' 'h')[0] -match '^13 Dec')
Check 'reader: message id and text' ((Get-Val $st 'message' 'id') -eq 'ab12cd34ef56' -and (Get-Val $st 'message' 'text') -match 'closed on Monday')
Check 'reader: empty nudge id means no banner' ((Get-Val $st 'nudge' 'id') -eq '')
Check 'reader: tips and before-you-ring read' ((Get-Numbered $st 'tips' 'tip').Count -eq 1 -and (Get-Numbered $st 'beforering' 'line').Count -eq 1)
Check 'reader: missing file gives empty status' (((Read-Status) -is [System.Collections.IDictionary]) -and ((Get-Overall ([ordered]@{})) -eq 'unknown'))
Check 'headline: warn wording' ((Get-Headline $st 'warn') -eq 'Something needs a look')
Check 'headline: alert wording' ((Get-Headline $st 'alert') -eq 'Action needed on this PC')
Check 'levels: alert is Action needed, warn is Needs a look' ((Get-Style 'alert').Word -eq 'Action needed' -and (Get-Style 'warn').Word -eq 'Needs a look')
Check 'levels: warn fill is amber #B45309' ((Get-Style 'warn').Fill -eq '#B45309')
Check 'levels: alert fill is red #B42318' ((Get-Style 'alert').Fill -eq '#B42318')
Check 'headline: no status yet says Still setting up' ((Get-Headline $st 'unknown') -eq 'Still setting up')

# --- subtitle, order, explanations, links
Check 'subtitle: tier that already says Backed is not doubled' ((Get-Subtitle $st) -eq ('Backed Complete membership ' + [char]0x2013 + ' Backed Test Customer'))
$stShort = [ordered]@{ plan = [ordered]@{ tier = 'Home'; member = '' } }
Check 'subtitle: short tier gets Backed in front' ((Get-Subtitle $stShort) -eq 'Backed Home membership')
Check 'subtitle: no tier still reads well' ((Get-Subtitle ([ordered]@{})) -eq 'Backed membership')
$mixed = @(
    [pscustomobject]@{ State = 'ok';    Title = 'A'; Text = '' }
    [pscustomobject]@{ State = 'warn';  Title = 'B'; Text = '' }
    [pscustomobject]@{ State = 'ok';    Title = 'C'; Text = '' }
    [pscustomobject]@{ State = 'alert'; Title = 'D'; Text = '' }
    [pscustomobject]@{ State = 'warn';  Title = 'E'; Text = '' }
)
Check 'order: problems first, order kept inside each level' (((Sort-Checks $mixed) | ForEach-Object Title) -join '' -eq 'DBEAC')
Check 'order: an empty list stays empty' ((Sort-Checks @()).Count -eq 0)
Check 'explain: text found by the line title' ((Get-Explain $st 'Backups') -eq 'A backup is a second copy of your files.')
Check 'explain: unknown title gives nothing' ((Get-Explain $st 'Nope') -eq '')
$titles08 = [regex]::Matches($s08Text, "Add-Check (?:'\w+'|\$\w+(?:\.\w+)?)\s+'([^']+)'") | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique
$noIcon = @($titles08 | Where-Object { -not $Icons.ContainsKey($_) })
Check 'icons: every line script 08 can write has its own picture' ($titles08.Count -ge 11 -and $titles08 -contains 'Antivirus' -and $titles08 -contains 'Storage' -and $noIcon.Count -eq 0) ($noIcon -join ', ')
Check 'icons: an unknown title still gets a picture' ((Get-IconPath 'Something new') -match '^M')
Check 'icons: paths use only drawing letters and numbers' (@($Icons.Values | Where-Object { $_ -notmatch '^[MLHVCAZ0-9. ]+$' }).Count -eq 0)
Check 'tray tip: every state fits the 63-character limit' (@('alert', 'warn', 'ok', 'unknown' | Where-Object { (Get-TrayTip $_).Length -gt 63 }).Count -eq 0)
Check 'links: https is allowed' (Test-SafeUrl 'https://technicalmerritt.com/book?x=1')
Check 'links: http, files and commands are refused' (-not (Test-SafeUrl 'http://example.com') -and -not (Test-SafeUrl 'file:///C:/notes.txt') -and -not (Test-SafeUrl 'https://a.com/" extra words') -and -not (Test-SafeUrl 'C:\Temp\notes.txt') -and -not (Test-SafeUrl ''))
Check 'links: UK mobile becomes a WhatsApp link' ((Get-WhatsAppUrl '07700 900123') -eq 'https://wa.me/447700900123' -and (Get-WhatsAppUrl '+44 7700 900123') -eq 'https://wa.me/447700900123')
Check 'links: blank or odd WhatsApp number gives no link' ((Get-WhatsAppUrl '') -eq '' -and (Get-WhatsAppUrl 'ring us') -eq '')

# --- quick fixes: the wording for each result
Check 'internet: all working is OK' ((Get-InternetVerdict $true $true $true $true).State -eq 'ok')
Check 'internet: no network at all points at Wi-Fi' ((Get-InternetVerdict $false $false $false $false).Text -match 'not connected to Wi-Fi')
Check 'internet: router answers but internet down points at the router and provider' ((Get-InternetVerdict $true $true $false $false).Text -match 'internet is down' -and (Get-InternetVerdict $true $true $false $false).State -eq 'alert')
Check 'internet: router not answering says so' ((Get-InternetVerdict $true $false $false $false).Text -match 'cannot reach your router')
Check 'internet: connected but names fail suggests a restart' ((Get-InternetVerdict $true $true $true $false).State -eq 'warn' -and (Get-InternetVerdict $true $true $true $false).Text -match 'Restart this PC')
Check 'internet: a router that ignores the test is fine when the internet works' ((Get-InternetVerdict $true $false $true $true).State -eq 'ok')
Check 'space: plenty free is OK' ((Get-SpaceVerdict 120GB 476GB).State -eq 'ok' -and (Get-SpaceVerdict 120GB 476GB).Text -match '^120 GB free of 476 GB\.')
Check 'space: under 10 GB free warns' ((Get-SpaceVerdict 6GB 238GB).State -eq 'warn')
Check 'space: under 8 percent free warns on a big drive' ((Get-SpaceVerdict 60GB 1000GB).State -eq 'warn')
Check 'space: unreadable drive does not crash' ((Get-SpaceVerdict 0 0).State -eq 'info')
Check 'windows name: build 22631 is Windows 11, 19045 is Windows 10' ((Get-WindowsName 22631 '23H2') -eq 'Windows 11 (23H2)' -and (Get-WindowsName 19045) -eq 'Windows 10')
Check 'quick fixes: only Windows Settings pages can be opened' ($trayText -match "notmatch '\^ms-settings:\[a-z-\]\+\$'")
Check 'quick fixes: nothing is deleted or changed by the tray' ($trayText -notmatch 'Remove-Item -Recurse|Clear-RecycleBin|cleanmgr|Stop-Service|Set-ItemProperty|reg(\.exe)? add')

# --- plain-text conversion for requests
$fancy = 'Caf' + [char]0x00E9 + ' bill ' + [char]0x00A3 + '50 ' + [char]0x201C + 'urgent' + [char]0x201D + ' it' + [char]0x2019 + 's ' + [char]0x2013 + ' ok' + [char]0x2026
Check 'ascii: pound, accents and curly quotes become readable text' ((Convert-ToAscii $fancy) -eq 'Cafe bill GBP 50 "urgent" it''s - ok...') (Convert-ToAscii $fancy)

# --- announcements are remembered per user
Check 'seen: a new id has not been seen' (-not (Test-Seen 'm:abc'))
Add-Seen 'm:abc'
Check 'seen: after it is announced it is remembered' ((Test-Seen 'm:abc') -and -not (Test-Seen 'm:other'))

# --- request file, written by the tray and read by script 08's rules
$id = Send-Request -Kind 'help' -Urgency 'stopping' -Text ("Printer won't print " + [char]0x00E9 + "`tplease`r`nhelp")
$files = @(Get-ChildItem $RequestDir -Filter 'help-*.txt')
Check 'request: one help-*.txt written, no tmp left' ($files.Count -eq 1 -and -not (Get-ChildItem $RequestDir -Filter '*.tmp'))
$body = [IO.File]::ReadAllText($files[0].FullName, [Text.Encoding]::UTF8)
Check 'request: Urgent yes header for stopping work' ($body -match '(?m)^Urgent: yes')
Check 'request: --- separator present' ($body -match '(?m)^---\s*$')
$own = ($body -split "(?m)^---\s*$", 2)[-1].Trim()
Check 'request: non-ASCII and tabs replaced, newlines kept' ($own -notmatch '[^\x20-\x7E\r\n]' -and $own -match "Printer won't print")
$scamId = Send-Request -Kind 'scam' -Urgency 'today' -Text 'Someone rang about a refund'
$scam = @(Get-ChildItem $RequestDir -Filter 'scam-*.txt')
Check 'request: scam- prefix for scam reports' ($scam.Count -eq 1)
Check 'request: non-urgent says Urgent: no' ([IO.File]::ReadAllText($scam[0].FullName) -match '(?m)^Urgent: no')
Check 'request: script 08 reads urgent flag the same way' ((([IO.File]::ReadAllText($files[0].FullName)) -match '(?m)^Urgent: yes'))
Check 'request: script 08 scam test matches file name' ($scam[0].Name -like 'scam-*')
Check 'request: reference is in the file, so John can see it on the ticket' ($body -match "(?m)^Reference: $id\s*$" -and $files[0].Name -like "*-$($id.ToLower()).txt")
Check 'request: no picture unless asked' ($body -match '(?m)^Screenshot: no')

# waiting list (what My requests shows before script 08 has collected them)
$pend = Get-Pending
Check 'pending: both waiting requests listed with kind and first line' ($pend.Count -eq 2 -and @($pend | Where-Object Kind -eq 'scam').Count -eq 1 -and @($pend | Where-Object { $_.Summary -eq 'Someone rang about a refund' }).Count -eq 1)
Check 'pending: summary is the member''s first line, not a header' (@($pend | Where-Object { $_.Summary -match '^(Urgent|Sent|Reference)' }).Count -eq 0)

# screenshot: the picture is written first, with the same name as the request
$shotRef = Send-Request -Kind 'help' -Urgency 'today' -Text 'With a picture' -Capture { param($path) [IO.File]::WriteAllBytes($path, [byte[]](1, 2, 3)) }
$shotTxt = @(Get-ChildItem $RequestDir -Filter ("*-" + $shotRef.ToLower() + ".txt"))
Check 'screenshot: png has the same name as the txt (what script 08 looks for)' ($shotTxt.Count -eq 1 -and (Test-Path ([IO.Path]::ChangeExtension($shotTxt[0].FullName, '.png'))))
Check 'screenshot: request says a picture went with it' ([IO.File]::ReadAllText($shotTxt[0].FullName) -match '(?m)^Screenshot: yes')
$failRef = Send-Request -Kind 'help' -Urgency 'today' -Text 'Picture fails' -Capture { param($path) throw 'no screen' }
$failTxt = @(Get-ChildItem $RequestDir -Filter ("*-" + $failRef.ToLower() + ".txt"))
Check 'screenshot: if the picture fails the request still goes, without one' ($failTxt.Count -eq 1 -and [IO.File]::ReadAllText($failTxt[0].FullName) -match '(?m)^Screenshot: no' -and -not (Test-Path ([IO.Path]::ChangeExtension($failTxt[0].FullName, '.png'))))

# --- no PIN and no technician mode: the tray has neither, and script 08 writes no pin file
Check 'no pin: tray has no PIN code or PIN file' ($trayText -notmatch 'Test-Pin|pin\.json|PasswordBox')
Check 'no pin: script 08 has no PinConfig' ($s08Text -notmatch 'PinConfig|pin\.json')
Check 'no technician: tray has no technician panel or script buttons' ($trayText -notmatch 'PanelTech|PanelPin|BtnRunScript|BtnToolset|BtnPortal|TechRows')
Check 'no technician: script 08 has no technician section' ($s08Text -notmatch '\[technician\]|Add-Tech')

# --- source-level checks on the tray
Check 'font: Segoe UI set on the window' ($trayText -match 'FontFamily="Segoe UI"')
Check 'font: DM Sans not referenced' ($trayText -notmatch 'DM Sans')
Check 'start: one WPF Application created' (([regex]::Matches($trayText, 'New-Object Windows\.Application')).Count -eq 1)
Check 'start: -Help switch declared' ($trayText -match 'param\(\[switch\]\$Preview, \[switch\]\$Help\)')
Check 'start: a second -Help launch gets its own window, other launches exit' ($trayText -match 'if \(-not \$Help\) \{ exit \}')
Check 'no $TraySourceDir placeholder in tray or script 08' (($trayText + $s08Text) -notmatch 'TraySourceDir')
Check 'no Syncro API key used in tray or script 08' (($trayText + $s08Text) -notmatch '(?i)api[_ ]?key|X-Api-Key|\$ApiKey')
$trayCode = @($trayText -split "`n" | Where-Object { $_ -notmatch '^\s*#' -and $_ -match 'Syncro' })
Check 'wording: members never see the word Syncro' ($trayCode.Count -eq 0) ($trayCode -join ' / ')
Check 'logo: header draws the Technical Merritt mark, not a TM placeholder' ($trayText -match 'Data="\{MARKT\}"' -and $trayText -match '\$MarkEnv\s+=' -and $trayText -notmatch 'Text="TM"' -and $trayText -notmatch "DrawString\('TM'")
Check 'logo: brand orange #FF6600 used' ($trayText -match 'Fill="#FF6600"')
Check 'restart: the Restart line and the reminder both offer Restart now' (([regex]::Matches($trayText, 'Request-Restart')).Count -ge 3 -and $trayText -match 'shutdown\.exe')
Check 'safety: errors are caught, not fatal' ($trayText -match 'add_DispatcherUnhandledException')
Check 'layout: long lists scroll instead of running off the screen' ($trayText -match '<ScrollViewer' -and $trayText -match '\$Win\.MaxHeight')
# the window layout must be well-formed XML with the logo paths filled in
$xa = $trayText.IndexOf("`$Xaml = @'") ; $xb = $trayText.IndexOf("`n'@", $xa)
$xamlText = $trayText.Substring($xa + 10, $xb - $xa - 10).Replace('{MARKT}', 'M 0 0').Replace('{MARKENV}', 'M 0 0')
$xmlOk = $true; try { [void][xml]$xamlText } catch { $xmlOk = $false }
Check 'xaml: the window layout is well-formed' $xmlOk

# every x:Name used in code exists in the XAML
$xamlNames = [regex]::Matches($trayText, 'x:Name="([A-Za-z0-9]+)"') | ForEach-Object { $_.Groups[1].Value }
$codeNames = [regex]::Matches($trayText, "\(G '([A-Za-z0-9]+)'\)") | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique
$missing = @($codeNames | Where-Object { $_ -notin $xamlNames })
Check 'xaml: every (G name) exists in the window' ($missing.Count -eq 0) ("missing: " + ($missing -join ', '))

# both files ASCII-only (Windows PowerShell 5.1 reads UTF-8 without BOM as ANSI)
Check 'ascii: BackedTray.ps1 is ASCII only' (-not ([regex]::IsMatch($trayText, '[^\x00-\x7F]')))
Check 'ascii: script 08 is ASCII only' (-not ([regex]::IsMatch($s08Text, '[^\x00-\x7F]')))

# ============================================================================================
# Part B: script 08 run end to end, with stubs
# ============================================================================================
$stubs = @'
# ---- stubs: no Syncro, no Windows-only cmdlets. Every call is logged to $env:BT_LOG.
function Log([string]$s) { Add-Content -LiteralPath $env:BT_LOG -Value $s -Encoding UTF8 }
function Import-Module { param($Name, $WarningAction) Log 'IMPORT|module' }
function Get-CimInstance {
    param([string]$ClassName, [string]$Namespace, [string]$Filter, $ErrorAction)
    switch ($ClassName) {
        'Win32_OperatingSystem' { return [pscustomobject]@{ LastBootUpTime = [datetime]$env:BT_BOOT } }
        'AntiVirusProduct' { return @(
            [pscustomobject]@{ displayName = 'Microsoft Defender'; productState = 266240 }   # 0x41000, active bit set
            [pscustomobject]@{ displayName = 'Old AV';              productState = 262144 }   # 0x40000, not active
        ) }
        default { return @() }
    }
}
function Get-PhysicalDisk { param($ErrorAction) [pscustomobject]@{ FriendlyName = 'NVMe Test SSD'; HealthStatus = 'Healthy' } }
function Get-StorageReliabilityCounter {
    param($ErrorAction)
    process { [pscustomobject]@{ Wear = 85; Temperature = 41 } }
}
function Get-WinEvent {
    param($FilterHashtable, $ErrorAction)
    if ($FilterHashtable.Id -eq 1001) { return @([pscustomobject]@{ Message = 'The computer has rebooted from a bugcheck. The bugcheck was: 0x0000003b (0x1, 0x2, 0x3, 0x4).'; TimeCreated = (Get-Date).AddDays(-3) }) }
    if ($FilterHashtable.Id -eq 41)   { return @([pscustomobject]@{ Message = 'Kernel-Power'; TimeCreated = (Get-Date).AddDays(-3) }) }
    return @()
}
function Get-NetRoute { param($DestinationPrefix, $ErrorAction) [pscustomobject]@{ NextHop = '192.168.1.1'; RouteMetric = 25 } }
function Test-Connection { param($ComputerName, $Count, [switch]$Quiet, $ErrorAction) $true }
function Resolve-DnsName { param($Name, $Type, [switch]$DnsOnly, $ErrorAction) [pscustomobject]@{ Name = $Name } }
function Log-Activity { param($Message, $EventName) Log "ACTIVITY|$Message" }
function Rmm-Alert { param($Category, $Body) Log ("ALERT|$Category|" + ($Body -split "`n")[0]) }
function Upload-File { param($FilePath) Log "UPLOAD|$([IO.Path]::GetFileName($FilePath))" }
function Set-Asset-Field { param($Name, $Value) Log "ASSET|$Name|$Value" }
function Create-Syncro-Ticket {
    param($Subject, $IssueType, $Status)
    Log "TICKET|$Subject|$IssueType|$Status"
    if ($Subject -match 'FAILTEST') { throw 'simulated Syncro failure' }
    return [pscustomobject]@{ ticket = [pscustomobject]@{ id = 555; number = 4321 } }
}
function Create-Syncro-Ticket-Comment {
    param($TicketIdOrNumber, $Subject, $Body, $Hidden, $DoNotEmail)
    Log "COMMENT|$TicketIdOrNumber|$Subject|$Hidden|$DoNotEmail"
    if ($Body -match 'COMMENTFAIL') { throw 'simulated comment failure' }
}
function Stop-Service { param($Name, [switch]$Force, $ErrorAction) Log "SVCSTOP|$Name"; if ($env:BT_SVCFAIL) { throw 'simulated service failure' } }
function Start-Service { param($Name, $ErrorAction) Log "SVCSTART|$Name" }
function icacls.exe { Log ('ICACLS|' + ($args -join ' ')) }

# ---- the 15 platform variables, from the environment for this test run
$RemoteTools = $env:BT_REMOTE;  $Backup = $env:BT_BACKUP;   $LastUpdate = $env:BT_UPDATE
$Win11 = $env:BT_WIN11;         $DriveHealth = $env:BT_DRIVE; $BitLocker = $env:BT_BITLOCKER
$Battery = $env:BT_BATTERY;     $Snapshot = ''; $Message = $env:BT_MESSAGE
$Tier = $env:BT_TIER;           $Since = '01 Nov 2026'; $Renewal = '01 Nov 2027'
$Devices = $env:BT_DEVICES;     $MemberName = 'Backed Test Customer'
$PortalLink = 'https://technicalmerritt.syncromsp.com/portal/x'
$CometBackup = $env:BT_COMET
'@

function Invoke-Script08 {
    param([string]$Name, [hashtable]$Vars, [scriptblock]$Setup)
    $dir = Join-Path $tmp $Name
    $data = Join-Path $dir 'Backed'
    New-Item -ItemType Directory -Path $data -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $data 'requests') -Force | Out-Null
    & $Setup $data
    $env:BT_DATA = $data
    $env:BT_LOG = Join-Path $dir 'calls.log'
    # Redirect the script's Windows folders through test-only variables. Do NOT override
    # $env:SystemRoot itself: on Windows, powershell.exe will not start without it.
    $env:BT_PF = Join-Path $dir 'pf'
    $env:BT_SYSROOT = Join-Path $dir 'win'
    foreach ($k in $Vars.Keys) { Set-Item -Path ("env:BT_" + $k) -Value ([string]$Vars[$k]) }
    $text = $s08Text.Replace("'C:\ProgramData\TechnicalMerritt\Backed'", '$env:BT_DATA')
    $text = $text.Replace('$env:ProgramFiles', '$env:BT_PF').Replace('$env:SystemRoot', '$env:BT_SYSROOT')
    $wrapper = Join-Path $dir 'run08.ps1'
    [IO.File]::WriteAllText($wrapper, ($stubs + "`r`n" + $text), $Utf8NoBom)
    $out = & $exe -NoProfile -ExecutionPolicy Bypass -File $wrapper 2>&1
    return [pscustomobject]@{ Dir = $dir; Data = $data; Log = $env:BT_LOG; Output = ($out -join "`n") }
}

$defaultVars = @{
    REMOTE = 'None'; UPDATE = 'Up to date (last installed 19 days ago)'; WIN11 = 'Already on Windows 11'
    DRIVE = 'Healthy'; BITLOCKER = 'Not encrypted (normal for many home PCs)'; BATTERY = '97%'
    MESSAGE = 'We are closed on Monday 21 December.'; TIER = 'Backed Complete'; DEVICES = '4'
}

# Main scenario: the screenshot values, plus a mix of requests
$env:BT_BOOT = (Get-Date).AddDays(-20).ToString('o')
$main = Invoke-Script08 -Name 'main' -Vars ($defaultVars + @{ BACKUP = "OneDrive is signed in, but your folders aren't being backed up yet." }) -Setup {
    param($data)
    $req = Join-Path $data 'requests'
    $f1 = Join-Path $req 'help-20261213-100000-aaaaaa.txt'
    [IO.File]::WriteAllText($f1, "Urgent: yes`r`nUrgency: It's stopping me working`r`nSent: 13 Dec 2026 10:00`r`n---`r`nPrinter will not print. I need it today.`r`n", $Utf8NoBom)
    [IO.File]::WriteAllText([IO.Path]::ChangeExtension($f1, '.png'), 'PNGDATA', $Utf8NoBom)
    (Get-Item $f1).LastWriteTime = (Get-Date).AddDays(-1).Date.AddHours(9)
    $f2 = Join-Path $req 'scam-20261213-100100-bbbbbb.txt'
    [IO.File]::WriteAllText($f2, "Urgent: no`r`nUrgency: Today please`r`nSent: 13 Dec 2026 10:01`r`n---`r`nSomeone rang saying they are from Microsoft.`r`n", $Utf8NoBom)
    (Get-Item $f2).LastWriteTime = (Get-Date).AddDays(-1).Date.AddHours(9).AddMinutes(1)
    $f3 = Join-Path $req 'help-20261213-100200-cccccc.txt'
    [IO.File]::WriteAllText($f3, "Urgent: no`r`nUrgency: Not stated`r`nSent: 13 Dec 2026 10:02`r`n---`r`nFAILTEST please check the backup`r`n", $Utf8NoBom)
    (Get-Item $f3).LastWriteTime = (Get-Date).AddDays(-1).Date.AddHours(9).AddMinutes(2)
    [IO.File]::WriteAllText((Join-Path $req 'notes.doc'), 'not a request', $Utf8NoBom)
    $health = Join-Path $data 'health'
    New-Item -ItemType Directory -Path $health -Force | Out-Null
    $nudgeAt = (Get-Date).AddDays(-2).ToString('o')
    [IO.File]::WriteAllText((Join-Path $health 'restart.json'),
        ('{{"days":20,"nudgeId":"n1","nudgeTitle":"Restart reminder","nudgeText":"Please restart your PC this week.","nudgeAt":"{0}"}}' -f $nudgeAt), $Utf8NoBom)
    [IO.File]::WriteAllText((Join-Path $health 'weekly.json'),
        '{"drive":{"wearPct":62,"hot":false},"internet":{"state":"ok"},"wifi":{"state":"none"},"broadband":{"downMbps":8,"upMbps":1}}', $Utf8NoBom)
}

Check 'run08: main scenario finished without an error' ($main.Output -match 'Tray status: warn') $main.Output
$mStatus = Join-Path $main.Data 'status.ini'
$bom = [IO.File]::ReadAllBytes($mStatus)[0..1] -join ','
Check 'run08: status.ini written as UTF-16 with BOM' ($bom -eq '255,254')
# read the file the script wrote, not the test's own fixture
$StatusFile = $mStatus
$r = Read-Status
Check 'run08: overall is warn' ((Get-Overall $r) -eq 'warn') ("overall=" + (Get-Val $r 'status' 'overall'))
Check 'run08: no alert on this PC' (@((Get-Checks $r) | Where-Object State -eq 'alert').Count -eq 0)
$chk = @{}; foreach ($c in (Get-Checks $r)) { $chk[$c.Title] = $c }
Check 'run08: scam check ok' ($chk['Scam check'].State -eq 'ok')
Check 'run08: backups warn on the screenshot wording' ($chk['Backups'].State -eq 'warn')
Check 'run08: security updates ok at 19 days' ($chk['Security updates'].State -eq 'ok')
Check 'run08: windows 11 ok' ($chk['Windows'].State -eq 'ok')
Check 'run08: hard drive, wear and heat are one line; 62% wear needs a look' ($chk['Hard drive'].State -eq 'warn' -and $chk['Hard drive'].Text -eq '62% of its working life used.' -and -not $chk.ContainsKey('Drive life') -and -not $chk.ContainsKey('Cooling')) $chk['Hard drive'].Text
Check 'run08: encryption ok when not encrypted' ($chk['Encryption'].State -eq 'ok')
Check 'run08: battery 97% ok' ($chk['Battery'].State -eq 'ok' -and $chk['Battery'].Text -eq '97% of original capacity')
Check 'run08: restart warns at 20 days (live boot time)' ($chk['Restart'].State -eq 'warn')
Check 'run08: antivirus line names the product that is switched on' ($chk['Antivirus'].State -eq 'ok' -and $chk['Antivirus'].Text -eq 'Microsoft Defender is on and up to date') $chk['Antivirus'].Text
Check 'run08: storage line carries free and total for the bar' ($chk['Storage'].Text -match '\d+ GB free of \d+ GB' -and (Get-StorageUse $chk['Storage'].Text) -ge 0) $chk['Storage'].Text
Check 'run08: always-shown list is sent to the tray' ((Get-CoreTitles $r) -join ',' -eq 'Scam check,Antivirus,Backups,Security updates,Storage,Restart')
Check 'run08: broadband warns when slow' ($chk['Broadband'].State -eq 'warn' -and $chk['Broadband'].Text -match '8 Mbps')
Check 'run08: internet settings are part of the scam check, not a line of their own' (-not $chk.ContainsKey('Internet settings') -and $chk['Scam check'].Text -eq 'No remote-control tools found, and no signs of tampering') $chk['Scam check'].Text
Check 'run08: plan block carries member, tier and shop phone' ((Get-Val $r 'plan' 'member') -eq 'Backed Test Customer' -and (Get-Val $r 'plan' 'tier') -eq 'Backed Complete' -and (Get-Val $r 'plan' 'phone') -eq '01923 549008')
Check 'run08: portal link carried through' ((Get-Val $r 'plan' 'portal') -eq 'https://technicalmerritt.syncromsp.com/portal/x')
Check 'run08: message id and text' ((Get-Val $r 'message' 'id') -match '^[0-9A-F]{12}$' -and (Get-Val $r 'message' 'text') -match 'Monday 21 December')
Check 'run08: nudge banner shown while the PC has not restarted' ((Get-Val $r 'nudge' 'id') -eq 'n1' -and (Get-Val $r 'nudge' 'text') -match 'restart')
Check 'run08: tips written' ((Get-Numbered $r 'tips' 'tip').Count -eq 2)
Check 'run08: before-you-ring fills in tier and devices' ((Get-Val $r 'beforering' 'line2') -eq 'Your membership: Backed Complete. It covers 4 PCs.')
Check 'run08: status has no technician section' (-not $r.Contains('technician'))
Check 'run08: every line a member can see has an explanation' (@((Get-Checks $r) | Where-Object { -not (Get-Explain $r $_.Title) }).Count -eq 0) (((Get-Checks $r) | Where-Object { -not (Get-Explain $r $_.Title) } | ForEach-Object Title) -join ', ')
$ico = [IO.File]::ReadAllBytes((Join-Path $main.Data 'backed.ico'))
Check 'run08: logo icon written for the Start-menu shortcut (valid .ico, 4 sizes)' ($ico.Length -gt 500 -and ($ico[0..5] -join ',') -eq '0,0,1,0,4,0')
Check 'run08: no pin file written' (-not (Test-Path (Join-Path $main.Data 'pin.json')))
# script 13 (on-demand technician checks, run from Syncro): parses, and only reads
$s13 = [IO.File]::ReadAllText((Join-Path $here 'syncro\13-technician-checks.ps1'), [Text.Encoding]::UTF8)
$e13 = $null; $t13 = $null
[void][System.Management.Automation.Language.Parser]::ParseInput($s13, [ref]$t13, [ref]$e13)
Check 'script 13: parses with no errors' ($e13.Count -eq 0) ("errors: " + $e13.Count)
Check 'script 13: changes nothing (no Syncro calls, no writes)' ($s13 -notmatch 'Create-Syncro|Set-Asset|Upload-File|Rmm-Alert|Remove-Item|Move-Item|WriteAll|Set-Content|Add-Content|Out-File')
Check 'script 13: ASCII only' (-not ([regex]::IsMatch($s13, '[^\x00-\x7F]')))
Check 'run08: history lists the three requests, newest first' ((Get-Numbered $r 'history' 'h').Count -eq 3)
$hist = Get-Numbered $r 'history' 'h'
Check 'run08: newest history line is the failed help request, with no ticket' ($hist[0] -match '\|help\|\|FAILTEST please check the backup$')
Check 'run08: history line for the scam has its ticket number' ($hist[1] -match '\|scam\|4321\|Someone rang')
$calls = Get-Content -LiteralPath $main.Log -Encoding UTF8
Check 'run08: urgent request becomes an urgent ticket' (@($calls | Where-Object { $_ -eq 'TICKET|Backed URGENT: Printer will not print. I need it today.|Backed|New' }).Count -eq 1) ($calls -join ' / ')
Check 'run08: scam report becomes a possible-scam ticket' (@($calls | Where-Object { $_ -eq 'TICKET|Backed: possible scam - ring Backed Test Customer now|Backed|New' }).Count -eq 1)
Check 'run08: ticket comment is hidden=false, no email' (@($calls | Where-Object { $_ -eq 'COMMENT|555|Initial Issue|false|true' }).Count -eq 2)
Check 'run08: screenshot uploaded with Upload-File' (@($calls | Where-Object { $_ -eq 'UPLOAD|help-20261213-100000-aaaaaa.png' }).Count -eq 1)
Check 'run08: failed ticket falls back to an alert' (@($calls | Where-Object { $_ -like 'ALERT|backed_help_request|*FAILTEST*' }).Count -eq 1)
Check 'run08: request files moved to sent, none left in requests' ((@(Get-ChildItem (Join-Path $main.Data 'requests\sent') -File)).Count -eq 4 -and (@(Get-ChildItem (Join-Path $main.Data 'requests') -Filter '*.txt' -File)).Count -eq 0)
Check 'run08: a non-request file is left alone' (Test-Path (Join-Path $main.Data 'requests\notes.doc'))
Check 'run08: sent folder loses Users grant (ICACLS /remove:g)' (@($calls | Where-Object { $_ -like 'ICACLS|*/remove:g*S-1-5-32-545*' }).Count -ge 1)
Check 'run08: no asset write while WriteTrayStatusToAsset is off' (@($calls | Where-Object { $_ -like 'ASSET|*' }).Count -eq 0)

# Second scenario: a healthy PC, a real "last backup" line, no restart file and no requests
$env:BT_BOOT = (Get-Date).AddHours(-5).ToString('o')
$healthyVars = @{} + $defaultVars
$healthyVars['BACKUP'] = 'Last backup 12 Dec 2026, 03:10. 42 GB stored of 250 GB.'
$healthyVars['MESSAGE'] = ''
$healthyVars['BATTERY'] = '60%'
$healthyVars['DEVICES'] = ''
$ok = Invoke-Script08 -Name 'healthy' -Vars $healthyVars -Setup {
    param($data)
    New-Item -ItemType Directory -Path (Join-Path $data 'requests') -Force | Out-Null
}
$StatusFile = Join-Path $ok.Data 'status.ini'
$h = Read-Status
Check 'run08 healthy: backups ok with a real backup line' (((Get-Checks $h) | Where-Object Title -eq 'Backups').State -eq 'ok')
Check 'run08 healthy: battery at exactly 60% is not a warning (rule is below 60)' (((Get-Checks $h) | Where-Object Title -eq 'Battery').State -eq 'ok')
Check 'run08 healthy: message blank means no message banner' ((Get-Val $h 'message' 'id') -eq '')
Check 'run08 healthy: restart line is read live, even without restart.json' (@((Get-Checks $h) | Where-Object { $_.Title -eq 'Restart' -and $_.State -ne 'info' }).Count -eq 1)
$StatusFile = Join-Path (Invoke-Script08 -Name 'bare' -Vars @{ REMOTE = 'None'; BACKUP = ''; COMET = ''; UPDATE = ''; WIN11 = ''; DRIVE = ''; BITLOCKER = ''; BATTERY = ''; MESSAGE = '' } -Setup { param($data) }).Data 'status.ini'
$bare = Read-Status
$bc = @{}; foreach ($c in (Get-Checks $bare)) { $bc[$c.Title] = $c }
Check 'run08 new PC: lines with no data yet say Not checked yet' ($bc['Backups'].State -eq 'info' -and $bc['Security updates'].Text -match '^Not checked yet') (($bc.Keys | Sort-Object) -join ', ')
Check 'run08 new PC: storage, antivirus-free and restart still filled in from the PC itself' ($bc['Storage'].State -ne 'info' -and $bc['Restart'].State -ne 'info')
Check 'run08 new PC: Not checked yet does not turn the tray amber' ((Get-Overall $bare) -eq 'ok') (Get-Val $bare 'status' 'overall')
$StatusFile = Join-Path $ok.Data 'status.ini'
Check 'run08 healthy: overall ok when nothing needs a look' ((Get-Overall $h) -eq 'ok') ("overall=" + (Get-Val $h 'status' 'overall'))
Check 'run08 healthy: no request history yet' ((Get-Numbered $h 'history' 'h').Count -eq 0)
Check 'run08 healthy: blank Devices field still reads properly' ((Get-Val $h 'beforering' 'line2') -eq 'Your membership: Backed Complete. It covers your PCs.') (Get-Val $h 'beforering' 'line2')

# --- Backed Up (Comet): script 08's reading of the line
$cut = $s08Text.Substring($s08Text.IndexOf('# ---- v2: the Backed Up'))
Invoke-Expression ($cut.Substring(0, $cut.IndexOf('# ---- 1. Install')))
$n = [datetime]'2026-12-13T14:20:00'
$c = Get-CometCheck 'Last backup 13 Dec 2026, 03:10. 42 GB stored of 250 GB. Checked 13 Dec 2026, 14:10.' $n
Check 'comet: a backup today is OK and says today' ($c.State -eq 'ok' -and $c.Text -eq 'Last backup today at 03:10. 42 GB stored of 250 GB.') $c.Text
$c = Get-CometCheck 'Last backup 12 Dec 2026, 23:10. 42 GB stored. Checked 13 Dec 2026, 14:10.' $n
Check 'comet: yesterday wording, no limit set' ($c.Text -eq 'Last backup yesterday at 23:10. 42 GB stored.') $c.Text
$c = Get-CometCheck 'Backing up now, started 13 Dec 2026, 14:05. Last backup 12 Dec 2026, 03:10. 42 GB stored of 250 GB. Checked 13 Dec 2026, 14:10.' $n
Check 'comet: running now shows as busy with the last finished backup' ($c.State -eq 'busy' -and $c.Text -match '^Backing up now\. .*Last finished backup: yesterday at 03:10\. 42 GB stored of 250 GB\.$') $c.Text
$c = Get-CometCheck 'Backing up now, started 13 Dec 2026, 09:05. Last backup 12 Dec 2026, 03:10. Checked 13 Dec 2026, 09:10.' $n
Check 'comet: running is not believed when the figures are over an hour old' ($c.State -eq 'ok') $c.Text
$c = Get-CometCheck 'Last backup 4 Dec 2026, 03:10. 42 GB stored of 250 GB. Last try 12 Dec 2026, 03:10 did not finish. Checked 13 Dec 2026, 14:10.' $n
Check 'comet: 9 days without a backup needs a look' ($c.State -eq 'warn' -and $c.Text -match '^No backup for 9 days') $c.Text
$c = Get-CometCheck 'Last backup 20 Nov 2026, 03:10. Checked 13 Dec 2026, 14:10.' $n
Check 'comet: 23 days without a backup is action needed' ($c.State -eq 'alert' -and $c.Text -match 'No backup for 23 days') $c.Text
$c = Get-CometCheck 'No backup yet. Checked 13 Dec 2026, 14:10.' $n
Check 'comet: no backup yet needs a look' ($c.State -eq 'warn' -and $c.Text -match 'first backup has not finished')
$c = Get-CometCheck 'Backing up now, started 13 Dec 2026, 12:00. No backup yet. Checked 13 Dec 2026, 14:10.' $n
Check 'comet: first backup running is busy, not a warning' ($c.State -eq 'busy' -and $c.Text -match 'first backup is running')
$c = Get-CometCheck 'Last backup 13 Dec 2026, 03:10. 236 GB stored of 250 GB. Checked 13 Dec 2026, 14:10.' $n
Check 'comet: space over 90 percent used needs a look' ($c.State -eq 'warn' -and $c.Text -match 'nearly full')
$c = Get-CometCheck 'Last backup 13 Dec 2026, 03:10. 900 MB stored of 1.5 TB. Checked 13 Dec 2026, 14:10.' $n
Check 'comet: mixed units are compared properly' ($c.State -eq 'ok')
Check 'comet: a blank or foreign line is left to the old rule' ($null -eq (Get-CometCheck '' $n) -and $null -eq (Get-CometCheck 'OneDrive is backing up Desktop' $n))

# --- Backed Up (Comet): script 08 end to end
$inv = [Globalization.CultureInfo]::InvariantCulture
$f = 'd MMM yyyy, HH:mm'
$cv = @{} + $healthyVars
$cv['BACKUP'] = "OneDrive is signed in, but your folders aren't being backed up yet."
$cv['COMET'] = ('Backing up now, started {0}. Last backup {1}. 42 GB stored of 250 GB. Checked {2}.' -f (Get-Date).AddMinutes(-20).ToString($f, $inv), (Get-Date).AddDays(-1).ToString($f, $inv), (Get-Date).AddMinutes(-5).ToString($f, $inv))
$cr = Invoke-Script08 -Name 'comet' -Vars $cv -Setup { param($data) }
$StatusFile = Join-Path $cr.Data 'status.ini'
$h = Read-Status
$b = @((Get-Checks $h) | Where-Object Title -eq 'Backups')
Check 'run08 comet: one Backups line, and the Comet line wins over OneDrive' ($b.Count -eq 1 -and $b[0].State -eq 'busy' -and $b[0].Text -match '^Backing up now') ($b | ForEach-Object Text)
Check 'run08 comet: a running backup does not turn the tray amber' ((Get-Overall $h) -eq 'ok') (Get-Val $h 'status' 'overall')
$cv['COMET'] = ('Last backup {0}. 42 GB stored of 250 GB. Checked {1}.' -f (Get-Date).AddDays(-20).ToString($f, $inv), (Get-Date).AddMinutes(-5).ToString($f, $inv))
$cr = Invoke-Script08 -Name 'cometold' -Vars $cv -Setup { param($data) }
$StatusFile = Join-Path $cr.Data 'status.ini'
$h = Read-Status
Check 'run08 comet: 20 days without a backup is action needed' (((Get-Checks $h) | Where-Object Title -eq 'Backups').State -eq 'alert' -and (Get-Overall $h) -eq 'alert')
$env:BT_COMET = ''

# --- home screen structure: what always shows, what is tucked away
function It($state, $title, $text = 'x') { [pscustomobject]@{ State = $state; Title = $title; Text = $text } }
$core = @('Scam check', 'Antivirus', 'Backups', 'Security updates', 'Storage', 'Restart')
$all = @((It 'ok' 'Scam check'), (It 'ok' 'Antivirus'), (It 'busy' 'Backups'), (It 'ok' 'Security updates'), (It 'ok' 'Storage'), (It 'ok' 'Windows'), (It 'warn' 'Battery'), (It 'ok' 'Encryption'), (It 'ok' 'Restart'), (It 'ok' 'Broadband'))
$sp = Split-Checks $all $core
Check 'home: a problem outside the always-shown list comes to the top' ($sp.Main[0].Title -eq 'Battery')
Check 'home: the always-shown lines follow, in their own order' ((($sp.Main | Select-Object -Skip 1).Title -join ',') -eq ($core -join ','))
Check 'home: everything else that is fine is tucked away' ((@($sp.Other).Title -join ',') -eq 'Windows,Encryption,Broadband')
Check 'home: Windows 11 no longer takes a line of its own' (@($sp.Main | Where-Object Title -eq 'Windows').Count -eq 0)
$sp2 = Split-Checks @((It 'warn' 'Windows'), (It 'ok' 'Scam check')) $core
Check 'home: Windows 10 does show, because it needs attention' ($sp2.Main[0].Title -eq 'Windows' -and @($sp2.Other).Count -eq 0)
Check 'home: label counts the tucked-away checks' ((Get-OtherLabel 3) -eq '3 other checks: all fine' -and (Get-OtherLabel 1) -eq '1 other check: all fine')
Check 'home: built-in list is used when script 08 sends none' ((Get-CoreTitles @{}) -contains 'Storage' -and (Get-CoreTitles @{}).Count -eq 6)
Check 'storage bar: 118 free of 476 is 75% used' ((Get-StorageUse '118 GB free of 476 GB') -eq 75)
Check 'storage bar: works inside a warning sentence' ((Get-StorageUse 'Getting full: 6 GB free of 238 GB. Free up space soon.') -eq 97)
Check 'storage bar: no figures, no bar' ((Get-StorageUse 'Healthy') -eq -1)
$c = Get-StorageCheck 120GB 476GB
Check 'storage: plenty of room is OK, with the percentage free' ($c.State -eq 'ok' -and $c.Text -eq '120 GB free of 476 GB (25% free).') $c.Text
$now3 = [datetime]'2026-12-14T12:00:00'
function Hist($days, $gbPerWeek, $startGB = 300) { $o = @(); for ($d = 0; $d -le $days; $d += 0.25) { $o += [pscustomobject]@{ At = $now3.AddDays(-$days + $d); Used = [double](($startGB + $gbPerWeek * $d / 7) * 1GB) } }; return ,$o }
$tr = Get-StorageTrend (Hist 14 10) $now3 (100GB)
Check 'trend: 10 GB a week is reported as about 10 GB a week' ($tr.Known -and $tr.Text -match 'about 10 GB a week') $tr.Text
Check 'trend: full date is free space divided by the weekly rate' ($tr.FullOn -and [Math]::Abs(($tr.FullOn - $now3).TotalDays - 70) -lt 1) ($tr.FullOn)
Check 'trend: the date is written out in full' ($tr.Text -match 'full around \d{1,2} \w{3} 2027')
$flat = Get-StorageTrend (Hist 14 0) $now3 (100GB)
Check 'trend: a flat drive is reported as not filling up' ($flat.Known -and $flat.FullOn -eq $null -and $flat.Text -match '^Not filling up') $flat.Text
$young = Get-StorageTrend (Hist 1.5 10) $now3 (100GB)
Check 'trend: too little history gives no forecast, and says so' (-not $young.Known -and $young.Text -match 'about three days') $young.Text
$none = Get-StorageTrend @() $now3 (100GB)
Check 'trend: no readings at all is handled' (-not $none.Known -and $null -eq $none.FullOn)
$slow = Get-StorageTrend (Hist 14 0.05) $now3 (100GB)
Check 'trend: a very slow rise is not dressed up as growth' ($slow.Text -match '^Not filling up') $slow.Text
$h = Add-StorageSample @() $now3 1
$h = Add-StorageSample $h ($now3.AddHours(1)) 2
Check 'history: a reading within six hours of the last is not added' (@($h).Count -eq 1)
$h = Add-StorageSample $h ($now3.AddHours(7)) 3
Check 'history: a reading six or more hours later is added' (@($h).Count -eq 2)
$old = @([pscustomobject]@{ At = $now3.AddDays(-130); Used = 1 })
Check 'history: readings older than 120 days are dropped' (@(Add-StorageSample $old $now3 5).Count -eq 1)
$c10 = Get-StorageCheck 80GB 476GB 'Filling at about 10 GB a week.' 56
Check 'storage: full within 60 days is a warning even with room left' ($c10.State -eq 'warn' -and $c10.Text -match 'Filling up') $c10.Text
$c9 = Get-StorageCheck 40GB 476GB 'Not filling up.' $null
Check 'storage: 40 GB of 476 GB (8% free) is below 10% and warns' ($c9.State -eq 'warn' -and $c9.Text -match 'not advised to let a drive drop below 10% free') $c9.Text
$c5 = Get-StorageCheck 10GB 476GB 'x' 200
Check 'storage: under 3 percent is action needed' ($c5.State -eq 'alert' -and $c5.Text -match 'Almost full') $c5.Text
Check 'storage: no trend text when none is known' ((Get-StorageCheck 120GB 476GB '').Text -eq '120 GB free of 476 GB (25% free).')
Check 'storage: under 10 GB free needs a look' ((Get-StorageCheck 8GB 120GB).State -eq 'warn')
Check 'storage: under 3 GB free is action needed' ((Get-StorageCheck 2GB 238GB).State -eq 'alert' -and (Get-StorageCheck 2GB 238GB).Text -match '2 GB free of 238 GB')
Check 'storage: a small free share on a big drive needs a look' ((Get-StorageCheck 60GB 1000GB).State -eq 'warn')
function Av($name, $state) { [pscustomobject]@{ displayName = $name; productState = $state } }
Check 'antivirus: the installed product is named ahead of the built-in one' ((Get-AntivirusCheck @((Av 'Windows Defender' 397568), (Av 'Emsisoft Anti-Malware' 266240))).Text -eq 'Emsisoft Anti-Malware is on and up to date')
Check 'antivirus: built-in one is named when it is the only one on' ((Get-AntivirusCheck @((Av 'Windows Defender' 397568), (Av 'Old AV' 262144))).Text -eq 'Windows Defender is on and up to date')
Check 'antivirus: nothing switched on is action needed' ((Get-AntivirusCheck @((Av 'Old AV' 262144))).State -eq 'alert')
Check 'antivirus: updates behind needs a look' ((Get-AntivirusCheck @((Av 'Emsisoft Anti-Malware' 266256))).State -eq 'warn')
Check 'antivirus: nothing reported means no line, not a false alarm' ($null -eq (Get-AntivirusCheck @()))

# --- Fix my printer
Check 'printer: plain description when nothing has been asked' ((Get-PrinterNote $false '').State -eq 'info' -and (Get-PrinterNote $false '').Text -match 'cancelled')
Check 'printer: waiting wording while the request is there' ((Get-PrinterNote $true 'x').Text -match 'within 15 minutes')
Check 'printer: done wording carries the time' ((Get-PrinterNote $false '14:32|ok|The print queue was cleared and the print service restarted').Text -match '^The print queue was cleared and the print service restarted at 14:32\. Turn the printer off and on')
Check 'printer: failure sends them to John' ((Get-PrinterNote $false '14:32|fail|The printer fix could not be run').State -eq 'warn')
Check 'printer: the tray itself never stops a service or deletes print files' ($trayText -notmatch 'Stop-Service|Restart-Service|spool\\PRINTERS')
Check 'printer: the request is not a .txt, so it can never become a ticket' ($trayText -match "fix-printer\.fix'" -and $trayText -notmatch 'fix-printer\.txt')
$pr = Invoke-Script08 -Name 'printer' -Vars $healthyVars -Setup {
    param($data)
    [IO.File]::WriteAllText((Join-Path $data 'requests/fix-printer.fix'), 'Remove-Item C:\ -Recurse', $Utf8NoBom)
    $spool = Join-Path (Split-Path $data -Parent) 'win/System32/spool/PRINTERS'
    New-Item -ItemType Directory -Path $spool -Force | Out-Null
    foreach ($n in '00002.SPL', '00002.SHD', 'keep.me') { [IO.File]::WriteAllText((Join-Path $spool $n), 'x', $Utf8NoBom) }
}
$plog = Get-Content $pr.Log -ErrorAction SilentlyContinue
$spool = Join-Path $pr.Dir 'win/System32/spool/PRINTERS'
Check 'run08 printer: print service stopped then started, in that order' ((($plog | Where-Object { $_ -match '^SVC' }) -join ',') -eq 'SVCSTOP|Spooler,SVCSTART|Spooler') ($plog -join ' ; ')
Check 'run08 printer: stuck print jobs removed, other files left alone' (@(Get-ChildItem $spool).Count -eq 1 -and (Test-Path (Join-Path $spool 'keep.me')))
Check 'run08 printer: the request file is gone and no ticket was made' (-not (Test-Path (Join-Path $pr.Data 'requests/fix-printer.fix')) -and -not ($plog | Where-Object { $_ -match '^TICKET' }))
$StatusFile = Join-Path $pr.Data 'status.ini'
$h = Read-Status
Check 'run08 printer: result reported to the tray' ((Get-Val $h 'fixes' 'printer') -match '^\d\d:\d\d\|ok\|The print queue was cleared')
Check 'run08 printer: what is written inside the file is never run' ($pr.Output -notmatch 'Remove-Item' -and $s08Text -notmatch 'Get-Content[^\r\n]*\$FixFile|ReadAllText\(\$FixFile')
$env:BT_SVCFAIL = '1'
$pf = Invoke-Script08 -Name 'printerfail' -Vars $healthyVars -Setup { param($data) [IO.File]::WriteAllText((Join-Path $data 'requests/fix-printer.fix'), '', $Utf8NoBom) }
$env:BT_SVCFAIL = ''
$StatusFile = Join-Path $pf.Data 'status.ini'
$h = Read-Status
Check 'run08 printer: a failed fix says so and still tries to start the service' ((Get-Val $h 'fixes' 'printer') -match '\|fail\|' -and ((Get-Content $pf.Log) -contains 'SVCSTART|Spooler'))
$StatusFile = Join-Path $ok.Data 'status.ini'
Check 'run08: no printer fix runs unless asked' (-not ((Get-Content $ok.Log -ErrorAction SilentlyContinue) | Where-Object { $_ -match '^SVC' }) -and (Get-Val (Read-Status) 'fixes' 'printer') -eq '')

# --- hardening: request limits, empty files, folder links, ownership, stale checks
$lim = Invoke-Script08 -Name 'limits' -Vars $healthyVars -Setup {
    param($data)
    $req = Join-Path $data 'requests'
    for ($i = 1; $i -le 13; $i++) {
        $f = Join-Path $req ('help-20261215-1000{0:d2}-{0:d6}.txt' -f $i)
        [IO.File]::WriteAllText($f, "Urgent: no`r`nUrgency: It can wait`r`n---`r`nRequest number $i`r`n", $Utf8NoBom)
        (Get-Item $f).LastWriteTime = (Get-Date).AddMinutes(-60 + $i)
    }
}
$llog = Get-Content $lim.Log
Check 'run08 limits: at most 10 tickets in one run' (@($llog | Where-Object { $_ -like 'TICKET|*' }).Count -eq 10) ($llog -join ' ; ')
Check 'run08 limits: the rest wait for the next run, oldest handled first' ((@(Get-ChildItem (Join-Path $lim.Data 'requests') -Filter '*.txt' -File)).Count -eq 3 -and $lim.Output -match '3 more request\(s\) are waiting' -and @($llog | Where-Object { $_ -like 'TICKET|*Request number 1|*' }).Count -eq 1)
Check 'run08 limits: the count in the output is tickets really made' ($lim.Output -match '10 request\(s\) turned into tickets')

$odd = Invoke-Script08 -Name 'odd' -Vars $healthyVars -Setup {
    param($data)
    $req = Join-Path $data 'requests'
    [IO.File]::WriteAllText((Join-Path $req 'help-20261215-110000-empty0.txt'), '', $Utf8NoBom)
    [IO.File]::WriteAllText((Join-Path $req 'help-20261215-110100-huge00.txt'), ("---`r`n" + ('x' * 70000)), $Utf8NoBom)
    [IO.File]::WriteAllText((Join-Path $req 'help-20261215-110200-cfail0.txt'), "Urgent: no`r`n---`r`nCOMMENTFAIL my screen is odd`r`n", $Utf8NoBom)
    # a folder link planted in requests\, pointing at a folder outside it
    $target = Join-Path (Split-Path $data -Parent) 'elsewhere'
    New-Item -ItemType Directory -Path $target -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $target 'precious.txt'), 'keep me', $Utf8NoBom)
    try { New-Item -ItemType SymbolicLink -Path (Join-Path $req 'planted') -Target $target -ErrorAction Stop | Out-Null } catch { }
}
$olog = Get-Content $odd.Log
$oreq = Join-Path $odd.Data 'requests'
Check 'run08 odd: empty and over-size request files make no ticket and are set aside' (@($olog | Where-Object { $_ -like 'TICKET|*' }).Count -eq 1 -and (@(Get-ChildItem $oreq -Filter '*.txt' -File)).Count -eq 0)
Check 'run08 odd: a ticket whose details failed is kept, and John gets an alert' ((Get-Val (& { $StatusFile = Join-Path $odd.Data 'status.ini'; Read-Status }) 'history' 'h1') -match '\|4321\|' -and @($olog | Where-Object { $_ -like 'ALERT|backed_help_request|*ticket 4321 was created*' }).Count -eq 1) ($olog -join ' ; ')
$elsewhere = Join-Path $odd.Dir 'elsewhere'
Check 'run08 odd: a planted folder link is removed, and what it pointed to is untouched' (-not (Test-Path (Join-Path $oreq 'planted')) -and (Test-Path (Join-Path $elsewhere 'precious.txt')))
Check 'run08 hardening: folders are given to the system account' (@($olog | Where-Object { $_ -like 'ICACLS|*/setowner*S-1-5-18*' }).Count -ge 3)
Check 'run08 hardening: users may add request files but not folders, and /T is never used' (@($olog | Where-Object { $_ -like 'ICACLS|*requests /grant*S-1-5-32-545:(WD)*' }).Count -eq 1 -and @($olog | Where-Object { $_ -like 'ICACLS|*(OI)(IO)(M)*' }).Count -eq 1 -and @($olog | Where-Object { $_ -match ' /T( |$)' }).Count -eq 0 -and @($olog | Where-Object { $_ -like 'ICACLS|*(CI)(M)*' }).Count -eq 0) ($olog -join ' ; ')

$StatusFile = Join-Path $ok.Data 'status.ini'
$fresh = Read-Status
Check 'stale: fresh checks keep their own result' ((Get-Overall $fresh (Get-StatusAgeDays)) -eq (Get-Overall $fresh))
(Get-Item $StatusFile).LastWriteTime = (Get-Date).AddDays(-5)
Check 'stale: status file age is counted in whole days' ((Get-StatusAgeDays) -eq 5)
Check 'stale: old checks never say All good' ((Get-Overall $fresh (Get-StatusAgeDays)) -eq 'stale' -and (Get-Headline $fresh 'stale') -eq 'Checks are out of date')
Check 'stale: tray tip fits and says out of date' ((Get-TrayTip 'stale') -match 'out of date' -and (Get-TrayTip 'stale').Length -le 63)
(Get-Item $StatusFile).LastWriteTime = Get-Date
Check 'request: says who sent it and from which PC' ($body -match '(?m)^From: ')
Check 'tray: the single-instance name is let go before a restart' ($trayText -match '\$mutex\.Dispose\(\)')

# --- 15 Dec: wording, pop-up name, picture privacy, menu
Check 'wording: the tray never claims John already knows or is already acting' (($s08Text + $trayText) -notmatch 'John has been told|John will be in touch|is looking into it|s on it\.|will finish this with you|will get in touch|are being checked')
Check 'wording: a line that needs attention offers Tell John about this' ($trayText -match "Content = 'Tell John about this'")
$toastFn = $trayText.Substring($trayText.IndexOf('function Get-ToastXml'), $trayText.IndexOf('# A pop-up by the clock') - $trayText.IndexOf('function Get-ToastXml'))
Invoke-Expression $toastFn
$tx = [xml](Get-ToastXml 'A message from John' 'Closed 24 & 25 Dec <back on 27th>')
Check 'pop-up: text with & and < is carried safely' (@($tx.toast.visual.binding.text)[0] -eq 'A message from John' -and @($tx.toast.visual.binding.text)[1] -eq 'Closed 24 & 25 Dec <back on 27th>')
Check 'pop-up: sent under the tray''s own name, with the balloon as the fallback' ($trayText.Contains('CreateToastNotifier($AppId)') -and $trayText.Contains('AppUserModelId\$AppId') -and $trayText.Contains("'DisplayName', 'Backed by Technical Merritt'") -and $trayText.Contains('ShowBalloonTip'))
Check 'picture: locked to the sender before the screen is captured' ($trayText.IndexOf('Protect-OwnFile $png') -gt 0 -and $trayText.IndexOf('Protect-OwnFile $png') -lt $trayText.IndexOf('& $Capture $png'))
Check 'menu: account link offered, and no Close item' ($trayText.Contains("'My account and invoices'") -and -not $trayText.Contains('Close Backed for now'))
Check 'run08: sent requests are kept 14 days on the PC' ($s08Text.Contains('AddDays(-14)') -and -not $s08Text.Contains('AddDays(-60)'))

# --- tray: the running-now state
Check 'tray: busy state reads Running now and ranks with OK' ((Get-Style 'busy').Word -eq 'Running now' -and (Get-Style 'busy').Rank -eq 0)
Check 'tray: Add Backed Up is only offered to someone without it' ($trayText -match "Text -match 'No backup found\|OneDrive'")

# --- Backed Up (Comet): the server script's own sums, with made-up jobs
$srvPath = Join-Path (Split-Path $PSScriptRoot -Parent) 'server/comet-sync.ps1'
$srvText = [IO.File]::ReadAllText($srvPath, [Text.Encoding]::UTF8)
$perr = $null
[void][Management.Automation.Language.Parser]::ParseInput($srvText, [ref]$null, [ref]$perr)
Check 'server: script parses' ($perr.Count -eq 0)
Check 'server: ASCII only' ($srvText -notmatch '[^\x00-\x7F]')
Check 'server: changes nothing without -Write' ($srvText -match 'if \(-not \$Write\) \{ \$would\+\+' -and $srvText.IndexOf('if (-not $Write)') -lt $srvText.IndexOf("Invoke-Syncro 'Put'"))
Check 'server: no key or token is written in the script' ($srvText -notmatch '(?i)(token|key)\s*=\s*[''"][A-Za-z0-9]{16,}')
$cut = $srvText.Substring($srvText.IndexOf('# ---- Pure helpers'))
Invoke-Expression ($cut.Substring(0, $cut.IndexOf('# ---- End of pure helpers')))
$now2 = Get-Date
function U($d) { return [long]([DateTimeOffset]$d).ToUnixTimeSeconds() }
function J($dev, $class, $status, $startD, $endD) { [pscustomobject]@{ GUID = [guid]::NewGuid().ToString(); DeviceID = $dev; Classification = $class; Status = $status; StartTime = (U $startD); EndTime = $(if ($endD) { U $endD } else { 0 }) } }
$jobs = @(
    (J 'dev1' 4001 5000 $now2.AddDays(-3) $now2.AddDays(-3).AddHours(1)),
    (J 'dev1' 4001 5000 $now2.AddDays(-1) $now2.AddDays(-1).AddHours(1)),
    (J 'dev1' 4002 5000 $now2.AddHours(-2) $now2.AddHours(-1)),
    (J 'dev1' 4001 7002 $now2.AddHours(-10) $now2.AddHours(-9)),
    (J 'dev1' 4001 6001 $now2.AddMinutes(-30) $null),
    (J 'dev2' 4001 5000 $now2.AddHours(-5) $now2.AddHours(-4)),
    (J 'dev3' 4001 6001 $now2.AddDays(-6) $null),
    (J 'dev3' 4001 7006 $now2.AddHours(-3) $now2.AddHours(-3))
)
$s1 = Get-DeviceSummary $jobs 'dev1' $now2
Check 'server: last backup is the newest finished backup job, not a restore' ([Math]::Abs(($s1.Last - $now2.AddDays(-1).AddHours(1)).TotalSeconds) -lt 2)
Check 'server: a running job is picked up with its start time' ($s1.Started -and [Math]::Abs(($s1.Started - $now2.AddMinutes(-30)).TotalSeconds) -lt 2)
Check 'server: a failed try newer than the last good backup is reported' ($s1.FailedAt -and $s1.FailedAt -gt $s1.Last)
$s2 = Get-DeviceSummary $jobs 'dev2' $now2
Check 'server: jobs are kept apart by device' (-not $s2.Started -and -not $s2.FailedAt -and $s2.Last)
$s3 = Get-DeviceSummary $jobs 'dev3' $now2
Check 'server: a job stuck running for days is not shown as running; a skipped job is not a failure' (-not $s3.Started -and -not $s3.FailedAt -and -not $s3.Last)
Check 'server: sizes read sensibly' ((Format-Size 45GB) -eq '45 GB' -and (Format-Size 1.5GB) -eq '1.5 GB' -and (Format-Size 300MB) -eq '300 MB' -and (Format-Size 2TB) -eq '2 TB')
$profiles = '{"anne":{"Devices":{"dev1":{"FriendlyName":"Anne-Laptop"}},"Destinations":{"v1":{"StorageLimitEnabled":true,"StorageLimitBytes":268435456000,"Statistics":{"ClientProvidedSize":{"Size":45097156608}}}}},"bob":{"Devices":{"dev2":{"FriendlyName":"SHARED-PC"},"dev9":{"FriendlyName":"Bobs iMac"}},"Destinations":{}},"cat":{"Devices":{"dev3":{"FriendlyName":"shared-pc"}}},"dan":{"Devices":{"dev4":{"FriendlyName":"DESKTOP-ABC123"}}}}' | ConvertFrom-Json
$dm = Get-DeviceMap $profiles ('{"OFFICE-PC":"dan","SHARED-PC":"bob"}' | ConvertFrom-Json)
Check 'server: devices match PCs by name, whatever the capitals' ($dm.Map['ANNE-LAPTOP'].DeviceId -eq 'dev1' -and $dm.Map['ANNE-LAPTOP'].User -eq 'anne')
Check 'server: an override names the account for a PC called something else' ($dm.Map['OFFICE-PC'].DeviceId -eq 'dev4')
Check 'server: two devices with one name are settled by the override' ($dm.Map['SHARED-PC'].DeviceId -eq 'dev2' -and $dm.Clashes.Count -eq 0)
$dm2 = Get-DeviceMap $profiles $null
Check 'server: without an override, a shared name is skipped, never guessed' (-not $dm2.Map.ContainsKey('SHARED-PC') -and $dm2.Clashes -contains 'SHARED-PC')
$sp = Get-AccountSpace $profiles.anne
$line = Format-BackupLine $s1 $sp $now2
Check 'server: line carries running, last backup, space, failed try and the check time' ($line -match '^Backing up now, started .+\. Last backup .+\. 42 GB stored of 250 GB\. Last try .+ did not finish\. Checked .+\.$') $line
$back = Get-CometCheck $line $now2
Check 'server to script 08: the line the server writes is understood by script 08' ($back.State -eq 'busy' -and $back.Text -match '42 GB stored of 250 GB') $back.Text
$l0 = Format-BackupLine $s3 (Get-AccountSpace $profiles.cat) $now2
Check 'server: no backup yet is said plainly' ($l0 -match '^No backup yet\. Checked ')
Check 'server: an unchanged line is not written again' (-not (Test-NeedsWrite 'Last backup 12 Dec 2026, 03:10. Checked 13 Dec 2026, 09:00.' 'Last backup 12 Dec 2026, 03:10. Checked 13 Dec 2026, 14:00.' $n))
Check 'server: a changed line is written' (Test-NeedsWrite 'Last backup 11 Dec 2026, 03:10. Checked 13 Dec 2026, 09:00.' 'Last backup 12 Dec 2026, 03:10. Checked 13 Dec 2026, 14:00.' $n)
Check 'server: a running line is refreshed so it does not go stale' ((Test-NeedsWrite 'Backing up now, started 13 Dec 2026, 13:00. No backup yet. Checked 13 Dec 2026, 13:20.' 'Backing up now, started 13 Dec 2026, 13:00. No backup yet. Checked 13 Dec 2026, 14:20.' $n) -and -not (Test-NeedsWrite 'Backing up now, started 13 Dec 2026, 13:00. No backup yet. Checked 13 Dec 2026, 14:05.' 'Backing up now, started 13 Dec 2026, 13:00. No backup yet. Checked 13 Dec 2026, 14:20.' $n))

# --- Backed Up plans: the customer's plan field sets the storage limit; billing is checked
$srvText = [IO.File]::ReadAllText($srvPath, [Text.Encoding]::UTF8)
$cut = $srvText.Substring($srvText.IndexOf('# ---- Pure helpers'))
Invoke-Expression ($cut.Substring(0, $cut.IndexOf('# ---- End of pure helpers')))
$plans = '{"250 GB":{"QuotaGB":250,"ProductId":23917006},"1 TB":{"QuotaGB":1024,"ProductId":23917007}}' | ConvertFrom-Json
function Prof($limitGB, $storedGB, $enabled = $true) {
    ('{"Username":"bu-1","Destinations":{"v1":{"Description":"Vault","StorageLimitEnabled":' + $enabled.ToString().ToLower() + ',"StorageLimitBytes":' + [long]($limitGB * 1GB) + ',"Statistics":{"ClientProvidedSize":{"Size":' + [long]($storedGB * 1GB) + '}}}},"Devices":{"d1":{"FriendlyName":"PC-1"}}}') | ConvertFrom-Json
}
Check 'plan: names are matched whatever the capitals; None and blank mean no plan' ((Resolve-PlanName '1 tb' $plans $null) -eq '1 TB' -and (Resolve-PlanName 'None' $plans $null) -eq '' -and (Resolve-PlanName '' $plans $null) -eq '')
Check 'plan: an unknown value is flagged, not guessed' ((Resolve-PlanName '500 GB' $plans $null) -eq '?500 GB')
Check 'plan: a number from Syncro can be mapped to a name in the config' ((Resolve-PlanName '4411' $plans ('{"4411":"250 GB"}' | ConvertFrom-Json)) -eq '250 GB')
$d = Get-QuotaDecision (Prof 250 21) '1 TB' $plans
Check 'plan: upgrade 250 GB to 1 TB is set straight away' ($d.Action -eq 'set' -and $d.TargetBytes -eq 1024GB -and $d.DestId -eq 'v1') $d.Message
$d = Get-QuotaDecision (Prof 1024 300) '250 GB' $plans
Check 'plan: downgrade below what is stored is refused and reported' ($d.Action -eq 'refuse' -and $d.Message -match 'NOT lowered.*300 GB is already stored') $d.Message
$d = Get-QuotaDecision (Prof 1024 21) '250 GB' $plans
Check 'plan: downgrade is allowed when what is stored still fits' ($d.Action -eq 'set' -and $d.TargetBytes -eq 250GB)
$d = Get-QuotaDecision (Prof 1024 21) '' $plans
Check 'plan: None changes nothing in Comet and says so' ($d.Action -eq 'none' -and $d.Message -match 'Nothing changed in Comet')
$d = Get-QuotaDecision (Prof 1024 21) '?500 GB' $plans
Check 'plan: an unknown plan value changes nothing' ($d.Action -eq 'unknown' -and $d.Message -match "'500 GB' is not in the config")
Check 'plan: the test customer (1024 GB set by hand, 21 GB stored, plan 1 TB) is left alone' ((Get-QuotaDecision (Prof 1024 21) '1 TB' $plans).Action -eq 'same')
Check 'plan: a vault with no limit switched on gets one' ((Get-QuotaDecision (Prof 0 21 $false) '250 GB' $plans).Action -eq 'set')
$two = '{"Destinations":{"v1":{"StorageLimitEnabled":false},"v2":{"StorageLimitEnabled":false}}}' | ConvertFrom-Json
Check 'plan: two vaults on one account are left for John to set by hand' ((Get-QuotaDecision $two '250 GB' $plans).Action -eq 'skip')
$a1 = Prof 250 21; $b1 = Prof 1024 21
Check 'diff: a limit change shows as that one field' ((@(Get-JsonDiff $a1 $b1) -join ',') -eq 'Destinations.v1.StorageLimitBytes')
Check 'diff: identical profiles show no difference' (@(Get-JsonDiff $a1 (Prof 250 21)).Count -eq 0)
$b1.Devices.d1.FriendlyName = 'RENAMED'
Check 'diff: any other change is caught as unexpected' ((@(Get-UnexpectedChanges @(Get-JsonDiff $a1 $b1) 'v1') -join ',') -eq 'Devices.d1.FriendlyName')
Check 'diff: the limit fields and a ModifyTime stamp are expected' (@(Get-UnexpectedChanges @('Destinations.v1.StorageLimitBytes', 'Destinations.v1.StorageLimitEnabled', 'Destinations.v1.ModifyTime') 'v1').Count -eq 0)
Check 'diff: the limit of a different vault is not expected' (@(Get-UnexpectedChanges @('Destinations.v2.StorageLimitBytes') 'v1').Count -eq 1)
Check 'diff: a value re-read as a date stops the write' (@(Get-JsonDiff ([pscustomobject]@{ t = (Get-Date) }) ([pscustomobject]@{ t = (Get-Date) })).Count -eq 1)
Check 'billing: plan and recurring invoice agree' ((Get-BillingVerdict '1 TB' $plans @(555, 23917007)) -eq '')
Check 'billing: plan 1 TB but billed for 250 GB' ((Get-BillingVerdict '1 TB' $plans @(23917006)) -eq 'Backed Up billing: plan is 1 TB but billed for 250 GB')
Check 'billing: plan set but not billed' ((Get-BillingVerdict '250 GB' $plans @(555)) -eq 'Backed Up billing: plan is 250 GB but it is not on the recurring invoice')
Check 'billing: billed with plan None' ((Get-BillingVerdict '' $plans @(23917006)) -eq 'Backed Up billing: billed for 250 GB but plan is None')
Check 'billing: plan None and not billed is fine' ((Get-BillingVerdict '' $plans @()) -eq '')
Check 'billing: billed for both sizes is a mismatch' ((Get-BillingVerdict '1 TB' $plans @(23917006, 23917007)) -match 'also billed for 250 GB')
function Tk($subject, $status) { [pscustomobject]@{ subject = $subject; status = $status } }
Check 'ticket: an open billing ticket blocks a second one' (Test-OpenBillingTicket @((Tk 'Printer' 'New'), (Tk 'Backed Up billing: plan is 1 TB but billed for 250 GB' 'In Progress')))
Check 'ticket: a resolved billing ticket does not block a new one' (-not (Test-OpenBillingTicket @((Tk 'Backed Up billing: x' 'Resolved'), (Tk 'Printer' 'New'))))
Check 'server: never edits an invoice, a recurring invoice or a product' ($srvText -notmatch "Invoke-Syncro '(Put|Post|Delete)' [`"'](/schedules|/invoices|/products)" -and $srvText -notmatch 'line_items')
Check 'server: never deletes or disables anything in Comet' ($srvText -notmatch 'delete-user|/job/cancel|StorageLimitEnabled = \$false|SuspendedTime')

# --- the whole server script, run against a fake Comet server and a fake Syncro
$fdir = Join-Path $tmp 'fake'
New-Item -ItemType Directory -Path $fdir -Force | Out-Null
[IO.File]::WriteAllText((Join-Path $fdir 'secret.txt'), 'not-a-real-secret', $Utf8NoBom)
$cfgObj = [ordered]@{ CometUrl = 'https://comet.invalid'; CometAdminUser = 'syncro-installer'; CometSecretFile = (Join-Path $fdir 'secret.txt')
    SyncroSubdomain = 'fake'; SyncroKeyFile = (Join-Path $fdir 'secret.txt'); FieldName = 'Comet Backup'
    Plans = $plans; Map = @{ 'LAPTOP-G2LH868V' = 'bu-36707185' } }
[IO.File]::WriteAllText((Join-Path $fdir 'config.json'), ($cfgObj | ConvertTo-Json -Depth 6), $Utf8NoBom)
$state = [ordered]@{
    profiles = [ordered]@{
        'bu-36707185' = [ordered]@{ Username = 'bu-36707185'; AccountName = 'Test'; Extra = @('keep', 'me'); Destinations = [ordered]@{ v1 = [ordered]@{ Description = 'Vault'; StorageLimitEnabled = $true; StorageLimitBytes = [long]250GB; Statistics = @{ ClientProvidedSize = @{ Size = [long]21GB } } } }; Devices = @{ d1 = @{ FriendlyName = 'Some Other Name' } } }
        'bu-2' = [ordered]@{ Username = 'bu-2'; Destinations = [ordered]@{ v9 = [ordered]@{ StorageLimitEnabled = $true; StorageLimitBytes = [long]1024GB; Statistics = @{ ClientProvidedSize = @{ Size = [long]400GB } } } }; Devices = @{ d2 = @{ FriendlyName = 'ANNE-PC' } } }
    }
    assets = @(
        [ordered]@{ id = 1; name = 'LAPTOP-G2LH868V'; customer_id = 36707185; properties = [ordered]@{ 'Comet Backup' = ''; 'Battery health' = '97%' } },
        [ordered]@{ id = 2; name = 'ANNE-PC'; customer_id = 222; properties = [ordered]@{ 'Battery health' = '80%' } }
    )
    plans = @{ '36707185' = '1 TB'; '222' = '250 GB' }
    schedules = @{ '36707185' = @(@{ id = 71; paused = $false; lines = @(@{ product_id = 23917006 }) }); '222' = @(@{ id = 72; paused = $false; lines = @(@{ product_id = 23917006 }) }) }
    tickets = @()
}
[IO.File]::WriteAllText((Join-Path $fdir 'state.json'), ($state | ConvertTo-Json -Depth 20), $Utf8NoBom)
$fake = @'
param([string]$Dir, [string]$Script, [string]$OnlyPC = '', [switch]$Write)
$global:SF = Join-Path $Dir 'state.json'
$global:S = Get-Content $global:SF -Raw | ConvertFrom-Json
function Copy-Json($o) { return ($o | ConvertTo-Json -Depth 50 | ConvertFrom-Json) }
function Invoke-RestMethod {
    param($Method, $Uri, $Body, $Headers, $TimeoutSec, $ContentType)
    $S = $global:S
    Add-Content -LiteralPath (Join-Path (Split-Path $global:SF) 'calls.log') -Value "$Method $Uri"
    $u = [string]$Uri
    if ($u -like '*/list-users-full') { return (Copy-Json $S.profiles) }
    if ($u -like '*/get-jobs-*') { return @() }
    if ($u -like '*/get-user-profile') { return (Copy-Json $S.profiles.($Body.TargetUser)) }
    if ($u -like '*/set-user-profile') { $S.profiles.($Body.TargetUser) = ($Body.ProfileData | ConvertFrom-Json); return [pscustomobject]@{ Status = 200; Message = 'OK' } }
    if ($u -match '/customer_assets\?') { return [pscustomobject]@{ assets = @($S.assets); meta = [pscustomobject]@{ total_pages = 1 } } }
    if ($u -match '/customer_assets/(\d+)$') {
        $a = @($S.assets | Where-Object { $_.id -eq [int]$Matches[1] })[0]
        if ("$Method" -eq 'Put') { $b = $Body | ConvertFrom-Json; foreach ($p in $b.properties.PSObject.Properties) { $a.properties | Add-Member -NotePropertyName $p.Name -NotePropertyValue $p.Value -Force } }
        return [pscustomobject]@{ asset = (Copy-Json $a) }
    }
    if ($u -match '/customers/(\d+)$') { return [pscustomobject]@{ customer = [pscustomobject]@{ id = [int]$Matches[1]; properties = [pscustomobject]@{ 'Backed Up plan' = $S.plans.($Matches[1]) } } } }
    if ($u -match '/schedules\?customer_id=(\d+)') { return [pscustomobject]@{ schedules = @($S.schedules.($Matches[1])); meta = [pscustomobject]@{ total_pages = 1 } } }
    if ($u -match '/tickets\?customer_id=(\d+)') { $c = [int]$Matches[1]; return [pscustomobject]@{ tickets = @($S.tickets | Where-Object { $_.customer_id -eq $c }); meta = [pscustomobject]@{ total_pages = 1 } } }
    if ($u -match '/tickets$' -and "$Method" -eq 'Post') { $b = $Body | ConvertFrom-Json; $S.tickets = @($S.tickets) + @([pscustomobject]@{ customer_id = $b.customer_id; subject = $b.subject; status = $b.status; quiet = [bool]$b.comments_attributes[0].do_not_email }); return [pscustomobject]@{ ticket = [pscustomobject]@{ id = 9 } } }
    throw "fake server: unexpected call $Method $u"
}
$pass = @{ ConfigPath = (Join-Path $Dir 'config.json') }
if ($OnlyPC) { $pass.OnlyPC = $OnlyPC }
if ($Write) { $pass.Write = $true }
$out = & $Script @pass 2>&1
[IO.File]::WriteAllText($global:SF, ($global:S | ConvertTo-Json -Depth 50))
$out
'@
$fakePath = Join-Path $fdir 'fake.ps1'
[IO.File]::WriteAllText($fakePath, $fake, $Utf8NoBom)
function Run-Fake([string[]]$Rest) {
    Remove-Item (Join-Path $fdir 'calls.log') -ErrorAction SilentlyContinue
    $o = (& $exe -NoProfile -ExecutionPolicy Bypass -File $fakePath -Dir $fdir -Script $srvPath @Rest 2>&1) -join "`n"
    return [pscustomobject]@{ Out = $o; Calls = @(Get-Content (Join-Path $fdir 'calls.log') -ErrorAction SilentlyContinue); State = (Get-Content (Join-Path $fdir 'state.json') -Raw | ConvertFrom-Json) }
}
$r1 = Run-Fake @()
Check 'fake run, dry: finishes' ($r1.Out -match 'Done\. Written: 0') $r1.Out
Check 'fake run, dry: nothing is sent to Comet or Syncro that changes anything' (@($r1.Calls | Where-Object { $_ -match '^(Put|Post) https://fake' -or $_ -match 'set-user-profile' }).Count -eq 0) ($r1.Calls -join ' ; ')
Check 'fake run, dry: says what it would do' ($r1.Out -match 'would change\. Limit 250 GB -> 1 TB' -and $r1.Out -match 'would raise a ticket: Backed Up billing: plan is 1 TB but billed for 250 GB' -and $r1.Out -match 'Would write, LAPTOP-G2LH868V')
Check 'fake run, dry: the refused downgrade is reported' ($r1.Out -match 'bu-2.*NOT lowered: plan is 250 GB')
Check 'fake run, dry: state is untouched' ([long]$r1.State.profiles.'bu-36707185'.Destinations.v1.StorageLimitBytes -eq 250GB -and @($r1.State.tickets).Count -eq 0)
$r2 = Run-Fake @('-OnlyPC', 'LAPTOP-G2LH868V', '-Write')
$pf = $r2.State.profiles.'bu-36707185'
Check 'fake run, write one PC: limit raised to 1 TB and confirmed' ([long]$pf.Destinations.v1.StorageLimitBytes -eq 1024GB -and $r2.Out -match 'changed and confirmed') $r2.Out
Check 'fake run, write one PC: the rest of the Comet profile is as it was' ($pf.AccountName -eq 'Test' -and (@($pf.Extra) -join ',') -eq 'keep,me' -and $pf.Devices.d1.FriendlyName -eq 'Some Other Name' -and [long]$pf.Destinations.v1.Statistics.ClientProvidedSize.Size -eq 21GB)
Check 'fake run, write one PC: the other customer is not touched at all' ([long]$r2.State.profiles.'bu-2'.Destinations.v9.StorageLimitBytes -eq 1024GB -and @($r2.Calls | Where-Object { $_ -match 'customers/222|customer_assets/2$' }).Count -eq 0)
Check 'fake run, write one PC: one quiet billing ticket raised' (@($r2.State.tickets).Count -eq 1 -and $r2.State.tickets[0].subject -eq 'Backed Up billing: plan is 1 TB but billed for 250 GB' -and $r2.State.tickets[0].quiet -and $r2.State.tickets[0].customer_id -eq 36707185)
Check 'fake run, write one PC: the tray line now carries the new limit, other fields kept' ($r2.State.assets[0].properties.'Comet Backup' -match '21 GB stored of 1 TB' -and $r2.State.assets[0].properties.'Battery health' -eq '97%') $r2.State.assets[0].properties.'Comet Backup'
$r3 = Run-Fake @('-Write')
Check 'fake run, second write: no duplicate ticket for the first customer' (@($r3.State.tickets | Where-Object { $_.customer_id -eq 36707185 }).Count -eq 1 -and $r3.Out -match 'A ticket is already open')
Check 'fake run, second write: downgrade still refused, limit unchanged' ([long]$r3.State.profiles.'bu-2'.Destinations.v9.StorageLimitBytes -eq 1024GB -and @($r3.Calls | Where-Object { $_ -match 'set-user-profile' }).Count -eq 0)
Check 'fake run: no invoice, recurring invoice or product is ever written' (@(@($r2.Calls) + @($r3.Calls) | Where-Object { $_ -match '^(Put|Post|Delete) .*(schedules|invoices|products)' }).Count -eq 0)

Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
Write-Output ''
Write-Output "Passed: $script:pass   Failed: $script:fail"
if ($script:fail -gt 0) { exit 1 } else { exit 0 }
