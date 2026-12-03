#Requires -Version 5.1
<#
.SYNOPSIS
    Reproducibly install, check, or roll back the HyPlayer Windows build tools
    (GNU make, NASM, MSYS2) via Chocolatey.

.DESCRIPTION
    Default action installs pinned package versions:
        make  4.4.1
        nasm  3.2.0
        msys2 20260927.0.0

    The script does not set machine/user environment variables itself. NASM is
    installed under 'C:\Program Files\NASM' by its vendor installer, which does
    not register it on PATH; this script creates a Chocolatey shim at
    'C:\ProgramData\chocolatey\bin\nasm.exe' so plain 'nasm' works. The MSYS2
    Chocolatey package installs to 'C:\tools\msys64' (or honors MSYS2_HOME) and
    may add its install root to the user PATH as part of its own installer.
    Shells that should also get the DevEco toolchain use scripts\env.ps1 or
    scripts\env.sh; those scripts add MSYS2's usr/bin at the END of PATH.

.PARAMETER Check
    Verify the tools only. Does not install or uninstall anything.

.PARAMETER Rollback
    Uninstall the pinned Chocolatey packages and remove the nasm shim created
    by this script. Files left behind by the vendor uninstallers, if any, are
    reported for manual cleanup.

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\bootstrap-windows.ps1 -Check

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\bootstrap-windows.ps1

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\bootstrap-windows.ps1 -Rollback
#>
[CmdletBinding(DefaultParameterSetName = 'Install')]
param(
    [Parameter(ParameterSetName = 'Check')]
    [switch]$Check,

    [Parameter(ParameterSetName = 'Rollback')]
    [switch]$Rollback
)

$ErrorActionPreference = 'Stop'

$HyE01Packages = @(
    [pscustomobject]@{ Name = 'make'; Version = '4.4.1' },
    [pscustomobject]@{ Name = 'nasm'; Version = '3.2.0' },
    [pscustomobject]@{ Name = 'msys2'; Version = '20260927.0.0' }
)
$HyE01ExpectedVersions = [ordered]@{
    Make         = 'GNU Make 4.4.1'
    Nasm         = 'NASM version 3.02'
    Msys2Package = '20260927.0.0'
    Pacman       = 'Pacman v6.1.0'
    Msys2Bash    = 'GNU bash, version 5.3.20'
}
$HyE01NasmFallback = 'C:\Program Files\NASM\nasm.exe'
$HyE01ChocoBin = 'C:\ProgramData\chocolatey\bin'
$HyE01NasmShim = Join-Path $HyE01ChocoBin 'nasm.exe'
$HyE01PacmanShim = Join-Path $HyE01ChocoBin 'pacman.exe'
$HyE01Shimgen = 'C:\ProgramData\chocolatey\tools\shimgen.exe'

function Get-HyE01ChocoPath {
    $command = Get-Command choco.exe -ErrorAction SilentlyContinue
    if ($command) {
        return $command.Source
    }

    $fallback = 'C:\ProgramData\chocolatey\bin\choco.exe'
    if (Test-Path -LiteralPath $fallback) {
        return $fallback
    }

    throw 'Chocolatey (choco.exe) not found. Install Chocolatey first, then re-run this script.'
}

function Test-HyE01Administrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-HyE01InstalledPackages {
    $choco = Get-HyE01ChocoPath
    $packages = @{}
    foreach ($line in (& $choco list --limit-output 2>$null)) {
        $parts = $line -split '\|', 2
        if ($parts.Count -eq 2) {
            $packages[$parts[0]] = $parts[1]
        }
    }
    return $packages
}

function Get-HyE01MakePath {
    $command = Get-Command make.exe -ErrorAction SilentlyContinue
    if ($command) {
        return $command.Source
    }
    return $null
}

function Get-HyE01NasmPath {
    $command = Get-Command nasm.exe -ErrorAction SilentlyContinue
    if ($command) {
        return $command.Source
    }
    if (Test-Path -LiteralPath $HyE01NasmFallback) {
        return $HyE01NasmFallback
    }
    return $null
}

