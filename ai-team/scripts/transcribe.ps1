# Speech to text for the desktop app's mic button.
# The app saves your recording to a temp file and calls this script; the script reads the keys from
# ai-team\config\.env itself, so the app never sees them.
# Order: ElevenLabs Scribe (ELEVENLABS_API_KEY; best for Bangla and Bangla-English mixed), then Gemini audio
# (GEMINI_API_KEY), then FreeLLMAPI (OMNIROUTE_BASE_URL, /v1/audio/transcriptions), then Groq (GROQ_API_KEY).
# Change with VOICE_ENGINE=auto|elevenlabs|gemini|freellmapi|groq in .env. Your recording goes to that service.
# Then Claude (the AI team's claude.ai login) tidies the text into the command you meant, keeping names, numbers,
# addresses and links as spoken (VOICE_CLEANUP=off turns that off). The text still lands in the Task box for you to
# check; nothing runs by itself.
# It only turns audio into text and writes it to -OutFile. It sends nothing else and runs nothing.
# The log line has the engine and the length, never the words you said.
param(
  [Parameter(Mandatory = $true)][string]$AudioFile,
  [Parameter(Mandatory = $true)][string]$OutFile,
  [ValidateSet('auto', 'bn', 'en', 'to-en')][string]$Language = 'auto',
  [ValidateSet('audio/webm', 'audio/ogg', 'audio/mp4', 'audio/wav')][string]$Mime = 'audio/webm'
)
. "$PSScriptRoot\lib.ps1"

function Get-Short([string]$s) {
  $s = ($s -replace '\s+', ' ').Trim()
  if ($s.Length -gt 220) { $s = $s.Substring(0, 220) + '...' }
  return $s
}

function Invoke-Scribe {
  $client = [System.Net.Http.HttpClient]::new()
  $client.Timeout = [TimeSpan]::FromSeconds(90)
  try {
    $client.DefaultRequestHeaders.Add('xi-api-key', $env:ELEVENLABS_API_KEY)
    $form = [System.Net.Http.MultipartFormDataContent]::new()
    $file = [System.Net.Http.ByteArrayContent]::new([IO.File]::ReadAllBytes($AudioFile))
    $file.Headers.ContentType = [System.Net.Http.Headers.MediaTypeHeaderValue]::Parse($Mime)
    $form.Add($file, 'file', [IO.Path]::GetFileName($AudioFile))
    $model = if ($env:ELEVENLABS_STT_MODEL) { $env:ELEVENLABS_STT_MODEL } else { 'scribe_v1' }
    $form.Add([System.Net.Http.StringContent]::new($model), 'model_id')
    $form.Add([System.Net.Http.StringContent]::new('false'), 'tag_audio_events')
    if ($Language -eq 'bn') { $form.Add([System.Net.Http.StringContent]::new('ben'), 'language_code') }
    elseif ($Language -eq 'en') { $form.Add([System.Net.Http.StringContent]::new('eng'), 'language_code') }
    $base = if ($env:ELEVENLABS_BASE) { $env:ELEVENLABS_BASE.TrimEnd('/') } else { 'https://api.elevenlabs.io' }
    $resp = $client.PostAsync("$base/v1/speech-to-text", $form).GetAwaiter().GetResult()
    $body = [Text.Encoding]::UTF8.GetString($resp.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult())
    if (-not $resp.IsSuccessStatusCode) { throw "HTTP $([int]$resp.StatusCode): $(Get-Short $body)" }
    $j = $body | ConvertFrom-Json
    if ($null -eq $j.text) { throw "No text in the answer: $(Get-Short $body)" }
    return [string]$j.text
  } finally { $client.Dispose() }
}

