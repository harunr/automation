# Turns an APPROVED video_script draft into a production folder: outbox\video\<date>-<slug>\ with
#   script.md       scenes as a table (seconds, narration, visual, camera, sound) and chapter times
#   voiceover.txt   the narration for ElevenLabs (with <break> pauses), and voiceover-commands.txt (how to make it)
#   shots.txt       one shot prompt per scene for your image or video tool
#   youtube.json    title, description (with chapters), tags, category, playlist; facebook.txt the caption
#   thumbnail.*     when an image engine is set (image-render.ps1), plus its words in thumbnail.txt
# Then you make the voice (ElevenLabs) and the video, and save the finished file in that folder as video.mp4.
#   -Date <yyyy-MM-dd> -File <draft.json>  one draft;   no arguments = every approved video_script without a folder
param([string]$Date = '', [string]$File = '')
. "$PSScriptRoot\lib.ps1"
Import-Env
function Say([string]$t) { [Console]::Out.WriteLine($t) }
function Get-Slug([string]$s) { $n = ($s.ToLower() -replace '[^a-z0-9]+', '-').Trim('-'); if ($n.Length -gt 50) { $n = $n.Substring(0, 50).Trim('-') }; if (-not $n) { $n = 'video' }; return $n }
function Get-Clock([int]$sec) { return ('{0}:{1:d2}' -f [int][Math]::Floor($sec / 60), ($sec % 60)) }
function Save-Text([string]$p, [string]$t) { [IO.File]::WriteAllText($p, $t, (New-Object Text.UTF8Encoding $false)) }

