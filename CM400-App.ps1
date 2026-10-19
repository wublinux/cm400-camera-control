param(
    [switch]$CheckOnly,
    [string]$RenderPath,
    [ValidateSet('Picture','Experiment','Info')][string]$RenderTab='Picture',
    [switch]$UiSmokeTest,
    [ValidateSet(0,1,2)][int]$UiFeatureTest=0,
    [switch]$TraySmokeTest
)
$ErrorActionPreference='Stop'
$script:cameraAppMutex=$null
$script:cameraAppMutexHeld=$false
$script:cameraShowEvent=$null
$cameraInteractive= -not ($CheckOnly -or $RenderPath -or $UiSmokeTest -or $UiFeatureTest)
if ($cameraInteractive) {
    $cameraInstanceSuffix=if ($TraySmokeTest) { '.Test.'+$PID } else { '' }
    $script:cameraAppMutex=New-Object Threading.Mutex($false,('Local\Cm400ResearchTrayApp'+$cameraInstanceSuffix))
    try { $script:cameraAppMutexHeld=$script:cameraAppMutex.WaitOne(0) }
    catch [Threading.AbandonedMutexException] { $script:cameraAppMutexHeld=$true }
    $script:cameraShowEvent=New-Object Threading.EventWaitHandle($false,[Threading.EventResetMode]::AutoReset,('Local\Cm400ResearchShowWindow'+$cameraInstanceSuffix))
    if (-not $script:cameraAppMutexHeld) {
        [void]$script:cameraShowEvent.Set()
        $script:cameraShowEvent.Dispose()
        $script:cameraAppMutex.Dispose()
        'Existing CM400 app notified to show its window.'
        return
    }
}
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
if (-not ('Cm400Research.PictureSettings' -as [type])) {
    Add-Type -Path @(
        (Join-Path $PSScriptRoot 'CameraProbe.cs'),
        (Join-Path $PSScriptRoot 'CameraCapabilities.cs'),
        (Join-Path $PSScriptRoot 'CameraMotor.cs'),
        (Join-Path $PSScriptRoot 'CameraSettings.cs'),
        (Join-Path $PSScriptRoot 'CameraFeatureExperiment.cs'),
        (Join-Path $PSScriptRoot 'CameraTray.cs')
    )
}
foreach ($cameraMethod in @('MoveMotor','ReadPictureSettings','SetPictureSetting','TrialFeature')) {
    if (-not [Cm400Research.Probe].GetMethod($cameraMethod)) { throw '请在新的 PowerShell 进程中启动控制窗口。' }
}
$script:cameraControlRoot=$PSScriptRoot
if ($CheckOnly) {
    [ordered]@{
        CapturedAt=[DateTimeOffset]::UtcNow.ToString('o')
        Picture=[Cm400Research.Probe]::ReadPictureSettings()
        Extension=[Cm400Research.Probe]::Capture()
        Capabilities=[Cm400Research.Probe]::CaptureCapabilities()
    } | ConvertTo-Json -Depth 14 | Set-Content -LiteralPath (Join-Path $PSScriptRoot 'cm400-control-preflight.json') -Encoding utf8
    'App dependencies and read-only device checks passed; no setting or motor command sent.'
    exit 0
}

[Windows.Forms.Application]::EnableVisualStyles()
$script:cameraConnected=$false
$script:cameraBusy=$false
$script:cameraUiRefresh=$false
$script:cameraRows=[ordered]@{}
$script:pendingPictureSettings=@{}
$script:cameraLatestSettings=$null
$script:cameraBeforeFeature=$null
$script:cameraRecoveryAttempts=0
$script:cameraExitRequested=$false
$script:cameraTrayHintShown=$false
$script:cameraTrayIcon=$null
$script:cameraTrayUp=$null
$script:cameraTrayDown=$null
$script:cameraTrayRead=$null
$cameraForm=New-Object Windows.Forms.Form
$cameraForm.Text='CM400 摄像头控制'
$cameraForm.ClientSize=New-Object Drawing.Size(760,754)
$cameraForm.FormBorderStyle='FixedSingle'
$cameraForm.MaximizeBox=$false
$cameraForm.StartPosition='CenterScreen'
$cameraForm.Font=New-Object Drawing.Font('Microsoft YaHei UI',10)
$cameraForm.BackColor=[Drawing.Color]::FromArgb(248,250,253)

function New-CameraLabel($Parent,[string]$Text,[int]$X,[int]$Y,[int]$Width,[int]$Height) {
    $cameraLabel=New-Object Windows.Forms.Label
    $cameraLabel.Text=$Text
    $cameraLabel.Location=New-Object Drawing.Point($X,$Y)
    $cameraLabel.Size=New-Object Drawing.Size($Width,$Height)
    $Parent.Controls.Add($cameraLabel)
    return $cameraLabel
}
function New-CameraButton($Parent,[string]$Text,[int]$X,[int]$Y,[int]$Width,[int]$Height) {
    $cameraButton=New-Object Windows.Forms.Button
    $cameraButton.Text=$Text
    $cameraButton.Location=New-Object Drawing.Point($X,$Y)
    $cameraButton.Size=New-Object Drawing.Size($Width,$Height)
    $cameraButton.FlatStyle='Flat'
    $cameraButton.BackColor=[Drawing.Color]::White
    $Parent.Controls.Add($cameraButton)
    return $cameraButton
}
function Write-CameraLog([string]$File,$Result) {
    try { $Result | ConvertTo-Json -Depth 12 -Compress | Add-Content -LiteralPath (Join-Path $script:cameraControlRoot $File) -Encoding utf8 }
    catch { }
}
function Write-CameraError($ErrorRecord) {
    try { ([DateTimeOffset]::UtcNow.ToString('o')+' '+$ErrorRecord.Exception.Message) | Add-Content -LiteralPath (Join-Path $script:cameraControlRoot 'cm400-control-errors.log') -Encoding utf8 }
    catch { }
}

