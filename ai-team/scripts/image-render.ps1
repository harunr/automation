# Renders the images a draft asks for (its "images" list: prompt, file_name, alt, title, placement, aspect) and
# saves them with SEO-friendly names in outbox\images\<date>\, with IMAGES.md saying which file goes where.
# Engines (IMAGE_ENGINE): gemini (GEMINI_IMAGE_KEY, or GEMINI_API_KEY), openai-compatible (IMAGE_API_BASE,
# IMAGE_API_KEY, IMAGE_MODEL), claude-card (a design card: Claude, or Gemini text or FreeLLMAPI when Claude is out,
# writes an HTML card that Edge photographs on this PC; see card-lib.ps1) or none. The design card is the default.
# When you choose Gemini (or your image API), it goes first: when it fails for an image (quota, rate limit, billing, no
# image), that image is made as a design card instead, and IMAGES.md says which engine made each file. After 3 quota
# errors in a day, Gemini is skipped until tomorrow. IMAGE_FALLBACK=none turns the design card fallback off.
# At most IMAGE_DAILY_MAX (default 10) images a day. Your own instruction for a draft (image_note, set on the draft
# card) is added to every prompt of that draft. Only public content: never send private or client-only details.
#   -Date <yyyy-MM-dd> -File <draft.json>  one draft (the app's Make images button)
#   no arguments                            every APPROVED post, page or social draft that still lacks its images
#   -Social                                 also today's and yesterday's WAITING social posts (LinkedIn, Facebook Page,
#                                           personal Facebook), so you see the image when you review them on the PC or
#                                           the phone and it goes out with the post (social-images.ps1, after each run)
#   -Test                                   the go-live check: one test image in outbox\images\go-live\ (not counted)
# IMAGE_FORMAT=webp saves website images (blog posts, revisions, landing pages) as WebP; social posts and video
# thumbnails stay PNG or JPG, which LinkedIn, Facebook and YouTube take. The converter is cwebp (CWEBP_PATH, or cwebp on
# PATH, e.g. winget install Google.Libwebp) or else Edge or Chrome on this PC. IMAGE_WEBP_QUALITY 1-100 (default 85).
# When the conversion fails, the image is kept as PNG and the run says so.
param([string]$Date = '', [string]$File = '', [switch]$Social, [switch]$Test)
. "$PSScriptRoot\lib.ps1"
. "$PSScriptRoot\card-lib.ps1"
Import-Env
function Say([string]$t) { [Console]::Out.WriteLine($t) }
$engine = "$env:IMAGE_ENGINE".Trim().ToLower()
$gKey = if ($env:GEMINI_IMAGE_KEY) { $env:GEMINI_IMAGE_KEY } else { $env:GEMINI_API_KEY }
if ($engine -eq 'card') { $engine = 'claude-card' }
# The design card is the default: a free Gemini key has no image quota (its answer is 429, limit 0). Gemini images
# only when you choose them (IMAGE_ENGINE=gemini, after turning on billing in AI Studio); they fall back to the card.
if (-not $engine) { $engine = if ($env:IMAGE_API_BASE -and $env:IMAGE_API_KEY) { 'openai-compatible' } else { 'claude-card' } }
if ($engine -eq 'none') { if ($Test) { Write-Output 'IMAGE TEST FAILED images are off (IMAGE_ENGINE=none)'; return }; Say 'Images are off (IMAGE_ENGINE=none in .env).'; return }
if (@('gemini', 'openai-compatible', 'claude-card') -notcontains $engine) { Say "IMAGE_ENGINE=$engine is not known; using the design card."; $engine = 'claude-card' }
$quotaF = Join-Path $Team "state\image-quota-$Today.txt"
$canFall = ("$env:IMAGE_FALLBACK".Trim().ToLower() -ne 'none')
$firstEngine = $engine
$script:skipPrimary = $false
$quotaHits = if (Test-Path $quotaF) { @(Get-Content $quotaF).Count } else { 0 }
if ($engine -ne 'claude-card' -and $canFall -and $quotaHits -ge 3) { $engine = 'claude-card'; Say "Image engine: design card for the rest of today ($firstEngine answered with a quota error 3 times today)." }
function Test-QuotaError([string]$m) { return ($m -match '(?i)\b429\b|too many requests|quota|resource.?exhausted|billing|rate.?limit') }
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
$webKinds = @('blog_post', 'blog_revision', 'landing_page')
$wantWebp = ("$env:IMAGE_FORMAT".Trim().ToLower() -eq 'webp')
$webpQ = 85; if ("$env:IMAGE_WEBP_QUALITY" -match '^\d{1,3}$' -and [int]$env:IMAGE_WEBP_QUALITY -ge 1 -and [int]$env:IMAGE_WEBP_QUALITY -le 100) { $webpQ = [int]$env:IMAGE_WEBP_QUALITY }
# PNG or JPG bytes to WebP bytes, or $null when no converter works (the caller keeps the original).
function ConvertTo-WebpBytes([byte[]]$Bytes, [string]$Ext) {
  $work = Join-Path ([IO.Path]::GetTempPath()) ('wtai-webp-' + [guid]::NewGuid().ToString('N'))
  New-Item -ItemType Directory -Force $work | Out-Null
  try {
    $in = Join-Path $work "in.$Ext"; $out = Join-Path $work 'out.webp'
    [IO.File]::WriteAllBytes($in, $Bytes)
    $cw = if ($env:CWEBP_PATH -and (Test-Path -LiteralPath $env:CWEBP_PATH)) { $env:CWEBP_PATH } else { $c = Get-Command cwebp -ErrorAction SilentlyContinue; if ($c) { $c.Source } else { '' } }
    if ($cw) {
      try { & $cw -quiet -q $webpQ $in -o $out 2>&1 | Out-Null } catch {}
      if ((Test-Path $out) -and (Get-Item $out).Length -gt 0) { return [IO.File]::ReadAllBytes($out) }
    }
    # Edge or Chrome: draws the picture on a canvas and writes it out as WebP, in its own empty profile.
    $exe = Get-CardBrowser
    if (-not $exe) { return $null }
    $mime = if ($Ext -match '^jpe?g$') { 'image/jpeg' } else { 'image/png' }
    $html = "<!doctype html><html><body><script>const i=new Image();i.onload=function(){const c=document.createElement('canvas');c.width=i.naturalWidth;c.height=i.naturalHeight;c.getContext('2d').drawImage(i,0,0);document.body.setAttribute('data-webp',c.toDataURL('image/webp',$($webpQ / 100)));};i.src='data:$mime;base64,$([Convert]::ToBase64String($Bytes))';</script></body></html>"
    $hf = Join-Path $work 'webp.html'
    [IO.File]::WriteAllText($hf, $html, (New-Object Text.UTF8Encoding $false))
    $a = @('--headless=new', '--disable-gpu', '--no-first-run', '--no-default-browser-check', '--disable-extensions', '--mute-audio',
      '--disable-background-networking', '--disable-sync', "--user-data-dir=$(Join-Path $work 'profile')", '--virtual-time-budget=15000', '--dump-dom',
      ('file:///' + (($hf -replace '\\', '/').TrimStart('/') -replace ' ', '%20')))
    if ($env:OS -ne 'Windows_NT') { $a = @('--no-sandbox') + $a }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $exe
    $psi.Arguments = (@($a | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } })) -join ' '
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $p = [Diagnostics.Process]::Start($psi)
    $null = $p.StandardError.ReadToEndAsync()
    $dom = $p.StandardOutput.ReadToEndAsync()
    if (-not $p.WaitForExit(90000)) { try { $p.Kill() } catch {}; return $null }
    $m = [regex]::Match("$($dom.Result)", 'data:image/webp;base64,([A-Za-z0-9+/=]+)')
    if (-not $m.Success) { return $null }
    return [Convert]::FromBase64String($m.Groups[1].Value)
  } catch { return $null } finally { Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue }
}
function Invoke-ImageApi([string]$Prompt, [string]$Aspect, $D = $null, $Im = $null) {
  if ($engine -eq 'claude-card') { return New-CardImage $D $Im $Aspect }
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
  $testDraft = [pscustomobject]@{ kind = 'linkedin_post'; subject = 'Image test for the Webtricker AI team'; body = 'A short test post: the AI team makes the image of each post before you review it, so you see it on the card.'; image_note = '' }
  $testImg = [pscustomobject]@{ prompt = 'A clean, modern desk with a laptop showing a tidy website layout, soft morning light.'; alt = 'Test image for the AI team'; title = 'Your posts now come with their image' }
  $ok = @()
  # With the design card as engine, a Gemini key is still tried once here, only to show whether it can make images.
  $checkOnly = $false
  if ($engine -eq 'claude-card' -and $gKey) { $engine = 'gemini'; $checkOnly = $true }
  if ($engine -ne 'claude-card') {
    try {
      $img = Invoke-ImageApi "$($testImg.prompt) No words or letters." '16:9' $testDraft $testImg
      $name = "image-test-$engine.$($img.ext)"
      [IO.File]::WriteAllBytes((Join-Path $td $name), $img.bytes)
      Write-Output "IMAGE TEST $engine OK $name ($([Math]::Round($img.bytes.Length / 1024)) KB)$(if ($checkOnly) { '; your key can make images: add IMAGE_ENGINE=gemini to .env to use it first' })"; if (-not $checkOnly) { $ok += "$name ($engine)" }
    } catch { Write-Output "IMAGE TEST $engine FAILED $(Get-Short1 "$($_.Exception.Message)" 200)$(if (Test-QuotaError "$($_.Exception.Message)") { ' (this key has no image quota, so the design card makes the images)' })" }
  }
  if ($checkOnly -or $engine -eq 'claude-card' -or $canFall) {
    $engine = 'claude-card'
    try {
      $img = Invoke-ImageApi '' '16:9' $testDraft $testImg
      $name = "image-test-card.$($img.ext)"
      [IO.File]::WriteAllBytes((Join-Path $td $name), $img.bytes)
      Write-Output "IMAGE TEST design card OK $name (HTML by $($img.card), $([Math]::Round($img.bytes.Length / 1024)) KB)"; $ok += "$name (design card by $($img.card))"
    } catch { Write-Output "IMAGE TEST design card FAILED $(Get-Short1 "$($_.Exception.Message)" 200)" }
  }
  if ($ok.Count) { Write-Output "IMAGE TEST OK $($ok -join ', ')" } else { Write-Output 'IMAGE TEST FAILED no engine made an image' }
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
      try { $img = Invoke-ImageApi $prompt $aspect $d $im }
      catch {
        if ($engine -eq 'claude-card' -or -not $canFall) { throw }
        $msg = "$($_.Exception.Message)"
        Say "  $engine failed ($(Get-Short1 $msg 120)); making this image as a design card"
        if (Test-QuotaError $msg) {
          Add-Content -Path $quotaF -Value "$engine $(Get-Date -Format s)" -Encoding ASCII; $quotaHits++
          if ($quotaHits -ge 3) { Say "  $engine answered with a quota error 3 times today; the design card makes the rest of today's images"; $script:skipPrimary = $true }
        }
        $keep = $engine; $engine = 'claude-card'
        try { $img = Invoke-ImageApi $prompt $aspect $d $im } finally { if (-not $script:skipPrimary) { $engine = $keep } }
      }
      if ($wantWebp -and $webKinds -contains "$($d.kind)" -and "$($img.ext)" -ne 'webp') {
        $wb = ConvertTo-WebpBytes $img.bytes "$($img.ext)"
        if ($wb) { $img = @{ bytes = $wb; ext = 'webp'; card = $img.card } }
        else { Say "  WebP: no converter worked (cwebp, Edge or Chrome); kept this image as $($img.ext)" }
      }
      $usedEngine = if ($img.card) { "claude-card:$($img.card)" } else { $engine }
      $name = "$nameBase.$($img.ext)"; $n = 2
      while (Test-Path (Join-Path $dir $name)) { $name = "$nameBase-$n.$($img.ext)"; $n++ }
      [IO.File]::WriteAllBytes((Join-Path $dir $name), $img.bytes)
      $im | Add-Member -NotePropertyName file -NotePropertyValue "$($j.Date)/$name" -Force
      $im | Add-Member -NotePropertyName engine -NotePropertyValue $usedEngine -Force
      $changed = $true; $done++; $made++
      Add-Content -Path $countF -Value "$($j.File) $name"
      $where = switch ("$($d.kind)") { 'video_script' { 'YouTube thumbnail (add the big words in thumbnail_text yourself)' } 'linkedin_post' { 'LinkedIn post image (posted with it, alt text as its description, when Outcomora posts it; add it yourself when you post)' } 'facebook_post' { 'Facebook Page post image' } 'facebook_personal' { 'image for your personal Facebook post (you add it when you post)' } default { if ("$($im.placement)" -eq 'inline') { 'inside the page, where the text says' } else { 'featured image' } } }
      $notes.Add("- $name -> $where | made by: $usedEngine | alt: $($im.alt) | title: $($im.title)")
      Say "IMAGE $name ($aspect, $usedEngine) for $($j.File)"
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
if ($failed) { Send-Alert "Webtricker AI: $failed image(s) could not be made." 'failed' 'open Logs for the image run; for a design card, Edge (or Chrome) must be on this PC, or set CARD_BROWSER; the post still goes, and the prompts are on its card' }
Say "Images: $done made, $failed failed. Folder: ai-team\outbox\images\"
