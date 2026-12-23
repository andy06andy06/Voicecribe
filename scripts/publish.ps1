# 產生 Voicecribe 的程式資料夾（win-x64，內含 .NET 執行環境，不需要另外安裝 .NET），給安裝程式打包。
# 不用「單一 exe」：單一 exe 每次啟動都要把內容解壓到暫存資料夾再載入，啟動比較慢，也容易被防毒軟體誤判。
# 用 ReadyToRun 預先編譯，啟動更快。
# 用法（在 repo 根目錄）：  powershell -ExecutionPolicy Bypass -File scripts\publish.ps1
# 這個檔案要存成 UTF-8 with BOM：沒有 BOM 時 Windows PowerShell 5.1 會用系統碼頁讀取，中文字串會讓腳本解析失敗。
param(
    [string]$Output = "dist/app",
    [string]$Configuration = "Release"
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

dotnet publish src/Voicecribe.App/Voicecribe.App.csproj `
    -c $Configuration `
    -r win-x64 `
    --self-contained true `
    -p:PublishReadyToRun=true `
    -p:DebugType=None `
    -o $Output
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

$exe = Join-Path $Output "Voicecribe.exe"
$size = [math]::Round(((Get-ChildItem $Output -Recurse -File | Measure-Object Length -Sum).Sum) / 1MB, 1)
Write-Host ""
Write-Host "完成：$exe（整個資料夾 $size MB）"
