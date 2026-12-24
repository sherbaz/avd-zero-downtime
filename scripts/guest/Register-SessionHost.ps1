# Runs once on each new host, as SYSTEM, through an Azure run command created by Terraform.
# Configures the host, then registers it with the AVD host pool while remote desktop is switched off,
# so that no user can land on it before the rollout workflow has closed and checked it.
param(
    [Parameter(Mandatory)] [string] $RegistrationToken,
    [string] $ProfileSharePath = 'none',
    [string] $ProfileSizeMB = '30000',
    [string] $DisconnectedTimeoutHours = '8',
    [string] $DataDisks = 'none',
    [string] $SharedDrives = 'none'
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$marker = 'HKLM:\SOFTWARE\AvdPipeline'

function Set-RegistryValue {
    param([string] $Path, [string] $Name, $Value, [string] $Type = 'DWord')
    if (-not (Test-Path $Path)) { New-Item -Path $Path -Force | Out-Null }
    New-ItemProperty -Path $Path -Name $Name -Value $Value -PropertyType $Type -Force | Out-Null
}

function Install-Msi {
    param([string] $Path, [string[]] $Properties = @())
    # The log file is not written, because it would contain the registration token.
    $arguments = @('/i', "`"$Path`"", '/quiet', '/norestart') + $Properties
    $process = Start-Process -FilePath 'msiexec.exe' -ArgumentList $arguments -Wait -PassThru
    if ($process.ExitCode -notin 0, 3010) { throw "Installing $Path failed with exit code $($process.ExitCode)." }
}

function Initialize-DataDisk {
    # Finds an empty disk by its size. Empty disks of the same size are interchangeable, so any of them will do.
    param([string] $Letter, [int] $SizeGB, [string] $Label)
    for ($i = 1; ; $i++) {
        Update-HostStorageCache
        $disk = Get-Disk | Where-Object { $_.PartitionStyle -eq 'RAW' -and $_.Size -eq $SizeGB * 1GB -and $_.FriendlyName -notmatch 'Direct Disk' } |
            Sort-Object Number | Select-Object -First 1
        if ($disk) { break }
        if ($i -ge 12) { throw "No empty disk of $SizeGB GB was found for drive ${Letter}:." }
        Start-Sleep -Seconds 10
    }
    if ($disk.IsOffline) { Set-Disk -Number $disk.Number -IsOffline $false }
    if ($disk.IsReadOnly) { Set-Disk -Number $disk.Number -IsReadOnly $false }
    Initialize-Disk -Number $disk.Number -PartitionStyle GPT
    New-Partition -DiskNumber $disk.Number -UseMaximumSize -DriveLetter $Letter | Out-Null
    Format-Volume -DriveLetter $Letter -FileSystem NTFS -NewFileSystemLabel $Label -Confirm:$false | Out-Null
}

try {
    Set-RegistryValue $marker 'Stage' 'started' 'String'
    if ($RegistrationToken -eq 'none') { throw 'No registration token was passed. Create hosts through the rollout workflow.' }

    # 1. Remote desktop off until the workflow has closed this host to users.
    Set-RegistryValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server' 'fDenyTSConnections' 1

    # 2. No self-patching: a host must never restart under its users. Patches come with the next image.
    Set-RegistryValue 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU' 'NoAutoUpdate' 1

    # Defender still has to keep its signatures current. Left to itself, it relies on the automatic updates that are off now.
    # Those in the image can be months old, so they are also updated now. The checks decide whether the result is good enough.
    Set-MpPreference -SignatureUpdateInterval 4
    for ($i = 1; $i -le 3; $i++) {
        try { Update-MpSignature; break }
        catch { Write-Warning "Updating the Defender signatures, attempt ${i}: $_"; Start-Sleep -Seconds 30 }
    }

    # 3. Sign out sessions that have been disconnected for too long. Active sessions are never limited.
    $timeoutMs = [int]$DisconnectedTimeoutHours * 3600000
    Set-RegistryValue 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\Terminal Services' 'MaxDisconnectionTime' $timeoutMs

    # 4. FSLogix profiles on Azure Files with Entra ID Kerberos.
    $fslogix = 'HKLM:\SOFTWARE\FSLogix\Profiles'
    if ($ProfileSharePath -eq 'none') {
        if (Test-Path $fslogix) { Set-RegistryValue $fslogix 'Enabled' 0 }
    }
    else {
        Set-RegistryValue $fslogix 'Enabled' 1
        Set-RegistryValue $fslogix 'VHDLocations' @($ProfileSharePath) 'MultiString'
        Set-RegistryValue $fslogix 'SizeInMBs' ([int]$ProfileSizeMB)
        Set-RegistryValue $fslogix 'VolumeType' 'VHDX' 'String'
        Set-RegistryValue $fslogix 'FlipFlopProfileDirectoryName' 1
        Set-RegistryValue $fslogix 'DeleteLocalProfileWhenVHDShouldApply' 1
        Set-RegistryValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa\Kerberos\Parameters' 'CloudKerberosTicketRetrievalEnabled' 1
        Set-RegistryValue 'HKLM:\SOFTWARE\Policies\Microsoft\AzureADAccount' 'LoadCredKeyFromProfile' 1
    }

    # 5. Extra drives, and shared drives that every user gets at sign-in.
    if ($DataDisks -ne 'none') {
        foreach ($item in $DataDisks -split ';') {
            $letter, $sizeGB, $label = $item -split '=', 3
            Initialize-DataDisk $letter ([int]$sizeGB) $label
        }
    }
    if ($SharedDrives -ne 'none') {
        Set-RegistryValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Lsa\Kerberos\Parameters' 'CloudKerberosTicketRetrievalEnabled' 1
        foreach ($item in $SharedDrives -split ';') {
            $letter, $share = $item -split '=', 2
            $command = "net.exe use ${letter}: `"$share`" /persistent:no"
            Set-RegistryValue 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run' "AvdSharedDrive$letter" $command 'String'
        }
        Set-RegistryValue $marker 'SharedDrives' $SharedDrives 'String'
    }

    # 6. Install the AVD agent. The pipeline image carries the installers; other images download them.
    $folder = 'C:\AVD'
    New-Item -Path $folder -ItemType Directory -Force | Out-Null
    $agent = Join-Path $folder 'AvdAgent.msi'
    $bootLoader = Join-Path $folder 'AvdBootLoader.msi'
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    if (-not (Test-Path $agent)) { Invoke-WebRequest 'https://go.microsoft.com/fwlink/?linkid=2310011' -OutFile $agent -UseBasicParsing }
    if (-not (Test-Path $bootLoader)) { Invoke-WebRequest 'https://go.microsoft.com/fwlink/?linkid=2311028' -OutFile $bootLoader -UseBasicParsing }

    foreach ($file in $agent, $bootLoader) {
        $signature = Get-AuthenticodeSignature $file
        if ($signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notmatch 'O=Microsoft Corporation') {
            throw "$file does not have a valid Microsoft signature."
        }
    }

    Install-Msi $agent @("REGISTRATIONTOKEN=$RegistrationToken")
    Install-Msi $bootLoader

    Set-RegistryValue $marker 'Stage' 'registered' 'String'
    Write-Output 'Registered. Remote desktop stays off until the rollout workflow turns it on.'
}
catch {
    Set-RegistryValue $marker 'Stage' 'failed' 'String'
    Set-RegistryValue $marker 'Error' "$_" 'String'
    throw
}
