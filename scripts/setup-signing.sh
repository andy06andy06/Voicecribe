#!/usr/bin/env bash
# 產生 Config/Local.xcconfig，讓 xcodegen 產生的專案固定用你的 Apple Development 憑證簽章。
# 簽章固定後，重新編譯不會讓「輔助使用」授權失效。
#
# 用法：
#   ./scripts/setup-signing.sh               自動從鑰匙圈找 Apple Development 憑證的 Team ID
#   ./scripts/setup-signing.sh ABCDE12345    直接指定 Team ID
#
# 只會寫入 Config/Local.xcconfig（不進 git），不會修改其他檔案。
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="$ROOT/Config/Local.xcconfig"

print_next_steps() {
    cat <<'EOF'

接下來：
  1. 重新產生 Xcode 專案：
       xcodegen
  2. 系統設定 › 隱私權與安全性 › 輔助使用：選取舊的 Voicecribe，按「－」移除。
  3. 重設授權紀錄：
       tccutil reset Accessibility com.voicecribe.app
  4. 在 Xcode 按 ⌘R 執行，最後再授權「輔助使用」一次。之後重新編譯就不用再授權。
EOF
}

write_config() {
    local team="$1"
    cat > "$OUT" <<EOF
// 由 scripts/setup-signing.sh 產生，不會進 git。
VC_DEVELOPMENT_TEAM = $team
VC_CODE_SIGN_IDENTITY = Apple Development
EOF
    echo "已寫入 Config/Local.xcconfig（Team ID：$team）"
    print_next_steps
}

print_create_certificate_steps() {
    cat <<'EOF'
找不到有效的 Apple Development 憑證。請先在 Xcode 建立：
  1. Xcode › Settings… › Accounts，按左下角 ＋ 登入 Apple ID（免費帳號也可以）。
  2. 選取帳號 › Manage Certificates…，按左下角 ＋ › Apple Development。
  3. 再執行一次 ./scripts/setup-signing.sh
EOF
}

# 指定 Team ID
if [[ $# -ge 1 ]]; then
    team="$1"
    if [[ ! "$team" =~ ^[A-Z0-9]{10}$ ]]; then
        echo "Team ID 應該是 10 個大寫英數字，例如 ABCDE12345；收到的是「$team」。" >&2
        exit 1
    fi
    write_config "$team"
    exit 0
fi

if ! command -v security >/dev/null 2>&1 || ! command -v openssl >/dev/null 2>&1; then
    echo "這個腳本需要在 macOS 上執行（找不到 security 或 openssl 指令）。" >&2
    exit 1
fi

# 鑰匙圈裡有私鑰、而且仍然有效的 Apple Development 簽章身分（SHA-1）
valid_hashes="$(security find-identity -v -p codesigning 2>/dev/null \
    | awk '/"Apple Development/ { print toupper($2) }')"

if [[ -z "$valid_hashes" ]]; then
    print_create_certificate_steps
    exit 1
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# 匯出所有 Apple Development 憑證，依 SHA-1 拆成個別的 PEM 檔
security find-certificate -a -Z -c "Apple Development" -p > "$tmp/all.txt" 2>/dev/null || true
awk -v dir="$tmp" '
    /^SHA-1 hash:/ { hash = toupper($3); next }
    /-----BEGIN CERTIFICATE-----/ { file = dir "/" hash ".pem"; writing = 1 }
    writing { print > file }
    /-----END CERTIFICATE-----/ { writing = 0; close(file) }
' "$tmp/all.txt"

# 讀出每張有效憑證的 Team ID（subject 的 OU）和名稱（CN）
: > "$tmp/teams.txt"
for hash in $valid_hashes; do
    pem="$tmp/$hash.pem"
    [[ -f "$pem" ]] || continue
    subject="$(openssl x509 -in "$pem" -noout -subject 2>/dev/null || true)"
    team="$(printf '%s\n' "$subject" | grep -oE 'OU ?= ?[A-Z0-9]{10}' | head -n 1 | grep -oE '[A-Z0-9]{10}$' || true)"
    name="$(printf '%s\n' "$subject" | grep -oE 'CN ?= ?[^/,]+' | head -n 1 | sed -E 's/^CN ?= ?//' || true)"
    if [[ -n "$team" ]]; then
        printf '%s\t%s\n' "$team" "$name" >> "$tmp/teams.txt"
    fi
done

teams="$(cut -f1 "$tmp/teams.txt" | sort -u)"
count="$(printf '%s' "$teams" | grep -c . || true)"

if [[ "$count" -eq 0 ]]; then
    print_create_certificate_steps
    exit 1
fi

if [[ "$count" -gt 1 ]]; then
    echo "找到多個 Team，請指定要用哪一個："
    sort -u "$tmp/teams.txt" | while IFS=$'\t' read -r team name; do
        echo "  $team    $name"
    done
    echo
    echo "例如：./scripts/setup-signing.sh $(printf '%s\n' "$teams" | head -n 1)"
    exit 1
fi

name="$(head -n 1 "$tmp/teams.txt" | cut -f2)"
echo "使用憑證：$name"
write_config "$teams"
