#!/usr/bin/env bash
# 打包給別人下載的安裝檔：dist/Voicecribe-<版本>.dmg（打開後把 Voicecribe 拖到「應用程式」）。
#
# 用法：
#   ./scripts/package-dmg.sh
#
# 簽章：不用你的 Apple Development 憑證，不會把你的名字或 Team 寫進簽章。
#   - 有設定環境變數 VC_SIGNING_P12_BASE64（和 VC_SIGNING_P12_PASSWORD）時，改用這張固定的自簽憑證簽章。
#     簽章固定，更新後 macOS 會認得是同一個 App，不用重新允許麥克風和「輔助使用」。
#     憑證用 scripts/make-signing-cert.sh 產生；「發佈新版」會從 GitHub secrets 帶入。
#   - 沒有設定時用本機簽章（ad-hoc），每次編譯簽章都不同。
#   - 兩種都沒有 Apple 公證，在別人的 Mac 上第一次打開都會被 Gatekeeper 擋一次，
#     使用者要照 README 的「下載安裝」步驟打開。
#   - 設定 VC_REQUIRE_SIGNING=1 時，沒有憑證就直接失敗（「發佈新版」用這個，避免不小心發出本機簽章的版本）。
# 架構：只有 Apple 晶片（arm64），不支援 Intel Mac。
#
# 需要：Xcode（要安裝，但不用打開）、XcodeGen（brew install xcodegen）。
# 版本號在 project.yml 的 CFBundleShortVersionString；每次發佈新版前先改這個數字。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

case "${1:-}" in
    "") ;;
    -h|--help)
        sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'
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

