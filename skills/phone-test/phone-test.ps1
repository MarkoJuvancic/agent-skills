<#
.SYNOPSIS
  Manual testing of a local web application on an Android phone: starts the server, connects the phone over adb, takes screenshots on request.

.DESCRIPTION
  Shared by all solutions. Each solution describes its server in .agents/phone-test.json or .claude/phone-test.json (the first one found):
    project       server project, relative to the source folder (required)
    ports         ports on localhost; the first one is opened on the phone (required)
    healthPath    path that returns 200 when the server works (default /)
    sourceFolder  absolute folder with the sources, if not the solution folder (e.g. a worktree)
    environment   environment variables for the server; no passwords
  The phone opens http://localhost:<port>; adb forwards the port to this computer, so no certificate is needed.
  Requires: winget install --exact Genymobile.scrcpy (contains adb).

  Actions: Start, Connect (repairs the connection), Shot (WHOLE screen, only on the tester's request), Mirror (scrcpy window),
  Pair (Wi-Fi, once: -PairAddress <ip:port> -PairCode <code>), Status, Stop. Shot, Mirror and Pair need no configuration.

.EXAMPLE
  phone-test.ps1 Start -Solution C:\Users\me\source\repos\app -Path /orders
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)][ValidateSet('Start', 'Connect', 'Shot', 'Mirror', 'Pair', 'Status', 'Stop')][string]$Action = 'Status',
    [string]$Solution = (Get-Location).Path,
    [ValidatePattern('^/[A-Za-z0-9/_.?=-]*$')][string]$Path = '/',
    [ValidatePattern('^[0-9.]+:\d+$')][string]$PairAddress,
    [ValidatePattern('^\d{6}$')][string]$PairCode,
    [string]$OutputFolder = (Join-Path $env:LOCALAPPDATA 'phone-test')
)
$ErrorActionPreference = 'Stop'

function Get-ToolFolder {
    $packages = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages'
    $adb = Get-ChildItem -Path (Join-Path $packages 'Genymobile.scrcpy_*\*\adb.exe') -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if (-not $adb) { throw 'scrcpy (with adb) is not installed: winget install --exact Genymobile.scrcpy' }
    return $adb.DirectoryName
}

# Every adb call has a time limit: a hung connection otherwise blocks forever.
function Invoke-Adb([string]$Arguments, [int]$TimeoutSeconds = 15) {
    $info = New-Object Diagnostics.ProcessStartInfo -Property @{
        FileName = $script:adb; Arguments = $Arguments; UseShellExecute = $false; CreateNoWindow = $true
        RedirectStandardOutput = $true; RedirectStandardError = $true
    }
    $process = [Diagnostics.Process]::Start($info)
    $output = $process.StandardOutput.ReadToEndAsync()
    $errors = $process.StandardError.ReadToEndAsync()
    if (-not $process.WaitForExit($TimeoutSeconds * 1000)) {
        $process.Kill()
        return [pscustomobject]@{ Ok = $false; Text = "adb did not answer in $TimeoutSeconds s" }
    }
    $null = $output.Wait(2000); $null = $errors.Wait(2000)
    $text = (@($output, $errors) | Where-Object IsCompleted | ForEach-Object { $_.Result }) -join ''
    return [pscustomobject]@{ Ok = ($process.ExitCode -eq 0); Text = $text.Trim() }
}

# The daemon is started separately, because it would inherit and hold the redirected output of Invoke-Adb.
function Start-AdbServer([switch]$Restart) {
    if ($Restart) { $null = Invoke-Adb 'kill-server' }
    $starter = Start-Process -FilePath $script:adb -ArgumentList 'start-server' -WindowStyle Hidden -PassThru
    if (-not $starter.WaitForExit(20000)) { throw 'The adb server did not start.' }
}

function Get-Phone {
    $lines = (Invoke-Adb 'devices').Text -split "`r?`n" | Where-Object { $_ -match "`t" }
    $phones = @($lines | Where-Object { $_ -match "`tdevice$" } | ForEach-Object { ($_ -split "`t")[0] })
    if ($phones.Count -eq 0) {
        if ($lines -match 'unauthorized') { Write-Warning 'The phone is connected but not authorized: unlock it and allow USB debugging.' }
        return $null
    }
    # The same phone can be connected twice; the cable is more reliable than Wi-Fi (ip:port or adb-...._tcp).
    $cable = @($phones | Where-Object { $_ -notmatch ':\d+$|_tcp' })
    if ($cable.Count -gt 1) { throw "More than one phone is connected: $($cable -join ', '). Disconnect the others." }
    if ($cable.Count -eq 1) { return $cable[0] }
    return $phones[0]
}

