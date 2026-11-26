param(
    [string]$Version = $env:SUNA_VERSION,
    [string]$InstallDir = $env:SUNA_INSTALL_DIR
)

$ErrorActionPreference = 'Stop'

$Repo = 'lcwllmr/Suna'
$BinName = 'suna'

if ([string]::IsNullOrWhiteSpace($InstallDir)) {
    $InstallDir = Join-Path $HOME '.local\bin'
}

if ([string]::IsNullOrWhiteSpace($env:SUNA_DOWNLOAD_BASE_URL)) {
    $DownloadBaseUrl = "https://github.com/$Repo/releases"
}
else {
    $DownloadBaseUrl = $env:SUNA_DOWNLOAD_BASE_URL.TrimEnd('/')
}

function Invoke-SunaDownload {
    param(
        [Parameter(Mandatory = $true)][string]$Uri,
        [Parameter(Mandatory = $true)][string]$OutFile
    )

    if ($PSVersionTable.PSVersion.Major -lt 6) {
        Invoke-WebRequest -Uri $Uri -OutFile $OutFile -UseBasicParsing
    }
    else {
        Invoke-WebRequest -Uri $Uri -OutFile $OutFile
    }
}

function Get-SunaPlatform {
    $osName = 'windows'
    if ($PSVersionTable.PSVersion.Major -ge 6) {
        if ([System.Runtime.InteropServices.RuntimeInformation]::IsOSPlatform([System.Runtime.InteropServices.OSPlatform]::Windows)) {
            $osName = 'windows'
        }
        elseif ([System.Runtime.InteropServices.RuntimeInformation]::IsOSPlatform([System.Runtime.InteropServices.OSPlatform]::Linux)) {
            $osName = 'linux'
        }
        elseif ([System.Runtime.InteropServices.RuntimeInformation]::IsOSPlatform([System.Runtime.InteropServices.OSPlatform]::OSX)) {
            $osName = 'darwin'
        }
        else {
            throw "Unsupported operating system: $([System.Runtime.InteropServices.RuntimeInformation]::OSDescription)"
        }
    }

    $rawArch = $null
    try {
        $rawArch = [System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString()
    }
    catch {
        $rawArch = $null
    }

    if ([string]::IsNullOrWhiteSpace($rawArch)) {
        if (-not [string]::IsNullOrWhiteSpace($env:PROCESSOR_ARCHITEW6432)) {
            $rawArch = $env:PROCESSOR_ARCHITEW6432
        }
        else {
            $rawArch = $env:PROCESSOR_ARCHITECTURE
        }
    }

    switch ($rawArch.ToUpperInvariant()) {
        'X64' { $arch = 'x86_64' }
        'AMD64' { $arch = 'x86_64' }
        'X86_64' { $arch = 'x86_64' }
        'ARM64' { $arch = 'aarch64' }
        'AARCH64' { $arch = 'aarch64' }
        default { throw "Unsupported CPU architecture: '$rawArch'. Supported: x86_64 (AMD64), aarch64 (ARM64)." }
    }

    switch ("$osName`:$arch") {
        'windows:x86_64' { return @{ Os = $osName; Target = 'x86_64-pc-windows-msvc'; Ext = '.exe' } }
        'windows:aarch64' { return @{ Os = $osName; Target = 'aarch64-pc-windows-msvc'; Ext = '.exe' } }
        'linux:x86_64' { return @{ Os = $osName; Target = 'x86_64-unknown-linux-gnu'; Ext = '' } }
        'linux:aarch64' { return @{ Os = $osName; Target = 'aarch64-unknown-linux-gnu'; Ext = '' } }
        'darwin:x86_64' { return @{ Os = $osName; Target = 'x86_64-apple-darwin'; Ext = '' } }
        'darwin:aarch64' { return @{ Os = $osName; Target = 'aarch64-apple-darwin'; Ext = '' } }
        default { throw "Unsupported platform combination: $osName ($arch)." }
    }
}

function Format-NormalizedPath {
    param(
        [Parameter(Mandatory = $true)][string]$PathValue,
        [Parameter(Mandatory = $true)][bool]$IsWindowsOs
    )

    $trimmed = $PathValue.Trim()
    if ([string]::IsNullOrEmpty($trimmed)) {
        return ''
    }

    if ($IsWindowsOs) {
        $norm = $trimmed -replace '/', '\'
        if ($norm -notmatch '^[A-Za-z]:\\$') {
            $norm = $norm.TrimEnd('\')
        }
        return $norm.ToLowerInvariant()
    }

    if ($trimmed -ne '/') {
        return $trimmed.TrimEnd('/')
    }
    return $trimmed
}

function Test-PathEntryPresent {
    param(
        [AllowEmptyString()][string]$PathList,
        [Parameter(Mandatory = $true)][string]$TargetDir,
        [Parameter(Mandatory = $true)][bool]$IsWindowsOs
    )

    if ([string]::IsNullOrWhiteSpace($PathList)) {
        return $false
    }

    $sep = if ($IsWindowsOs) { ';' } else { ':' }
    $normalizedTarget = Format-NormalizedPath -PathValue $TargetDir -IsWindowsOs $IsWindowsOs

    foreach ($entry in $PathList.Split($sep)) {
        if ([string]::IsNullOrWhiteSpace($entry)) {
            continue
        }
        $normalizedEntry = Format-NormalizedPath -PathValue $entry -IsWindowsOs $IsWindowsOs
        if ($normalizedEntry -eq $normalizedTarget) {
            return $true
        }
    }

    return $false
}

$origProgress = $ProgressPreference
$tmpDir = Join-Path ([IO.Path]::GetTempPath()) ("suna-install-" + [Guid]::NewGuid().ToString('N'))

try {
    $ProgressPreference = 'SilentlyContinue'

    if ($PSVersionTable.PSVersion.Major -lt 6) {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    }

    $platform = Get-SunaPlatform
    $osName = $platform.Os
    $target = $platform.Target
    $ext = $platform.Ext
    $isWindowsOs = ($osName -eq 'windows')

    New-Item -ItemType Directory -Force -Path $tmpDir | Out-Null
    $checksumsPath = Join-Path $tmpDir 'SHA256SUMS.txt'

    if ([string]::IsNullOrWhiteSpace($Version)) {
        $checksumsUrl = "$DownloadBaseUrl/latest/download/SHA256SUMS.txt"
        Write-Host "Fetching latest $BinName release metadata for $target..."
        Invoke-SunaDownload -Uri $checksumsUrl -OutFile $checksumsPath

        $pattern = "^\s*([0-9a-fA-F]{64})\s+\*?($([regex]::Escape($BinName))-(.+)-$([regex]::Escape($target + $ext)))\s*$"
        $expectedSha = $null
        $assetName = $null
        $tag = $null

        foreach ($line in (Get-Content -Path $checksumsPath)) {
            if ($line -match $pattern) {
                $expectedSha = $Matches[1].ToLowerInvariant()
                $assetName = $Matches[2]
                $tag = $Matches[3]
                break
            }
        }

        if (-not $expectedSha) {
            throw "No release binary found for target '$target' in $checksumsUrl."
        }
    }
    else {
        $trimmedVersion = $Version.Trim()
        $tag = if ($trimmedVersion.StartsWith('v')) { $trimmedVersion } else { "v$trimmedVersion" }
        $assetName = "$BinName-$tag-$target$ext"
        $checksumsUrl = "$DownloadBaseUrl/download/$tag/SHA256SUMS.txt"
        Write-Host "Fetching $BinName $tag metadata for $target..."
        Invoke-SunaDownload -Uri $checksumsUrl -OutFile $checksumsPath

        $pattern = "^\s*([0-9a-fA-F]{64})\s+\*?$([regex]::Escape($assetName))\s*$"
        $expectedSha = $null

        foreach ($line in (Get-Content -Path $checksumsPath)) {
            if ($line -match $pattern) {
                $expectedSha = $Matches[1].ToLowerInvariant()
                break
            }
        }

        if (-not $expectedSha) {
            throw "Asset '$assetName' was not found in $checksumsUrl."
        }
    }

    $binaryUrl = "$DownloadBaseUrl/download/$tag/$assetName"
    $tmpBin = Join-Path $tmpDir $assetName

    Write-Host "Downloading $assetName..."
    Invoke-SunaDownload -Uri $binaryUrl -OutFile $tmpBin

    $actualSha = (Get-FileHash -Path $tmpBin -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actualSha -ne $expectedSha) {
        throw "SHA-256 checksum mismatch for ${assetName}: expected $expectedSha, got $actualSha."
    }
    Write-Host "Verified SHA-256 checksum ($actualSha)."

    New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null
    $destPath = Join-Path $InstallDir "$BinName$ext"

    try {
        Move-Item -Path $tmpBin -Destination $destPath -Force
    }
    catch [System.IO.IOException], [System.UnauthorizedAccessException] {
        throw "Failed to install binary to '$destPath'. If '$BinName$ext' is currently running, close it and retry. Details: $($_.Exception.Message)"
    }

    if (-not $isWindowsOs) {
        & chmod +x $destPath
    }

    Write-Host "Installed $BinName ($tag) to $destPath"

    $defaultInstallDir = Join-Path $HOME '.local\bin'
    $isDefaultDir = (Format-NormalizedPath -PathValue $InstallDir -IsWindowsOs $isWindowsOs) -eq (Format-NormalizedPath -PathValue $defaultInstallDir -IsWindowsOs $isWindowsOs)

    if ($isWindowsOs) {
        $displayDir = if ($isDefaultDir) { '$HOME\.local\bin' } else { $InstallDir }
        $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
        $inUserPath = Test-PathEntryPresent -PathList $userPath -TargetDir $InstallDir -IsWindowsOs $true
        $inSessionPath = Test-PathEntryPresent -PathList $env:Path -TargetDir $InstallDir -IsWindowsOs $true

        if ($inUserPath -and $inSessionPath) {
            Write-Host "$InstallDir is already in your PATH. Run '$BinName --help' to get started."
        }
        elseif ($inUserPath) {
            Write-Host "$InstallDir is already in your User PATH (new terminals will pick it up)."
            Write-Host "To add it to your current PowerShell session, run:"
            Write-Host ""
            Write-Host "  `$env:Path = `"$displayDir;`$env:Path`""
        }
        else {
            Write-Host ""
            Write-Host "Your PATH does not currently include $InstallDir."
            Write-Host "Run this command in PowerShell to add it to your User PATH and current session:"
            Write-Host ""
            Write-Host "  `$p = [Environment]::GetEnvironmentVariable('Path','User'); [Environment]::SetEnvironmentVariable('Path', `$(if (`$p) { `"$displayDir;`$p`" } else { `"$displayDir`" }), 'User'); `$env:Path = `"$displayDir;`$env:Path`""
        }
    }
    else {
        $displayDir = if ($isDefaultDir) { '$HOME/.local/bin' } else { $InstallDir }
        $inSessionPath = Test-PathEntryPresent -PathList $env:PATH -TargetDir $InstallDir -IsWindowsOs $false
        if ($inSessionPath) {
            Write-Host "$InstallDir is already in your PATH. Run '$BinName --help' to get started."
        }
        else {
            Write-Host ""
            Write-Host "Your PATH does not currently include $InstallDir."
            Write-Host "Add it to your shell profile or run:"
            Write-Host ""
            Write-Host "  export PATH=`"$displayDir`:`$PATH`""
        }
    }
}
finally {
    $ProgressPreference = $origProgress
    if (Test-Path $tmpDir) {
        Remove-Item -Path $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}
