[CmdletBinding()]
param()

# cullewie's BIOS checker: one command, as administrator.
#  1. Downloads this repo's files (folder src) from a pinned commit into C:\ProgramData\Cullewie\BiosChecker (a folder
#     only administrators and SYSTEM can write): manifest.json, checked against the pin, then every file it lists, each
#     checked against the manifest's SHA-256 and size. Everything is downloaded into a stage folder first; the old
#     files are replaced only when all match.
#  2. Adds the Start menu entry "cullewie's BIOS checker" (it opens the window as administrator).
#  3. Opens the window.
& {
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$previousSecurityProtocol = [Net.ServicePointManager]::SecurityProtocol
$Repository = 'cullewie/bios-checker'
$PayloadCommit = '1f5a0ae20afb82b3e7ec14375ec546baad0ed95a'
$ManifestSha256 = 'a681824f35f5a33f616203f52df6af28e93109b41402ab7fa449204738436f4d'
$RawRoot = 'https://raw.githubusercontent.com/' + $Repository + '/' + $PayloadCommit + '/src'
$stage = $null

try {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    if (-not (New-Object Security.Principal.WindowsPrincipal($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw 'Open PowerShell with Run as administrator, then run the one-line command again.'
    }
    if (-not [Environment]::Is64BitOperatingSystem -or -not [Environment]::Is64BitProcess) { throw 'Use 64-bit PowerShell on 64-bit Windows.' }
    if ($PayloadCommit -notmatch '^[0-9a-f]{40}$' -or $PayloadCommit -match '^0+$' -or $ManifestSha256 -notmatch '^[0-9a-f]{64}$' -or $ManifestSha256 -match '^0+$') {
        throw 'The bootstrap pins have not been configured.'
    }
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

    # the checker's own folder: owned by Administrators, only SYSTEM and Administrators inside
    $dir = Join-Path $env:ProgramData 'Cullewie\BiosChecker'
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $icacls = Join-Path $env:SystemRoot 'System32\icacls.exe'
    & $icacls $dir '/setowner' '*S-1-5-32-544' '/T' '/C' '/Q' | Out-Null
    & $icacls $dir '/inheritance:r' '/grant:r' '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Could not restrict directory permissions: $dir" }

    $stage = Join-Path $dir ('stage-' + [Guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Force -Path $stage | Out-Null
    $manifestPath = Join-Path $stage 'manifest.json'
    Invoke-WebRequest -Uri ($RawRoot + '/manifest.json') -UseBasicParsing -OutFile $manifestPath -TimeoutSec 60
    if ((Get-FileHash -LiteralPath $manifestPath -Algorithm SHA256).Hash -ne $ManifestSha256.ToUpperInvariant()) { throw 'manifest.json SHA-256 did not match the bootstrap pin.' }
    $manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
    if ($manifest.schemaVersion -ne 1 -or -not @($manifest.files).Count) { throw 'Unsupported manifest.' }
    $stagePrefix = [IO.Path]::GetFullPath($stage).TrimEnd('\') + '\'
    foreach ($entry in $manifest.files) {
        $rel = [string]$entry.path
        if (-not $rel -or [IO.Path]::IsPathRooted($rel) -or $rel -match '(^|/)\.\.(/|$)' -or $rel.Contains(':') -or $rel.Contains('\')) { throw "Unsafe manifest path: $rel" }
        if ([string]$entry.sha256 -notmatch '^[0-9a-fA-F]{64}$') { throw "Invalid file metadata in manifest: $rel" }
        $dest = [IO.Path]::GetFullPath((Join-Path $stage ($rel -replace '/', '\')))
        if (-not $dest.StartsWith($stagePrefix, [StringComparison]::OrdinalIgnoreCase)) { throw "Manifest path escapes the folder: $rel" }
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dest) | Out-Null
        $url = $RawRoot + '/' + ((($rel -split '/') | ForEach-Object { [Uri]::EscapeDataString($_) }) -join '/')
        Invoke-WebRequest -Uri $url -UseBasicParsing -OutFile $dest -TimeoutSec 120
        if ((Get-Item -LiteralPath $dest).Length -ne [int64]$entry.size) { throw "File size mismatch: $rel" }
        if ((Get-FileHash -LiteralPath $dest -Algorithm SHA256).Hash -ne ([string]$entry.sha256).ToUpperInvariant()) { throw "SHA-256 mismatch: $rel" }
    }
    # an open checker window holds its WebView2 DLLs: every PowerShell running a file of this folder closes first
    $users = @(Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe' OR Name = 'pwsh.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -and $_.CommandLine.IndexOf($dir, [StringComparison]::OrdinalIgnoreCase) -ge 0 })
    foreach ($u in $users) { Stop-Process -Id $u.ProcessId -Force -ErrorAction SilentlyContinue }
    foreach ($u in $users) { Wait-Process -Id $u.ProcessId -Timeout 15 -ErrorAction SilentlyContinue }
    # in place: every old file goes (the folder holds only the checker), the stage folder stays until it is moved
    foreach ($try in 1..5) {
        Get-ChildItem -LiteralPath $dir -Force | Where-Object { $_.FullName -ne $stage } | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
        $left = @(Get-ChildItem -LiteralPath $dir -Force | Where-Object { $_.FullName -ne $stage })
        if (-not $left) { break }
        Start-Sleep -Seconds 2
    }
    if ($left) { throw "A program still uses $(($left | ForEach-Object Name) -join ', ') in $dir. Close cullewie's BIOS checker (or restart the PC), then run the command again." }
    Get-ChildItem -LiteralPath $stage | Move-Item -Destination $dir -Force
    Remove-Item -LiteralPath $stage -Recurse -Force; $stage = $null

    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $checker = Join-Path $dir 'Checker.ps1'
    # the Start menu entry: the window, as administrator (UEFI NVRAM needs it)
    try {
        # the icon goes where Explorer can read it (Explorer runs without administrator rights)
        $iconDir = Join-Path $env:ProgramFiles 'cullewie'
        New-Item -ItemType Directory -Force -Path $iconDir | Out-Null
        $ico = Join-Path $iconDir 'cullewie-bios.ico'
        Copy-Item -LiteralPath (Join-Path $dir 'web\cullewie.ico') -Destination $ico -Force
        $lnk = Join-Path $env:ProgramData "Microsoft\Windows\Start Menu\Programs\cullewie's BIOS checker.lnk"
        $s = (New-Object -ComObject WScript.Shell).CreateShortcut($lnk)
        $s.TargetPath = $ps
        $s.Arguments = "-NoLogo -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$checker`""
        $s.IconLocation = "$ico,0"; $s.Description = "cullewie's BIOS checker"; $s.WindowStyle = 7
        $s.Save()
        # "Run as administrator" (the shell link's SLDF_RUNAS_USER flag)
        $bytes = [IO.File]::ReadAllBytes($lnk); $bytes[0x15] = $bytes[0x15] -bor 0x20; [IO.File]::WriteAllBytes($lnk, $bytes)
    }
    catch { Write-Host "Start menu entry not made: $($_.Exception.Message)" -ForegroundColor Yellow }

    Write-Host "Verified BIOS checker release: $($PayloadCommit.Substring(0, 12))." -ForegroundColor Green
    Start-Process -FilePath $ps -ArgumentList @('-NoLogo', '-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', "`"$checker`"") -WindowStyle Hidden
    Write-Host 'The BIOS checker window is open. This PowerShell window closes now.' -ForegroundColor Green
    Start-Sleep -Seconds 2
    [Environment]::Exit(0)
}
catch {
    Write-Host "Stopped: $($_.Exception.Message)" -ForegroundColor Red
    if ($stage) { Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue }
}
finally {
    [Net.ServicePointManager]::SecurityProtocol = $previousSecurityProtocol
}
}