function Invoke-GeminiAudio([bool]$Translate) {
  $model = if ($env:GEMINI_VOICE_MODEL) { $env:GEMINI_VOICE_MODEL } else { 'gemini-2.5-flash' }
  $base = if ($env:GEMINI_TEXT_BASE) { $env:GEMINI_TEXT_BASE.TrimEnd('/') } else { 'https://generativelanguage.googleapis.com/v1beta' }
  $ask = if ($Translate) { 'Translate this recording (Bangla, English or both) into clear English. Answer with the English text only.' }
    else { 'Transcribe this recording exactly as spoken. It may mix Bangla and English: write Bangla words in Bangla script and English words, names, numbers and links in English. Answer with the transcript only.' }
  if ($script:Hint) { $ask += " Names that may come up: $($script:Hint)" }
  $b64 = [Convert]::ToBase64String([IO.File]::ReadAllBytes($AudioFile))
  $body = @{ contents = @(@{ parts = @(@{ text = $ask }, @{ inline_data = @{ mime_type = $Mime; data = $b64 } }) }) } | ConvertTo-Json -Depth 8
  $r = Invoke-RestMethod -Method Post -Uri "$base/models/${model}:generateContent" -Headers @{ 'x-goog-api-key' = $env:GEMINI_API_KEY } -ContentType 'application/json; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($body)) -TimeoutSec 90
  $t = (@($r.candidates[0].content.parts) | ForEach-Object { $_.text }) -join ' '
  if (-not "$t".Trim()) { throw 'Gemini returned no text' }
  return "$t"
}

# Claude tidies the words into the command you meant: fixes misheard words and spelling, keeps the language you
# spoke (or English for the to-en mode), never adds a task. On any problem the raw text is kept.
function Get-CleanText([string]$Raw, [bool]$Translate) {
  if ($env:VOICE_CLEANUP -eq 'off' -or $Raw.Length -gt 4000) { return $Raw }
  try {
    . "$PSScriptRoot\card-lib.ps1"
    $lang = if ($Translate) { 'Write it in clear English.' } else { 'Keep the language as spoken: Bangla in Bangla script, English in English; do not translate.' }
    $p = "This is a voice command to an AI team app, turned into text by speech recognition, so some words may be misheard. Rewrite it as the command the speaker meant. $lang Fix misheard words, spelling and punctuation only. Keep every name, number, date, email address and link exactly as spoken. Do not add, drop or answer anything. Known names: $($script:Hint)`nAnswer with the command text only, nothing else.`n`nTEXT:`n$Raw"
    $c = "$(Invoke-CardClaude $p)".Trim().Trim('"')
    if (-not $c -or $c.Length -gt [Math]::Max(200, $Raw.Length * 3)) { return $Raw }
    return $c
  } catch { Write-Log 'voice' "cleanup skipped: $(Get-Short "$($_.Exception.Message)")"; return $Raw }
}

function Invoke-Whisper([string]$Url, [string]$Token, [string]$Model, [bool]$Translate) {
  $client = [System.Net.Http.HttpClient]::new()
  $client.Timeout = [TimeSpan]::FromSeconds(90)
  try {
    if ($Token) {
      $client.DefaultRequestHeaders.Authorization = [System.Net.Http.Headers.AuthenticationHeaderValue]::new('Bearer', $Token)
    }
    $form = [System.Net.Http.MultipartFormDataContent]::new()
    $bytes = [IO.File]::ReadAllBytes($AudioFile)
    $file = [System.Net.Http.ByteArrayContent]::new($bytes)
    $file.Headers.ContentType = [System.Net.Http.Headers.MediaTypeHeaderValue]::Parse($Mime)
    $form.Add($file, 'file', [IO.Path]::GetFileName($AudioFile))
    $form.Add([System.Net.Http.StringContent]::new($Model), 'model')
    $form.Add([System.Net.Http.StringContent]::new('json'), 'response_format')
    $form.Add([System.Net.Http.StringContent]::new('0'), 'temperature')
    if (-not $Translate -and $Language -ne 'auto') {
      $form.Add([System.Net.Http.StringContent]::new($Language), 'language')
    }
    if ($script:Hint) { $form.Add([System.Net.Http.StringContent]::new($script:Hint), 'prompt') }
    $resp = $client.PostAsync($Url, $form).GetAwaiter().GetResult()
    $raw = $resp.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult()
    $body = [Text.Encoding]::UTF8.GetString($raw)
    if (-not $resp.IsSuccessStatusCode) {
      throw "HTTP $([int]$resp.StatusCode): $(Get-Short $body)"
    }
    $j = $body | ConvertFrom-Json
    if ($null -eq $j.text) { throw "No text in the answer: $(Get-Short $body)" }
    return [string]$j.text
  } finally {
    $client.Dispose()
  }
}

