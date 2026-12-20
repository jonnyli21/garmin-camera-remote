<#
.SYNOPSIS
Prepares or collects the Camera Remote device log on a USB-connected Venu 2.
.EXAMPLE
.\scripts\debug-watch.ps1 -Action Prepare
.EXAMPLE
.\scripts\debug-watch.ps1 -Action Collect -AppName CameraRemote
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('Prepare', 'Collect')]
    [string] $Action,
    [ValidatePattern('^[a-zA-Z0-9][a-zA-Z0-9_.-]*$')]
    [string] $AppName = 'CameraRemote',
    [string] $OutputDirectory = (Join-Path $PSScriptRoot '..\watch\bin\debug-logs')
)

$ErrorActionPreference = 'Stop'
$modelName = '^(?:Garmin )?Venu(?:\u00AE)? 2$'
$logName = "$AppName.TXT"
$mountedApps = @(foreach ($drive in [IO.DriveInfo]::GetDrives()) {
    if ($drive.DriveType -notin @('Removable', 'Fixed') -or !$drive.IsReady) { continue }
    $garmin = Join-Path $drive.RootDirectory.FullName 'GARMIN'
    $descriptionPath = Join-Path $garmin 'GarminDevice.xml'
    $apps = Join-Path $garmin 'APPS'
    if ((Test-Path -LiteralPath $descriptionPath -PathType Leaf) -and
        (Test-Path -LiteralPath $apps -PathType Container)) {
        try {
            [xml] $description = Get-Content -LiteralPath $descriptionPath -Raw
            if ($description.Device.Model.Description -match $modelName) { $apps }
        } catch {
            Write-Warning "Could not read the Garmin device model on $($drive.Name)."
        }
    }
})

$shell = New-Object -ComObject Shell.Application
$portableWatches = @($shell.NameSpace(17).Items() | Where-Object {
    $_.IsFolder -and !$_.IsFileSystem -and $_.Name -match $modelName
})
if ($mountedApps.Count + $portableWatches.Count -ne 1) {
    throw 'Connect exactly one Venu 2 over USB and verify that Windows shows it under This PC.'
}

if ($Action -eq 'Collect') {
    $directory = [IO.Directory]::CreateDirectory($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDirectory))
    $timestamp = Get-Date -Format 'yyyyMMdd-HHmmss-fff'
    $output = Join-Path $directory.FullName "watch-$timestamp.log"
}

if ($mountedApps.Count -eq 1) {
    $logs = Join-Path $mountedApps[0] 'LOGS'
    $watchLog = Join-Path $logs $logName
    if ($Action -eq 'Prepare') {
        [void] [IO.Directory]::CreateDirectory($logs)
        if (!(Test-Path -LiteralPath $watchLog -PathType Leaf)) {
            [IO.File]::Open($watchLog, [IO.FileMode]::CreateNew).Dispose()
        }
    } else {
        if (!(Test-Path -LiteralPath $watchLog -PathType Leaf)) {
            throw "$watchLog was not found. Run Prepare before the test and check the installed PRG name."
        }
        [IO.File]::Copy($watchLog, $output)
    }
} else {
    $portableApps = @(foreach ($storage in $portableWatches[0].GetFolder.Items()) {
        if (!$storage.IsFolder) { continue }
        $garmin = $storage.GetFolder.ParseName('GARMIN')
        if ($garmin -and $garmin.IsFolder) {
            $apps = $garmin.GetFolder.ParseName('APPS')
            if ($apps -and $apps.IsFolder) { $apps.GetFolder }
        }
    })
    if ($portableApps.Count -ne 1) { throw 'Windows could not locate one GARMIN\APPS folder on the watch.' }
    $apps = $portableApps[0]
    $logs = $apps.ParseName('LOGS')
    if (!$logs -and $Action -eq 'Prepare') {
        $apps.NewFolder('LOGS', 0)
        for ($attempt = 0; !$logs -and $attempt -lt 10; $attempt++) {
            Start-Sleep -Milliseconds 250
            $logs = $apps.ParseName('LOGS')
        }
    }
    if (!$logs -or !$logs.IsFolder) { throw 'GARMIN\APPS\LOGS was not found. Run Prepare before the test.' }
    $logsFolder = $logs.GetFolder
    $watchLog = $logsFolder.ParseName($logName)
    if ($watchLog -and $watchLog.IsFolder) { throw "$logName is a folder on the watch." }

    if ($Action -eq 'Collect' -and !$watchLog) {
        throw "$logName was not found. Run Prepare before the test and check the installed PRG name."
    }
    if ($Action -eq 'Collect' -or !$watchLog) {
        if (!('ShellFileCopy' -as [type])) {
            Add-Type -Path (Join-Path $PSScriptRoot 'ShellFileCopy.cs')
        }
        $scratch = [IO.Directory]::CreateDirectory((Join-Path ([IO.Path]::GetTempPath()) "CameraRemote-$([guid]::NewGuid())"))
        $scratchLog = Join-Path $scratch.FullName $logName
        try {
            if ($Action -eq 'Prepare') {
                [IO.File]::Create($scratchLog).Dispose()
                [ShellFileCopy]::Copy($scratchLog, $logsFolder.Self)
                $copied = $logsFolder.ParseName($logName)
                if (!$copied -or $copied.IsFolder) { throw "Windows could not verify $logName on the watch." }
            } else {
                [ShellFileCopy]::Copy($watchLog, $scratch.FullName)
                [IO.File]::Copy($scratchLog, $output)
            }
        } finally {
            [IO.File]::Delete($scratchLog)
            [IO.Directory]::Delete($scratch.FullName)
        }
    }
}

if ($Action -eq 'Prepare') {
    Write-Output "Logging is ready at GARMIN\APPS\LOGS\$logName. Existing log entries are preserved."
    Write-Output 'Eject the watch if Windows offers Eject. Unplug it and open Camera Remote to start the test.'
} else {
    Write-Output "Collected $output"
    if ((Get-Item -LiteralPath $output).Length -eq 0) {
        Write-Warning 'The log is empty. Check the installed PRG name and open Camera Remote after preparing the log.'
    }
}
