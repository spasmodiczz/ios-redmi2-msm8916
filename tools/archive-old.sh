#!/usr/bin/env bash
# archive-old.sh -- 按保留策略把过期的 CI 产物与日志移进 _archive/，不删除任何文件。
#
# 用法：
#   bash tools/archive-old.sh                 # dry-run，只打印将要移动的项
#   bash tools/archive-old.sh --apply         # 真正移动
#   bash tools/archive-old.sh --keep 5 --console-days 30 --flash-days 60
#
# 策略（与 AGENTS.md 第 11 节一致）：
#   ci-output/kernel-out<N>/        顶层保留最新 --keep 个编号，其余进 ci-output/_archive/<YYYY-MM>/
#   log-output/console/             默认不动；给了 --console-days N 才把 N 天前的移走
#   log-output/flash/               默认不动；给了 --flash-days N 才把 N 天前的移走
#
# 日志默认不归档：体积小（合计约 100 MB），且 CHECKPOINT.md / docs 里大量按文件名引用，
# 移走会断证据链。确需归档时先确认没有文档引用，再显式给天数。
#
# 归档按文件/目录自身的 mtime 归月；同名目标已存在时直接报错退出，不覆盖。
# boot/ 不在本脚本范围内：shim 包的取舍需要人工判断哪个实验还有效。

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APPLY=0
KEEP=3
CONSOLE_DAYS=0
FLASH_DAYS=0

while [ $# -gt 0 ]; do
    case "$1" in
        --apply) APPLY=1; shift ;;
        --keep) KEEP="${2:?--keep 需要一个数字}"; shift 2 ;;
        --console-days) CONSOLE_DAYS="${2:?}"; shift 2 ;;
        --flash-days) FLASH_DAYS="${2:?}"; shift 2 ;;
        -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
        *) echo "未知参数: $1" >&2; exit 2 ;;
    esac
done

[ "$APPLY" -eq 1 ] && echo "模式：APPLY（会移动文件）" || echo "模式：DRY-RUN（只打印，加 --apply 才移动）"
echo "保留：kernel-out 最新 $KEEP 个 / console ${CONSOLE_DAYS:-关闭} 天 / flash ${FLASH_DAYS:-关闭} 天"
echo

moved=0
skipped=0

move_to() {
    local src="$1" destdir="$2"
    local name dest
    name="$(basename "$src")"
    dest="$destdir/$name"
    if [ -e "$dest" ]; then
        echo "  冲突，跳过（目标已存在）: $dest" >&2
        skipped=$((skipped + 1))
        return 0
    fi
    if [ "$APPLY" -eq 1 ]; then
        mkdir -p "$destdir"
        mv "$src" "$dest"
        echo "  moved: $name -> ${destdir#"$ROOT"/}/"
    else
        echo "  would move: $name -> ${destdir#"$ROOT"/}/"
    fi
    moved=$((moved + 1))
}

# --- 1. ci-output：按编号保留最新 KEEP 个 ---
echo "[1] ci-output/kernel-out<N>"
ci="$ROOT/ci-output"
if [ -d "$ci" ]; then
    # Keep the NEWEST KEEP numbers: list ascending, then drop the last KEEP.
    # (tail -n +KEEP+1 would instead drop the newest, which is the opposite.)
    nums=$(find "$ci" -mindepth 1 -maxdepth 1 -type d -name 'kernel-out*' -printf '%f\n' 2>/dev/null \
        | sed 's/^kernel-out//' | grep -E '^[0-9]+$' | sort -n | head -n "-$KEEP" || true)
    if [ -z "$nums" ]; then
        echo "  无需归档"
    else
        for n in $nums; do
            d="$ci/kernel-out$n"
            [ -d "$d" ] || continue
            move_to "$d" "$ci/_archive/$(date -r "$d" +%Y-%m)"
        done
    fi
else
    echo "  $ci 不存在"
fi

# --- 2/3. 日志按天数 ---
archive_logs() {
    local dir="$1" days="$2" label="$3" dest_root="$4"
    echo "[$label] $dir"
    if [ "$days" -le 0 ]; then echo "  已关闭（默认不归档日志）"; return 0; fi
    if [ ! -d "$dir" ]; then echo "  $dir 不存在"; return 0; fi
    local found=0 f
    while IFS= read -r -d '' f; do
        found=1
        move_to "$f" "$dest_root/$(date -r "$f" +%Y-%m)"
    done < <(find "$dir" -mindepth 1 -maxdepth 1 -type f -mtime "+$days" -print0)
    [ "$found" -eq 0 ] && echo "  无需归档"
}

archive_logs "$ROOT/log-output/console" "$CONSOLE_DAYS" 2 "$ROOT/log-output/_archive"
archive_logs "$ROOT/log-output/flash"   "$FLASH_DAYS"   3 "$ROOT/log-output/_archive"

echo
echo "合计：$moved 项待处理，$skipped 项因冲突跳过"
if [ "$APPLY" -eq 0 ] && [ "$moved" -gt 0 ]; then
    echo "确认无误后加 --apply 执行。"
fi
echo "提示：归档只移动不删除；删除需逐项确认。归档结果写进本轮结束报告的「改动」。"
