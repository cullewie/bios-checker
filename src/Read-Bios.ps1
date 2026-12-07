# cullewie's BIOS checker: reads this PC's board, BIOS version and BIOS settings. Only reads: nothing is written to
# the firmware. Needs administrator rights (UEFI NVRAM).
# The settings come from the board's table (tables\*.json, made by tools/build-table.py): for each setting, the UEFI
# variable, offset and size, and its option names. This script reads the raw values; the page (web\app.js) names
# them.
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
# a table names the board as WMI gives it ("board"), and other forms the same board is reported in ("aliases")
$table = $tables | Where-Object { -not $_.generic -and ($_.board -eq $product -or @($_.aliases) -contains $product) } | Select-Object -First 1
$match = 'none'
if ($table) { $match = if (@($table.versions) -contains $version) { 'exact' } else { 'size' } }
else {
    if ($product) { $errors.Add("no table for board '$product' (BIOS $version)") }
    # no table of its own: the AMD settings (AGESA variables, the same on every AM5 board seen so far) are read
    $table = $tables | Where-Object { $_.generic } | Select-Object -First 1
    if ($table) { $match = 'generic' }
}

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
                # size 0 (the generic table): any size; a check of the values below stands in for it
                if ([int]$v.size -ne 0 -and $b.Length -ne [int]$v.size) { $errors.Add("bios $($v.name): size $($b.Length), table $($v.size) (BIOS $version)") }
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
    # the generic table on a BIOS whose layout differs: most values are not one of the setting's options
    if ($match -eq 'generic') {
        $named = @($rows | Where-Object { $_['names'] })
        $odd = @($named | Where-Object { -not ($_['names'].PSObject.Properties.Name -contains [string]$_['raw']) })
        if ($named.Count -and $odd.Count * 3 -gt $named.Count) {
            $errors.Add("generic table: $($odd.Count) of $($named.Count) values are not known options; not shown")
            $rows.Clear(); $match = 'generic-bad'
        }
    }
}

# ---------- the result ----------
# built step by step: Windows PowerShell 5.1 throws "Argument types do not match" for an [ordered]@{} literal inside
# $(if ...) in another literal
function New-Map { New-Object System.Collections.Specialized.OrderedDictionary }
$boardInfo = New-Map
$boardInfo['maker'] = $maker; $boardInfo['product'] = $product; $boardInfo['rev'] = ''
if ($board) { $boardInfo['rev'] = ([string]$board.Version).Trim() }
$biosInfo = New-Map
$biosInfo['version'] = $version; $biosInfo['vendor'] = ''; $biosInfo['date'] = ''
if ($bios) {
    $biosInfo['vendor'] = ([string]$bios.Manufacturer).Trim()
    if ($bios.ReleaseDate) { $biosInfo['date'] = ([datetime]$bios.ReleaseDate).ToString('yyyy-MM-dd') }
}
$tableInfo = $null
if ($table) {
    $tableInfo = New-Map
    $tableInfo['board'] = [string]$table.board
    $tableInfo['versions'] = [object[]]@($table.versions)
    $tableInfo['source'] = [string]$table.source
    $tableInfo['match'] = $match
    $tableInfo['groups'] = $table.groups
}
$result = New-Map
$result['at'] = (Get-Date).ToString('s')
$result['board'] = $boardInfo
$result['bios'] = $biosInfo
$result['firmware'] = [string]$env:firmware_type
$result['secureBoot'] = $secure
$result['table'] = $tableInfo
$result['rows'] = [object[]]$rows.ToArray()
$result['missing'] = $missing
$result['errors'] = [object[]]$errors.ToArray()
$json = ConvertTo-Json -InputObject $result -Depth 8 -Compress
if ($Out) { [IO.File]::WriteAllText($Out, $json, $utf8) } else { $json }
