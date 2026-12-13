# Set-BackedPin.ps1: sets the technician PIN in Backed script 08 on this PC.
# Run it from the backed-v2 folder (no admin needed). It asks for the PIN twice, then
# rewrites the $PinConfig line in syncro\08-tray-status-and-help.ps1. It stores only a salted
# hash, never the PIN, and sends nothing anywhere.
#
# Usage:  powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\Set-BackedPin.ps1
# Only the copy of script 08 in this folder is changed. Do not run this against the live
# script in Syncro.
# ASCII ONLY.

$ErrorActionPreference = 'Stop'
$target = Join-Path $PSScriptRoot '..\syncro\08-tray-status-and-help.ps1'
$target = [IO.Path]::GetFullPath($target)
if (-not (Test-Path -LiteralPath $target)) { throw "Could not find script 08 at $target. Run this from the backed-v2 folder." }

$first  = Read-Host -AsSecureString 'New technician PIN (4 to 12 digits)'
$second = Read-Host -AsSecureString 'Type it again'
$p1 = [Runtime.InteropServices.Marshal]::PtrToStringBSTR([Runtime.InteropServices.Marshal]::SecureStringToBSTR($first))
$p2 = [Runtime.InteropServices.Marshal]::PtrToStringBSTR([Runtime.InteropServices.Marshal]::SecureStringToBSTR($second))

if ($p1 -ne $p2) { throw 'The two PINs do not match. Nothing was changed.' }
if ($p1 -notmatch '^\d{4,12}$') { throw 'The PIN must be 4 to 12 digits. Nothing was changed.' }
if ($p1 -in @('0000', '1234', '1111')) { throw 'Choose a PIN that is not an obvious one. Nothing was changed.' }

$iterations = 200000
$salt = New-Object byte[] 16
[Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($salt)
$kdf  = New-Object Security.Cryptography.Rfc2898DeriveBytes($p1, $salt, $iterations, [Security.Cryptography.HashAlgorithmName]::SHA256)
$hash = $kdf.GetBytes(32)
$p1 = $null; $p2 = $null

$obj = [ordered]@{
    algorithm   = 'PBKDF2-SHA256'
    iterations  = $iterations
    salt        = [Convert]::ToBase64String($salt)
    hash        = [Convert]::ToBase64String($hash)
    placeholder = $false
}
$newLine = "`$PinConfig = '" + ($obj | ConvertTo-Json -Compress) + "'"

# Replace the one $PinConfig line, keeping the rest of the file exactly as it is
$utf8 = New-Object Text.UTF8Encoding $false
$text = [IO.File]::ReadAllText($target, $utf8)
$pattern = "(?m)^\`$PinConfig = '[^']*'[^\r\n]*"
$count = ([regex]::Matches($text, $pattern)).Count
if ($count -ne 1) { throw "Expected one `$PinConfig line in script 08, found $count. Nothing was changed." }
$updated = [regex]::Replace($text, $pattern, { param($m) $newLine })
[IO.File]::WriteAllText($target, $updated, $utf8)

Write-Output 'Done. Script 08 in this folder now has the new PIN. The PIN itself was not saved anywhere.'
Write-Output 'Check it with: Select-String -Path .\syncro\08-tray-status-and-help.ps1 -Pattern ''^\$PinConfig'''
