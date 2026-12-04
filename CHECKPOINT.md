# CHECKPOINT — 开工先读这一页

最后更新：2026-11-29 00:10

> 本文件是**唯一的当前状态页**。稳定用法见 `PROJECT-GUIDE.md`，行为规则见 `AGENTS.md`。
> 证据与时间线见 `docs/topics/`，上一轮完整交接原文见 `docs/handoffs/2026-11-29.md`。
> **不要新建 `CHECKPOINT-<日期>.md`**；新快照追加到 `docs/handoffs/` 并先征得同意。

---

## 1. 一句话现状

系统能启动、画苹果 logo、以 HFSX 可写根运行、`launchd` 拉起全部服务；
**SpringBoard 主线程停在 `_LSCopyServerStore → _LSContextInitCommon` 等 `lsd` 的同步 XPC 回复**。
与此同时根卷在运行期被标记不一致（`hfs_mark_inconsistent`），这是当前两条主攻线。

当晚净结果：否证了 3 条卷损坏假设，把问题收敛到「高频 extent/位图更新丢一次」；
LS 阻塞找到 4 份同谱系外部项目记录，其中一份 11 分钟才出锁屏、一份给出具体 NOP 修复点。

---

## 2. 仓库与路径

| 项 | 值 |
|---|---|
| 工作目录 | `D:/01_手机与刷机/红米2` |
| 文档仓库 | `ios-port/`（本地 git，分支 `port-workspace`，HEAD `4c6149f`，领先 origin 15 个提交） |
| 补丁仓库 | `ios-port/ios-santoni/`（GitHub `spasmodiczz/ios-redmi2-msm8916`） |
| 补丁目录 | `ios-port/ios-santoni/xnu/patches/`，编号即顺序，当前最大 `0276` |
| 补丁基线 | `D:/01_手机与刷机/红米2/xnu135/src`（xnu-8796.141.3，与 CI 一致） |
| HFS 源码 | `D:/01_手机与刷机/红米2/hfs-src/hfs`（`31d5ec2` / hfs-627.100.6） |
| 旧基线 | `ios-port/upstream/xnu-xnu-8796.101.5/`，**不可用于生成新补丁** |
| 镜像 | `E:/ios-rootfs/fixed3-1128-1551.simg`（干净卷）、`userdata-dump-1128c.img`（整盘 dump） |
| 外部参考 | `ios-port/ref/NOTES-sweet.md`，只读，不作为本项目事实源 |

---

## 3. 已确认的硬件与启动事实

| 项 | 值 |
|---|---|
| 可见帧缓冲 | `0x831FA400`，720×320，stride 2160，24bpp，1125×2436 的中央裁切 |
| CPU | 4×A53，无 PSCI，只有 cpu0；`cpus=1` |
| 加密扩展 | 硬件无 AES/SHA/PMULL；`0255` 在 UNDEF 路径模拟 |
| 启动参数 | `ignition_level=1`（**不要改 2**）、`sweetfb_native=0`、`launchd_unsecure_cache=1`、`unentitled_ios_sim_launch=1` |
| 日志通道 | `system` 分区 32769 扇区起 16 MiB 环，跨启动累计 |
| 根卷 | HFSX、无日志、块大小 4096、3,609,600 块；写入负载高时自我损坏 |
| 软重启 | 无：`haltRestart` 返回 ENOTSUP；任何“重启”等于断电 |
| 断电流程 | 长按电源 10–15 秒 → 音量下 + 电源进 fastboot |
| 判断内核启动 | 看苹果 logo；`fastboot devices` 为空也可能是黑屏断电 |

日志通道是唯一可靠观测手段：`--rd-emmc-ro-log` 出包 → 启动 → 断电 → TWRP →
`tools/sweet-log-pull.sh` → `sweet-log.py --list/--boot N`。不得改动环尺寸/布局。

---

## 4. 当前卡点

**LS 阻塞**（调用栈）：

```
_mach_msg2_trap
 _dispatch_mach_send_and_wait_for_reply
  _xpc_connection_send_message_with_reply_sync
   __NSXPCCONNECTION_IS_WAITING_FOR_A_SYNCHRONOUS_REPLY__
    ___LAUNCH_SERVICES_WAS_ASKED_TO_PERFORM_BLOCKING_IO_ON_THE_MAIN_QUEUE__
     _LSCopyServerStore → _LSContextInitCommon + 512
```

`lsd` 侧 7 个线程全在正常驻留点（`kevent` / `__dlock_wait` / `mach_msg` / `workq_kernreturn`）。
采样无法区分两种可能，需 IPC 探针：A 请求未送达；B 回复未唤醒（单核丢唤醒）。

**卷一致性**：运行期 `hfs_mark_inconsistent`，`fsck -n` 报重叠 extent、块数不符、目录项计数错误。
位图与卷头自洽但少标 1,313 块 ⇒ 不是写回丢失，而是分配后没留下归属记录。

---

## 5. 已否证的路径（不要再试）

