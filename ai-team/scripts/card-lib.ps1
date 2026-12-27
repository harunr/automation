# Design cards: a post image made as an HTML card and photographed by Edge or Chrome on this PC (headless).
# Used by image-render.ps1 when IMAGE_ENGINE=claude-card, when no image key is set, and when Gemini or your image
# API answers with a quota, rate-limit or billing error. Dot-sourced after lib.ps1.
# The card's HTML comes from the same engine chain as the team's work: Claude (your claude.ai login) first, then
# Gemini (GEMINI_API_KEY, text model), then FreeLLMAPI (OMNIROUTE_BASE_URL). If none answers, a built-in card is used,
# so a post never waits for an image. Only the post's public text goes into the prompt.
# Settings in .env (all optional): CARD_BRAND (default Webtricker), CARD_COLORS (three hex colours: background,
# accent, text; default #0f2a6e,#2f6bff,#ffffff), CARD_ENGINES (default claude,gemini,freellmapi; "template" alone
# skips the AI), CARD_BROWSER (full path of msedge.exe or chrome.exe when it is not in the usual place).

$CardSizes = @{ '16:9' = @(1600, 900); '1:1' = @(1080, 1080); '4:5' = @(1080, 1350); '9:16' = @(1080, 1920); '3:2' = @(1500, 1000); '4:3' = @(1440, 1080) }
$script:CardLastEngine = ''

function Get-CardColors {
  $c = @("$env:CARD_COLORS" -split '[,\s;]+' | Where-Object { $_ -match '^#[0-9a-fA-F]{6}$' })
  if ($c.Count -ge 3) { return $c[0..2] }
  return @('#0f2a6e', '#2f6bff', '#ffffff')
}
function ConvertTo-HtmlText([string]$s) { return ($s -replace '&', '&amp;' -replace '<', '&lt;' -replace '>', '&gt;' -replace '"', '&quot;') }

# Edge first (every Windows 10 and 11 PC has it), then Chrome.
function Get-CardBrowser {
  $c = @("$env:CARD_BROWSER")
  if ($env:OS -eq 'Windows_NT') {
    $c += @("${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe", "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe",
      "$env:ProgramFiles\Google\Chrome\Application\chrome.exe", "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe",
      "$env:LOCALAPPDATA\Google\Chrome\Application\chrome.exe")
  }
  foreach ($p in $c) { if ($p -and (Test-Path -LiteralPath $p)) { return $p } }
  foreach ($n in @('msedge', 'chrome', 'chromium', 'chromium-browser', 'google-chrome')) {
    $g = Get-Command $n -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($g) { return $g.Source }
  }
  return $null
}

# The card HTML may only style itself: no script, no outside files, no links. A strict content policy goes on
# top, so even a missed tag cannot load anything from the internet.
function Protect-CardHtml([string]$Html, [int]$W, [int]$H) {
  $x = $Html
  if ($x -match '(?is)(<html.*</html>)') { $x = $Matches[1] } elseif ($x -match '(?is)(<svg.*</svg>)') { $x = "<html><head></head><body>$($Matches[1])</body></html>" } else { return $null }
  $x = $x -replace '(?is)<script.*?</script>', '' -replace '(?is)<script[^>]*>', ''
  $x = $x -replace '(?is)<(iframe|object|embed|link|base|meta|form|input|button|video|audio|source)\b[^>]*>', ''
  $x = $x -replace '(?is)</(iframe|object|embed|form|button|video|audio)>', ''
  $x = $x -replace '(?i)\son[a-z]+\s*=\s*("[^"]*"|''[^'']*''|[^\s>]+)', ''
  $x = $x -replace '(?i)(href|src|xlink:href)\s*=\s*("|'')\s*(https?:|//|javascript:|file:)[^"'']*("|'')', '$1=""'
  $x = $x -replace '(?i)url\(\s*["'']?\s*(https?:|//|file:)[^)]*\)', 'none'
  $x = $x -replace '(?i)@import[^;]*;', ''
  $csp = "<meta http-equiv=`"Content-Security-Policy`" content=`"default-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src data:`"><meta charset=`"utf-8`"><style>html,body{margin:0;padding:0;width:${W}px;height:${H}px;overflow:hidden}</style>"
  if ($x -match '(?i)<head[^>]*>') { $x = $x -replace '(?i)(<head[^>]*>)', "`$1$csp" } else { $x = $x -replace '(?i)(<html[^>]*>)', "`$1<head>$csp</head>" }
  return $x
}

