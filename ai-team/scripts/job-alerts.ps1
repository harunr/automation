# Collects today's job leads before the evening run (read only; nothing is applied to or replied to):
#  1. Job alert emails in your Zoho mailbox from the last 3 days (LinkedIn, Indeed, Glassdoor, Wellfound and the
#     senders in JOB_ALERT_SENDERS): the job links in them, without the tracking part.
#  2. Public job feeds in config\job-feeds.json (We Work Remotely RSS, Remote OK), kept only if the title matches.
# Writes ai-team\inbox\leads\jobs-<today>-alerts.txt (title | company | link | source), which lead-growth reads as part
# of today's job list. Links already listed in the last 7 days are left out. JOB_ALERTS_SOURCE=none turns the mail part off.
param([int]$Days = 3)
. "$PSScriptRoot\lib.ps1"
Import-Env
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
function Say([string]$t) { [Console]::Out.WriteLine($t) }
$jobs = New-Object System.Collections.Generic.List[object]
$seen = @{}
# Links already on a job list in the last 7 days.
$leadDir = Join-Path $Team 'inbox\leads'
New-Item -ItemType Directory -Force $leadDir | Out-Null
$cut = (Get-Date).AddDays(-7)
foreach ($f in @(Get-ChildItem $leadDir -Filter 'jobs-*.txt' -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -ge $cut -and $_.Name -ne "jobs-$Today-alerts.txt" })) {
  foreach ($m in [regex]::Matches((Get-Content $f.FullName -Raw -Encoding UTF8), 'https?://\S+')) { $seen[$m.Value.TrimEnd('|', ',', ')')] = 1 }
}
foreach ($f in @(Get-ChildItem (Join-Path $Team 'outbox\reports') -Filter '*-jobs.csv' -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -ge $cut })) {
  try { foreach ($r in @(Import-Csv $f.FullName -Encoding UTF8)) { if ($r.link) { $seen["$($r.link)"] = 1 } } } catch {}
}
function Add-Job([string]$Title, [string]$Company, [string]$Link, [string]$Source) {
  $Title = ([Net.WebUtility]::HtmlDecode($Title) -replace '\s+', ' ' -replace '\|', '/').Trim()
  $Company = ([Net.WebUtility]::HtmlDecode($Company) -replace '\s+', ' ' -replace '\|', '/').Trim()
  if (-not $Link -or $seen.ContainsKey($Link)) { return $false }
  if ("$Title $Company" -match '(?i)\b(india|pakistan)\b( only)?') { return $false }
  $seen[$Link] = 1
  $jobs.Add([pscustomobject]@{ title = $(if ($Title) { $Title } else { '(title in the link)' }); company = $Company; link = $Link; source = $Source })
  return $true
}
# Turns a link from an alert email into the job's own page, without tracking.
function Get-JobLink([string]$u) {
  $u = [Net.WebUtility]::HtmlDecode($u)
  if ($u -match 'linkedin\.com/(?:comm/)?jobs/view/(\d{6,})') { return "https://www.linkedin.com/jobs/view/$($Matches[1])/" }
  if ($u -match 'indeed\.[a-z.]+/.*[?&]jk=([0-9a-f]{10,20})') { return "https://www.indeed.com/viewjob?jk=$($Matches[1])" }
  if ($u -match '^(https://(?:www\.)?glassdoor\.[a-z.]+/job-listing/[^?#"\s]+)') { return $Matches[1] }
  if ($u -match '^(https://wellfound\.com/jobs/\d+[^?#"\s]*)') { return $Matches[1] }
  return ''
}

