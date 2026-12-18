param(
    [switch]$SkipTests,
    [switch]$SkipScaleChecks,
    [switch]$SkipInstaller,
    [switch]$AllowDebugExport,
    [string]$AppVersion = "1.0.0",
    [string]$GodotExe = ""
)

$ErrorActionPreference = "Stop"
$ProjectRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
$BuildDir = Join-Path $ProjectRoot "build"
$InstallerDir = Join-Path $ProjectRoot "installer"
$StageDir = Join-Path $BuildDir ("_" + [guid]::NewGuid().ToString('N').Substring(0,8))
$SourceDir = Join-Path $StageDir "src"
$ExePath = Join-Path $SourceDir "SoloAlert.exe"
$ZipPath = Join-Path $StageDir ("SoloAlert_v{0}_Portable.zip" -f $AppVersion)
$SetupPath = Join-Path $StageDir "SoloAlert_Setup.exe"

if ([string]::IsNullOrWhiteSpace($GodotExe)) {
    if (-not [string]::IsNullOrWhiteSpace($env:GODOT_EXE) -and (Test-Path -LiteralPath $env:GODOT_EXE)) {
        $GodotExe = $env:GODOT_EXE
    } elseif (Test-Path -LiteralPath "C:\Test\Godot_v4.7.2-stable_win64_console.exe") {
        $GodotExe = "C:\Test\Godot_v4.7.2-stable_win64_console.exe"
    } else {
        $cmd = Get-Command "godot" -ErrorAction SilentlyContinue
        if ($cmd) { $GodotExe = $cmd.Source }
    }
}

Write-Host "=== [1/5] 检查 Godot 4.7.2 环境 ===" -ForegroundColor Cyan
if ([string]::IsNullOrWhiteSpace($GodotExe) -or -not (Test-Path -LiteralPath $GodotExe)) {
    throw "未找到 Godot 可执行文件，请通过 -GodotExe 或环境变量 GODOT_EXE 指定路径。"
}

if (-not $SkipTests) {
    Write-Host "=== [2/5] 运行后台自动化测试 (Headless) ===" -ForegroundColor Cyan
    & (Join-Path $ProjectRoot "tests\verify_features.ps1") -Godot $GodotExe
    if (-not $SkipScaleChecks) {
        & (Join-Path $ProjectRoot "tests\verify_scale.ps1") -Godot $GodotExe -Mode checks
    }
}

