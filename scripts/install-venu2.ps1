param(
    [Parameter(Mandatory = $true)]
    [string] $Artifact,
    [Parameter(Mandatory = $true)]
    [string] $PublishedArtifact
)

$ErrorActionPreference = 'Stop'
$modelName = '^(?:Garmin )?Venu(?:\u00AE)? 2$'
$file = Get-Item -LiteralPath $Artifact
$targets = @(foreach ($drive in [System.IO.DriveInfo]::GetDrives()) {
    if ($drive.DriveType -notin @('Removable', 'Fixed') -or -not $drive.IsReady) {
        continue
    }

    $garmin = Join-Path $drive.RootDirectory.FullName 'GARMIN'
    $apps = Join-Path $garmin 'APPS'
    $device = Join-Path $garmin 'GarminDevice.xml'
    if ((Test-Path -LiteralPath $device -PathType Leaf) -and
        (Test-Path -LiteralPath $apps -PathType Container)) {
        try {
            [xml] $description = Get-Content -LiteralPath $device -Raw
            if ($description.Device.Model.Description -match $modelName) {
                $apps
            }
        } catch {
            Write-Warning "Could not read the Garmin device model on $($drive.Name)."
        }
    }
})

if ($targets.Count -eq 1) {
    $destination = Join-Path $targets[0] $file.Name
    $temporary = Join-Path $targets[0] ('.CameraRemote-{0}.tmp' -f [guid]::NewGuid())
    try {
        Copy-Item -LiteralPath $file.FullName -Destination $temporary
        Move-Item -LiteralPath $temporary -Destination $destination -Force
        Write-Output "Copied to $destination."
        Write-Output 'Safely eject and unplug the watch, then open Camera Remote from the app list.'
        exit 0
    } catch {
        Write-Warning "Automatic copy failed. $($_.Exception.Message)"
    } finally {
        if (Test-Path -LiteralPath $temporary) {
            Remove-Item -LiteralPath $temporary -Force -ErrorAction SilentlyContinue
        }
    }
} elseif ($targets.Count -gt 1) {
    Write-Warning 'Multiple Venu 2 drives were found. Disconnect the other watches to copy automatically.'
} else {
    try {
        $shell = New-Object -ComObject Shell.Application
        $portableTargets = @($shell.NameSpace(17).Items() | Where-Object {
            $_.IsFolder -and -not $_.IsFileSystem -and $_.Name -match $modelName
        })
        if ($portableTargets.Count -eq 1) {
            $appsFolders = @(foreach ($storage in $portableTargets[0].GetFolder.Items()) {
                if ($storage.IsFolder) {
                    $garminFolder = $storage.GetFolder.ParseName('GARMIN')
                    if ($garminFolder -and $garminFolder.IsFolder) {
                        $appsFolder = $garminFolder.GetFolder.ParseName('APPS')
                        if ($appsFolder -and $appsFolder.IsFolder) {
                            $appsFolder.GetFolder
                        }
                    }
                }
            })
            if ($appsFolders.Count -eq 1) {
                $apps = $appsFolders[0]
                Add-Type -Path (Join-Path $PSScriptRoot 'ShellFileCopy.cs')
                [ShellFileCopy]::Copy($file.FullName, $apps.Self)
                $copied = $apps.ParseName($file.Name)
                if (!$copied) {
                    throw "Windows did not find $($file.Name) after copying."
                }
                $readback = Join-Path $file.DirectoryName ('verify-' + [guid]::NewGuid().ToString('N'))
                $readbackFile = Join-Path $readback $file.Name
                New-Item -ItemType Directory -Path $readback | Out-Null
                try {
                    [ShellFileCopy]::Copy($copied, $readback)
                    if ((Get-FileHash -LiteralPath $readbackFile).Hash -ne (Get-FileHash -LiteralPath $file.FullName).Hash) {
                        throw 'The PRG read back from the Venu 2 differs from the signed build.'
                    }
                } finally {
                    [IO.File]::Delete($readbackFile)
                    [IO.Directory]::Delete($readback)
                }
                Write-Output "Copied and verified $($file.Name) in GARMIN\APPS on the portable Venu 2."
                Write-Output 'Unplug the watch and open Camera Remote from the app list.'
                exit 0
            }
        } elseif ($portableTargets.Count -gt 1) {
            Write-Warning 'Multiple portable Venu 2 devices were found. Disconnect the other watches to copy automatically.'
        } else {
            Write-Output 'No Venu 2 was found by Windows.'
        }
    } catch {
        Write-Warning "Portable-device copy could not be confirmed. $($_.Exception.Message)"
    }
}

Write-Output 'Manual sideload: connect the Venu 2 with a USB data cable and open it under This PC in File Explorer.'
Write-Output "Copy `"$PublishedArtifact`" into GARMIN\APPS inside the watch's storage, replacing the older CameraRemote.prg if prompted."
Write-Output 'Wait for the copy, eject the watch if Windows offers Eject, then unplug it and open Camera Remote from the app list.'
