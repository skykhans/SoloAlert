param(
    [string]$Godot = '',
    [switch]$RecordBaseline,
    [string]$BaselinePath = (Join-Path $PSScriptRoot '..\.godot\performance.json'),
    [string]$ProjectRoot = (Split-Path -Parent $PSScriptRoot)
)
$ErrorActionPreference = 'Stop'
$counts = 200, 500, 1000
$metrics = 'median_ms', 'p95_ms', 'main_ms'
if (-not $RecordBaseline) {
    if (-not (Test-Path -LiteralPath $BaselinePath -PathType Leaf)) { throw 'Missing performance baseline. Run with -RecordBaseline first.' }
    $baseline = Get-Content -LiteralPath $BaselinePath -Raw | ConvertFrom-Json
    if ($baseline.machine -ne $env:COMPUTERNAME) { throw 'Record the baseline on this machine.' }
}

$samples = @{}
foreach ($round in 1..3) {
    $rows = @(& (Join-Path $ProjectRoot 'tests\verify_scale.ps1') -Godot $Godot -Mode profile | Where-Object { $_ -match '^PROFILE ' })
    if ($rows.Count -ne $counts.Count) { throw "Incomplete profile in round $round" }
    foreach ($count in $counts) {
        $row = @($rows -match "^PROFILE hz=60 count=$count ")
        if ($row.Count -ne 1) { throw "Expected one 60 Hz profile for $count units in round $round" }
        "Round $round $($row[0])"
        foreach ($metric in $metrics) {
            if ($row[0] -notmatch " $metric=(\d+\.\d+)(?: |$)") { throw "Missing $metric for $count units" }
            $value = [double]::Parse($Matches[1], [cultureinfo]::InvariantCulture)
            if ($value -le 0) { throw "Invalid $metric for $count units" }
            $samples["${count}_$metric"] += @($value)
        }
    }
}

$timings = [ordered]@{}
$failures = @()
foreach ($key in ($samples.Keys | Sort-Object)) {
    $actual = ($samples[$key] | Sort-Object)[1]
    $timings[$key] = $actual
    if ($RecordBaseline) { continue }
    $reference = [double]$baseline.timings.$key
    if ($reference -le 0) { throw "Invalid baseline for $key" }
    $limit = $reference * 1.30
    '{0} measured={1:F3} baseline={2:F3} limit={3:F3} ms' -f $key, $actual, $reference, $limit
    if ($actual -gt $limit) { $failures += $key }
}
if ($RecordBaseline) {
    @{ machine = $env:COMPUTERNAME; timings = $timings } | ConvertTo-Json | Set-Content -LiteralPath $BaselinePath -Encoding UTF8
    "Recorded baseline at $BaselinePath"
} elseif ($failures.Count) {
    throw "Performance regression above 30% for $($failures -join ', ')"
}