$cameraTitle=New-CameraLabel $cameraForm 'CM400 摄像头控制' 24 18 430 40
$cameraTitle.Font=New-Object Drawing.Font('Microsoft YaHei UI',21,[Drawing.FontStyle]::Bold)
$cameraSubtitle=New-CameraLabel $cameraForm '升降 · 变焦 · 画面调节' 27 64 410 25
$cameraSubtitle.ForeColor=[Drawing.Color]::FromArgb(88,96,113)
$cameraConnectionLabel=New-CameraLabel $cameraForm '正在检测摄像头…' 474 30 260 32
$cameraUp=New-CameraButton $cameraForm '↑  升起' 24 103 344 55
$cameraUp.BackColor=[Drawing.Color]::FromArgb(38,94,210)
$cameraUp.ForeColor=[Drawing.Color]::White
$cameraDown=New-CameraButton $cameraForm '↓  收回' 392 103 344 55
foreach ($cameraButton in @($cameraUp,$cameraDown)) { $cameraButton.Font=New-Object Drawing.Font('Microsoft YaHei UI',15,[Drawing.FontStyle]::Bold) }

$cameraTabs=New-Object Windows.Forms.TabControl
$cameraTabs.Location=New-Object Drawing.Point(24,177)
$cameraTabs.Size=New-Object Drawing.Size(712,461)
$cameraForm.Controls.Add($cameraTabs)
$cameraPicturePage=New-Object Windows.Forms.TabPage
$cameraPicturePage.Text='画面调节'
$cameraExperimentPage=New-Object Windows.Forms.TabPage
$cameraExperimentPage.Text='扩展实验'
$cameraInfoPage=New-Object Windows.Forms.TabPage
$cameraInfoPage.Text='设备信息'
foreach ($cameraPage in @($cameraPicturePage,$cameraExperimentPage,$cameraInfoPage)) {
    $cameraPage.BackColor=[Drawing.Color]::White
    $cameraTabs.TabPages.Add($cameraPage)
}

$cameraRowDefinitions=@(
    @{Name='Zoom';Label='画面变焦';Min=0;Max=40},
    @{Name='Brightness';Label='亮度';Min=0;Max=200},
    @{Name='Contrast';Label='对比度';Min=0;Max=200},
    @{Name='Hue';Label='色调';Min=0;Max=360},
    @{Name='Saturation';Label='饱和度';Min=0;Max=200},
    @{Name='Sharpness';Label='锐度';Min=0;Max=200},
    @{Name='BacklightCompensation';Label='背光补偿';Min=0;Max=32}
)
$cameraRowIndex=0
foreach ($cameraDefinition in $cameraRowDefinitions) {
    $cameraY=20+47*$cameraRowIndex
    $cameraLabel=New-CameraLabel $cameraPicturePage $cameraDefinition.Label 20 ($cameraY+5) 116 29
    $cameraTrack=New-Object Windows.Forms.TrackBar
    $cameraTrack.Location=New-Object Drawing.Point(137,$cameraY)
    $cameraTrack.Size=New-Object Drawing.Size(326,35)
    $cameraTrack.Minimum=$cameraDefinition.Min
    $cameraTrack.Maximum=$cameraDefinition.Max
    $cameraTrack.TickStyle='None'
    $cameraPicturePage.Controls.Add($cameraTrack)
    $cameraNumber=New-Object Windows.Forms.NumericUpDown
    $cameraNumber.Location=New-Object Drawing.Point(478,($cameraY+2))
    $cameraNumber.Size=New-Object Drawing.Size(75,30)
    $cameraNumber.Minimum=$cameraDefinition.Min
    $cameraNumber.Maximum=$cameraDefinition.Max
    $cameraPicturePage.Controls.Add($cameraNumber)
    $cameraReadout=New-CameraLabel $cameraPicturePage '未读取' 568 ($cameraY+5) 118 29
    $cameraReadout.Font=New-Object Drawing.Font('Microsoft YaHei UI',9)
    $cameraReadout.ForeColor=[Drawing.Color]::FromArgb(88,96,113)
    $cameraRow=@{Name=$cameraDefinition.Name;Label=$cameraDefinition.Label;Track=$cameraTrack;Number=$cameraNumber;Readout=$cameraReadout;Supported=$false;Default=0}
    $cameraTrack.Tag=$cameraRow
    $cameraNumber.Tag=$cameraRow
    $script:cameraRows[$cameraDefinition.Name]=$cameraRow
    $cameraTrack.Add_ValueChanged({
        param($sender,$eventArgs)
        if ($script:cameraUiRefresh) { return }
        $row=$sender.Tag
        $script:cameraUiRefresh=$true
        try { $row.Number.Value=$sender.Value } finally { $script:cameraUiRefresh=$false }
        Queue-CameraSetting $row.Name $sender.Value
    })
    $cameraNumber.Add_ValueChanged({
        param($sender,$eventArgs)
        if ($script:cameraUiRefresh) { return }
        $row=$sender.Tag
        $script:cameraUiRefresh=$true
        try { $row.Track.Value=[int]$sender.Value } finally { $script:cameraUiRefresh=$false }
        Queue-CameraSetting $row.Name ([int]$sender.Value)
    })
    $cameraRowIndex++
}
$cameraPowerLabel=New-CameraLabel $cameraPicturePage '抗闪烁' 20 358 116 30
$cameraPower=New-Object Windows.Forms.ComboBox
$cameraPower.Location=New-Object Drawing.Point(141,355)
$cameraPower.Size=New-Object Drawing.Size(205,32)
$cameraPower.DropDownStyle='DropDownList'
[void]$cameraPower.Items.AddRange(@('50 Hz','60 Hz'))
$cameraPicturePage.Controls.Add($cameraPower)
$cameraPowerReadout=New-CameraLabel $cameraPicturePage '未读取' 369 358 300 30
$script:cameraRows['PowerlineFrequency']=@{Name='PowerlineFrequency';Label='抗闪烁';Combo=$cameraPower;Readout=$cameraPowerReadout;Supported=$false;Default=2}
$cameraPower.Add_SelectionChangeCommitted({ Queue-CameraSetting 'PowerlineFrequency' ($cameraPower.SelectedIndex+1) })
$cameraPictureHint=New-CameraLabel $cameraPicturePage '调整后自动应用。启动和读取当前值不会修改参数。' 20 402 657 28
$cameraPictureHint.Font=New-Object Drawing.Font('Microsoft YaHei UI',9)
$cameraPictureHint.ForeColor=[Drawing.Color]::FromArgb(88,96,113)

