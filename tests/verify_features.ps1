param(
    [string]$Godot = '',
    [string[]]$Tests = @('verify_data', 'verify_game', 'verify_features', 'verify_p1', 'verify_improvements'),
    [ValidatePattern('^verify_[a-z0-9_]+$')][string]$Case,
    [switch]$Windowed,
    [ValidateRange(10, 3600)][int]$TimeoutSeconds = 300
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '_common.ps1')
$Godot = Resolve-GodotExe $Godot
$root = Split-Path -Parent $PSScriptRoot
$suites = foreach ($test in $Tests) {
    if ($test -eq 'verify_features') {
        $features = Get-ChildItem -LiteralPath $PSScriptRoot -Filter 'verify_features_*.tscn' | Sort-Object Name
        if (-not $features) { throw 'No feature test scenes found' }
        $features.BaseName
    } else { $test }
}
if ($Case) {
    $suites = @($suites | Where-Object {
        $_ -like 'verify_features_*' -and (Select-String -LiteralPath (Join-Path $PSScriptRoot "$_.gd") -Pattern "^func $Case\(" -CaseSensitive -Quiet)
    })
    if ($suites.Count -ne 1) { throw "Expected one feature suite containing $Case, found $($suites.Count)" }
}
if (-not $suites) { throw 'No test scenes selected' }
$display = if ($Windowed) { '--windowed' } else { '--headless' }
$oldAppData = $env:APPDATA
$runDir = Join-Path $root ('.godot\test-profile\' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $runDir -ErrorAction Stop | Out-Null
$failed = @()
try {
    $env:APPDATA = $runDir
    foreach ($test in $suites) {
        if (-not (Test-Path -LiteralPath (Join-Path $PSScriptRoot "$test.tscn"))) { throw "Unknown test scene: $test" }
        $log = Join-Path $runDir "$test.log"
        $argsList = @($display, '--audio-driver', 'Dummy', '--max-fps', '30', '--path', "`"$root`"", '--quit-after', '1800', "res://tests/$test.tscn")
        if ($Case) { $argsList += @('--', $Case) }
        $watch = [Diagnostics.Stopwatch]::StartNew()
        $proc = Start-GodotProcess $Godot $argsList $log
        if (-not $proc.WaitForExit($TimeoutSeconds * 1000)) { $proc.Kill(); throw "$test timed out after $TimeoutSeconds s" }
        $proc.WaitForExit()
        $output = Get-Content -LiteralPath $log, "$log.err" -Encoding UTF8
        $output
        $engineErrors = @($output | Where-Object { $_ -match $script:EngineErrorPattern })
        $passed = @($output | Where-Object { $_ -match 'ALL TESTS PASSED!|Feature failures: 0' }).Count -gt 0
        $status = if ($proc.ExitCode -eq 0 -and $engineErrors.Count -eq 0 -and $passed) { 'PASS' } else { 'FAIL' }
        '[{0}] {1} exit={2} errors={3} time={4:N1}s' -f $status, $test, $proc.ExitCode, $engineErrors.Count, $watch.Elapsed.TotalSeconds
        if ($status -ne 'PASS') { $failed += $test }
    }
    if ($failed.Count -gt 0) { throw ('Failed: ' + ($failed -join ', ')) }
    'All suites passed: ' + ($suites -join ', ')
} finally {
    $env:APPDATA = $oldAppData
    if ($proc -and -not $proc.HasExited) { $proc.Kill(); $proc.WaitForExit() }
    $resolved = (Resolve-Path -LiteralPath $runDir -ErrorAction Stop).Path
    if ($resolved -eq $runDir) {
        Remove-Item -LiteralPath $resolved -Recurse -Force -ErrorAction Stop
    }
}
