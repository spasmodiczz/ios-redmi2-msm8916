# TOOLS.md — ios-port 的脚本工具清单

这些脚本是**可复用的固定动作**，不是一次性命令的堆积。任何重复三次以上的操作都应该
变成这里的脚本，而不是再次手打一长串 shell。

所有路径都用绝对路径调用；脚本自己会 `cd`，因此从任何工作目录调用都可以。

---

## 1. `tools/ci-wait.sh` — 等 CI 跑完

```bash
bash ios-port/tools/ci-wait.sh <run_id>
```

- 轮询 GitHub Actions 的某个 run，直到 `status == completed`，然后打印 `conclusion` 与 jobs 明细。
- 内置代理 `http://127.0.0.1:7897`（Windows 侧），**不需要**外部再导出。
- 前台跑通常 8–17 分钟；建议 `run_in_background: true`，等完成通知再读输出，不要轮询。
- 判成功只看 `conclusion`：`graphics_userspace` 常为 `skipped`，属正常。

**取 run_id**：推完代码等约 20 秒，然后

```bash
curl -s "https://api.github.com/repos/spasmodiczz/ios-redmi2-msm8916/actions/runs?per_page=1"
```

⚠️ 这里的失败分两类，必须分开看：

| 现象 | 含义 | 处理 |
|---|---|---|
| `FAILED STEP: Fail if any Santoni bring-up patch was skipped` | 补丁上下文对不上 | 看日志里的 `Skipping patch ...: error: patch failed: <file>:<line>`，重建锚点 |
| `FAILED STEP: Build failure` | 补丁套上了但代码编不过 | 看 `<file>:<line>: error:`，按行号改 |

---

## 2. `tools/flash-logged.sh` — 所有写入动作的统一包装

```bash
bash ios-port/tools/flash-logged.sh <标签> <fastboot|adb 命令...>

bash ios-port/tools/flash-logged.sh boot-smp fastboot boot "D:/01_手机与刷机/红米2/ios-port/boot/shim/shim-boot-smp.img"
bash ios-port/tools/flash-logged.sh reboot-bootloader adb reboot bootloader
```

- 每次调用都把命令与输出追加到 `log-output/flash/`，便于事后对时间线（哪个包、几点、结果如何）。
- **规则：任何会写入设备的命令都走它**，不要裸跑 `fastboot flash/boot`。

---

## 3. `tools/pull-win.sh` + `tools/sweet-log.py` — 取环并解析

```bash
bash ios-port/tools/pull-win.sh log-output/console/2026-12-05-ring.txt
python3 ios-port/tools/sweet-log.py log-output/console/2026-12-05-ring.txt.bin --list
python3 ios-port/tools/sweet-log.py log-output/console/2026-12-05-ring.txt.bin log-output/console/boot46.txt --boot 46
```

- 前提：设备停在 **TWRP**（`adb devices` 显示 `recovery`）。
- 内核把控制台写进 `system` 分区开头 32769 扇区（1 头 + 16 MiB 环，跨启动累计，
  补丁 `0253`）；脚本读头部、按头部声明的长度读，所以 v1 的 4 MiB 与 v2 的 16 MiB 都兼容。
- 典型流程：`fastboot boot twrp.img` → 等 `adb` 出现 → `pull-win.sh` → `sweet-log.py`。

**关键陷阱（都踩过）**

1. **启动 5 秒内 panic 的日志根本取不到**：环在 RAM，冲刷线程按秒提交，还没来得及写 flash
   就死了。这类诊断信息必须写进 `sweet_secondary_trace`（panic 屏幕可见）或直接拼进 panic 字符串。
2. **环会被覆盖**：16 MiB 环在持续刷屏的启动里几分钟就绕一圈，早段丢失。看到
   `carried 12xxx B` + `wrapped: older bytes overwritten` 就要意识到开头已丢。
3. **噪声会毁灭证据**：触控驱动的 `bad data` 刷屏曾把早期启动日志挤掉，先治刷屏再取日志。

---

## 4. `tools/inject-qcdt.py` — 把改造 DTB 换进 boot.img 尾部

```bash
python3 ios-port/tools/inject-qcdt.py \
    ios-port/build/wt86047/shim/out/shim-boot.img \
    tmp/qcdt-mod.bin D:/01_手机与刷机/红米2/ios-port/boot/shim/shim-boot-spin.img
```