$cameraExperimentTitle=New-CameraLabel $cameraExperimentPage '扩展项 5 · 继续辨认功能' 20 24 660 35
$cameraExperimentTitle.Font=New-Object Drawing.Font('Microsoft YaHei UI',14,[Drawing.FontStyle]::Bold)
$cameraExperimentText=New-CameraLabel $cameraExperimentPage "已测试：两个值会中断视频；控制接口恢复后尝试还原画面参数。`r`n视频需刷新预览。具体功能与两种值的区别尚未确认，请现场观察。" 20 72 660 77
$cameraFeatureOne=New-CameraButton $cameraExperimentPage '测试值 1' 20 170 311 55
$cameraFeatureTwo=New-CameraButton $cameraExperimentPage '测试值 2' 352 170 311 55
$cameraFeatureOne.Tag=1
$cameraFeatureTwo.Tag=2
$cameraExperimentStatus=New-CameraLabel $cameraExperimentPage '尚未发送本次试验。' 20 252 660 65
$cameraTiltHint=New-CameraLabel $cameraExperimentPage '说明书提到电动 5°–14°俯仰，控制入口尚未确认。' 20 352 660 60
$cameraTiltHint.ForeColor=[Drawing.Color]::FromArgb(88,96,113)
$cameraInfoText=New-CameraLabel $cameraInfoPage '正在读取设备信息…' 20 24 660 391
$cameraInfoText.Font=New-Object Drawing.Font('Microsoft YaHei UI',11)

$cameraStatusLabel=New-CameraLabel $cameraForm '准备就绪。' 27 651 707 43
$cameraReconnect=New-CameraButton $cameraForm '读取当前值' 24 707 139 33
$cameraDefaults=New-CameraButton $cameraForm '恢复默认画面' 177 707 150 33
$cameraPreview=New-CameraButton $cameraForm '打开画面预览' 341 707 148 33
$cameraFooter=New-CameraLabel $cameraForm '关闭窗口后在托盘运行。' 511 713 225 26
$cameraFooter.Font=New-Object Drawing.Font('Microsoft YaHei UI',9)
$cameraFooter.ForeColor=[Drawing.Color]::FromArgb(88,96,113)

$cameraWriteTimer=New-Object Windows.Forms.Timer
$cameraWriteTimer.Interval=350
$cameraCooldown=New-Object Windows.Forms.Timer
$cameraCooldown.Interval=2500
$cameraRecovery=New-Object Windows.Forms.Timer
$cameraRecovery.Interval=1000

