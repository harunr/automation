# Turns an attached Excel (.xlsx) or Word (.docx) file into plain text files next to it, so agents can
# read them (Claude's Read tool opens PDF, images, CSV and text, but not .xlsx or .docx).
#   report.xlsx -> report.xlsx.<Sheet>.csv (one per sheet, first 5000 rows)
#   letter.docx -> letter.docx.txt
# Runs only on this PC, reads only the file it is given, needs no Office and no internet.
# Prints one "OUT: <path>" line per file it wrote.
param([Parameter(Mandatory = $true)][string]$Path)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem
$utf8Bom = New-Object System.Text.UTF8Encoding $true
$maxRows = 5000
$maxCols = 200

function Read-Entry($zip, [string]$name) {
  $e = $zip.GetEntry($name)
  if (-not $e) { return $null }
  $r = New-Object System.IO.StreamReader($e.Open(), [Text.Encoding]::UTF8)
  try { return $r.ReadToEnd() } finally { $r.Dispose() }
}

function Get-ColIndex([string]$ref) {
  $letters = ($ref -replace '[0-9]', '').ToUpper()
  $n = 0
  foreach ($ch in $letters.ToCharArray()) { $n = $n * 26 + ([int][char]$ch - 64) }
  return $n - 1
}

function ConvertTo-CsvCell([string]$s) {
  if ($null -eq $s) { return '' }
  if ($s -match '[",\r\n]') { return '"' + ($s -replace '"', '""') + '"' }
  return $s
}

function Convert-Xlsx($zip) {
  $relNs = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships'
  $shared = @()
  $ssText = Read-Entry $zip 'xl/sharedStrings.xml'
  if ($ssText) {
    $ss = [xml]$ssText
    foreach ($si in $ss.SelectNodes("//*[local-name()='si']")) {
      $parts = foreach ($t in $si.SelectNodes(".//*[local-name()='t']")) { $t.InnerText }
      $shared += , (($parts -join ''))
    }
  }
  $rels = @{}
  $relText = Read-Entry $zip 'xl/_rels/workbook.xml.rels'
  if ($relText) {
    foreach ($r in ([xml]$relText).SelectNodes("//*[local-name()='Relationship']")) {
      $target = $r.GetAttribute('Target') -replace '^/xl/', '' -replace '^/', ''
      $rels[$r.GetAttribute('Id')] = 'xl/' + $target
    }
  }
  $wb = [xml](Read-Entry $zip 'xl/workbook.xml')
  $i = 0
  foreach ($sheet in $wb.SelectNodes("//*[local-name()='sheet']")) {
    $i++
    $name = $sheet.GetAttribute('name')
    $rid = $sheet.GetAttribute('id', $relNs)
    $entry = if ($rels.ContainsKey($rid)) { $rels[$rid] } else { "xl/worksheets/sheet$i.xml" }
    $xmlText = Read-Entry $zip $entry
    if (-not $xmlText) { continue }
    $ws = [xml]$xmlText
    $lines = New-Object System.Collections.Generic.List[string]
    $count = 0
    foreach ($row in $ws.SelectNodes("//*[local-name()='sheetData']/*[local-name()='row']")) {
      if ($count -ge $maxRows) { $lines.Add("(stopped after $maxRows rows)"); break }
      $cells = @{}
      $last = -1
      $pos = 0
      foreach ($c in $row.SelectNodes("*[local-name()='c']")) {
        $ref = $c.GetAttribute('r')
        $col = if ($ref) { Get-ColIndex $ref } else { $pos }
        $pos = $col + 1
        if ($col -ge $maxCols) { continue }
        $type = $c.GetAttribute('t')
        $v = $c.SelectSingleNode("*[local-name()='v']")
        $val = ''
        if ($type -eq 's' -and $v) { $k = [int]$v.InnerText; if ($k -lt $shared.Count) { $val = $shared[$k] } }
        elseif ($type -eq 'inlineStr') { $val = (($c.SelectNodes(".//*[local-name()='t']") | ForEach-Object { $_.InnerText }) -join '') }
        elseif ($v) { $val = $v.InnerText }
        $cells[$col] = $val
        if ($col -gt $last) { $last = $col }
      }
      $out = for ($k = 0; $k -le $last; $k++) { ConvertTo-CsvCell $cells[$k] }
      $lines.Add(($out -join ','))
      $count++
    }
    $safe = ($name -replace '[^A-Za-z0-9._-]', '-')
    if (-not $safe) { $safe = "sheet$i" }
    $dest = "$Path.$safe.csv"
    [IO.File]::WriteAllLines($dest, $lines, $utf8Bom)
    Write-Output "OUT: $dest"
  }
}

function Convert-Docx($zip) {
  $doc = [xml](Read-Entry $zip 'word/document.xml')
  $paras = foreach ($p in $doc.SelectNodes("//*[local-name()='body']//*[local-name()='p']")) {
    (($p.SelectNodes(".//*[local-name()='t']") | ForEach-Object { $_.InnerText }) -join '')
  }
  $dest = "$Path.txt"
  [IO.File]::WriteAllLines($dest, [string[]]$paras, $utf8Bom)
  Write-Output "OUT: $dest"
}

try {
  $ext = [IO.Path]::GetExtension($Path).ToLower()
  if ($ext -eq '.xls' -or $ext -eq '.doc') {
    Write-Output "NOTE: Old $ext files can't be read here. Save it as .xlsx/.docx, CSV or PDF and attach that."
    exit 0
  }
  $zip = [System.IO.Compression.ZipFile]::OpenRead($Path)
  try {
    if ($ext -eq '.xlsx') { Convert-Xlsx $zip }
    elseif ($ext -eq '.docx') { Convert-Docx $zip }
  } finally { $zip.Dispose() }
} catch {
  [Console]::Error.WriteLine("Could not turn the file into text: $($_.Exception.Message)")
  exit 1
}
