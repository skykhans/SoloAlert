# Shared helpers for the headless test runners and the release build.

function Resolve-GodotExe([string]$Godot) {
    # Priority: explicit -Godot argument > $env:GODOT_EXE > `godot` on PATH > sibling Godot 4.7.2 next to the project folder.
    if (-not [string]::IsNullOrWhiteSpace($Godot)) {
        if (Test-Path -LiteralPath $Godot) { return (Resolve-Path -LiteralPath $Godot).Path }
        throw "Godot executable not found: $Godot"
    }
    if (-not [string]::IsNullOrWhiteSpace($env:GODOT_EXE) -and (Test-Path -LiteralPath $env:GODOT_EXE)) { return $env:GODOT_EXE }
    foreach ($name in 'godot4', 'godot') {
        $cmd = Get-Command $name -ErrorAction SilentlyContinue
        if ($cmd) { return $cmd.Source }
    }
    $parent = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
    foreach ($name in 'Godot_v4.7.2-stable_win64.exe', 'Godot_v4.7.2-stable_win64_console.exe') {
        $candidate = Join-Path $parent $name
        if (Test-Path -LiteralPath $candidate) { return $candidate }
    }
    throw 'Godot 4.7.2 not found. Pass -Godot <path>, set $env:GODOT_EXE, or put godot on PATH.'
}

function Start-GodotProcess([string]$Godot, [string[]]$ArgsList, [string]$Log) {
    $proc = Start-Process -FilePath $Godot -ArgumentList $ArgsList -WindowStyle Hidden -PassThru -RedirectStandardOutput $Log -RedirectStandardError "$Log.err"
    # Windows PowerShell 5.1 only reports ExitCode if the process handle was opened before exit.
    $null = $proc.Handle
    try { $proc.PriorityClass = 'Idle' } catch { }
    return $proc
}

$script:EngineErrorPattern = 'SCRIPT ERROR|^ERROR: (?!Failed to read the root certificate store)'