function Find-Phone {
    $phone = Get-Phone
    if ($phone) { return $phone }
    # A paired phone announces its Wi-Fi address; the port changes whenever wireless debugging is switched on.
    for ($i = 0; $i -lt 5; $i++) {
        foreach ($match in [regex]::Matches((Invoke-Adb 'mdns services').Text, '_adb-tls-connect\S*\s+(\d+\.\d+\.\d+\.\d+:\d+)')) {
            $null = Invoke-Adb "connect $($match.Groups[1].Value)"
        }
        $phone = Get-Phone
        if ($phone) { return $phone }
        Start-Sleep -Seconds 1
    }
    return $null
}

function Test-FromPhone([string]$Phone) {
    return (Invoke-Adb "-s $Phone shell curl -s -m 8 -i http://localhost:$Port$HealthPath").Text -match '^HTTP/1\.\d 200'
}

function Connect-Phone {
    foreach ($attempt in 1, 2) {
        $phone = Find-Phone
        if ($phone) {
            $forwarded = $true
            foreach ($p in $Ports) { $forwarded = (Invoke-Adb "-s $phone reverse tcp:$p tcp:$p").Ok -and $forwarded }
            if ($forwarded -and (Test-FromPhone $phone)) { Write-Host "Phone ${phone}: connected, the server answers on the phone."; return $phone }
        }
        if ($attempt -eq 1) { Write-Host 'No working connection, restarting adb ...'; Start-AdbServer -Restart }
    }
    if ($phone) { throw "Phone $phone is connected, but http://localhost:$Port does not answer on it. Is the server running (Status)?" }
    throw 'No phone found. Cable: connect it, unlock it and allow USB debugging. Wi-Fi: switch on Wireless debugging (the first time also Pair).'
}

function Get-ServerProcess {
    $listener = Get-NetTCPConnection -State Listen -LocalPort $Port -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($listener) { return Get-Process -Id $listener.OwningProcess }
}

function Test-OwnServer($Process) {
    return $Process.Path -and $Process.Path.StartsWith($SourceFolder.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)
}

function Test-Health {
    try { return (Invoke-WebRequest "http://localhost:$Port$HealthPath" -UseBasicParsing -TimeoutSec 3).StatusCode -eq 200 } catch { return $false }
}

function Start-Server {
    $running = Get-ServerProcess
    if ($running) {
        if (-not (Test-OwnServer $running)) { throw "Port $Port is used by another program: $($running.Path) (PID $($running.Id))." }
        if (-not (Test-Health)) { throw "The server (PID $($running.Id)) runs but is not healthy. Run Stop, then Start." }
        Write-Host "The server already runs (PID $($running.Id)). After a code change run Stop, then Start."
        return
    }
    if (-not (Test-Path (Join-Path $SourceFolder $Project))) { throw "There is no $Project in $SourceFolder." }

    $log = Join-Path $OutputFolder "server-$Port.log"
    $literal = { param($value) "'" + $value.Replace("'", "''") + "'" }
    $variables = [ordered]@{ ASPNETCORE_ENVIRONMENT = 'Development'; ASPNETCORE_URLS = (($Ports | ForEach-Object { "http://localhost:$_" }) -join ';') }
    foreach ($name in $Environment.Keys) { $variables[$name] = $Environment[$name] }
    $command = @(
        "`$Host.UI.RawUI.WindowTitle = 'Phone test on port $Port - Ctrl+C stops it'"
        "Set-Location -LiteralPath $(& $literal $SourceFolder)"
        $variables.Keys | ForEach-Object { "`${env:$_} = $(& $literal $variables[$_])" }
        "dotnet run --project $(& $literal $Project) --no-launch-profile 2>&1 | Tee-Object -FilePath $(& $literal $log)"
    ) -join "`n"
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command))
    $window = Start-Process powershell.exe -WindowStyle Minimized -PassThru -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-EncodedCommand', $encoded
    Write-Host "Building and starting $Project from $SourceFolder ..."
    $deadline = (Get-Date).AddMinutes(8)
    $listening = $false
    while (-not (Test-Health)) {
        # Once the server listens, the build is over: do not wait for the whole build limit.
        if (-not $listening -and (Get-ServerProcess)) { $listening = $true; $deadline = (Get-Date).AddSeconds(30) }
        if ($window.HasExited -or (Get-Date) -gt $deadline) {
            $failed = Get-ServerProcess
            if ($failed -and (Test-OwnServer $failed)) { Stop-Process -Id $failed.Id -Confirm:$false }
            if (-not $window.HasExited) { Stop-Process -Id $window.Id -Confirm:$false }
            if ($listening) { throw "The server started, but $HealthPath does not return 200 (database?). It was stopped. Log: $log" }
            if (Test-Path $log) { Get-Content $log -Tail 25 | Write-Host }
            throw "The server did not start. Log: $log"
        }
        Start-Sleep -Seconds 2
    }
    Write-Host "The server answers on http://localhost:$Port (log: $log)."
}

