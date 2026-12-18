param(
    [switch]$Silent,
    [string]$InstallDir = "",
    [string]$AppVersion = "1.0.0"
)

$ErrorActionPreference = "Stop"
$SourceDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ExeSource = Join-Path $SourceDir "SoloAlert.exe"
$UninstSource = Join-Path $SourceDir "uninstall.ps1"

if ([string]::IsNullOrWhiteSpace($InstallDir)) {
    $InstallDir = Join-Path $env:LOCALAPPDATA "Programs\SoloAlert"
}

function Invoke-InstallFiles {
    param(
        [string]$TargetDir,
        [bool]$CreateDesktop,
        [bool]$CreateStartMenu,
        [scriptblock]$OnProgress
    )

    if ([string]::IsNullOrWhiteSpace($TargetDir)) {
        throw "安装路径不能为空。"
    }
    $running = Get-Process -Name "SoloAlert" -ErrorAction SilentlyContinue
    if ($running) {
        if ($OnProgress) { & $OnProgress 8 "正在关闭运行中的 SoloAlert..." }
        $running | Stop-Process -Force -ErrorAction Stop
        Start-Sleep -Milliseconds 400
    }
    if ($OnProgress) { & $OnProgress 15 "正在创建安装目录..." }
    New-Item -ItemType Directory -Force -Path $TargetDir | Out-Null

    if ($OnProgress) { & $OnProgress 35 "正在复制 SoloAlert.exe 主程序..." }
    $DestExe = Join-Path $TargetDir "SoloAlert.exe"
    Copy-Item -Force $ExeSource $DestExe

    if ($OnProgress) { & $OnProgress 65 "正在写入卸载程序..." }
    $DestUninstPs = Join-Path $TargetDir "uninstall.ps1"
    Copy-Item -Force $UninstSource $DestUninstPs

    $UninstCmd = Join-Path $TargetDir "Uninstall.cmd"
    $CmdBody = "@echo off`r`npowershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"%~dp0uninstall.ps1`"`r`n"
    [System.IO.File]::WriteAllText($UninstCmd, $CmdBody, [System.Text.Encoding]::ASCII)

    $WshShell = New-Object -ComObject WScript.Shell

    if ($CreateDesktop) {
        if ($OnProgress) { & $OnProgress 80 "正在创建桌面快捷方式..." }
        $DesktopPath = [Environment]::GetFolderPath("Desktop")
        $LnkPath = Join-Path $DesktopPath "SoloAlert (孤军警戒).lnk"
        $Shortcut = $WshShell.CreateShortcut($LnkPath)
        $Shortcut.TargetPath = $DestExe
        $Shortcut.WorkingDirectory = $TargetDir
        $Shortcut.IconLocation = "$DestExe,0"
        $Shortcut.Description = "SoloAlert - 红警风即时战略游戏"
        $Shortcut.Save()
    }

    if ($CreateStartMenu) {
        if ($OnProgress) { & $OnProgress 90 "正在创建开始菜单快捷方式..." }
        $StartPrograms = Join-Path ([Environment]::GetFolderPath("Programs")) "SoloAlert"
        New-Item -ItemType Directory -Force -Path $StartPrograms | Out-Null

        $LnkGame = Join-Path $StartPrograms "SoloAlert (孤军警戒).lnk"
        $S1 = $WshShell.CreateShortcut($LnkGame)
        $S1.TargetPath = $DestExe
        $S1.WorkingDirectory = $TargetDir
        $S1.IconLocation = "$DestExe,0"
        $S1.Save()

        $LnkUninst = Join-Path $StartPrograms "卸载 SoloAlert.lnk"
        $S2 = $WshShell.CreateShortcut($LnkUninst)
        $S2.TargetPath = "powershell.exe"
        $S2.Arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$DestUninstPs`""
        $S2.WorkingDirectory = $TargetDir
        $S2.IconLocation = "$DestExe,0"
        $S2.Save()
    }

    if ($OnProgress) { & $OnProgress 96 "正在注册系统应用信息..." }
    $RegPath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\SoloAlert"
    New-Item -Path $RegPath -Force | Out-Null
    $SizeKB = [int][Math]::Ceiling((Get-Item $DestExe).Length / 1KB)
    Set-ItemProperty -Path $RegPath -Name "DisplayName" -Value "SoloAlert (孤军警戒)"
    Set-ItemProperty -Path $RegPath -Name "DisplayVersion" -Value $AppVersion
    Set-ItemProperty -Path $RegPath -Name "Publisher" -Value "SoloAlert Studio"
    Set-ItemProperty -Path $RegPath -Name "DisplayIcon" -Value "$DestExe,0"
    Set-ItemProperty -Path $RegPath -Name "InstallLocation" -Value $TargetDir
    Set-ItemProperty -Path $RegPath -Name "UninstallString" -Value "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$DestUninstPs`""
    Set-ItemProperty -Path $RegPath -Name "QuietUninstallString" -Value "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$DestUninstPs`" -Silent"
    Set-ItemProperty -Path $RegPath -Name "EstimatedSize" -Value $SizeKB -Type DWord
    Set-ItemProperty -Path $RegPath -Name "NoModify" -Value 1 -Type DWord
    Set-ItemProperty -Path $RegPath -Name "NoRepair" -Value 1 -Type DWord

    if ($OnProgress) { & $OnProgress 100 "安装完成!" }
}

