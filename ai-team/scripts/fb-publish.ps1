# Publishes APPROVED facebook_post drafts to your Facebook Page through Meta's Graph API (the official Page API).
# Runs about 2 minutes after you press Approve (your Undo window) and after the midday and evening runs.
# Needs, in config\.env or Settings > Keys: FB_PUBLISH_ENABLED=true, FB_PAGE_ID (the Page's numeric id) and
# FB_PAGE_TOKEN (a Page access token with pages_manage_posts). Off until all three are set. At most FB_DAILY_MAX
# (default 2) a day. Only your Page: personal profiles and groups cannot be posted to through Meta's API.
# A draft with an image (images[0].file from the image step) goes up as a photo post with the text as its caption.
param([switch]$DryRun)
. "$PSScriptRoot\lib.ps1"
Import-Env
function Say([string]$t) { [Console]::Out.WriteLine($t) }
$csv = Join-Path $Team 'outbox\approvals.csv'
if (-not (Test-Path $csv)) { Say 'No approvals.csv yet.'; return }
if ("$env:FB_PUBLISH_ENABLED" -ne 'true' -or "$env:FB_PAGE_ID" -notmatch '^\d{5,25}$' -or -not $env:FB_PAGE_TOKEN) {
  Say 'Facebook Page publishing is off: set FB_PUBLISH_ENABLED=true, FB_PAGE_ID and FB_PAGE_TOKEN (see the setup checklist).'
  return
}
$graph = if ($env:FB_GRAPH_BASE) { $env:FB_GRAPH_BASE.TrimEnd('/') } else { 'https://graph.facebook.com/v21.0' }
$max = 2; if ("$env:FB_DAILY_MAX" -match '^\d{1,2}$') { $max = [int]$env:FB_DAILY_MAX }
$logF = Join-Path $Team 'state\fb-published.json'
$log = @{}; if (Test-Path $logF) { try { foreach ($p in (Get-Content $logF -Raw -Encoding UTF8 | ConvertFrom-Json).PSObject.Properties) { $log[$p.Name] = $p.Value } } catch {} }
$todayN = @($log.Values | Where-Object { "$($_.date)" -eq $Today }).Count
# Images the approved posts still need are made first (skipped when no image engine is set).
& "$PSScriptRoot\image-render.ps1" | Out-Null
$lk = Enter-Lock 'approvals' 2
try {
  $rows = @(Import-Csv $csv -Encoding UTF8)
  $done = 0; $failed = 0
  foreach ($r in $rows) {
    if ($r.Status -ne 'Approved' -or $r.Kind -ne 'facebook_post') { continue }
    $key = "$($r.Date)|$($r.File)"
    if ($log.ContainsKey($key)) { $r.Status = $(if ($log[$key].draft) { 'InSite' } else { 'Published' }); continue }
    if ($todayN -ge $max) { Say "Daily limit of $max Facebook posts reached; $($r.File) waits for tomorrow."; continue }
    $f = Join-Path $Team "outbox\drafts\$($r.Date)\$($r.File)"
    if (-not (Test-Path $f)) { Say "$($r.File): draft file missing, skipped"; continue }
    $d = Get-Content $f -Raw -Encoding UTF8 | ConvertFrom-Json
    if (@($d.risk_flags) | Where-Object { @('invalid', 'injected?') -contains "$_" }) { Say "$($r.File): flagged by the checker, skipped"; continue }
    $held = Test-OutputGate $d
    if ($held) { Say "$($r.File): held, not posted: $held"; Write-Audit 'fb_post_held' "$($d.agent)" 'facebook' '' $r.File (Get-Short1 $held 160); continue }
    $msg = "$($d.body)".Trim()
    if (-not $msg) { continue }
    # Approve & draft (J16): an unpublished Page post you publish yourself in Meta Business Suite; it is not counted
    # in the daily limit. Approve & publish (or a plain Approve) posts it live as before.
    $asDraft = "$($d.publish_mode)" -eq 'draft'
    $img = $null
    $first = @($d.images)[0]
    if ($first -and "$($first.file)") { $ip = Join-Path $Team "outbox\images\$($first.file)"; if (Test-Path $ip) { $img = $ip } }
    if ($DryRun) { Say "DRY RUN: would post $($r.File) to Page $env:FB_PAGE_ID$(if ($img) { ' with its image' })"; continue }
    try {
      if ($img) {
        Add-Type -AssemblyName System.Net.Http
        $hc = New-Object System.Net.Http.HttpClient
        $form = New-Object System.Net.Http.MultipartFormDataContent
        $form.Add((New-Object System.Net.Http.StringContent($msg)), 'caption')
        $form.Add((New-Object System.Net.Http.StringContent($env:FB_PAGE_TOKEN)), 'access_token')
        if ($asDraft) { $form.Add((New-Object System.Net.Http.StringContent('false')), 'published') }
        $bytes = New-Object System.Net.Http.ByteArrayContent(,[IO.File]::ReadAllBytes($img))
        $form.Add($bytes, 'source', [IO.Path]::GetFileName($img))
        $resp = $hc.PostAsync("$graph/$env:FB_PAGE_ID/photos", $form).Result
        $txt = $resp.Content.ReadAsStringAsync().Result
        if (-not $resp.IsSuccessStatusCode) { throw "HTTP $([int]$resp.StatusCode): $($txt.Substring(0, [Math]::Min(200, $txt.Length)))" }
        $res = $txt | ConvertFrom-Json
        $postId = if ($res.post_id) { "$($res.post_id)" } else { "$($res.id)" }
      } else {
        $body = @{ message = $msg; access_token = $env:FB_PAGE_TOKEN }
        if ($asDraft) { $body.published = 'false' }
        if ("$($d.target_url)" -match '^https://') { $body.link = "$($d.target_url)" }
        $res = Invoke-RestMethod -Method Post -Uri "$graph/$env:FB_PAGE_ID/feed" -Body $body -TimeoutSec 60
        $postId = "$($res.id)"
      }
      if ($asDraft) {
        $log[$key] = [pscustomobject]@{ date = ''; post_id = $postId; draft = $true }
        $r.Status = 'InSite'; $done++
        Say "SAVED $($r.File) on your Facebook Page as an unpublished post ($postId): publish it in Meta Business Suite."
        Write-Audit 'facebook_draft' $r.Agent 'facebook' '' $r.File "unpublished post $postId after your Approve & draft"
      } else {
        $log[$key] = [pscustomobject]@{ date = $Today; post_id = $postId }
        $r.Status = 'Published'; $done++; $todayN++
        Say "PUBLISHED $($r.File) on your Facebook Page (post $postId)."
        Write-Audit 'facebook_publish' $r.Agent 'facebook' '' $r.File "post $postId after your Approve"
      }
    } catch {
      $failed++
      Say "NOT PUBLISHED $($r.File): $($_.Exception.Message)"
      Write-Audit 'facebook_publish_failed' $r.Agent 'facebook' '' $r.File ("$($_.Exception.Message)" -replace [regex]::Escape("$env:FB_PAGE_TOKEN"), '***')
    }
  }
  if ($done) {
    $rows | Export-Csv $csv -NoTypeInformation -Encoding UTF8
    [IO.File]::WriteAllText($logF, ([pscustomobject]$log | ConvertTo-Json -Depth 4), (New-Object Text.UTF8Encoding $false))
  }
  Say "Facebook: $done published, $failed failed."
  if ($failed) { Send-Alert "Webtricker AI: $failed Facebook post(s) failed to post on your Page." 'failed' 'the Page token may have expired: make a new one (setup checklist step 3) and save it as FB_PAGE_TOKEN in Settings > Keys; the post stays Approved and goes next run' }
} finally { Exit-Lock $lk }