if ($Action -in 'Start', 'Connect', 'Status', 'Stop') {
    $configPath = '.agents', '.claude' | ForEach-Object { Join-Path $Solution "$_\phone-test.json" } |
        Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if (-not $configPath) { throw "Missing .agents\phone-test.json or .claude\phone-test.json in $Solution (format: Get-Help on this script)." }
    $config = [IO.File]::ReadAllText($configPath) | ConvertFrom-Json
    if (-not $config.project -or -not $config.ports) { throw "$configPath needs project and ports." }
    $Project = [string]$config.project
    $Ports = @($config.ports | ForEach-Object { [int]$_ })
    $Port = $Ports[0]
    $HealthPath = if ($config.healthPath) { [string]$config.healthPath } else { '/' }
    if ($HealthPath -notmatch '^/[A-Za-z0-9/_.-]*$') { throw "Invalid healthPath: $HealthPath" }
    $SourceFolder = if ($config.sourceFolder) { [string]$config.sourceFolder } else { $Solution }
    $SourceFolder = (Resolve-Path -LiteralPath $SourceFolder).ProviderPath.TrimEnd('\')
    $Environment = [ordered]@{}
    if ($config.environment) {
        foreach ($property in $config.environment.PSObject.Properties) {
            if ($property.Name -notmatch '^\w+$') { throw "Invalid variable name: $($property.Name)" }
            $Environment[$property.Name] = [string]$property.Value
        }
    }
}

$null = New-Item -ItemType Directory -Force -Path $OutputFolder
$tools = Get-ToolFolder
$script:adb = Join-Path $tools 'adb.exe'
Start-AdbServer

switch ($Action) {
    'Start' {
        Start-Server
        $phone = Connect-Phone
        $opened = Invoke-Adb "-s $phone shell am start -a android.intent.action.VIEW -d 'http://localhost:$Port$Path' com.android.chrome"
        if (-not $opened.Ok -or $opened.Text -match 'Error') { Write-Warning "Chrome did not open: $($opened.Text)" }
    }
    'Connect' { $null = Connect-Phone }
    'Shot' {
        $phone = Find-Phone
        if (-not $phone) { throw 'No phone found. Run Connect.' }
        $file = Join-Path $OutputFolder ('{0:yyyyMMdd-HHmmss}.png' -f (Get-Date))
        $remote = '/data/local/tmp/phone-test-shot.png'
        try {
            foreach ($step in "shell screencap -p $remote", "pull $remote `"$file`"") {
                $result = Invoke-Adb "-s $phone $step" 30
                if (-not $result.Ok) { throw "The screenshot failed: $($result.Text)" }
            }
        }
        finally { $null = Invoke-Adb "-s $phone shell rm -f $remote" }
        Write-Output $file
    }
    'Mirror' {
        $phone = Find-Phone
        if (-not $phone) { throw 'No phone found. Run Connect.' }
        $log = Join-Path $OutputFolder 'scrcpy.log'
        $mirror = Start-Process -FilePath (Join-Path $tools 'scrcpy.exe') -ArgumentList '-s', $phone, '--no-audio' -PassThru -RedirectStandardOutput $log -RedirectStandardError "$log.err"
        if ($mirror.WaitForExit(5000)) { throw "scrcpy closed: $(Get-Content $log, "$log.err" -Tail 5)" }
        Write-Host "The phone is shown in a window (PID $($mirror.Id))."
    }
    'Pair' {
        if (-not $PairAddress -or -not $PairCode) { throw 'Pair needs -PairAddress <ip:port> and -PairCode <code> shown on the phone.' }
        $result = Invoke-Adb "pair $PairAddress $PairCode" 30
        if (-not $result.Ok -or $result.Text -notmatch 'Successfully paired') { throw "Pairing failed: $($result.Text)" }
        Write-Host 'Paired. From now on Start or Connect is enough.'
    }
    'Status' {
        $server = Get-ServerProcess
        if ($server) { Write-Host "Server: $($server.Path) (PID $($server.Id)), healthy: $(Test-Health)" } else { Write-Host "Server: not running on $Port" }
        $phone = Find-Phone
        if ($phone) { Write-Host "Phone: $phone, the server answers on the phone: $(Test-FromPhone $phone)" } else { Write-Host 'Phone: not connected' }
    }
    'Stop' {
        $server = Get-ServerProcess
        if ($server -and -not (Test-OwnServer $server)) { throw "Port $Port is used by another program: $($server.Path). It was not stopped." }
        $phone = Get-Phone
        if ($phone) { foreach ($p in $Ports) { $null = Invoke-Adb "-s $phone reverse --remove tcp:$p" } }
        if (-not $server) { Write-Host 'The server is not running.' }
        else { Stop-Process -Id $server.Id -Confirm:$false; Write-Host "Stopped the server (PID $($server.Id))." }
    }
}
