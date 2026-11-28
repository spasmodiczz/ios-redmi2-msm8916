# CHECKPOINT — 开工先读这一页

最后更新：2026-11-29 00:10（wt86047 / Redmi 2 / MSM8916 上移植 iOS 16.7.16 / 20H392）

> **最新交接在 `CHECKPOINT-2026-11-29.md`**（11-28 19:00 → 11-29 00:10 的完整记录：
> 卷一致性全部证据与三条已否证假设、LS 阻塞的外部同类项目对照、工具陷阱清单、待办优先级）。
> 本页保留架构与阶段划分，作为背景阅读。

---

## 1. 一句话现状

系统已能启动到「所有服务拉起、`launchd` 无失败」，**SpringBoard 主线程停在
`_LSCopyServerStore → _LSContextInitCommon` 向 `lsd` 发起的同步 XPC 上等回复**，
`lsd` 本身空闲且健康。屏幕停在 backboardd 画的启动 logo（面板 `lit 813 of 14400`）。

---

## 2. 已确认的硬件与启动事实

| 项 | 值 |
|---|---|
| 可见帧缓冲 | `0x831FA400`，720×320，stride 2160，24bpp，呈现为 1125×2436 的中心裁切 |
| CPU | 4×A53，无 PSCI；只有 cpu0 可跑（`cpus=1`） |
| 启动参数 | `ignition_level=1`（**不要改 2**）、`sweetfb_native=0`、`launchd_unsecure_cache=1`、`unentitled_ios_sim_launch=1` |
| 日志通道 | `system` 分区第 32769 扇区起 16 MiB 环，跨启动累计；`--rd-emmc` + `sweetlog=1` |
| 根卷 | HFSX，**无日志**；写入负载高时会自我损坏（见 §5） |

---

## 3. 2026-11-28 的关键进展

1. **共享区域问题已消失**：43 个 dyld 子缓存全部映射，`no shared region` 为 0。
2. **进程内 LS 上下文锁死锁已解除**：根因是 `containers/Data/Application` 属主为
   `root:root`（真机为 `mobile`），改为 `501:501` 后主线程不再停在 `___ulock_wait`。
   证据：boot 42 十二个采样批次中 t0 全部在 `_mach_msg2_trap`（运行循环空闲）。
3. **用户态已推进到「服务全拉起」**：`exec` 626 次、`xpcproxy` 305 次（正常，它是
   XPC 服务启动器）、`launchd` 无服务失败。
4. **输出日志的判据已修正**：`SWEET ULOCK` 里「只被等过一次」绝大多数是正常竞争，
   只有同时满足「等待方此后一直停在 `ulock_wait`」才是问题。

---

## 4. 当前唯一卡点

```
_mach_msg2_trap
 _dispatch_mach_send_and_wait_for_reply
  _xpc_connection_send_message_with_reply_sync
   __NSXPCCONNECTION_IS_WAITING_FOR_A_SYNCHRONOUS_REPLY__
    ___LAUNCH_SERVICES_WAS_ASKED_TO_PERFORM_BLOCKING_IO_ON_THE_MAIN_QUEUE__
     _LSCopyServerStore → _LSContextInitCommon + 512
```

`lsd` 侧 7 个线程全在正常驻留点（`kevent` / `__dlock_wait` / `mach_msg` / `workq_kernreturn`）。
两种可能**无法用采样区分**，只能靠 IPC 探针：

- **A 请求未送达**：发送侧排队问题，`lsd` 从未收到；
- **B 回复未唤醒**：`lsd` 已回复，等待者未被唤醒（单核下丢失唤醒）。

---

## 5. 已排除的路径（不要再试）

| 尝试 | 结论 |
|---|---|
| `ignition_level=2` | `ignition blob not available`，launchd 仍进 ondemand 且从不退出，`launchd` 以 `rv=0x1` 退出，`AppleCLCD` 完全不初始化（连 logo 都没有） |
| 只读根（`--rd-emmc-ro-log`） | `mount-phase-1` 失败 → `launchd: Panicking in 3 seconds`。启动流程要求 `/` 可写 |
| `reboot_kernel()` 自动重启 | 平台无 `haltRestart` → 30 秒后 `Halt/Restart Timed out` panic。已改为 `sweetsync=<秒>` 只做 `sync()` |
| `adb shell dd` 导盘 | pty 会把 `0x0A` 扩成 `0x0D 0x0A`，文件比分区大 54 MB，镜像不可用。必须 `adb exec-out` |
| 一次性取 16 MiB 环 | 经常中途 `no devices/emulators found` 造成短读，分析到旧数据并误判。改用分段脚本 |
| 长跑实验 | 写入负载高时 HFS+ 自我损坏（boot 40：28 分钟内 48 次 `hfs_mark_inconsistent`）。**单个实验控制在 5 分钟内** |

---

## 6. 标准实验流程（每轮约 20 分钟）

```bash
# 1) 出镜像（可写根 + 采样 + 到点刷盘）
SWEET_FB_NATIVE=0 PERSISTLOG=1 \
SWEET_CMDLINE_EXTRA='... smpsamp_at=20 smpsamp_step=20 smpsamp_count=12 sweetsync=300' \
  bash scripts/build-shim.sh kernel-out59/kernel.development.wt86047 --rd-emmc

# 2) 设备在 TWRP 时先切 fastboot
adb reboot bootloader && fastboot boot build/wt86047/shim/out/shim-boot.img

# 3) 挂自动管道（等 fastboot → 启 TWRP → 取环 → 分析）
bash ../tmp/pull-loop.sh 1 <标签>

# 4) 若取环短读，用分段脚本补
bash ../tmp/pull-ring-robust.sh
```

改根卷内容用 `tmp/prep-fixed4.sh` 为模板（挂 HFS+ → 改 → `fsck -n` → `img2simg.py` →
`--verify` → `fastboot flash userdata`，回写约 11 分钟）。

---

## 7. 工具清单

| 脚本 | 用途 |
|---|---|
| `tmp/pull-loop.sh` | 等 fastboot → 启 TWRP → 取环 → 自动分析（含 SpringBoard 线程时间线） |
| `tmp/pull-ring-robust.sh` | 分段 1 MiB + 每段重试取环，解决短读 |
| `tmp/prep-fixed4.sh` | 生成定制 userdata 镜像（脚手架 + 属主 + 迁移抑制） |
| `tmp/inspect-dump.sh` / `inspect-plists.sh` | 检查导出镜像中的 LS / MobileInstallation / 容器 |
| `ios-port/DOC-console-log.md` | 日志通道速查与全部陷阱 |

---

## 8. 下一步（已开工）

在内核加 IPC 定向探针：按进程名过滤 `SpringBoard` 与 `lsd`，记录消息方向与 `msgh_id`，
判定 §4 的 A / B。补丁编号从 `0270` 起。

必须遵守的既有规矩：补丁改动三步（check_patch → dryrun → 真套用后读改动区域）；
新增行必须写 `+`；本地补丁是 CRLF、源码是 LF，`git apply` 前先转 LF；CI 产物回推是
`if: always()`，判成功看 `编译错误: 0` 与 `构建完成标记: True`。
