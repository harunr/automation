# Offline checks of the output gate (J29/J30): placeholder detection, sample text, missing price, and auto-fill
# from your pricing rule, pricing pages and GitHub. No network, no keys; build-app.ps1 runs it before every build.
# Run: powershell -NoProfile -ExecutionPolicy Bypass -File .\test-gate.ps1   (exit code 1 on any failure)
$ErrorActionPreference = 'Continue'
try { . "$PSScriptRoot\lib.ps1" } catch { Write-Host "lib load note: $($_.Exception.Message)" }
$ok = 0; $fail = 0
function T($c, $m) { if ($c) { $script:ok++ } else { $script:fail++; Write-Host "FAIL $m" } }
T ((@(Get-Placeholders 'Hi [Name], rate [price]. [our work](https://x) [1]') -join ',') -eq '[Name],[price]') 'square'
T ((@(Get-Placeholders 'Hi {first_name}, {{portfolio link}}') -join ',') -eq '{first_name},{{portfolio link}}') 'curly'
T ((@(Get-Placeholders 'Cost (your price), (link), (INSERT DATE), (USA), (your choice)') -join ',') -eq '(your price),(link),(INSERT DATE)') 'round'
T (@(Get-Placeholders '<p style="color:red">{color:red}</p> [aawp box="B01"] [/aawp]').Count -eq 0) 'not placeholders'
T (@(Get-SampleText "Lorem ipsum`nYour Name, XYZ Company, `$XX").Count -ge 4) 'samples'
T (@(Get-SampleText 'For example, what is your name?').Count -eq 0) 'no sample'
T (Test-PriceMissing 'Our rate is very fair.') 'price missing'
T (-not (Test-PriceMissing 'Our rate is $25 to $65 an hour.')) 'price given'
T (-not (Test-PriceMissing 'The price is 590 AUD.')) 'price AUD'
T ((Test-OutputGate ([pscustomobject]@{ kind = 'facebook_post'; body = 'New [service]' })) -ne '') 'gate fb'
T ((Test-OutputGate ([pscustomobject]@{ kind = 'video_script'; body = '[pause]' })) -eq '') 'gate video'
T ((Get-LowestHourly 'From $15 to $25 an hour') -eq 15) 'hourly'
$pr = [pscustomobject]@{ rate_text = '$25 to $65 an hour, depending on how complex the work is'; simple_rate_text = '$15 to $25 an hour' }
$src = [pscustomobject]@{ website = 'https://www.webtricker.com'; company = 'Webtricker'; github = 'https://github.com/harunr'; prices = @([pscustomobject]@{ text = 'Shopify store setup from $499'; url = 'https://www.webtricker.com/pricing' }); repos = @([pscustomobject]@{ name = 'automation'; description = 'AI team app'; url = 'https://github.com/harunr/automation' }) }
$d = [pscustomobject]@{ subject = 'x'; body = 'y' }
T ((Get-AutoFill '[Shopify store price]' $d $pr $src).value -eq '$499') 'fill from page'
T ((Get-AutoFill '(your price)' $d $pr $src).value -like '$25 to $65*') 'fill from rule'
T ((Get-AutoFill '{github link}' $d $pr $src).value -eq 'https://github.com/harunr') 'fill github'
T ((Get-AutoFill '[automation repo link]' $d $pr $src).value -eq 'https://github.com/harunr/automation') 'fill repo'
T ((Get-AutoFill '[our website]' $d $pr $src).value -eq 'https://www.webtricker.com') 'fill site'
T ($null -eq (Get-AutoFill '[company]' $d $pr $src)) 'bare company stays'
Write-Host "Gate checks: $ok passed, $fail failed."
if ($fail) { exit 1 }
