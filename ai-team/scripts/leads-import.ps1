# Imports a lead list (a Lead Studio CSV export, or any CSV with similar columns) into your tracker's Leads_Final tab.
# It never sends anything and never changes a lead that is already there: it only adds new rows (mode append_only).
#  1. Reads the CSV. Column names can vary: Company, Domain, Website, Country / Country (tool), Contact / Name,
#     Email / Email picked / Emails, Phone / Phone(s), WhatsApp, Source.
#  2. Skips duplicates: the same email or company domain twice in the file, leads you imported before
#     (state\leads\leads.csv), addresses or domains in state\suppression.csv, people already in outreach.md, and
#     (when the tracker is set up) leads already in Leads_Final by email or website domain.
#  3. Holds, but still adds, leads you may not cold-email: Canada (no cold email there) and personal addresses
#     (gmail and similar). Their Status says why.
#  4. Adds the rest to state\leads\leads.csv and queues one "lead_added" tracker event each; push-tracker.ps1 adds the
#     rows once you approved the Leads_Final tab (Settings > Tracker). A report of every row goes to
#     state\leads\import-<time>.csv and the summary to state\leads\last-import.json (shown in the Work tab).
param([Parameter(Mandatory)][string]$File)
. "$PSScriptRoot\lib.ps1"
Import-Env
function Say([string]$Text) { [Console]::Out.WriteLine($Text) }
if (-not (Test-Path -LiteralPath $File)) { Say "No such file: $File"; exit 1 }
if ([IO.Path]::GetExtension($File).ToLower() -ne '.csv') { Say 'Pick a .csv file (in Lead Studio: Export > CSV).'; exit 1 }

$leadDir = Join-Path $Team 'state\leads'; New-Item -ItemType Directory -Force $leadDir | Out-Null
$ledger = Join-Path $leadDir 'leads.csv'
$utf8 = New-Object System.Text.UTF8Encoding $false
$FreeMail = @('gmail.com', 'googlemail.com', 'yahoo.com', 'hotmail.com', 'outlook.com', 'live.com', 'icloud.com', 'aol.com',
  'proton.me', 'protonmail.com', 'gmx.com', 'yandex.com', 'mail.com', 'zoho.com', 'msn.com', 'me.com')

function Get-Domain([string]$Text) {
  $t = "$Text".Trim().ToLower()
  if (-not $t) { return '' }
  if ($t -match '@') { $t = ($t -split '@')[-1] }
  $t = $t -replace '^[a-z]+://', '' -replace '^www\.', ''
  return (($t -split '[/?#:\s]')[0]).Trim('.')
}
function Get-Col($Row, [string[]]$Names) {
  foreach ($n in $Names) {
    foreach ($p in $Row.PSObject.Properties) { if ($p.Name.Trim().ToLower() -eq $n.ToLower() -and "$($p.Value)".Trim()) { return "$($p.Value)".Trim() } }
  }
  return ''
}
function Get-FirstEmail([string]$Text) {
  $m = [regex]::Match("$Text", '[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}')
  if ($m.Success) { return $m.Value.ToLower() } else { return '' }
}

