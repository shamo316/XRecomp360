# Starts XRecomp360 on Windows 11: makes the app's own Linux system the first time, starts the app in it, opens its window, and shows the Windows windows
# that choose files. It works with the PowerShell 5.1 that is part of Windows, so this file has only ASCII letters.
param([switch]$Uninstall)
Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'
$Distro = 'XRecomp360'
$Home360 = Join-Path $env:LOCALAPPDATA 'XRecomp360'
$Linux = Join-Path $Home360 'linux'
$LogFile = Join-Path $Home360 'launcher.log'
$Session = Join-Path $Home360 'window.txt'
$Installed = Join-Path $Home360 'wsl-installed.txt'
# The same Ubuntu that the Mac app uses, from its publisher.
$BaseUrl = 'https://cdimage.ubuntu.com/ubuntu-base/releases/24.04/release/ubuntu-base-24.04.5-base-amd64.tar.gz'
$BaseSha = 'e77b6f10c2590cef872b33ee9f635a0e3fd1f57fb074c0e52b5c7f56147a0c86'
# wsl.exe writes its own messages in UTF-16 unless this is set.
$env:WSL_UTF8 = '1'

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

# Runs wsl.exe and returns its text. Windows PowerShell turns messages of a program into errors, so it goes on during the call.
function Get-Wsl([string[]]$Words) {
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { $text = (& wsl.exe @Words 2>&1 | ForEach-Object { "$_" }) -join "`n"; $code = $LASTEXITCODE } finally { $ErrorActionPreference = $old }
    return New-Object PSObject -Property @{ Code = $code; Text = ($text -replace "`0", '').Trim() }
}
# The same, with the output on the screen while it runs.
function Invoke-Wsl([string[]]$Words) {
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    $script:Heard = ''
    try { & wsl.exe @Words 2>&1 | ForEach-Object { $script:Heard += "$_`n"; Say "  $_" }; return $LASTEXITCODE } finally { $ErrorActionPreference = $old }
}
function Test-Distro {
    $list = Get-Wsl @('--list', '--quiet')
    return ($list.Code -eq 0) -and (@($list.Text -split "`r?`n" | ForEach-Object { $_.Trim() }) -contains $Distro)
}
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

function Get-BootTime { try { return (Get-CimInstance Win32_OperatingSystem).LastBootUpTime } catch { return $null } }

# The part of Windows that runs WSL 2. Returns $null when Windows does not say.
function Test-Platform {
    try { return [int](Get-CimInstance Win32_OptionalFeature -Filter "Name='VirtualMachinePlatform'").InstallState -eq 1 } catch { return $null }
}
# Whether the processor may run a virtual machine. When one runs already, Windows only says that.
function Test-Virtualization {
    try { return [bool]((Get-CimInstance Win32_ComputerSystem).HypervisorPresent -or @(Get-CimInstance Win32_Processor)[0].VirtualizationFirmwareEnabled) } catch { return $true }
}
function Get-VirtualizationHelp {
    return 'Virtualization is turned off in this PC, and WSL needs it. Turn it on in the BIOS: Settings, System, Recovery, Advanced startup, Restart now. ' +
        'Then Troubleshoot, Advanced options, UEFI Firmware Settings. The switch is often under Advanced, CPU configuration, and is called "Intel Virtualization Technology", "VT-x" or "SVM Mode".'
}

function Request-Restart {
    Say ''
    Say 'Please restart Windows now: Start menu, Power, Restart. "Shut down" is not enough. Then open XRecomp360 again. It goes on from here.'
    Read-Host 'Press Enter to close this window' | Out-Null
    exit 0
}

