param(
    [switch]$Silent
)

$ErrorActionPreference = "Stop"
$InstallDir = Split-Path -Parent $MyInvocation.MyCommand.Path

if (-not $Silent) {
    Add-Type -AssemblyName System.Windows.Forms
    $res = [System.Windows.Forms.MessageBox]::Show(
        "确定要卸载 SoloAlert (孤军警戒) 吗？（仅移除游戏自身文件，不会删除您的其他文件）",
        "卸载 SoloAlert",
        [System.Windows.Forms.MessageBoxButtons]::YesNo,
        [System.Windows.Forms.MessageBoxIcon]::Question
    )
    if ($res -ne [System.Windows.Forms.DialogResult]::Yes) {
        exit 0
    }
}

Get-Process -Name "SoloAlert" -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
Start-Sleep -Milliseconds 300

$DesktopLnk = Join-Path ([Environment]::GetFolderPath("Desktop")) "SoloAlert (孤军警戒).lnk"
if (Test-Path -LiteralPath $DesktopLnk) { Remove-Item -LiteralPath $DesktopLnk -Force -ErrorAction SilentlyContinue }

$StartPrograms = Join-Path ([Environment]::GetFolderPath("Programs")) "SoloAlert"
if (Test-Path -LiteralPath $StartPrograms) { Remove-Item -LiteralPath $StartPrograms -Recurse -Force -ErrorAction SilentlyContinue }

$RegPath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\SoloAlert"
if (Test-Path -LiteralPath $RegPath) { Remove-Item -LiteralPath $RegPath -Recurse -Force -ErrorAction SilentlyContinue }

$ownedFiles = @("SoloAlert.exe", "SoloAlert.pck", "Uninstall.cmd")
$failed = @()
foreach ($name in $ownedFiles) {
    $fp = Join-Path $InstallDir $name
    if (Test-Path -LiteralPath $fp) {
        try {
            Remove-Item -LiteralPath $fp -Force -ErrorAction Stop
        } catch {
            $failed += $name
        }
    }
}

if (-not $Silent) {
    if ($failed.Count -gt 0) {
        [System.Windows.Forms.MessageBox]::Show("卸载已完成，但以下文件未能删除（请手动移除）：`n$($failed -join ', ')", "卸载提示", "OK", "Warning") | Out-Null
    } else {
        [System.Windows.Forms.MessageBox]::Show("SoloAlert 已从您的电脑卸载。", "卸载完成", "OK", "Information") | Out-Null
    }
}

# Self-delete only uninstall.ps1, then remove InstallDir ONLY if it is empty (never rmdir /s).
$SelfPs1 = Join-Path $InstallDir "uninstall.ps1"
$Cmd = "ping 127.0.0.1 -n 2 > nul & del /f /q `"$SelfPs1`" & rmdir `"$InstallDir`" 2>nul"
Start-Process -FilePath "cmd.exe" -ArgumentList "/c", $Cmd -WindowStyle Hidden
