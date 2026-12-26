# Renders the images a draft asks for (its "images" list: prompt, file_name, alt, title, placement, aspect) and
# saves them with SEO-friendly names in outbox\images\<date>\, with IMAGES.md saying which file goes where.
# Claude cannot draw: images come from Gemini (GEMINI_IMAGE_KEY, or GEMINI_API_KEY) or an image API you add
# (IMAGE_ENGINE=openai-compatible with IMAGE_API_BASE, IMAGE_API_KEY and IMAGE_MODEL). IMAGE_ENGINE=none turns it off.
# At most IMAGE_DAILY_MAX (default 10) images a day. Your own instruction for a draft (image_note, set on the draft
# card) is added to every prompt of that draft. Only public content: never send private or client-only details.
#   -Date <yyyy-MM-dd> -File <draft.json>  one draft (the app's Make images button)
#   no arguments                            every APPROVED post, page or social draft that still lacks its images
#   -Social                                 also today's and yesterday's WAITING social posts (LinkedIn, Facebook Page,
#                                           personal Facebook), so you see the image when you review them on the PC or
#                                           the phone and it goes out with the post (social-images.ps1, after each run)
#   -Test                                   the go-live check: one test image in outbox\images\go-live\ (not counted)
param([string]$Date = '', [string]$File = '', [switch]$Social, [switch]$Test)
. "$PSScriptRoot\lib.ps1"
Import-Env
function Say([string]$t) { [Console]::Out.WriteLine($t) }
$engine = "$env:IMAGE_ENGINE".Trim().ToLower()
$gKey = if ($env:GEMINI_IMAGE_KEY) { $env:GEMINI_IMAGE_KEY } else { $env:GEMINI_API_KEY }
if (-not $engine) { $engine = if ($gKey) { 'gemini' } elseif ($env:IMAGE_API_BASE -and $env:IMAGE_API_KEY) { 'openai-compatible' } else { 'none' } }
if ($engine -eq 'none') { if ($Test) { Write-Output 'IMAGE TEST FAILED images are off (no image key)'; return }; Say 'Images are off: set GEMINI_IMAGE_KEY (or GEMINI_API_KEY), or an image API (IMAGE_ENGINE=openai-compatible, IMAGE_API_BASE, IMAGE_API_KEY, IMAGE_MODEL). See the setup checklist.'; return }
$max = 10; if ("$env:IMAGE_DAILY_MAX" -match '^\d{1,3}$') { $max = [int]$env:IMAGE_DAILY_MAX }
$countF = Join-Path $Team "state\image-usage-$Today.txt"
$made = if (Test-Path $countF) { @(Get-Content $countF).Count } else { 0 }
$kinds = @('blog_post', 'landing_page', 'linkedin_post', 'facebook_post', 'facebook_personal', 'blog_revision', 'video_script')
$socialKinds = @('linkedin_post', 'facebook_post', 'facebook_personal')

