# Shared helpers. Dot-source with: . "$PSScriptRoot\lib.ps1"
$ErrorActionPreference = 'Stop'
$Team = Split-Path $PSScriptRoot -Parent
$Root = Split-Path $Team -Parent
$Today = Get-Date -Format 'yyyy-MM-dd'

# Keys come from config\.env first. A key that is not in .env is read from Windows Credential Manager (saved there
# with Settings > Keys in the app, or scripts\key-store.ps1), under the name WebtrickerAI:<NAME>.
$SecretNames = New-Object System.Collections.Generic.List[string]
function Import-Env {
  $f = Join-Path $Team 'config\.env'
  $names = @()
  if (Test-Path $f) {
    foreach ($line in Get-Content $f) {
      if ($line -match '^\s*#' -or $line -notmatch '=') { continue }
      $k, $v = $line -split '=', 2
      $k = $k.Trim(); $v = $v.Trim()
      if (-not $v) { $names += $k; continue }
      Set-Item -Path "env:$k" -Value $v
      if ($k -match 'KEY|TOKEN|SECRET|PASSWORD') { [void]$SecretNames.Add($k) }
    }
  }
  $stored = Get-StoredSecretNames
  foreach ($k in $stored) {
    if ([Environment]::GetEnvironmentVariable($k)) { continue }
    $v = Get-StoredSecret $k
    if ($v) { Set-Item -Path "env:$k" -Value $v; [void]$SecretNames.Add($k) }
  }
  if (-not (Test-Path $f) -and -not $stored.Count) { throw "Missing $f. Copy config\.env.example to config\.env and fill it in." }
}