# ---------- what we already have ----------
$haveEmail = @{}; $haveDomain = @{}
function Add-Have([string]$Email, [string]$Domain, [string]$Why) {
  if ($Email) { $haveEmail[$Email.ToLower()] = $Why }
  if ($Domain -and $FreeMail -notcontains $Domain) { $haveDomain[$Domain] = $Why }
}
if (Test-Path $ledger) { foreach ($r in (Import-Csv $ledger -Encoding UTF8)) { Add-Have "$($r.Email)" (Get-Domain "$($r.Website)") 'imported before' } }
$out = Join-Path $Team 'state\memory\outreach.md'
if (Test-Path $out) {
  foreach ($line in Get-Content $out -Encoding UTF8) {
    if ($line -match '^\s*\|\s*\d{4}-\d{2}-\d{2}\s*\|') { $e = Get-FirstEmail $line; if ($e) { Add-Have $e (Get-Domain $e) 'already emailed (outreach.md)' } }
  }
}
$supp = @{}
$sf = Join-Path $Team 'state\suppression.csv'
if (Test-Path $sf) { foreach ($r in (Import-Csv $sf -Encoding UTF8)) { $x = "$($r.address)".Trim().ToLower().TrimStart('@'); if ($x) { $supp[$x] = $true } } }
$trackerRead = $false
if ($env:TRACKER_WEBHOOK_URL -and $env:TRACKER_WEBHOOK_SECRET) {
  try {
    $body = @{ secret = $env:TRACKER_WEBHOOK_SECRET; action = 'read'; tab = 'Leads_Final'; columns = @('Email', 'Website', 'Alt emails') } | ConvertTo-Json -Compress
    $r = Invoke-RestMethod -Method Post -Uri $env:TRACKER_WEBHOOK_URL -ContentType 'application/json; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($body)) -TimeoutSec 120
    if ($r.ok) {
      foreach ($row in @($r.rows | Select-Object -Skip 1)) {
        $cells = @($row)
        Add-Have (Get-FirstEmail "$($cells[0])") (Get-Domain "$($cells[1])") 'already in Leads_Final'
        foreach ($m in [regex]::Matches("$($cells[2])", '[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}')) { Add-Have $m.Value.ToLower() '' 'already in Leads_Final' }
      }
      $trackerRead = $true
    } else { Say "Could not read Leads_Final ($($r.error)); paste the new tracker-append.gs and deploy a new version. Checking against this PC only." }
  } catch { Say "Could not read Leads_Final ($(Get-Short1 "$($_.Exception.Message)" 120)). Checking against this PC only." }
} else { Say 'Tracker is not set up, so leads are checked against this PC only.' }

# ---------- the file ----------
try { $rows = @(Import-Csv -LiteralPath $File -Encoding UTF8) } catch { Say "Could not read the CSV: $($_.Exception.Message)"; exit 1 }
if (-not $rows.Count) { Say 'The CSV has no rows.'; exit 1 }
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$idBase = 'L' + (Get-Date -Format 'yyMMdd')
$n = 0
if (Test-Path $ledger) { $n = @(Import-Csv $ledger -Encoding UTF8 | Where-Object { "$($_.ID)" -like "$idBase-*" }).Count }
$report = New-Object System.Collections.Generic.List[object]
$added = New-Object System.Collections.Generic.List[object]
$cnt = [ordered]@{ rows = $rows.Count; added = 0; held = 0; duplicate = 0; suppressed = 0; no_email = 0 }
$seenEmail = @{}; $seenDomain = @{}
foreach ($row in $rows) {
  $company = Get-Col $row @('Company', 'Company name', 'Business', 'Name')
  $email = Get-FirstEmail (Get-Col $row @('Email', 'Email picked', 'Emails', 'Email address', 'E-mail'))
  $website = Get-Col $row @('Website', 'Url', 'Site', 'Domain')
  $domain = Get-Domain $(if ($website) { $website } else { $email })
  if ($website -and $website -notmatch '^https?://') { $website = "https://$website" }
  $country = Get-Col $row @('Country', 'Country (tool)', 'Location')
  $contact = Get-Col $row @('Contact', 'Contact name', 'Person', 'Full name')
  $phone = Get-Col $row @('Phone', 'Phone(s)', 'Phones', 'Telephone')
  $wa = Get-Col $row @('WhatsApp', 'Whatsapp', 'WA')
  $source = Get-Col $row @('Source')
  if (-not $source) { $source = "Lead Studio import $Today" }
  $res = ''
  if (-not $email) { $res = 'no email'; $cnt.no_email++ }
  elseif ($supp.ContainsKey($email) -or ($domain -and $supp.ContainsKey($domain))) { $res = 'suppressed'; $cnt.suppressed++ }
  elseif ($seenEmail.ContainsKey($email) -or ($domain -and $seenDomain.ContainsKey($domain))) { $res = 'duplicate in this file'; $cnt.duplicate++ }
  elseif ($haveEmail.ContainsKey($email)) { $res = "duplicate: $($haveEmail[$email])"; $cnt.duplicate++ }
  elseif ($domain -and $FreeMail -notcontains $domain -and $haveDomain.ContainsKey($domain)) { $res = "duplicate company: $($haveDomain[$domain])"; $cnt.duplicate++ }
  if ($email) { $seenEmail[$email] = $true }
  if ($domain -and $FreeMail -notcontains $domain) { $seenDomain[$domain] = $true }
  if (-not $res) {
    $status = 'New (app import)'
    $edom = Get-Domain $email
    if ($country -match '^\s*(canada|ca)\s*$') { $status = 'Hold - no cold email (Canada)'; $cnt.held++ }
    elseif ($FreeMail -contains $edom) { $status = 'Hold - personal address'; $cnt.held++ }
    else { $cnt.added++ }
    $n++
    $id = '{0}-{1:00}' -f $idBase, $n
    $lead = [pscustomobject]@{ ID = $id; Date = $Today; Company = $(if ($company) { $company } else { $domain }); Country = $country
      Website = $website; Contact = $contact; Email = $email; Phone = $phone; WhatsApp = $wa; Source = $source; Status = $status; File = [IO.Path]::GetFileName($File) }
    $added.Add($lead)
    $res = if ($status -like 'Hold*') { $status } else { 'added' }
  }
  $report.Add([pscustomobject]@{ Company = $company; Email = $email; Website = $website; Country = $country; Result = $res })
}

