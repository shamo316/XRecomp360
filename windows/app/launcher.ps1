# Starts XRecomp360 on Windows 11: starts the app's own program, opens its window, and shows the Windows windows that choose files. The program runs
# with the Python that comes with the app. In a version without it, it runs in a Linux system, which linux\wsl.ps1 makes. It works with the PowerShell 5.1 that is part of Windows, so this file has only ASCII letters.
param([switch]$Uninstall)
Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'
$Distro = 'XRecomp360'
$Home360 = Join-Path $env:LOCALAPPDATA 'XRecomp360'
$Linux = Join-Path $Home360 'linux'
$LogFile = Join-Path $Home360 'launcher.log'
$Session = Join-Path $Home360 'window.txt'
$Installed = Join-Path $Home360 'wsl-installed.txt'
$App = Split-Path -Parent $MyInvocation.MyCommand.Path
$Python = Join-Path $App 'python\python.exe'
$Native = Test-Path -LiteralPath $Python
if (-not $Native -and (Test-Path -LiteralPath (Join-Path $App 'linux\wsl.ps1'))) { . ([scriptblock]::Create([IO.File]::ReadAllText((Join-Path $App 'linux\wsl.ps1')))) }

function Clean([string]$Text) {
    # The log can be sent to someone, so it does not name the person.
    if ($env:USERNAME -and $env:USERNAME.Length -gt 1) { $Text = $Text -replace [regex]::Escape($env:USERNAME), '<user>' }
    return $Text
}
function Say([string]$Text) {
    Write-Host $Text
    try { Add-Content -LiteralPath $LogFile -Encoding UTF8 -Value ((Get-Date).ToString('s') + ' ' + (Clean $Text)) } catch { }
}
function Stop-WithReason([string]$Text) { throw [System.InvalidOperationException]$Text }

function Test-Answer([string]$Question) {
    $answer = Read-Host "$Question [Y/N]"
    return $answer -match '^\s*[yY]'
}

function Test-Pc {
    $version = [Environment]::OSVersion.Version
    Say "Windows $version, PowerShell $($PSVersionTable.PSVersion)"
    if (-not [Environment]::Is64BitOperatingSystem -or $env:PROCESSOR_ARCHITECTURE -eq 'ARM64' -or $env:PROCESSOR_ARCHITEW6432 -eq 'ARM64') { Stop-WithReason 'XRecomp360 needs a 64-bit PC with an Intel or AMD processor.' }
    if ($version.Build -lt 19041) { Stop-WithReason 'XRecomp360 needs Windows 11, or Windows 10 from version 2004.' }
}

function Get-FreePort {
    $listener = New-Object System.Net.Sockets.TcpListener ([Net.IPAddress]::Loopback, 0)
    $listener.Start(); $port = $listener.LocalEndpoint.Port; $listener.Stop()
    return $port
}

function Send-Request([string]$Address, [string]$Key, [string]$Path, $Body, [int]$Seconds) {
    # HttpWebRequest and not Invoke-RestMethod, which reads UTF-8 wrongly in PowerShell 5.1.
    $request = [Net.HttpWebRequest]::Create("$Address/api/$Path")
    $request.Proxy = $null; $request.Timeout = $Seconds * 1000; $request.ReadWriteTimeout = $Seconds * 1000; $request.Headers.Add('X-Key', $Key)
    if ($null -ne $Body) {
        $bytes = [Text.Encoding]::UTF8.GetBytes((ConvertTo-Json -InputObject $Body -Compress))
        $request.Method = 'POST'; $request.ContentType = 'application/json'; $request.ContentLength = $bytes.Length
        $stream = $request.GetRequestStream(); $stream.Write($bytes, 0, $bytes.Length); $stream.Close()
    }
    $response = $request.GetResponse()
    try { $reader = New-Object IO.StreamReader ($response.GetResponseStream(), [Text.Encoding]::UTF8); return ConvertFrom-Json $reader.ReadToEnd() } finally { $response.Close() }
}

