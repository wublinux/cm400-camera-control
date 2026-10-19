[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
if (-not ('Cm400Research.CapabilitySnapshot' -as [type])) {
    Add-Type -Path @((Join-Path $PSScriptRoot 'CameraProbe.cs'), (Join-Path $PSScriptRoot 'CameraCapabilities.cs'))
}
$cameraCapabilities = [Cm400Research.Probe]::CaptureCapabilities()
$cameraCapabilities | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath (Join-Path $PSScriptRoot 'cm400-capabilities.json') -Encoding UTF8
$cameraCapabilities.Controls | Format-Table Name,Supported,Minimum,Maximum,Step,Default,Current,Capabilities,CurrentFlags -AutoSize
$cameraCapabilities.Formats | Format-Table Pin,Encoding,Width,Height,DefaultFps,MinFps,MaxFps -AutoSize
if ($cameraCapabilities.Errors.Count) { $cameraCapabilities.Errors | Write-Warning }

$cameraParent = Get-PnpDevice -PresentOnly | Where-Object { $_.InstanceId -match '^USB\\VID_0603&PID_8612\\' }
if (@($cameraParent).Count -ne 1) { throw 'Expected exactly one CM400 composite device' }
$cameraHubId = (Get-PnpDeviceProperty -InstanceId $cameraParent.InstanceId -KeyName 'DEVPKEY_Device_Parent').Data
$cameraPort = (Get-PnpDeviceProperty -InstanceId $cameraParent.InstanceId -KeyName 'DEVPKEY_Device_Address').Data
$cameraHubPath = '\\?\' + $cameraHubId.Replace('\','#') + '#{f18a0e88-c30c-11d0-8815-00a0c906bed8}'
$cameraDescriptor = [Cm400Research.Probe]::ReadUsbConfiguration($cameraHubPath, [uint32]$cameraPort)
[IO.File]::WriteAllBytes((Join-Path $PSScriptRoot 'cm400-usb-config.bin'), $cameraDescriptor)
$cameraContainer = (Get-PnpDeviceProperty -InstanceId $cameraParent.InstanceId -KeyName 'DEVPKEY_Device_ContainerId').Data
$cameraRelatedDevices = @(Get-PnpDevice -PresentOnly | Where-Object { $_.InstanceId -like '*VID_0603&PID_8612*' } | ForEach-Object {
    [ordered]@{ Name=$_.FriendlyName; Class=$_.Class; Status=$_.Status; InstanceId=$_.InstanceId }
})
[ordered]@{
    CapturedAt=[DateTimeOffset]::UtcNow.ToString('o'); ContainerId=$cameraContainer; Parent=$cameraParent.InstanceId;
    Hub=$cameraHubId; Port=$cameraPort; DescriptorBytes=$cameraDescriptor.Length; Devices=$cameraRelatedDevices
} | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $PSScriptRoot 'cm400-usb-devices.json') -Encoding UTF8
Write-Output ('USB configuration saved: {0} bytes; hub port {1}' -f $cameraDescriptor.Length, $cameraPort)