# The built-in card, used when no AI engine answers: brand colours, the headline, a short line and a simple shape.
function Get-TemplateCard([string]$Headline, [string]$Sub, [int]$W, [int]$H) {
  $col = Get-CardColors
  $brand = if ($env:CARD_BRAND) { "$env:CARD_BRAND" } else { 'Webtricker' }
  $hl = ConvertTo-HtmlText (Get-Short1 $Headline 90)
  $sb = ConvertTo-HtmlText (Get-Short1 $Sub 140)
  $size = [int]([Math]::Min($W, $H) / 10); if ($W -gt $H) { $size = [int]($H / 9) }
  $pad = [int]([Math]::Min($W, $H) / 12)
  return @"
<html><head></head><body>
<div style="position:relative;width:${W}px;height:${H}px;background:linear-gradient(135deg,$($col[0]) 0%,$($col[0]) 55%,$($col[1]) 140%);color:$($col[2]);font-family:'Segoe UI',Inter,Arial,sans-serif;overflow:hidden">
<svg width="$W" height="$H" style="position:absolute;left:0;top:0" xmlns="http://www.w3.org/2000/svg">
<circle cx="$([int]($W*0.92))" cy="$([int]($H*0.12))" r="$([int]([Math]::Min($W,$H)*0.32))" fill="$($col[1])" opacity="0.35"/>
<circle cx="$([int]($W*0.98))" cy="$([int]($H*0.95))" r="$([int]([Math]::Min($W,$H)*0.2))" fill="$($col[2])" opacity="0.07"/>
<rect x="$pad" y="$pad" width="$([int]($pad*1.4))" height="$([int]($pad/8)+2)" rx="3" fill="$($col[1])"/>
</svg>
<div style="position:absolute;left:${pad}px;right:${pad}px;top:$([int]($pad*1.6))px;bottom:$([int]($pad*2.2))px;display:flex;flex-direction:column;justify-content:center">
<div style="font-size:${size}px;line-height:1.12;font-weight:800;letter-spacing:-0.5px">$hl</div>
<div style="margin-top:$([int]($size*0.5))px;font-size:$([int]($size*0.42))px;line-height:1.35;opacity:0.85">$sb</div>
</div>
<div style="position:absolute;left:${pad}px;bottom:${pad}px;font-size:$([int]($size*0.38))px;font-weight:700;letter-spacing:1px">$(ConvertTo-HtmlText $brand)</div>
</div></body></html>
"@
}

function Get-CardPrompt($D, $Im, [string]$Headline, [int]$W, [int]$H) {
  $col = Get-CardColors
  $brand = if ($env:CARD_BRAND) { "$env:CARD_BRAND" } else { 'Webtricker' }
  $text = Get-Short1 ("$($D.body)" -replace '<[^>]+>', ' ') 1500
  $p = @"
Design one image card for a $($D.kind) as a single self-contained HTML document. Answer with the HTML only, from <html> to </html>, nothing before or after.
Size: exactly ${W}x${H} pixels (set html and body to that size, overflow hidden).
Brand: $brand. Colours: background $($col[0]), accent $($col[1]), text $($col[2]); you may use lighter or darker shades of these.
Headline idea: $Headline
What the image should show (use it as the theme for simple shapes, icons or a diagram drawn in inline SVG): $($Im.prompt)
Alt text of the image: $($Im.alt)
The post it goes with:
$text

Rules:
- Inline CSS and inline SVG only. No <script>, no links, no web fonts, no images from the internet, no external files of any kind.
- One short headline (at most 10 words) taken from the post, plus at most one short supporting line. Large, readable text that still reads on a phone.
- The brand name small in a corner. No other company's name or logo, no real person's face, no made-up numbers, prices, ratings, reviews or testimonials.
- Clean, modern, professional, with generous spacing; the text must fit inside the card without being cut off.
"@
  if ($env:IMAGE_STYLE) { $p += "`n- Style: $env:IMAGE_STYLE" }
  if ($D.image_note) { $p += "`n- Instruction from Mosharaf (follow it): $($D.image_note)" }
  return $p
}

