param(
    [string]$OutputPath = (Join-Path $PSScriptRoot 'cm400-snapshot.json')
)
$ErrorActionPreference = 'Stop'
if (-not ('Cm400Research.Probe' -as [type])) {
    Add-Type -Path (Join-Path $PSScriptRoot 'CameraProbe.cs')
}
$cameraSnapshot = [Cm400Research.Probe]::Capture()
$cameraSnapshot | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath $OutputPath -Encoding utf8
$cameraSnapshot.Nodes | ForEach-Object {
    $cameraNodeId = $_.Node
    $_.Properties | Select-Object @{Name='Node';Expression={$cameraNodeId}},Id,Flags,BufferSize,HResult,Returned,Hex
} | Format-Table -AutoSize -Wrap
Write-Output ('Snapshot saved: ' + [IO.Path]::GetFullPath($OutputPath))
