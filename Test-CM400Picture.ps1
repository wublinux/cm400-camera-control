[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][ValidateSet('Brightness','Contrast','Hue','Saturation','Sharpness','BacklightCompensation','PowerlineFrequency')][string]$Name,
    [Parameter(Mandatory=$true)][int[]]$Values,
    [ValidateRange(2000,10000)][int]$DurationMs=4000,
    [switch]$Execute
)
$ErrorActionPreference='Stop'
if (-not ('Cm400Research.SettingTrialResult' -as [type])) {
    Add-Type -Path @((Join-Path $PSScriptRoot 'CameraProbe.cs'),(Join-Path $PSScriptRoot 'CameraCapabilities.cs'),(Join-Path $PSScriptRoot 'CameraSettings.cs'))
}
$cameraPictureTrial=[Cm400Research.Probe]::TrialPictureSetting($Name,$Values,$DurationMs,$Execute.IsPresent)
$cameraPictureTrial | ConvertTo-Json -Depth 10 -Compress | Add-Content -LiteralPath (Join-Path $PSScriptRoot 'cm400-picture-trials.jsonl') -Encoding UTF8
$cameraPictureTrial | ConvertTo-Json -Depth 10
if ($Execute -and ($cameraPictureTrial.Error -or -not $cameraPictureTrial.RestoreVerified)) { throw 'Picture trial failed; inspect cm400-picture-trials.jsonl' }
