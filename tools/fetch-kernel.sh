#!/usr/bin/env bash
# fetch-kernel.sh — 从 artifacts 分支取回最新内核，装成 ci-output/kernel-out<N>。
#
# 用法:
#   bash tools/fetch-kernel.sh 101            # 取回并装成 kernel-out101
#   bash tools/fetch-kernel.sh 101 --no-proxy # 直连（本机直连 GitHub API 可用时）
#
# 只写 ci-output/kernel-out<N>/，不改分支、不删文件、不碰设备。
# 判据：内核文件存在；build.log.gz 里出现 "XNU Build Done"；列出被跳过的 Santoni 补丁。
set -uo pipefail

N="${1:-}"
[ -n "$N" ] || { echo "usage: $0 <kernel-out 编号> [--no-proxy]" >&2; exit 3; }
shift || true
PROXY=1
for a in "$@"; do [ "$a" = "--no-proxy" ] && PROXY=0; done

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
REPO=spasmodiczz/ios-redmi2-msm8916
WORK="$ROOT/../tmp/artifacts-pull"
DEST="$ROOT/ci-output/kernel-out$N"

if [ -e "$DEST" ]; then
	echo "已存在: $DEST（不覆盖；换一个编号）" >&2
	exit 2
fi

if [ "$PROXY" = "1" ]; then
	export HTTPS_PROXY="${HTTPS_PROXY:-http://127.0.0.1:7897}"
	export HTTP_PROXY="${HTTP_PROXY:-http://127.0.0.1:7897}"
fi

rm -rf "$WORK"
if ! git clone -q --depth 1 -b artifacts "https://github.com/$REPO.git" "$WORK" 2>/dev/null; then
	echo "clone 失败；确认代理或改用 --no-proxy" >&2
	exit 2
fi

K="$WORK/kernel.development.wt86047"
L="$WORK/build.log.gz"
[ -f "$K" ] || { echo "artifacts 分支里没有 kernel.development.wt86047" >&2; exit 2; }

echo "artifacts HEAD: $(git -C "$WORK" log --oneline -1 | cut -c1-100)"
echo "kernel        : $(stat -c %s "$K" 2>/dev/null || echo '?') B  sha256=$(sha256sum "$K" | cut -c1-16)…"

if [ -f "$L" ]; then
	python3 - "$L" <<'PY'
import gzip, sys, re
t = gzip.open(sys.argv[1], 'rt', errors='replace').read()
print("build done    :", "XNU Build Done" in t)
skipped = re.findall(r'Skipping patch [^\n]*?/([A-Za-z0-9_.\-]+\.patch)', t)
ours = [s for s in skipped if re.match(r'^\d{4}-', s)]
print("skipped(ours) :", ours if ours else "none")
print("VERDICT       :", "FAIL - a Santoni patch was skipped" if ours else "ok")
PY
else
	echo "build.log.gz  : 缺失（只校验内核文件）"
fi

mkdir -p "$DEST"
cp "$K" "$DEST/kernel.development.wt86047"
echo "installed     : $DEST/kernel.development.wt86047"
