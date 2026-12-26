# Makes voiceover.mp3 in a video folder from its voiceover.txt with the ElevenLabs API (you start it: the app's Make
# voiceover button, or this command). Needs ELEVENLABS_API_KEY and ELEVENLABS_VOICE_ID (Settings > Keys).
# Long text is sent in parts of at most 4,500 characters (split at scene breaks) and joined into one file.
param([Parameter(Mandatory)][string]$Folder)
. "$PSScriptRoot\lib.ps1"
Import-Env
function Say([string]$t) { [Console]::Out.WriteLine($t) }
$full = [IO.Path]::GetFullPath($Folder)
$videoRoot = [IO.Path]::GetFullPath((Join-Path $Team 'outbox\video'))
if (-not $full.StartsWith($videoRoot, [StringComparison]::OrdinalIgnoreCase)) { Say 'The folder must be inside ai-team\outbox\video.'; return }
$txt = Join-Path $full 'voiceover.txt'
if (-not (Test-Path $txt)) { Say 'No voiceover.txt in that folder. Make the video pack first.'; return }
if (-not $env:ELEVENLABS_API_KEY -or -not $env:ELEVENLABS_VOICE_ID) { Say 'Set ELEVENLABS_API_KEY and ELEVENLABS_VOICE_ID first (see the setup checklist).'; return }
$base = if ($env:ELEVENLABS_BASE) { $env:ELEVENLABS_BASE.TrimEnd('/') } else { 'https://api.elevenlabs.io/v1' }
$model = if ($env:ELEVENLABS_MODEL) { $env:ELEVENLABS_MODEL } else { 'eleven_multilingual_v2' }
$text = Get-Content $txt -Raw -Encoding UTF8
$parts = New-Object System.Collections.Generic.List[string]; $cur = ''
foreach ($p in ($text -split '(?=<break time="[0-9.]+s" />)')) {
  if (($cur.Length + $p.Length) -gt 4500 -and $cur) { $parts.Add($cur); $cur = '' }
  $cur += $p
}
if ($cur.Trim()) { $parts.Add($cur) }
$out = Join-Path $full 'voiceover.mp3'
$fs = [IO.File]::Create($out)
try {
  $i = 0
  foreach ($p in $parts) {
    $i++
    $body = @{ text = $p.Trim(); model_id = $model; voice_settings = @{ stability = 0.45; similarity_boost = 0.8; style = 0.3; use_speaker_boost = $true } } | ConvertTo-Json -Depth 4
    $tmp = [IO.Path]::GetTempFileName()
    Invoke-WebRequest -Method Post -Uri "$base/text-to-speech/$($env:ELEVENLABS_VOICE_ID)?output_format=mp3_44100_128" -Headers @{ 'xi-api-key' = $env:ELEVENLABS_API_KEY; Accept = 'audio/mpeg' } `
      -ContentType 'application/json; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($body)) -OutFile $tmp -TimeoutSec 300 -UseBasicParsing
    $b = [IO.File]::ReadAllBytes($tmp); Remove-Item $tmp
    $fs.Write($b, 0, $b.Length)
    Say "Part $i of $($parts.Count): $([Math]::Round($b.Length / 1024)) KB"
  }
} catch { Say "ElevenLabs failed: $(Get-Short1 "$($_.Exception.Message)" 200)"; Send-Alert "Webtricker AI: the ElevenLabs voiceover failed: $(Get-Short1 "$($_.Exception.Message)" 140)" 'failed' 'check ELEVENLABS_API_KEY, ELEVENLABS_VOICE_ID and your ElevenLabs credits, then press Make voiceover again'; $fs.Close(); Remove-Item $out -ErrorAction SilentlyContinue; return }
finally { $fs.Close() }
Write-Audit 'voiceover_made' 'lead-video' 'elevenlabs' '' (Split-Path $full -Leaf) "$($parts.Count) part(s)"
Say "Voiceover saved: $out"
