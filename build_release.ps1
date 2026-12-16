param(
    [switch]$SkipTests,
    [string]$GodotExe = "C:\Test\Godot_v4.7.2-stable_win64_console.exe"
)

$ErrorActionPreference = "Stop"
$ProjectRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$BuildDir = Join-Path $ProjectRoot "build"
$InstallerDir = Join-Path $ProjectRoot "installer"
$StageDir = Join-Path $BuildDir ("_" + [guid]::NewGuid().ToString('N').Substring(0,8))
$SourceDir = Join-Path $StageDir "src"
$ExePath = Join-Path $SourceDir "SoloAlert.exe"
$SetupPath = Join-Path $StageDir "SoloAlert_Setup.exe"

Write-Host "=== [1/4] 检查 Godot 4.7.2 环境 ===" -ForegroundColor Cyan
if (-not (Test-Path $GodotExe)) {
    throw "未找到 Godot 可执行文件: $GodotExe"
}

if (-not $SkipTests) {
    Write-Host "=== [2/4] 运行后台自动化测试 (Headless) ===" -ForegroundColor Cyan
    & (Join-Path $ProjectRoot "tests\verify_features.ps1") -Godot $GodotExe
}

Write-Host "=== [3/4] 导出独立客户端 SoloAlert.exe ===" -ForegroundColor Cyan
New-Item -ItemType Directory -Path $SourceDir | Out-Null
try {
    $ReleaseTemplate = Join-Path $env:APPDATA "Godot\export_templates\4.7.2.stable\windows_release_x86_64.exe"
    if (Test-Path $ReleaseTemplate) {
        Write-Host "检测到 Release 导出模板，使用 --export-release" -ForegroundColor Yellow
        & $GodotExe --headless --audio-driver Dummy --path $ProjectRoot --export-release "Windows Desktop" $ExePath
    } else {
        Write-Host "仅检测到 Debug 导出模板，使用 --export-debug" -ForegroundColor Yellow
        & $GodotExe --headless --audio-driver Dummy --path $ProjectRoot --export-debug "Windows Desktop" $ExePath
    }
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path $ExePath)) {
        throw "Godot 导出 SoloAlert.exe 失败！"
    }
    $ExeSizeMB = [Math]::Round((Get-Item $ExePath).Length / 1MB, 2)

    Write-Host "=== [4/4] 打包 Windows 安装包 SoloAlert_Setup.exe ===" -ForegroundColor Cyan

    # Ensure UTF-8 with BOM so Windows PowerShell 5.1 renders Chinese cleanly
    $Utf8Bom = New-Object System.Text.UTF8Encoding($true)
    foreach ($psName in @("install_ui.ps1", "uninstall.ps1")) {
        $src = Join-Path $InstallerDir $psName
        $dst = Join-Path $SourceDir $psName
        $content = [System.IO.File]::ReadAllText($src, [System.Text.Encoding]::UTF8)
        [System.IO.File]::WriteAllText($dst, $content, $Utf8Bom)
    }
    $SedPath = Join-Path $StageDir "soloalert.sed"
    $SedContent = @"
[Version]
Class=IEXPRESS
SEDVersion=3
[Options]
PackagePurpose=InstallApp
ShowInstallProgramWindow=1
HideExtractAnimation=1
UseLongFileName=1
InsideCompressed=1
CAB_FixedSize=0
CAB_ResvCodeSigning=0
RebootMode=N
InstallPrompt=%InstallPrompt%
DisplayLicense=%DisplayLicense%
FinishMessage=%FinishMessage%
TargetName=$SetupPath
FriendlyName=SoloAlert v1.0.0 Setup
AppLaunched=powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File install_ui.ps1
PostInstallCmd=<None>
AdminQuietInstCmd=powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File install_ui.ps1 -Silent
UserQuietInstCmd=powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File install_ui.ps1 -Silent
SourceFiles=SourceFiles
[Strings]
InstallPrompt=
DisplayLicense=
FinishMessage=
FILE0="SoloAlert.exe"
FILE1="install_ui.ps1"
FILE2="uninstall.ps1"
[SourceFiles]
SourceFiles0=$SourceDir
[SourceFiles0]
%FILE0%=
%FILE1%=
%FILE2%=
"@
    [System.IO.File]::WriteAllText($SedPath, $SedContent, [System.Text.Encoding]::ASCII)

    $proc = Start-Process -FilePath "iexpress.exe" -ArgumentList "/N", "/Q", $SedPath -Wait -PassThru -WindowStyle Hidden

    if ($proc.ExitCode -ne 0 -or -not (Test-Path $SetupPath)) {
        throw "IExpress 安装包构建失败 (ExitCode=$($proc.ExitCode))"
    }
    $SetupSizeMB = [Math]::Round((Get-Item $SetupPath).Length / 1MB, 2)
    Copy-Item -LiteralPath $ExePath, $SetupPath -Destination $BuildDir -Force
    Write-Host "已生成 $BuildDir\SoloAlert.exe ($ExeSizeMB MB) 和 SoloAlert_Setup.exe ($SetupSizeMB MB)" -ForegroundColor Green
} finally {
    $resolved = (Resolve-Path -LiteralPath $StageDir).Path
    if ($resolved -eq $StageDir) {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