function Start-NativeServer([string]$Key) {
    $port = Get-FreePort
    # The key goes through an environment variable, because every program on the PC can see the words of a command.
    $env:XR_KEY = $Key
    $program = Join-Path $App 'engine\server.py'
    $process = Start-Process -FilePath $Python -ArgumentList "-X utf8 `"$program`" $port 127.0.0.1" -WorkingDirectory $Home360 -NoNewWindow -PassThru
    $null = $process.Handle   # keeps the exit code readable
    $address = "http://127.0.0.1:$port"
    # A virus scanner can look at every file at the first start.
    $until = (Get-Date).AddSeconds(90)
    while ((Get-Date) -lt $until -and -not $process.HasExited) {
        try { $null = Send-Request $address $Key 'windows/hello' @{} 5; return New-Object PSObject -Property @{ Process = $process; Address = $address } } catch { }
        Start-Sleep -Milliseconds 300
    }
    if (-not $process.HasExited) { $process.Kill() }
    return $null
}

function Open-Window([string]$Url) {
    # Edge is part of Windows 11 and can show a page as a window of its own.
    foreach ($folder in @(${env:ProgramFiles(x86)}, $env:ProgramFiles)) {
        if (-not $folder) { continue }
        $edge = Join-Path $folder 'Microsoft\Edge\Application\msedge.exe'
        if (Test-Path -LiteralPath $edge) { Start-Process -FilePath $edge -ArgumentList "--app=$Url"; return }
    }
    Start-Process $Url
}

function Show-Chooser($Request) {
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    # Windows shows the chooser behind the app's window unless it belongs to a window that is in front.
    $owner = New-Object System.Windows.Forms.Form
    $owner.TopMost = $true; $owner.ShowInTaskbar = $false; $owner.Opacity = 0; $owner.StartPosition = 'CenterScreen'; $owner.Size = New-Object System.Drawing.Size (1, 1)
    $owner.Show(); $owner.Activate()
    try {
        if ($Request.kind -eq 'folder') {
            $dialog = New-Object System.Windows.Forms.FolderBrowserDialog
            $dialog.Description = $Request.title
            if ($dialog.ShowDialog($owner) -eq 'OK') { return , @($dialog.SelectedPath) }
        } else {
            $dialog = New-Object System.Windows.Forms.OpenFileDialog
            $dialog.Title = $Request.title; $dialog.Multiselect = ($Request.kind -eq 'files')
            $dialog.Filter = if ($Request.kind -eq 'log') { 'Game logs (*.log;*.txt)|*.log;*.txt|All files (*.*)|*.*' } else { 'Xbox 360 games (*.iso;*.xiso)|*.iso;*.xiso|All files, for packages (*.*)|*.*' }
            if ($dialog.ShowDialog($owner) -eq 'OK') { return , @($dialog.FileNames) }
        }
        return , @()
    } finally { $owner.Close(); $owner.Dispose() }
}

function Get-Space {
    $words = ''
    try {
        $free = (New-Object IO.DriveInfo ([IO.Path]::GetPathRoot($Linux))).AvailableFreeSpace
        $words = "free=$free"
        $disk = Join-Path $Linux 'ext4.vhdx'
        if (Test-Path -LiteralPath $disk) { $words += "&disk=$((Get-Item -LiteralPath $disk).Length)" }
    } catch { }
    return $words
}

function Remove-All {
    Say 'This removes the tools, projects and logs of XRecomp360 from this PC, with Packwright if the setup installed it. Finished .pkg files and your games stay.'
    if (-not (Test-Answer 'Remove it?')) { return }
    if (-not $Native) { if (Test-Distro) { $null = Invoke-Wsl @('--unregister', $Distro) } }
    $packwright = Join-Path $Home360 'tools\pkg-tools\packwright\unins000.exe'
    if (Test-Path -LiteralPath $packwright) { Start-Process -FilePath $packwright -ArgumentList '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART' -Wait }
    # cmd.exe also deletes folders whose path is too long for PowerShell 5.1.
    & cmd.exe /d /c rd /s /q "\\?\$Home360"
    if (Test-Path -LiteralPath $Home360) { Write-Host "Some files are still in use. Restart Windows, then delete the folder $Home360 yourself." }
    else { Write-Host 'It is removed. You can delete the folder of the app now.' }
    Read-Host 'Press Enter to close this window' | Out-Null
}

New-Item -ItemType Directory -Force -Path $Home360 | Out-Null
$once = New-Object System.Threading.Mutex ($false, 'Local\XRecomp360')
$owns = $false
try { $owns = $once.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $owns = $true }
if (-not $owns) {
    if (Test-Path -LiteralPath $Session) { Write-Host 'XRecomp360 runs already. Its window opens again.'; Open-Window ([IO.File]::ReadAllText($Session)) } else { Write-Host 'XRecomp360 is starting already in another window.' }
    Start-Sleep -Seconds 3
    exit 0
}
$server = $null
try {
    if ($Uninstall) { Remove-All; exit 0 }
    if ((Test-Path -LiteralPath $LogFile) -and (Get-Item -LiteralPath $LogFile).Length -gt 1MB) { Remove-Item -LiteralPath $LogFile }
    $versionFile = Join-Path $App 'VERSION'
    if (-not (Test-Path -LiteralPath $versionFile) -or -not ($Native -or (Get-Command Install-Linux -ErrorAction SilentlyContinue))) { Stop-WithReason 'Files of XRecomp360 are missing. Unpack the whole zip file into a folder first, then start XRecomp360 there.' }
    Say "XRecomp360 $([IO.File]::ReadAllText($versionFile).Trim()) for Windows"
    Test-Pc
    if ($Native) {
        # Windows marks what came from the internet. Without the mark it does not ask again for each program of the app.
        Get-ChildItem -LiteralPath $App -Recurse -File | Unblock-File -ErrorAction SilentlyContinue
        Say 'Starting'
    } else { Start-Linux }
    $random = New-Object byte[] 24
    $source = [Security.Cryptography.RandomNumberGenerator]::Create(); $source.GetBytes($random); $source.Dispose()
    $key = ([BitConverter]::ToString($random) -replace '-', '').ToLower()
    $server = if ($Native) { Start-NativeServer $key } else { Start-LinuxServer $key }
    if ($null -eq $server) { Stop-WithReason 'The program of XRecomp360 did not start, or this window could not reach it. A virus scanner, firewall or VPN program can be the reason.' }
    $documents = [Environment]::GetFolderPath('MyDocuments')
    # OneDrive often holds Documents, and would then send every package to the internet.
    if (-not $documents -or $documents -match 'OneDrive') { $documents = $env:USERPROFILE }
    $null = Send-Request $server.Address $key 'windows/hello' @{ output = (Join-Path $documents 'XRecomp360'); log = $LogFile } 30
    $url = "$($server.Address)/#$key"
    [IO.File]::WriteAllText($Session, $url)
    Open-Window $url
    Say 'XRecomp360 is open. Keep this black window open while it works. Closing it stops XRecomp360, and it goes on later where it was.'
    Write-Host 'If you closed the other window, start XRecomp360 again to get it back.'
    Add-Type -Namespace XRecomp360 -Name Power -MemberDefinition '[DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint flags);'
    $busy = $false; $misses = 0
    while (-not $server.Process.HasExited) {
        try { $next = Send-Request $server.Address $key "windows/next?$(Get-Space)" $null 30; $null = $next.busy; $misses = 0 }
        catch { $misses++; if ($misses -ge 20) { Stop-WithReason "The program of XRecomp360 does not answer anymore: $($_.Exception.Message)" }; Start-Sleep -Seconds 2; continue }
        if ($next.busy -ne $busy) {
            # Keeps the PC awake while it works: ES_CONTINUOUS, with ES_SYSTEM_REQUIRED. The screen may still turn off.
            $busy = $next.busy
            $flags = if ($busy) { [uint32]2147483649 } else { [uint32]2147483648 }
            $null = [XRecomp360.Power]::SetThreadExecutionState($flags)
        }
        if ($null -eq $next.request) { continue }
        $paths = @()
        try {
            if ($next.request.kind -eq 'open') { Start-Process -FilePath 'explorer.exe' -ArgumentList "`"$($next.request.path)`"" }
            else { $paths = Show-Chooser $next.request }
        } catch { Say "The window could not be shown: $($_.Exception.Message)" }
        for ($try = 1; $try -le 3; $try++) {
            try { $null = Send-Request $server.Address $key 'windows/answer' @{ id = $next.request.id; paths = @($paths) } 30; break } catch { Start-Sleep -Seconds 1 }
        }
    }
    Stop-WithReason "The program of XRecomp360 ended (code $($server.Process.ExitCode))."
} catch {
    Say ''
    Say "XRecomp360 stopped: $($_.Exception.Message)"
    if ($_.Exception -isnot [System.InvalidOperationException]) { Say "$($_.InvocationInfo.PositionMessage)" }
    Say "The log of this window is $LogFile"
    exit 1
} finally {
    Remove-Item -LiteralPath $Session -ErrorAction SilentlyContinue
    if ($null -ne $server -and -not $server.Process.HasExited) { $server.Process.Kill() }
    if ($owns) { $once.ReleaseMutex() }
}