function Update-CameraControlButtons {
    $cameraReady=$script:cameraConnected -and -not $script:cameraBusy
    foreach ($button in @($cameraUp,$cameraDown,$cameraFeatureOne,$cameraFeatureTwo,$cameraDefaults)) { $button.Enabled=$cameraReady }
    $cameraReconnect.Enabled=-not $script:cameraBusy
    if ($null -ne $script:cameraTrayUp) {
        $script:cameraTrayUp.Enabled=$cameraReady
        $script:cameraTrayDown.Enabled=$cameraReady
        $script:cameraTrayRead.Enabled=-not $script:cameraBusy
        $trayState=if ($script:cameraBusy) { '正在操作' } elseif ($script:cameraConnected) { '已连接' } else { '未连接' }
        $script:cameraTrayIcon.Text='CM400 摄像头控制 · '+$trayState
    }
    foreach ($row in $script:cameraRows.Values) {
        $enabled=$cameraReady -and $row.Supported
        if ($row.ContainsKey('Track')) { $row.Track.Enabled=$enabled; $row.Number.Enabled=$enabled }
        if ($row.ContainsKey('Combo')) { $row.Combo.Enabled=$enabled }
    }
}
function Apply-CameraSettings($Settings) {
    $script:cameraLatestSettings=$Settings
    $script:cameraUiRefresh=$true
    try {
        foreach ($control in $Settings.Controls) {
            if (-not $script:cameraRows.Contains($control.Name)) { continue }
            $row=$script:cameraRows[$control.Name]
            $row.Supported=$control.Supported -and $null -ne $control.Current -and $null -ne $control.Step -and $control.Step -gt 0
            if (-not $row.Supported) { $row.Readout.Text='当前不可用'; continue }
            $row.Default=[int]$control.Default
            $row.Minimum=[int]$control.Minimum
            $row.Maximum=[int]$control.Maximum
            $row.Step=[int]$control.Step
            $valid=$control.Current -ge $control.Minimum -and $control.Current -le $control.Maximum
            if ($control.Name -eq 'PowerlineFrequency' -and $control.Current -notin @(1,2)) { $valid=$false }
            $display=if ($valid) { [int]$control.Current } else { [int]$control.Default }
            $display=[Math]::Min($row.Maximum,[Math]::Max($row.Minimum,$display))
            if ($row.ContainsKey('Track')) {
                $row.Track.Minimum=$row.Minimum; $row.Track.Maximum=$row.Maximum; $row.Track.SmallChange=$row.Step
                $row.Number.Minimum=$row.Minimum; $row.Number.Maximum=$row.Maximum; $row.Number.Increment=$row.Step
                $row.Track.Value=$display; $row.Number.Value=$display
            } else { $row.Combo.SelectedIndex=[Math]::Max(0,[Math]::Min(1,$display-1)) }
            $row.Readout.Text=if ($valid) { '当前 '+$control.Current } else { '回读异常 '+$control.Current }
            $row.Readout.ForeColor=if ($valid) { [Drawing.Color]::FromArgb(88,96,113) } else { [Drawing.Color]::FromArgb(180,103,0) }
        }
    } finally { $script:cameraUiRefresh=$false }
    $script:cameraConnected=$true
    $cameraConnectionLabel.Text='已连接 · CM400'
    $cameraConnectionLabel.ForeColor=[Drawing.Color]::FromArgb(27,120,76)
    Update-CameraControlButtons
}
function Clear-CameraSettingQueue {
    $cameraWriteTimer.Stop()
    $script:pendingPictureSettings=@{}
}
function Find-CameraConnection {
    Clear-CameraSettingQueue
    try {
        Apply-CameraSettings ([Cm400Research.Probe]::ReadPictureSettings())
        $capabilities=[Cm400Research.Probe]::CaptureCapabilities()
        $formatLines=@($capabilities.Formats | Select-Object Encoding,Width,Height,DefaultFps -Unique | ForEach-Object { '{0}  {1}×{2}  {3:0} fps' -f $_.Encoding,$_.Width,$_.Height,$_.DefaultFps })
        $cameraInfoText.Text="设备：CM400`r`n视频格式（设备声明）：`r`n"+($formatLines -join "`r`n")+"`r`n`r`n说明书镜头：2.95 mm · F2.0 · 73°`r`n说明书俯仰：电动 5°–14°，控制尚未确认`r`nUSB 麦克风：当前配置未检测到音频接口"
        $cameraStatusLabel.Text='已读取当前参数。拖动滑块或输入数值即可调整画面。'
    } catch {
        $script:cameraConnected=$false
        $cameraConnectionLabel.Text='未连接摄像头'
        $cameraConnectionLabel.ForeColor=[Drawing.Color]::FromArgb(170,52,52)
        $cameraStatusLabel.Text='请连接 CM400，再点击“读取当前值”。'
        Write-CameraError $_
    }
    Update-CameraControlButtons
}
function Queue-CameraSetting([string]$Name,[int]$Value) {
    if ($script:cameraUiRefresh -or $script:cameraBusy -or -not $script:cameraConnected) { return }
    $script:pendingPictureSettings[$Name]=$Value
    $script:cameraRows[$Name].Readout.Text='待应用 '+$Value
    $cameraWriteTimer.Stop(); $cameraWriteTimer.Start()
}
function Flush-CameraSettings {
    if ($script:cameraBusy) { return }
    $cameraWriteTimer.Stop()
    if (-not $script:pendingPictureSettings.Count) { return }
    $pending=$script:pendingPictureSettings
    $script:pendingPictureSettings=@{}
    $script:cameraBusy=$true
    Update-CameraControlButtons
    try {
        foreach ($name in @($pending.Keys)) {
            $result=[Cm400Research.Probe]::SetPictureSetting($name,[int]$pending[$name])
            Write-CameraLog 'cm400-picture-commands.jsonl' $result
            if (-not $result.CommandAccepted -or -not $result.ReadBackMatches) { throw ('参数写入或回读未确认：'+$name) }
            $row=$script:cameraRows[$name]
            $row.Readout.Text='当前 '+$result.After
            $row.Readout.ForeColor=[Drawing.Color]::FromArgb(27,120,76)
            $cameraStatusLabel.Text='已应用'+$row.Label+'：'+$result.After
        }
    } catch {
        $cameraStatusLabel.Text='本次参数未能确认，请点击“读取当前值”检查。'
        Write-CameraError $_
    } finally { $script:cameraBusy=$false; Update-CameraControlButtons }
}
function Send-CameraDirection([string]$Direction) {
    if ($script:cameraBusy -or -not $script:cameraConnected) { return }
    Flush-CameraSettings
    $script:cameraBusy=$true
    Update-CameraControlButtons
    $text=if ($Direction -eq 'Up') { '升起' } else { '收回' }
    try {
        $result=[Cm400Research.Probe]::MoveMotor($Direction)
        Write-CameraLog 'cm400-motor-commands.jsonl' $result
        if (-not $result.CommandAccepted) { throw $result.Error }
        $cameraStatusLabel.Text=if ($result.ReadBackMatches) { '已发送'+$text+'指令，请等待摄像头停止。' } else { '指令已发送，回读未确认，请观察实际动作。' }
    } catch {
        $cameraStatusLabel.Text='升降指令未能确认，请检查连接后读取当前值。'
        Write-CameraError $_
    } finally { $cameraCooldown.Start() }
}
function Send-CameraFeature([byte]$Value) {
    if ($script:cameraBusy -or -not $script:cameraConnected) { return }
    Clear-CameraSettingQueue
    $script:cameraBusy=$true
    Update-CameraControlButtons
    $cameraExperimentStatus.Text='正在发送值 '+$Value+'…'
    try {
        $script:cameraBeforeFeature=[Cm400Research.Probe]::ReadPictureSettings()
        $result=[Cm400Research.Probe]::TrialFeature($Value,$true)
        Write-CameraLog 'cm400-feature-trials.jsonl' $result
        if (-not $result.CommandAccepted) { throw '试验指令未被接受' }
        $script:cameraConnected=$false
        $script:cameraRecoveryAttempts=0
        $cameraConnectionLabel.Text='等待设备重新连接…'
        $cameraConnectionLabel.ForeColor=[Drawing.Color]::FromArgb(180,103,0)
        $cameraExperimentStatus.Text='已发送值 '+$Value+'。正在检测设备重新连接。'
        $cameraStatusLabel.Text='请观察镜头与画面变化。设备恢复后，请刷新预览网页。'
        $cameraRecovery.Start()
    } catch {
        $script:cameraBusy=$false
        $cameraExperimentStatus.Text='试验未能确认，请检查连接。'
        Write-CameraError $_
    }
    Update-CameraControlButtons
}
function Restore-CameraSettingsAfterFeature($DetectedSettings) {
    $changes=@()
    $issues=@()
    if ($null -ne $script:cameraBeforeFeature) {
        foreach ($before in $script:cameraBeforeFeature.Controls) {
            if (-not $before.Supported -or $null -eq $before.Current) { continue }
            $target=[int]$before.Current
            if ($target -lt $before.Minimum -or $target -gt $before.Maximum) { $target=[int]$before.Default }
            if ($before.Name -eq 'PowerlineFrequency' -and $target -notin @(1,2)) { $target=2 }
            $after=@($DetectedSettings.Controls | Where-Object Name -eq $before.Name)
            if ($after.Count -eq 1 -and $after[0].Current -eq $target) { continue }
            try {
                $result=[Cm400Research.Probe]::SetPictureSetting($before.Name,$target)
                Write-CameraLog 'cm400-picture-commands.jsonl' $result
                $changes+=$result
                if (-not $result.CommandAccepted -or -not $result.ReadBackMatches) { $issues+=$before.Name }
            } catch { $issues+=$before.Name; Write-CameraError $_ }
        }
    }
    Write-CameraLog 'cm400-app-reconnections.jsonl' ([ordered]@{
        CapturedAt=[DateTimeOffset]::UtcNow.ToString('o'); Before=$script:cameraBeforeFeature
        Detected=$DetectedSettings; Restored=$changes; Issues=$issues
        Note='Control connection only; refresh the preview to verify video.'
    })
    $script:cameraBeforeFeature=$null
    return ($issues.Count -eq 0)
}
function Restore-CameraDefaults {
    if ($script:cameraBusy -or -not $script:cameraConnected) { return }
    Clear-CameraSettingQueue
    $script:cameraBusy=$true
    Update-CameraControlButtons
    try {
        foreach ($row in $script:cameraRows.Values) {
            if (-not $row.Supported) { continue }
            $result=[Cm400Research.Probe]::SetPictureSetting($row.Name,[int]$row.Default)
            Write-CameraLog 'cm400-picture-commands.jsonl' $result
            if (-not $result.CommandAccepted -or -not $result.ReadBackMatches) { throw ('默认值未能确认：'+$row.Name) }
        }
        Apply-CameraSettings ([Cm400Research.Probe]::ReadPictureSettings())
        $cameraStatusLabel.Text='已恢复画面参数的设备默认值。'
    } catch {
        $cameraStatusLabel.Text='部分默认值未能确认，请读取当前值查看结果。'
        Write-CameraError $_
    } finally { $script:cameraBusy=$false; Update-CameraControlButtons }
}