# lower-case words joined by hyphens, a-z and 0-9 only, at most 60 characters: what search engines read best.
function Get-SeoName([string]$s) {
  $n = ($s.ToLower() -replace '[^a-z0-9]+', '-').Trim('-')
  if ($n.Length -gt 60) { $n = $n.Substring(0, 60).Trim('-') }
  if (-not $n) { $n = 'image' }
  return $n
}
function Get-Aspect([string]$Kind, [string]$Asked) {
  if (@('1:1', '4:5', '16:9', '9:16', '3:2', '4:3') -contains $Asked) { return $Asked }
  switch ($Kind) { { $_ -in 'facebook_post', 'facebook_personal' } { '4:5' } 'linkedin_post' { '16:9' } default { '16:9' } }
}
function Invoke-ImageApi([string]$Prompt, [string]$Aspect) {
  if ($engine -eq 'gemini') {
    $model = if ($env:GEMINI_IMAGE_MODEL) { $env:GEMINI_IMAGE_MODEL } else { 'gemini-2.5-flash-image' }
    $base = if ($env:GEMINI_IMAGE_BASE) { $env:GEMINI_IMAGE_BASE.TrimEnd('/') } else { 'https://generativelanguage.googleapis.com/v1beta' }
    $body = @{ contents = @(@{ parts = @(@{ text = $Prompt }) }); generationConfig = @{ responseModalities = @('IMAGE'); imageConfig = @{ aspectRatio = $Aspect } } } | ConvertTo-Json -Depth 8
    $r = Invoke-RestMethod -Method Post -Uri "$base/models/${model}:generateContent" -Headers @{ 'x-goog-api-key' = $gKey } -ContentType 'application/json; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($body)) -TimeoutSec 180
    $part = @($r.candidates[0].content.parts) | Where-Object { $_.inlineData.data } | Select-Object -First 1
    if (-not $part) { throw 'Gemini returned no image (it may have refused the prompt)' }
    return @{ bytes = [Convert]::FromBase64String($part.inlineData.data); ext = $(if ("$($part.inlineData.mimeType)" -match 'jpe?g') { 'jpg' } else { 'png' }) }
  }
  $model = if ($env:IMAGE_MODEL) { $env:IMAGE_MODEL } else { 'gpt-image-1' }
  $size = switch ($Aspect) { '1:1' { '1024x1024' } { $_ -in '4:5', '9:16' } { '1024x1536' } default { '1536x1024' } }
  $body = @{ model = $model; prompt = $Prompt; size = $size; n = 1 } | ConvertTo-Json
  $r = Invoke-RestMethod -Method Post -Uri "$($env:IMAGE_API_BASE.TrimEnd('/'))/images/generations" -Headers @{ Authorization = "Bearer $env:IMAGE_API_KEY" } -ContentType 'application/json' -Body $body -TimeoutSec 180
  $d0 = @($r.data)[0]
  if ($d0.b64_json) { return @{ bytes = [Convert]::FromBase64String($d0.b64_json); ext = 'png' } }
  if ("$($d0.url)" -match '^https://') { $tmp = [IO.Path]::GetTempFileName(); Invoke-WebRequest -Uri $d0.url -OutFile $tmp -TimeoutSec 120 -UseBasicParsing; $b = [IO.File]::ReadAllBytes($tmp); Remove-Item $tmp; return @{ bytes = $b; ext = 'png' } }
  throw 'the image API returned no image'
}

