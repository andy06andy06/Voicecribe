# 產生單一檔案的 Voicecribe.exe（win-x64，內含 .NET 執行環境，不需要另外安裝 .NET）。
# 用法（在 repo 根目錄）：  powershell -ExecutionPolicy Bypass -File scripts\publish.ps1
param(
    [string]$Output = "dist",
    [string]$Configuration = "Release"
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

dotnet publish src/Voicecribe.App/Voicecribe.App.csproj `
    -c $Configuration `
    -r win-x64 `
    --self-contained true `
    -p:PublishSingleFile=true `
    -p:IncludeNativeLibrariesForSelfExtract=true `
    -p:EnableCompressionInSingleFile=true `
    -p:DebugType=None `
    -o $Output
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

$exe = Join-Path $Output "Voicecribe.exe"
$size = [math]::Round((Get-Item $exe).Length / 1MB, 1)
Write-Host ""
Write-Host "完成：$exe（$size MB）"
