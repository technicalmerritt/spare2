<#
.SYNOPSIS
  Backed - Technician checks (on demand). Script 13.

  Run this from Syncro against ONE computer when you need the detail: drive health and wear,
  recent blue screens and their stop codes, network, and antivirus. It changes nothing on the PC
  and writes nothing to the member's folder. Its output shows in the script's result in Syncro.

  Run as:   System
  Schedule: none. Run it on demand from the device's Scripts tab.
  Variables: none.

  The member never sees this. There is no PIN and no technician panel in the tray.
#>

function Clean([string]$s) {
    if (-not $s) { return '' }
    return (($s -replace '[\r\n|]+', ' ').Trim())
}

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

# ---- Output (read it in the script result) -------------------------------------------
Write-Output '--- Technician checks ---'
foreach ($line in $tech) { Write-Output $line }
Write-Output ("{0} check(s). Format: state|check|detail. State is ok, info, warn or alert." -f $tech.Count)