$queue = Join-Path $Team 'state\tracker-queue.jsonl'
foreach ($l in $added) {
  $ev = [ordered]@{ event = 'lead_added'; key = "lead|$($l.Email)"; date = $Today; fields = [ordered]@{
    date = $Today; id = $l.ID; company = $l.Company; country = $l.Country; website = $l.Website; contact = $l.Contact; email = $l.Email
    phone = $l.Phone; whatsapp = $l.WhatsApp; source = $l.Source; status = $l.Status; email_type = $(if ($l.Status -eq 'Hold - personal address') { 'personal (free mail)' } else { 'from import, not checked' }) } }
  [IO.File]::AppendAllText($queue, (($ev | ConvertTo-Json -Depth 4 -Compress) + "`r`n"), $utf8)
}
if ($added.Count) {
  if (Test-Path $ledger) { $added | Export-Csv $ledger -Append -NoTypeInformation -Encoding UTF8 }
  else { $added | Export-Csv $ledger -NoTypeInformation -Encoding UTF8 }
}
$repFile = Join-Path $leadDir "import-$stamp.csv"
$report | Export-Csv $repFile -NoTypeInformation -Encoding UTF8
$sum = [ordered]@{ at = (Get-Date -Format 'yyyy-MM-dd HH:mm'); file = [IO.Path]::GetFileName($File); report = "state\leads\import-$stamp.csv"; tracker_checked = $trackerRead }
foreach ($k in $cnt.Keys) { $sum[$k] = $cnt[$k] }
($sum | ConvertTo-Json) | Set-Content (Join-Path $leadDir 'last-import.json') -Encoding UTF8
Write-Audit -Action 'leads_imported' -File ([IO.Path]::GetFileName($File)) -Note "rows $($cnt.rows), added $($cnt.added), held $($cnt.held), duplicate $($cnt.duplicate), suppressed $($cnt.suppressed), no email $($cnt.no_email)"
Say "Leads import: $($cnt.rows) row(s): $($cnt.added) new, $($cnt.held) held (added with a Hold status), $($cnt.duplicate) duplicate(s), $($cnt.suppressed) suppressed, $($cnt.no_email) without an email."
if (-not $trackerRead) { Say 'Not checked against Leads_Final (see above), so a lead already there may be skipped only by email when the tracker update runs.' }
if ($added.Count) { Say 'They go to Leads_Final at the next tracker update (Settings > Tracker > Update now), once that tab is approved.' }
Say "Report of every row: state\leads\import-$stamp.csv"
