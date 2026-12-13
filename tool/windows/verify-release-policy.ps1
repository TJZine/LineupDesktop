#Requires -Version 7.4

[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$repository = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
$scripts = @(
  'tool/ci/build-windows-engine.ps1',
  'tool/flutter_engine/apply.ps1',
  'tool/windows/build-inputs.ps1',
  'tool/windows/build-release.ps1',
  'tool/windows/ninja-diagnostics.ps1',
  'tool/windows/package.ps1',
  'tool/windows/crt-inputs.ps1',
  'tool/windows/verify-crt-inputs.ps1',
  'tool/windows/prepare-mpv.ps1',
  'tool/windows/run.ps1',
  'tool/windows/verify-build-inputs.ps1',
  'tool/windows/verify-release-policy.ps1',
  'tool/windows/verify-release-authorities.ps1'
)
foreach ($relative in $scripts) {
  $tokens = $null
  $errors = $null
  [Management.Automation.Language.Parser]::ParseFile(
    (Join-Path $repository $relative),
    [ref] $tokens,
    [ref] $errors
  ) | Out-Null
  if ($errors.Count) {
    throw "$relative has PowerShell parse errors: $($errors.Message -join '; ')"
  }
}

. (Join-Path $repository 'tool/windows/build-inputs.ps1')

$buildReleasePath = Join-Path $repository 'tool/windows/build-release.ps1'
$launcherPath = Join-Path $repository 'tool/windows/run.ps1'

. (Join-Path $PSScriptRoot 'verify-build-inputs.ps1')
Assert-WindowsBuildInputContracts -LauncherPath $launcherPath -ReleasePath $buildReleasePath

. (Join-Path $PSScriptRoot 'verify-release-authorities.ps1')
Assert-WindowsReleaseAuthorities

. (Join-Path $PSScriptRoot 'verify-crt-inputs.ps1')
Assert-WindowsCrtInputs

$metadataPath = Join-Path $repository 'tool/windows/build-metadata.psd1'
$metadata = Import-PowerShellDataFile -LiteralPath $metadataPath
$flutterVersion = Get-Content -Raw -LiteralPath (Join-Path $repository 'tool/flutter_version.json') |
  ConvertFrom-Json
if ($flutterVersion.frameworkRevision -ne $metadata.FlutterFrameworkRevision) {
  throw 'tool/flutter_version.json does not match FlutterFrameworkRevision.'
}
$requiredMetadata = @(
  'FlutterFrameworkRevision',
  'FlutterEngineRevision',
  'FlutterManagerPath',
  'FlutterManagerBlob',
  'FlutterPatchedManagerSha256',
  'FlutterStandardGclientBlob',
  'FlutterEnginePatchPath',
  'FlutterEnginePatchSha256',
  'DepotToolsRevision',
  'MpvVersion',
  'FfmpegVersion',
  'LibplaceboVersion'
)
foreach ($name in $requiredMetadata) {
  if (-not $metadata[$name] -or [string]::IsNullOrWhiteSpace($metadata[$name].ToString())) {
    throw "build-metadata.psd1 is missing $name."
  }
}
foreach ($name in @(
    'FlutterFrameworkRevision',
    'FlutterEngineRevision',
    'FlutterManagerBlob',
    'FlutterStandardGclientBlob',
    'DepotToolsRevision'
  )) {
  if ($metadata[$name] -notmatch '^[A-Fa-f0-9]{40}$') {
    throw "build-metadata.psd1 has an invalid Git identity for $name."
  }
}
foreach ($name in @('FlutterPatchedManagerSha256', 'FlutterEnginePatchSha256')) {
  if ($metadata[$name] -notmatch '^[A-Fa-f0-9]{64}$') {
    throw "build-metadata.psd1 has an invalid SHA-256 for $name."
  }
}

$patchPath = $metadata.FlutterEnginePatchPath
if ($patchPath -notmatch '^[A-Za-z0-9._/-]+$' -or
  [IO.Path]::IsPathRooted($patchPath) -or
  ($patchPath -split '/') -contains '..') {
  throw 'FlutterEnginePatchPath must be a safe repository-relative path.'
}
$patch = Join-Path $repository $patchPath
if (-not (Test-Path -LiteralPath $patch -PathType Leaf) -or
  (Get-FileHash -Algorithm SHA256 -LiteralPath $patch).Hash.ToUpperInvariant() -ne
  $metadata.FlutterEnginePatchSha256) {
  throw 'Flutter engine patch does not match the pinned SHA-256.'
}

foreach ($relative in @(
    'LICENSE',
    'docs/windows-runtime.md',
    'tool/flutter_engine/NOTICE',
    'pubspec.lock',
    'pubspec.yaml'
  )) {
  if (-not (Test-Path -LiteralPath (Join-Path $repository $relative) -PathType Leaf)) {
    throw "Required package policy input is missing: $relative"
  }
}

$noticeManifest = Join-Path $repository 'third_party/libmpv/notice-hashes.psd1'
$licenseHashes = Import-PowerShellDataFile -LiteralPath $noticeManifest
$licenseDirectory = Join-Path $repository 'third_party/libmpv/licenses'
foreach ($entry in $licenseHashes.GetEnumerator()) {
  $license = Join-Path $licenseDirectory $entry.Key
  if (-not (Test-Path -LiteralPath $license -PathType Leaf) -or
    (Get-FileHash -Algorithm SHA256 -LiteralPath $license).Hash.ToUpperInvariant() -ne
    $entry.Value) {
    throw "Pinned runtime license does not match $($entry.Key)."
  }
}
foreach ($license in Get-ChildItem -LiteralPath $licenseDirectory -Force) {
  if (-not $licenseHashes.ContainsKey($license.Name)) {
    throw "Unpinned runtime license: $($license.Name)."
  }
}
$manifest = Get-Content -Raw -LiteralPath (Join-Path $repository 'tool/flutter_engine/desktop-accessibility.json') | ConvertFrom-Json
$windowsPatches = @($manifest.patches | Where-Object { $_.platforms -contains 'windows' })
$expectedWindowsPatches = @('tool/flutter_engine/0002-desktop-accessibility.patch',
  'tool/flutter_engine/0004-windows-test-fixtures.patch')
if ($manifest.schemaVersion -ne 2 -or $windowsPatches.Count -ne 2) {
  throw 'Windows AX/fixture manifest authorities disagree.'
}
for ($index = 0; $index -lt 2; $index++) {
  if ($windowsPatches[$index].path -cne $expectedWindowsPatches[$index] -or
    $windowsPatches[$index].sha256 -ne (Get-FileHash -Algorithm SHA256 -LiteralPath (Join-Path $repository $expectedWindowsPatches[$index])).Hash) {
    throw 'Windows AX/fixture manifest/patch authorities disagree.'
  }
}
Write-Host 'Windows release policy inputs are internally consistent.'
