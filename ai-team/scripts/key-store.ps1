# Saves one key in Windows Credential Manager (WebtrickerAI:<NAME>), or removes it. The value comes on standard
# input (the desktop app sends what you typed in Settings > Keys), never as an argument, so it is not in any command
# line or log. Lists the name in config\keys-stored.txt (names only). Your .env is not changed: once a key is
# saved here, delete its line from config\.env yourself.
param([Parameter(Mandatory)][string]$Name, [switch]$Remove)
. "$PSScriptRoot\lib.ps1"
if ($Name -notmatch '^[A-Z][A-Z0-9_]{1,60}$') { throw 'A key name is capital letters, digits and _ only, like GEMINI_API_KEY.' }
if (-not (Initialize-CredApi)) { throw 'Windows Credential Manager is not available on this PC.' }
$list = Join-Path $Team 'config\keys-stored.txt'
$names = @(); if (Test-Path $list) { $names = @(Get-Content $list | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
if ($Remove) {
  [void][WtCred]::Delete("WebtrickerAI:$Name")
  $names = @($names | Where-Object { $_ -ne $Name })
  Set-Content -Path $list -Value $names -Encoding ASCII
  Write-Audit 'key_removed' '' '' '' '' $Name
  Write-Host "Removed $Name from Windows Credential Manager."
  exit 0
}
$value = [Console]::In.ReadToEnd().Trim()
if (-not $value) { throw 'No value given. Nothing was saved.' }
if ($value -match '[\r\n]') { throw 'A key is one line. Nothing was saved.' }
if (-not [WtCred]::Write("WebtrickerAI:$Name", $value)) { throw "Could not save $Name in Credential Manager." }
if ([WtCred]::Read("WebtrickerAI:$Name") -ne $value) { throw "Saved $Name but could not read it back." }
$value = $null
if ($names -notcontains $Name) { $names += $Name }
Set-Content -Path $list -Value $names -Encoding ASCII
Write-Audit 'key_saved' '' '' '' '' $Name
Write-Host "Saved $Name in Windows Credential Manager. Runs use it when config\.env has no value for it. You can now delete the $Name line from config\.env."
