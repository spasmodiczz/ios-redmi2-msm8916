#!/bin/bash
# 刷写操作统一包装：所有 fastboot / adb 写入动作都落盘日志。
#
# 用法：
#   bash tools/flash-logged.sh <标签> <命令...>
# 例：
#   bash tools/flash-logged.sh flash-userdata fastboot flash userdata /e/ios-rootfs/xxx.img
#   bash tools/flash-logged.sh boot-shim     fastboot boot /e/ios-rootfs/shim-boot-xxx.img
#
# 日志落在 ios-port/log-output/flash/<时间戳>-<标签>.log，含命令、开始/结束时间、耗时、退出码和完整输出。
# 即使命令被中断（Ctrl-C）也会写一条中断记录，避免"不知道刷到哪了"。

set -u

LABEL="${1:?需要标签}"
shift
[ $# -gt 0 ] || { echo "需要一条命令"; exit 2; }

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/log-output/flash"
mkdir -p "$DIR"

STAMP="$(date +%Y%m%d-%H%M%S)"
LOG="$DIR/$STAMP-$LABEL.log"

START_H="$(date +%H:%M:%S)"
START_S="$(date +%s)"

{
    echo "================================================================"
    echo "label    : $LABEL"
    echo "start    : $START_H"
    echo "cwd      : $(pwd)"
    echo "command  : $*"
    echo "================================================================"
} | tee "$LOG"

on_int() {
    {
        echo
        echo "!!! INTERRUPTED at $(date +%H:%M:%S) after $(( $(date +%s) - START_S ))s"
        echo "!!! 设备可能处于中间状态，恢复方式见 ios-port/CHECKPOINT.md"
    } | tee -a "$LOG"
    exit 130
}
trap on_int INT TERM

"$@" 2>&1 | tee -a "$LOG"
RC="${PIPESTATUS[0]}"

{
    echo "================================================================"
    echo "end      : $(date +%H:%M:%S)"
    echo "elapsed  : $(( $(date +%s) - START_S ))s"
    echo "exit code: $RC"
    echo "log      : $LOG"
    echo "================================================================"
} | tee -a "$LOG"

exit "$RC"
