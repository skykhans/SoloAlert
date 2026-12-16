param([string]$Godot = 'C:\Test\Godot_v4.7.2-stable_win64_console.exe')
$root = Split-Path -Parent $PSScriptRoot
$oldAppData = $env:APPDATA
$runDir = Join-Path $root ('.godot\test-profile\' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $runDir -ErrorAction Stop | Out-Null
try {
    $env:APPDATA = $runDir
    foreach ($test in 'verify_game', 'verify_features') {
        $output = & $Godot --headless --audio-driver Dummy --path $root --quit-after 1800 "res://tests/$test.tscn" 2>&1
        $output | ForEach-Object { Write-Output "$_" }
        if ($LASTEXITCODE -ne 0 -or ($output -match 'SCRIPT ERROR|^ERROR: (?!Failed to read the root certificate store)') -or -not ($output -match 'ALL TESTS PASSED!|Feature failures: 0')) { throw "$test failed" }
    }
} finally {
    $env:APPDATA = $oldAppData
    $resolved = (Resolve-Path -LiteralPath $runDir -ErrorAction Stop).Path
    if ($resolved -eq $runDir) {
        Remove-Item -LiteralPath $resolved -Recurse -Force -ErrorAction Stop
    }
}
