# Checks every .ps1 under ai-team\scripts the way Windows PowerShell 5.1 reads it (1 Jan 2027, after the 2f23a37 build
# break): a file with no byte-order mark is read as the ANSI code page, so any non-ASCII character (a euro sign, an
# en dash, a curly quote) can break the quoting. So: (1) every byte must be ASCII, (2) every file must parse.
# Run: powershell -NoProfile -ExecutionPolicy Bypass -File .\test-scripts.ps1   (exit code 1 on any problem)
$ErrorActionPreference = 'Stop'
$bad = 0
$Programs = @('git', 'gh', 'npm', 'npx', 'pnpm', 'yarn', 'node', 'wp', 'php', 'composer', 'shopify', 'claude', 'gemini', 'agy',
  'curl', 'ssh', 'scp', 'bash', 'python', 'py', 'winget', 'robocopy', 'taskkill', 'tasklist', 'schtasks', 'tar', 'ffmpeg', 'cmd', 'powershell', 'pwsh', 'where', 'whoami', 'cargo', 'rustc')
$files = @(Get-ChildItem -Path $PSScriptRoot -Recurse -Filter *.ps1 -File)
# Windows-1252, the usual ANSI code page: its 0x82, 0x91 to 0x94 bytes are curly quotes, which PowerShell reads as
# quote marks (that is what broke lib.ps1). PowerShell 7 needs the code-page provider to know 1252.
try { $ansi = [System.Text.Encoding]::GetEncoding(1252) } catch {
  [System.Text.Encoding]::RegisterProvider([System.Text.CodePagesEncodingProvider]::Instance); $ansi = [System.Text.Encoding]::GetEncoding(1252) }
foreach ($f in $files) {
  $bytes = [IO.File]::ReadAllBytes($f.FullName)
  $line = 1; $col = 0; $hits = @()
  for ($i = 0; $i -lt $bytes.Length; $i++) {
    if ($bytes[$i] -eq 10) { $line++; $col = 0; continue }
    $col++
    if ($bytes[$i] -gt 127 -and $hits.Count -lt 5) { $hits += "line $line col $col (byte 0x{0:X2})" -f $bytes[$i] }
  }
  if ($hits.Count) { $bad++; Write-Host "NON-ASCII $($f.Name): $($hits -join ', '). Use [char]0x20AC or a \u escape in a regex instead." }
  # Parse the text as Windows PowerShell 5.1 would read a file with no BOM (one byte, one character).
  $tokens = $null; $errs = $null
  $ast = [System.Management.Automation.Language.Parser]::ParseInput($ansi.GetString($bytes), [ref]$tokens, [ref]$errs)
  # A function with a program's name (like Git) calls itself instead of the program, because PowerShell finds
  # functions first and names are not case sensitive. That was the K9 "call depth overflow" (2 Jan 2027).
  foreach ($fn in @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true))) {
    $nm = "$($fn.Name)".ToLower()
    $isProgram = ($Programs -contains $nm) -or [bool](Get-Command $nm -CommandType Application -ErrorAction SilentlyContinue)
    if ($isProgram) { $bad++; Write-Host "SHADOW $($f.Name) line $($fn.Extent.StartLineNumber): function $($fn.Name) has the name of a program. Rename it (Invoke-$($fn.Name))." }
  }
  if ($errs -and $errs.Count) { $bad++; foreach ($e in @($errs) | Select-Object -First 3) { Write-Host "PARSE $($f.Name) line $($e.Extent.StartLineNumber): $($e.Message)" } }
}
Write-Host "$($files.Count) script(s) checked, $bad problem(s)."
if ($bad) { exit 1 }
