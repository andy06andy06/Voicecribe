#!/usr/bin/env bash
# 在 macOS／Linux 上交叉編譯 Windows 版的程式資料夾（需要 .NET 11 SDK），給安裝程式打包。
# 用法（在 repo 根目錄）：  ./scripts/publish.sh [輸出資料夾]
set -euo pipefail
cd "$(dirname "$0")/.."
OUTPUT="${1:-dist/app}"

dotnet publish src/Voicecribe.App/Voicecribe.App.csproj \
    -c Release \
    -r win-x64 \
    --self-contained true \
    -p:PublishReadyToRun=true \
    -p:DebugType=None \
    -o "$OUTPUT"

echo
echo "完成：$OUTPUT/Voicecribe.exe"
