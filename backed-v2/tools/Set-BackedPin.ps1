# Set-BackedPin.ps1: makes the technician PIN hash for Backed script 08.
# Run it on any PC (no admin needed). It stores nothing and sends nothing.
# Then paste the single line it prints into $PinConfig at the top of script 08 in Syncro.
#
# Usage:  powershell -NoProfile -ExecutionPolicy Bypass -File .\Set-BackedPin.ps1
# ASCII ONLY.

$ErrorActionPreference = 'Stop'
$first  = Read-Host -AsSecureString 'New technician PIN (4 to 12 digits)'
$second = Read-Host -AsSecureString 'Type it again'
$p1 = [Runtime.InteropServices.Marshal]::PtrToStringBSTR([Runtime.InteropServices.Marshal]::SecureStringToBSTR($first))
$p2 = [Runtime.InteropServices.Marshal]::PtrToStringBSTR([Runtime.InteropServices.Marshal]::SecureStringToBSTR($second))

if ($p1 -ne $p2) { throw 'The two PINs do not match. Nothing was made.' }
if ($p1 -notmatch '^\d{4,12}$') { throw 'The PIN must be 4 to 12 digits. Nothing was made.' }
if ($p1 -in @('0000', '1234', '1111')) { throw 'Choose a PIN that is not an obvious one. Nothing was made.' }

$iterations = 200000
$salt = New-Object byte[] 16
[Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($salt)
$kdf  = New-Object Security.Cryptography.Rfc2898DeriveBytes($p1, $salt, $iterations, [Security.Cryptography.HashAlgorithmName]::SHA256)
$hash = $kdf.GetBytes(32)
$p1 = $null; $p2 = $null

$obj = [ordered]@{
    algorithm  = 'PBKDF2-SHA256'
    iterations = $iterations
    salt       = [Convert]::ToBase64String($salt)
    hash       = [Convert]::ToBase64String($hash)
    placeholder = $false
}
Write-Output 'Paste this whole line into $PinConfig in script 08 (keep the single quotes):'
Write-Output ("`$PinConfig = '" + ($obj | ConvertTo-Json -Compress) + "'")
