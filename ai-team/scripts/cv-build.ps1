# Turns the tailored CV in a job_application draft (cv_markdown) into a PDF in JOB_CV_DIR\generated and writes its
# file name and SHA-256 into the draft (cv_pdf, cv_sha256), so the CV you review is the one that is attached.
# Uses Microsoft Edge (or CV_PDF_BROWSER) in headless mode to print the page; nothing goes online.
param([Parameter(Mandatory)][string]$Date, [Parameter(Mandatory)][string]$File)
. "$PSScriptRoot\lib.ps1"
Import-Env
if ($Date -notmatch '^\d{4}-\d{2}-\d{2}$' -or $File -notmatch '^[A-Za-z0-9._-]+\.json$') { throw 'Bad draft reference.' }
$p = Join-Path $Team "outbox\drafts\$Date\$File"
$d = Get-Content $p -Raw -Encoding UTF8 | ConvertFrom-Json
if ("$($d.kind)" -ne 'job_application' -or -not "$($d.cv_markdown)".Trim()) { Write-Host "$File has no tailored CV."; exit 0 }
$dir = Get-CvDir
if (-not $dir) { Write-Host 'JOB_CV_DIR is not set; the tailored CV stays text only on the draft.'; exit 0 }
$gen = Join-Path $dir 'generated'
New-Item -ItemType Directory -Force $gen | Out-Null

function Esc([string]$t) { return [Net.WebUtility]::HtmlEncode($t) }
function Inline([string]$t) { return ((Esc $t) -replace '\*\*(.+?)\*\*', '<strong>$1</strong>') }
$html = New-Object Text.StringBuilder
$inList = $false
foreach ($raw in ("$($d.cv_markdown)" -split "`r?`n")) {
  $l = $raw.TrimEnd()
  if ($l -match '^\s*[-*]\s+(.+)$') { if (-not $inList) { [void]$html.Append('<ul>'); $inList = $true }; [void]$html.Append("<li>$(Inline $Matches[1])</li>"); continue }
  if ($inList) { [void]$html.Append('</ul>'); $inList = $false }
  if ($l -match '^###\s+(.+)$') { [void]$html.Append("<h3>$(Inline $Matches[1])</h3>") }
  elseif ($l -match '^##\s+(.+)$') { [void]$html.Append("<h2>$(Inline $Matches[1])</h2>") }
  elseif ($l -match '^#\s+(.+)$') { [void]$html.Append("<h1>$(Inline $Matches[1])</h1>") }
  elseif ($l.Trim()) { [void]$html.Append("<p>$(Inline $l)</p>") }
}
if ($inList) { [void]$html.Append('</ul>') }
$page = @"
<!DOCTYPE html><html><head><meta charset="utf-8"><title>CV</title><style>
@page { size: A4; margin: 16mm 16mm 16mm 16mm; }
body { font-family: Segoe UI, Arial, sans-serif; font-size: 10.5pt; line-height: 1.4; color: #1a1a1a; }
h1 { font-size: 20pt; margin: 0 0 2pt; } h2 { font-size: 12pt; margin: 12pt 0 4pt; padding-bottom: 2pt; border-bottom: 1px solid #ccc; text-transform: uppercase; letter-spacing: .04em; }
h3 { font-size: 11pt; margin: 8pt 0 2pt; } p { margin: 2pt 0; } ul { margin: 2pt 0 4pt 16pt; padding: 0; } li { margin: 1pt 0; }
</style></head><body>$($html.ToString())</body></html>
"@
$base = [IO.Path]::GetFileNameWithoutExtension($File) -replace '[^A-Za-z0-9-]', '-'
$name = "$Date-$base.pdf"
$tmpHtml = Join-Path ([IO.Path]::GetTempPath()) "wt-cv-$([guid]::NewGuid().ToString('N')).html"
[IO.File]::WriteAllText($tmpHtml, $page, (New-Object Text.UTF8Encoding $false))
$out = Join-Path $gen $name
$browser = $env:CV_PDF_BROWSER
if (-not $browser) {
  $browser = @("${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe", "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe") | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
}
try {
  if (-not $browser) { throw 'Microsoft Edge was not found, so the CV could not be made a PDF.' }
  if (Test-Path -LiteralPath $out) { Remove-Item -LiteralPath $out -Force }
  $uri = ([uri]$tmpHtml).AbsoluteUri
  $prof = Join-Path ([IO.Path]::GetTempPath()) "wt-cv-edge-$PID"
  $pr = Start-Process -FilePath $browser -ArgumentList @('--headless=new', '--disable-gpu', '--no-first-run', "--user-data-dir=`"$prof`"", '--no-pdf-header-footer', "--print-to-pdf=`"$out`"", $uri) -PassThru -WindowStyle Hidden
  if (-not $pr.WaitForExit(60000)) { try { $pr.Kill() } catch {}; throw 'Edge did not finish the PDF in 60 seconds.' }
  if (-not (Test-Path -LiteralPath $out) -or (Get-Item -LiteralPath $out).Length -eq 0) { throw 'Edge made no PDF.' }
  $sha = (Get-FileHash -LiteralPath $out -Algorithm SHA256).Hash.ToLower()
  $d | Add-Member -NotePropertyName cv_pdf -NotePropertyValue $name -Force
  $d | Add-Member -NotePropertyName cv_sha256 -NotePropertyValue $sha -Force
  [IO.File]::WriteAllText($p, ($d | ConvertTo-Json -Depth 8), (New-Object Text.UTF8Encoding $false))
  Write-Audit 'cv_made' "$($d.agent)" 'local' '' $File "tailored CV $name"
  Write-Host "Tailored CV saved: $out"
} catch {
  $flags = @(); if ($d.risk_flags) { $flags = @($d.risk_flags) }
  $d | Add-Member -NotePropertyName risk_flags -NotePropertyValue @(@($flags) + 'cv_check' | Select-Object -Unique) -Force
  $d | Add-Member -NotePropertyName cv_note -NotePropertyValue "CV PDF not made: $($_.Exception.Message)" -Force
  [IO.File]::WriteAllText($p, ($d | ConvertTo-Json -Depth 8), (New-Object Text.UTF8Encoding $false))
  Write-Host "CV PDF not made for ${File}: $($_.Exception.Message)"
} finally { Remove-Item -LiteralPath $tmpHtml -Force -ErrorAction SilentlyContinue }
