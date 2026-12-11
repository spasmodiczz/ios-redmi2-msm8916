#!/usr/bin/env bash
# wait-device.sh — poll until the phone shows up in the requested mode.
#
# Read-only: only `fastboot devices` / `fastboot getvar product` / `adb devices`.
# No flash, no boot, no erase. Prints a line only when the observed state
# changes, so it can run in the background for ten minutes without spam.
#
# Usage:
#   bash tools/wait-device.sh [fastboot|fastboot-ready|recovery|any] [timeout_seconds]
#
# fastboot       设备出现在 fastboot 列表即可（可能是半初始化，命令仍会写失败）
# fastboot-ready 还要求 `fastboot getvar product` 成功，即真的能收发命令
#
# Exit codes: 0 = target mode reached, 2 = timeout, 3 = bad arguments.
set -uo pipefail

TARGET="${1:-fastboot}"
LIMIT="${2:-600}"
case "$TARGET" in
	fastboot|fastboot-ready|recovery|any) ;;
	*) echo "usage: $0 [fastboot|recovery|any] [timeout_seconds]" >&2; exit 3 ;;
esac

start=$(date +%s)
last=""

classify() {
	local fb adb
	fb=$(fastboot devices 2>/dev/null | awk 'NF{print $1; exit}')
	# TWRP reports its adb state as "recovery", not "device"; accept both.
	adb=$(adb devices 2>/dev/null | awk 'NR>1 && ($2=="device" || $2=="recovery"){print $1":"$2; exit}')
	if [ -n "$fb" ]; then
		local prod
		prod=$(timeout 10 fastboot getvar product 2>&1 | sed -n 's/^product: *//p' | head -1)
		echo "fastboot:$prod:$fb"
	elif [ -n "$adb" ]; then
		echo "adb:$adb"
	else
		echo "none"
	fi
}

n=0
while :; do
	n=$((n + 1))
	state=$(classify)
	now=$(date +%s)
	elapsed=$((now - start))

	if [ "$state" != "$last" ]; then
		printf '[%s] %s (t=%ss)\n' "$(date +%H:%M:%S)" "$state" "$elapsed"
		last="$state"
	fi

	if [ "$TARGET" = "fastboot-ready" ] && [ $((n % 6)) -eq 0 ]; then
		printf '[%s] still waiting: %s (t=%ss)\n' "$(date +%H:%M:%S)" "$state" "$(( $(date +%s) - start ))"
	fi

	if [ "$TARGET" = "fastboot-ready" ]; then
		if [ "${state%%:*}" = "fastboot" ]; then
			prod=$(timeout 8 fastboot getvar product 2>&1 | sed -n 's/^product: *//p' | head -1)
			if [ -n "$prod" ]; then
				echo "=== READY: fastboot ($prod) ==="
				exit 0
			fi
			echo "    listed but getvar failed; device interface not usable yet"
		fi
	fi

	case "$TARGET" in
		fastboot) [ "${state%%:*}" = "fastboot" ] && { echo "=== READY: fastboot ==="; exit 0; } ;;
		recovery) [ "${state%%:*}" = "adb" ] && { echo "=== READY: adb ==="; exit 0; } ;;
		any)      [ "$state" != "none" ] && { echo "=== READY: $state ==="; exit 0; } ;;
	esac

	if [ "$elapsed" -ge "$LIMIT" ]; then
		echo "=== TIMEOUT after ${elapsed}s (last: $state) ==="
		exit 2
	fi
	sleep 3
done