# 暫存檔（臨時鑰匙圈、DMG 暫存資料夾）放在這裡，結束時清掉
WORK="$(mktemp -d "${TMPDIR:-/tmp}/voicecribe-package.XXXXXX")"
KEYCHAIN=""
ORIGINAL_KEYCHAINS=()
remove_keychain() {
    if [[ -n "$KEYCHAIN" ]]; then
        if [[ ${#ORIGINAL_KEYCHAINS[@]} -gt 0 ]]; then
            security list-keychains -d user -s "${ORIGINAL_KEYCHAINS[@]}" || true
        fi
        security delete-keychain "$KEYCHAIN" 2>/dev/null || true
        KEYCHAIN=""
    fi
}
cleanup() {
    remove_keychain
    if [[ -n "$WORK" && -d "$WORK" ]]; then
        rm -rf -- "$WORK"
    fi
}
trap cleanup EXIT

if [[ "${VC_REQUIRE_SIGNING:-}" == "1" && -z "${VC_SIGNING_P12_BASE64:-}" ]]; then
    cat >&2 <<'EOF'
錯誤：沒有固定簽章用的憑證（VC_SIGNING_P12_BASE64 是空的）。
請先在 Mac 上執行一次 ./scripts/make-signing-cert.sh，把憑證存進 GitHub secrets，再重新發佈。
EOF
    exit 1
fi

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

step "編譯 Release 版（Apple 晶片，本機簽章）"
rm -rf "$DERIVED/Build/Products/Release"
# 指令列的設定會蓋過 Config/Local.xcconfig，所以就算你設定過固定簽章，這裡也是本機簽章。
xcodebuild \
    -project Voicecribe.xcodeproj \
    -scheme Voicecribe \
    -configuration Release \
    -destination 'generic/platform=macOS' \
    -derivedDataPath "$DERIVED" \
    -quiet \
    ARCHS=arm64 \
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
if [[ "$ARCHS_FOUND" != "arm64" ]]; then
    echo "錯誤：應該只有 arm64（Apple 晶片）。" >&2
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

# ---- 固定簽章（有提供憑證時） ----

if [[ -n "${VC_SIGNING_P12_BASE64:-}" ]]; then
    step "改用固定簽章（自簽憑證）"
    KEYCHAIN="$WORK/signing.keychain-db"
    KEYCHAIN_PASSWORD="$(uuidgen)"
    printf '%s' "$VC_SIGNING_P12_BASE64" | base64 --decode > "$WORK/signing.p12"
    security create-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
    security set-keychain-settings -lut 3600 "$KEYCHAIN"
    security unlock-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
    security import "$WORK/signing.p12" -k "$KEYCHAIN" -P "${VC_SIGNING_P12_PASSWORD:-}" -T /usr/bin/codesign >/dev/null
    rm -f -- "$WORK/signing.p12"
    # 讓 codesign 不用跳出視窗詢問就能使用私鑰
    security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$KEYCHAIN_PASSWORD" "$KEYCHAIN" >/dev/null
    # 把臨時鑰匙圈加進搜尋清單（結束時還原）
    while IFS= read -r line; do
        line="$(printf '%s' "$line" | sed -e 's/^[[:space:]]*"//' -e 's/"[[:space:]]*$//')"
        if [[ -n "$line" ]]; then
            ORIGINAL_KEYCHAINS+=("$line")
        fi
    done < <(security list-keychains -d user)
    security list-keychains -d user -s "$KEYCHAIN" ${ORIGINAL_KEYCHAINS[@]+"${ORIGINAL_KEYCHAINS[@]}"}

    # 自簽憑證不受系統信任，所以不加 -v；用 SHA-1 指定，避免同名憑證混淆
    IDENTITY="$(security find-identity -p codesigning "$KEYCHAIN" | awk '/^ *[0-9]+\)/ { print $2; exit }')"
    if [[ -z "$IDENTITY" ]]; then
        echo "錯誤：憑證匯入後找不到可以簽章的身分。請確認憑證有「程式碼簽署」用途、密碼正確。" >&2
        security find-identity -p codesigning "$KEYCHAIN" >&2 || true
        exit 1
    fi
    echo "憑證 SHA-1：$IDENTITY"

    # 沿用編譯時的 entitlements（麥克風等）
    codesign -d --entitlements - --xml "$BUILT_APP" > "$WORK/entitlements.plist" 2>/dev/null || true
    SIGN_ARGS=(--force --sign "$IDENTITY" --keychain "$KEYCHAIN" --options runtime --timestamp=none)

    # 先簽 App 裡面的其他程式碼（如果有），由內而外，最後簽 App 本身
    while IFS= read -r -d '' nested; do
        codesign "${SIGN_ARGS[@]}" "$nested"
    done < <(find "$BUILT_APP/Contents" -depth \( -name '*.framework' -o -name '*.dylib' -o -name '*.xpc' -o -name '*.appex' -o -name '*.app' \) -print0)
    if [[ -s "$WORK/entitlements.plist" ]]; then
        codesign "${SIGN_ARGS[@]}" --entitlements "$WORK/entitlements.plist" "$BUILT_APP"
    else
        codesign "${SIGN_ARGS[@]}" "$BUILT_APP"
    fi

    codesign --verify --deep --strict "$BUILT_APP"
    REQUIREMENT="$(codesign -d -r- "$BUILT_APP" 2>&1 | sed -n 's/^designated => //p')"
    echo "Designated Requirement：$REQUIREMENT"
    if [[ "$REQUIREMENT" != *"certificate leaf"* ]]; then
        echo "錯誤：簽章沒有綁定到憑證，macOS 仍會把每個版本當成不同的 App。" >&2
        exit 1
    fi
    if ! codesign -d --entitlements - --xml "$BUILT_APP" 2>/dev/null | grep -q 'com.apple.security.device.audio-input'; then
        echo "錯誤：重新簽章後少了麥克風的 entitlement。" >&2
        exit 1
    fi
    # 簽完就移除臨時鑰匙圈，再驗證一次：使用者的 Mac 上沒有這張憑證，自動更新安裝前也會做這個檢查
    remove_keychain
    codesign --verify --deep --strict "$BUILT_APP"
    echo "沒有憑證的電腦上驗證簽章：OK"
    echo "簽章：固定簽章（自簽憑證）"
fi

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$BUILT_APP/Contents/Info.plist")"
DMG="$DIST/Voicecribe-$VERSION.dmg"

# ---- 製作 DMG ----

step "製作 $DMG"
STAGE="$WORK/dmg"
mkdir -p "$STAGE"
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

完成：${DMG}（${SIZE}）
SHA-256：${SHA256}

發佈新版通常不用自己打包：到 GitHub › Actions › 發佈新版 › Run workflow，
會自動建立 Release，並附上 DMG 和 Windows 安裝程式。
手動發佈的話，把 $(basename "$DMG") 拖到 Release 的附件區。

發佈新版前記得先改 project.yml 的 CFBundleShortVersionString（例如 0.1.0 → 0.2.0）。
EOF