if ($Silent) {
    Invoke-InstallFiles -TargetDir $InstallDir -CreateDesktop $true -CreateStartMenu $true -OnProgress $null
    exit 0
}

Add-Type -AssemblyName PresentationFramework, System.Windows.Forms
$reader = [System.Xml.XmlReader]::Create((Join-Path $SourceDir 'install.xaml'))
try {
    $window = [Windows.Markup.XamlReader]::Load($reader)
} finally {
    $reader.Dispose()
}
$window.Title = "孤军警戒 · SoloAlert v$AppVersion 安装向导"
$workArea = [Windows.SystemParameters]::WorkArea
$scale = [Math]::Min(1.0, [Math]::Min($workArea.Width / $window.Width, $workArea.Height / $window.Height))
$window.Width *= $scale
$window.Height *= $scale
$window.Add_MouseLeftButtonDown({ $window.DragMove() })

$directory = $window.FindName('Directory')
$directory.Text = $InstallDir
$browse = $window.FindName('Browse')
$options = $window.FindName('Options')
$launch = $window.FindName('Launch')
$status = $window.FindName('Status')
$readout = $window.FindName('Readout')
$readout.Text = "v$AppVersion"
$progress = $window.FindName('Progress')
$install = $window.FindName('Install')
$cancel = $window.FindName('Cancel')

$browse.Add_Click({
    $dialog = [Windows.Forms.FolderBrowserDialog]::new()
    try {
        $dialog.SelectedPath = $directory.Text
        if ($dialog.ShowDialog() -eq [Windows.Forms.DialogResult]::OK) {
            $directory.Text = Join-Path $dialog.SelectedPath 'SoloAlert'
        }
    } finally {
        $dialog.Dispose()
    }
})

$window.Add_Closing({ param($sender, $eventArgs) $eventArgs.Cancel = -not $cancel.IsEnabled })
$install.Add_Click({
    $target = $directory.Text.Trim()
    if ($progress.Value -eq 100) {
        if ($launch.IsChecked) {
            Start-Process -FilePath (Join-Path $target 'SoloAlert.exe') -WorkingDirectory $target
        }
        $window.Close()
        return
    }

    $options.IsEnabled = $install.IsEnabled = $cancel.IsEnabled = $false
    $install.Content = '正在安装'
    try {
        Invoke-InstallFiles -TargetDir $target -CreateDesktop $window.FindName('Desktop').IsChecked -CreateStartMenu $window.FindName('StartMenu').IsChecked -OnProgress {
            param($pct, $msg)
            $progress.Value = $pct
            $status.Text = $msg
            $readout.Text = "$pct%"
            $window.Dispatcher.Invoke([action]{}, [Windows.Threading.DispatcherPriority]::Background)
        }
        $install.Content = if ($launch.IsChecked) { '启动游戏' } else { '完成' }
        $cancel.Visibility = 'Collapsed'
    } catch {
        $progress.Value = 0
        $readout.Text = "v$AppVersion"
        $status.Text = '安装失败'
        $install.Content = '重新安装'
        $options.IsEnabled = $true
        [Windows.MessageBox]::Show($window, $_.Exception.Message, '安装失败', 'OK', 'Error') | Out-Null
    } finally {
        $install.IsEnabled = $cancel.IsEnabled = $true
    }
})

[void]$window.ShowDialog()
