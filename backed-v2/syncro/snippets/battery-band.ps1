# Battery bands for Backed script 02 (paste into script 02).
# Copied from TM Toolset src/renderer/battery-grade.js so the tray, the monthly
# report and the bench give the same answer:
#   wear under 15      Healthy
#   wear 15 to 24.9    Some wear (normal for an older laptop)
#   wear 25 to 39.9    Worn: worth offering a replacement
#   wear 40 and over   Replace soon
# Field written: "Battery health" = the percentage the battery still holds, e.g. "97%".
# ASCII ONLY.

function Get-BatteryBand {
    param([Nullable[double]]$WearPct)
    if ($null -eq $WearPct) {
        return @{ Health = $null; Customer = 'Unknown'; Verdict = 'Battery wear could not be read on this PC.' }
    }
    $wear   = [Math]::Max(0, [Math]::Min(100, [double]$WearPct))
    $health = [int][Math]::Max(1, [Math]::Min(100, [Math]::Round(100 - $wear)))
    if ($wear -ge 40) { return @{ Health = $health; Customer = 'Replace soon'; Verdict = "Heavily worn: it holds $health% of its design capacity." } }
    if ($wear -ge 25) { return @{ Health = $health; Customer = 'Worn';         Verdict = "Noticeable wear: it holds $health% of its design capacity." } }
    if ($wear -ge 15) { return @{ Health = $health; Customer = 'Good';         Verdict = "Some wear (holds $health%), normal for an older laptop." } }
    return @{ Health = $health; Customer = 'Good'; Verdict = "Battery is in good health: it holds $health% of its design capacity." }
}

# Field text for the tray, e.g. "97%". Use it as the value of the "Battery health" field.
function Get-BatteryFieldText {
    param([Nullable[double]]$WearPct)
    $b = Get-BatteryBand $WearPct
    if ($null -eq $b.Health) { return 'Unknown' }
    return "$($b.Health)%"
}