# Claude with the AI team's claude.ai login (never a gateway or an API key), one turn, no tools.
function Invoke-CardClaude([string]$Prompt) {
  $route = @(Get-RepoClaudeRouteSettings) + @(Get-TeamClaudeRouteSettings)
  if ($route.Count -gt 0) { throw "Claude settings point to another route ($($route -join ', '))" }
  $cmd = Get-Command claude -ErrorAction SilentlyContinue | Select-Object -First 1
  if (-not $cmd) { throw 'claude is not installed' }
  $exe = $cmd.Source; $pre = @()
  if ($exe -notmatch '\.exe$' -and $env:OS -eq 'Windows_NT') {
    $dir = Split-Path $exe; $js = Join-Path $dir 'node_modules\@anthropic-ai\claude-code\cli.js'; $bin = Join-Path $dir 'node_modules\@anthropic-ai\claude-code\bin\claude.exe'
    if (Test-Path $bin) { $exe = $bin } elseif (Test-Path $js) { $n = Get-Command node -ErrorAction SilentlyContinue | Select-Object -First 1; if (-not $n) { throw 'node is not installed' }; $exe = $n.Source; $pre = @($js) }
  }
  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName = $exe
  $argv = @($pre) + @('-p', '--output-format', 'json', '--max-turns', '1', '--permission-mode', 'dontAsk', '--settings', (Join-Path $Team 'config\agent-settings.json'))
  $psi.Arguments = (@($argv | ForEach-Object { if ($_ -match '[\s"]') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ } })) -join ' '
  $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
  $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
  $psi.StandardOutputEncoding = [Text.Encoding]::UTF8; $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
  $psi.WorkingDirectory = $Team
  foreach ($n in $ClaudeRouteVars) { if ($psi.EnvironmentVariables.ContainsKey($n)) { $psi.EnvironmentVariables.Remove($n) } }
  $psi.EnvironmentVariables['CLAUDE_CONFIG_DIR'] = Get-TeamClaudeHome
  $p = [Diagnostics.Process]::Start($psi)
  $errT = $p.StandardError.ReadToEndAsync(); $outT = $p.StandardOutput.ReadToEndAsync()
  try { $b = (New-Object Text.UTF8Encoding $false).GetBytes($Prompt); $p.StandardInput.BaseStream.Write($b, 0, $b.Length) } catch {}
  try { $p.StandardInput.Close() } catch {}
  if (-not $p.WaitForExit(240000)) { try { $p.Kill() } catch {}; throw 'Claude took longer than 4 minutes' }
  $out = $outT.Result; $err = $errT.Result
  if ("$out$err" -match '(?i)run /login|not logged in|please log ?in') { throw 'Claude is not logged in for the AI team (claude-login.ps1)' }
  try { $j = $out | ConvertFrom-Json } catch { throw "Claude gave no answer ($(Get-Short1 ($err -replace '\s+', ' ') 160))" }
  if ($j.is_error) { throw "Claude: $(Get-Short1 "$($j.result)" 160)" }
  if ("$($j.result)" -match '(?i)usage limit reached|limit reached\|') { throw 'Claude usage limit' }
  return "$($j.result)"
}

function Invoke-CardGemini([string]$Prompt) {
  if (-not $env:GEMINI_API_KEY) { throw 'no GEMINI_API_KEY' }
  $model = if ($env:GEMINI_CARD_MODEL) { $env:GEMINI_CARD_MODEL } else { 'gemini-2.5-flash' }
  $base = if ($env:GEMINI_TEXT_BASE) { $env:GEMINI_TEXT_BASE.TrimEnd('/') } else { 'https://generativelanguage.googleapis.com/v1beta' }
  $body = @{ contents = @(@{ parts = @(@{ text = $Prompt }) }) } | ConvertTo-Json -Depth 6
  $r = Invoke-RestMethod -Method Post -Uri "$base/models/${model}:generateContent" -Headers @{ 'x-goog-api-key' = $env:GEMINI_API_KEY } -ContentType 'application/json; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($body)) -TimeoutSec 180
  return ((@($r.candidates[0].content.parts) | ForEach-Object { $_.text }) -join "`n")
}

function Invoke-CardFree([string]$Prompt) {
  if (-not $env:OMNIROUTE_BASE_URL) { throw 'no OMNIROUTE_BASE_URL (FreeLLMAPI)' }
  $base = $env:OMNIROUTE_BASE_URL.TrimEnd('/')
  $model = if ($env:OMNIROUTE_MODEL) { $env:OMNIROUTE_MODEL } else { 'auto' }
  $h = @{}; if ($env:OMNIROUTE_TOKEN) { $h['Authorization'] = "Bearer $($env:OMNIROUTE_TOKEN)"; $h['x-api-key'] = $env:OMNIROUTE_TOKEN }
  if ($env:OMNIROUTE_API -eq 'openai') {
    $body = @{ model = $model; max_tokens = 4096; messages = @(@{ role = 'user'; content = $Prompt }) } | ConvertTo-Json -Depth 6
    $r = Invoke-RestMethod -Method Post -Uri "$base/v1/chat/completions" -Headers $h -ContentType 'application/json; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($body)) -TimeoutSec 180
    return "$($r.choices[0].message.content)"
  }
  $h['anthropic-version'] = '2023-06-01'
  $body = @{ model = $model; max_tokens = 4096; messages = @(@{ role = 'user'; content = $Prompt }) } | ConvertTo-Json -Depth 6
  $r = Invoke-RestMethod -Method Post -Uri "$base/v1/messages" -Headers $h -ContentType 'application/json; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($body)) -TimeoutSec 180
  return ((@($r.content) | Where-Object { $_.type -eq 'text' } | ForEach-Object { $_.text }) -join "`n")
}

