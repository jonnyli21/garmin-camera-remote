<#
.SYNOPSIS
Captures Camera Remote preview, link, and shutter logs from one Android device.
.EXAMPLE
.\scripts\debug-phone.ps1 -Serial YOUR_PHONE_SERIAL
.EXAMPLE
.\scripts\debug-phone.ps1 -Serial YOUR_PHONE_SERIAL -Dump
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string] $Serial,
    [string] $OutputDirectory = (Join-Path $PSScriptRoot '..\watch\bin\debug-logs'),
    [switch] $Dump
)

$ErrorActionPreference = 'Stop'
$sdk = $env:ANDROID_HOME
if (!$sdk) { $sdk = $env:ANDROID_SDK_ROOT }
if (!$sdk -and $env:LOCALAPPDATA) {
    $sdk = Join-Path $env:LOCALAPPDATA 'Android\Sdk'
}

$adb = if ($sdk) { Join-Path $sdk 'platform-tools\adb.exe' }
if (!$adb -or !(Test-Path -LiteralPath $adb -PathType Leaf)) {
    $adb = (Get-Command adb -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1).Source
}
if (!$adb) { throw 'Install Android SDK Platform-Tools and set ANDROID_HOME or put adb on PATH.' }

$state = & $adb -s $Serial get-state
if ($LASTEXITCODE -ne 0 -or $state -ne 'device') {
    throw "ADB target '$Serial' is unavailable. Check adb devices and accept the USB debugging prompt on the phone."
}

$directory = [IO.Directory]::CreateDirectory($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDirectory))
$timestamp = Get-Date -Format 'yyyyMMdd-HHmmss-fff'
$output = Join-Path $directory.FullName "phone-$timestamp.log"
[IO.File]::Open($output, [IO.FileMode]::CreateNew).Dispose()
[string[]] $mode = if ($Dump) { '-d' } else { '-T', '1' }

Write-Host "Capturing logs from $Serial to $output"
if (!$Dump) { Write-Host 'Run the test, then press Ctrl+C to stop collecting logs.' }
& $adb -s $Serial logcat @mode -v threadtime -s CameraRemotePreview:I CameraRemoteLink:I RemoteShutter:I CameraRemoteWifi:I |
    Tee-Object -FilePath $output
if ($LASTEXITCODE -ne 0) { throw "ADB logcat stopped with exit code $LASTEXITCODE." }