| 尝试 | 结论 |
|---|---|
| `ignition_level=2` | `ignition blob not available`，AppleCLCD 完全不初始化 |
| 只读根 `--rd-emmc-ro-log` | `mount-phase-1` 失败，launchd 3 秒后 panic；启动要求 `/` 可写 |
| `reboot_kernel()` | 平台无 haltRestart，30 秒后 `Halt/Restart Timed out` |
| `adb shell dd` 导盘 | pty 把 `0x0A` 扩成 `0x0D 0x0A`，镜像损坏；必须 `adb exec-out` |
| 一次性取 16 MiB 环 | 常短读导致误判；用 `pull-ring-robust.sh` 分段取 |
| `0273` 512→4096 块大小 | 无效（1.8 → 3.2 次/分），已删 |
| `0274` close 时兑现借款 | 有害（279 次），已删 |
| `0276` 关闭延迟分配 | 有害（2114 次），已删，普查显示 0 借款 |
| `0277` 设备层写读自测 | 改小日志环导致日志失效，已删 |
| 方案 A（不上报 AES 能力位） | 对代码路径无影响，SIGILL 仍在；不要重复 |

---

## 6. 标准实验流程

```bash
# 出包（可写根 + 采样 + 300 秒 sync；需要自测时再加 sweetio=1）
MSYS_NO_PATHCONV=1 wsl -d Ubuntu-26.04 -- bash -lc "cd '/mnt/d/01_手机与刷机/红米2/ios-port' && \
  SWEET_FB_NATIVE=0 PERSISTLOG=1 \
  SWEET_CMDLINE_EXTRA='sweetemu=3 sweetfbview=6 sweetfbsurf=1 \
    sweetsample=SpringBoard,backboardd,lsd,containermanage,runningboardd \
    smpsamp_at=20 smpsamp_step=20 smpsamp_count=12 sweetsync=300' \
  bash scripts/build-shim.sh '<kernel 路径>' --rd-emmc"

# 设备：TWRP → adb reboot bootloader → fastboot boot shim-boot.img
# 取环：bash ../tmp/pull-loop.sh <轮次> <标签>；短读用 ../tmp/pull-ring-robust.sh
```

改根卷用 `tmp/prep-fixed4.sh` 为模板：挂 HFS+ → 改 → `fsck -n` → `img2simg.py` → `--verify`
→ `fastboot flash userdata`（回写约 11 分钟）。**单个实验控制在 5 分钟内**；`sweetsync=300`
只是到点执行一次 `sync(2)`，不是“刷完即安全”。

---

## 7. 工具与关键判据

| 工具 / 判据 | 用途 |
|---|---|
| `tmp/pull-loop.sh` | 等 fastboot → 启 TWRP → 分段取环 → 自动分析 |
| `tmp/pull-ring-robust.sh` | 分段 1 MiB + 每段重试，解决短读 |
| `tmp/prep-fixed4.sh` | 生成定制 userdata（脚手架 + 属主 + 迁移抑制） |
| `0262` / `0264` / `0270-0272` | 线程采样 / 锁归属 / IPC 回复跟踪 |
| `llvm-mc -mattr=+crypto` | 判指令合法性，不带该参数会误判 AES 指令 |
| CI 成功判据 | conclusion 成功 + `编译错误: 0` + `构建完成标记: True` |
| 产物为空 + 编译错误 0 | 可能是打包/发布失败；先看 job steps 再读日志 |

---

## 8. 待办（按优先级）

1. **验证回退**：启动 `576930e` 构建（已回退 `0277`，环恢复 16 MiB），确认环内出现 boot 49、日志恢复。
2. **延长运行窗口**：把实验从 5 分钟延长到 **12–15 分钟**，观察 LS 是否自行放行（OneiOS 记录 11 分钟）。这是成本最低、信息量最高的一步。
3. **符号化 lsd 等待线程**：确认是否停在 `dispatch_group_wait` / `_dispatch_semaphore_wait_slow`。
4. **检查 csstore 真实路径**：`private/var/mobile/Containers/Data/InternalDaemon/*/Library/Caches/*com.apple.LaunchServices-*.csstore`（深度 8），确认是否已种子化。
5. **卷一致性下一步**：(a) HFS 层“写文件→读回→比对”；或 (b) 对 `buf_bwrite` 加同块覆盖时序记录。两者都不得触碰日志区。
6. **长期**：非日志卷断电不可靠是设计事实；长期需 journaling，或接受每轮干净重刷（用户已反对作为常规手段）。
7. **用户指定**：全屏显示（720×1280）排在上述之后，参考 lk2nd / panel DSI 初始化，不要遗忘。

---

## 9. 证据索引

| 主题 | 文档 |
|---|---|
| AES/SHA 模拟与早期启动 | `docs/topics/crypto-emulation.md` |
| 显示路径与全屏待办 | `docs/topics/display-path.md` |
| 卷一致性完整证据 | `docs/topics/hfs-volume-integrity.md` |
| SpringBoard / lsd / LS 锁 | `docs/topics/launchservices-block.md` |
| 当晚完整交接原文 | `docs/handoffs/2026-11-29.md` |
| 稳定命令与硬件事实 | `PROJECT-GUIDE.md` |

历史文档中的章节号（如 §11、§14）以当时版本为准；现行手册已重排，按主题索引进入 `docs/topics/`。