- 用于「让 lk2nd 执行 spin-table」这类改动：删 `/soc/qcom,ion`、补 `/reserved-memory/spin-table`。
- QCDT v2：24 条表项共用同一份 DTB（偏移 2048、长度 172032），**表头不动，只换尾部等长区域**。
- 脚本会校验魔数、长度、可选 sha256；任何不匹配都直接报错而不是写出一个错位的镜像。

---

## 5. `scripts/build-shim.sh` — 出包（核心，但参数多）

```bash
MSYS_NO_PATHCONV=1 wsl -d Ubuntu-26.04 -- bash -lc "cd /mnt/d/01_手机与刷机/红米2/ios-port && \
  SWEET_CPUS=4 SWEET_CPUS_ARG=4 SWEET_WTSEC=1 \
  QCDT_SRC=/mnt/d/01_手机与刷机/红米2/boot.img \
  SWEET_FB_NATIVE=1 SWEET_FB_PANEL='720x1280@0' PERSISTLOG=1 \
  SWEET_CMDLINE_EXTRA='sweetemu=3 sweetsync=300 lk2nd.spin-table=force' \
  /usr/bin/bash ./scripts/build-shim.sh <内核绝对路径> --rd-emmc"
```

常用开关：

| 变量 / 参数 | 作用 |
|---|---|
| `SWEET_CPUS=N` | `mkadt.py` 声明 N 个 CPU 节点（默认 1；>1 需要副核真能起来） |
| `SWEET_CPUS_ARG=N` | 内核命令行 `cpus=N` |
| `SWEET_WTSEC=1` | 命令行加 `wtsec=1`，走 lk2nd spin-table 释放路径 |
| `QCDT_SRC=.../boot.img` | 从原厂 boot.img 取 QCDT |
| `SWEET_FB_NATIVE=1` + `SWEET_FB_PANEL` | 让显示几何 1:1，避免内容错位到看不见 |
| `--rd-emmc` / `--rd-emmc-ro-log` | 根读写 / 根只读（只写日志环，不脏卷） |

**必须记住的三条**

1. **编辑过 `build-shim.sh` 后必须是 LF**，否则 `set -euo pipefail` 报
   `pipefail: invalid option name`（其实是 `\r` 混进了选项名）。
2. 用 `/usr/bin/bash` 显式指定解释器，别依赖 `bash` 的 PATH 解析（曾解析到 dash）。
3. `wsl ... bash -c '...'` 里带引号的逻辑会被宿主提前展开；复杂逻辑写成 `.sh` 再执行。

---

## 6. `ios-santoni/tools/mkadt.py` — 生成 ADT

```bash
SWEET_CPUS=4 python3 ios-port/ios-santoni/tools/mkadt.py <输出路径>
```

- 生成的 ADT 由 shim 在启动时交给内核（`loader.c`: `deviceTreeP = adt_pa`）。
- `/cpus` 子节点的**节点名**决定 IOKit 匹配：`SweetCPU` 的 `IONameMatch = 'qcom,kryo470'`
  比的是节点名，不是 `compatible`，所以节点名必须叫 `qcom,kryo470`。
- 每个 CPU 节点同时要有 `logical-cpu-id` 与 `reg`，否则 `SweetCPU::start()` 静默返回 false。
- 校验属性是否真的写进去：直接 `bytes.count(b"kryo470")`（ADT 是 Apple 私有格式，不能用 FDT 解析器）。

---

## 7. 补丁工作流（与 `AGENTS.md` 第 6 节配套）

```bash
python3 ios-port/build/wt86047/tools/check_patch.py <patch>
bash ios-port/scripts/dryrun-patch.sh <补丁绝对路径> [前置补丁...]
```

- **补丁文件必须是 LF**；本地默认 CRLF，`git apply` 会全失败且报「假失败」。
- **hunk 计数必须与内容一致**：手改 `+` 行后一定要重算 `@@ -a,b +c,d @@`，否则
  `corrupt patch at ...:<line>`。
- **锚点只取目标补丁亲手写入、且后续补丁没有插过东西的行**。今天四次失败全部源于此。
- 改动 `panic(...)` 这类多行调用时必须**整段替换**，只改首行会漏掉续行，导致
  `unterminated function-like macro invocation`。

---

## 8. 推送与制品

```bash
cd ios-port/ios-santoni
HTTPS_PROXY=http://127.0.0.1:7897 git push mine HEAD:main
```

