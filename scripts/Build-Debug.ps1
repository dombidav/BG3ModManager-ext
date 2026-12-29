$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$solution = Join-Path $root 'BG3ModManager.sln'
$lslib = Join-Path $root 'External\lslib'
if (!(Test-Path "$lslib\LSLib\LSLib.csproj") -or !(Test-Path "$root\External\CrossSpeak\CrossSpeak\CrossSpeak.csproj")) {
    throw 'Run git submodule update --init --recursive before building.'
}

$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
$msbuild = & $vswhere -latest -products Microsoft.VisualStudio.Product.BuildTools -version '[17.0,18.0)' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 Microsoft.VisualStudio.Component.VC.CLI.Support Microsoft.VisualStudio.Component.Windows11SDK.22621 -find 'MSBuild\Current\Bin\amd64\MSBuild.exe'
if (!$msbuild) {
    throw 'Install VS 2022 Build Tools with MSVC v143, C++/CLI and Windows SDK 10.0.22621.0.'
}

# The C++ workload alone does not install the MSBuild .NET SDK resolver.
$sdk = dotnet --list-sdks | Where-Object { $_ -match '^8\.0\.4\d\d \[' } | Select-Object -Last 1
if (!$sdk) { throw 'Install the .NET 8.0.4xx x64 SDK.' }
$version, $sdkRoot = $sdk -split ' \[', 2
$env:MSBuildSDKsPath = Join-Path $sdkRoot.TrimEnd(']') "$version\Sdks"
$buildOptions = @('/nologo', '/p:Configuration=Debug', '/p:Platform=x64',
    '/p:MSBuildEnableWorkloadResolver=false')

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

# Generate the parsers before the solution evaluates its C# source globs.
$parsers = '/t:External\LSLib\LSLib:PreBuildStoryGppgFiles;External\LSLib\LSLibStats:PreBuildStatsGppgFiles'
& $msbuild $solution @buildOptions $parsers
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

& $msbuild $solution @buildOptions /restore /m /v:minimal
exit $LASTEXITCODE
