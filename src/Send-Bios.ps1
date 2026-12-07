# cullewie's BIOS checker: sends this PC's BIOS data to the developer, so a table can be made for a board (or a BIOS
# version) the checker does not know yet, and a read error can be fixed. The receiver is the same Cloudflare Worker as
# cullewie's apps' logs (cullewie-s-apps, worker/cullewie-logs.js); it keeps an upload 180 days and only the developer
# can read it back. The upload is listed as kind "apps", session "<pc id>-bios-<time>", release "bios-<manifest>".
# What goes, in one zip:
#   system.txt      board, BIOS version and date, firmware type, CPU, memory, Windows build, the checker's release
#   result.json     what the window showed (Read-Bios.ps1's result: raw values, errors)
#   bios/<name>.hex the BIOS setting variables from UEFI NVRAM, as hex (Nvram.ps1: read only; variables whose names
#                   point to passwords, keys, licenses or the TPM are never read)
#   bios/index.txt  every variable read: name, GUID, attributes, size, error
# The computer name and the user name are replaced with <pc> and <user> before anything leaves the PC.
#   -Result <file>      Read-Bios.ps1's JSON, added as result.json
#   -ResultPath <file>  also gets "ok <id>" or "fail <message>"
#   -Auto               an automatic upload: skipped when C:\ProgramData\Cullewie\no-upload exists
param([string]$Result = '', [string]$ResultPath = '', [switch]$Auto)

$ErrorActionPreference = 'Stop'
$Url = 'https://cullewie-logs.cullewie.workers.dev/upload'
$Root = Join-Path $env:ProgramData 'Cullewie'
$MaxZip = 4MB - 64KB

function Write-Result([string]$Text) {
    Write-Output $Text
    if ($ResultPath) { try { Set-Content -LiteralPath $ResultPath -Value $Text -Encoding UTF8 } catch { } }
}
if ($Auto -and (Test-Path -LiteralPath (Join-Path $Root 'no-upload'))) { Write-Result 'fail turned off (no-upload)'; exit 0 }

