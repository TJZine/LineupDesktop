# Run in the Windows CI job's clean workspace, before tests or packaging.
param([Parameter(Mandatory)] [ValidateSet('debug', 'release')] [string] $Mode)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
function Invoke-DependencyDownload {
  param(
    [string] $Name,
    [scriptblock] $Download,
    [scriptblock] $BeforeRetry = {}
  )

  for ($attempt = 1; $attempt -le 3; $attempt++) {
    try {
      & $Download
      return
    } catch [System.Management.Automation.NativeCommandExitException] {
      if ($attempt -eq 3) { throw }
      $delay = 5 * $attempt
      Write-Warning "$Name failed (attempt $attempt/3); retrying in $delay seconds."
      & $BeforeRetry
      Start-Sleep -Seconds $delay
    }
  }
}

$metadata = Import-PowerShellDataFile -LiteralPath (Join-Path $env:GITHUB_WORKSPACE 'tool/windows/build-metadata.psd1')
$flutterSource = Join-Path $env:RUNNER_TEMP 'lineup-flutter-source'
$depotTools = Join-Path $env:RUNNER_TEMP 'depot_tools'
# Clone retries discard only their partial checkout in this job's temp directory.
Invoke-DependencyDownload -Name 'Flutter source clone' -Download {
  git clone --filter=blob:none https://github.com/flutter/flutter.git $flutterSource
} -BeforeRetry {
  if (Test-Path -LiteralPath $flutterSource) {
    Remove-Item -LiteralPath $flutterSource -Recurse -Force
  }
}
# A filtered clone may download missing blobs during checkout.
Invoke-DependencyDownload -Name 'Pinned Flutter checkout' -Download {
  git -C $flutterSource checkout $metadata.FlutterFrameworkRevision
}
if ((git -C $flutterSource rev-parse HEAD).Trim() -ne $metadata.FlutterFrameworkRevision) {
  throw 'Flutter did not resolve to the pinned framework revision.'
}
if ((git -C $flutterSource rev-parse HEAD:engine/scripts/standard.gclient).Trim() -ne $metadata.FlutterStandardGclientBlob) {
  throw 'Pinned Flutter standard.gclient blob does not match.'
}
Copy-Item -LiteralPath (Join-Path $flutterSource 'engine\scripts\standard.gclient') -Destination (Join-Path $flutterSource '.gclient')
Invoke-DependencyDownload -Name 'depot_tools clone' -Download {
  git clone --depth 1 --no-checkout https://chromium.googlesource.com/chromium/tools/depot_tools.git $depotTools
} -BeforeRetry {
  if (Test-Path -LiteralPath $depotTools) {
    Remove-Item -LiteralPath $depotTools -Recurse -Force
  }
}
Invoke-DependencyDownload -Name 'Pinned depot_tools fetch' -Download {
  git -C $depotTools fetch --depth 1 origin $metadata.DepotToolsRevision
}
git -C $depotTools checkout --detach $metadata.DepotToolsRevision
if ((git -C $depotTools rev-parse HEAD).Trim() -ne $metadata.DepotToolsRevision) {
  throw 'depot_tools did not resolve to the pinned revision.'
}
$env:PATH = "$depotTools;$env:PATH"
Invoke-DependencyDownload -Name 'depot_tools bootstrap' -Download {
  & (Join-Path $depotTools 'bootstrap\win_tools.bat')
}
$env:DEPOT_TOOLS_UPDATE = '0'
$env:DEPOT_TOOLS_WIN_TOOLCHAIN = '0'
$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
$env:GYP_MSVS_OVERRIDE_PATH = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
$env:WINDOWSSDKDIR = "${env:ProgramFiles(x86)}\Windows Kits\10"
# Keep the pinned toolchain for subsequent verification and application build.
$depotTools | Out-File -FilePath $env:GITHUB_PATH -Encoding utf8 -Append
@(
  "DEPOT_TOOLS_UPDATE=$env:DEPOT_TOOLS_UPDATE"
  "DEPOT_TOOLS_WIN_TOOLCHAIN=$env:DEPOT_TOOLS_WIN_TOOLCHAIN"
  "GYP_MSVS_OVERRIDE_PATH=$env:GYP_MSVS_OVERRIDE_PATH"
  "WINDOWSSDKDIR=$env:WINDOWSSDKDIR"
) | Out-File -FilePath $env:GITHUB_ENV -Encoding utf8 -Append
Set-Location $flutterSource
# gclient resumes the existing partial dependency sync; do not retry the build.
Invoke-DependencyDownload -Name 'Flutter engine dependency sync' -Download {
  gclient sync --no-history
}
& "$env:GITHUB_WORKSPACE\tool\flutter_engine\apply.ps1" -FlutterRoot $flutterSource
$ninja = (Get-Command ninja.exe -CommandType Application).Source
python "$env:GITHUB_WORKSPACE/tool/flutter_engine/desktop_accessibility.py" build `
  --flutter-root $flutterSource --platform windows --architecture x64 --mode $Mode `
  --ninja $ninja --gclient (Join-Path $depotTools 'gclient.bat') --jobs 2
