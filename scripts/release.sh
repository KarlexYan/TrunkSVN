#!/usr/bin/env bash
set -euo pipefail

# 一键发版脚本：更新版本号 → 跑测试 → 构建打包 .app & .zip → 推 tag → 创建 GitHub Release（自动设为 Latest）并上传附件
# 用法：./scripts/release.sh 0.1.2-alpha "简要更新说明（可选）"

if [ $# -lt 1 ]; then
    echo "用法: $0 <version> [release_notes]"
    echo "示例: $0 0.1.2-alpha \"- 修复 xxx\""
    exit 1
fi

VERSION="$1"
NOTES="${2:-}"
TAG="v${VERSION}"
OWNER="KarlexYan"
REPO="TrunkSVN"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

PREV_TAG="$(git tag --sort=-v:refname | head -n 1 || true)"

echo "==> 1. 更新版本号为 $VERSION ..."
python3 - "$VERSION" <<'PY'
import re, sys
v = sys.argv[1]
p = "scripts/build_app.sh"
s = open(p, encoding="utf-8").read()
s2, n = re.subn(r'^VERSION=".*"$', f'VERSION="{v}"', s, count=1, flags=re.M)
if n != 1:
    raise SystemExit("Failed to update VERSION in scripts/build_app.sh")
open(p, "w", encoding="utf-8").write(s2)
PY

echo "==> 2. 运行核心层冒烟测试..."
if ! swift --version >/dev/null 2>&1 && [ -d "/Library/Developer/CommandLineTools" ]; then
    export DEVELOPER_DIR="/Library/Developer/CommandLineTools"
fi
ACTIVE_DEV="${DEVELOPER_DIR:-$(xcode-select -p 2>/dev/null || true)}"
if [ -z "${SDKROOT:-}" ] && [[ "$ACTIVE_DEV" == *CommandLineTools* ]]; then
    for cand in /Library/Developer/CommandLineTools/SDKs/MacOSX26*.sdk /Library/Developer/CommandLineTools/SDKs/MacOSX15*.sdk; do
        if [ -d "$cand" ]; then
            export SDKROOT="$cand"
            break
        fi
    done
fi
swift run SVNKitSmoke

echo "==> 3. 编译并打包 TrunkSVN.app..."
# 打包覆盖 dist/TrunkSVN.app 前先优雅停止本机运行中的旧进程，避免 codesign 遇到 Input/output error
pkill -x TrunkSVN 2>/dev/null || true
pkill -x TrunkSVNFinderSync 2>/dev/null || true
sleep 0.5
# 公开分发的 Release zip 默认用干净临时签名（除非显式配置 RELEASE_SIGN_IDENTITY 为正式 Developer ID），
# 避免把开发机个人本地证书塞进发给其他用户的压缩包
SIGN_IDENTITY="${RELEASE_SIGN_IDENTITY:--}" ./scripts/build_app.sh

ZIP_NAME="TrunkSVN-${TAG}-macOS-arm64.zip"
ZIP_PATH="dist/${ZIP_NAME}"
rm -f "$ZIP_PATH"
ditto -c -k --sequesterRsrc --keepParent dist/TrunkSVN.app "$ZIP_PATH"
SHA256="$(shasum -a 256 "$ZIP_PATH" | awk '{print $1}')"
echo "   ZIP: $ZIP_PATH (SHA-256: $SHA256)"

# 打包完分发 zip 后，若本机存在固定自签名证书，自动为本机 dist/TrunkSVN.app 恢复固定签名
LOCAL_HASH="$(security find-identity -v -p codesigning 2>/dev/null | awk '$0 ~ /"TrunkSVN Local Sign"/ { print $2; exit }')"
if [ -n "$LOCAL_HASH" ]; then
    echo "   为本机 dist/TrunkSVN.app 恢复固定签名 ($LOCAL_HASH)..."
    codesign --force --sign "$LOCAL_HASH" --timestamp=none \
        --entitlements "$ROOT/Sources/TrunkSVNFinderSync/TrunkSVNFinderSync.entitlements" \
        dist/TrunkSVN.app/Contents/PlugIns/TrunkSVNFinderSync.appex
    codesign --force --sign "$LOCAL_HASH" --timestamp=none dist/TrunkSVN.app
fi

echo "==> 4. 提交版本变更并推送 tag $TAG ..."
if ! git diff --quiet scripts/build_app.sh; then
    git add scripts/build_app.sh
    git commit -m "chore: bump version to ${VERSION}"
fi
git push origin main
if ! git rev-parse "$TAG" >/dev/null 2>&1; then
    git tag -a "$TAG" -m "TrunkSVN ${TAG}"
fi
git push origin "$TAG"

echo "==> 5. 创建 GitHub Release（自动设为 Latest）并上传附件..."
python3 - "$OWNER" "$REPO" "$TAG" "$VERSION" "$NOTES" "$PREV_TAG" "$ZIP_PATH" "$ZIP_NAME" "$SHA256" <<'PY'
import json, subprocess, sys, urllib.request

owner, repo, tag, version, notes, prev_tag, zip_path, zip_name, sha256 = sys.argv[1:10]

cred = subprocess.run(
    ["git", "credential", "fill"],
    input="protocol=https\nhost=github.com\n\n",
    capture_output=True, text=True, check=True,
)
token = next((l.split("=", 1)[1].strip() for l in cred.stdout.splitlines() if l.startswith("password=")), "")
if not token:
    raise SystemExit("未在 git credential helper 中找到 github.com 凭据")

headers = {
    "Authorization": f"Bearer {token}",
    "Accept": "application/vnd.github+json",
    "X-GitHub-Api-Version": "2022-11-28",
    "User-Agent": "TrunkSVN-Release",
}

lines = [f"## TrunkSVN {tag}", ""]
if notes.strip():
    lines += ["### What's Changed / 更新内容", notes.strip(), ""]
lines += [
    "### Requirements / 运行环境",
    "- macOS 14.0+ (Apple Silicon `arm64`)",
    "- Subversion CLI (`brew install subversion`)",
    "",
    "### First Launch Note / 首次打开提示",
    "```bash",
    "xattr -cr /Applications/TrunkSVN.app",
    "```",
    "",
    "### Checksum",
    f"- `{zip_name}` SHA-256: `{sha256}`",
]
if prev_tag and prev_tag != tag:
    lines += ["", f"**Full Changelog**: https://github.com/{owner}/{repo}/compare/{prev_tag}...{tag}"]

payload = {
    "tag_name": tag,
    "target_commitish": "main",
    "name": f"TrunkSVN {tag}",
    "body": "\n".join(lines) + "\n",
    "draft": False,
    # 始终设为 Latest，确保仓库首页右侧栏直接显示最新版本下载入口
    "prerelease": False,
    "make_latest": "true",
}
req = urllib.request.Request(
    f"https://api.github.com/repos/{owner}/{repo}/releases",
    data=json.dumps(payload).encode("utf-8"),
    headers={**headers, "Content-Type": "application/json"},
    method="POST",
)
with urllib.request.urlopen(req) as resp:
    rel = json.loads(resp.read().decode("utf-8"))

rid = rel["id"]
print(f"   Release created: {rel['html_url']} (id={rid}, prerelease={rel['prerelease']})")

with open(zip_path, "rb") as f:
    data = f.read()
up = urllib.request.Request(
    f"https://uploads.github.com/repos/{owner}/{repo}/releases/{rid}/assets?name={zip_name}",
    data=data,
    headers={**headers, "Content-Type": "application/zip", "Content-Length": str(len(data))},
    method="POST",
)
with urllib.request.urlopen(up) as resp:
    asset = json.loads(resp.read().decode("utf-8"))
print(f"   Asset uploaded: {asset['name']} ({asset['size']} bytes, state={asset['state']})")
PY

echo "✅ 发布完成：https://github.com/${OWNER}/${REPO}/releases/tag/${TAG}"
