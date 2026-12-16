param(
    [switch]$Silent
)

$ErrorActionPreference = "SilentlyContinue"
$InstallDir = Split-Path -Parent $MyInvocation.MyCommand.Path

if (-not $Silent) {
    Add-Type -AssemblyName System.Windows.Forms
    $res = [System.Windows.Forms.MessageBox]::Show(
        "确定要完全卸载 SoloAlert (孤军警戒) 并删除安装目录吗？",
        "卸载 SoloAlert",
        [System.Windows.Forms.MessageBoxButtons]::YesNo,
        [System.Windows.Forms.MessageBoxIcon]::Question
    )
    if ($res -ne [System.Windows.Forms.DialogResult]::Yes) {
        exit 0
    }
}

Get-Process -Name "SoloAlert" -ErrorAction SilentlyContinue | Stop-Process -Force

$DesktopLnk = Join-Path ([Environment]::GetFolderPath("Desktop")) "SoloAlert (孤军警戒).lnk"
if (Test-Path $DesktopLnk) { Remove-Item -Force $DesktopLnk }

$StartPrograms = Join-Path ([Environment]::GetFolderPath("Programs")) "SoloAlert"
if (Test-Path $StartPrograms) { Remove-Item -Recurse -Force $StartPrograms }

$RegPath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\SoloAlert"
if (Test-Path $RegPath) { Remove-Item -Recurse -Force $RegPath }

if (-not $Silent) {
    [System.Windows.Forms.MessageBox]::Show("SoloAlert 已从您的电脑卸载。", "卸载完成", "OK", "Information") | Out-Null
}

# Self-delete installation directory after script exits
$Cmd = "ping 127.0.0.1 -n 2 > nul & rmdir /s /q `"$InstallDir`""
Start-Process -FilePath "cmd.exe" -ArgumentList "/c", $Cmd -WindowStyle Hidden
