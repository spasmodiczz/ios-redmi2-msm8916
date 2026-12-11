#!/bin/bash
# 等待某次 CI 结束——**不走 GitHub API**（风控/限流会把轮询打成空响应，旧版因此空转不退出）。
#
# 判据：CI 成功后会向 `artifacts` 分支推一个提交，提交信息形如
#     ci 5b46a22be970db4dc92f79b655d58fa8a46534ca run 48871374994 WT86047/DEVELOPMENT
# 只用 git 协议轮询该分支头，出现目标 sha 或 run id 即视为完成。
#
#   bash tools/ci-wait.sh <sha|run_id> [max_minutes]
#
# 退出码：0 = 已发布（成功）；2 = 超时未发布（仍在跑，或已失败——失败不会推 artifacts）
#
# 注意：失败不推送 artifacts，所以超时只代表“没拿到产物”，不代表还在跑。
# 需要看失败原因时，再单独用带 token 的方式取 job 日志（偶发调用，不做轮询）。
set -u
TARGET="${1:?usage: ci-wait.sh <sha|run_id> [max_minutes]}"
MAX_MIN="${2:-45}"
REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)/ios-santoni"
REMOTE="${CI_WAIT_REMOTE:-mine}"

cd "$REPO_DIR" || exit 1

deadline=$(( $(date +%s) + MAX_MIN * 60 ))
last_head=""
spins=0

while [ "$(date +%s)" -lt "$deadline" ]; do
	head=$(timeout 40 git ls-remote "$REMOTE" refs/heads/artifacts 2>/dev/null | awk '{print $1}')
	if [ -z "$head" ]; then
		spins=$((spins + 1))
		echo "[$(date +%H:%M:%S)] ls-remote failed ($spins)"
		sleep 20
		continue
	fi

	if [ "$head" != "$last_head" ]; then
		last_head="$head"
		if timeout 90 git fetch -q --depth 1 "$REMOTE" artifacts 2>/dev/null; then
			msg=$(git log -1 --format='%s' FETCH_HEAD 2>/dev/null)
			echo "[$(date +%H:%M:%S)] artifacts: $msg"
			case "$msg" in
				*"$TARGET"*) echo "=== DONE (published) ==="; exit 0;;
			esac
		else
			echo "[$(date +%H:%M:%S)] fetch failed"
		fi
	fi
	sleep 45
done

echo "=== TIMEOUT after ${MAX_MIN} min: nothing published for $TARGET ==="
echo "    仍在跑，或者已经失败（失败不会推送 artifacts）。需要原因时再取 job 日志。"
exit 2