function Get-HyE01Msys2Home {
    if (-not [string]::IsNullOrWhiteSpace($env:MSYS2_HOME)) {
        return $env:MSYS2_HOME.TrimEnd('\')
    }
    foreach ($candidate in @('C:\tools\msys64', 'C:\msys64')) {
        if (Test-Path -LiteralPath $candidate -PathType Container) {
            return $candidate
        }
    }
    return 'C:\tools\msys64'
}

function Remove-HyE01Msys2UserPathEntry {
    try {
        $msys2Home = (Get-HyE01Msys2Home).TrimEnd('\')
        $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
        if ([string]::IsNullOrWhiteSpace($userPath)) {
            return
        }
        $entries = @($userPath -split ';' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        $filtered = @($entries | Where-Object { $_.TrimEnd('\') -ine $msys2Home })
        if ($filtered.Count -ne $entries.Count) {
            [Environment]::SetEnvironmentVariable('Path', ($filtered -join ';'), 'User')
            Write-Host "Removed the MSYS2 install root from user PATH: $msys2Home"
        }
    }
    catch {
        Write-Warning "Could not remove the MSYS2 install root from user PATH: $_"
    }
}

function Test-HyE01VersionLine {
    param(
        [string]$Label,
        [string]$Actual,
        [string]$Expected
    )
    if ($Actual -and $Actual.Contains($Expected)) {
        Write-Host "[ok]      $Label -> $Actual"
        return $true
    }
    Write-Host "[fail]    $Label expected '$Expected', got '$Actual'."
    return $false
}

function Test-HyE01Tools {
    $allOk = $true

    $makePath = Get-HyE01MakePath
    if ($makePath) {
        $makeVersion = (& $makePath --version 2>&1 | Select-Object -First 1)
        if (-not (Test-HyE01VersionLine -Label "make ($makePath)" -Actual $makeVersion -Expected $HyE01ExpectedVersions.Make)) {
            $allOk = $false
        }
    }
    else {
        Write-Host '[missing] make not found on PATH (expected Chocolatey shim).'
        $allOk = $false
    }

    $nasmPath = Get-HyE01NasmPath
    if ($nasmPath) {
        $nasmVersion = (& $nasmPath -v 2>&1 | Select-Object -First 1)
        if (-not (Test-HyE01VersionLine -Label "nasm ($nasmPath)" -Actual $nasmVersion -Expected $HyE01ExpectedVersions.Nasm)) {
            $allOk = $false
        }
    }
    else {
        Write-Host "[missing] nasm not found (expected '$HyE01NasmFallback')."
        $allOk = $false
    }

    if (Test-Path -LiteralPath $HyE01NasmShim) {
        Write-Host "[ok]      nasm shim -> $HyE01NasmShim"
    }
    elseif (Test-Path -LiteralPath $HyE01NasmFallback) {
        Write-Host "[missing] nasm shim -> $HyE01NasmShim (plain 'nasm' is not on PATH)"
        $allOk = $false
    }

    try {
        $installed = Get-HyE01InstalledPackages
    }
    catch {
        Write-Warning "Could not query Chocolatey packages: $_"
        $installed = @{}
    }
    $msys2PackageVersion = $installed['msys2']
    if ($msys2PackageVersion -eq $HyE01ExpectedVersions.Msys2Package) {
        Write-Host "[ok]      msys2 package -> $msys2PackageVersion"
    }
    else {
        Write-Host "[fail]    msys2 package expected '$($HyE01ExpectedVersions.Msys2Package)', got '$msys2PackageVersion'."
        $allOk = $false
    }

    $msys2Home = Get-HyE01Msys2Home
    $msys2Bash = Join-Path $msys2Home 'usr\bin\bash.exe'
    $msys2Pacman = Join-Path $msys2Home 'usr\bin\pacman.exe'

    if (Test-Path -LiteralPath $msys2Bash -PathType Leaf) {
        $bashVersion = (& $msys2Bash --version 2>&1 | Select-Object -First 1)
        if ($bashVersion) {
            $bashVersion = $bashVersion.Trim()
        }
        if (-not (Test-HyE01VersionLine -Label "msys2 bash ($msys2Bash)" -Actual $bashVersion -Expected $HyE01ExpectedVersions.Msys2Bash)) {
            $allOk = $false
        }
    }
    else {
        Write-Host "[missing] msys2 bash not found: $msys2Bash"
        $allOk = $false
    }

    if (Test-Path -LiteralPath $msys2Pacman -PathType Leaf) {
        $pacmanVersion = (& $msys2Pacman --version 2>&1 | Where-Object { $_ -match 'Pacman v' } | Select-Object -First 1)
        if ($pacmanVersion) {
            $pacmanVersion = $pacmanVersion.Trim()
        }
        if (-not (Test-HyE01VersionLine -Label "pacman ($msys2Pacman)" -Actual $pacmanVersion -Expected $HyE01ExpectedVersions.Pacman)) {
            $allOk = $false
        }
    }
    else {
        Write-Host "[missing] msys2 pacman not found: $msys2Pacman"
        $allOk = $false
    }

    if (Test-Path -LiteralPath $HyE01PacmanShim) {
        Write-Host "[ok]      pacman shim -> $HyE01PacmanShim"
    }
    elseif (Test-Path -LiteralPath $msys2Pacman) {
        Write-Host "[missing] pacman shim -> $HyE01PacmanShim (plain 'pacman' is not on PATH)"
        $allOk = $false
    }

    return $allOk
}

function Install-HyE01NasmShim {
    if (-not (Test-Path -LiteralPath $HyE01NasmFallback)) {
        return
    }
    if (Test-Path -LiteralPath $HyE01NasmShim) {
        return
    }
    if (-not (Test-Path -LiteralPath $HyE01Shimgen)) {
        throw "shimgen.exe not found: '$HyE01Shimgen'; cannot expose nasm on PATH."
    }

    Write-Host 'Creating Chocolatey shim for nasm (no environment variable is modified)...'
    & $HyE01Shimgen --output=$HyE01NasmShim --path=$HyE01NasmFallback
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $HyE01NasmShim)) {
        throw "shimgen failed for nasm (exit code $LASTEXITCODE)."
    }
}

function Install-HyE01PacmanShim {
    $msys2Pacman = Join-Path (Get-HyE01Msys2Home) 'usr\bin\pacman.exe'
    if (-not (Test-Path -LiteralPath $msys2Pacman -PathType Leaf)) {
        return
    }
    if (Test-Path -LiteralPath $HyE01PacmanShim) {
        return
    }
    if (-not (Test-Path -LiteralPath $HyE01Shimgen)) {
        throw "shimgen.exe not found: '$HyE01Shimgen'; cannot expose pacman on PATH."
    }

    Write-Host 'Creating Chocolatey shim for pacman (no environment variable is modified)...'
    & $HyE01Shimgen --output=$HyE01PacmanShim --path=$msys2Pacman
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $HyE01PacmanShim)) {
        throw "shimgen failed for pacman (exit code $LASTEXITCODE)."
    }
}

if ($Check) {
    if (-not (Test-HyE01Tools)) {
        exit 1
    }
    exit 0
}

if ($Rollback) {
    if (-not (Test-HyE01Administrator)) {
        throw 'Rollback requires an elevated PowerShell session (Run as Administrator).'
    }

    $choco = Get-HyE01ChocoPath
    $rollbackFailed = $false
    Write-Host 'Uninstalling HyPlayer build tools via Chocolatey...'
    foreach ($package in @($HyE01Packages | Sort-Object Name -Descending)) {
        Write-Host "  choco uninstall $($package.Name) -y"
        & $choco uninstall $package.Name -y --no-progress
        if ($LASTEXITCODE -ne 0) {
            Write-Warning "choco uninstall $($package.Name) returned exit code $LASTEXITCODE; inspect the output above."
            $rollbackFailed = $true
        }
    }

    if (Test-Path -LiteralPath $HyE01NasmShim) {
        Remove-Item -LiteralPath $HyE01NasmShim -Force
        Write-Host "Removed shim: $HyE01NasmShim"
    }
    if (Test-Path -LiteralPath $HyE01PacmanShim) {
        Remove-Item -LiteralPath $HyE01PacmanShim -Force
        Write-Host "Removed shim: $HyE01PacmanShim"
    }
    Remove-HyE01Msys2UserPathEntry

    Write-Host ''
    Write-Host 'Rollback complete. If the vendor uninstaller left files behind, remove them manually:'
    Write-Host "  $HyE01NasmFallback (parent directory: C:\Program Files\NASM)"
    Write-Host '  C:\ProgramData\chocolatey\lib\make'
    Write-Host "  $(Get-HyE01Msys2Home) (MSYS2 install directory; the package uninstaller leaves it)"
    Write-Host '  C:\ProgramData\chocolatey\lib\msys2'
    Write-Host 'The MSYS2 package uninstaller removes its own user PATH entry; verify it is gone.'
    Write-Host 'This script does not set machine/user environment variables itself.'
    if ($rollbackFailed) {
        exit 1
    }
    exit 0
}

# Default action: install pinned versions.
if (-not (Test-HyE01Administrator)) {
    throw 'Installation requires an elevated PowerShell session (Run as Administrator).'
}

$choco = Get-HyE01ChocoPath
$installed = Get-HyE01InstalledPackages

foreach ($package in $HyE01Packages) {
    $currentVersion = $installed[$package.Name]
    if ($currentVersion -eq $package.Version) {
        Write-Host "[skip] $($package.Name) $currentVersion is already installed."
        continue
    }

    Write-Host "Installing $($package.Name) $($package.Version) via Chocolatey..."
    & $choco install $package.Name --version=$($package.Version) -y --no-progress
    if ($LASTEXITCODE -ne 0) {
        throw "choco install $($package.Name) --version=$($package.Version) failed with exit code $LASTEXITCODE."
    }
}

Install-HyE01NasmShim
Install-HyE01PacmanShim
Remove-HyE01Msys2UserPathEntry

Write-Host ''
Write-Host 'Verification:'
if (-not (Test-HyE01Tools)) {
    throw 'One or more tools are missing after installation.'
}

Write-Host ''
Write-Host 'Environment note:'
Write-Host '  make is available through the Chocolatey shim directory.'
Write-Host "  nasm is installed at '$HyE01NasmFallback' and exposed through the"
Write-Host "  Chocolatey shim '$HyE01NasmShim' (no PATH environment variable was changed)."
Write-Host "  MSYS2 is installed at '$(Get-HyE01Msys2Home)'; its usr/bin is appended to PATH"
Write-Host '  by scripts\env.ps1 / scripts\env.sh so pacman is available without shadowing make/nasm.'
Write-Host "  pacman is also exposed through the Chocolatey shim '$HyE01PacmanShim'."
Write-Host '  Use .\scripts\env.ps1 (PowerShell) or . scripts/env.sh (Git Bash) in each session.'
Write-Host ''
Write-Host 'Rollback command:'
Write-Host '  powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\bootstrap-windows.ps1 -Rollback'
