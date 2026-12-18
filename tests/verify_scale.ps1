param(
    [string]$Godot = '',
    [ValidateSet('bench','checks','simulate','maps','soak','ffa')][string]$Mode = 'bench',
    [ValidateRange(1,86400)][int]$Seconds = 3600,
    [ValidatePattern('^[a-z_]+$')][string]$StartMap
)
$ErrorActionPreference = 'Stop'
if ([string]::IsNullOrWhiteSpace($Godot)) {
    if (-not [string]::IsNullOrWhiteSpace($env:GODOT_EXE) -and (Test-Path -LiteralPath $env:GODOT_EXE)) {
        $Godot = $env:GODOT_EXE
    } elseif (Test-Path -LiteralPath 'C:\Test\Godot_v4.7.2-stable_win64_console.exe') {
        $Godot = 'C:\Test\Godot_v4.7.2-stable_win64_console.exe'
    } else {
        $Godot = 'C:\Test\Godot_v4.7.2-stable_win64.exe'
    }
}
$root = Split-Path -Parent $PSScriptRoot
$oldAppData = $env:APPDATA
$runDir = Join-Path $root ('.godot\test-profile\' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $runDir | Out-Null
try {
    $env:APPDATA = $runDir
    $log = Join-Path $runDir 'scale.log'
    $argsList = @('--headless','--audio-driver','Dummy','--path',"`"$root`"",'--max-fps','30','res://tests/verify_scale.tscn','--',$Mode,$Seconds)
    if ($StartMap) {
        if ($Mode -ne 'ffa') { throw 'StartMap requires ffa mode' }
        $argsList += $StartMap
    }
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $proc = Start-Process -FilePath $Godot -ArgumentList $argsList -WindowStyle Hidden -PassThru -RedirectStandardOutput $log -RedirectStandardError "$log.err"
    $proc.PriorityClass = 'Idle'
    $peak = 0L
    $report = 60
    $limit = if ($Mode -in 'bench','checks') { 180 } elseif ($Mode -eq 'maps') { 6 * $Seconds + 120 } else { $Seconds + 120 }
    while (-not $proc.WaitForExit(500)) {
        if ($watch.Elapsed.TotalSeconds -gt $limit) { throw 'Scale test timed out' }
        if (Select-String -Path "$log.err" -Pattern 'SCRIPT ERROR|^ERROR: (?!Failed to read the root certificate store)' -Quiet) {
            Get-Content "$log.err" -Tail 24
            throw 'Scale test engine error'
        }
        $proc.Refresh()
        $peak = [Math]::Max($peak, $proc.PeakWorkingSet64)
        if ($watch.Elapsed.TotalSeconds -ge $report) {
            'elapsed={0}s cpu={1:N1}s rss={2:N1}MiB' -f $report,$proc.TotalProcessorTime.TotalSeconds,($proc.WorkingSet64/1MB)
            Get-Content $log -Tail 1
            $report += 60
        }
    }
    $proc.WaitForExit()
    $output = Get-Content $log,"$log.err"
    $output | Where-Object { $Mode -ne 'soak' -or $_ -notmatch '^PROGRESS' }
    'wall={0:N2}s cpu={1:N2}s peak={2:N1}MiB' -f $watch.Elapsed.TotalSeconds,$proc.TotalProcessorTime.TotalSeconds,($peak/1MB)
    if ($proc.ExitCode -ne 0 -or ($output -match 'SCRIPT ERROR|^ERROR: (?!Failed to read the root certificate store)') -or -not ($output -match 'SCALE PASSED')) { throw 'Scale test failed' }
} finally {
    $env:APPDATA = $oldAppData
    if ($proc -and -not $proc.HasExited) { $proc.Kill(); $proc.WaitForExit() }
    $resolved = (Resolve-Path -LiteralPath $runDir).Path
    if ($resolved -eq $runDir) { Remove-Item -LiteralPath $resolved -Recurse -Force }
}