$cameraWriteTimer.Add_Tick({ Flush-CameraSettings })
$cameraCooldown.Add_Tick({ $cameraCooldown.Stop(); $script:cameraBusy=$false; Update-CameraControlButtons })
$cameraRecovery.Add_Tick({
    $script:cameraRecoveryAttempts++
    try {
        $settings=[Cm400Research.Probe]::ReadPictureSettings()
        if (-not @($settings.Controls | Where-Object { $_.Name -eq 'Zoom' -and $null -ne $_.Current }).Count) { throw '设备控制尚未恢复' }
        $cameraRecovery.Stop()
        $restored=Restore-CameraSettingsAfterFeature $settings
        $settings=[Cm400Research.Probe]::ReadPictureSettings()
        $script:cameraBusy=$false
        Apply-CameraSettings $settings
        $cameraExperimentStatus.Text='控制接口已重新连接。请刷新预览，确认画面与镜头是否变化。'
        $cameraStatusLabel.Text=if ($restored) { '控制连接和原有画面参数已恢复。视频画面请刷新网页后确认。' } else { '控制连接已恢复，部分画面参数未确认。请读取当前值并刷新预览。' }
    } catch {
        $cameraExperimentStatus.Text='正在等待设备重新连接（'+$script:cameraRecoveryAttempts+' 秒）…'
        if ($script:cameraRecoveryAttempts -ge 60) {
            $cameraRecovery.Stop(); $script:cameraBusy=$false; $script:cameraConnected=$false
            $cameraConnectionLabel.Text='暂未恢复连接'
            $cameraExperimentStatus.Text='暂未恢复连接。请重新插拔 USB，再点击“读取当前值”。'
            Update-CameraControlButtons
        } else { $cameraRecovery.Start() }
    }
})
$cameraUp.Add_Click({ Send-CameraDirection 'Up' })
$cameraDown.Add_Click({ Send-CameraDirection 'Down' })
foreach ($cameraFeatureButton in @($cameraFeatureOne,$cameraFeatureTwo)) {
    $cameraFeatureButton.Add_Click({ param($sender,$eventArgs) Send-CameraFeature ([byte]$sender.Tag) })
}
$cameraReconnect.Add_Click({ Find-CameraConnection })
$cameraDefaults.Add_Click({ Restore-CameraDefaults })
$cameraPreview.Add_Click({ Start-Process 'https://www.onlinemictest.com/zh/webcam-test/' })
$cameraForm.Add_FormClosed({
    Clear-CameraSettingQueue
    foreach ($timer in @($cameraWriteTimer,$cameraCooldown,$cameraRecovery)) { $timer.Stop(); $timer.Dispose() }
})
Find-CameraConnection

