param(
    [Parameter(Mandatory=$true)][ValidateRange(10,20)][byte]$Level,
    [string]$OutputPath
)
$ErrorActionPreference='Stop'
if (-not $OutputPath) { $OutputPath = Join-Path $PSScriptRoot 'cm400-motor-commands.jsonl' }
if (-not ('Cm400Research.Probe' -as [type])) {
    Add-Type -Path @((Join-Path $PSScriptRoot 'CameraProbe.cs'), (Join-Path $PSScriptRoot 'CameraMotor.cs'))
}
$result = [Cm400Research.Probe]::SetMotorTilt($Level)
$result | ConvertTo-Json -Depth 8 -Compress | Add-Content -LiteralPath $OutputPath -Encoding utf8
$result | ConvertTo-Json -Depth 8
if (-not $result.CommandAccepted) { throw ('Tilt command failed: ' + $result.WriteHResult) }
