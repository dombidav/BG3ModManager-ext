$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$solution = Join-Path $root 'BG3ModManager.sln'
$lslib = Join-Path $root 'External\lslib'
if (!(Test-Path "$lslib\LSLib\LSLib.csproj") -or !(Test-Path "$root\External\CrossSpeak\CrossSpeak\CrossSpeak.csproj")) {
    throw 'Run git submodule update --init --recursive before building.'
}

$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
$components = @(
    'Microsoft.VisualStudio.ComponentGroup.VC.Tools.143.x86.x64'
    'Microsoft.VisualStudio.Component.VC.14.44.17.14.CLI.Support'
    'Microsoft.VisualStudio.Component.Windows11SDK.22621'
)
$vsPath = & $vswhere -latest -products Microsoft.VisualStudio.Product.BuildTools -version '[18.0,19.0)' -requires $components -property installationPath
if (!$vsPath) {
    throw 'Install VS 2026 Build Tools with MSVC v143 (14.44), C++/CLI for v143 and Windows SDK 10.0.22621.0.'
}
$msbuild = Join-Path $vsPath 'MSBuild\Current\Bin\amd64\MSBuild.exe'

$sdks = dotnet --list-sdks
if (!($sdks -match '^10\.0\.\d{3} \[')) { throw 'Install the .NET 10 x64 SDK.' }
$nativeSdk = $sdks | Where-Object { $_ -match '^8\.0\.4\d\d \[' } | Select-Object -Last 1
if (!$nativeSdk) { throw 'Install the .NET 8.0.4xx x64 SDK for the pinned LSLibNative project.' }
$version, $sdkRoot = $nativeSdk -split ' \[', 2
$buildOptions = @('/nologo', '/p:Configuration=Debug', '/p:Platform=x64',
    '/p:MSBuildEnableWorkloadResolver=false', "/p:CustomAfterMicrosoftCommonTargets=$PSScriptRoot\Build-Debug.targets")

# LSLib uses both tools from the GPPG archive linked in its README.
$tools = Join-Path $lslib 'External\gppg'
if (!(Test-Path "$tools\binaries\Gppg.exe") -or !(Test-Path "$tools\binaries\Gplex.exe")) {
    $temp = Join-Path $env:TEMP ([guid]::NewGuid())
    New-Item -ItemType Directory -Path $temp | Out-Null
    try {
        $zip = Join-Path $temp 'gppg.zip'
        Invoke-WebRequest -UseBasicParsing -Uri 'https://s3.eu-central-1.amazonaws.com/nb-stor/dos-legacy/ExportTool/gppg-distro-1_5_2.zip' -OutFile $zip
        if ((Get-FileHash $zip -Algorithm SHA256).Hash -ne '94B55A051200471ABA765D50404ABE66A14742913E224ADCB65B4E8383D2905A') {
            throw 'Unexpected GPPG 1.5.2 archive hash.'
        }
        Expand-Archive -LiteralPath $zip -DestinationPath $temp
        New-Item -ItemType Directory -Path $tools -Force | Out-Null
        Copy-Item "$temp\gppg-distro-1_5_2\*" -Destination $tools -Recurse -Force
    } finally {
        Remove-Item -LiteralPath $temp -Recurse -Force
    }
}

# Run the legacy lexer on .NET Framework 4 without requiring the optional 3.5 feature.
$lexerConfig = "$tools\binaries\Gplex.exe.config"
if (!(Test-Path $lexerConfig)) {
    Set-Content -LiteralPath $lexerConfig -Encoding UTF8 -Value '<configuration><startup><supportedRuntime version="v4.0" /></startup></configuration>'
}

# C++/CLI needs full MSBuild. Generate the parsers before evaluating the C# source globs.
$env:MSBuildSDKsPath = Join-Path $sdkRoot.TrimEnd(']') "$version\Sdks"
$nativeTargets = '/t:External\LSLib\LSLib:PreBuildStoryGppgFiles;External\LSLib\LSLibStats:PreBuildStatsGppgFiles;External\LSLib\LSLibNative'
& $msbuild $solution @buildOptions $nativeTargets
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

# Use the SDK selected by global.json for all managed projects and their dependencies.
$env:MSBuildSDKsPath = $null
$env:VCTargetsPath = Join-Path $vsPath 'MSBuild\Microsoft\VC\v180\'
$managedTargets = '/t:Project\GUI;Project\Toolbox;External\LSLib\LSLibStats'
Set-Location $root
dotnet msbuild $solution @buildOptions $managedTargets /restore /m /v:minimal
exit $LASTEXITCODE