# Photographs the card with the browser in headless mode, in its own empty profile (your open Edge is not touched).
function Convert-CardToPng([string]$Html, [int]$W, [int]$H) {
  $exe = Get-CardBrowser
  if (-not $exe) { throw 'no Edge or Chrome found to draw the card (set CARD_BROWSER to the full path of msedge.exe)' }
  $work = Join-Path ([IO.Path]::GetTempPath()) ('wtai-card-' + [guid]::NewGuid().ToString('N'))
  New-Item -ItemType Directory -Force $work | Out-Null
  try {
    $hf = Join-Path $work 'card.html'; $png = Join-Path $work 'card.png'
    [IO.File]::WriteAllText($hf, $Html, (New-Object Text.UTF8Encoding $false))
    $a = @('--headless=new', '--disable-gpu', '--hide-scrollbars', '--no-first-run', '--no-default-browser-check', '--disable-extensions',
      '--mute-audio', '--disable-background-networking', '--disable-sync', '--force-device-scale-factor=1', "--user-data-dir=$(Join-Path $work 'profile')",
      "--window-size=$W,$H", "--screenshot=$png", ('file:///' + (($hf -replace '\\', '/').TrimStart('/') -replace ' ', '%20')))
    if ($env:OS -ne 'Windows_NT') { $a = @('--no-sandbox') + $a }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $exe
    $psi.Arguments = (@($a | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } })) -join ' '
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $p = [Diagnostics.Process]::Start($psi)
    $null = $p.StandardOutput.ReadToEndAsync(); $null = $p.StandardError.ReadToEndAsync()
    if (-not $p.WaitForExit(90000)) { try { $p.Kill() } catch {}; throw 'the browser did not finish drawing the card in 90 seconds' }
    if (-not (Test-Path $png)) { throw 'the browser made no picture of the card' }
    return [IO.File]::ReadAllBytes($png)
  } finally { Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue }
}

# One card: the HTML from the first engine in the chain that answers with a usable card, else the built-in card.
function New-CardImage($D, $Im, [string]$Aspect) {
  $wh = $CardSizes[$Aspect]; if (-not $wh) { $wh = $CardSizes['16:9'] }
  $W = $wh[0]; $H = $wh[1]
  $headline = if ($Im.title) { "$($Im.title)" } elseif ($D.subject) { "$($D.subject)" } else { "$($Im.alt)" }
  $sub = if ($Im.title -and $D.subject -and "$($D.subject)" -ne "$($Im.title)") { "$($D.subject)" } else { '' }
  $chain = @("$(if ($env:CARD_ENGINES) { $env:CARD_ENGINES } else { 'claude,gemini,freellmapi' })" -split '[,\s;]+' | Where-Object { $_ })
  $html = $null; $used = 'template'; $why = @()
  if ($chain -notcontains 'template' -or $chain.Count -gt 1) {
    $prompt = Get-CardPrompt $D $Im $headline $W $H
    foreach ($e in $chain) {
      try {
        $raw = switch ($e) { 'claude' { Invoke-CardClaude $prompt } 'gemini' { Invoke-CardGemini $prompt } 'freellmapi' { Invoke-CardFree $prompt } default { $null } }
        if (-not $raw) { continue }
        $safe = Protect-CardHtml $raw $W $H
        if ($safe) { $html = $safe; $used = $e; break }
        $why += "${e}: no HTML in the answer"
      } catch { $why += "${e}: $(Get-Short1 "$($_.Exception.Message)" 120)" }
    }
  }
  if (-not $html) {
    if ($why.Count) { [Console]::Out.WriteLine("  card: built-in design ($($why -join '; '))") }
    $html = Protect-CardHtml (Get-TemplateCard $headline $sub $W $H) $W $H
  }
  $script:CardLastEngine = $used
  return @{ bytes = (Convert-CardToPng $html $W $H); ext = 'png'; card = $used }
}
