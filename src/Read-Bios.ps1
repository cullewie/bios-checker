# cullewie's BIOS checker: reads this PC's board, BIOS version and BIOS settings. Only reads: nothing is written to
# the firmware. Needs administrator rights (UEFI NVRAM).
# The settings come from the board's table (tables\*.json, made by tools/build-table.py): for each setting, the UEFI
# variable, offset and size, and the target value. This script reads the raw values; the page (web\app.js) compares
# them with the targets and names them.
#   The table is used when the board matches and the BIOS version is in its list ("exact"). Another BIOS version of the
#   same board is read when every variable keeps the table's size ("size": the layout is very likely the same; checked
#   for 2503 to 2604 on the X870-A). A variable with another size is not read: its settings are not shown.
#   What could not be read goes in "errors" (the window then sends the BIOS data to the developer, Send-Bios.ps1).
#   -Out <file>   the result as JSON (UTF-8); without it the JSON is printed
param([string]$Out = '')

$ErrorActionPreference = 'Stop'
$utf8 = New-Object Text.UTF8Encoding($false)
$errors = New-Object System.Collections.Generic.List[string]
function Get-Safe([string]$What, [scriptblock]$Do) { try { & $Do } catch { $errors.Add("${What}: $($_.Exception.Message)"); $null } }

# ---------- board and BIOS ----------
$board = Get-Safe 'board' { Get-CimInstance Win32_BaseBoard }
$bios = Get-Safe 'bios' { Get-CimInstance Win32_BIOS }
$product = if ($board) { ([string]$board.Product).Trim() } else { '' }
$version = if ($bios) { ([string]$bios.SMBIOSBIOSVersion).Trim() } else { '' }
$maker = if ($board) { ([string]$board.Manufacturer).Trim() } else { '' }
$makers = [ordered]@{ 'ASUSTeK' = 'ASUS'; 'Micro-Star' = 'MSI'; 'Gigabyte' = 'Gigabyte'; 'ASRock' = 'ASRock'; 'Hewlett' = 'HP'; 'Dell' = 'Dell'; 'Lenovo' = 'Lenovo' }
foreach ($k in $makers.Keys) { if ($maker -like "*$k*") { $maker = $makers[$k]; break } }
# Secure Boot: true / false; null where Windows cannot tell (legacy BIOS boot)
$secure = $null
try { $secure = [bool](Confirm-SecureBootUEFI) } catch { }

# ---------- the board's table ----------
$tables = @(foreach ($f in @(Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot 'tables') -Filter '*.json' -File -ErrorAction SilentlyContinue)) {
    try { [IO.File]::ReadAllText($f.FullName, $utf8) | ConvertFrom-Json } catch { $errors.Add("table $($f.Name): $($_.Exception.Message)") }
})
$table = $tables | Where-Object { $_.board -eq $product } | Select-Object -First 1
$match = 'none'
if ($table) { $match = if (@($table.versions) -contains $version) { 'exact' } else { 'size' } }
elseif ($product) { $errors.Add("no table for board '$product' (BIOS $version)") }

# ---------- the settings (UEFI NVRAM) ----------
$data = @{}
$rows = New-Object System.Collections.Generic.List[object]
$missing = 0
if ($table) {
    try {
        . (Join-Path $PSScriptRoot 'Nvram.ps1')
        foreach ($p in $table.vars.PSObject.Properties) {
            $v = $p.Value
            try {
                $b = Read-Nvram ([string]$v.name) ([string]$v.guid)
                # another size: another layout, so the table's offsets do not hold for it
                if ($b.Length -ne [int]$v.size) { $errors.Add("bios $($v.name): size $($b.Length), table $($v.size) (BIOS $version)") }
                else { $data[$p.Name] = $b }
            }
            catch { $errors.Add("bios $($v.name): $($_.Exception.Message)") }
        }
    }
    catch { $errors.Add("nvram: $($_.Exception.Message)") }
    foreach ($r in $table.rows) {
        $b = $data[[string]$r.var]
        $off = [Convert]::ToInt32([string]$r.off, 16); $size = [int]$r.size
        if (-not $b -or $off + $size -gt $b.Length) { $missing++; continue }
        [int64]$raw = 0
        for ($i = $size - 1; $i -ge 0; $i--) { $raw = $raw * 256 + $b[$off + $i] }
        $row = [ordered]@{}
        foreach ($q in $r.PSObject.Properties) { $row[$q.Name] = $q.Value }
        $row['raw'] = $raw
        $rows.Add($row)
    }
}

# ---------- the result ----------
$result = [ordered]@{
    at        = (Get-Date).ToString('s')
    board     = [ordered]@{ maker = $maker; product = $product; rev = $(if ($board) { ([string]$board.Version).Trim() } else { '' }) }
    bios      = [ordered]@{ version = $version; vendor = $(if ($bios) { ([string]$bios.Manufacturer).Trim() } else { '' }); date = $(if ($bios -and $bios.ReleaseDate) { $bios.ReleaseDate.ToString('yyyy-MM-dd') } else { '' }) }
    firmware  = [string]$env:firmware_type
    secureBoot = $secure
    table     = $(if ($table) { [ordered]@{ board = $table.board; versions = @($table.versions); source = $table.source; match = $match; groups = $table.groups } } else { $null })
    rows      = @($rows)
    missing   = $missing
    errors    = @($errors)
}
$json = ConvertTo-Json -InputObject $result -Depth 8 -Compress
if ($Out) { [IO.File]::WriteAllText($Out, $json, $utf8) } else { $json }