- 远程有 `mine`（SSH）与 `origin`（上游，勿推）。走 HTTPS 时用 `mine` 别名更稳。
- 工具层偶尔会拦 `git push`，遇到连续拦截时改用 `git push mine HEAD:main` 重试。
- 拉 CI 产物：`git clone --depth 1 -b artifacts ...`；网络抖动时重试 2–3 次，**不要挂后台轮询**。
- 判产物新鲜度：比对 `sha256sum` 与 `build.log.gz` 里的 `Applying patch: ...<编号>`。
  仅看文件大小会误判（多个构建产物大小恰好相同）。

---

## 9. 设备状态的固定判据

| 现象 | 含义 |
|---|---|
| `fastboot getvar product` = `WT86047` | **stock LK**（`adb reboot bootloader` 到这里） |
| `fastboot getvar product` = `lk2nd-msm8916` | **lk2nd**（必须走正常启动才会被 aboot chainload） |
| `fastboot devices` 与 `adb devices` 都为空 | 内核在跑（我们的 XNU 已接管） |

⚠️ `fastboot flash lk2nd` 实际写的是 `boot` 分区**前 512 KiB**；回滚必须进 **stock** bootloader
执行 `fastboot flash boot 官方boot.img`。在 lk2nd 的 fastboot 里刷 boot 会写到 +512K，恢复不了。

---

## 10. 收尾检查清单

1. `git status` 干净、`CHECKPOINT.md` 已更新并提交；
2. 本轮产生的 `log-output/console/` 证据文件已保留（不要删，它是后续对时间线的唯一依据）；
3. 设备状态明确（在 lk2nd / TWRP / 关机）；
4. 根卷若被硬断电多次，跑一次 `fsck.hfsplus -f -n`（只读检查）；
   确需修复才用 `-f -y`，它会截断/删除 extent 重叠的文件。

---

## 11. `tools/archive-old.sh` — 按策略归档产物与日志

```bash
bash ios-port/tools/archive-old.sh            # dry-run，只打印将要移动的项
bash ios-port/tools/archive-old.sh --apply    # 真正移动
```

- 只移动，不删除；目标同名已存在时跳过并报冲突，绝不覆盖。
- `ci-output/` 顶层保留最新 3 个编号（`--keep N` 可改），其余进 `_archive/<YYYY-MM>/`。
- `log-output/` 默认**不动**（日志是证据，体积只有约 100 MB）；确需归档时给 `--console-days N`
  或 `--flash-days N`，并先确认没有文档按文件名引用它们。
- `boot/` 不在范围内：哪个 shim 实验还有效，需要人工判断后再移进 `boot/shim/_archive/`。

---

## 12. `tools/wait-device.sh` — 轮询设备进入指定模式

```bash
bash ios-port/tools/wait-device.sh fastboot 600    # 等 fastboot（含 lk2nd / stock）
bash ios-port/tools/wait-device.sh recovery 240    # 等 TWRP 的 adb
bash ios-port/tools/wait-device.sh any 120         # 任一可见状态
```

- 纯只读：只用 `fastboot devices` / `fastboot getvar product` / `adb devices`。
- 每 3 秒采样一次，**只在状态变化时输出**（`fastboot:lk2nd-msm8916:70c085ae…` / `adb:…` / `none`），
  适合 `run_in_background: true` 挂后台等人工上电、进 recovery。
- 退出码：`0` 到达目标模式，`2` 超时，`3` 参数错误。超时不会触发任何写操作。
- 用途：替代“手打一串 `fastboot devices` 反复猜设备处于什么状态”，也是判断
  “内核在跑（两头都空）／在 fastboot／在 TWRP”的统一入口。

---

## 13. `tools/fetch-kernel.sh` — 从 artifacts 分支取内核并装编号

```bash
bash ios-port/tools/fetch-kernel.sh 101              # 装成 ci-output/kernel-out101
bash ios-port/tools/fetch-kernel.sh 101 --no-proxy   # 直连（本机 API 可直连时）
```

- 浅克隆 `artifacts` 分支（默认走 `127.0.0.1:7897` 代理），校验内核存在、`XNU Build Done`、
  并**列出被跳过的本项目补丁**（`NNNN-*.patch`）；有跳过则打印 `VERDICT: FAIL`。
- 只写 `ci-output/kernel-out<N>/`；目录已存在时直接报错退出，不覆盖。
- 判产物新鲜度看 `artifacts HEAD` 里的 run id：`ci <sha> run <run_id>`，与目标 run 对不上就是旧的
  （踩过：CI 没跑完时分支头仍是上一次的产物，容易误用）。
