# cullewie's BIOS checker: the window. WebView2 (the Edge engine in Windows 11) draws web\index.html; this script reads
# the BIOS (Read-Bios.ps1, in its own hidden PowerShell) and sends the result to the page, and sends the BIOS data to
# the developer when the page asks (Send-Bios.ps1). Messages are JSON both ways (postMessage). Run as administrator:
# the BIOS settings live in UEFI NVRAM, which only an administrator can read.
param([string]$Folder = '')

$ps = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
if (-not $Folder) { $Folder = Join-Path $PSScriptRoot 'web' }

try {
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
# its own taskbar button with the logo, not one grouped under PowerShell (set before the window exists)
try {
    Add-Type -Namespace Cullewie -Name BiosShell -MemberDefinition '[DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string id);'
    [void][Cullewie.BiosShell]::SetCurrentProcessExplicitAppUserModelID('Cullewie.BiosChecker')
}
catch { }
$wv2 = Join-Path $PSScriptRoot 'WebView2'
Add-Type -Path (Join-Path $wv2 'Microsoft.Web.WebView2.Core.dll')
Add-Type -Path (Join-Path $wv2 'Microsoft.Web.WebView2.Wpf.dll')
[Microsoft.Web.WebView2.Core.CoreWebView2Environment]::SetLoaderDllFolderPath($wv2)
$ErrorActionPreference = 'Continue'

$win = New-Object Windows.Window
$win.Title = "cullewie's BIOS checker"; $win.Width = 1000; $win.Height = 680
$win.WindowStyle = 'None'; $win.ResizeMode = 'CanMinimize'; $win.WindowStartupLocation = 'CenterScreen'
$win.Background = New-Object Windows.Media.SolidColorBrush ([Windows.Media.Color]::FromRgb(9, 9, 10))
$ico = Join-Path $Folder 'cullewie.ico'
if (Test-Path -LiteralPath $ico) { try { $win.Icon = (New-Object Windows.Media.Imaging.IconBitmapDecoder ([Uri]$ico), ([Windows.Media.Imaging.BitmapCreateOptions]::None), ([Windows.Media.Imaging.BitmapCacheOption]::OnLoad)).Frames[0] } catch { } }
$wv = New-Object Microsoft.Web.WebView2.Wpf.WebView2
$cp = New-Object Microsoft.Web.WebView2.Wpf.CoreWebView2CreationProperties
$cp.UserDataFolder = Join-Path $env:LOCALAPPDATA 'cullewie\WebView2-bios'
$wv.CreationProperties = $cp
$wv.DefaultBackgroundColor = [Drawing.Color]::FromArgb(255, 9, 9, 10)
$win.Content = $wv

function Send-Page($Message) {
    try { $wv.CoreWebView2.PostWebMessageAsJson((ConvertTo-Json -InputObject $Message -Depth 6 -Compress)) } catch { }
}
function Start-Hidden([string]$File, [string[]]$Arguments) {
    Start-Process -FilePath $ps -ArgumentList (@('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$File`"") + $Arguments) -WindowStyle Hidden -PassThru
}

# ---------- reading ----------
# the result file is kept until the next read: Send-Bios.ps1 adds it to the upload (result.json)
$script:Reader = $null; $script:Last = ''
$script:ReadTimer = New-Object Windows.Threading.DispatcherTimer
$script:ReadTimer.Interval = [TimeSpan]::FromMilliseconds(300)
$script:ReadTimer.Add_Tick({
    if (-not $script:Reader.Process.HasExited) { return }
    $script:ReadTimer.Stop()
    $json = ''
    try { $json = [IO.File]::ReadAllText($script:Reader.Out, [Text.Encoding]::UTF8).Trim() } catch { }
    if ($script:Last -and $script:Last -ne $script:Reader.Out) { Remove-Item -LiteralPath $script:Last -Force -ErrorAction SilentlyContinue }
    $script:Last = $script:Reader.Out; $script:Reader = $null
    if (-not $json.StartsWith('{')) { $json = 'null' }
    try { $wv.CoreWebView2.PostWebMessageAsJson('{"type":"result","data":' + $json + '}') } catch { }
})
function Start-Read {
    if ($script:Reader) { return }
    $out = Join-Path $env:TEMP ('cullewie-bios-' + [guid]::NewGuid().ToString('N') + '.json')
    $script:Reader = @{ Process = (Start-Hidden (Join-Path $PSScriptRoot 'Read-Bios.ps1') @('-Out', "`"$out`"")); Out = $out }
    $script:ReadTimer.Start()
}

# ---------- sending ----------
$script:Sender = $null
$script:SendTimer = New-Object Windows.Threading.DispatcherTimer
$script:SendTimer.Interval = [TimeSpan]::FromMilliseconds(500)
$script:SendTimer.Add_Tick({
    if (-not $script:Sender.Process.HasExited) { return }
    $script:SendTimer.Stop()
    $r = ''
    try { $r = ([IO.File]::ReadAllText($script:Sender.Out, [Text.Encoding]::UTF8)).Trim() } catch { }
    Remove-Item -LiteralPath $script:Sender.Out -Force -ErrorAction SilentlyContinue
    $script:Sender = $null
    if ($r -match '^ok (.+)$') { Send-Page @{ type = 'sent'; ok = $true; id = $Matches[1] } }
    elseif ($r -match 'no-upload') { Send-Page @{ type = 'sent'; ok = $false; off = $true } }
    else { Send-Page @{ type = 'sent'; ok = $false; error = ($r -replace '^fail ', '') } }
})
function Start-Send([bool]$Auto) {
    if ($script:Sender) { return }
    $out = Join-Path $env:TEMP ('cullewie-bios-send-' + [guid]::NewGuid().ToString('N') + '.txt')
    $a = @('-ResultPath', "`"$out`"")
    if ($script:Last -and (Test-Path -LiteralPath $script:Last)) { $a += @('-Result', "`"$($script:Last)`"") }
    if ($Auto) { $a += '-Auto' }
    $script:Sender = @{ Process = (Start-Hidden (Join-Path $PSScriptRoot 'Send-Bios.ps1') $a); Out = $out }
    $script:SendTimer.Start()
}

# the page's files, read once here and served from this process: the folder is readable only by administrators and
# SYSTEM, and WebView2's own processes run sandboxed, so a folder mapping could not read it
# no-store: WebView2 keeps its cache between runs; a new release's page must never show an old file
$script:WebFiles = @{}
Get-ChildItem -LiteralPath $Folder -File | ForEach-Object { $script:WebFiles[$_.Name.ToLowerInvariant()] = [IO.File]::ReadAllBytes($_.FullName) }
$wv.Add_CoreWebView2InitializationCompleted({ param($s, $e)
    if (-not $e.IsSuccess) { $script:NoWebView = $true; $win.Close(); return }
    $c = $wv.CoreWebView2
    $c.Settings.AreDevToolsEnabled = $false; $c.Settings.IsStatusBarEnabled = $false; $c.Settings.AreDefaultContextMenusEnabled = $false
    $c.Settings.IsZoomControlEnabled = $false; $c.Settings.AreBrowserAcceleratorKeysEnabled = $false
    $c.AddWebResourceRequestedFilter('https://bios.cullewie/*', [Microsoft.Web.WebView2.Core.CoreWebView2WebResourceContext]::All)
    $c.Add_WebResourceRequested({ param($s2, $a)
        $name = ([Uri]$a.Request.Uri).AbsolutePath.TrimStart('/').ToLowerInvariant()
        $bytes = $script:WebFiles[$name]
        if ($bytes) {
            $type = switch ([IO.Path]::GetExtension($name)) { '.html' { 'text/html; charset=utf-8' } '.js' { 'text/javascript; charset=utf-8' } '.ico' { 'image/x-icon' } default { 'application/octet-stream' } }
            $a.Response = $s2.Environment.CreateWebResourceResponse((New-Object IO.MemoryStream (, $bytes)), 200, 'OK', "Content-Type: $type`r`nCache-Control: no-store")
        }
        else { $a.Response = $s2.Environment.CreateWebResourceResponse($null, 404, 'Not Found', '') }
    })
    # links open in the default browser, never inside the window
    $c.Add_NewWindowRequested({ param($s2, $a) $a.Handled = $true; if ($a.Uri -like 'https://*') { Start-Process $a.Uri } })
    $c.Add_WebMessageReceived({ param($s2, $m)
        $msg = $null; try { $msg = $m.WebMessageAsJson | ConvertFrom-Json } catch { return }
        try {
            switch ($msg.cmd) {
                'hello' { Start-Read }
                'read' { Start-Read }
                'send' { Start-Send ([bool]$msg.auto) }
                'close' { $win.Close() }
                'min' { $win.WindowState = 'Minimized' }
                'drag' { try { $win.DragMove() } catch { } }
            }
        }
        catch { }
    })
    $c.Navigate('https://bios.cullewie/index.html')
})
$win.Add_Loaded({ [void]$wv.EnsureCoreWebView2Async($null) })
$win.Add_ContentRendered({ $win.Topmost = $true; $win.Activate(); $win.Topmost = $false })
[void]$win.ShowDialog()
if ($script:Last) { Remove-Item -LiteralPath $script:Last -Force -ErrorAction SilentlyContinue }
if ($script:NoWebView) { throw 'WebView2 did not start' }
}
catch {
    # no window (WebView2 missing): the result in a console, so the check still works
    Write-Host "The window did not open: $($_.Exception.Message)" -ForegroundColor Yellow
    & $ps -NoLogo -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'Read-Bios.ps1')
}
