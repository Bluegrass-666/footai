#!/usr/bin/env bash
# macOS Chrome 格：自动跑第 1–5、7、8 步，输出 JSON。第 6 步另见 README。
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
cd "$REPO"

CHROME="${CHROME_BIN:-/Applications/Google Chrome.app/Contents/MacOS/Google Chrome}"
if [ ! -x "$CHROME" ]; then
  echo "[FAIL] 找不到 Chrome：$CHROME（可用 CHROME_BIN 指定）" >&2
  exit 2
fi

if [ ! -d "apps/companion_client/build/web" ]; then
  echo "构建 web ..."
  (cd apps/companion_client && flutter build web)
fi

echo "起静态服务 5173 ..."
python3 -m http.server 5173 --bind 127.0.0.1 --directory apps/companion_client/build/web >/tmp/matrix-static.log 2>&1 &
SPID=$!
trap 'kill $SPID 2>/dev/null || true' EXIT
sleep 1

SID=$(curl -sS -X POST http://127.0.0.1:8080/v1/watch-sessions \
  -H 'Content-Type: application/json' \
  -d '{"match_id":"demo-001","mode":"quiet"}' | python3 -c 'import sys,json;print(json.load(sys.stdin)["session_id"])')
echo "会话：$SID"

OUT="docs/acceptance/macos-chrome-result-$(date +%Y%m%d-%H%M).json"
node "$HERE/matrix-run.mjs" "$CHROME" 9333 "$SID" macos-chrome | tee "$OUT"
echo
echo "结果已写入：$OUT"
echo "下一步：按 README 把结果回填到 docs/acceptance/CP6-web-macos-chrome-<日期>.md，并人工补第 6 步。"