$jobs = @()
if ($Date -and $File) {
  if ($Date -notmatch '^\d{4}-\d{2}-\d{2}$' -or $File -notmatch '^[A-Za-z0-9._-]+\.json$') { Say 'Bad draft reference.'; return }
  $jobs += [pscustomobject]@{ Date = $Date; File = $File }
} else {
  $csv = Join-Path $Team 'outbox\approvals.csv'
  if (Test-Path $csv) { $jobs = @(Import-Csv $csv -Encoding UTF8 | Where-Object { $_.Status -eq 'Approved' -and $_.Kind -eq 'video_script' }) }
}
$made = 0
foreach ($j in $jobs) {
  $path = Join-Path $Team "outbox\drafts\$($j.Date)\$($j.File)"
  if (-not (Test-Path $path)) { continue }
  $d = Get-Content $path -Raw -Encoding UTF8 | ConvertFrom-Json
  if ("$($d.kind)" -ne 'video_script') { continue }
  $slug = Get-Slug "$($d.subject)"
  $dir = Join-Path $Team "outbox\video\$($j.Date)-$slug"
  if ((Test-Path (Join-Path $dir 'youtube.json')) -and -not ($Date -and $File)) { continue }
  New-Item -ItemType Directory -Force $dir | Out-Null
  if (@($d.images).Count) { & "$PSScriptRoot\image-render.ps1" -Date $j.Date -File $j.File | Out-Null; $d = Get-Content $path -Raw -Encoding UTF8 | ConvertFrom-Json }

  $scenes = @($d.scenes)
  $md = New-Object System.Collections.Generic.List[string]
  $md.Add("# $($d.subject)"); $md.Add(''); $md.Add("Series: $($d.series), episode $($d.episode). Source: $($d.source). Format: $(if ($d.format) { $d.format } else { 'long' }).")
  $md.Add(''); $md.Add("$($d.body)"); $md.Add('')
  $md.Add('| # | Time | Narration | Visual (shot prompt) | Camera | Sound |'); $md.Add('|---|---|---|---|---|---|')
  $t = 0; $chapters = New-Object System.Collections.Generic.List[string]; $shots = New-Object System.Collections.Generic.List[string]
  foreach ($s in $scenes) {
    $sec = [int]$s.seconds; if ($sec -le 0) { $sec = 30 }
    $cell = { param($x) ("$x" -replace '\|', '/' -replace "`r?`n", ' ') }
    $md.Add("| $($s.n) | $(Get-Clock $t) | $(& $cell $s.narration) | $(& $cell $s.visual) | $(& $cell $s.camera) | $(& $cell $s.sound) |")
    $first = ("$($s.narration)" -split '[.!?]')[0]; if ($first.Length -gt 50) { $first = $first.Substring(0, 50).Trim() + '...' }
    $chapters.Add("$(Get-Clock $t) $first")
    $shots.Add("Scene $($s.n) ($sec s, $(Get-Clock $t)): $($s.visual) | camera: $($s.camera)")
    $t += $sec
  }
  $md.Add(''); $md.Add("Total: about $(Get-Clock $t).")
  Save-Text (Join-Path $dir 'script.md') ($md -join "`r`n")
  Save-Text (Join-Path $dir 'shots.txt') ($shots -join "`r`n`r`n")
  $voice = if ($d.voiceover) { "$($d.voiceover)" } else { (@($scenes | ForEach-Object { "$($_.narration)" }) -join "`r`n<break time=""1.0s"" />`r`n") }
  Save-Text (Join-Path $dir 'voiceover.txt') $voice
  $cmd = @"
Make the voiceover with ElevenLabs (two ways):
1. In the app: the draft card's Make voiceover button (needs ELEVENLABS_API_KEY and ELEVENLABS_VOICE_ID in Settings > Keys).
2. Yourself: paste voiceover.txt into ElevenLabs Text to Speech (model Eleven Multilingual v2, stability 0.45, similarity 0.8,
   style 0.3), download the MP3 as voiceover.mp3 into this folder.
Or in PowerShell:
cd D:\automation\ai-team\scripts
.\elevenlabs-tts.ps1 -Folder "$dir"
Then build the video from shots.txt with your video tool and save it here as video.mp4. The app's Upload button sends it.
"@
  Save-Text (Join-Path $dir 'voiceover-commands.txt') $cmd
  $desc = "$($d.youtube.description)".Trim()
  if ($chapters.Count -ge 3 -and $desc -notmatch '(?m)^0:00') { $desc += "`r`n`r`nChapters`r`n" + ($chapters -join "`r`n") }
  $yt = [ordered]@{ title = "$($d.subject)".Substring(0, [Math]::Min(100, "$($d.subject)".Length)); description = $desc
    tags = @($d.youtube.tags | Select-Object -First 20); category = $(if ("$($d.youtube.category)" -eq 'Education') { 'Education' } else { 'Entertainment' })
    playlist = "$($d.youtube.playlist)"; made_for_kids = $false; synthetic_media = $true; seconds = $t; format = $(if ($d.format) { "$($d.format)" } else { 'long' }) }
  Save-Text (Join-Path $dir 'youtube.json') ($yt | ConvertTo-Json -Depth 4)
  Save-Text (Join-Path $dir 'facebook.txt') "$($d.facebook_caption)"
  $thumb = @($d.images | Where-Object { "$($_.placement)" -eq 'thumbnail' -and $_.file }) | Select-Object -First 1
  if (-not $thumb) { $thumb = @($d.images | Where-Object { $_.file }) | Select-Object -First 1 }
  if ($thumb) { $src = Join-Path $Team "outbox\images\$($thumb.file)"; if (Test-Path $src) { Copy-Item $src (Join-Path $dir ('thumbnail' + [IO.Path]::GetExtension($src))) -Force } }
  Save-Text (Join-Path $dir 'thumbnail.txt') ("Words on the thumbnail: $($d.thumbnail_text)`r`nPrompt: $(@($d.images)[0].prompt)")
  $d | Add-Member -NotePropertyName video_folder -NotePropertyValue ("outbox\video\$($j.Date)-$slug") -Force
  [IO.File]::WriteAllText($path, ($d | ConvertTo-Json -Depth 10), (New-Object Text.UTF8Encoding $false))
  Write-Audit 'video_pack' 'lead-video' '' '' $j.File "folder outbox\video\$($j.Date)-$slug"
  Say "VIDEO PACK ai-team\outbox\video\$($j.Date)-$slug ($($scenes.Count) scenes, about $(Get-Clock $t))"
  $made++
}
Say "Video packs: $made made."
