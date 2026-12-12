#!/usr/bin/env bash
# 打包給別人下載的安裝檔：dist/Voicecribe-<版本>.dmg（打開後把 Voicecribe 拖到「應用程式」）。
#
# 用法：
#   ./scripts/package-dmg.sh
#
# 簽章：一律用本機簽章（ad-hoc），不用你的 Apple Development 憑證，
#   - 不會把你的名字或 Team 寫進簽章；
#   - 沒有 Apple Developer Program（Developer ID ＋公證），用哪種簽章在別人的 Mac 上都一樣會被
#     Gatekeeper 擋一次，使用者要照 README 的「下載安裝」步驟打開。
# 架構：同時包含 Apple 晶片（arm64）與 Intel（x86_64）。
#
# 需要：Xcode（要安裝，但不用打開）、XcodeGen（brew install xcodegen）。
# 版本號在 project.yml 的 CFBundleShortVersionString；每次發佈新版前先改這個數字。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

case "${1:-}" in
    "") ;;
    -h|--help)
        sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'
        exit 0
        ;;
    *)
        echo "不認得的參數：$1" >&2
        exit 2
        ;;
esac

# 編譯產物放在不會被 iCloud 同步的資料夾，原因見 build-app.sh。
# 和 build-app.sh 分開，避免兩種簽章的產物混在一起。
DERIVED="$HOME/Library/Caches/Voicecribe/DerivedData-Release"
BUILT_APP="$DERIVED/Build/Products/Release/Voicecribe.app"
DIST="$ROOT/dist"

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

# ---- 編譯 ----

step "產生 Xcode 專案"
xcodegen generate --quiet

step "編譯 Release 版（Apple 晶片＋Intel，本機簽章）"
rm -rf "$DERIVED/Build/Products/Release"
# 指令列的設定會蓋過 Config/Local.xcconfig，所以就算你設定過固定簽章，這裡也是本機簽章。
xcodebuild \
    -project Voicecribe.xcodeproj \
    -scheme Voicecribe \
    -configuration Release \
    -destination 'generic/platform=macOS' \
    -derivedDataPath "$DERIVED" \
    -quiet \
    ARCHS="arm64 x86_64" \
    ONLY_ACTIVE_ARCH=NO \
    CODE_SIGN_STYLE=Manual \
    CODE_SIGN_IDENTITY="-" \
    DEVELOPMENT_TEAM="" \
    build

if [[ ! -d "$BUILT_APP" ]]; then
    echo "編譯完成，但找不到 $BUILT_APP" >&2
    exit 1
fi

# ---- 檢查 ----

step "檢查內建資料"
if [[ -z "$(find "$BUILT_APP" -name s2tw.txt -print -quit)" ]]; then
    echo "錯誤：App 裡找不到簡轉繁資料 s2tw.txt。請確認已經 git pull 到最新版，再重新執行這個腳本。" >&2
    exit 1
fi
echo "簡轉繁資料：OK"

step "檢查架構"
ARCHS_FOUND="$(lipo -archs "$BUILT_APP/Contents/MacOS/Voicecribe")"
echo "架構：$ARCHS_FOUND"
if [[ "$ARCHS_FOUND" != *arm64* || "$ARCHS_FOUND" != *x86_64* ]]; then
    echo "錯誤：應該同時包含 arm64 與 x86_64。" >&2
    exit 1
fi

step "檢查簽章"
# 清掉延伸屬性（Finder 資訊、iCloud 標記等）；簽章不包含這些屬性，清掉不會影響簽章。
xattr -cr "$BUILT_APP"
codesign --verify --deep --strict "$BUILT_APP"
SIGNATURE="$(codesign -dvv "$BUILT_APP" 2>&1 | grep -m1 '^Signature=' | cut -d= -f2- || true)"
if [[ "$SIGNATURE" != "adhoc" ]]; then
    echo "錯誤：預期是本機簽章（adhoc），實際是：${SIGNATURE:-（讀不到）}" >&2
    exit 1
fi
echo "簽章：本機簽章（adhoc）"

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$BUILT_APP/Contents/Info.plist")"
DMG="$DIST/Voicecribe-$VERSION.dmg"

# ---- 製作 DMG ----

step "製作 $DMG"
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/voicecribe-dmg.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
# 複製時不帶延伸屬性，避免簽章被 Finder 資訊之類的屬性弄壞。
ditto --norsrc --noextattr --noqtn "$BUILT_APP" "$STAGE/Voicecribe.app"
# 「應用程式」資料夾的捷徑：打開 DMG 後直接把 Voicecribe 拖過去。
ln -s /Applications "$STAGE/Applications"

mkdir -p "$DIST"
rm -f "$DMG"
hdiutil create \
    -volname "Voicecribe $VERSION" \
    -srcfolder "$STAGE" \
    -fs HFS+ \
    -format UDZO \
    -ov \
    "$DMG" >/dev/null
hdiutil verify "$DMG" >/dev/null
echo "DMG 檢查：OK"

SHA256="$(shasum -a 256 "$DMG" | cut -d' ' -f1)"
SIZE="$(du -h "$DMG" | cut -f1)"

cat <<EOF

完成：$DMG（$SIZE）
SHA-256：$SHA256

接下來發佈到 GitHub Releases：
  1. 打開 https://github.com/andy06andy06/Voicecribe/releases/new
  2. Tag 填 v$VERSION（選 Create new tag），Target 選 main。
  3. 標題填 Voicecribe $VERSION（macOS），說明寫這一版改了什麼，可以附上上面的 SHA-256。
  4. 把 $(basename "$DMG") 拖到下方的附件區，按 Publish release。

發佈新版前記得先改 project.yml 的 CFBundleShortVersionString（例如 0.1.0 → 0.2.0）。
EOF
