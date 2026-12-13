# Logic tests for BackedTray.ps1 and script 08. Loads the real functions from
# both files (not copies) and checks them against values from the test laptop
# screenshot. Does NOT open any window and does NOT call Syncro.
#
# Run:  pwsh -NoProfile -File tests\logic-tests.ps1   (or Windows PowerShell 5.1)
# Exit code 0 = all passed.

$ErrorActionPreference = 'Stop'
$here  = Split-Path -Parent $PSScriptRoot
$tray  = Join-Path $here 'tray\BackedTray.ps1'
$s08   = Join-Path $here 'syncro\08-tray-status-and-help.ps1'
$tmp   = Join-Path ([IO.Path]::GetTempPath()) ('backed-tests-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmp | Out-Null
$script:fail = 0; $script:pass = 0
function Check { param([string]$name, [bool]$ok, [string]$detail = '')
    if ($ok) { $script:pass++; Write-Output "PASS  $name" } else { $script:fail++; Write-Output "FAIL  $name  $detail" }
}

# ---- Load tray functions (status, requests, PIN) ----
$trayText = [IO.File]::ReadAllText($tray, [Text.Encoding]::UTF8)
$a = $trayText.IndexOf('#region Status file'); $b = $trayText.IndexOf('#region Window layout')
$Utf8NoBom = New-Object System.Text.UTF8Encoding $false
$Root = $tmp; $StatusFile = Join-Path $tmp 'status.ini'; $HistoryFile = Join-Path $tmp 'history.json'
$PinFile = Join-Path $tmp 'pin.json'; $RequestDir = Join-Path $tmp 'requests'
$Sym = @{ Tick = [string][char]0x2713; Cross = [string][char]0x2715; Bang = '!'; Info = 'i'; Chevron = '>'; Dash = '-'; Pound = 'GBP' }
$RowOrder = @('scam', 'backup', 'updates', 'windows', 'drive', 'encryption', 'battery', 'restart')
Invoke-Expression $trayText.Substring($a, $b - $a)

# ---- Load script 08 functions (config, row rules, request mapping, status writer) ----
$s08Text = [IO.File]::ReadAllText($s08, [Text.Encoding]::UTF8)
$a2 = $s08Text.IndexOf('#region ===== EDIT HERE'); $b2 = $s08Text.IndexOf('function Process-Requests')
$AssetId = '4321'; $CustomerId = '99'
$Utf8NoBom = New-Object System.Text.UTF8Encoding $false
$ApiKey = 'not-used-in-tests'
$SyncroHome = 'https://technicalmerritt.syncromsp.com/'
# Load the config block and the helper and rule functions. The Windows path
# constants in 'Fixed settings' are skipped, so this runs on Linux too.
$cfgEnd = $s08Text.IndexOf('#endregion', $a2)
Invoke-Expression $s08Text.Substring($a2, $cfgEnd - $a2)
$h1 = $s08Text.IndexOf('#region Helpers')
Invoke-Expression $s08Text.Substring($h1, $b2 - $h1)

# ---- Tray: status.ini parsing and headline ----
$ini = @"
[Summary]
Member=Backed Test Customer
Tier=Backed Complete membership
LastChecked=13 Dec 2026, 15:46
[Rows]
Order=scam,backup,updates
[Row.scam]
Title=Scam check
Level=ok
Text=No remote-control tools found
[Row.backup]
Title=Backups
Level=warning
Text=OneDrive is signed in, but your folders are not being backed up yet.
[Row.updates]
Title=Security updates
Level=ok
Text=Up to date (last installed 19 days ago)
[Tips]
Tip1=Hang up on remote-access calls.
"@
[IO.File]::WriteAllText($StatusFile, $ini, $Utf8NoBom)
$parsed = Read-Ini $StatusFile
Check 'ini: reads summary member' ((Get-Val $parsed 'Summary' 'Member') -eq 'Backed Test Customer')
Check 'ini: reads tip' ((Get-Val $parsed 'Tips' 'Tip1') -eq 'Hang up on remote-access calls.')
$rows = Get-Rows $parsed
Check 'rows: three rows in declared order' (($rows | ForEach-Object Key) -join ',' -eq 'scam,backup,updates')
Check 'headline: computed as needs a look when one warning' ((Get-Headline $parsed $rows) -eq 'Something needs a look')
Check 'headline: empty file says not set up' ((Get-Headline ([ordered]@{}) @()) -like 'Backed is not set up*')
Check 'icon: worst level is warning' ((Get-Worst $rows) -eq 2)
Check 'levels: words match the four-level scheme' ((Get-LevelStyle 'critical').Word -eq 'Action needed' -and (Get-LevelStyle 'info').Word -eq 'For information')

# ---- Tray: PIN check against the shipped placeholder ----
$pinLine = ([IO.File]::ReadAllText($s08, [Text.Encoding]::UTF8) -split "`n" | Where-Object { $_ -like '$PinConfig = *' } | Select-Object -First 1)
$pinLine = $pinLine.Substring($pinLine.IndexOf("'") + 1).TrimEnd("'", "`r")
[IO.File]::WriteAllText($PinFile, $pinLine, $Utf8NoBom)
Check 'pin: 0000 accepted by tray' (Test-Pin '0000')
Check 'pin: 1234 refused' (-not (Test-Pin '1234'))
Check 'pin: placeholder flag seen' (Test-PinPlaceholder)

# ---- Tray: help request file ----
$id = Send-Request -Kind 'help' -Subject "Printer`tnot working" -Message ('It is stopping me working ' + [char]0x00E9) -Urgency 'stopping'
$reqFile = Join-Path $RequestDir "$id.json"
Check 'request: file written, no tmp left' ((Test-Path $reqFile) -and -not (Test-Path "$reqFile.tmp"))
$req = [IO.File]::ReadAllText($reqFile, [Text.Encoding]::UTF8) | ConvertFrom-Json
Check 'request: fields present' ($req.kind -eq 'help' -and $req.urgency -eq 'stopping' -and $req.id -eq $id)
Check 'request: non-ASCII and tabs stripped from message' ($req.message -notmatch '[^\x20-\x7E\n]' -and $req.subject -notmatch "`t")

# ---- Script 08: rows from the screenshot values ----
$asset = [pscustomobject]@{ properties = [pscustomobject]@{
    'Remote tools found' = 'None'
    'Backup status' = 'OneDrive is signed in, but your folders are not being backed up yet.'
    'Last update installed' = 'Up to date (last installed 19 days ago)'
    'Win11 ready' = 'Windows 11, still supported'
    'Drive health' = 'Healthy'
    'BitLocker status' = 'Not encrypted (normal for many home PCs)'
    'Battery health' = '97%'
    'Health snapshot' = 'Something needs a look'
    'Backed message' = ''
} }
$customer = [pscustomobject]@{ fullname = 'Backed Test Customer'; properties = [pscustomobject]@{
    'Backed' = 'Complete'; 'Backed since' = '01 Nov 2026'; 'Backed renewal' = '01 Nov 2027'; 'Devices covered' = '4' } }
$restart = [pscustomobject]@{ daysSinceRestart = 1 }
$text = Build-StatusIni -Asset $asset -Customer $customer -Restart $restart -CoveredCount 3
$outFile = Join-Path $tmp 'out.ini'
[IO.File]::WriteAllText($outFile, $text, $Utf8NoBom)
$o = Read-Ini $outFile
Check 'build: headline from health snapshot' ((Get-Val $o 'Summary' 'Headline') -eq 'Something needs a look')
Check 'build: member name' ((Get-Val $o 'Summary' 'Member') -eq 'Backed Test Customer')
Check 'build: scam row ok' ((Get-Val $o 'Row.scam' 'Level') -eq 'ok')
Check 'build: backup row warns with plain words' ((Get-Val $o 'Row.backup' 'Level') -eq 'warning' -and (Get-Val $o 'Row.backup' 'Text') -match 'not backed up')
Check 'build: updates 19 days ok' ((Get-Val $o 'Row.updates' 'Text') -eq 'Up to date (last installed 19 days ago)')
Check 'build: battery 97% ok' ((Get-Val $o 'Row.battery' 'Level') -eq 'ok' -and (Get-Val $o 'Row.battery' 'Text') -eq '97% of original capacity')
Check 'build: restart 1 day ok' ((Get-Val $o 'Row.restart' 'Text') -eq 'Last proper restart 1 day ago')
Check 'build: allowance 4, covered 3' ((Get-Val $o 'Membership' 'Allowance') -eq '4' -and (Get-Val $o 'Membership' 'Covered') -eq '3')
Check 'build: before-ring line 2 filled in' ((Get-Val $o 'BeforeRing' 'Line2') -eq 'Your membership: Complete. It covers 4 PCs.')
Check 'build: tips written' ((Get-Val $o 'Tips' 'Tip1') -ne '')
Check 'build: tray order matches written rows' ((Get-Val $o 'Rows' 'Order') -eq 'scam,backup,updates,windows,drive,encryption,battery,restart')
Check 'build: round trip gives eight rows' ((Get-Rows $o).Count -eq 8)
Check 'build: asset link on Syncro host only' ((Get-Val $o 'Device' 'AssetUrl').StartsWith('https://technicalmerritt.syncromsp.com/'))

# ---- Script 08: edge rules ----
Check 'battery: 40% left is worn/replace, not ok' ((Get-BatteryRow '60%').Level -eq 'warning')
Check 'battery: unreadable is info' ((Get-BatteryRow 'n/a').Level -eq 'info')
Check 'updates: 90 days is critical' ((Get-UpdatesRow '90 days ago').Level -eq 'critical')
Check 'restart: 20 days is critical' ((Get-RestartRow ([pscustomobject]@{daysSinceRestart=20})).Level -eq 'critical')
Check 'backup: last backup yesterday is ok' ((Get-BackupRow ('Last backup ' + (Get-Date).AddDays(-1).ToString('d MMM yyyy', [Globalization.CultureInfo]::InvariantCulture) + ', 03:10. 42 GB stored of 250 GB.')).Level -eq 'ok')
Check 'backup: last backup 9 days ago warns' ((Get-BackupRow ('Last backup ' + (Get-Date).AddDays(-9).ToString('d MMM yyyy', [Globalization.CultureInfo]::InvariantCulture) + ', 03:10.')).Level -eq 'warning')
Check 'scam: remote tool present is critical' ((Get-ScamRow 'AnyDesk found').Level -eq 'critical')

# ---- Script 08: requests to tickets (mapping only, no Syncro calls) ----
Check 'subject: stopping work prefix' ((Get-Subject ([pscustomobject]@{kind='help';urgency='stopping';subject='Printer'})) -eq '[Stopping work] Printer')
Check 'subject: scam prefix' ((Get-Subject ([pscustomobject]@{kind='scam';urgency='today';subject='Call from bank'})) -eq '[Scam check] Call from bank')
Check 'priority: stopping is High' ((Get-Priority ([pscustomobject]@{kind='help';urgency='stopping'})) -eq 'High')
Check 'priority: can wait is Low' ((Get-Priority ([pscustomobject]@{kind='help';urgency='later'})) -eq 'Low')
Check 'stage: resolved shows Finished' ((Get-Stage 'Resolved - Ask for Review') -eq 'Finished')
Check 'stage: in progress shows John working' ((Get-Stage 'In Progress') -eq 'John is working on it')

# ---- Battery bands from script 02 snippet (same bands as TM Toolset) ----
$bandText = [IO.File]::ReadAllText((Join-Path $here 'syncro\snippets\battery-band.ps1'), [Text.Encoding]::UTF8)
Invoke-Expression $bandText
Check 'band: 3% wear reads 97%' ((Get-BatteryFieldText 3) -eq '97%')
Check 'band: 20% wear is Good' ((Get-BatteryBand 20).Customer -eq 'Good')
Check 'band: 30% wear is Worn' ((Get-BatteryBand 30).Customer -eq 'Worn')
Check 'band: 45% wear is Replace soon' ((Get-BatteryBand 45).Customer -eq 'Replace soon')
Check 'band: unreadable is Unknown' ((Get-BatteryFieldText $null) -eq 'Unknown')

Remove-Item -Recurse -Force $tmp
Write-Output ''
Write-Output "Passed: $script:pass   Failed: $script:fail"
if ($script:fail -gt 0) { exit 1 } else { exit 0 }
