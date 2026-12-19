#!/usr/bin/env bash
# 產生「發佈新版」用的固定簽章憑證（自簽），存進 GitHub secrets。只需要做一次。
#
# 用法（在 Voicecribe 的資料夾裡執行）：
#   ./scripts/make-signing-cert.sh            產生憑證，用 gh 存進這個 repo 的 secrets
#   ./scripts/make-signing-cert.sh --force    已經有憑證時仍然換一張新的（換了之後使用者要再授權一次）
#
# 為什麼：DMG 原本用本機簽章（ad-hoc），每次編譯簽章都不同，macOS 會把每個新版本當成不同的 App，
# 更新後要重新允許麥克風和「輔助使用」。改用一張固定的憑證簽章後，之後的更新就不用重新授權。
#
# 會存進 GitHub secrets 的兩個值：
#   VC_SIGNING_P12_BASE64     憑證和私鑰（.p12，base64）
#   VC_SIGNING_P12_PASSWORD   .p12 的密碼（隨機產生）
# 憑證名稱是「Voicecribe Code Signing」，不含你的名字或 Apple 帳號。
# 私鑰只存在 GitHub secrets，這台電腦上的暫存檔在結束時刪掉。
#
# 需要：openssl（macOS 內建）、GitHub CLI（brew install gh，並執行過 gh auth login）。
# 沒有 gh 的話，腳本會把兩個值依序複製到剪貼簿，讓你貼到 GitHub 網頁上。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

FORCE=0
case "${1:-}" in
    "") ;;
    --force) FORCE=1 ;;
    -h|--help)
        sed -n '2,19p' "$0" | sed 's/^# \{0,1\}//'
        exit 0
        ;;
    *)
        echo "不認得的參數：$1" >&2
        exit 2
        ;;
esac

OPENSSL=/usr/bin/openssl
if [[ ! -x "$OPENSSL" ]]; then
    OPENSSL="$(command -v openssl || true)"
fi
if [[ -z "$OPENSSL" ]]; then
    echo "找不到 openssl。" >&2
    exit 1
fi

HAVE_GH=0
if command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then
    HAVE_GH=1
fi

if [[ "$HAVE_GH" == "1" && "$FORCE" != "1" ]]; then
    if gh secret list 2>/dev/null | awk '{ print $1 }' | grep -qx 'VC_SIGNING_P12_BASE64'; then
        cat >&2 <<'EOF'
這個 repo 已經有簽章憑證（VC_SIGNING_P12_BASE64）。
換新憑證後，下一次更新使用者又要重新授權一次，所以預設不覆蓋。
確定要換的話：./scripts/make-signing-cert.sh --force
EOF
        exit 1
    fi
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/voicecribe-cert.XXXXXX")"
cleanup() {
    if [[ -n "$WORK" && -d "$WORK" ]]; then
        rm -rf -- "$WORK"
    fi
}
trap cleanup EXIT
chmod 700 "$WORK"

cat > "$WORK/cert.cnf" <<'EOF'
[ req ]
distinguished_name = dn
x509_extensions = codesign
prompt = no

[ dn ]
CN = Voicecribe Code Signing

[ codesign ]
basicConstraints = critical, CA:FALSE
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
subjectKeyIdentifier = hash
EOF

echo "▸ 產生憑證（RSA 2048，有效 20 年）"
"$OPENSSL" req -x509 -newkey rsa:2048 -nodes -sha256 -days 7300 \
    -config "$WORK/cert.cnf" \
    -keyout "$WORK/key.pem" -out "$WORK/cert.pem" 2>/dev/null

PASSWORD="$("$OPENSSL" rand -hex 24)"
# 用 macOS 的 security 指令一定認得的加密方式匯出
"$OPENSSL" pkcs12 -export \
    -inkey "$WORK/key.pem" -in "$WORK/cert.pem" \
    -name "Voicecribe Code Signing" \
    -certpbe PBE-SHA1-3DES -keypbe PBE-SHA1-3DES -macalg sha1 \
    -passout "pass:$PASSWORD" \
    -out "$WORK/signing.p12"
P12_BASE64="$(base64 < "$WORK/signing.p12" | tr -d '\n')"
FINGERPRINT="$("$OPENSSL" x509 -in "$WORK/cert.pem" -noout -fingerprint -sha1 | cut -d= -f2 | tr -d ':')"
echo "憑證 SHA-1：$FINGERPRINT"

if [[ "$HAVE_GH" == "1" ]]; then
    echo "▸ 存進 GitHub secrets"
    printf '%s' "$P12_BASE64" | gh secret set VC_SIGNING_P12_BASE64
    printf '%s' "$PASSWORD" | gh secret set VC_SIGNING_P12_PASSWORD
    echo "完成：已存入 VC_SIGNING_P12_BASE64 和 VC_SIGNING_P12_PASSWORD。"
else
    if ! command -v pbcopy >/dev/null 2>&1; then
        echo "沒有 gh 也沒有 pbcopy，無法存進 GitHub。請安裝 gh（brew install gh）並執行 gh auth login 後再試。" >&2
        exit 1
    fi
    cat <<'EOF'

沒有找到登入過的 GitHub CLI（gh），改成手動貼上：
  打開 GitHub 上這個 repo › Settings › Secrets and variables › Actions › New repository secret
EOF
    printf '%s' "$P12_BASE64" | pbcopy
    echo
    echo "1) Name 填 VC_SIGNING_P12_BASE64，Secret 貼上（已經複製到剪貼簿），按 Add secret。"
    read -r -p "   完成後按 Enter 繼續…" _
    printf '%s' "$PASSWORD" | pbcopy
    echo "2) 再新增一個：Name 填 VC_SIGNING_P12_PASSWORD，Secret 貼上（已經複製到剪貼簿），按 Add secret。"
    read -r -p "   完成後按 Enter 繼續…" _
    printf '' | pbcopy
    echo "完成，剪貼簿已清空。"
fi

cat <<'EOF'

之後「發佈新版」打包的 DMG 會用這張憑證簽章。
第一次換成固定簽章的那個版本，更新後還要再授權一次；之後的更新就不用了。
EOF
