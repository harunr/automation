# Uploads ONE finished video after you approved its script and pressed Upload on its card: the video.mp4 (or the
# newest .mp4 / .mov) in its folder goes to YouTube with the title, description, tags, category, thumbnail and
# playlist from youtube.json, marked as made with AI tools (altered or synthetic content) and not made for kids.
# With VIDEO_FB_ENABLED=true and Facebook Page publishing set up, it also goes to your Facebook Page with facebook.txt.
# Needs GSC_CLIENT_ID, GSC_CLIENT_SECRET (the same Google Cloud client) and YT_REFRESH_TOKEN (gsc-auth.ps1 -For youtube).
# YOUTUBE_PRIVACY: public (default), unlisted or private. At most VIDEO_DAILY_MAX (default 2) uploads a day.
param([Parameter(Mandatory)][string]$Date, [Parameter(Mandatory)][string]$File)
. "$PSScriptRoot\lib.ps1"
Import-Env
Add-Type -AssemblyName System.Net.Http
function Say([string]$t) { [Console]::Out.WriteLine($t) }
if ($Date -notmatch '^\d{4}-\d{2}-\d{2}$' -or $File -notmatch '^[A-Za-z0-9._-]+\.json$') { Say 'Bad draft reference.'; return }
$path = Join-Path $Team "outbox\drafts\$Date\$File"
if (-not (Test-Path $path)) { Say 'Draft not found.'; return }
$csv = Join-Path $Team 'outbox\approvals.csv'
$rows = @(); if (Test-Path $csv) { $rows = @(Import-Csv $csv -Encoding UTF8) }
$row = $rows | Where-Object { $_.Date -eq $Date -and $_.File -eq $File } | Select-Object -First 1
if (-not $row -or @('Approved', 'Published') -notcontains "$($row.Status)") { Say 'Approve the script first; the upload goes only after your Approve.'; return }
$d = Get-Content $path -Raw -Encoding UTF8 | ConvertFrom-Json
if (-not $d.video_folder) { & "$PSScriptRoot\video-pack.ps1" -Date $Date -File $File | Out-Null; $d = Get-Content $path -Raw -Encoding UTF8 | ConvertFrom-Json }
$dir = Join-Path $Team "$($d.video_folder)"
$video = Get-Item (Join-Path $dir 'video.mp4') -ErrorAction SilentlyContinue
if (-not $video) { $video = Get-ChildItem $dir -File -Include *.mp4, *.mov -Recurse -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1 }
if (-not $video) { Say "No finished video yet: save it as video.mp4 in $dir, then press Upload again."; return }
$meta = Get-Content (Join-Path $dir 'youtube.json') -Raw -Encoding UTF8 | ConvertFrom-Json
# Which channel: the draft's channel_id, else the channel whose order holds its series. Each channel uploads only
# with its own YouTube sign-in (token_env), so a series never goes up on another channel.
$vcfg = $null; try { $vcfg = Get-Content (Join-Path $Team 'config\video-series.json') -Raw -Encoding UTF8 | ConvertFrom-Json } catch {}
$chId = "$($d.channel_id)"
if (-not $chId -and $vcfg -and $vcfg.channels) { foreach ($cp in $vcfg.channels.PSObject.Properties) { if (@($cp.Value.order) -contains "$($d.series)") { $chId = $cp.Name; break } } }
if (-not $chId) { $chId = 'mystery-99' }
$ch = if ($vcfg -and $vcfg.channels) { $vcfg.channels.$chId } else { $null }
if ($vcfg -and $vcfg.channels -and -not $ch) { Say "This video is for channel '$chId', which is not in config\video-series.json. Not uploaded."; return }
$tokEnv = if ($ch -and $ch.token_env) { "$($ch.token_env)" } else { 'YT_REFRESH_TOKEN' }
$ytToken = [Environment]::GetEnvironmentVariable($tokEnv)
if ($ch -and -not $ytToken) { Say "$($ch.name) has no YouTube sign-in yet: run gsc-auth.ps1 -For youtube -Channel $chId once with the account that owns it. Not uploaded."; return }
$max = 2; if ("$env:VIDEO_DAILY_MAX" -match '^\d{1,2}$') { $max = [int]$env:VIDEO_DAILY_MAX }
$logF = Join-Path $Team "state\video-uploads-$Today.txt"
if ((Test-Path $logF) -and @(Get-Content $logF).Count -ge $max) { Say "Daily limit of $max uploads reached; this one waits for tomorrow."; return }
$mime = if ($video.Extension -eq '.mov') { 'video/quicktime' } else { 'video/mp4' }
$hc = New-Object System.Net.Http.HttpClient
$hc.Timeout = [TimeSpan]::FromHours(3)
$did = New-Object System.Collections.Generic.List[string]

