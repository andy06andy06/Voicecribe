#!/usr/bin/env bash
# 在 macOS／Linux 上交叉編譯 Windows 版的單一 exe（需要 .NET 8 SDK）。
# 用法（在 repo 根目錄）：  ./scripts/publish.sh [輸出資料夾]
set -euo pipefail
cd "$(dirname "$0")/.."
OUTPUT="${1:-dist}"

dotnet publish src/Voicecribe.App/Voicecribe.App.csproj \
    -c Release \
    -r win-x64 \
    --self-contained true \
    -p:PublishSingleFile=true \
    -p:IncludeNativeLibrariesForSelfExtract=true \
    -p:EnableCompressionInSingleFile=true \
    -p:DebugType=None \
    -o "$OUTPUT"

echo
echo "完成：$OUTPUT/Voicecribe.exe"
