#Requires -Version 5.1
<#
.SYNOPSIS
    Configure the current PowerShell session for HyPlayer HarmonyOS builds.

.DESCRIPTION
    Sets DEVECO_SDK_HOME, NODE_HOME, JAVA_HOME and MSYS2_HOME, then prepends
    the DevEco Studio tool directories (node, java, hvigor, ohpm, hdc, native
    cmake/ninja, native llvm) plus make/nasm to PATH. MSYS2's usr/bin is
    appended at the END of PATH so pacman is available without shadowing the
    pinned make/nasm.

    Changes apply to this process only. No machine-level or user-level
    environment variable is modified, and no password/certificate material
    is written.

    Dot-source the script so the environment persists in your shell:
        . .\scripts\env.ps1

    DEVECO_HOME / MSYS2_HOME may be set before dot-sourcing to override the
    default installation directories. MSYS2_HOME defaults to C:\tools\msys64
    (Chocolatey location) or C:\msys64 if present. On failure the previous
    process environment is restored and helper variables are removed.

.PARAMETER Quiet
    Suppress the summary output.

.EXAMPLE
    . .\scripts\env.ps1
    hvigorw --version

.EXAMPLE
    . .\scripts\env.ps1 -Quiet
#>
[CmdletBinding()]
param(
    [switch]$Quiet
)

$HyE01OriginalEnvironment = @{}
foreach ($HyE01Name in @('DEVECO_HOME', 'DEVECO_SDK_HOME', 'NODE_HOME', 'JAVA_HOME', 'MSYS2_HOME')) {
    $HyE01OriginalEnvironment[$HyE01Name] = [Environment]::GetEnvironmentVariable($HyE01Name, 'Process')
}

