<#
.SYNOPSIS
Updates one GoIP.de hostname for Wi-Fi Snapshot setup.
.DESCRIPTION
Use the Linux server's public IPv4 for certificate validation or the phone's
private hotspot IPv4 for the watch. The script prompts for the GoIP Routerliste
credentials and checks DNS through the computer's resolver.
#>
[CmdletBinding(DefaultParameterSetName = 'Hotspot')]
param(
    [Parameter(Mandatory = $true)]
    [ValidatePattern('^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.goip\.de$')]
    [string] $DnsName,

    [Parameter(Mandatory = $true, ParameterSetName = 'Hotspot')]
    [string] $HotspotIPv4,

    [Parameter(Mandatory = $true, ParameterSetName = 'Server')]
    [string] $ServerIPv4
)

$ErrorActionPreference = 'Stop'
$forHotspot = $PSCmdlet.ParameterSetName -eq 'Hotspot'
$targetIPv4 = if ($forHotspot) { $HotspotIPv4 } else { $ServerIPv4 }
if ($targetIPv4 -notmatch '^(?:0|[1-9][0-9]{0,2})(?:\.(?:0|[1-9][0-9]{0,2})){3}$') {
    throw 'Enter an IPv4 address in dotted decimal.'
}
$address = [Net.IPAddress]::Parse($targetIPv4)
$octets = $address.GetAddressBytes()
$private = ($octets[0] -eq 10) -or
    ($octets[0] -eq 172 -and $octets[1] -ge 16 -and $octets[1] -le 31) -or
    ($octets[0] -eq 192 -and $octets[1] -eq 168)
if ($forHotspot -and !$private) { throw 'Enter the private IPv4 gateway shown for the phone hotspot.' }
if (!$forHotspot -and ($private -or $octets[0] -in (0, 127) -or $octets[0] -ge 224 -or
    ($octets[0] -eq 169 -and $octets[1] -eq 254) -or
    ($octets[0] -eq 100 -and $octets[1] -ge 64 -and $octets[1] -le 127))) {
    throw 'Enter the public IPv4 used for the Linux server port 80 check.'
}

$targetLabel = if ($forHotspot) { 'hotspot gateway' } else { 'Linux server' }

$username = Read-Host 'GoIP Routerliste username'
$password = Read-Host 'GoIP Routerliste password' -AsSecureString
if ([string]::IsNullOrWhiteSpace($username) -or $password.Length -eq 0) {
    throw 'Both GoIP Routerliste credentials are required.'
}

$credential = [PSCredential]::new($username, $password)
$update = 'https://www.goip.de/setip?username={0}&password={1}&subdomain={2}&ip={3}&shortResponse=true' -f
    [Uri]::EscapeDataString($username),
    [Uri]::EscapeDataString($credential.GetNetworkCredential().Password),
    [Uri]::EscapeDataString($DnsName),
    [Uri]::EscapeDataString($targetIPv4)
try {
    Invoke-WebRequest -Uri $update -UseBasicParsing -MaximumRedirection 0 -TimeoutSec 20 -Verbose:$false -Debug:$false |
        Out-Null
} catch {
    throw 'The GoIP HTTPS update request failed. Check hotspot Internet access and the Routerliste credentials.'
} finally {
    $update = $null
    $password.Dispose()
}

for ($attempt = 0; $attempt -lt 7; $attempt++) {
    $records = @(Resolve-DnsName -Name "$DnsName." -Type A -DnsOnly -NoHostsFile -ErrorAction SilentlyContinue)
    $addresses = @($records | Where-Object Type -eq 'A' | Select-Object -ExpandProperty IPAddress -Unique)
    if ($addresses.Count -eq 1 -and $addresses[0] -eq $targetIPv4) {
        Write-Output "DNS matches the $targetLabel."
        return
    }
    if ($attempt -lt 6) { Start-Sleep -Seconds 10 }
}

throw "DNS did not return the $targetLabel address. Check the GoIP panel and retry the DNS lookup."