Write-Host "=== [3/5] 导出独立客户端 SoloAlert.exe ===" -ForegroundColor Cyan
New-Item -ItemType Directory -Force -Path $BuildDir | Out-Null
New-Item -ItemType Directory -Path $SourceDir | Out-Null
try {
    $ReleaseTemplate = Join-Path $env:APPDATA "Godot\export_templates\4.7.2.stable\windows_release_x86_64.exe"
    if (Test-Path -LiteralPath $ReleaseTemplate) {
        Write-Host "检测到 Release 导出模板，使用 --export-release" -ForegroundColor Yellow
        & $GodotExe --headless --audio-driver Dummy --path $ProjectRoot --export-release "Windows Desktop" $ExePath
    } elseif ($AllowDebugExport) {
        Write-Host "警告: 缺少 Release 导出模板，已显式允许 --export-debug" -ForegroundColor Yellow
        & $GodotExe --headless --audio-driver Dummy --path $ProjectRoot --export-debug "Windows Desktop" $ExePath
    } else {
        throw "未检测到 Godot 4.7.2 Release 导出模板 ($ReleaseTemplate)。请安装正式模板，或显式传入 -AllowDebugExport 导出调试版。"
    }
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $ExePath)) {
        throw "Godot 导出 SoloAlert.exe 失败！"
    }
    $ExeSizeMB = [Math]::Round((Get-Item -LiteralPath $ExePath).Length / 1MB, 2)

    Write-Host "=== [4/5] 生成绿色便携包 SoloAlert_v$AppVersion`_Portable.zip ===" -ForegroundColor Cyan
    Compress-Archive -LiteralPath $ExePath -DestinationPath $ZipPath -CompressionLevel Optimal -Force
    $ZipSizeMB = [Math]::Round((Get-Item -LiteralPath $ZipPath).Length / 1MB, 2)
    Copy-Item -LiteralPath $ExePath, $ZipPath -Destination $BuildDir -Force

    if (-not $SkipInstaller) {
        $Iscc = Get-Command "iscc.exe" -ErrorAction SilentlyContinue
        if (-not $Iscc) {
            foreach ($cand in @(
                "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe",
                "$env:ProgramFiles\Inno Setup 6\ISCC.exe",
                "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe"
            )) {
                if (Test-Path -LiteralPath $cand) { $Iscc = Get-Item -LiteralPath $cand; break }
            }
        }
        if ($Iscc) {
            Write-Host "=== [5/5] 使用 Inno Setup 构建安装包 ===" -ForegroundColor Cyan
            $IssPath = Join-Path $InstallerDir "SoloAlert.iss"
            & $Iscc.FullName "/DAppVersion=$AppVersion" "/DSourceExe=$ExePath" "/DOutputDir=$BuildDir" $IssPath
            if ($LASTEXITCODE -ne 0) {
                throw "Inno Setup 安装包构建失败 (ExitCode=$LASTEXITCODE)"
            }
            Write-Host "已生成 $BuildDir\SoloAlert.exe ($ExeSizeMB MB)、绿色包 ($ZipSizeMB MB) 与 Inno Setup 安装包" -ForegroundColor Green
        } else {
            Write-Host "=== [5/5] 未检测到 Inno Setup，使用 IExpress 兼容模式打包 ===" -ForegroundColor Yellow
            if ($StageDir -match '[^\x00-\x7F]') {
                throw "IExpress 不支持包含非 ASCII 字符的构建路径: $StageDir (建议安装 Inno Setup 6 或使用绿色便携包)"
            }
            $Utf8Bom = New-Object System.Text.UTF8Encoding($true)
            foreach ($psName in @("install_ui.ps1", "uninstall.ps1")) {
                $src = Join-Path $InstallerDir $psName
                $dst = Join-Path $SourceDir $psName
                $content = [System.IO.File]::ReadAllText($src, [System.Text.Encoding]::UTF8)
                [System.IO.File]::WriteAllText($dst, $content, $Utf8Bom)
            }
            $assets = @('installer\install.xaml', 'art\armored_dawn.png', 'art\console.png', 'art\instruments.png', 'art\fonts\Command.ttf', 'art\fonts\OFL.txt')
            $files = @('SoloAlert.exe', 'install_ui.ps1', 'uninstall.ps1')
            foreach ($asset in $assets) {
                Copy-Item -LiteralPath (Join-Path $ProjectRoot $asset) -Destination $SourceDir
                $files += Split-Path -Leaf $asset
            }
            $fileNames = for ($i = 0; $i -lt $files.Count; $i++) { 'FILE{0}="{1}"' -f $i, $files[$i] }
            $fileRefs = for ($i = 0; $i -lt $files.Count; $i++) { "%FILE$i%=" }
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
FriendlyName=SoloAlert v$AppVersion Setup
AppLaunched=powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File install_ui.ps1 -AppVersion $AppVersion
PostInstallCmd=<None>
AdminQuietInstCmd=powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File install_ui.ps1 -AppVersion $AppVersion -Silent
UserQuietInstCmd=powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File install_ui.ps1 -AppVersion $AppVersion -Silent
SourceFiles=SourceFiles
[Strings]
InstallPrompt=
DisplayLicense=
FinishMessage=
$( $fileNames -join "`r`n" )
[SourceFiles]
SourceFiles0=$SourceDir
[SourceFiles0]
$( $fileRefs -join "`r`n" )
"@
            [System.IO.File]::WriteAllText($SedPath, $SedContent, [System.Text.Encoding]::ASCII)
            $proc = Start-Process -FilePath "iexpress.exe" -ArgumentList "/N", "/Q", $SedPath -Wait -PassThru -WindowStyle Hidden
            if ($proc.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $SetupPath)) {
                throw "IExpress 安装包构建失败 (ExitCode=$($proc.ExitCode))"
            }
            $SetupSizeMB = [Math]::Round((Get-Item -LiteralPath $SetupPath).Length / 1MB, 2)
            Copy-Item -LiteralPath $SetupPath -Destination $BuildDir -Force
            Write-Host "已生成 $BuildDir\SoloAlert.exe ($ExeSizeMB MB)、绿色包 ($ZipSizeMB MB) 和 SoloAlert_Setup.exe ($SetupSizeMB MB)" -ForegroundColor Green
        }
    } else {
        Write-Host "已生成 $BuildDir\SoloAlert.exe ($ExeSizeMB MB) 和绿色便携包 ($ZipSizeMB MB)" -ForegroundColor Green
    }
} finally {
    if (Test-Path -LiteralPath $StageDir) {
        $resolved = (Resolve-Path -LiteralPath $StageDir).Path
        if ($resolved -eq $StageDir) {
            Remove-Item -LiteralPath $resolved -Recurse -Force
        }
    }
}
