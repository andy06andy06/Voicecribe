#!/usr/bin/env bash
# 不用打開 Xcode：在背景編譯 Release 版的 Voicecribe.app，裝到「應用程式」資料夾並開啟。
# 之後直接從 Launchpad、Spotlight 或「應用程式」資料夾點開就能用。
#
# 用法：
#   ./scripts/build-app.sh               編譯、安裝到 /Applications 並開啟
#   ./scripts/build-app.sh --no-install  只編譯，App 放在 build/Voicecribe.app
#
# 需要：Xcode（要安裝，但不用打開）、XcodeGen（brew install xcodegen）。
# 建議先執行 ./scripts/setup-signing.sh 固定簽章，重新編譯後「輔助使用」的授權才不會失效。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

INSTALL=1
case "${1:-}" in
    "") ;;
    --no-install) INSTALL=0 ;;
    -h|--help)
        sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'
        exit 0
        ;;
    *)
        echo "不認得的參數：$1（可用 --no-install）" >&2
        exit 2
        ;;
esac

BUNDLE_ID="com.voicecribe.app"
# 編譯產物放在不會被 iCloud 同步的資料夾。專案放在「桌面」或「文件」且開啟 iCloud 同步時，
# 檔案會被加上 Finder 資訊等延伸屬性，codesign 會因此拒絕（resource fork, Finder information, or similar detritus）。
DERIVED="$HOME/Library/Caches/Voicecribe/DerivedData"
BUILT_APP="$DERIVED/Build/Products/Release/Voicecribe.app"
OUTPUT_APP="$ROOT/build/Voicecribe.app"

step() { printf '\n▸ %s\n' "$1"; }

# ---- 檢查工具 ----

if ! command -v xcodegen >/dev/null 2>&1; then
    echo "找不到 xcodegen。請先安裝：brew install xcodegen" >&2
    exit 1
fi
if ! xcodebuild -version >/dev/null 2>&1; then
    cat >&2 <<'EOF'
xcodebuild 無法使用。請確認：
  1. 已從 App Store 安裝 Xcode，並且打開過一次、同意授權條款。
  2. 指令列工具指向 Xcode（不是只有 Command Line Tools）：
       sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
EOF
    exit 1
fi

if [[ ! -f Config/Local.xcconfig ]]; then
    cat <<'EOF'
⚠️  還沒有固定簽章（找不到 Config/Local.xcconfig）。
    這樣也能編譯，但每次重新編譯後都要重新授權「輔助使用」。
    建議先執行一次：./scripts/setup-signing.sh
EOF
fi

# ---- 編譯 ----

step "產生 Xcode 專案"
xcodegen generate --quiet

step "編譯 Release 版（第一次會比較久）"
xcodebuild \
    -project Voicecribe.xcodeproj \
    -scheme Voicecribe \
    -configuration Release \
    -destination 'generic/platform=macOS' \
    -derivedDataPath "$DERIVED" \
    -allowProvisioningUpdates \
    -quiet \
    build

if [[ ! -d "$BUILT_APP" ]]; then
    echo "編譯完成，但找不到 $BUILT_APP" >&2
    exit 1
fi

step "檢查內建資料"
if [[ -z "$(find "$BUILT_APP" -name s2tw.txt -print -quit)" ]]; then
    echo "錯誤：App 裡找不到簡轉繁資料 s2tw.txt。請確認已經 git pull 到最新版，再重新執行這個腳本。" >&2
    exit 1
fi
echo "簡轉繁資料：OK"

step "檢查簽章"
# 清掉延伸屬性（Finder 資訊、iCloud 標記等）；簽章不包含這些屬性，清掉不會影響簽章。
xattr -cr "$BUILT_APP"
if ! codesign --verify --deep --strict "$BUILT_APP"; then
    cat >&2 <<'EOF'
簽章檢查失敗。如果訊息是「resource fork, Finder information, or similar detritus not allowed」，
通常是專案放在有 iCloud 同步的「桌面」或「文件」資料夾。可以把專案搬到沒有同步的地方
（例如 ~/Developer/Voicecribe）再執行一次。
EOF
    exit 1
fi
AUTHORITY="$(codesign -dvv "$BUILT_APP" 2>&1 | grep -m1 '^Authority=' | cut -d= -f2- || true)"
echo "簽章：${AUTHORITY:-本機簽章（Sign to Run Locally）}"

# 複製時不帶延伸屬性，避免目的地的資料夾（例如 iCloud 同步的桌面）又加回來。
copy_app() { ditto --norsrc --noextattr --noqtn "$1" "$2"; }

rm -rf "$OUTPUT_APP"
copy_app "$BUILT_APP" "$OUTPUT_APP"
echo "App：$OUTPUT_APP"

if [[ $INSTALL -eq 0 ]]; then
    exit 0
fi

# ---- 安裝 ----

step "結束正在執行的 Voicecribe"
osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
for _ in $(seq 1 20); do
    pgrep -x Voicecribe >/dev/null 2>&1 || break
    sleep 0.25
done
pkill -x Voicecribe >/dev/null 2>&1 || true

DEST_DIR="/Applications"
if [[ ! -w "$DEST_DIR" ]]; then
    DEST_DIR="$HOME/Applications"
    mkdir -p "$DEST_DIR"
fi
DEST="$DEST_DIR/Voicecribe.app"

step "安裝到 $DEST"
rm -rf "$DEST"
copy_app "$BUILT_APP" "$DEST"
codesign --verify --deep --strict "$DEST"

step "開啟 Voicecribe"
open "$DEST"

cat <<EOF

完成。之後可以從 Launchpad、Spotlight 或「$DEST_DIR」打開 Voicecribe。
更新程式碼後，再執行一次這個腳本就會覆蓋成新版本。
EOF