if ($Test) {
  $td = Join-Path $Team 'outbox\images\go-live'; New-Item -ItemType Directory -Force $td | Out-Null
  try {
    $img = Invoke-ImageApi 'A clean, modern desk with a laptop showing a tidy website layout, soft morning light, no words or letters.' '16:9'
    $name = "image-test.$($img.ext)"
    [IO.File]::WriteAllBytes((Join-Path $td $name), $img.bytes)
    Write-Output "IMAGE TEST OK $name ($engine, $([Math]::Round($img.bytes.Length / 1024)) KB)"
  } catch { Write-Output "IMAGE TEST FAILED $(Get-Short1 "$($_.Exception.Message)" 200)" }
  return
}
$jobs = @()
if ($Date -and $File) {
  if ($Date -notmatch '^\d{4}-\d{2}-\d{2}$' -or $File -notmatch '^[A-Za-z0-9._-]+\.json$') { Say 'Bad draft reference.'; return }
  $jobs += [pscustomobject]@{ Date = $Date; File = $File }
} else {
  $csv = Join-Path $Team 'outbox\approvals.csv'
  $csvRows = if (Test-Path $csv) { @(Import-Csv $csv -Encoding UTF8) } else { @() }
  $jobs = @($csvRows | Where-Object { $_.Status -eq 'Approved' -and $kinds -contains $_.Kind })
  if ($Social) {
    $st = @{}; foreach ($r in $csvRows) { if ($r.File) { $st["$($r.Date)|$($r.File)"] = "$($r.Status)" } }
    foreach ($day in @($Today, (Get-Date).Date.AddDays(-1).ToString('yyyy-MM-dd'))) {
      $ddir = Join-Path $Team "outbox\drafts\$day"
      if (-not (Test-Path $ddir)) { continue }
      foreach ($f in Get-ChildItem $ddir -Filter *.json -File) {
        if ($f.Name -notmatch '^[A-Za-z0-9._-]{1,150}\.json$') { continue }
        $s = $st["$day|$($f.Name)"]
        if ($s -and $s -ne 'Pending') { continue }
        $jobs += [pscustomobject]@{ Date = $day; File = $f.Name; Social = $true }
      }
    }
  }
}
$done = 0; $failed = 0
foreach ($j in $jobs) {
  $path = Join-Path $Team "outbox\drafts\$($j.Date)\$($j.File)"
  if (-not (Test-Path $path)) { continue }
  $d = Get-Content $path -Raw -Encoding UTF8 | ConvertFrom-Json
  $imgs = @($d.images)
  if (-not $imgs.Count -or $kinds -notcontains "$($d.kind)") { continue }
  if ($j.PSObject.Properties['Social'] -and $socialKinds -notcontains "$($d.kind)") { continue }
  if ($j.PSObject.Properties['Social'] -and (@($d.risk_flags) | Where-Object { @('invalid', 'injected?') -contains "$_" })) { continue }
  if (@($imgs | Where-Object { $_.prompt -and -not $_.file }).Count -eq 0) { continue }
  $dir = Join-Path $Team "outbox\images\$($j.Date)"; New-Item -ItemType Directory -Force $dir | Out-Null
  $changed = $false
  $notes = New-Object System.Collections.Generic.List[string]
  for ($i = 0; $i -lt $imgs.Count -and $i -lt 4; $i++) {
    $im = $imgs[$i]
    if (-not $im.prompt -or $im.file) { continue }
    if ($made -ge $max) { Say "Daily limit of $max images reached; the rest of $($j.File) waits for tomorrow."; break }
    $aspect = Get-Aspect "$($d.kind)" "$($im.aspect)"
    $prompt = "$($im.prompt)".Trim()
    if ($env:IMAGE_STYLE) { $prompt += "`nStyle: $env:IMAGE_STYLE" }
    if ($d.image_note) { $prompt += "`nInstruction from Mosharaf (follow it): $($d.image_note)" }
    $prompt += "`nNo words or letters in the image unless the prompt asks for them. No logos of other companies and no real person's face."
    $nameBase = Get-SeoName $(if ($im.file_name) { "$($im.file_name)" -replace '\.[a-z]{3,4}$', '' } elseif ($im.alt) { "$($im.alt)" } else { "$($d.slug) $i" })
    try {
      $img = Invoke-ImageApi $prompt $aspect
      $name = "$nameBase.$($img.ext)"; $n = 2
      while (Test-Path (Join-Path $dir $name)) { $name = "$nameBase-$n.$($img.ext)"; $n++ }
      [IO.File]::WriteAllBytes((Join-Path $dir $name), $img.bytes)
      $im | Add-Member -NotePropertyName file -NotePropertyValue "$($j.Date)/$name" -Force
      $im | Add-Member -NotePropertyName engine -NotePropertyValue $engine -Force
      $changed = $true; $done++; $made++
      Add-Content -Path $countF -Value "$($j.File) $name"
      $where = switch ("$($d.kind)") { 'video_script' { 'YouTube thumbnail (add the big words in thumbnail_text yourself)' } 'linkedin_post' { 'LinkedIn post image (posted with it, alt text as its description, when Outcomora posts it; add it yourself when you post)' } 'facebook_post' { 'Facebook Page post image' } 'facebook_personal' { 'image for your personal Facebook post (you add it when you post)' } default { if ("$($im.placement)" -eq 'inline') { 'inside the page, where the text says' } else { 'featured image' } } }
      $notes.Add("- $name -> $where | alt: $($im.alt) | title: $($im.title)")
      Say "IMAGE $name ($aspect) for $($j.File)"
    } catch {
      $failed++
      Say "IMAGE FAILED for $($j.File): $(Get-Short1 "$($_.Exception.Message)" 200)"
    }
  }
  if ($changed) {
    $d.images = $imgs
    [IO.File]::WriteAllText($path, ($d | ConvertTo-Json -Depth 10), (New-Object Text.UTF8Encoding $false))
    $note = Join-Path $dir 'IMAGES.md'
    if (-not (Test-Path $note)) { Set-Content -Path $note -Value "# Images for $($j.Date)`nWhich file goes where. Upload a file yourself where the app could not (LinkedIn, sites without media upload).`n" -Encoding UTF8 }
    Add-Content -Path $note -Value "`n## $($j.File) ($($d.kind)$(if ($d.target) { ", $($d.target)" })): $($d.subject)`n$($notes -join "`n")" -Encoding UTF8
    Write-Audit 'images_made' "$($d.agent)" $engine "$($d.target)" $j.File "$($notes.Count) image(s)"
  }
}
if ($failed) { Send-Alert "Webtricker AI: $failed image(s) could not be made." 'failed' 'open Logs for the image run; a quota or billing error means the image key needs billing on (or add another image API); the post still goes, and the prompts are on its card' }
Say "Images: $done made, $failed failed. Folder: ai-team\outbox\images\"
