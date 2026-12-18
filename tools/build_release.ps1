[CmdletBinding()]
param([switch]$PhonePreview)

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
$updaterRoot = Join-Path $projectRoot 'updater'

function Build-WindowsRelease {
    param([string]$Project)

    Push-Location -LiteralPath $Project
    try {
        $options = @()
        if ($PhonePreview -and $Project -eq $projectRoot) {
            $options += '--dart-define=PAM_TRANSFER_ORIGIN=https://dealnote.dev'
        }
        flutter build windows --release @options
        if ($LASTEXITCODE -ne 0) {
            throw "Windows build failed in $Project (exit code $LASTEXITCODE)."
        }
    } finally {
        Pop-Location
    }
}

function Get-BundleEntries {
    param(
        [string]$Project,
        [string]$Executable,
        [string]$ArchivePrefix = '',
        [string[]]$ExcludedRoots = @()
    )

    $buildDirectory = Join-Path $Project 'build/windows/x64'
    $releaseDirectory = Join-Path $buildDirectory 'runner/Release'
    $pathPrefix = [IO.Path]::GetFullPath($releaseDirectory) + [IO.Path]::DirectorySeparatorChar
    $manifest = Join-Path $buildDirectory 'install_manifest.txt'
    $entries = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)

    # CMake does not list executables already built to their install destination.
    $installedPaths = @(Get-Content -LiteralPath $manifest -Encoding UTF8) + (Join-Path $releaseDirectory $Executable)
    foreach ($installedPath in $installedPaths) {
        if (-not $installedPath) { continue }
        $filePath = [IO.Path]::GetFullPath($installedPath)
        if (-not $filePath.StartsWith($pathPrefix, [StringComparison]::OrdinalIgnoreCase)) {
            throw "Build output is outside its release directory: $filePath"
        }

        $entryName = $filePath.Substring($pathPrefix.Length).Replace('\', '/')
        if ($entryName.Split('/')[0] -in $ExcludedRoots -or -not $entries.Add($entryName)) {
            continue
        }
        if (-not [IO.File]::Exists($filePath)) {
            throw "Build output is missing: $filePath"
        }

        [PSCustomObject]@{
            Source = $filePath
            Name = $ArchivePrefix + $entryName
        }
    }
}

function Write-Bundle {
    param([string]$Path, [object[]]$Entries)

    $archive = [IO.Compression.ZipFile]::Open($Path, [IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($entry in $Entries) {
            [IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
                $archive, $entry.Source, $entry.Name, [IO.Compression.CompressionLevel]::Optimal
            ) | Out-Null
        }
    } finally {
        $archive.Dispose()
    }
}

$pubspec = Get-Content -LiteralPath (Join-Path $projectRoot 'pubspec.yaml') -Raw -Encoding UTF8
$version = [regex]::Match($pubspec, '(?m)^version:[ \t]*(\d+\.\d+\.\d+)\+(\d+)[ \t]*\r?$')
if (-not $version.Success) { throw 'Expected a stable version with a build number in pubspec.yaml.' }
$versionNumber = $version.Groups[1].Value
$releaseVersion = "$versionNumber+$($version.Groups[2].Value)"
$releaseTag = "v$versionNumber"

Build-WindowsRelease -Project $projectRoot
Build-WindowsRelease -Project $updaterRoot

$appEntries = @(Get-BundleEntries -Project $projectRoot -Executable 'pam_punk_studio.exe' `
    -ExcludedRoots @('updater', 'highlights-thumbnails', '.pam-punk-update'))
$updaterEntries = @(Get-BundleEntries -Project $updaterRoot -Executable 'pam_punk_studio_updater.exe' `
    -ArchivePrefix 'updater/')
$builtApp = ($appEntries | Where-Object Name -EQ 'pam_punk_studio.exe').Source
if ([Diagnostics.FileVersionInfo]::GetVersionInfo($builtApp).ProductVersion -ne $releaseVersion) {
    throw 'The built executable version does not match pubspec.yaml.'
}

Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem
$timestamp = Get-Date -Format 'yyyyMMdd-HHmmssfff'
if ($PhonePreview) { $timestamp = "phone-preview-$timestamp" }
$output = Join-Path $projectRoot "build/releases/$releaseVersion-$timestamp"
[IO.Directory]::CreateDirectory($output) | Out-Null
$updateZip = Join-Path $output 'update.zip'
$releaseZip = Join-Path $output 'Release.zip'
Write-Bundle -Path $updateZip -Entries $appEntries
Write-Bundle -Path $releaseZip -Entries ($appEntries + $updaterEntries)

$checksums = @($updateZip, $releaseZip) | ForEach-Object {
    (Get-FileHash -LiteralPath $_ -Algorithm SHA256).Hash.ToLowerInvariant() + '  ' + [IO.Path]::GetFileName($_)
}
[IO.File]::WriteAllLines((Join-Path $output 'SHA256SUMS.txt'), $checksums, [Text.UTF8Encoding]::new($false))
Write-Output "Release $releaseTag artifacts: $output"
