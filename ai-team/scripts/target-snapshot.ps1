# Reads each target's content list (read only) into state\targets\<id>\snapshot\posts.json, so every engine
# (also text-only ones) gets the post list in its prompt. -Target <id> for one target; no argument = all active.
param([string]$Target = '')
. "$PSScriptRoot\lib.ps1"
Import-Env

function Get-WpAuth($T) {
  $u = [Environment]::GetEnvironmentVariable("$($T.user_env)"); $p = [Environment]::GetEnvironmentVariable("$($T.key_env)")
  if (-not $u -or -not $p) { return $null }
  return 'Basic ' + [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("${u}:$p"))
}

$ids = if ($Target) { @($Target) } else { Get-TargetIds }
if (-not $ids.Count) { Write-Host 'No targets. Copy config\targets.example.json to config\targets.json first.'; return }
foreach ($id in $ids) {
  $t = Get-Target $id
  if (-not $t) { Write-Host "${id}: not in targets.json"; continue }
  if ($t.paused -and -not $Target) { continue }
  if (-not (Test-TargetAllows $t 'read')) { Write-Host "${id}: read not allowed, skipped"; continue }
  $dir = Join-Path (Get-TargetDir $id) 'snapshot'
  New-Item -ItemType Directory -Force $dir | Out-Null
  try {
    $posts = $null
    switch ("$($t.adapter)") {
      'agent-api' {
        $key = [Environment]::GetEnvironmentVariable("$($t.key_env)")
        if (-not $key) { Write-Host "${id}: $($t.key_env) is not set in config\.env"; continue }
        $r = Invoke-RestMethod -Method Get -Uri "$($t.api_url)?status=all&limit=200" -Headers @{ Authorization = "Bearer $key" } -TimeoutSec 60
        $posts = @($r.posts | ForEach-Object { [ordered]@{ title = $_.title; slug = $_.slug; published = [bool]$_.published; source = $_.source;
          revision_waiting = [bool]$_.hasPendingRevision; seo_score = $_.seoScore; seo_title = $_.seoTitle; seo_description = $_.seoDescription;
          focus_keyword = $_.focusKeyword; updated = $_.updatedAt; modified = $_.contentModifiedAt; url = "$($t.site_url)/blog/$($_.slug)" } })
      }
      'wordpress' {
        $auth = Get-WpAuth $t
        if (-not $auth) { Write-Host "${id}: $($t.user_env) / $($t.key_env) are not set in config\.env"; continue }
        $r = Invoke-RestMethod -Method Get -Uri "$($t.site_url)/wp-json/wp/v2/posts?per_page=100&status=publish,draft,pending&context=edit&_fields=id,slug,status,title,modified,link" -Headers @{ Authorization = $auth } -TimeoutSec 60
        $posts = @($r | ForEach-Object { [ordered]@{ id = $_.id; title = "$($_.title.raw)"; slug = $_.slug; published = ($_.status -eq 'publish'); updated = $_.modified; url = $_.link } })
      }
      default { Write-Host "${id}: adapter $($t.adapter) has no snapshot (read-only or research)"; continue }
    }
    $out = [ordered]@{ target = $id; read_at = (Get-Date).ToString('s'); count = $posts.Count; posts = $posts }
    [IO.File]::WriteAllText((Join-Path $dir 'posts.json'), ($out | ConvertTo-Json -Depth 6), (New-Object System.Text.UTF8Encoding $false))
    Write-Host "${id}: ok: $($posts.Count) post(s)"
    Write-Log 'targets' "snapshot ${id}: $($posts.Count) posts"
  } catch {
    $code = try { [int]$_.Exception.Response.StatusCode } catch { 0 }
    Write-Host "${id}: failed ($code): $($_.Exception.Message)"
    Write-Log 'targets' "snapshot ${id} failed ($code)"
  }
}
