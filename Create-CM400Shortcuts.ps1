[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
$cameraLauncher=Join-Path $PSScriptRoot 'CM400-Control.ps1'
$cameraIcon=Join-Path $PSScriptRoot 'CM400.ico'
if (-not (Test-Path -LiteralPath $cameraLauncher)) { throw 'CM400-Control.ps1 is missing. Extract the complete package first.' }
$cameraPowerShell=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$cameraShell=New-Object -ComObject WScript.Shell
try {
    foreach ($cameraFolder in @([Environment]::GetFolderPath('Desktop'),[Environment]::GetFolderPath('Programs'))) {
        [void][IO.Directory]::CreateDirectory($cameraFolder)
        $cameraShortcutPath=Join-Path $cameraFolder 'CM400 摄像头控制.lnk'
        $cameraShortcut=$cameraShell.CreateShortcut($cameraShortcutPath)
        try {
            $cameraShortcut.TargetPath=$cameraPowerShell
            $cameraShortcut.Arguments='-NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "'+$cameraLauncher+'"'
            $cameraShortcut.WorkingDirectory=$PSScriptRoot
            if (Test-Path -LiteralPath $cameraIcon) { $cameraShortcut.IconLocation=$cameraIcon+',0' }
            $cameraShortcut.Description='创维 CM400 升降、电动俯仰、变焦与画面控制'
            $cameraShortcut.WindowStyle=7
            $cameraShortcut.Save()
            Write-Output $cameraShortcutPath
        } finally { [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($cameraShortcut) }
    }
} finally { [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($cameraShell) }
