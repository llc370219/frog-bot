# 编译并打包原生 Windows 客户端（输出 build/frog-windows-x64.zip 与 build/win-x64/frog.exe）
param(
    [string]$Version = "",
    [string]$Rid = "win-x64"
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
Push-Location $Root

try {
    $OutDir = Join-Path $Root "build\$Rid"
    if (Test-Path $OutDir) { Remove-Item -Recurse -Force $OutDir }

    $Props = @(
        "-c", "Release",
        "-r", $Rid,
        "--self-contained", "true",
        "-p:PublishSingleFile=true",
        "-p:IncludeNativeLibrariesForSelfExtract=true",
        "-p:DebugType=none",
        "-p:DebugSymbols=false",
        "-o", $OutDir
    )
    if ($Version -ne "") {
        $Props += "-p:Version=$Version"
        $Props += "-p:FileVersion=$Version.0"
        $Props += "-p:AssemblyVersion=$Version.0"
    }

    Write-Host "→ 正在编译原生 Windows 客户端 ($Rid)..."
    dotnet publish "Frog\Frog.csproj" @Props
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

    $ZipPath = Join-Path $Root "build\frog-windows-$($Rid.Replace('win-','')).zip"
    if (Test-Path $ZipPath) { Remove-Item -Force $ZipPath }
    Compress-Archive -Path "$OutDir\*" -DestinationPath $ZipPath -CompressionLevel Optimal
    Write-Host "✓ 完成：$ZipPath"
} finally {
    Pop-Location
}
