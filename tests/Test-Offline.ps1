[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
$cameraRoot=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
$cameraScripts=@(
    'CM400-App.ps1','CM400-Control.ps1','Create-CM400Shortcuts.ps1',
    'Probe-CM400.ps1','Inspect-CM400.ps1','Move-CM400.ps1','Set-CM400Tilt.ps1',
    'Test-CM400Feature.ps1','Test-CM400Picture.ps1','Test-CM400Zoom.ps1'
)
foreach ($cameraScript in $cameraScripts) {
    $cameraPath=Join-Path $cameraRoot $cameraScript
    if (-not (Test-Path -LiteralPath $cameraPath)) { throw ('Missing script: '+$cameraScript) }
    $cameraTokens=$null
    $cameraErrors=$null
    [Management.Automation.Language.Parser]::ParseFile($cameraPath,[ref]$cameraTokens,[ref]$cameraErrors) | Out-Null
    if ($cameraErrors.Count) { throw ($cameraScript+': '+($cameraErrors.Message -join '; ')) }
    $cameraBytes=[IO.File]::ReadAllBytes($cameraPath)
    if ($cameraBytes.Length -lt 3 -or $cameraBytes[0] -ne 239 -or $cameraBytes[1] -ne 187 -or $cameraBytes[2] -ne 191) {
        throw ('Windows PowerShell 5.1 scripts must use UTF-8 with BOM: '+$cameraScript)
    }
}
Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
$cameraSources=@('CameraProbe.cs','CameraCapabilities.cs','CameraMotor.cs','CameraSettings.cs','CameraFeatureExperiment.cs','CameraTray.cs','CameraZoom.cs')
$cameraSourcePaths=@($cameraSources | ForEach-Object { Join-Path $cameraRoot $_ })
Add-Type -Path $cameraSourcePaths
foreach ($cameraMethod in @('MoveMotor','SetMotorTilt','ReadMotorState','ReadPictureSettings','SetPictureSetting','TrialFeature','Capture','CaptureCapabilities','TrialZoom','TrialPictureSetting')) {
    if (-not [Cm400Research.Probe].GetMethod($cameraMethod)) { throw ('Missing public entry point: '+$cameraMethod) }
}
if (-not (Test-Path -LiteralPath (Join-Path $cameraRoot 'Open-CM400-Control.cmd'))) { throw 'Missing launcher' }
if (-not (Test-Path -LiteralPath (Join-Path $cameraRoot 'CM400.ico'))) { throw 'Missing application icon' }
Write-Output 'Passed: PowerShell parsing, UTF-8 BOM, C# compilation, public entry points and package dependencies. No camera accessed.'