function Install-Wsl {
    Say 'XRecomp360 builds the PS5 program in Linux. For that it uses WSL, a part of Windows from Microsoft, and it is not completely installed yet.'
    if (-not (Test-Answer 'Install it now? Windows asks for your permission, and the PC has to restart once.')) { Stop-WithReason 'WSL was not installed. Start XRecomp360 again when you want to go on.' }
    Say 'Installing WSL. This takes a few minutes, in a second window.'
    # Both in one window, so that Windows asks once. The second line turns on the virtual machine part also when WSL itself is there already.
    $system = Join-Path $env:SystemRoot 'System32'
    $words = "/d /c `"$system\wsl.exe --install --no-distribution & $system\dism.exe /online /enable-feature /featurename:VirtualMachinePlatform /all /norestart`""
    try { $process = Start-Process -FilePath (Join-Path $system 'cmd.exe') -ArgumentList $words -Verb RunAs -Wait -PassThru } catch { Stop-WithReason "Windows did not start the installation: $($_.Exception.Message) Start XRecomp360 again and choose Yes when Windows asks." }
    Say "The installation ended with code $($process.ExitCode)."
    # 3010 means that it is done after a restart.
    if ($null -ne $process.ExitCode -and @(0, 3010) -notcontains $process.ExitCode) { Stop-WithReason 'Windows could not turn on "Virtual Machine Platform". Check for Windows updates, restart, and start XRecomp360 again.' }
    $boot = Get-BootTime
    if ($boot) { [IO.File]::WriteAllText($Installed, $boot.ToUniversalTime().Ticks.ToString()) }
    if (-not (Test-Virtualization)) { Say (Get-VirtualizationHelp) }
    Request-Restart
}

function Install-WslIfMissing {
    $again = Test-Path -LiteralPath $Installed
    if ($again) {
        $boot = Get-BootTime
        # The clock can be set a little between two looks at the same start.
        if ($boot -and [Math]::Abs($boot.ToUniversalTime().Ticks - [long][IO.File]::ReadAllText($Installed)) -lt [TimeSpan]::FromMinutes(2).Ticks) { Say 'WSL is installed, but Windows was not restarted since.'; Request-Restart }
        Remove-Item -LiteralPath $Installed
    }
    # The wsl.exe of Windows itself is there without WSL too. Asked for its version, it waits for a key without a word and answers with success.
    $platform = Test-Platform
    $has = (Test-Path -LiteralPath (Join-Path $env:ProgramFiles 'WSL\wsl.exe')) -or (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Lxss\MSI')
    Say "WSL: $has, Virtual Machine Platform: $platform, virtualization: $(Test-Virtualization)"
    # After an installation it is not asked again only because WSL is in another folder.
    if ((-not $has -and -not $again) -or $platform -eq $false) { Install-Wsl }
    if (-not (Test-Virtualization)) { Stop-WithReason (Get-VirtualizationHelp) }
    $state = Get-Wsl @('--version')
    $first = @($state.Text -split "`n")[0]; Say $first
    if ($first -notmatch '\d+\.\d+\.\d+') { Install-Wsl }
}