if ($UiSmokeTest) {
    if (-not $script:cameraConnected) { throw 'Camera unavailable for UI test' }
    $initial=[Cm400Research.Probe]::ReadPictureSettings()
    $original=[int]($initial.Controls | Where-Object Name -eq 'Zoom').Current
    $target=if ($original -lt 40) { $original+1 } else { $original-1 }
    $first=$null
    $originalPower=[int]($initial.Controls | Where-Object Name -eq 'PowerlineFrequency').Current
    $targetPower=if ($originalPower -eq 1) { 2 } else { 1 }
    $originalBacklight=[int]($initial.Controls | Where-Object Name -eq 'BacklightCompensation').Current
    $targetBacklight=if ($originalBacklight -gt 0 -and $originalBacklight -le 32) { $originalBacklight-1 } else { 16 }
    $comboCommit=[Windows.Forms.ComboBox].GetMethod('OnSelectionChangeCommitted',[Reflection.BindingFlags]'Instance,NonPublic')
    try {
        # Exercise the actual NumericUpDown event, pending queue and app write path.
        $script:cameraRows['Zoom'].Number.Value=$target
        Flush-CameraSettings
        $first=[int](([Cm400Research.Probe]::ReadPictureSettings()).Controls | Where-Object Name -eq 'Zoom').Current
        if ($first -ne $target) { throw 'UI change did not reach the device' }
        $script:cameraRows['Zoom'].Number.Value=$original
        Flush-CameraSettings
        $cameraPower.SelectedIndex=$targetPower-1
        [void]$comboCommit.Invoke($cameraPower,@([EventArgs]::Empty))
        Flush-CameraSettings
        $powerRead=[int](([Cm400Research.Probe]::ReadPictureSettings()).Controls | Where-Object Name -eq 'PowerlineFrequency').Current
        if ($powerRead -ne $targetPower) { throw 'UI frequency selection did not reach the device' }
        $cameraPower.SelectedIndex=$originalPower-1
        [void]$comboCommit.Invoke($cameraPower,@([EventArgs]::Empty))
        Flush-CameraSettings
        $script:cameraRows['BacklightCompensation'].Number.Value=$targetBacklight
        Flush-CameraSettings
        $script:cameraBeforeFeature=$initial
        if (-not (Restore-CameraSettingsAfterFeature ([Cm400Research.Probe]::ReadPictureSettings()))) { throw 'App setting restoration failed' }
    } finally {
        $cameraPower.SelectedIndex=$originalPower-1
        [void]$comboCommit.Invoke($cameraPower,@([EventArgs]::Empty))
        $script:cameraRows['Zoom'].Number.Value=$original
        Flush-CameraSettings
        $final=[Cm400Research.Probe]::ReadPictureSettings()
        $last=[int]($final.Controls | Where-Object Name -eq 'Zoom').Current
        $powerRestored=[int]($final.Controls | Where-Object Name -eq 'PowerlineFrequency').Current
        $backlightRestored=[int]($final.Controls | Where-Object Name -eq 'BacklightCompensation').Current
        $cameraForm.Close(); $cameraForm.Dispose()
    }
    if ($last -ne $original -or $powerRestored -ne $originalPower -or $backlightRestored -ne $originalBacklight) { throw 'UI test failed to restore picture settings' }
    [ordered]@{Original=$original;Target=$target;ReadAfterUiChange=$first;ReadAfterUiRestore=$last;FrequencyTarget=$targetPower;FrequencyRead=$powerRead;FrequencyRestored=$powerRestored;BacklightRestored=$backlightRestored;Passed=$true} | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $PSScriptRoot 'cm400-app-ui-test.json') -Encoding utf8
    'Actual UI events and the app restoration path passed; original picture settings restored.'
    exit 0
}
if ($UiFeatureTest) {
    if (-not $script:cameraConnected) { throw 'Camera unavailable for extension UI test' }
    $cameraForm.ShowInTaskbar=$false
    $cameraForm.Opacity=0
    $cameraTabs.SelectedIndex=1
    $cameraForm.Show()
    [Windows.Forms.Application]::DoEvents()
    if ($UiFeatureTest -eq 1) { $cameraFeatureOne.PerformClick() } else { $cameraFeatureTwo.PerformClick() }
    $cameraFeatureDeadline=[DateTimeOffset]::UtcNow.AddSeconds(65)
    try {
        while ($script:cameraBusy -and [DateTimeOffset]::UtcNow -lt $cameraFeatureDeadline) {
            [Windows.Forms.Application]::DoEvents()
            Start-Sleep -Milliseconds 100
        }
        $cameraFeatureUiResult=[ordered]@{
            CapturedAt=[DateTimeOffset]::UtcNow.ToString('o'); Value=$UiFeatureTest
            DeviceReconnected=$script:cameraConnected; PollAttempts=$script:cameraRecoveryAttempts
            Status=$cameraExperimentStatus.Text; Settings=if ($script:cameraConnected) { [Cm400Research.Probe]::ReadPictureSettings() } else { $null }
        }
        $cameraFeatureUiResult | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $PSScriptRoot 'cm400-app-feature-ui-test.json') -Encoding utf8
        if (-not $script:cameraConnected -or $script:cameraBusy -or $script:cameraRecoveryAttempts -lt 1) { throw 'Extension command or app reconnect test failed' }
        'Actual extension button sent one command; the app reconnected automatically.'
    } finally { $cameraForm.Close(); $cameraForm.Dispose() }
    exit 0
}
if ($RenderPath) {
    $cameraTabs.SelectedIndex=@{Picture=0;Experiment=1;Info=2}[$RenderTab]
    $cameraForm.ShowInTaskbar=$false
    $cameraForm.Opacity=0
    $cameraForm.Show()
    [Windows.Forms.Application]::DoEvents()
    $cameraBitmap=New-Object Drawing.Bitmap($cameraForm.Width,$cameraForm.Height)
    try {
        $cameraForm.DrawToBitmap($cameraBitmap,(New-Object Drawing.Rectangle(0,0,$cameraForm.Width,$cameraForm.Height)))
        $cameraBitmap.Save([IO.Path]::GetFullPath($RenderPath),[Drawing.Imaging.ImageFormat]::Png)
    } finally { $cameraBitmap.Dispose(); $cameraForm.Close(); $cameraForm.Dispose() }
    'App rendered with read-only device access; no command sent.'
    exit 0
}

