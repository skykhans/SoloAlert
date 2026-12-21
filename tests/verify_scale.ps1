param(
    [string]$Godot = '',
    [ValidateSet('bench','stress','profile','checks','simulate','maps','soak','ffa','tournament','duel','render')][string]$Mode = 'bench',
    [ValidateRange(1,86400)][int]$Seconds = 3600,
    [ValidatePattern('^[a-z_]+$')][string]$StartMap,
    [ValidateRange(0,44)][int]$Round = 0,
    [ValidateRange(1,2147483647)][int]$MatchSeed,
    [switch]$SwapSpawns
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '_common.ps1')
$Godot = Resolve-GodotExe $Godot
$root = Split-Path -Parent $PSScriptRoot
$oldAppData = $env:APPDATA
$runDir = Join-Path $root ('.godot\test-profile\' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $runDir | Out-Null
try {
    $env:APPDATA = $runDir
    $log = Join-Path $runDir 'scale.log'
    $display = if ($Mode -eq 'render') { @('--windowed','--disable-vsync') } else { @('--headless','--max-fps','30') }
    $argsList = $display + @('--audio-driver','Dummy','--path',"`"$root`"",'res://tests/verify_scale.tscn','--',$Mode,$Seconds)
    if ($StartMap -and $Mode -notin 'ffa','tournament') { throw 'StartMap requires ffa or tournament mode' }
    if ($PSBoundParameters.ContainsKey('Round') -and $Mode -ne 'tournament') { throw 'Round requires tournament mode' }
    if ($MatchSeed -and ($Mode -ne 'tournament' -or -not $StartMap)) { throw 'MatchSeed requires tournament mode and StartMap' }
    if ($Mode -eq 'tournament') {
        $full = -not ($PSBoundParameters.ContainsKey('Round') -or $MatchSeed -or $SwapSpawns)
        $argsList += $(if ($full) { -1 } else { $Round })
        if ($MatchSeed) { $argsList += $MatchSeed }
    }
    if ($StartMap) { $argsList += $StartMap }
    if ($SwapSpawns) {
        if ($Mode -ne 'tournament') { throw 'SwapSpawns requires tournament mode' }
        $argsList += 'swap'
    }
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $proc = Start-GodotProcess $Godot $argsList $log
    $peak = 0L
    $report = 60
    $limit = if ($Mode -in 'bench','stress','profile','checks','render','duel') { 180 } elseif ($Mode -in 'maps','tournament') { 8 * $Seconds + 120 } else { $Seconds + 120 }
    if ($Mode -eq 'tournament' -and $full) { $limit *= 90 }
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