function Get-Base {
    $file = Join-Path $Home360 'ubuntu-base.tar.gz'
    if ((Test-Path -LiteralPath $file) -and ((Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -eq $BaseSha)) { return $file }
    Say 'Downloading Ubuntu (30 MB)'
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $ProgressPreference = 'SilentlyContinue'
    for ($try = 1; ; $try++) {
        try { Invoke-WebRequest -UseBasicParsing -Uri $BaseUrl -OutFile $file; break }
        catch { if ($try -ge 3) { Stop-WithReason "Ubuntu could not be downloaded: $($_.Exception.Message) Check the internet connection and start XRecomp360 again." }; Start-Sleep -Seconds (5 * $try) }
    }
    if ((Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -ne $BaseSha) { Remove-Item -LiteralPath $file; Stop-WithReason 'The downloaded Ubuntu is not the expected file, so it was deleted. Start XRecomp360 again.' }
    return $file
}

function Install-Linux {
    if (Test-Distro) { return }
    $base = Get-Base
    New-Item -ItemType Directory -Force -Path $Linux | Out-Null
    $disk = Join-Path $Linux 'ext4.vhdx'
    if (Test-Path -LiteralPath $disk) {
        # An import that failed can leave an empty disk. With the tools in it, it has several GB.
        if ((Get-Item -LiteralPath $disk).Length -gt 1GB) { Stop-WithReason "There is a disk file in $Linux that WSL does not know. Move it away or delete it, then start XRecomp360 again." }
        Remove-Item -LiteralPath $disk
    }
    Say 'Making the Linux system of XRecomp360. Your other Linux systems stay as they are.'
    $code = Invoke-Wsl @('--import', $Distro, $Linux, $base, '--version', '2')
    if ($code -ne 0) {
        Remove-Item -LiteralPath $disk -ErrorAction SilentlyContinue
        $status = Get-Wsl @('--status'); Say $status.Text
        if (-not (Test-Virtualization)) { Stop-WithReason (Get-VirtualizationHelp) }
        # Windows names these codes in every language. The first check can miss a part that is off.
        if ($script:Heard -match 'HCS_E_SERVICE_NOT_AVAILABLE|HCS_E_HYPERV_NOT_INSTALLED|WSL_E_VIRTUAL_MACHINE_PLATFORM_REQUIRED|WSL_E_WSL_OPTIONAL_COMPONENT_REQUIRED') { Install-Wsl }
        Stop-WithReason "Windows could not make the Linux system (code $code). Restart Windows and start XRecomp360 again. If this comes again, send the log."
    }
    Remove-Item -LiteralPath $base -ErrorAction SilentlyContinue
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

function Start-Server([string]$Key, [string]$Listen) {
    $port = Get-FreePort
    # The key goes through an environment variable, because every program on the PC can see the words of a command.
    $env:XR_KEY = $Key; $env:WSLENV = 'XR_KEY'
    $words = "-d $Distro -u root --cd / -- sh -c `"exec python3 /opt/xrecomp360/app/engine/server.py $port $Listen >> /var/lib/xrecomp360/logs/server.log 2>&1`""
    $process = Start-Process -FilePath 'wsl.exe' -ArgumentList $words -NoNewWindow -PassThru
    $null = $process.Handle   # keeps the exit code readable
    $hosts = @('127.0.0.1', 'localhost')
    if ($Listen -eq '0.0.0.0') { $hosts = @((Get-Wsl @('-d', $Distro, '-u', 'root', '--', 'hostname', '-I')).Text -split '\s+' | Where-Object { $_ -match '^\d+(\.\d+){3}$' }) }
    $until = (Get-Date).AddSeconds(25)
    while ((Get-Date) -lt $until -and -not $process.HasExited) {
        foreach ($name in $hosts) {
            try { $null = Send-Request "http://${name}:$port" $Key 'windows/hello' @{} 3; return New-Object PSObject -Property @{ Process = $process; Address = "http://${name}:$port" } } catch { }
        }
        Start-Sleep -Milliseconds 400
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
            $dialog.Filter = if ($Request.kind -eq 'log') { 'Game logs (*.log;*.log.*;*.txt)|*.log;*.log.*;*.txt|All files (*.*)|*.*' } else { 'Xbox 360 games (*.iso;*.xiso)|*.iso;*.xiso|All files, for packages (*.*)|*.*' }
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
    Say 'This removes the Linux system of XRecomp360 with its tools, projects and logs. Finished .pkg files and your games stay.'
    if (-not (Test-Answer 'Remove it?')) { return }
    if (Test-Distro) { $null = Invoke-Wsl @('--unregister', $Distro) }
    Remove-Item -LiteralPath $Home360 -Recurse -Force -ErrorAction SilentlyContinue
    Write-Host 'It is removed. You can delete the folder of the app now.'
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
    $app = Split-Path -Parent $MyInvocation.MyCommand.Path
    $versionFile = Join-Path $app 'VERSION'
    if (-not (Test-Path -LiteralPath $versionFile)) { Stop-WithReason 'Files of XRecomp360 are missing. Unpack the whole zip file into a folder first, then start XRecomp360 there.' }
    Say "XRecomp360 $([IO.File]::ReadAllText($versionFile).Trim()) for Windows"
    Test-Pc
    Install-WslIfMissing
    Install-Linux
    Say 'Starting Linux'
    # --cd gives Linux the folder, so that no letter in its name needs a special treatment.
    $code = Invoke-Wsl @('-d', $Distro, '-u', 'root', '--cd', $app, '--', 'sh', './linux/bootstrap.sh')
    if ($code -ne 0) { Stop-WithReason "The Linux system did not start (code $code). The lines above say more." }
    $random = New-Object byte[] 24
    $source = [Security.Cryptography.RandomNumberGenerator]::Create(); $source.GetBytes($random); $source.Dispose()
    $key = ([BitConverter]::ToString($random) -replace '-', '').ToLower()
    $server = Start-Server $key '127.0.0.1'
    if ($null -eq $server) { Say 'Windows does not reach Linux as localhost. Trying the address of Linux.'; $server = Start-Server $key '0.0.0.0' }
    if ($null -eq $server) { Stop-WithReason 'The app did not start in Linux, or Windows could not reach it. A firewall or VPN program can be the reason.' }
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
        catch { $misses++; if ($misses -ge 20) { Stop-WithReason "The app in Linux does not answer anymore: $($_.Exception.Message)" }; Start-Sleep -Seconds 2; continue }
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
    Stop-WithReason "The app in Linux ended (code $($server.Process.ExitCode))."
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