function New-CameraTrayIcon {
    $bitmap=New-Object Drawing.Bitmap(32,32)
    $graphics=[Drawing.Graphics]::FromImage($bitmap)
    $blueBrush=New-Object Drawing.SolidBrush([Drawing.Color]::FromArgb(38,94,210))
    $iconHandle=[IntPtr]::Zero
    $borrowedIcon=$null
    try {
        $graphics.SmoothingMode=[Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $graphics.Clear([Drawing.Color]::Transparent)
        $graphics.FillEllipse($blueBrush,0,0,32,32)
        $graphics.FillRectangle([Drawing.Brushes]::White,6,11,20,13)
        $graphics.FillRectangle([Drawing.Brushes]::White,10,7,9,5)
        $graphics.FillEllipse($blueBrush,12,13,9,9)
        $graphics.FillEllipse([Drawing.Brushes]::White,14,15,5,5)
        $iconHandle=$bitmap.GetHicon()
        $borrowedIcon=[Drawing.Icon]::FromHandle($iconHandle)
        return $borrowedIcon.Clone()
    } finally {
        if ($null -ne $borrowedIcon) { $borrowedIcon.Dispose() }
        if ($iconHandle -ne [IntPtr]::Zero) { [void][Cm400Research.TrayNative]::DestroyIcon($iconHandle) }
        $blueBrush.Dispose(); $graphics.Dispose(); $bitmap.Dispose()
    }
}
function Show-CameraWindow {
    if ($script:cameraExitRequested -or $cameraForm.IsDisposed) { return }
    $cameraForm.ShowInTaskbar=$true
    $cameraForm.WindowState=[Windows.Forms.FormWindowState]::Normal
    $cameraForm.Show()
    $cameraForm.BringToFront()
    $cameraForm.Activate()
}
function Hide-CameraWindow {
    $cameraForm.Hide()
    $cameraForm.ShowInTaskbar=$false
    if (-not $script:cameraTrayHintShown -and -not $TraySmokeTest) {
        $script:cameraTrayHintShown=$true
        $script:cameraTrayIcon.ShowBalloonTip(2500,'CM400 已在托盘运行','双击图标打开窗口，右键菜单可升降或退出。',[Windows.Forms.ToolTipIcon]::Info)
    }
}
function Exit-CameraApplication {
    $script:cameraExitRequested=$true
    $cameraForm.Close()
}
function Dispose-CameraTray {
    if ($null -ne $script:cameraTrayIcon) { $script:cameraTrayIcon.Visible=$false; $script:cameraTrayIcon.Dispose() }
    if ($null -ne $cameraTrayMenu) { $cameraTrayMenu.Dispose() }
    if ($null -ne $cameraOwnedIcon) { $cameraOwnedIcon.Dispose() }
    if ($null -ne $cameraInstanceTimer) { $cameraInstanceTimer.Stop(); $cameraInstanceTimer.Dispose() }
    if ($null -ne $script:cameraShowEvent) { $script:cameraShowEvent.Dispose() }
    if ($null -ne $script:cameraAppMutex) {
        if ($script:cameraAppMutexHeld) { $script:cameraAppMutex.ReleaseMutex(); $script:cameraAppMutexHeld=$false }
        $script:cameraAppMutex.Dispose()
    }
}

$cameraOwnedIcon=New-CameraTrayIcon
$cameraForm.Icon=$cameraOwnedIcon
$cameraTrayMenu=New-Object Windows.Forms.ContextMenuStrip
$cameraTrayMenu.Font=New-Object Drawing.Font('Microsoft YaHei UI',10)
$cameraTrayOpen=New-Object Windows.Forms.ToolStripMenuItem('打开控制窗口')
$cameraTrayOpen.Font=New-Object Drawing.Font('Microsoft YaHei UI',10,[Drawing.FontStyle]::Bold)
$script:cameraTrayUp=New-Object Windows.Forms.ToolStripMenuItem('升起摄像头')
$script:cameraTrayDown=New-Object Windows.Forms.ToolStripMenuItem('收回摄像头')
$script:cameraTrayRead=New-Object Windows.Forms.ToolStripMenuItem('读取当前值')
$cameraTrayExit=New-Object Windows.Forms.ToolStripMenuItem('退出')
[void]$cameraTrayMenu.Items.Add($cameraTrayOpen)
[void]$cameraTrayMenu.Items.Add((New-Object Windows.Forms.ToolStripSeparator))
foreach ($item in @($script:cameraTrayUp,$script:cameraTrayDown,$script:cameraTrayRead)) { [void]$cameraTrayMenu.Items.Add($item) }
[void]$cameraTrayMenu.Items.Add((New-Object Windows.Forms.ToolStripSeparator))
[void]$cameraTrayMenu.Items.Add($cameraTrayExit)
$script:cameraTrayIcon=New-Object Windows.Forms.NotifyIcon
$script:cameraTrayIcon.Icon=$cameraOwnedIcon
$script:cameraTrayIcon.ContextMenuStrip=$cameraTrayMenu
$script:cameraTrayIcon.Text='CM400 摄像头控制'
$script:cameraTrayIcon.Visible=$true
$script:cameraTrayIcon.Add_DoubleClick({ Show-CameraWindow })
$cameraTrayOpen.Add_Click({ Show-CameraWindow })
$script:cameraTrayUp.Add_Click({
    Send-CameraDirection 'Up'
    if (-not $cameraForm.Visible) { $script:cameraTrayIcon.ShowBalloonTip(2000,'CM400 摄像头控制',$cameraStatusLabel.Text,[Windows.Forms.ToolTipIcon]::Info) }
})
$script:cameraTrayDown.Add_Click({
    Send-CameraDirection 'Down'
    if (-not $cameraForm.Visible) { $script:cameraTrayIcon.ShowBalloonTip(2000,'CM400 摄像头控制',$cameraStatusLabel.Text,[Windows.Forms.ToolTipIcon]::Info) }
})
$script:cameraTrayRead.Add_Click({ Find-CameraConnection })
$cameraTrayExit.Add_Click({ Exit-CameraApplication })
$cameraForm.Add_FormClosing({
    param($sender,$eventArgs)
    if (-not $script:cameraExitRequested -and $eventArgs.CloseReason -eq [Windows.Forms.CloseReason]::UserClosing) {
        $eventArgs.Cancel=$true
        Hide-CameraWindow
    }
})
$cameraForm.Add_Resize({
    if (-not $script:cameraExitRequested -and $cameraForm.Visible -and $cameraForm.WindowState -eq [Windows.Forms.FormWindowState]::Minimized) { Hide-CameraWindow }
})
$cameraForm.Add_FormClosed({
    $script:cameraExitRequested=$true
    $script:cameraTrayIcon.Visible=$false
})
$cameraInstanceTimer=New-Object Windows.Forms.Timer
$cameraInstanceTimer.Interval=400
$cameraInstanceTimer.Add_Tick({ if ($script:cameraShowEvent.WaitOne(0)) { Show-CameraWindow } })
$cameraInstanceTimer.Start()
Update-CameraControlButtons

if ($TraySmokeTest) {
    $cameraForm.Opacity=0
    $cameraTrayTestResult=[ordered]@{Passed=$false;NoCameraCommands=$true}
    $cameraTrayTestStep=0
    $cameraTrayTestError=$null
    $cameraTrayTestTimer=New-Object Windows.Forms.Timer
    $cameraTrayTestTimer.Interval=150
    $cameraTrayTestTimer.Add_Tick({
        try {
            switch ($script:cameraTrayTestStep) {
                0 {
                    $cameraForm.Close()
                    if ($cameraForm.IsDisposed -or $cameraForm.Visible -or $cameraForm.ShowInTaskbar -or -not $script:cameraTrayIcon.Visible) { throw 'Close did not retain a hidden form and tray icon' }
                    $cameraTrayTestResult['CloseHidesWindow']=$true
                }
                1 {
                    $cameraTrayOpen.PerformClick()
                    if (-not $cameraForm.Visible -or -not $cameraForm.ShowInTaskbar) { throw 'Tray open action did not restore the window' }
                    $cameraTrayTestResult['TrayOpenRestoresWindow']=$true
                }
                2 {
                    $cameraForm.WindowState=[Windows.Forms.FormWindowState]::Minimized
                    if ($cameraForm.Visible) { throw 'Minimize did not hide the window' }
                    [void]$script:cameraShowEvent.Set()
                }
                3 {
                    if (-not $cameraForm.Visible) { return }
                    $cameraTrayTestResult['RepeatLaunchEventRestoresWindow']=$true
                    $script:cameraBusy=$true
                    Update-CameraControlButtons
                    if ($script:cameraTrayUp.Enabled -or $script:cameraTrayDown.Enabled) { throw 'Tray motor actions ignored the busy state' }
                    $script:cameraBusy=$false
                    Update-CameraControlButtons
                    $cameraTrayTestResult['MotorActionsRespectBusyState']=$true
                    $cameraTrayTestResult['Passed']=$true
                    $cameraTrayTestTimer.Stop()
                    $cameraTrayExit.PerformClick()
                }
            }
            $script:cameraTrayTestStep++
        } catch {
            $script:cameraTrayTestError=$_.Exception.Message
            $cameraTrayTestTimer.Stop()
            Exit-CameraApplication
        }
    })
    $script:cameraTrayTestStep=0
    $cameraTrayTestTimer.Start()
    try { [Windows.Forms.Application]::Run($cameraForm) }
    finally { $cameraTrayTestTimer.Dispose(); Dispose-CameraTray; $cameraForm.Dispose() }
    if ($script:cameraTrayTestError) { throw $script:cameraTrayTestError }
    $cameraTrayTestResult['ExitDisposesForm']=$cameraForm.IsDisposed
    $cameraTrayTestResult['ExitRemovesTrayIcon']= -not $script:cameraTrayIcon.Visible
    $cameraTrayTestResult | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $PSScriptRoot 'cm400-app-tray-test.json') -Encoding utf8
    'Tray close, reopen, minimize, wakeup, busy state and exit passed; no camera command sent.'
    exit 0
}
try { [Windows.Forms.Application]::Run($cameraForm) }
finally { Dispose-CameraTray; $cameraForm.Dispose() }
