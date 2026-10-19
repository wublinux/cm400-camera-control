param(
    [switch]$CheckOnly,
    [string]$RenderPath,
    [ValidateSet('Picture','Experiment','Info')][string]$RenderTab='Picture',
    [switch]$UiSmokeTest,
    [ValidateSet(0,1,2)][int]$UiFeatureTest=0,
    [switch]$TraySmokeTest
)
$ErrorActionPreference='Stop'
& (Join-Path $PSScriptRoot 'CM400-App.ps1') -CheckOnly:$CheckOnly -RenderPath $RenderPath -RenderTab $RenderTab -UiSmokeTest:$UiSmokeTest -UiFeatureTest $UiFeatureTest -TraySmokeTest:$TraySmokeTest