# 1. Job alert emails (Zoho, read only).
$mailN = 0
if ("$env:JOB_ALERTS_SOURCE" -ne 'none' -and $env:ZOHO_REFRESH_TOKEN -and $env:ZOHO_ACCOUNT_ID) {
  $senders = @('jobalerts-noreply@linkedin.com', 'jobs-noreply@linkedin.com', 'alert@indeed.com', 'noreply@indeed.com', 'noreply@glassdoor.com', 'team@hi.wellfound.com')
  if ($env:JOB_ALERT_SENDERS) { $senders += @($env:JOB_ALERT_SENDERS -split '[,;\s]+' | Where-Object { $_ -match '^[^@\s]+@[^@\s]+\.[a-z]{2,}$' }) }
  try {
    $base = Get-ZohoBase; $h = @{ Authorization = "Zoho-oauthtoken $(Get-ZohoToken)" }; $acc = $env:ZOHO_ACCOUNT_ID
    $since = [DateTimeOffset]::Now.AddDays(-$Days).ToUnixTimeMilliseconds()
    foreach ($s in @($senders | Select-Object -Unique)) {
      $list = @()
      try { $list = @((Invoke-RestMethod -Uri "$base/accounts/$acc/messages/search?searchKey=$([uri]::EscapeDataString("sender:$s"))&limit=20" -Headers $h -TimeoutSec 60).data) } catch { continue }
      foreach ($m in @($list | Where-Object { $_ -and [int64]"$($_.receivedTime)" -ge $since })) {
        try {
          $c = (Invoke-RestMethod -Uri "$base/accounts/$acc/folders/$($m.folderId)/messages/$($m.messageId)/content" -Headers $h -TimeoutSec 60).data.content
          $mailN++
          foreach ($a in [regex]::Matches("$c", '(?is)<a[^>]+href="([^"]+)"[^>]*>(.*?)</a>')) {
            $link = Get-JobLink $a.Groups[1].Value
            if (-not $link) { continue }
            $txt = ($a.Groups[2].Value -replace '<[^>]+>', ' ' -replace '\s+', ' ').Trim()
            if ($txt -match '(?i)^(view job|apply|see job|view|apply now)$') { $txt = '' }
            $null = Add-Job $txt '' $link "alert email from $s"
          }
        } catch { Write-Log 'jobs' "alert mail $($m.messageId) not read: $($_.Exception.Message)" }
      }
    }
  } catch { Say "Job alert mail not read: $($_.Exception.Message)"; Write-Log 'jobs' "job alerts: $_" }
}

# 2. Public job feeds.
$cfg = $null
try { $cfg = Get-Content (Join-Path $Team 'config\job-feeds.json') -Raw -Encoding UTF8 | ConvertFrom-Json } catch {}
$kw = @($cfg.keywords | Where-Object { $_ })
function Test-Fit([string]$Text) { if (-not $kw.Count) { return $true }; foreach ($k in $kw) { if ($Text.ToLower().Contains("$k".ToLower())) { return $true } }; return $false }
$feedN = 0
foreach ($fd in @($cfg.feeds | Where-Object { $_ -and $_.on -ne $false -and "$($_.url)" -match '^https://' })) {
  try {
    $r = Invoke-WebRequest -Uri "$($fd.url)" -UseBasicParsing -TimeoutSec 45 -UserAgent 'WebtrickerAI-jobs/1.0 (personal job search)'
    $body = if ($r.Content -is [byte[]]) { [Text.Encoding]::UTF8.GetString($r.Content) } else { "$($r.Content)" }
    $cutoff = (Get-Date).AddDays(-$Days)
    if ("$($fd.type)" -eq 'remoteok') {
      foreach ($j in @($body | ConvertFrom-Json | Where-Object { $_.position -and $_.url })) {
        $when = try { [datetime]"$($j.date)" } catch { Get-Date }
        if ($when -lt $cutoff -or -not (Test-Fit "$($j.position) $(@($j.tags) -join ' ')")) { continue }
        if (Add-Job "$($j.position)" "$($j.company)" "$($j.url)" "$($fd.name) (remoteok.com)") { $feedN++ }
      }
    } else {
      foreach ($it in [regex]::Matches($body, '(?is)<item>(.*?)</item>')) {
        $x = $it.Groups[1].Value
        $title = [regex]::Match($x, '(?is)<title>(?:<!\[CDATA\[)?(.*?)(?:\]\]>)?</title>').Groups[1].Value
        $link = [regex]::Match($x, '(?is)<link>(.*?)</link>').Groups[1].Value.Trim()
        $date = [regex]::Match($x, '(?is)<pubDate>(.*?)</pubDate>').Groups[1].Value
        $when = try { [datetime]$date } catch { Get-Date }
        if ($when -lt $cutoff -or $link -notmatch '^https://' -or -not (Test-Fit $title)) { continue }
        $company = ''; if ($title -match '^(.*?):\s*(.+)$') { $company = $Matches[1]; $title = $Matches[2] }
        if (Add-Job $title $company $link "$($fd.name)") { $feedN++ }
      }
    }
  } catch { Say "$($fd.name): not read ($($_.Exception.Message))"; Write-Log 'jobs' "feed $($fd.id) failed" }
}

$out = Join-Path $leadDir "jobs-$Today-alerts.txt"
$lines = @($jobs | Select-Object -First 40 | ForEach-Object { "$($_.title) | $($_.company) | $($_.link) | $($_.source)" })
if ($lines.Count) { [IO.File]::WriteAllText($out, ($lines -join "`r`n") + "`r`n", (New-Object Text.UTF8Encoding $false)) }
Say "Job leads: $($lines.Count) new ($mailN alert email(s) read, $feedN from job feeds). $(if ($lines.Count) { "Saved to inbox\leads\jobs-$Today-alerts.txt." })"
Write-Audit 'job_alerts' 'lead-growth' '' '' "jobs-$Today-alerts.txt" "$($lines.Count) new"