# Windows Credential Manager (generic credentials), through the Windows API. Values are never written to logs.
$script:CredReady = $false
function Initialize-CredApi {
  if ($script:CredReady) { return $true }
  if ($env:OS -ne 'Windows_NT') { return $false }
  try {
    if (-not ('WtCred' -as [type])) {
      Add-Type -TypeDefinition @"
using System; using System.Runtime.InteropServices; using System.Text;
public static class WtCred {
  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
  public struct CREDENTIAL { public int Flags; public int Type; public string TargetName; public string Comment;
    public System.Runtime.InteropServices.ComTypes.FILETIME LastWritten; public int CredentialBlobSize; public IntPtr CredentialBlob;
    public int Persist; public int AttributeCount; public IntPtr Attributes; public string TargetAlias; public string UserName; }
  [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool CredReadW(string target, int type, int flags, out IntPtr cred);
  [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool CredWriteW(ref CREDENTIAL cred, int flags);
  [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool CredDeleteW(string target, int type, int flags);
  [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern bool CredEnumerateW(string filter, int flags, out int count, out IntPtr creds);
  [DllImport("advapi32.dll")] static extern void CredFree(IntPtr p);
  public static string Read(string target) {
    IntPtr p; if (!CredReadW(target, 1, 0, out p)) return null;
    try { var c = (CREDENTIAL)Marshal.PtrToStructure(p, typeof(CREDENTIAL)); if (c.CredentialBlobSize == 0) return "";
      return Marshal.PtrToStringUni(c.CredentialBlob, c.CredentialBlobSize / 2); } finally { CredFree(p); } }
  public static bool Write(string target, string secret) {
    var b = Encoding.Unicode.GetBytes(secret); var c = new CREDENTIAL(); c.Type = 1; c.TargetName = target; c.Persist = 2;
    c.UserName = "WebtrickerAI"; c.CredentialBlobSize = b.Length; c.CredentialBlob = Marshal.AllocHGlobal(b.Length);
    try { Marshal.Copy(b, 0, c.CredentialBlob, b.Length); return CredWriteW(ref c, 0); } finally { Marshal.FreeHGlobal(c.CredentialBlob); } }
  public static bool Delete(string target) { return CredDeleteW(target, 1, 0); }
  public static string[] List(string filter) {
    int n; IntPtr p; if (!CredEnumerateW(filter, 0, out n, out p)) return new string[0];
    try { var r = new string[n]; for (int i = 0; i < n; i++) { var cp = Marshal.ReadIntPtr(p, i * IntPtr.Size);
      var c = (CREDENTIAL)Marshal.PtrToStructure(cp, typeof(CREDENTIAL)); r[i] = c.TargetName; } return r; } finally { CredFree(p); } }
}
"@
    }
    $script:CredReady = $true
  } catch { Write-Log 'runner' "Credential Manager not available: $($_.Exception.Message)"; return $false }
  return $true
}
# config\keys-stored.txt lists the NAMES saved in Credential Manager (never values); without it nothing is loaded
# from there, so runs on a PC that never used the key store start as fast as before.
function Get-StoredSecretNames {
  $f = Join-Path $Team 'config\keys-stored.txt'
  if (-not (Test-Path $f)) { return @() }
  $want = @(Get-Content $f | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '^[A-Z][A-Z0-9_]{1,60}$' })
  if (-not $want.Count -or -not (Initialize-CredApi)) { return @() }
  $have = @([WtCred]::List('WebtrickerAI:*') | ForEach-Object { $_ -replace '^WebtrickerAI:', '' })
  return @($want | Where-Object { $have -contains $_ })
}
function Get-StoredSecret([string]$Name) {
  if ($Name -notmatch '^[A-Z][A-Z0-9_]{1,60}$' -or -not (Initialize-CredApi)) { return $null }
  return [WtCred]::Read("WebtrickerAI:$Name")
}

function Write-Log([string]$Name, [string]$Text) {
  $dir = Join-Path $Team "logs\$Today"
  New-Item -ItemType Directory -Force $dir | Out-Null
  # A key or token value never reaches a log, even inside an error message.
  foreach ($k in $SecretNames) { $v = [Environment]::GetEnvironmentVariable($k); if ($v -and $v.Length -ge 8) { $Text = $Text.Replace($v, "***$k***") } }
  Add-Content -Path (Join-Path $dir "$Name.log") -Value "$(Get-Date -Format 'HH:mm:ss') $Text" -Encoding UTF8
}

# ---------- days off, quiet hours and alerts (config\hours.json, written by the app's Settings) ----------
# days_off: no scheduled run starts on these days (Friday off is his rule). quiet: alerts wait until it ends.
# alerts: which kinds reach his phone. blocker = needs him (login expired, key missing, engine resting);
# failed = a job failed on every engine; restart = PC restarted with jobs cut off; summary = a plan made
# drafts; progress = routine notes (off by default).
function Get-HoursConfig {
  $c = [pscustomobject]@{ days_off = @('Friday'); quiet_start = '23:30'; quiet_end = '07:00'
    alerts = [pscustomobject]@{ blocker = $true; failed = $true; restart = $true; summary = $true; progress = $false } }
  $f = Join-Path $Team 'config\hours.json'
  if (Test-Path $f) {
    try {
      $j = Get-Content $f -Raw -Encoding UTF8 | ConvertFrom-Json
      $names = 'Sunday','Monday','Tuesday','Wednesday','Thursday','Friday','Saturday'
      if ($null -ne $j.days_off) { $c.days_off = @(@($j.days_off) | Where-Object { $names -contains $_ }) }
      foreach ($k in 'quiet_start','quiet_end') { if ("$($j.$k)" -match '^([01]\d|2[0-3]):[0-5]\d$' -or "$($j.$k)" -eq '') { $c.$k = "$($j.$k)" } }
      if ($j.alerts) { foreach ($k in 'blocker','failed','restart','summary','progress') { if ($null -ne $j.alerts.$k) { $c.alerts.$k = [bool]$j.alerts.$k } } }
    } catch { Write-Log 'runner' "hours.json unreadable, using defaults (Friday off, quiet 23:30-07:00): $_" }
  }
  return $c
}
function Test-DayOff([datetime]$At = (Get-Date)) { return (@((Get-HoursConfig).days_off) -contains $At.DayOfWeek.ToString()) }
function Test-QuietNow([datetime]$At = (Get-Date)) {
  $h = Get-HoursConfig
  if (-not $h.quiet_start -or -not $h.quiet_end -or $h.quiet_start -eq $h.quiet_end) { return $false }
  $now = $At.ToString('HH:mm')
  if ($h.quiet_start -lt $h.quiet_end) { return ($now -ge $h.quiet_start -and $now -lt $h.quiet_end) }
  return ($now -ge $h.quiet_start -or $now -lt $h.quiet_end)   # crosses midnight, e.g. 23:30-07:00
}

function Send-Telegram([string]$Text) {
  if (-not $env:TELEGRAM_BOT_TOKEN -or -not $env:TELEGRAM_CHAT_ID) { return $false }
  try {
    $body = @{ chat_id = $env:TELEGRAM_CHAT_ID; text = $Text } | ConvertTo-Json
    Invoke-RestMethod -Method Post -Uri "https://api.telegram.org/bot$($env:TELEGRAM_BOT_TOKEN)/sendMessage" `
      -ContentType 'application/json; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes($body)) | Out-Null
    return $true
  } catch { Write-Log 'alerts' "Telegram failed: $($_.Exception.Message)"; return $false }
}

# Alerts that waited through quiet hours go out as one message.
function Send-HeldAlerts {
  $f = Join-Path $Team 'state\alerts-held.txt'
  if (-not (Test-Path $f) -or (Test-QuietNow)) { return }
  $lines = @(Get-Content $f -Encoding UTF8 | Where-Object { $_.Trim() })
  if (-not $lines.Count) { Remove-Item $f -Force -ErrorAction SilentlyContinue; return }
  $text = "Webtricker AI, while you were in quiet hours:`n" + (($lines | Select-Object -Last 15) -join "`n")
  if ($lines.Count -gt 15) { $text += "`n(+$($lines.Count - 15) more in logs\alerts)" }
  if (Send-Telegram $text) { Remove-Item $f -Force -ErrorAction SilentlyContinue }
}

# One alert per problem: the same text is not sent again within 6 hours (no message per retry).
function Send-Alert([string]$Text, [ValidateSet('blocker','failed','restart','summary','progress')][string]$Kind = 'blocker', [string]$Next = '') {
  # A failure says what to do next (-Next), and also shows on Outcomora's Automation page (agent "alerts", red).
  if ($Next) { $Text = "$Text`nNext: $Next" }
  Write-Log 'alerts' "[$Kind] $Text"
  if ($Kind -in 'blocker', 'failed' -and (Use-Outcomora)) {
    try { Invoke-Outcomora 'Post' '/api/agent/runs' @{ agent = 'alerts'; ok = $false; summary = (Get-Short1 ($Text -replace "`n", ' | ') 480) } | Out-Null } catch { Write-Log 'alerts' "Outcomora alert not sent: $($_.Exception.Message)" }
  }
  $h = Get-HoursConfig
  if (-not $h.alerts.$Kind) { return }
  if (-not $env:TELEGRAM_BOT_TOKEN -or -not $env:TELEGRAM_CHAT_ID) { return }
  if ($Kind -in 'blocker', 'failed') { try {
    $sentFile = Join-Path $Team 'state\alerts-sent.json'
    $sent = @{}
    if (Test-Path $sentFile) { try { $o = Get-Content $sentFile -Raw -Encoding UTF8 | ConvertFrom-Json; foreach ($p in $o.PSObject.Properties) { $sent[$p.Name] = $p.Value } } catch {} }
    $key = ([BitConverter]::ToString((New-Object Security.Cryptography.SHA1Managed).ComputeHash([Text.Encoding]::UTF8.GetBytes(($Text -replace '\d', '#'))))) -replace '-', ''
    if ($sent[$key] -and ([datetime]$sent[$key]) -gt (Get-Date).AddHours(-6)) { Write-Log 'alerts' 'same alert sent in the last 6 hours, not sent again'; return }
    $sent[$key] = (Get-Date).ToString('s')
    $keep = @{}; foreach ($k in $sent.Keys) { if (([datetime]$sent[$k]) -gt (Get-Date).AddDays(-2)) { $keep[$k] = $sent[$k] } }
    New-Item -ItemType Directory -Force (Split-Path $sentFile) | Out-Null
    [IO.File]::WriteAllText($sentFile, ($keep | ConvertTo-Json), (New-Object System.Text.UTF8Encoding $false))
  } catch { Write-Log 'alerts' "alert de-duplication skipped: $_" } }
  if (Test-QuietNow) {
    Add-Content -Path (Join-Path $Team 'state\alerts-held.txt') -Value "$(Get-Date -Format 'HH:mm') $Text" -Encoding UTF8
    return
  }
  Send-HeldAlerts
  [void](Send-Telegram $Text)
}

# ---------- Pause all, audit log, job state and locks ----------
# Pause all = a line with * in config\paused.txt. Nothing new starts until he presses Resume in the app.
function Test-PausedAll {
  $f = Join-Path $Team 'config\paused.txt'
  if (-not (Test-Path $f)) { return $false }
  return [bool](@(Get-Content $f | ForEach-Object { $_.Trim() }) -contains '*')
}

# logs\audit.csv: one row per step (run start/end, draft made, flag, push, Zoho draft, send). Never keys or bodies.
function Write-Audit([string]$Action, [string]$Agent = '', [string]$Engine = '', [string]$TargetId = '', [string]$File = '', [string]$Note = '') {
  try {
    $f = Join-Path $Team 'logs\audit.csv'
    New-Item -ItemType Directory -Force (Split-Path $f) | Out-Null
    $clean = { param($v) $x = ("$v" -replace '[\r\n\t]+', ' ').Trim(); if ($x.Length -gt 200) { $x = $x.Substring(0, 200) + '...' }; '"' + ($x -replace '"', '""') + '"' }
    # Anything in the note that looks like a key or token (32+ letters and digits in a row, with a digit) is masked.
    $Note = [regex]::Replace("$Note", '[A-Za-z0-9_]{32,}', { param($m) if ($m.Value -match '\d') { '***' } else { $m.Value } })
    $row = @((Get-Date -Format 's'), "$env:WT_JOB_ID", $Agent, $Engine, $TargetId, $Action, $File, $Note) | ForEach-Object { & $clean $_ }
    if (-not (Test-Path $f)) { Add-Content -Path $f -Value '"Time","Job","Agent","Engine","Target","Action","File","Note"' -Encoding UTF8 }
    Add-Content -Path $f -Value ($row -join ',') -Encoding UTF8
  } catch { Write-Log 'runner' "audit row not written: $_" }
}

# state\jobs\<id>.json: what runs now, so Pause all can stop it and a restart can find what was cut off.
function Save-JobState([string]$Id, [hashtable]$Data) {
  if ($Id -notmatch '^[A-Za-z0-9-]{6,40}$') { return }
  try {
    $dir = Join-Path $Team 'state\jobs'; New-Item -ItemType Directory -Force $dir | Out-Null
    $f = Join-Path $dir "$Id.json"
    $cur = @{}
    if (Test-Path $f) { try { $o = Get-Content $f -Raw -Encoding UTF8 | ConvertFrom-Json; foreach ($p in $o.PSObject.Properties) { $cur[$p.Name] = $p.Value } } catch {} }
    foreach ($k in $Data.Keys) { $cur[$k] = $Data[$k] }
    $cur['updated'] = (Get-Date).ToString('s')
    $tmp = "$f.tmp"
    [IO.File]::WriteAllText($tmp, ($cur | ConvertTo-Json -Depth 4), (New-Object System.Text.UTF8Encoding $false))
    Move-Item -Force $tmp $f
  } catch { Write-Log 'runner' "job state not saved: $_" }
}

# A lock file held open while a job works on one target (or while a Claude run is going). Windows frees it
# if the process dies, so a crash never leaves a stuck lock. Waits up to $WaitMinutes, then gives up ($null).
function Enter-Lock([string]$Name, [int]$WaitMinutes = 30) {
  if ($Name -notmatch '^[a-z0-9-]{1,60}$') { return $null }
  $dir = Join-Path $Team 'state\locks'; New-Item -ItemType Directory -Force $dir | Out-Null
  $path = Join-Path $dir "$Name.lock"
  $ownerPath = Join-Path $dir "$Name.owner.json"
  # A run you start in the app waits 5 minutes at most, so one busy site never holds the app's queue for half an
  # hour at "Starting" (night test, 2 Jan 2027). Scheduled runs keep the longer wait.
  if ("$env:WT_FROM_APP" -eq '1' -and $WaitMinutes -gt 5) { $WaitMinutes = 5 }
  $until = (Get-Date).AddMinutes($WaitMinutes); $said = $false
  while ($true) {
    try {
      $fs = [IO.File]::Open($path, 'OpenOrCreate', 'ReadWrite', 'None')
      $b = [Text.Encoding]::ASCII.GetBytes("$PID $(Get-Date -Format s)"); $fs.SetLength(0); $fs.Write($b, 0, $b.Length); $fs.Flush()
      $who = [ordered]@{ pid = $PID; job = "$env:WT_JOB_ID"; agent = "$(Get-Variable -Name Agent -ValueOnly -ErrorAction SilentlyContinue)"; started = (Get-Date).ToString('s'); from_app = ("$env:WT_FROM_APP" -eq '1') }
      try { [IO.File]::WriteAllText($ownerPath, ($who | ConvertTo-Json -Compress), (New-Object System.Text.UTF8Encoding $false)) } catch {}
      return $fs
    } catch {
      if ((Get-Date) -gt $until) { return $null }
      if (-not $said) {
        $by = 'another job'
        try {
          $o = Get-Content $ownerPath -Raw -Encoding UTF8 | ConvertFrom-Json
          $by = "$(if ($o.agent) { $o.agent } else { 'a job' }) (PID $($o.pid), since $("$($o.started)".Substring(11, 5))$(if (-not $o.from_app) { ', started outside this window: a scheduled run or a restart retry' }))"
        } catch {}
        if ($Name -like 'target-*') { [Console]::Out.WriteLine("PHASE: waiting for $($Name.Substring(7))") }
        [Console]::Out.WriteLine("WAIT: $by is using $Name. This run waits up to $WaitMinutes min, then stops. To stop the other one, press Pause all (top right), then Resume all.")
        $said = $true
      }
      Start-Sleep -Seconds 5
    }
  }
}
function Exit-Lock($Fs) { if ($Fs) { try { $Fs.Close() } catch {} } }

function Use-Outcomora { return ([bool]$env:OUTCOMORA_URL -and [bool]$env:AGENT_TOKEN) }

function Invoke-Outcomora([string]$Method, [string]$Path, $Body = $null) {
  $h = @{ Authorization = "Bearer $($env:AGENT_TOKEN)" }
  $uri = $env:OUTCOMORA_URL.TrimEnd('/') + $Path
  if ($null -eq $Body) { return Invoke-RestMethod -Method $Method -Uri $uri -Headers $h }
  $json = $Body | ConvertTo-Json -Depth 8
  return Invoke-RestMethod -Method $Method -Uri $uri -Headers $h -ContentType 'application/json; charset=utf-8' `
    -Body ([Text.Encoding]::UTF8.GetBytes($json))
}

function Get-ZohoToken([string]$RefreshToken = '') {
  $dc = if ($env:ZOHO_DC) { $env:ZOHO_DC } else { 'com' }
  $rt = if ($RefreshToken) { $RefreshToken } else { $env:ZOHO_REFRESH_TOKEN }
  $r = Invoke-RestMethod -Method Post -Uri "https://accounts.zoho.$dc/oauth/v2/token" -Body @{
    refresh_token = $rt; client_id = $env:ZOHO_CLIENT_ID
    client_secret = $env:ZOHO_CLIENT_SECRET; grant_type = 'refresh_token' }
  if (-not $r.access_token) { throw "Zoho token refresh failed: $(("$($r | ConvertTo-Json -Compress)") -replace [regex]::Escape($rt), '***')" }
  return $r.access_token
}

# The mailboxes the mail check reads (night test J18, 1 Jan 2027): the primary one (ZOHO_ACCOUNT_ID with
# ZOHO_REFRESH_TOKEN, mosharaf@webtricker.com) and a second one, ZOHO_ADDRESS_2 (hello@webtricker.com if unset). The
# second is found in this order:
#   1. its own key: ZOHO_REFRESH_TOKEN_2, made once while signed in to Zoho as that address (same client id and
#      secret); its account is ZOHO_ACCOUNT_ID_2, or the one /accounts lists for that address
#   2. an account the primary key can already read with that address (a shared or delegated mailbox)
#   3. an alias of the primary account (the same mailbox): its mail is told apart by the address it went to or from
# Each entry: address, account_id, headers (the Zoho header), how (primary | own key | shared | alias), also (the
# alias address read in the same mailbox, or ''), note (why the second one could not be read, on the last entry).
function Get-ZohoMailboxes {
  if (-not $env:ZOHO_REFRESH_TOKEN -or -not $env:ZOHO_ACCOUNT_ID) { return @() }
  $base = Get-ZohoBase
  $h1 = @{ Authorization = "Zoho-oauthtoken $(Get-ZohoToken)" }
  $accs = @(); try { $accs = @((Invoke-RestMethod -Uri "$base/accounts" -Headers $h1 -TimeoutSec 60).data) } catch { $accs = @() }
  $prim = $accs | Where-Object { "$($_.accountId)" -eq "$env:ZOHO_ACCOUNT_ID" } | Select-Object -First 1
  $primAddr = "$env:ZOHO_FROM_ADDRESS".Trim().ToLower()
  if (-not $primAddr -and $prim) { $primAddr = "$($prim.primaryEmailAddress)".Trim().ToLower() }
  $addr2 = if ("$env:ZOHO_ADDRESS_2".Trim()) { "$env:ZOHO_ADDRESS_2".Trim().ToLower() } else { 'hello@webtricker.com' }
  $list = New-Object System.Collections.Generic.List[object]
  $one = [pscustomobject]@{ address = $primAddr; account_id = "$env:ZOHO_ACCOUNT_ID"; headers = $h1; how = 'primary'; also = ''; note = '' }
  $list.Add($one)
  if (-not $addr2 -or $addr2 -eq 'none' -or $addr2 -eq $primAddr) { return $list.ToArray() }
  $hasAddr = { param($a) (($a | ConvertTo-Json -Depth 6 -Compress) -match [regex]::Escape($addr2)) }
  if ($env:ZOHO_REFRESH_TOKEN_2) {
    try {
      $h2 = @{ Authorization = "Zoho-oauthtoken $(Get-ZohoToken $env:ZOHO_REFRESH_TOKEN_2)" }
      $a2 = @((Invoke-RestMethod -Uri "$base/accounts" -Headers $h2 -TimeoutSec 60).data)
      $pick = if ($env:ZOHO_ACCOUNT_ID_2) { $a2 | Where-Object { "$($_.accountId)" -eq "$env:ZOHO_ACCOUNT_ID_2" } | Select-Object -First 1 } else { $a2 | Where-Object { & $hasAddr $_ } | Select-Object -First 1 }
      if (-not $pick) { $pick = $a2 | Select-Object -First 1 }
      if ($pick) { $list.Add([pscustomobject]@{ address = $addr2; account_id = "$($pick.accountId)"; headers = $h2; how = 'own key'; also = ''; note = '' }); return $list.ToArray() }
      $one.note = "ZOHO_REFRESH_TOKEN_2 works but lists no mail account"
    } catch { $one.note = "ZOHO_REFRESH_TOKEN_2 did not work: $((Get-Short1 "$($_.Exception.Message)" 120))" }
  }
  $shared = $accs | Where-Object { "$($_.accountId)" -ne "$env:ZOHO_ACCOUNT_ID" -and (& $hasAddr $_) } | Select-Object -First 1
  if ($shared) { $list.Add([pscustomobject]@{ address = $addr2; account_id = "$($shared.accountId)"; headers = $h1; how = 'shared'; also = ''; note = '' }); return $list.ToArray() }
  if ($prim -and (& $hasAddr $prim)) { $one.also = $addr2; $one.how = 'primary (with its alias)'; return $list.ToArray() }
  if (-not $one.note) { $one.note = "$addr2 is not readable with this key: make ZOHO_REFRESH_TOKEN_2 while signed in to Zoho as $addr2 (README, two mailboxes)" }
  return $list.ToArray()
}

# Which of our mailboxes a message belongs to: the alias when it went to or from that address, else the box itself.
function Get-MailboxLabel($Box, $Msg) {
  if ($Box.also -and ("$($Msg.toAddress) $($Msg.fromAddress) $($Msg.ccAddress)" -match [regex]::Escape($Box.also))) { return $Box.also }
  return $Box.address
}

# Your CVs: JOB_CV_DIR in config\.env is the folder that holds your base CVs (outside this repo, like D:\cv).
# Tailored CVs, one per job application, are written to <JOB_CV_DIR>\generated. JOB_CV_FILE is your default base CV
# (a file name in JOB_CV_DIR, or a full path), sent when a job application has no tailored CV.
function Get-CvDir {
  $d = "$($env:JOB_CV_DIR)".Trim().Trim('"')
  if ($d -and (Test-Path -LiteralPath $d -PathType Container)) { return (Get-Item -LiteralPath $d).FullName }
  return $null
}
function Test-CvFile($f) {
  return ($f -and @('.pdf', '.doc', '.docx') -contains $f.Extension.ToLower() -and $f.Length -gt 0 -and $f.Length -le 10MB)
}
function Get-JobCv {
  $p = "$($env:JOB_CV_FILE)".Trim().Trim('"')
  if (-not $p) { return $null }
  if (-not [IO.Path]::IsPathRooted($p)) { $dir = Get-CvDir; $p = if ($dir) { Join-Path $dir $p } else { Join-Path $Team $p } }
  if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { return $null }
  $f = Get-Item -LiteralPath $p
  if (-not (Test-CvFile $f)) { return $null }
  return $f
}
# The CV that goes with one job application: its tailored CV (only if the PDF is still the one built for this draft,
# so what you reviewed is what is sent), else your default base CV. Returns @{ file; tailored } or $null.
function Get-DraftCv($D) {
  $name = "$($D.cv_pdf)"
  if ($name) {
    $dir = Get-CvDir
    if (-not $dir -or $name -notmatch '^[A-Za-z0-9._-]{1,160}\.pdf$') { throw 'The tailored CV is not where the app keeps it (JOB_CV_DIR\generated).' }
    $p = Join-Path $dir "generated\$name"
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { throw "The tailored CV $name is missing from $dir\generated." }
    $f = Get-Item -LiteralPath $p
    $sha = (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLower()
    if ($sha -ne "$($D.cv_sha256)".ToLower()) { throw "The tailored CV $name changed after it was made for this draft. Not attached." }
    if (-not (Test-CvFile $f)) { throw "The tailored CV $name is empty or over 10 MB." }
    return @{ file = $f; tailored = $true }
  }
  $b = Get-JobCv
  if ($b) { return @{ file = $b; tailored = $false } }
  return $null
}

# Uploads one file to Zoho Mail and returns what a message needs to carry it (storeName, attachmentPath, attachmentName).
# The name the employer sees is JOB_CV_ATTACH_NAME (like Mosharaf-Hossain-CV.pdf) for a CV, else the file's own name.
function Add-ZohoAttachment($File, [hashtable]$Headers, [switch]$AsCv) {
  $shown = $File.Name
  if ($AsCv -and "$($env:JOB_CV_ATTACH_NAME)" -match '^[A-Za-z0-9._ ()-]{1,80}$') { $shown = [IO.Path]::GetFileNameWithoutExtension($env:JOB_CV_ATTACH_NAME) + $File.Extension.ToLower() }
  $u = "$(Get-ZohoBase)/accounts/$($env:ZOHO_ACCOUNT_ID)/messages/attachments?fileName=$([uri]::EscapeDataString($shown))"
  $r = Invoke-RestMethod -Method Post -Uri $u -Headers $Headers -ContentType 'application/octet-stream' -InFile $File.FullName -TimeoutSec 120
  $d = @($r.data)[0]
  if (-not $d -or -not $d.storeName -or -not $d.attachmentPath) { throw "Zoho did not take the attachment $($File.Name)." }
  return [ordered]@{ storeName = "$($d.storeName)"; attachmentPath = "$($d.attachmentPath)"; attachmentName = "$(if ($d.attachmentName) { $d.attachmentName } else { $shown })" }
}

function Get-ZohoBase { $dc = if ($env:ZOHO_DC) { $env:ZOHO_DC } else { 'com' }; return "https://mail.zoho.$dc/api" }

function Test-Suppressed([string]$Address) {
  $f = Join-Path $Team 'state\suppression.csv'
  if (-not (Test-Path $f) -or -not $Address) { return $false }
  $a = $Address.Trim().ToLower(); $domain = ($a -split '@')[-1]
  foreach ($row in Import-Csv $f) {
    $x = "$($row.address)".Trim().ToLower()
    if ($x -and ($x -eq $a -or $x -eq $domain -or $x -eq "@$domain")) { return $true }
  }
  return $false
}

function Get-PausedAgents {
  $p = @()
  $f = Join-Path $Team 'config\paused.txt'
  if (Test-Path $f) { $p += Get-Content $f | Where-Object { $_.Trim() } | ForEach-Object { $_.Trim() } }
  if (Use-Outcomora) {
    try { $c = Invoke-Outcomora 'Get' '/api/agent/controls'; if ($c.paused) { $p += $c.paused } }
    catch { Write-Log 'runner' "Could not read Outcomora controls: $_" }
  }
  return $p
}

# Which AI engine runs agents: config\engines.json (git-ignored, written by the desktop app).
# Default: Claude Code first, Gemini CLI if a Claude run fails (usage limit or error).
function Get-EngineConfig {
  # idle_seconds: a run that prints nothing this long counts as stuck (then the other engine takes over).
  # max_minutes: a run longer than this is stopped.
  # approvals: 'app' = approve in the desktop app (outbox\approvals.csv); 'outcomora' = on Outcomora's Automation 90D tab.
  # gemini_auth: 'api_key' = Gemini CLI with GEMINI_API_KEY; 'google_login' = Antigravity CLI (agy) with your
  # Google AI Pro login (Gemini CLI no longer accepts personal Google logins).
  $c = [pscustomobject]@{ primary = 'claude'; fallback = $true; idle_seconds = 120; max_minutes = 20; approvals = 'app'; gemini_auth = 'api_key' }
  $f = Join-Path $Team 'config\engines.json'
  if (Test-Path $f) {
    try {
      $j = Get-Content $f -Raw -Encoding UTF8 | ConvertFrom-Json
      if ($j.primary -in 'claude', 'gemini') { $c.primary = $j.primary }
      if ($null -ne $j.fallback) { $c.fallback = [bool]$j.fallback }
      if ([int]$j.idle_seconds -ge 30) { $c.idle_seconds = [int]$j.idle_seconds }
      if ([int]$j.max_minutes -ge 2) { $c.max_minutes = [int]$j.max_minutes }
      if ($j.approvals -in 'app', 'outcomora') { $c.approvals = $j.approvals }
      if ($j.gemini_auth -in 'api_key', 'google_login') { $c.gemini_auth = $j.gemini_auth }
    } catch { Write-Log 'runner' "engines.json unreadable, using Claude first with Gemini fallback: $_" }
  }
  return $c
}

# Drafts go to Outcomora's approval queue only when Outcomora is set up AND you chose to approve there.
# An email the app may put in Zoho Drafts or send after your Approve: the email kinds, and a job application whose job
# asks for applications by email (one address in To, no region_check / injected? / invalid / cv_check flag). Other job
# applications stay drafts for you to submit on the job's site (accounts, terms and declarations are yours).
function Test-MailDraft([string]$Kind, [string]$To, $Flags) {
  $to = "$To".Trim()
  if (@('email', 'follow_up', 'invoice_reminder') -contains $Kind) { return [bool]$to }
  if ($Kind -ne 'job_application' -or $to -notmatch '^[^@\s,;]+@[^@\s,;]+\.[^@\s,;]+$') { return $false }
  $f = @($Flags) | ForEach-Object { "$_" -split ';' } | Where-Object { $_ }
  return -not (@($f | Where-Object { @('region_check', 'injected?', 'invalid', 'cv_check') -contains $_ }).Count)
}

function Use-OutcomoraApprovals { return ((Use-Outcomora) -and (Get-EngineConfig).approvals -eq 'outcomora') }

# Drafts must sit in outbox\drafts\<date>\. Moves any .json an agent left directly in outbox\drafts\ into
# today's folder, under a new name if that name is taken. Nothing is deleted.
function Move-StrayDrafts {
  $root = Join-Path $Team 'outbox\drafts'
  $dest = Join-Path $root $Today
  foreach ($f in Get-ChildItem $root -Filter *.json -File -ErrorAction SilentlyContinue) {
    New-Item -ItemType Directory -Force $dest | Out-Null
    $name = $f.Name; $i = 2
    while (Test-Path (Join-Path $dest $name)) { $name = "$($f.BaseName)-$i.json"; $i++ }
    Move-Item $f.FullName (Join-Path $dest $name)
    Write-Log 'runner' "Moved stray draft $($f.Name) to drafts\$Today\$name"
  }
}

# AI team Claude runs use their own Claude Code config folder, so the env block in your personal
# ~\.claude\settings.json (gateway URL, token, model) never applies to them. Log in there once with
# ai-team\scripts\claude-login.ps1. Credentials stay in this folder on your PC, outside the repo.
function Get-TeamClaudeHome {
  $base = if ($env:LOCALAPPDATA) { $env:LOCALAPPDATA } else { $HOME }
  $dir = Join-Path $base 'WebtrickerAI\claude'
  New-Item -ItemType Directory -Force $dir | Out-Null
  $s = Join-Path $dir 'settings.json'
  if (-not (Test-Path $s)) { Set-Content -Path $s -Value '{}' -Encoding ASCII }
  return $dir
}

# Environment names that send Claude Code somewhere other than Anthropic with your claude.ai login.
$ClaudeRouteVars = @('ANTHROPIC_BASE_URL', 'ANTHROPIC_AUTH_TOKEN', 'ANTHROPIC_API_KEY', 'ANTHROPIC_MODEL',
  'ANTHROPIC_DEFAULT_OPUS_MODEL', 'ANTHROPIC_DEFAULT_SONNET_MODEL', 'ANTHROPIC_DEFAULT_HAIKU_MODEL',
  'ANTHROPIC_SMALL_FAST_MODEL', 'ANTHROPIC_CUSTOM_HEADERS', 'CLAUDE_CODE_USE_BEDROCK', 'CLAUDE_CODE_USE_VERTEX',
  'CLAUDE_CODE_ENABLE_GATEWAY_MODEL_DISCOVERY', 'CLAUDE_CODE_OAUTH_TOKEN', 'CLAUDE_CONFIG_DIR')

# Names (never values) of route settings that the repo's own Claude settings files would still apply.
function Get-RepoClaudeRouteSettings {
  $found = @()
  foreach ($f in @('.claude\settings.json', '.claude\settings.local.json')) {
    $p = Join-Path ([string]$Root) $f
    try { if (-not (Test-Path -LiteralPath $p)) { continue } } catch { $found += "$f (path check failed: $($_.Exception.Message))"; continue }
    try { $j = Get-Content $p -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $found += "$f (unreadable)"; continue }
    if ($j.env) { foreach ($n in $j.env.PSObject.Properties.Name) { if ($ClaudeRouteVars -contains $n) { $found += "$f -> $n" } } }
    if ($j.apiKeyHelper) { $found += "$f -> apiKeyHelper" }
  }
  return $found
}

# Names (never values) of route settings in the AI team's own Claude settings file. claude-team-setup.ps1
# writes only permissions there, so anything found here means someone added it by hand: no Claude run then.
function Get-TeamClaudeRouteSettings {
  $found = @()
  $p = Join-Path (Get-TeamClaudeHome) 'settings.json'
  if (-not (Test-Path $p)) { return $found }
  try { $j = Get-Content $p -Raw -Encoding UTF8 | ConvertFrom-Json } catch { return @('team settings.json (unreadable)') }
  if ($j.env) { foreach ($n in $j.env.PSObject.Properties.Name) { if ($ClaudeRouteVars -contains $n) { $found += "team settings.json -> $n" } } }
  if ($j.apiKeyHelper) { $found += 'team settings.json -> apiKeyHelper' }
  return $found
}

# What claude-team-setup.ps1 shared with AI team Claude runs: an MCP config file and plugin folders.
function Get-TeamClaudeExtras {
  $h = Get-TeamClaudeHome
  $x = @{ mcp = $null; plugins = @() }
  $m = Join-Path $h 'webtricker-mcp.json'
  if (Test-Path $m) { $x.mcp = $m }
  $p = Join-Path $h 'webtricker-plugins.txt'
  if (Test-Path $p) {
    $x.plugins = @(Get-Content $p -Encoding UTF8 | ForEach-Object { $_.Trim() } |
      Where-Object { $d = $_; $d -and $(try { Test-Path -LiteralPath $d } catch { $false }) })
  }
  return $x
}

# ---- Shared team memory (all engines) ----
# ai-team\state\memory\team-notes.md: one dated line per run (DONE line + drafts made) and per NOTE: line an
# agent writes. Each run gets only the recent lines that fit it, so it does not redo work or repeat itself.

function Get-AgentContextConfig {
  $c = [pscustomobject]@{ budget_chars = 60000; inbox_days = 3; notes_days = 14; notes_max_lines = 40; notes_max_chars = 4000; agents = $null }
  $f = Join-Path $Team 'config\agent-context.json'
  if (Test-Path $f) {
    try {
      $j = Get-Content $f -Raw -Encoding UTF8 | ConvertFrom-Json
      foreach ($k in 'budget_chars', 'inbox_days', 'notes_days', 'notes_max_lines', 'notes_max_chars') { if ([int]$j.$k -gt 0) { $c.$k = [int]$j.$k } }
      $c.agents = $j.agents
    } catch { Write-Log 'runner' "agent-context.json unreadable, using defaults: $_" }
  }
  return $c
}

function Get-TeamNotesPath { return (Join-Path $Team 'state\memory\team-notes.md') }

# Email addresses and domains named in a text (used to find notes about the same person or company).
function Get-Addresses([string]$Text) {
  $set = New-Object System.Collections.Generic.HashSet[string]
  foreach ($m in [regex]::Matches("$Text", '[A-Za-z0-9._%+-]+@([A-Za-z0-9.-]+\.[A-Za-z]{2,})')) {
    [void]$set.Add($m.Value.ToLower()); [void]$set.Add($m.Groups[1].Value.ToLower())
  }
  return @($set)
}

function Get-TeamMemoryDigest([string]$ForAgent, [string]$ForTask) {
  $f = Get-TeamNotesPath
  if (-not (Test-Path $f)) { return '' }
  $cfg = Get-AgentContextConfig
  $since = (Get-Date).AddDays(-$cfg.notes_days).ToString('yyyy-MM-dd')
  $want = Get-Addresses $ForTask
  $keep = New-Object System.Collections.Generic.List[string]
  $idx = @{}
  foreach ($ln in Get-Content $f -Encoding UTF8) {
    if ($ln -notmatch '^- (\d{4}-\d{2}-\d{2}) \S+ (\S+)') { continue }
    if ($Matches[1] -lt $since) { continue }
    $who = $Matches[2]
    $fits = ($ForAgent -eq 'lead-engineer') -or ($who -eq $ForAgent) -or ($who -eq 'mosharaf') -or ($ln -match ' NOTE: ')
    if (-not $fits -and $want.Count) { foreach ($a in $want) { if ($ln.ToLower().Contains($a)) { $fits = $true; break } } }
    if (-not $fits) { continue }
    $key = ($ln -replace '^- \S+ \S+ ', '')   # same text on another day/time = one line
    if ($idx.ContainsKey($key)) { $keep[$idx[$key]] = $ln } else { $idx[$key] = $keep.Count; $keep.Add($ln) }
  }
  # Newest lines win when the list is too long.
  $out = New-Object System.Collections.Generic.List[string]; $chars = 0
  for ($i = $keep.Count - 1; $i -ge 0 -and $out.Count -lt $cfg.notes_max_lines; $i--) {
    if ($chars + $keep[$i].Length -gt $cfg.notes_max_chars) { break }
    $out.Insert(0, $keep[$i]); $chars += $keep[$i].Length
  }
  if (-not $out.Count) { return '' }
  return "TEAM MEMORY (last $($cfg.notes_days) days, from ai-team\state\memory\team-notes.md). Do not redo an item listed here as drafted unless the task asks for it; follow every NOTE.`n" + ($out -join "`n")
}

function Get-Short1([string]$Text, [int]$Max) {
  $t = ("$Text" -replace '\s+', ' ').Trim()
  if ($t.Length -gt $Max) { return $t.Substring(0, $Max) + '...' }
  return $t
}

# After a run: one line with the DONE line and the drafts made, plus one line per NOTE: the agent wrote (max 3).
function Add-TeamNotes([string]$ForAgent, [string]$Engine, [string]$Text, [string[]]$NewDrafts) {
  $f = Get-TeamNotesPath
  New-Item -ItemType Directory -Force (Split-Path $f) | Out-Null
  if (-not (Test-Path $f)) { Set-Content -Path $f -Value '# AI team notes (run-agent.ps1 writes this file; newest at the bottom)' -Encoding UTF8 }
  $stamp = Get-Date -Format 'yyyy-MM-dd HH:mm'
  $done = ''
  $m = [regex]::Matches("$Text", '(?m)^\W*DONE:\s*(.+)$')
  if ($m.Count) { $done = Get-Short1 $m[$m.Count - 1].Groups[1].Value 200 }
  $items = @()
  foreach ($p in @($NewDrafts | Select-Object -First 6)) {
    try {
      $d = Get-Content $p -Raw -Encoding UTF8 | ConvertFrom-Json
      $to = if ($d.to) { " to $($d.to)" } elseif ($d.to_name) { " to $($d.to_name)" } else { '' }
      $sub = if ($d.subject) { " `"$(Get-Short1 $d.subject 50)`"" } else { '' }
      $items += "$($d.kind)$to$sub"
    } catch {}
  }
  if (@($NewDrafts).Count -gt 6) { $items += "+$(@($NewDrafts).Count - 6) more" }
  $line = "- $stamp $ForAgent [$Engine]: DONE: $(if ($done) { $done } else { '(no DONE line)' })"
  if ($items.Count) { $line += " | drafts: $($items -join '; ')" }
  $lines = @($line -replace '[\r\n]+', ' ')
  $n = 0
  foreach ($nm in [regex]::Matches("$Text", '(?m)^\W*NOTE:\s*(.+)$')) {
    if ($n -ge 3) { break }
    $lines += "- $stamp $ForAgent NOTE: $(Get-Short1 $nm.Groups[1].Value 220)"; $n++
  }
  Add-Content -Path $f -Value $lines -Encoding UTF8
  # Keep the file small: past 1500 lines, move the oldest to team-notes-archive.md (nothing is deleted).
  $all = @(Get-Content $f -Encoding UTF8)
  if ($all.Count -gt 1500) {
    $head = @($all | Where-Object { $_ -match '^#' })
    $body = @($all | Where-Object { $_ -notmatch '^#' })
    $cut = $body.Count - 1000
    Add-Content -Path (Join-Path (Split-Path $f) 'team-notes-archive.md') -Value $body[0..($cut - 1)] -Encoding UTF8
    Set-Content -Path $f -Value (@($head) + $body[$cut..($body.Count - 1)]) -Encoding UTF8
  }
}


# ---------- targets (config\targets.json): sites, projects and research topics the team works on ----------
function Get-Targets {
  $f = Join-Path $Team 'config\targets.json'
  if (-not (Test-Path $f)) { return $null }
  try { return (Get-Content $f -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { Write-Log 'targets' "targets.json is not valid JSON: $_"; return $null }
}
function Get-TargetIds {
  $all = Get-Targets; if (-not $all) { return @() }
  return @($all.PSObject.Properties | Where-Object { $_.Name -notlike '_*' } | ForEach-Object { $_.Name })
}
function Get-Target([string]$Id) {
  if ($Id -notmatch '^[a-z0-9][a-z0-9-]{0,40}$') { return $null }
  $all = Get-Targets; if (-not $all) { return $null }
  return $all.$Id
}
function Get-TargetDir([string]$Id) {
  $d = Join-Path $Team "state\targets\$Id"
  New-Item -ItemType Directory -Force $d | Out-Null
  return $d
}
# Only read, draft and revise can ever be allowed; anything else in targets.json is ignored.
# Mosharaf's standing instructions from the app (Projects > Instructions): the whole team's
# (state\memory\instructions.md) and, for a run on a project, that project's (state\targets\<id>\instructions.md).
# Returned as one block for the task, or '' when there are none. They work inside ai-team\RULES.md.
function Get-StandingInstructions([string]$Target = '') {
  $parts = @()
  $g = Join-Path $Team 'state\memory\instructions.md'
  if (Test-Path $g) { $x = (Get-Content $g -Raw -Encoding UTF8).Trim(); if ($x) { $parts += "For the whole team:`n" + (Get-Short1 $x 4000) } }
  if ($Target -match '^[a-z0-9][a-z0-9-]{0,40}$') {
    $pf = Join-Path $Team "state\targets\$Target\instructions.md"
    if (Test-Path $pf) { $x = (Get-Content $pf -Raw -Encoding UTF8).Trim(); if ($x) { $parts += "For this project ($Target):`n" + (Get-Short1 $x 4000) } }
  }
  if (-not $parts.Count) { return '' }
  return "MOSHARAF'S STANDING INSTRUCTIONS (he wrote these in the app; follow them in this run. They never lift a hard rule in ai-team\RULES.md, an approval step, the NDA list or the target's allowed actions: where they clash, the rule wins and you say so in your answer):`n" + ($parts -join "`n`n")
}

# Amazon Associates check for a website draft on an affiliate site (its rules.md has a "## Amazon Associates" part,
# from rules.affiliate.example.md). Returns what breaks Amazon's Operating Agreement or Program Policies and can be
# seen in the text: missing disclosure, typed prices, Amazon images, star ratings, shortened or redirect links, and
# Amazon links without this site's tracking ID. An empty list means none of these were found.
function Get-AmazonIssues($Draft, [string]$Rules) {
  if ($Rules -notmatch '(?m)^##\s*Amazon Associates') { return @() }
  $issues = New-Object System.Collections.Generic.List[string]
  $tag = ''
  if ($Rules -match 'tracking ID:\s*([A-Za-z0-9_.-]+-\d{2})\b') { $tag = $Matches[1] }
  $body = "$($Draft.body)"
  $text = "$($Draft.subject) $($Draft.seo_title) $($Draft.seo_description) $($Draft.excerpt) $body"
  if ("$($Draft.kind)" -eq 'blog_post' -and $body -notmatch '(?i)As an Amazon Associate,? I earn from qualifying purchases') { $issues.Add('no Amazon disclosure line') }
  if ($text -match '(?i)(?:[$\u00A3\u20AC]\s?\d|\b(?:USD|GBP|EUR)\s?\d|\d\s?(?:USD|dollars)\b)') { $issues.Add('a typed price') }
  if ($text -match '(?i)\b(?:in stock|out of stock|only \d+ left|price drop|deal ends)\b') { $issues.Add('a stock or deal claim') }
  if ($text -match '(?i)(?:m\.media-amazon\.com|images-amazon\.com|ssl-images-amazon\.com)') { $issues.Add('an Amazon product image') }
  if ($text -match '(?i)(?:\u2605|\b\d(?:\.\d)?\s*(?:out of 5|/\s*5)\s*stars?\b|\b[\d,]+\s+(?:customer\s+)?(?:ratings|reviews) on amazon)') { $issues.Add('an Amazon star rating or review count') }
  if ($text -match '(?i)(?:AggregateRating|"@type"\s*:\s*"Review")') { $issues.Add('rating or review schema') }
  if ($text -match '(?i)(?:\bamzn\.to/|\ba\.co/|\bbit\.ly/|\btinyurl\.com/|\bt\.co/|\brebrand\.ly/)') { $issues.Add('a shortened link') }
  if ($text -match '(?i)href="[^"]*/(?:go|recommends|out)/[^"]*"') { $issues.Add('a redirect link') }
  $links = @([regex]::Matches($body, '(?i)https?://(?:www\.)?amazon\.[a-z.]{2,6}/[^\s"''<>]*') | ForEach-Object { $_.Value })
  if ($links.Count -and -not $tag) { $issues.Add('rules.md has no tracking ID to check the Amazon links against') }
  foreach ($u in $links) {
    if ($u -notmatch '[?&](?:amp;)?tag=([^&#"]+)') { $issues.Add('an Amazon link without a tracking ID'); continue }
    $got = $Matches[1]
    if ($tag -and $got -ne $tag) { $issues.Add("an Amazon link with another tracking ID ($got)") }
  }
  # Affiliate network links (Impact, CJ, Awin, ShareASale, AvantLink, Rakuten, or links with ref or aff parameters) only to the
  # program domains listed under "Other programs" in rules.md.
  $progDomains = @([regex]::Matches($Rules, '(?im)^-\s*Program:.*?\|\s*domain:\s*([a-z0-9.-]+\.[a-z]{2,})') | ForEach-Object { $_.Groups[1].Value.ToLower() })
  foreach ($m in [regex]::Matches($body, '(?i)href="(https?://([a-z0-9.-]+)[^"]*)"')) {
    $hostL = $m.Groups[2].Value.ToLower() -replace '^www\.', ''
    if ($hostL -match '(^|\.)amazon\.') { continue }
    $isAff = $hostL -match '(^|\.)(sjv\.io|pxf\.io|impact\.com|anrdoezrs\.net|jdoqocy\.com|dpbolvw\.net|tkqlhce\.com|kqzyfj\.com|awin1\.com|shareasale\.com|avantlink\.com|linksynergy\.com|go2cloud\.org)$' -or $m.Groups[1].Value -match '(?i)[?&](ref|aff|affiliate|affid|aff_id)='
    if ($isAff -and ($progDomains -notcontains $hostL)) { $issues.Add("an affiliate link to $hostL, which rules.md does not list under Other programs") }
  }
  return @($issues | Select-Object -Unique)
}
# ---------- draft gate (night test 31 Dec: J7, J8, J10, J12) ----------
# Runs on every new draft before the other checks (run-agent.ps1). Returns @{ skip = <why or ''>; changed = $bool }.
#  J7  [placeholders] in a message: price and sender ones are filled from config\pricing.json, a name from to_name;
#      any left mark the draft placeholder_check, and the app keeps Approve and send off until they are gone.
#  J8  an affiliate or ecommerce content draft must carry its site (target), category, niche and content_type
#      (money or informational); a draft missing any is not kept (moved to the day's skipped folder).
#  J10 the recipient of an email is checked before the draft is kept, with no mail sent: format, MX record,
#      throwaway domain, role address. Valid or Risky are saved as email_check; a Bad address is not kept.
#  J12 a backlink pitch to a site that asks for a fee is not kept: it is listed as "Paid, skipped".
$script:MxCache = @{}
$script:DisposableDomains = @('mailinator.com','guerrillamail.com','10minutemail.com','tempmail.com','temp-mail.org','yopmail.com','trashmail.com','getnada.com',
  'sharklasers.com','dispostable.com','maildrop.cc','throwawaymail.com','fakeinbox.com','mailnesia.com','mintemail.com','emailondeck.com','moakt.com',
  'tempail.com','mohmal.com','burnermail.io','spamgourmet.com','mytemp.email')
$script:RoleParts = @('info','admin','sales','support','contact','hello','office','team','noreply','no-reply','enquiries','inquiries','enquiry','marketing',
  'help','billing','accounts','webmaster','postmaster','hr','jobs','careers','press','media','mail')

function Test-RecipientAddress([string]$Address) {
  $a = "$Address".Trim().ToLower()
  if ($a -notmatch "^[a-z0-9+_'-]+(\.[a-z0-9+_'-]+)*@([a-z0-9-]+\.)+[a-z]{2,}$") { return @{ level = 'Bad'; note = "$Address is not a valid email address" } }
  $dom = $a.Split('@')[1]
  if ($script:DisposableDomains -contains $dom) { return @{ level = 'Bad'; note = "$dom is a throwaway mail domain" } }
  if (-not $script:MxCache.ContainsKey($dom)) {
    $res = @{ level = 'Valid'; note = '' }
    try {
      $mx = @(Resolve-DnsName -Name $dom -Type MX -DnsOnly -QuickTimeout -ErrorAction Stop | Where-Object { "$($_.Type)" -eq 'MX' -and "$($_.NameExchange)" -and "$($_.NameExchange)" -ne '.' })
      if (-not $mx.Count) { $res = @{ level = 'Bad'; note = "$dom has no MX record, so it can't take mail" } }
    } catch {
      if ("$($_.Exception.Message)" -match '(?i)does not exist|name error|9003') { $res = @{ level = 'Bad'; note = "$dom does not exist" } }
      else { $res = @{ level = 'Risky'; note = "could not look up the MX record of $dom ($((Get-Short1 "$($_.Exception.Message)" 80)))" } }
    }
    $script:MxCache[$dom] = $res
  }
  $r = $script:MxCache[$dom]
  if ($r.level -eq 'Valid' -and $script:RoleParts -contains $a.Split('@')[0]) { return @{ level = 'Risky'; note = "$a is a shared role address; a named person replies more often" } }
  return $r
}

# ---------- J29: nothing goes out with a placeholder, sample text or a price that isn't there ----------
# The same rules as lib.rs (placeholders, sample_text, price_missing), checked when a draft is made, on the card, and
# again right before every send or publish (Zoho, WordPress and agent-api sites, Facebook, LinkedIn via Outcomora,
# phone approvals). [square] holds a placeholder unless it is a link's text, a number or a WordPress shortcode
# (has = or starts with /). {curly} and {{curly}} count unless they look like code (: ; = quotes). (round) counts only
# when it reads like a placeholder: "(insert ...)", "(your price)", "(link)", "(TBD)" or ALL CAPS words like (YOUR NAME).
$script:RoundPh = '^(?:(?:insert|add|enter|put|fill in|replace with)\b.*|(?:(?:your|our|my|the|client''?s?|their|his|her)\s+)?(?:first name|last name|full name|name|company|company name|business name|price|pricing|rate|hourly rate|amount|budget|quote|estimate|cost|fee|link|url|website|portfolio|portfolio link|github link|calendar link|booking link|date|deadline|email|email address|phone|phone number|number|title|job title|role|city|country)|tbd|tba|todo|x{2,})$'
function Test-RoundPlaceholder([string]$Inner) {
  $i = $Inner.Trim()
  if ($i.Length -lt 2 -or $i -notmatch '\p{L}') { return $false }
  if ($i -match "(?i)$script:RoundPh") { return $true }
  # ALL CAPS with a space or underscore: (YOUR NAME), (CLIENT_NAME); a lone acronym like (USA) is not one.
  return ($i.Length -ge 5 -and $i -cmatch '^[A-Z][A-Z _]+[A-Z]$' -and $i -match '[ _]')
}
function Get-Placeholders([string]$Text) {
  $t = "$Text"
  $out = New-Object System.Collections.Generic.List[string]
  foreach ($m in [regex]::Matches($t, '\[([^\[\]\r\n]{2,40})\](?!\()')) {
    $in = $m.Groups[1].Value
    if ($in -match '\p{L}' -and $in -notmatch '=' -and $in.Trim() -notmatch '^/') { $v = $m.Value; if (-not $out.Contains($v)) { $out.Add($v) } }
  }
  foreach ($m in [regex]::Matches($t, '\{\{?([^{}\r\n]{2,40})\}\}?')) {
    $in = $m.Groups[1].Value
    if ($in -match '\p{L}' -and $in -notmatch '[:;="''(]') { $v = $m.Value; if (-not $out.Contains($v)) { $out.Add($v) } }
  }
  foreach ($m in [regex]::Matches($t, '\(([^()\r\n]{2,40})\)')) {
    if (Test-RoundPlaceholder $m.Groups[1].Value) { $v = $m.Value; if (-not $out.Contains($v)) { $out.Add($v) } }
  }
  return @($out.ToArray())
}
# Sample or example text left in: lorem ipsum, example.com, "Your Name", "XYZ Company", TBD, $XX.
function Get-SampleText([string]$Text) {
  $t = "$Text"; $hits = @()
  foreach ($p in @('(?i)\blorem ipsum\b', '(?i)\bdolor sit amet\b', '(?i)\b[\w.-]*@?example\.(com|org|net)\b', '\bYour (Name|Company|Company Name|Business)\b', '\bCompany Name\b', '\b(John|Jane) Doe\b',
      '\b(XYZ|ABC) (Company|Corp|Corporation|Inc|Ltd|Agency|LLC)\b', '\b(TBD|TBA|TODO)\b', '\$\s?X{1,4}(,X{3})?\b')) {
    $m = [regex]::Match($t, $p); if ($m.Success) { $hits += $m.Value }
  }
  return @($hits | Select-Object -Unique)
}
# A message that states a price ("our rate is", "the quote would be") but gives no amount.
function Test-PriceMissing([string]$Text) {
  $t = "$Text"
  if ($t -notmatch '(?i)\b(our|my|the|your|a|an)\s+(hourly\s+)?(rate|price|pricing|quote|estimate|cost|fee|budget)s?\s+(is|are|would be|will be|comes to|of|starts at|starting at)\b') { return $false }
  return ($t -notmatch '(?i)([$\u20AC\u00A3\u09F3]\s?\d|\b\d[\d,.]*\s?(usd|aud|cad|eur|gbp|bdt|tk|taka|dollars?|euros?|pounds?)\b)')
}
$script:NoBracketKinds = @('pull_request', 'video_script')
$script:PriceKinds = @('email', 'follow_up', 'proposal', 'chat_reply', 'whatsapp', 'invoice_reminder', 'linkedin_comment', 'job_application')
# Why this draft may not go out now ('' = it may). Every send and publish path calls it right before it sends.
function Test-OutputGate($D) {
  $kind = "$($D.kind)"
  if ($script:NoBracketKinds -contains $kind) { return '' }
  $txt = "$($D.subject)`n$($D.body)`n$($D.seo_title)`n$($D.seo_description)`n$($D.excerpt)"
  $why = @()
  $ph = @(Get-Placeholders $txt); if ($ph.Count) { $why += "fill $($ph -join ', ')" }
  $sm = @(Get-SampleText $txt); if ($sm.Count) { $why += "sample text left in: $($sm -join ', ')" }
  if (-not $ph.Count -and $script:PriceKinds -contains $kind -and (Test-PriceMissing "$($D.subject)`n$($D.body)")) { $why += 'it talks about a price but gives none' }
  return ($why -join '; ')
}

# ---------- J29: fill a forgotten placeholder from your own sources ----------
# Prices and estimates: config\pricing.json (your rule: $25 to $55-65 an hour, simple data work $15-25, never below
# $20) and the pricing or service pages of webtricker.com (read from its sitemap, once a day); links: your public
# GitHub (github.com/harunr, no forks, nothing on the private NDA list); website and company name from
# config\fill-sources.json. Every value filled this way is listed on the card with its source for you to check.
function Get-FillConfig {
  $c = [ordered]@{ website = 'https://www.webtricker.com'; company = 'Webtricker'; github_user = 'harunr'; pricing_urls = @(); exclude = @() }
  $f = Join-Path $Team 'config\fill-sources.json'
  if (Test-Path $f) { try { $j = Get-Content $f -Raw -Encoding UTF8 | ConvertFrom-Json; foreach ($k in @($c.Keys)) { if ($null -ne $j.$k -and "$($j.$k)" -ne '') { $c[$k] = $j.$k } } } catch {} }
  return $c
}
function Get-FillSources {
  $cache = Join-Path $Team 'state\memory\fill-sources.json'
  if (Test-Path $cache) {
    try { $o = Get-Content $cache -Raw -Encoding UTF8 | ConvertFrom-Json; if ($o.read_at -and ([datetime]$o.read_at) -gt (Get-Date).AddHours(-24)) { return $o } } catch {}
  }
  $cfg = Get-FillConfig
  $site = "$($cfg.website)".TrimEnd('/')
  $urls = @($cfg.pricing_urls | Where-Object { "$_" -match '^https://' })
  if (-not $urls.Count -and $site -match '^https://') {
    try {
      $sm = Invoke-WebRequest -Uri "$site/sitemap.xml" -UseBasicParsing -TimeoutSec 25
      $urls = @([regex]::Matches("$($sm.Content)", '<loc>([^<]+)</loc>') | ForEach-Object { $_.Groups[1].Value } | Where-Object { $_ -match '(?i)pric|package|plan|service|rate' } | Select-Object -First 8)
    } catch {}
  }
  $snips = @()
  foreach ($u in $urls) {
    try {
      $pg = Invoke-WebRequest -Uri $u -UseBasicParsing -TimeoutSec 25
      $txt = [System.Net.WebUtility]::HtmlDecode((("$($pg.Content)" -replace '(?is)<(script|style)[^>]*>.*?</\1>', ' ') -replace '<[^>]+>', "`n"))
      foreach ($line in ($txt -split "`n")) {
        $l = ($line -replace '\s+', ' ').Trim()
        if ($l.Length -ge 4 -and $l.Length -le 160 -and $l -match '[$\u20AC\u00A3\u09F3]\s?\d') { $snips += [ordered]@{ text = $l; url = $u } }
      }
    } catch {}
  }
  $repos = @()
  if ("$($cfg.github_user)" -match '^[A-Za-z0-9-]{1,39}$') {
    try {
      $r = Invoke-RestMethod -Uri "https://api.github.com/users/$($cfg.github_user)/repos?per_page=100&type=owner&sort=updated" -Headers @{ 'User-Agent' = 'WebtrickerAI' } -TimeoutSec 25
      # Skipped: any repo whose name or description has a word from the private NDA list
      # (state\memory\nda-deny-list.md, never in the repo) or from fill-sources.json's exclude.
      $ex = @($cfg.exclude | ForEach-Object { "$_".ToLower() } | Where-Object { $_ })
      $nf = Join-Path $Team 'state\memory\nda-deny-list.md'
      if (Test-Path $nf) { $ex += @(Get-Content $nf -Encoding UTF8 | ForEach-Object { ($_ -replace '^\s*[-*]\s*', '').Trim().ToLower() } | Where-Object { $_ -and $_ -notmatch '^#' -and $_.Length -ge 3 }) }
      foreach ($x in @($r)) {
        if ($x.fork -or $x.private) { continue }
        $hay = "$($x.name) $($x.description)".ToLower()
        if (@($ex | Where-Object { $hay.Contains($_) }).Count) { continue }
        $repos += [ordered]@{ name = "$($x.name)"; description = "$($x.description)"; url = "$($x.html_url)" }
      }
    } catch {}
  }
  $o = [ordered]@{ read_at = (Get-Date).ToString('s'); website = $site; company = "$($cfg.company)"; github = $(if ("$($cfg.github_user)") { "https://github.com/$($cfg.github_user)" } else { '' }); prices = @($snips | Select-Object -First 80); repos = $repos }
  try { New-Item -ItemType Directory -Force (Split-Path $cache) | Out-Null; [IO.File]::WriteAllText($cache, ($o | ConvertTo-Json -Depth 5), (New-Object System.Text.UTF8Encoding $false)) } catch {}
  return ($o | ConvertTo-Json -Depth 5 | ConvertFrom-Json)
}
# Lowest hourly figure a text gives ($20 is the floor in your rule); $null when it names no hourly rate.
function Get-LowestHourly([string]$T) {
  $low = $null
  foreach ($m in [regex]::Matches($T, '(?i)\$\s?(\d+(?:\.\d+)?)\s*(?:to|-|\u2013)?\s*\$?\s?(\d+(?:\.\d+)?)?\s*(?:/\s?h(?:ou)?r|an hour|per hour|hourly)')) { $v = [double]$m.Groups[1].Value; if ($null -eq $low -or $v -lt $low) { $low = $v } }
  return $low
}
# Value and source for one placeholder, or $null.
function Get-AutoFill([string]$Ph, $D, $Pr, $Src) {
  $k = (($Ph -replace '^[\[{(]+|[\]})]+$', '').Trim().ToLower() -replace '[_-]', ' ')
  $words = @(($k -split '[^\p{L}\p{N}]+') | Where-Object { $_.Length -ge 4 -and @('your', 'price', 'rate', 'quote', 'estimate', 'cost', 'link', 'this', 'that', 'with', 'insert', 'enter', 'budget', 'amount', 'project', 'total', 'fixed', 'package', 'hourly') -notcontains $_ })
  if ($k -match '\b(price|pricing|rate|quote|estimate|cost|budget|fee|amount)\b') {
    if ($words.Count -and $Src) {
      foreach ($s in @($Src.prices)) {
        $st = "$($s.text)".ToLower()
        if (@($words | Where-Object { $st.Contains($_) }).Count) {
          $lo = Get-LowestHourly "$($s.text)"
          if ($null -ne $lo -and $lo -lt 20) { continue }
          $amt = [regex]::Match("$($s.text)", '[$\u20AC\u00A3\u09F3]\s?[\d,.]+(?:\s*(?:to|-|\u2013)\s*[$\u20AC\u00A3\u09F3]?\s?[\d,.]+)?(?:\s*(?:/\s?h(?:ou)?r|an hour|per hour|/month|a month|/mo))?').Value
          if ($amt) { return @{ value = $amt.Trim(); source = "$($s.url) (""$(Get-Short1 "$($s.text)" 80)"")" } }
        }
      }
    }
    $simple = "$($D.subject) $($D.body)" -match '(?i)\b(data entry|spreadsheet|excel|table|copy.?paste)\b'
    $txt = if ($simple -and "$($Pr.simple_rate_text)") { "$($Pr.simple_rate_text)" } else { "$($Pr.rate_text)" }
    if ($txt -and ($null -eq (Get-LowestHourly $txt) -or (Get-LowestHourly $txt) -ge 15)) { return @{ value = $txt; source = 'your pricing rule (config\pricing.json)' } }
    return $null
  }
  if ($k -match '\b(github|portfolio|code|repo|repository|work samples?|projects?)\b' -and $Src -and "$($Src.github)") {
    foreach ($r in @($Src.repos)) { $h = "$($r.name) $($r.description)".ToLower(); if ($words.Count -and @($words | Where-Object { $h.Contains($_) }).Count) { return @{ value = "$($r.url)"; source = "your public GitHub repo $($r.name)" } } }
    return @{ value = "$($Src.github)"; source = 'your GitHub profile' }
  }
  if ($k -match '^(our |my |your |company |agency )?(website|site|web site|website link|site link|url)$' -and $Src -and "$($Src.website)") { return @{ value = "$($Src.website)"; source = 'config\fill-sources.json (website)' } }
  if ($k -match '^(our|my|your) (company|company name|agency|agency name|business|business name)$|^agency name$' -and $Src -and "$($Src.company)") { return @{ value = "$($Src.company)"; source = 'config\fill-sources.json (company)' } }
  return $null
}

function Set-DraftField($D, [string]$Name, $Value) { $D | Add-Member -NotePropertyName $Name -NotePropertyValue $Value -Force }
function Add-DraftCheck($D, [string]$Flag, [string]$Note) {
  $flags = @(); if ($D.risk_flags) { $flags = @($D.risk_flags) }
  Set-DraftField $D 'risk_flags' @(@($flags) + $Flag | Select-Object -Unique)
  $old = "$($D.check_note)".Trim()
  Set-DraftField $D 'check_note' $(if ($old) { "$old; $Note" } else { $Note })
}

# J19: an SEO hand-off that talks about a page's current text (meta, title, H1, heading, copy) must carry the line as
# the page has it: SOURCE: <url> "<exact text>". The runner fetches that page and hands over only if the text is there,
# so a model that invents page text (seen with a free OmniRoute model on 1 Jan) can't send another lead after it.
function Get-QuoteNorm([string]$T) {
  $d = [System.Net.WebUtility]::HtmlDecode("$T")
  return (($d.ToLower() -replace '[^\p{L}\p{N}]+', ' ').Trim())
}
function Test-HandoffQuotes([string]$Raw, [string]$SiteUrl) {
  $src = @([regex]::Matches($Raw, '(?i)SOURCE:\s*(https?://[^\s"<>]+)\s*["\u201C]([^"\u201D]{8,300})["\u201D]'))
  $talksText = $Raw -match '(?i)\b(meta|title tag|seo title|h1|h2|heading|description|tagline|wording|copy)\b'
  if (-not $src.Count) {
    if ($talksText) { return @{ skip = 'it names page text without the line from the page (needs SOURCE: <url> "<exact text>")'; note = '' } }
    return @{ skip = ''; note = '' }
  }
  $pages = @{}
  $checked = @()
  foreach ($m in $src | Select-Object -First 3) {
    $u = $m.Groups[1].Value.TrimEnd('.', ',', ';', ')')
    $q = Get-QuoteNorm $m.Groups[2].Value
    if (-not $q) { continue }
    if (-not $pages.ContainsKey($u)) {
      try {
        $r = Invoke-WebRequest -Uri $u -UseBasicParsing -TimeoutSec 25 -MaximumRedirection 5 -Headers @{ 'User-Agent' = 'Mozilla/5.0 (WebtrickerAI page check)' }
        $pages[$u] = Get-QuoteNorm "$($r.Content)"
      } catch { $pages[$u] = $null }
    }
    if ($null -eq $pages[$u]) { return @{ skip = ''; note = "QUOTE NOT CHECKED: $u could not be read, so check the quoted text on the live page before you change anything." } }
    if (-not $pages[$u].Contains($q)) { return @{ skip = "the quoted text is not on $u (`"$(Get-Short1 $m.Groups[2].Value 80)`")"; note = '' } }
    $checked += $u
  }
  if (-not $checked.Count) { return @{ skip = ''; note = '' } }
  return @{ skip = ''; note = "The runner checked the quoted text on $(@($checked | Select-Object -Unique) -join ', ') at $(Get-Date -Format 'yyyy-MM-dd HH:mm'): it is on the live page." }
}

# J21: the same website, Facebook or video draft made twice for one site (same kind and slug, or the same title,
# in the last 30 days of outbox\drafts). Drafts you rejected don't count, so a new try after a Reject is kept.
function Get-DraftTitleKey([string]$T) { return (("$T".ToLower() -replace '[^a-z0-9]+', ' ').Trim()) }
function Find-DuplicateDraft($D, [string]$Path) {
  $kind = "$($D.kind)"
  if (@('blog_post', 'landing_page', 'listing', 'facebook_post', 'video_script', 'linkedin_post') -notcontains $kind) { return '' }
  $tg = "$($D.target)"
  $slug = (Get-DraftTitleKey "$($D.slug)")
  $titles = @(@("$($D.seo_title)", "$($D.subject)", "$($D.title)") | ForEach-Object { Get-DraftTitleKey $_ } | Where-Object { $_.Length -ge 12 })
  if (-not $slug -and -not $titles.Count) { return '' }
  $rejected = @{}
  $csv = Join-Path $Team 'outbox\approvals.csv'
  if (Test-Path $csv) { foreach ($r in @(Import-Csv $csv -Encoding UTF8)) { if ("$($r.Status)" -eq 'Rejected') { $rejected["$($r.Date)|$($r.File)"] = $true } } }
  $root = Join-Path $Team 'outbox\drafts'
  $since = (Get-Date).AddDays(-30).ToString('yyyy-MM-dd')
  $self = [IO.Path]::GetFullPath($Path)
  $dirs = @(Get-ChildItem $root -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^\d{4}-\d{2}-\d{2}$' -and $_.Name -ge $since })
  foreach ($dir in $dirs) {
    foreach ($f in @(Get-ChildItem $dir.FullName -Filter *.json -File -ErrorAction SilentlyContinue)) {
      if ([IO.Path]::GetFullPath($f.FullName) -eq $self) { continue }
      if ($rejected.ContainsKey("$($dir.Name)|$($f.Name)")) { continue }
      try { $o = Get-Content $f.FullName -Raw -Encoding UTF8 | ConvertFrom-Json } catch { continue }
      if ("$($o.kind)" -ne $kind -or "$($o.target)" -ne $tg) { continue }
      $oslug = Get-DraftTitleKey "$($o.slug)"
      if ($slug -and $oslug -and $slug -eq $oslug) { return "duplicate of $($dir.Name)\$($f.Name) (same slug)" }
      $ot = @(@("$($o.seo_title)", "$($o.subject)", "$($o.title)") | ForEach-Object { Get-DraftTitleKey $_ } | Where-Object { $_.Length -ge 12 })
      foreach ($t in $titles) { if ($ot -contains $t) { return "duplicate of $($dir.Name)\$($f.Name) (same title)" } }
    }
  }
  return ''
}

function Test-DraftGate($D, [string]$Path) {
  $kind = "$($D.kind)"
  $changed = $false
  $src = $null
  $dup = Find-DuplicateDraft $D $Path
  if ($dup) { return @{ skip = "Duplicate: $dup"; changed = $false } }
  # J8: affiliate or ecommerce content
  if (@('blog_post', 'blog_revision', 'landing_page', 'listing') -contains $kind) {
    $tg = "$($D.target)"
    $aff = ("$($D.agent)" -eq 'lead-ecommerce') -or ("$($D.agent)" -like 'worker-ecommerce*') -or (@('abestfive', 'abestever', 'buybestforyou') -contains $tg)
    if (-not $aff -and $tg -match '^[a-z0-9][a-z0-9-]{0,40}$') {
      $rf = Join-Path $Team "state\targets\$tg\rules.md"
      if ((Test-Path $rf) -and ((Get-Content $rf -Raw -Encoding UTF8) -match '(?m)^##\s*Amazon Associates')) { $aff = $true }
    }
    if ($aff) {
      $ct = ("$($D.content_type)".Trim().ToLower() -replace '[-_]', ' ')
      $norm = ''
      if (@('money', 'review', 'money/review', 'money review', 'commercial') -contains $ct) { $norm = 'money' }
      elseif (@('informational', 'info', 'information') -contains $ct) { $norm = 'informational' }
      # J24: a title that plainly says review, comparison or best-of is a money post; how-to and what-is are informational.
      if (-not $norm) {
        $ttl = "$($D.subject) $($D.seo_title)"
        if ($ttl -match '(?i)\b(vs\.?|versus|review|reviews|best|top \d+|compared|comparison|alternatives?)\b') { $norm = 'money' }
        elseif ($ttl -match '(?i)^\s*(how to|how do|what is|what are|why|guide to|a guide)\b') { $norm = 'informational' }
        if ($norm) { Add-DraftCheck $D 'meta_filled' "content type set to $norm from the title: change it on the card if that's wrong" }
      }
      if ($norm -and "$($D.content_type)" -ne $norm) { Set-DraftField $D 'content_type' $norm; $changed = $true }
      # Only one category on the site: that one.
      if (-not "$($D.category)".Trim() -and $tg -match '^[a-z0-9][a-z0-9-]{0,40}$') {
        $cf = Join-Path $Team "state\targets\$tg\snapshot\categories.json"
        if (Test-Path $cf) { try { $cn = @((Get-Content $cf -Raw -Encoding UTF8 | ConvertFrom-Json).categories | Where-Object { "$($_.name)" -and "$($_.name)" -ne 'Uncategorized' }); if ($cn.Count -eq 1) { Set-DraftField $D 'category' "$($cn[0].name)"; $changed = $true } } catch {} }
      }
      $miss = @()
      if (-not "$($D.category)".Trim()) { $miss += 'category' }
      if (-not "$($D.niche)".Trim()) { $miss += 'niche' }
      if (-not $norm) { $miss += 'content type (money or informational)' }
      # No site: not kept. A missing category, niche or type: kept, with Approve off until you set them on the card.
      if (-not $tg) { return @{ skip = "affiliate draft without its site"; changed = $changed } }
      if ($miss.Count) { Add-DraftCheck $D 'meta_check' "set $($miss -join ', ') on the card before you approve"; $changed = $true }
    }
  }
  # J12: backlink pitches, free placements only
  $isPitch = [bool]"$($D.pitch)" -or ($kind -eq 'email' -and "$($D.target_url)" -and "$($D.target)" -and ("$($D.agent)" -eq 'lead-seo' -or "$($D.agent)" -like 'worker-seo*'))
  if ($isPitch) {
    $pl = "$($D.placement)".Trim().ToLower()
    $paidText = ("$($D.why) $($D.placement_note) $($D.body)" -match '(?i)\b(sponsored (post|article)|paid (guest )?post|guest post (fee|price)|price per (post|article)|(fee|charge)s? (for|per) (a )?(guest )?post)')
    if ($pl -eq 'paid' -or $paidText) {
      $rep = Join-Path $Team "outbox\reports\$Today-paid-skipped.md"
      New-Item -ItemType Directory -Force (Split-Path $rep) | Out-Null
      if (-not (Test-Path $rep)) { Set-Content -Path $rep -Value "# Paid, skipped ($Today)`nGuest posts and links are free placements only (team rule 11). These sites asked for a fee, so no pitch was kept.`n" -Encoding UTF8 }
      $why = Get-Short1 ("$($D.placement_note) $($D.why)").Trim() 160
      Add-Content -Path $rep -Value "- Paid, skipped: $($D.target_url) ($($D.target)): $why" -Encoding UTF8
      return @{ skip = 'Paid, skipped: the site asks for a fee'; changed = $changed }
    }
    if (@('free', 'unknown') -notcontains $pl) { Set-DraftField $D 'placement' 'unknown'; $changed = $true; $pl = 'unknown' }
    if ($pl -eq 'unknown') { Add-DraftCheck $D 'placement_check' 'not sure the placement is free: check the site before you approve'; $changed = $true }
  }
  # J10: the recipient address, before the email draft is kept
  if (@('email', 'follow_up', 'invoice_reminder', 'job_application') -contains $kind -and "$($D.to)" -match '@') {
    $chk = Test-RecipientAddress "$($D.to)"
    if ($chk.level -eq 'Bad') { return @{ skip = "Bad address: $($chk.note)"; changed = $changed } }
    Set-DraftField $D 'email_check' $chk.level
    Set-DraftField $D 'email_check_note' $chk.note
    $changed = $true
  }
  # J7, J29: placeholders in any draft but code and video scripts
  if ($script:NoBracketKinds -notcontains $kind) {
    $ph = @(Get-Placeholders "$($D.subject)`n$($D.body)")
    if ($ph.Count) {
      $pf = Join-Path $Team 'config\pricing.json'
      $pr = $null; if (Test-Path $pf) { try { $pr = Get-Content $pf -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $pr = $null } }
      $first = ''
      $nm = "$($D.to_name)".Trim()
      if ($nm -and $nm -notmatch '@|\d' -and $nm -notmatch '(?i)\b(llc|inc|ltd|limited|agency|studio|digital|media|group|co|company|solutions|labs|team)\b') { $first = ($nm -split '\s+')[0] }
      $fill = @{}
      foreach ($p in $ph) {
        $k = (($p -replace '^[\[{(]+|[\]})]+$', '').Trim().ToLower() -replace '[_-]', ' ')
        if ($pr -and "$($pr.rate_text)" -and $k -match '^(price|rate|hourly rate|your rate|our rate|my rate|pricing)$') { $fill[$p] = "$($pr.rate_text)" }
        elseif ($pr -and "$($pr.sender_name)" -and $k -match '^(your name|my name|sender name|sender|name of sender)$') { $fill[$p] = "$($pr.sender_name)" }
        elseif ($first -and $k -match '^(name|first name|firstname|contact name|recipient|recipient name)$') { $fill[$p] = $first }
      }
      # J29: the rest from your own sources (pricing pages, GitHub, website), each listed on the card with its source.
      $auto = @()
      foreach ($p in $ph) {
        if ($fill.ContainsKey($p)) { continue }
        if ($null -eq $src) { try { $src = Get-FillSources } catch { $src = $false } }
        $af = Get-AutoFill $p $D $pr $(if ($src) { $src } else { $null })
        if ($af -and "$($af.value)") { $fill[$p] = "$($af.value)"; $auto += [ordered]@{ placeholder = $p; value = "$($af.value)"; source = "$($af.source)" } }
      }
      # Every fill is listed (and marked on the card), the pricing-rule and name fills too; only fills from your
      # sources ask for a check.
      $ruleFills = @(@($fill.Keys) | Where-Object { $k = $_; -not @($auto | Where-Object { $_.placeholder -eq $k }).Count } | ForEach-Object {
        [ordered]@{ placeholder = $_; value = "$($fill[$_])"; source = $(if ("$($fill[$_])" -eq $first) { 'the lead''s name' } else { 'your pricing rule (config\pricing.json)' }) } })
      if ($auto.Count -or $ruleFills.Count) { Set-DraftField $D 'auto_filled' @(@($D.auto_filled | Where-Object { $_ }) + $ruleFills + $auto) }
      if ($auto.Count) {
        Add-DraftCheck $D 'autofill_check' "the app filled $(@($auto | ForEach-Object { $_.placeholder }) -join ', '): check each value and its source before you approve"
      }
      if ($fill.Count) {
        $s = "$($D.subject)"; $b = "$($D.body)"
        foreach ($p in @($fill.Keys)) { $s = $s.Replace($p, $fill[$p]); $b = $b.Replace($p, $fill[$p]) }
        Set-DraftField $D 'subject' $s
        Set-DraftField $D 'body' $b
        Set-DraftField $D 'filled_note' ('filled ' + (@($fill.Keys) -join ', ') + $(if ($auto.Count) { ' (the app''s fills and their sources are listed on the card)' } else { ' from your pricing rule and the lead''s name' }))
        $changed = $true
      }
      $left = @(Get-Placeholders "$($D.subject)`n$($D.body)")
      if ($left.Count) { Add-DraftCheck $D 'placeholder_check' "fill $($left -join ', ') before you approve"; $changed = $true }
    }
    # J29: sample text and a price that isn't given keep Approve off too.
    $sm = @(Get-SampleText "$($D.subject)`n$($D.body)")
    if ($sm.Count) { Add-DraftCheck $D 'sample_text' "replace the sample text ($($sm -join ', ')) before you approve"; $changed = $true }
    if (-not @(Get-Placeholders "$($D.subject)`n$($D.body)").Count -and $script:PriceKinds -contains $kind -and (Test-PriceMissing "$($D.subject)`n$($D.body)")) { Add-DraftCheck $D 'price_missing' 'it talks about a price but gives none: add the amount'; $changed = $true }
  }
  if ($changed) { [IO.File]::WriteAllText($Path, ($D | ConvertTo-Json -Depth 8), (New-Object System.Text.UTF8Encoding $false)) }
  return @{ skip = ''; changed = $changed }
}

function Test-TargetAllows($T, [string]$Action) {
  if (@('read','draft','revise','publish') -notcontains $Action) { return $false }
  # publish: a site's own agent API or WordPress, and only when you turned it on in the app (Settings > Targets).
  if ($Action -eq 'publish' -and @('agent-api', 'wordpress') -notcontains "$($T.adapter)") { return $false }
  return (@($T.allow) -contains $Action)
}

# ---------- board (one per target, state\targets\<id>\board.md; without a target state\board.md) ----------
# One line per handed-over job: - <date time> | #<id> | <from> -> <to> | <task> | open/done/failed/skipped | <files>
function Get-BoardPath([string]$TargetId) {
  if ($TargetId) { return (Join-Path (Get-TargetDir $TargetId) 'board.md') }
  $d = Join-Path $Team 'state'; New-Item -ItemType Directory -Force $d | Out-Null
  return (Join-Path $d 'board.md')
}
function ConvertTo-BoardText([string]$Text, [int]$Max = 300) { return (Get-Short1 (($Text -replace '\|', '/') -replace '[\r\n]+', ' ') $Max) }
function Add-BoardLine([string]$TargetId, [string]$From, [string]$To, [string]$Task, [string]$Status = 'open') {
  $f = Get-BoardPath $TargetId
  if (-not (Test-Path $f)) { Set-Content -Path $f -Value "# Board$(if ($TargetId) { ": $TargetId" }) (run-agent.ps1 writes this file; newest at the bottom)" -Encoding UTF8 }
  $id = [guid]::NewGuid().ToString('N').Substring(0, 6)
  Add-Content -Path $f -Value "- $(Get-Date -Format 'yyyy-MM-dd HH:mm') | #$id | $From -> $To | $(ConvertTo-BoardText $Task) | $Status | " -Encoding UTF8
  return $id
}
function Set-BoardLine([string]$TargetId, [string]$Id, [string]$Status, [string]$Files = '') {
  $f = Get-BoardPath $TargetId
  if (-not (Test-Path $f) -or $Id -notmatch '^[0-9a-f]{6}$') { return }
  $lines = @(Get-Content $f -Encoding UTF8)
  for ($i = 0; $i -lt $lines.Count; $i++) {
    if ($lines[$i] -match "^- (.+?) \| #$Id \| (.+?) \| (.*) \| (open|done|failed|skipped) \| (.*)$") {
      $lines[$i] = "- $($Matches[1]) | #$Id | $($Matches[2]) | $($Matches[3]) | $Status | $(ConvertTo-BoardText $Files 200)"
    }
  }
  Set-Content -Path $f -Value $lines -Encoding UTF8
}
# Hand-off runs started today on this board (the daily limit counts these).
function Get-BoardRunsToday([string]$TargetId) {
  $f = Get-BoardPath $TargetId
  if (-not (Test-Path $f)) { return 0 }
  return @(Get-Content $f -Encoding UTF8 | Where-Object { $_ -match "^- $Today " -and $_ -notmatch '\| skipped \|' }).Count
}
function Get-BoardDigest([string]$TargetId, [int]$Last = 15) {
  $f = Get-BoardPath $TargetId
  if (-not (Test-Path $f)) { return '' }
  $l = @(Get-Content $f -Encoding UTF8 | Where-Object { $_ -match '^- ' } | Select-Object -Last $Last)
  if (-not $l.Count) { return '' }
  return "BOARD (latest jobs handed between leads; date | id | from -> to | task | state | files):`n" + ($l -join "`n")
}

# ---------- To-do (state\todo\<date>.json): today's work in Morning, Midday and Evening, with priority and status ----------
# Statuses: pending, running, review (drafts wait in Review), done, blocked (failed or stuck; note says why).
function Get-TodoPath([string]$Date = $Today) { return (Join-Path $Team "state\todo\$Date.json") }
function Read-Todo([string]$Date = $Today) {
  $p = Get-TodoPath $Date
  if (-not (Test-Path $p)) { return $null }
  try { return (Get-Content $p -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { Write-Log 'todo' "to-do $Date unreadable: $_"; return $null }
}
function Save-Todo($Todo, [string]$Date = $Today) {
  $p = Get-TodoPath $Date
  New-Item -ItemType Directory -Force (Split-Path $p) | Out-Null
  $out = [ordered]@{}
  foreach ($pr in $Todo.PSObject.Properties) { $out[$pr.Name] = $pr.Value }
  $out['items'] = [object[]]@($Todo.items | Where-Object { $_ })
  $out['updated'] = (Get-Date).ToString('s')
  [IO.File]::WriteAllText($p, ($out | ConvertTo-Json -Depth 6), (New-Object System.Text.UTF8Encoding $false))
}
function Set-TodoField($Item, [string]$Name, $Value) {
  if ($Item.PSObject.Properties[$Name]) { $Item.$Name = $Value } else { $Item | Add-Member -NotePropertyName $Name -NotePropertyValue $Value }
}
function Set-TodoItem([string]$Id, [hashtable]$Data, [string]$Date = $Today) {
  if ($Id -notmatch '^[a-z0-9-]{3,80}$') { return }
  $lk = Enter-Lock 'todo' 1
  try {
    $t = Read-Todo $Date
    if (-not $t) { return }
    $it = @($t.items | Where-Object { $_.id -eq $Id })[0]
    if (-not $it) { return }
    foreach ($k in $Data.Keys) { Set-TodoField $it $k $Data[$k] }
    Save-Todo $t $Date
  } catch { Write-Log 'todo' "to-do item $Id not updated: $_" } finally { Exit-Lock $lk }
}
# Projects (config\projects.json, edited by the app's project page). A to-do item for a gap has key "gap|<project>|<gap id>".
function Get-Projects {
  $f = Join-Path $Team 'config\projects.json'
  if (-not (Test-Path $f)) { return $null }
  try { return (Get-Content $f -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { Write-Log 'todo' "projects.json not read: $_"; return $null }
}
# Moves one gap along when its to-do item runs (running, review, blocked). A gap you set to done stays done.
function Set-ProjectGap([string]$Project, [string]$GapId, [string]$Status) {
  if ($Project -notmatch '^[a-z0-9][a-z0-9-]{0,40}$' -or $GapId -notmatch '^[a-z0-9-]{1,80}$' -or @('running', 'review', 'blocked') -notcontains $Status) { return }
  $f = Join-Path $Team 'config\projects.json'
  $lk = Enter-Lock 'projects' 1
  try {
    $p = Get-Projects
    if (-not $p -or -not $p.$Project) { return }
    $g = @($p.$Project.gaps | Where-Object { $_ -and "$($_.id)" -eq $GapId })[0]
    if (-not $g -or "$($g.status)" -eq 'done') { return }
    $g.status = $Status
    $tmp = "$f.tmp"
    [IO.File]::WriteAllText($tmp, ($p | ConvertTo-Json -Depth 10), (New-Object System.Text.UTF8Encoding $false))
    Move-Item -Force $tmp $f
  } catch { Write-Log 'todo' "gap $GapId of $Project not updated: $_" } finally { Exit-Lock $lk }
}
function Set-GapFromTodo([string]$TodoId, [string]$Status) {
  $t = Read-Todo
  if (-not $t) { return }
  $it = @($t.items | Where-Object { $_ -and $_.id -eq $TodoId })[0]
  if (-not $it -or "$($it.key)" -notmatch '^gap\|([a-z0-9-]+)\|([a-z0-9-]+)$') { return }
  Set-ProjectGap $Matches[1] $Matches[2] $Status
}
function Get-TodoRules {
  $f = Join-Path $Team 'config\todo-rules.json'
  try { $r = Get-Content $f -Raw -Encoding UTF8 | ConvertFrom-Json } catch { return $null }
  # Settings > Schedule saves your times, days and on/off in config\schedule-local.json (git-ignored); they win.
  $lf = Join-Path $Team 'config\schedule-local.json'
  if (Test-Path $lf) {
    try {
      foreach ($o in @(Get-Content $lf -Raw -Encoding UTF8 | ConvertFrom-Json)) {
        $run = @($r.runs | Where-Object { $_.plan -eq $o.plan })[0]
        if (-not $run) { continue }
        foreach ($k in 'on', 'time', 'days') { if ($null -ne $o.$k) { Set-TodoField $run $k $o.$k } }
      }
    } catch { Write-Log 'todo' "schedule-local.json not read: $_" }
  }
  return $r
}

# Emails that went to each address in the last $Days days: approvals.csv (Sent or In Zoho), the app's daily sent
# logs and outreach.md (your Zoho Sent). Address (lower case) -> newest @{ date; file }.
function Get-RecentMail([int]$Days = 30) {
  $cut = (Get-Date).Date.AddDays(-$Days).ToString('yyyy-MM-dd')
  $m = @{}
  $add = { param($a, $dt, $f) $a = "$a".Trim().ToLower(); if ($a -notmatch '@' -or "$dt" -lt $cut) { return }; if (-not $m.ContainsKey($a) -or "$dt" -ge $m[$a].date) { $m[$a] = @{ date = "$dt"; file = "$f" } } }
  $csv = Join-Path $Team 'outbox\approvals.csv'
  if (Test-Path $csv) { foreach ($r in @(Import-Csv $csv -Encoding UTF8)) { if (@('Sent', 'InZoho') -contains "$($r.Status)") { & $add $r.To $r.Date $r.File } } }
  for ($i = 0; $i -le $Days; $i++) {
    $day = (Get-Date).Date.AddDays(-$i).ToString('yyyy-MM-dd')
    $f = Join-Path $Team "state\sent-$day.txt"
    if (Test-Path $f) { foreach ($line in Get-Content $f -Encoding UTF8) { $p = @("$line".Trim([char]0xFEFF).Trim() -split '\s+'); if ($p.Count -ge 2) { & $add $p[1] $day $(if ($p.Count -ge 3) { $p[2] } else { '' }) } } }
  }
  $log = Join-Path $Team 'state\memory\outreach.md'
  if (Test-Path $log) {
    foreach ($line in Get-Content $log -Encoding UTF8) {
      if ($line -notmatch '^\s*\|') { continue }
      $c = $line.Trim().Trim('|').Split('|') | ForEach-Object { $_.Trim() }
      if ($c.Count -ge 3 -and $c[0] -match '^\d{4}-\d{2}-\d{2}$' -and $c[2] -match '@') { & $add $c[2] $c[0] '' }
    }
  }
  return $m
}

# A first email (kind email, not "Re:") to an address that already got one in the last 30 days and has not written
# back since: returns that earlier mail (@{ date; file }), else $null. Follow-ups, invoice reminders and replies pass.
function Get-RepeatMail($D, [string]$File, $Recent = $null) {
  if ("$($D.kind)" -ne 'email' -or "$($D.to)" -notmatch '@' -or "$($D.subject)" -match '^\s*(re|aw|sv)\s*:') { return $null }
  if ($null -eq $Recent) { $Recent = Get-RecentMail }
  $a = "$($D.to)".Trim().ToLower()
  $prev = $Recent[$a]
  if (-not $prev -or ($File -and $prev.file -eq $File)) { return $null }
  $zc = Join-Path $Team 'state\zoho-check.json'
  if (Test-Path $zc) {
    try { foreach ($r in @((Get-Content $zc -Raw -Encoding UTF8 | ConvertFrom-Json).replied)) { if ("$($r.email)".ToLower() -eq $a -and "$($r.date)" -ge $prev.date) { return $null } } } catch {}
  }
  return $prev
}

# ---- Playbooks: step-by-step skill files for each lead, in ai-team\skills\<lead>\*.md (and ai-team\skills\shared) ----
# Line 1 "# Title", then "Use when: phrase, phrase, ..." and "About: one line". Claude runs get only the list and read
# the one that fits (so a run pays for one playbook, not all); Gemini and FreeLLMAPI runs get the text of the best one
# or two inline, because they cannot open files.
function Get-Playbooks([string]$ForAgent, [string]$ForTask) {
  $dirs = @((Join-Path $Team "skills\$ForAgent"), (Join-Path $Team 'skills\shared'))
  $task = " $("$ForTask".ToLower()) "
  $list = New-Object System.Collections.Generic.List[object]
  foreach ($dir in $dirs) {
    if (-not (Test-Path $dir)) { continue }
    foreach ($f in Get-ChildItem $dir -Filter *.md -File | Sort-Object Name) {
      $head = @(Get-Content $f.FullName -TotalCount 6 -Encoding UTF8)
      $title = (@($head | Where-Object { $_ -match '^# ' }) | Select-Object -First 1) -replace '^#\s*', ''
      $when = ((@($head | Where-Object { $_ -match '^Use when:' }) | Select-Object -First 1) -replace '^Use when:\s*', '')
      $about = ((@($head | Where-Object { $_ -match '^About:' }) | Select-Object -First 1) -replace '^About:\s*', '')
      $isDefault = [bool](@($head | Where-Object { $_ -match '^Default:\s*yes' }).Count)
      $score = 0
      foreach ($w in ($when -split ',')) { $w = $w.Trim().ToLower(); if ($w.Length -ge 3 -and $task.Contains($w)) { $score += 1 + [int]($w.Length / 8) } }
      $rel = $f.FullName.Substring($Root.Length).TrimStart('\', '/')
      $shared = ($dir -eq $dirs[1])
      $list.Add([pscustomobject]@{ path = $rel; full = $f.FullName; title = $title; about = $about; when = $when; score = $(if ($shared) { 0 } else { $score }); default = ($isDefault -and -not $shared) })
    }
  }
  $picked = @($list | Where-Object { $_.score -gt 0 } | Sort-Object -Property score -Descending | Select-Object -First 2)
  if (-not $picked.Count) { $picked = @($list | Where-Object { $_.default } | Select-Object -First 1) }
  return [pscustomobject]@{ all = $list.ToArray(); picked = $picked }
}
# The list for Claude runs (appended to the system prompt; the files are read only when needed).
function Get-PlaybookIndex($Pb) {
  if (-not $Pb -or -not @($Pb.all).Count) { return '' }
  $lines = @('PLAYBOOKS for your job. Before you start, open the one that fits this task with the Read tool and follow its steps; do not read the others.')
  foreach ($p in @($Pb.all)) { $lines += "- $($p.full): $($p.title). $($p.about)" }
  if (@($Pb.picked).Count) { $lines += "Best fit for this task: $((@($Pb.picked) | ForEach-Object { $_.full }) -join ', ')." }
  return ($lines -join "`n")
}
# The text for engines that cannot open files: the best one or two playbooks, at most $Max characters.
function Get-PlaybookText($Pb, [int]$Max = 9000) {
  if (-not $Pb -or -not @($Pb.picked).Count) { return '' }
  $out = New-Object System.Text.StringBuilder
  foreach ($p in @($Pb.picked)) {
    $t = Get-Content $p.full -Raw -Encoding UTF8
    if ($out.Length + $t.Length -gt $Max) { $t = $t.Substring(0, [Math]::Max(0, $Max - $out.Length)) }
    if (-not $t) { break }
    [void]$out.Append("===== PLAYBOOK ($($p.path)): follow these steps`n$t`n")
  }
  return $out.ToString()
}

# ---- Files a lead reads each run that have not changed since its last good run (so Claude can skip re-reading) ----
function Get-ContextFiles([string]$ForAgent) {
  $cfg = Get-AgentContextConfig
  $a = $cfg.agents.$ForAgent
  $files = New-Object System.Collections.Generic.List[string]
  $mem = Join-Path $Team 'state\memory'
  foreach ($pat in @($a.memory)) {
    if (-not $pat -or $pat -eq '*') { continue }
    foreach ($f in Get-ChildItem $mem -Filter $pat -File -ErrorAction SilentlyContinue) { $files.Add($f.FullName) }
  }
  foreach ($x in @('config\video-series.json', 'config\projects.json')) { $p = Join-Path $Team $x; if (Test-Path $p) { $files.Add($p) } }
  return @($files | Select-Object -Unique)
}
function Get-UnchangedHint([string]$ForAgent) {
  $seenF = Join-Path $Team "state\context-seen\$ForAgent.json"
  if (-not (Test-Path $seenF)) { return '' }
  try { $seen = Get-Content $seenF -Raw -Encoding UTF8 | ConvertFrom-Json } catch { return '' }
  $same = @()
  foreach ($f in Get-ContextFiles $ForAgent) {
    $k = $f.Substring($Root.Length).TrimStart('\', '/')
    $v = $seen.files.$k
    if ($v -and "$v" -eq "$((Get-Item $f).LastWriteTimeUtc.Ticks)") { $same += $k }
  }
  if (-not $same.Count) { return '' }
  return "UNCHANGED since your last run on $($seen.at): $($same -join ', '). Open these only when this task needs a detail from them; TEAM MEMORY above says what you did last time."
}
function Save-ContextSeen([string]$ForAgent) {
  $dir = Join-Path $Team 'state\context-seen'; New-Item -ItemType Directory -Force $dir | Out-Null
  $files = [ordered]@{}
  foreach ($f in Get-ContextFiles $ForAgent) { $files[$f.Substring($Root.Length).TrimStart('\', '/')] = "$((Get-Item $f).LastWriteTimeUtc.Ticks)" }
  $o = [ordered]@{ at = (Get-Date -Format 'yyyy-MM-dd HH:mm'); files = $files }
  [IO.File]::WriteAllText((Join-Path $dir "$ForAgent.json"), ($o | ConvertTo-Json -Depth 4), (New-Object Text.UTF8Encoding $false))
}
