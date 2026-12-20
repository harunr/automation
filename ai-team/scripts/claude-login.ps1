# One-time: log Claude Code in for the AI team with your claude.ai account.
# AI team runs use their own Claude config folder (%LOCALAPPDATA%\WebtrickerAI\claude), so your personal
# ~\.claude\settings.json (gateway, tokens, model) is left exactly as it is and never used by the team.
. "$PSScriptRoot\lib.ps1"
$teamHome = Get-TeamClaudeHome
foreach ($n in $ClaudeRouteVars) { Remove-Item "env:$n" -ErrorAction SilentlyContinue }
$env:CLAUDE_CONFIG_DIR = $teamHome
Write-Host ''
Write-Host 'Claude Code opens next, for the AI team only.' -ForegroundColor Cyan
Write-Host '1. Type /login and press Enter. Pick "Claude account with subscription" and sign in in the browser.'
Write-Host '2. When it says you are logged in, type /exit.'
Write-Host "Folder used: $teamHome"
Write-Host ''
Set-Location $Root
& claude
Write-Host ''
Write-Host 'Done. Close this window and run an agent from the app; the status bar should say "Claude: claude.ai login".'