try {
  Import-Env
  Add-Type -AssemblyName System.Net.Http
  [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
  if (-not (Test-Path -LiteralPath $AudioFile)) { throw "The recording file is missing." }

  # Word list that helps Whisper spell names right. VOICE_PROMPT=off turns it off.
  $script:Hint = 'Webtricker, MarkupMarvel, Outcomora, Zoho, LinkedIn, Upwork, Clutch, white-label, Next.js, WordPress, Shopify, SEO, lead-engineer, lead-marketing, lead-seo, lead-collections, lead-growth, lead-communication, lead-ecommerce.'
  if ($env:VOICE_PROMPT -eq 'off') { $script:Hint = '' }
  elseif ($env:VOICE_PROMPT) { $script:Hint = $env:VOICE_PROMPT }

  $translate = $Language -eq 'to-en'
  $path = if ($translate) { 'audio/translations' } else { 'audio/transcriptions' }
  $order = if ($env:VOICE_ENGINE) { $env:VOICE_ENGINE.Trim().ToLower() } else { 'auto' }

  $tries = @()
  if (@('auto', 'elevenlabs') -contains $order -and $env:ELEVENLABS_API_KEY -and (-not $translate -or $env:VOICE_CLEANUP -ne 'off')) { $tries += , @('ElevenLabs Scribe', 'scribe', '', '') }
  if (@('auto', 'gemini') -contains $order -and $env:GEMINI_API_KEY) { $tries += , @('Gemini', 'gemini', '', '') }
  if (@('auto', 'freellmapi') -contains $order -and $env:OMNIROUTE_BASE_URL) {
    $b = $env:OMNIROUTE_BASE_URL.Trim().TrimEnd('/')
    if ($b -notmatch '/v1$') { $b += '/v1' }
    $m = if ($env:VOICE_MODEL) { $env:VOICE_MODEL } else { 'whisper-large-v3' }
    $tries += , @('FreeLLMAPI', "$b/$path", $env:OMNIROUTE_TOKEN, $m)
  }
  if (@('auto', 'groq') -contains $order -and $env:GROQ_API_KEY) {
    $m = if ($env:GROQ_VOICE_MODEL) { $env:GROQ_VOICE_MODEL } else { 'whisper-large-v3' }
    # Translation to English works on whisper-large-v3 only, not on the turbo model.
    if ($translate) { $m = 'whisper-large-v3' }
    $tries += , @('Groq', "https://api.groq.com/openai/v1/$path", $env:GROQ_API_KEY, $m)
  }
  if (-not $tries.Count) {
    throw 'Voice is off. Save ELEVENLABS_API_KEY or GEMINI_API_KEY in Settings > Keys (or GROQ_API_KEY, or OMNIROUTE_BASE_URL for FreeLLMAPI).'
  }

  $errors = @()
  foreach ($t in $tries) {
    try {
      $text = switch ($t[1]) { 'scribe' { Invoke-Scribe } 'gemini' { Invoke-GeminiAudio $translate } default { Invoke-Whisper $t[1] $t[2] $t[3] $translate } }
      $text = "$text".Trim()
      if (-not $text) { throw 'It heard no words.' }
      $raw = $text
      $text = Get-CleanText $raw $translate
      if ($text -ne $raw) { Write-Output 'CLEANED: Claude' }
      [IO.File]::WriteAllText($OutFile, $text, [Text.UTF8Encoding]::new($false))
      Write-Log 'voice' "ok engine=$($t[0]) mode=$Language chars=$($text.Length)"
      Write-Output "ENGINE: $($t[0])"
      exit 0
    } catch {
      $msg = "$($t[0]): $(Get-Short "$($_.Exception.Message)")"
      $errors += $msg
      Write-Log 'voice' "failed $msg"
    }
  }
  throw ($errors -join ' | ')
} catch {
  [Console]::Error.WriteLine("$($_.Exception.Message)")
  exit 1
}