try {
    $HyE01DevEcoHome = $env:DEVECO_HOME
    if ([string]::IsNullOrWhiteSpace($HyE01DevEcoHome)) {
        $HyE01DevEcoHome = 'E:\Program Files\Huawei\DevEco Studio'
    }
    $HyE01DevEcoHome = $HyE01DevEcoHome.TrimEnd('\')

    $HyE01Msys2Home = $env:MSYS2_HOME
    if ([string]::IsNullOrWhiteSpace($HyE01Msys2Home)) {
        if (Test-Path -LiteralPath 'C:\tools\msys64' -PathType Container) {
            $HyE01Msys2Home = 'C:\tools\msys64'
        }
        elseif (Test-Path -LiteralPath 'C:\msys64' -PathType Container) {
            $HyE01Msys2Home = 'C:\msys64'
        }
        else {
            $HyE01Msys2Home = 'C:\tools\msys64'
        }
    }
    $HyE01Msys2Home = $HyE01Msys2Home.TrimEnd('\')

    $HyE01SdkHome = Join-Path $HyE01DevEcoHome 'sdk'
    $HyE01NodeHome = Join-Path $HyE01DevEcoHome 'tools\node'
    $HyE01JavaHome = Join-Path $HyE01DevEcoHome 'jbr'
    $HyE01Msys2Bin = Join-Path $HyE01Msys2Home 'usr\bin'

    # Validate every required path BEFORE changing the process environment.
    $HyE01RequiredDirs = [ordered]@{
        'DevEco Studio'      = $HyE01DevEcoHome
        'DEVECO_SDK_HOME'    = $HyE01SdkHome
        'NODE_HOME'          = $HyE01NodeHome
        'JAVA_HOME'          = $HyE01JavaHome
        'MSYS2_HOME'         = $HyE01Msys2Home
        'MSYS2 usr/bin'      = $HyE01Msys2Bin
        'hvigor bin'         = Join-Path $HyE01DevEcoHome 'tools\hvigor\bin'
        'ohpm bin'           = Join-Path $HyE01DevEcoHome 'tools\ohpm\bin'
        'hdc toolchains'     = Join-Path $HyE01SdkHome 'default\openharmony\toolchains'
        'native cmake/ninja' = Join-Path $HyE01SdkHome 'default\openharmony\native\build-tools\cmake\bin'
    }
    foreach ($HyE01Entry in $HyE01RequiredDirs.GetEnumerator()) {
        if (-not (Test-Path -LiteralPath $HyE01Entry.Value -PathType Container)) {
            throw "Required path for $($HyE01Entry.Key) not found: '$($HyE01Entry.Value)'"
        }
    }
    foreach ($HyE01File in @('usr\bin\bash.exe', 'usr\bin\pacman.exe')) {
        $HyE01FilePath = Join-Path $HyE01Msys2Home $HyE01File
        if (-not (Test-Path -LiteralPath $HyE01FilePath -PathType Leaf)) {
            throw "MSYS2 file not found: '$HyE01FilePath'"
        }
    }

    $HyE01OptionalDirs = [ordered]@{
        'native llvm'      = Join-Path $HyE01SdkHome 'default\openharmony\native\llvm\bin'
        'NASM'             = 'C:\Program Files\NASM'
        'Chocolatey shims' = 'C:\ProgramData\chocolatey\bin'
    }

    $HyE01PathEntries = New-Object System.Collections.Generic.List[string]
    foreach ($HyE01Entry in $HyE01RequiredDirs.GetEnumerator()) {
        if ($HyE01Entry.Key -in @('DevEco Studio', 'DEVECO_SDK_HOME', 'NODE_HOME', 'JAVA_HOME', 'MSYS2_HOME', 'MSYS2 usr/bin')) {
            continue
        }
        $HyE01PathEntries.Add($HyE01Entry.Value)
    }
    $HyE01PathEntries.Insert(0, $HyE01NodeHome)
    $HyE01PathEntries.Insert(1, (Join-Path $HyE01JavaHome 'bin'))

    foreach ($HyE01Entry in $HyE01OptionalDirs.GetEnumerator()) {
        if (Test-Path -LiteralPath $HyE01Entry.Value -PathType Container) {
            $HyE01PathEntries.Add($HyE01Entry.Value)
        }
        elseif (-not $Quiet) {
            Write-Warning "Optional path not found, skipped: $($HyE01Entry.Key) -> $($HyE01Entry.Value)"
        }
    }

    $HyE01AppendEntries = New-Object System.Collections.Generic.List[string]
    $HyE01AppendEntries.Add($HyE01Msys2Bin)

    $HyE01ExistingPath = @(
        $env:PATH -split ';' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
    )
    $HyE01MergedPath = New-Object System.Collections.Generic.List[string]

    foreach ($HyE01Dir in $HyE01PathEntries) {
        $HyE01Normalized = $HyE01Dir.TrimEnd('\')
        if (-not ($HyE01MergedPath -contains $HyE01Normalized)) {
            $HyE01MergedPath.Add($HyE01Normalized)
        }
    }
    foreach ($HyE01Dir in $HyE01ExistingPath) {
        $HyE01Normalized = $HyE01Dir.TrimEnd('\')
        if (-not ($HyE01MergedPath -contains $HyE01Normalized)) {
            $HyE01MergedPath.Add($HyE01Normalized)
        }
    }
    foreach ($HyE01Dir in $HyE01AppendEntries) {
        $HyE01Normalized = $HyE01Dir.TrimEnd('\')
        if (-not ($HyE01MergedPath -contains $HyE01Normalized)) {
            $HyE01MergedPath.Add($HyE01Normalized)
        }
    }

    $env:DEVECO_HOME = $HyE01DevEcoHome
    $env:DEVECO_SDK_HOME = $HyE01SdkHome
    $env:NODE_HOME = $HyE01NodeHome
    $env:JAVA_HOME = $HyE01JavaHome
    $env:MSYS2_HOME = $HyE01Msys2Home
    $env:PATH = ($HyE01MergedPath -join ';')

    if ($MyInvocation.InvocationName -ne '.') {
        Write-Warning 'env.ps1 was executed, not dot-sourced. Changes apply only to that process; use: . .\scripts\env.ps1'
    }

    if (-not $Quiet) {
        Write-Host 'HyPlayer build environment ready (current process only):'
        Write-Host "  DEVECO_SDK_HOME = $env:DEVECO_SDK_HOME"
        Write-Host "  NODE_HOME       = $env:NODE_HOME"
        Write-Host "  JAVA_HOME       = $env:JAVA_HOME"
        Write-Host "  MSYS2_HOME      = $env:MSYS2_HOME"
        Write-Host "  PATH prepend    = $($HyE01PathEntries -join '; ')"
        Write-Host "  PATH append     = $($HyE01AppendEntries -join '; ')"
    }
}
catch {
    foreach ($HyE01Name in $HyE01OriginalEnvironment.Keys) {
        [Environment]::SetEnvironmentVariable($HyE01Name, $HyE01OriginalEnvironment[$HyE01Name], 'Process')
    }
    throw
}
finally {
    Remove-Variable HyE01OriginalEnvironment, HyE01Name, HyE01DevEcoHome, HyE01Msys2Home,
        HyE01SdkHome, HyE01NodeHome, HyE01JavaHome, HyE01Msys2Bin, HyE01RequiredDirs,
        HyE01OptionalDirs, HyE01PathEntries, HyE01AppendEntries, HyE01ExistingPath,
        HyE01MergedPath, HyE01Entry, HyE01File, HyE01FilePath, HyE01Dir, HyE01Normalized `
        -ErrorAction SilentlyContinue
}