try {
    # ---------- what is masked ----------
    $rules = @(foreach ($n in @($env:COMPUTERNAME, $env:USERNAME) | Where-Object { $_ -and $_.Length -ge 3 } | Sort-Object Length -Descending) {
        @{ Re = [regex]::new('(?<![\p{L}\p{N}])' + [regex]::Escape($n) + '(?![\p{L}\p{N}])', 'IgnoreCase'); To = $(if ($n -eq $env:COMPUTERNAME) { '<pc>' } else { '<user>' }) }
    })
    function Hide-Private([string]$Text) { $t = [string]$Text; foreach ($r in $rules) { $t = $r.Re.Replace($t, $r.To) }; $t }

    $items = New-Object System.Collections.Generic.List[object]
    $release = 'bios-unknown'
    try { $release = 'bios-' + (Get-FileHash -LiteralPath (Join-Path $PSScriptRoot 'manifest.json') -Algorithm SHA256).Hash.Substring(0, 12).ToLowerInvariant() } catch { }

    # ---------- the system summary ----------
    $sys = New-Object System.Collections.Generic.List[string]
    function Add-Line([string]$Label, [scriptblock]$Value) { try { $sys.Add(('{0,-12} {1}' -f $Label, ((& $Value) -join ' | '))) } catch { $sys.Add(('{0,-12} error: {1}' -f $Label, $_.Exception.Message)) } }
    Add-Line 'sent' { '{0:yyyy-MM-ddTHH:mm:ss} (local), release {1}' -f (Get-Date), $release }
    Add-Line 'windows' { $o = Get-CimInstance Win32_OperatingSystem; $ubr = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion').UBR; '{0} {1}.{2}' -f $o.Caption, $o.BuildNumber, $ubr }
    Add-Line 'board' { $b = Get-CimInstance Win32_BaseBoard; '{0} {1} (rev {2})' -f $b.Manufacturer, $b.Product, $b.Version }
    Add-Line 'bios' { $b = Get-CimInstance Win32_BIOS; '{0} {1}, released {2:yyyy-MM-dd}, firmware {3}' -f $b.Manufacturer, $b.SMBIOSBIOSVersion, $b.ReleaseDate, $env:firmware_type }
    Add-Line 'cpu' { (Get-CimInstance Win32_Processor | ForEach-Object { $_.Name.Trim() }) }
    Add-Line 'memory' { Get-CimInstance Win32_PhysicalMemory | ForEach-Object { '{0} GB {1} MT/s (configured {2})' -f ($_.Capacity / 1GB), $_.Speed, $_.ConfiguredClockSpeed } }
    $items.Add(@{ Name = 'system.txt'; Text = ($sys -join "`r`n") })
    if ($Result -and (Test-Path -LiteralPath $Result)) { $items.Add(@{ Name = 'result.json'; Text = [IO.File]::ReadAllText($Result, [Text.Encoding]::UTF8) }) }

    # ---------- the BIOS settings (UEFI NVRAM, read only) ----------
    $biosErr = New-Object System.Collections.Generic.List[string]
    try {
        . (Join-Path $PSScriptRoot 'Nvram.ps1')
        $index = New-Object System.Collections.Generic.List[string]
        foreach ($v in @(Get-NvramSetupVars)) {
            $index.Add(("{0}`t{1}`t0x{2:X}`t{3}`t{4}" -f $v.Name, $v.Guid, $v.Attr, $(if ($v.Bytes) { $v.Bytes.Length } else { -1 }), $v.Error))
            if ($v.Bytes) { $items.Add(@{ Name = "bios/$($v.Name).hex"; Text = ([BitConverter]::ToString($v.Bytes) -replace '-', '') }) }
            else { $biosErr.Add("$($v.Name) $($v.Guid): $($v.Error)") }
        }
        $items.Add(@{ Name = 'bios/index.txt'; Text = ("name`tguid`tattributes`tsize`terror`r`n" + ($index -join "`r`n")) })
    }
    catch { $biosErr.Add($_.Exception.Message) }
    if ($biosErr.Count) { $items.Add(@{ Name = 'bios/errors.txt'; Text = ($biosErr -join "`r`n") }) }

    # ---------- the zip ----------
    Add-Type -AssemblyName System.IO.Compression
    $utf8 = New-Object Text.UTF8Encoding($false)
    $ms = New-Object IO.MemoryStream
    $zip = New-Object IO.Compression.ZipArchive $ms, ([IO.Compression.ZipArchiveMode]::Create), $true
    foreach ($it in $items) {
        $w = New-Object IO.StreamWriter ($zip.CreateEntry($it.Name, [IO.Compression.CompressionLevel]::Optimal).Open()), $utf8
        $w.Write((Hide-Private $it.Text)); $w.Dispose()
    }
    $zip.Dispose()
    $bytes = $ms.ToArray(); $ms.Dispose()
    if ($bytes.Length -gt $MaxZip) { throw "the BIOS data is too large ($([int]($bytes.Length / 1KB)) KB)" }

    # ---------- the upload (three tries) ----------
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    # this PC's random id, shared with cullewie's apps: the uploads of one PC list together
    New-Item -ItemType Directory -Force -Path $Root | Out-Null
    $pcFile = Join-Path $Root 'pc-id.txt'
    $pc = if (Test-Path -LiteralPath $pcFile) { ((Get-Content -LiteralPath $pcFile -Raw).Trim() -replace '[^a-f0-9]', '') } else { '' }
    if ($pc.Length -ne 8) { $pc = -join ((1..8) | ForEach-Object { '{0:x}' -f (Get-Random -Maximum 16) }); Set-Content -LiteralPath $pcFile -Value $pc -Encoding ASCII }
    $headers = @{ 'X-Cullewie-Kind' = 'apps'; 'X-Cullewie-Version' = $release; 'X-Cullewie-Session' = "$pc-bios-$(Get-Date -Format 'yyyyMMdd-HHmmss')" }
    $id = $null; $last = ''
    for ($try = 1; $try -le 3 -and -not $id; $try++) {
        try { $id = (Invoke-RestMethod -Uri $Url -Method Post -Body $bytes -ContentType 'application/zip' -Headers $headers -TimeoutSec 120 -UseBasicParsing).id }
        catch { $last = $_.Exception.Message; if ($try -lt 3) { Start-Sleep -Seconds (5 * $try) } }
    }
    if (-not $id) { throw "upload failed: $last" }
    try { Add-Content -LiteralPath (Join-Path $Root 'uploads.txt') -Value ('{0:yyyy-MM-ddTHH:mm:ss} bios {1} {2} KB' -f (Get-Date), $id, [int]($bytes.Length / 1KB)) -Encoding UTF8 } catch { }
    Write-Result "ok $id"
}
catch { Write-Result "fail $($_.Exception.Message)"; exit 1 }
