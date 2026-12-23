# Speech to text for the desktop app's mic button.
# The app saves your recording to a temp file and calls this script; the script reads the keys from
# ai-team\config\.env itself, so the app never sees them.
# Order: FreeLLMAPI (OMNIROUTE_BASE_URL, /v1/audio/transcriptions) first, then Groq directly (GROQ_API_KEY).
# Change with VOICE_ENGINE=auto|freellmapi|groq in .env.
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
  if ($order -ne 'groq' -and $env:OMNIROUTE_BASE_URL) {
    $b = $env:OMNIROUTE_BASE_URL.Trim().TrimEnd('/')
    if ($b -notmatch '/v1$') { $b += '/v1' }
    $m = if ($env:VOICE_MODEL) { $env:VOICE_MODEL } else { 'whisper-large-v3' }
    $tries += , @('FreeLLMAPI', "$b/$path", $env:OMNIROUTE_TOKEN, $m)
  }
  if ($order -ne 'freellmapi' -and $env:GROQ_API_KEY) {
    $m = if ($env:GROQ_VOICE_MODEL) { $env:GROQ_VOICE_MODEL } else { 'whisper-large-v3' }
    # Translation to English works on whisper-large-v3 only, not on the turbo model.
    if ($translate) { $m = 'whisper-large-v3' }
    $tries += , @('Groq', "https://api.groq.com/openai/v1/$path", $env:GROQ_API_KEY, $m)
  }
  if (-not $tries.Count) {
    throw 'Voice is off. Add GROQ_API_KEY (or OMNIROUTE_BASE_URL for FreeLLMAPI) to ai-team\config\.env.'
  }

  $errors = @()
  foreach ($t in $tries) {
    try {
      $text = Invoke-Whisper $t[1] $t[2] $t[3] $translate
      $text = "$text".Trim()
      if (-not $text) { throw 'It heard no words.' }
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