# ---- YouTube ----
if ($d.video_id) { Say "Already on YouTube: https://youtu.be/$($d.video_id)" }
elseif (-not $env:GSC_CLIENT_ID -or -not $env:GSC_CLIENT_SECRET -or -not $ytToken) { Say 'YouTube is not connected: run gsc-auth.ps1 -For youtube once (see the setup checklist).' }
else {
  try {
    $tokenUrl = if ($env:GSC_TOKEN_URL) { $env:GSC_TOKEN_URL } else { 'https://oauth2.googleapis.com/token' }
    $tok = (Invoke-RestMethod -Method Post -Uri $tokenUrl -Body @{ client_id = $env:GSC_CLIENT_ID; client_secret = $env:GSC_CLIENT_SECRET; refresh_token = $ytToken; grant_type = 'refresh_token' }).access_token
    $api = if ($env:YT_API_BASE) { $env:YT_API_BASE.TrimEnd('/') } else { 'https://www.googleapis.com' }
    $privacy = if (@('public', 'unlisted', 'private') -contains "$env:YOUTUBE_PRIVACY") { "$env:YOUTUBE_PRIVACY" } else { 'public' }
    # Approve & draft (J16): the video goes up private, for you to publish in YouTube Studio.
    if ("$($d.publish_mode)" -eq 'draft') { $privacy = 'private' }
    $body = [ordered]@{
      snippet = [ordered]@{ title = "$($meta.title)"; description = "$($meta.description)"; tags = @($meta.tags); categoryId = $(if ("$($meta.category)" -eq 'Education') { '27' } else { '24' }); defaultLanguage = 'en'; defaultAudioLanguage = 'en' }
      status = [ordered]@{ privacyStatus = $privacy; selfDeclaredMadeForKids = $false; containsSyntheticMedia = $true; embeddable = $true }
    } | ConvertTo-Json -Depth 5
    $req = New-Object System.Net.Http.HttpRequestMessage([System.Net.Http.HttpMethod]::Post, "$api/upload/youtube/v3/videos?uploadType=resumable&part=snippet,status")
    $req.Headers.Authorization = New-Object System.Net.Http.Headers.AuthenticationHeaderValue('Bearer', $tok)
    $req.Headers.Add('X-Upload-Content-Type', $mime); $req.Headers.Add('X-Upload-Content-Length', "$($video.Length)")
    $req.Content = New-Object System.Net.Http.StringContent($body, [Text.Encoding]::UTF8, 'application/json')
    $res = $hc.SendAsync($req).Result
    if (-not $res.IsSuccessStatusCode) { throw "start: HTTP $([int]$res.StatusCode) $($res.Content.ReadAsStringAsync().Result)" }
    $loc = $res.Headers.Location
    Say "Uploading $($video.Name) ($([Math]::Round($video.Length / 1MB)) MB) to YouTube..."
    $fs = [IO.File]::OpenRead($video.FullName)
    try {
      $put = New-Object System.Net.Http.HttpRequestMessage([System.Net.Http.HttpMethod]::Put, $loc)
      $put.Headers.Authorization = New-Object System.Net.Http.Headers.AuthenticationHeaderValue('Bearer', $tok)
      $put.Content = New-Object System.Net.Http.StreamContent($fs)
      $put.Content.Headers.ContentType = New-Object System.Net.Http.Headers.MediaTypeHeaderValue($mime)
      $up = $hc.SendAsync($put).Result
      $txt = $up.Content.ReadAsStringAsync().Result
      if (-not $up.IsSuccessStatusCode) { throw "upload: HTTP $([int]$up.StatusCode) $txt" }
    } finally { $fs.Close() }
    $vid = ($txt | ConvertFrom-Json).id
    $d | Add-Member -NotePropertyName video_id -NotePropertyValue "$vid" -Force
    $d | Add-Member -NotePropertyName video_url -NotePropertyValue "https://youtu.be/$vid" -Force
    $did.Add("YouTube https://youtu.be/$vid ($privacy)")
    Say "PUBLISHED on YouTube: https://youtu.be/$vid ($privacy)"
    Write-Audit 'youtube_upload' 'lead-video' 'youtube' '' $File "video $vid, $privacy, after your Approve and Upload"
    $h = @{ Authorization = "Bearer $tok" }
    $th = Get-ChildItem $dir -File -Filter 'thumbnail.*' | Where-Object { $_.Extension -in '.png', '.jpg' } | Select-Object -First 1
    if ($th) {
      try { Invoke-RestMethod -Method Post -Uri "$api/upload/youtube/v3/thumbnails/set?videoId=$vid" -Headers $h -ContentType $(if ($th.Extension -eq '.jpg') { 'image/jpeg' } else { 'image/png' }) -InFile $th.FullName -TimeoutSec 120 | Out-Null; Say 'Thumbnail set.' }
      catch { Say "Thumbnail not set (YouTube allows custom thumbnails only on a verified channel): $(Get-Short1 "$($_.Exception.Message)" 150)" }
    }
    if ($meta.playlist) {
      try {
        $pls = Invoke-RestMethod -Uri "$api/youtube/v3/playlists?part=snippet&mine=true&maxResults=50" -Headers $h -TimeoutSec 60
        $pl = @($pls.items) | Where-Object { $_.snippet.title -eq "$($meta.playlist)" } | Select-Object -First 1
        if (-not $pl) {
          $nb = @{ snippet = @{ title = "$($meta.playlist)" }; status = @{ privacyStatus = 'public' } } | ConvertTo-Json -Depth 4
          $pl = Invoke-RestMethod -Method Post -Uri "$api/youtube/v3/playlists?part=snippet,status" -Headers $h -ContentType 'application/json; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($nb)) -TimeoutSec 60
        }
        $ib = @{ snippet = @{ playlistId = "$($pl.id)"; resourceId = @{ kind = 'youtube#video'; videoId = "$vid" } } } | ConvertTo-Json -Depth 5
        Invoke-RestMethod -Method Post -Uri "$api/youtube/v3/playlistItems?part=snippet" -Headers $h -ContentType 'application/json; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($ib)) -TimeoutSec 60 | Out-Null
        Say "Added to the playlist $($meta.playlist)."
      } catch { Say "Playlist not set: $(Get-Short1 "$($_.Exception.Message)" 150)" }
    }
  } catch {
    Say "YOUTUBE UPLOAD FAILED: $(Get-Short1 "$($_.Exception.Message)" 300)"
    Send-Alert "Webtricker AI: the YouTube upload of $File failed: $(Get-Short1 "$($_.Exception.Message)" 160)" 'failed' 'if it says invalid_grant, run gsc-auth.ps1 -For youtube again; if it says quota, try tomorrow; then press Upload to YouTube again on the card'
    Write-Audit 'youtube_upload_failed' 'lead-video' 'youtube' '' $File (Get-Short1 "$($_.Exception.Message)" 200)
  }
}

