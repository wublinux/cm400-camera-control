[CmdletBinding()]
param([ValidateSet(1,2)][byte]$Value=1, [switch]$Execute)
$ErrorActionPreference='Stop'
if (-not ('Cm400Research.FeatureTrialResult' -as [type])) {
    Add-Type -Path @((Join-Path $PSScriptRoot 'CameraProbe.cs'), (Join-Path $PSScriptRoot 'CameraFeatureExperiment.cs'))
}
$cameraFeatureTrial=[Cm400Research.Probe]::TrialFeature($Value,$Execute.IsPresent)
$cameraFeatureTrial | ConvertTo-Json -Depth 10 -Compress | Add-Content -LiteralPath (Join-Path $PSScriptRoot 'cm400-feature-trials.jsonl') -Encoding UTF8
$cameraFeatureTrial | ConvertTo-Json -Depth 10
if ($Execute -and -not $cameraFeatureTrial.CommandAccepted) { throw ('Selector 5 command rejected: '+$cameraFeatureTrial.WriteHResult) }
