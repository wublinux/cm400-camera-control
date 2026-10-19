[CmdletBinding()]
param([ValidateRange(0,40)][int]$Value=10,[ValidateRange(2000,10000)][int]$DurationMs=5000,[switch]$Execute)
$ErrorActionPreference='Stop'
if (-not ('Cm400Research.ZoomTrialResult' -as [type])) {
    Add-Type -Path @((Join-Path $PSScriptRoot 'CameraProbe.cs'), (Join-Path $PSScriptRoot 'CameraCapabilities.cs'), (Join-Path $PSScriptRoot 'CameraZoom.cs'))
}
$cameraZoomTrial=[Cm400Research.Probe]::TrialZoom($Value,$DurationMs,$Execute.IsPresent)
$cameraZoomTrial | ConvertTo-Json -Depth 8 -Compress | Add-Content -LiteralPath (Join-Path $PSScriptRoot 'cm400-zoom-trials.jsonl') -Encoding UTF8
$cameraZoomTrial | ConvertTo-Json -Depth 8
if ($Execute -and (-not $cameraZoomTrial.RestoreAccepted -or $cameraZoomTrial.ReadAfterRestore -ne $cameraZoomTrial.Original)) { throw 'Zoom restore was not verified; inspect cm400-zoom-trials.jsonl' }
