param(
    [switch]$Silent,
    [string]$InstallDir = ""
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
    Set-ItemProperty -Path $RegPath -Name "DisplayVersion" -Value "1.0.0"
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

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
try {
    Add-Type -Namespace Win32 -Name NativeDpi -MemberDefinition '[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();' -ErrorAction SilentlyContinue
    [Win32.NativeDpi]::SetProcessDPIAware() | Out-Null
} catch {}
[System.Windows.Forms.Application]::EnableVisualStyles()

$form = New-Object System.Windows.Forms.Form
$form.Text = "SoloAlert (孤军警戒) v1.0.0 - 安装向导"
$form.Size = New-Object System.Drawing.Size(540, 390)
$form.StartPosition = "CenterScreen"
$form.FormBorderStyle = "FixedDialog"
$form.MaximizeBox = $false
$form.BackColor = [System.Drawing.Color]::FromArgb(20, 24, 31)
$form.ForeColor = [System.Drawing.Color]::FromArgb(232, 238, 246)
$form.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 9.5)

$header = New-Object System.Windows.Forms.Panel
$header.Location = New-Object System.Drawing.Point(0, 0)
$header.Size = New-Object System.Drawing.Size(540, 74)
$header.BackColor = [System.Drawing.Color]::FromArgb(128, 26, 24)
$form.Controls.Add($header)

$titleLbl = New-Object System.Windows.Forms.Label
$titleLbl.Text = "SOLO ALERT · 孤军警戒  v1.0.0"
$titleLbl.Font = New-Object System.Drawing.Font("Microsoft YaHei UI", 15, [System.Drawing.FontStyle]::Bold)
$titleLbl.ForeColor = [System.Drawing.Color]::FromArgb(255, 236, 196)
$titleLbl.Location = New-Object System.Drawing.Point(20, 12)
$titleLbl.AutoSize = $true
$header.Controls.Add($titleLbl)

$subLbl = New-Object System.Windows.Forms.Label
$subLbl.Text = "红警风即时战略游戏 · Windows 桌面安装程序"
$subLbl.ForeColor = [System.Drawing.Color]::FromArgb(245, 200, 175)
$subLbl.Location = New-Object System.Drawing.Point(22, 44)
$subLbl.AutoSize = $true
$header.Controls.Add($subLbl)

$dirLbl = New-Object System.Windows.Forms.Label
$dirLbl.Text = "目标安装文件夹："
$dirLbl.Location = New-Object System.Drawing.Point(22, 92)
$dirLbl.AutoSize = $true
$form.Controls.Add($dirLbl)

$dirBox = New-Object System.Windows.Forms.TextBox
$dirBox.Text = $InstallDir
$dirBox.Location = New-Object System.Drawing.Point(22, 118)
$dirBox.Size = New-Object System.Drawing.Size(392, 26)
$dirBox.BackColor = [System.Drawing.Color]::FromArgb(14, 17, 23)
$dirBox.ForeColor = [System.Drawing.Color]::White
$form.Controls.Add($dirBox)

$browseBtn = New-Object System.Windows.Forms.Button
$browseBtn.Text = "浏览..."
$browseBtn.Location = New-Object System.Drawing.Point(424, 117)
$browseBtn.Size = New-Object System.Drawing.Size(82, 28)
$browseBtn.BackColor = [System.Drawing.Color]::FromArgb(44, 52, 66)
$browseBtn.FlatStyle = "Flat"
$browseBtn.Add_Click({
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.SelectedPath = $dirBox.Text
    if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
        $dirBox.Text = Join-Path $dlg.SelectedPath "SoloAlert"
    }
})
$form.Controls.Add($browseBtn)

$chkDesktop = New-Object System.Windows.Forms.CheckBox
$chkDesktop.Text = "创建桌面快捷方式"
$chkDesktop.Checked = $true
$chkDesktop.Location = New-Object System.Drawing.Point(24, 160)
$chkDesktop.AutoSize = $true
$form.Controls.Add($chkDesktop)

$chkStart = New-Object System.Windows.Forms.CheckBox
$chkStart.Text = "创建开始菜单快捷方式与卸载入口"
$chkStart.Checked = $true
$chkStart.Location = New-Object System.Drawing.Point(200, 160)
$chkStart.AutoSize = $true
$form.Controls.Add($chkStart)

$chkLaunch = New-Object System.Windows.Forms.CheckBox
$chkLaunch.Text = "安装完成后立即启动 SoloAlert"
$chkLaunch.Checked = $true
$chkLaunch.Location = New-Object System.Drawing.Point(24, 192)
$chkLaunch.AutoSize = $true
$form.Controls.Add($chkLaunch)

$statusLbl = New-Object System.Windows.Forms.Label
$statusLbl.Text = "准备就绪，点击「立即安装」开始部署游戏。"
$statusLbl.ForeColor = [System.Drawing.Color]::FromArgb(165, 200, 225)
$statusLbl.Location = New-Object System.Drawing.Point(22, 232)
$statusLbl.Size = New-Object System.Drawing.Size(484, 22)
$form.Controls.Add($statusLbl)

$progBar = New-Object System.Windows.Forms.ProgressBar
$progBar.Location = New-Object System.Drawing.Point(22, 260)
$progBar.Size = New-Object System.Drawing.Size(484, 20)
$progBar.Minimum = 0
$progBar.Maximum = 100
$form.Controls.Add($progBar)

$installBtn = New-Object System.Windows.Forms.Button
$installBtn.Text = "立即安装"
$installBtn.Location = New-Object System.Drawing.Point(296, 300)
$installBtn.Size = New-Object System.Drawing.Size(110, 36)
$installBtn.BackColor = [System.Drawing.Color]::FromArgb(175, 38, 34)
$installBtn.ForeColor = [System.Drawing.Color]::White
$installBtn.FlatStyle = "Flat"
$form.Controls.Add($installBtn)

$cancelBtn = New-Object System.Windows.Forms.Button
$cancelBtn.Text = "取消"
$cancelBtn.Location = New-Object System.Drawing.Point(416, 300)
$cancelBtn.Size = New-Object System.Drawing.Size(90, 36)
$cancelBtn.BackColor = [System.Drawing.Color]::FromArgb(44, 52, 66)
$cancelBtn.FlatStyle = "Flat"
$cancelBtn.Add_Click({ $form.Close() })
$form.Controls.Add($cancelBtn)

$installBtn.Add_Click({
    $installBtn.Enabled = $false
    $cancelBtn.Enabled = $false
    $browseBtn.Enabled = $false
    $dirBox.Enabled = $false
    try {
        $target = $dirBox.Text.Trim()
        Invoke-InstallFiles -TargetDir $target -CreateDesktop $chkDesktop.Checked -CreateStartMenu $chkStart.Checked -OnProgress {
            param($pct, $msg)
            $progBar.Value = $pct
            $statusLbl.Text = $msg
            [System.Windows.Forms.Application]::DoEvents()
        }
        [System.Windows.Forms.MessageBox]::Show("SoloAlert (孤军警戒) 已安装成功！", "安装完成", "OK", "Information") | Out-Null
        if ($chkLaunch.Checked) {
            Start-Process -FilePath (Join-Path $target "SoloAlert.exe") -WorkingDirectory $target
        }
        $form.Close()
    } catch {
        [System.Windows.Forms.MessageBox]::Show("安装失败: $($_.Exception.Message)", "错误", "OK", "Error") | Out-Null
        $installBtn.Enabled = $true
        $cancelBtn.Enabled = $true
        $browseBtn.Enabled = $true
        $dirBox.Enabled = $true
    }
})

[void]$form.ShowDialog()