# ---- Facebook Page ----
if ("$env:VIDEO_FB_ENABLED" -eq 'true' -and "$env:FB_PUBLISH_ENABLED" -eq 'true' -and "$env:FB_PAGE_ID" -match '^\d{5,25}$' -and $env:FB_PAGE_TOKEN -and -not $d.fb_video_id) {
  try {
    $fbase = if ($env:FB_VIDEO_BASE) { $env:FB_VIDEO_BASE.TrimEnd('/') } else { 'https://graph-video.facebook.com/v21.0' }
    $cap = (Get-Content (Join-Path $dir 'facebook.txt') -Raw -Encoding UTF8)
    if ($d.video_url) { $cap = "$cap`n`nFull story on YouTube: $($d.video_url)" }
    $form = New-Object System.Net.Http.MultipartFormDataContent
    $form.Add((New-Object System.Net.Http.StringContent("$($meta.title)")), 'title')
    $form.Add((New-Object System.Net.Http.StringContent("$cap".Trim())), 'description')
    $form.Add((New-Object System.Net.Http.StringContent($env:FB_PAGE_TOKEN)), 'access_token')
    $fs = [IO.File]::OpenRead($video.FullName)
    try {
      $sc = New-Object System.Net.Http.StreamContent($fs); $sc.Headers.ContentType = New-Object System.Net.Http.Headers.MediaTypeHeaderValue($mime)
      $form.Add($sc, 'source', $video.Name)
      $res = $hc.PostAsync("$fbase/$env:FB_PAGE_ID/videos", $form).Result
      $txt = $res.Content.ReadAsStringAsync().Result
      if (-not $res.IsSuccessStatusCode) { throw "HTTP $([int]$res.StatusCode) $($txt.Substring(0, [Math]::Min(200, $txt.Length)))" }
    } finally { $fs.Close() }
    $fid = ($txt | ConvertFrom-Json).id
    $d | Add-Member -NotePropertyName fb_video_id -NotePropertyValue "$fid" -Force
    $did.Add("Facebook Page video $fid")
    Say "PUBLISHED on your Facebook Page (video $fid)."
    Write-Audit 'facebook_video' 'lead-video' 'facebook' '' $File "video $fid after your Approve and Upload"
  } catch { Send-Alert "Webtricker AI: the Facebook Page video of $File failed." 'failed' 'check FB_PAGE_TOKEN (setup checklist step 3), then press Upload again; YouTube is not uploaded twice'; Say "FACEBOOK VIDEO FAILED: $(Get-Short1 ("$($_.Exception.Message)" -replace [regex]::Escape("$env:FB_PAGE_TOKEN"), '***') 300)" }
}

if ($did.Count) {
  [IO.File]::WriteAllText($path, ($d | ConvertTo-Json -Depth 10), (New-Object Text.UTF8Encoding $false))
  Add-Content -Path $logF -Value "$File $($did -join '; ')"
  if ($d.video_id) {
    $lk = Enter-Lock 'approvals' 2
    try { $rows = @(Import-Csv $csv -Encoding UTF8); foreach ($r in $rows) { if ($r.Date -eq $Date -and $r.File -eq $File) { $r.Status = 'Published' } }; $rows | Export-Csv $csv -NoTypeInformation -Encoding UTF8 } finally { Exit-Lock $lk }
  }
}
Say "Video upload: $(if ($did.Count) { $did -join '; ' } else { 'nothing uploaded' })."
