param([string]$Godot = '', [string[]]$Tests = @('verify_game', 'verify_features', 'verify_p1', 'verify_improvements'))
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
New-Item -ItemType Directory -Path $runDir -ErrorAction Stop | Out-Null
try {
    $env:APPDATA = $runDir
    foreach ($test in $Tests) {
        $log = Join-Path $runDir "$test.log"
        $argsList = @('--headless', '--audio-driver', 'Dummy', '--max-fps', '30', '--path', "`"$root`"", '--quit-after', '1800', "res://tests/$test.tscn")
        $proc = Start-Process -FilePath $Godot -ArgumentList $argsList -WindowStyle Hidden -PassThru -RedirectStandardOutput $log -RedirectStandardError "$log.err"
        $proc.PriorityClass = 'Idle'
        if (-not $proc.WaitForExit(120000)) { throw "$test timed out" }
        $proc.WaitForExit()
        $output = Get-Content -LiteralPath $log,"$log.err"
        $output
        if ($proc.ExitCode -ne 0 -or ($output -match 'SCRIPT ERROR|^ERROR: (?!Failed to read the root certificate store)') -or -not ($output -match 'ALL TESTS PASSED!|Feature failures: 0')) { throw "$test failed" }
    }
} finally {
    $env:APPDATA = $oldAppData
    if ($proc -and -not $proc.HasExited) { $proc.Kill(); $proc.WaitForExit() }
    $resolved = (Resolve-Path -LiteralPath $runDir -ErrorAction Stop).Path
    if ($resolved -eq $runDir) {
        Remove-Item -LiteralPath $resolved -Recurse -Force -ErrorAction Stop
    }
}
