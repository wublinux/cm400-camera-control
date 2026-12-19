param(
    [Parameter(Mandatory=$true)][ValidateSet('Up','Down')][string]$Direction,
    [string]$OutputPath
)
$ErrorActionPreference = 'Stop'
if (-not $OutputPath) { $OutputPath = Join-Path $PSScriptRoot 'cm400-motor-commands.jsonl' }
if (-not ('Cm400Research.Probe' -as [type])) {
    Add-Type -Path @((Join-Path $PSScriptRoot 'CameraProbe.cs'), (Join-Path $PSScriptRoot 'CameraMotor.cs'))
}
if (-not [Cm400Research.Probe].GetMethod('MoveMotor')) {
    throw 'Run this script in a fresh PowerShell process so the motor source is loaded.'
}
$cameraCommand = [Cm400Research.Probe]::MoveMotor($Direction)
$cameraCommand | ConvertTo-Json -Depth 8 -Compress | Add-Content -LiteralPath $OutputPath -Encoding utf8
$cameraCommand | ConvertTo-Json -Depth 8
if (-not $cameraCommand.CommandAccepted) { throw $cameraCommand.Error }
