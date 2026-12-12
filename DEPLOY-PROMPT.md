# 部署提示词：Redmi 2（wt86047）上的 iOS 16 / XNU 移植

> 把下面「提示词正文」整段交给另一个 AI Agent（或人）执行即可。
> 所有命令、偏移、判据都来自实测，不是推测；不确定的地方已标注「需现场确认」。

---

## 提示词正文

你要在一台 **小米红米 2（代号 wt86047，高通 MSM8916，4×Cortex-A53）** 上部署一套已完成的 iOS 16.7.16 / XNU 8796 移植。设备必须已解锁 bootloader、能用 fastboot 与 TWRP。整个过程只写 `boot`、`system`、`userdata` 三个分区，**不要动 `aboot`、`sbl1`、`modem`、`persist`、`tz`、`hyp` 等底层分区**。

### 一、你会拿到的文件

| 文件 | 大小（参考） | 用途 |
|---|---|---|
| `1Resize-System-Redmi2-v1.04-100MB-signed.zip` | 3.5 MB | 把 `system` 分区调整为 **100 MiB**（内核日志环要用其开头 16 MiB） |
| `Redmi2_64_HFS_treble.img` | 19.6 MB | TWRP（含 HFS+ 工具），用于分区调整、`fsck`、取日志 |
| `lk2nd-msm8916.img` | 418 KB | 二级引导器，**负责释放四核**（本设备无 PSCI，缺它只有单核） |
| `shim-boot-fuse.img` | 16.5 MB | 我们要部署的内核镜像（含融合直写显示路径） |
| iOS 根文件系统 | 约 14.78 GB（`14,784,921,600 B`） | 稍后单独提供，写入 `userdata` |

若根文件系统给的是压缩包，先解压得到 `iOSRoot.img` 再按下面步骤写入；**镜像大小必须与上面一致**，不一致就停下来问提供方，不要硬刷。

### 二、部署顺序（严格按序，不要跳步）

**步骤 0：确认设备型号**
```bash
fastboot devices              # 应出现设备序列号
fastboot getvar product       # 必须是 WT86047
```
不是 `WT86047` 就停止，说明拿错了机器或拿错了固件。

**步骤 1：刷入 TWRP（含 HFS 工具）**
```bash
fastboot flash recovery Redmi2_64_HFS_treble.img
fastboot reboot-bootloader
```
然后**音量上 + 电源**进入 recovery，确认 `adb devices` 显示 `recovery` 状态。

**步骤 2：扩容 `system` 到 100 MiB**
在 TWRP 里安装 `1Resize-System-Redmi2-v1.04-100MB-signed.zip`（TWRP 主界面 Install → 选该 zip → 滑动确认）。
完成后验证：
```bash
adb shell "cat /sys/class/block/mmcblk0p23/size"   # 应为 204800（512 字节扇区 ⇒ 100 MiB）
```
> 分区号可能不是 23，用 `adb shell 'ls /sys/class/block/ | grep mmcblk0p'` 结合 `PARTNAME=system` 确认。
> **不要格式化 `system`**：内核把日志环写在它开头 32769 个扇区（1 头 + 16 MiB 环），格式化不影响部署但会丢掉历史日志。

**步骤 3：把根文件系统写入 `userdata`**
```bash
fastboot flash -S 256M userdata iOSRoot.img
```
- 这是**稀疏刷写**，耗时可能 10–30 分钟，**中途不能断线**；
- 不要加 `erase`、不要写 `userdata` 以外的分区；
- 完成后 `fastboot reboot-bootloader` 回到 bootloader。

**步骤 4：把 lk2nd 刷入 `boot`（必须在 aboot 的 fastboot 里做）**
```bash
fastboot getvar product                 # 此时应为 WT86047（aboot）
fastboot flash boot lk2nd-msm8916.img
fastboot reboot
```
重启后设备进入 **lk2nd**，此时：
```bash
fastboot getvar product                 # 必须变成 lk2nd-msm8916
```

**步骤 5：在 lk2nd 内写入内核（关键：让 lk2nd 与内核共存）**
```bash
fastboot flash boot shim-boot-fuse.img
fastboot reboot
```
> **这一步必须在 product 为 `lk2nd-msm8916` 时执行。**
> lk2nd 会把镜像写到 `boot + 512 KiB`，lk2nd 本体保留在分区开头，于是两者共存。
> 若在 `WT86047`（aboot）里执行同一命令，镜像会写到 `boot` 起点、**覆盖 lk2nd**，
> 结果就是「能开机但只有单核、极卡」——今天已经踩过这个坑。

**步骤 6：首次启动**
等待苹果 logo 出现（约 30–60 秒），随后进入 SpringBoard。

### 三、怎么判断部署成功

| 判据 | 期望 |
|---|---|
| 开机链 | `aboot → lk2nd（一闪而过）→ 苹果 logo → 桌面`，**不需要每次 `fastboot boot`** |
| 四核 | 进 TWRP 取日志后应出现 `SWEET CPU: 4/4 registered, sgi_mask=0xf, max_cpu_id=3` |
| 帧开销 | 日志出现 `SWEET FB cost: fused_us`，数值应在 **5.4–9.4 ms** 量级 |
| 显示路径 | `SWEET FB measure:` 行中多数为 `fused`（全屏场景），少数为 `copy` |

取日志方法（进 TWRP 后）：
```bash
adb exec-out "dd if=/dev/block/bootdevice/by-name/system bs=512 count=32769" > ring.bin
```
再用配套脚本 `sweet-log.py ring.bin out.txt --boot <N>` 解析；日志跨启动累积。

### 四、已知问题（不是部署失误，不要试图「修」）

1. **桌面壁纸全黑**：`PosterBoard` 启动即 `SIGABRT`（`CRASH PosterBoard sig 6`）并循环重拉；同一次启动里 `assetsd`、`pipelined` 崩在同一 `pc`，属媒体解码路径欠账。**与显示驱动无关，不要改帧缓冲。**
2. **关机前未落盘的写会丢**：这颗 eMMC 的写缓存无法用 `CACHE_CTRL`/`CMD6 FLUSH_CACHE` 清掉，可靠写（`CMD23`）会让启动拖到分钟级。因此卷头的「脏」标志会跨次启动保留。**不要重加这些实验**。
3. **SpringBoard 偶尔重启两次**：无 panic、无 `SIGSEGV`，原因未定位。

### 五、失败回退

| 现象 | 处理 |
|---|---|
| 卡在 lk2nd、不进内核 | `fastboot flash boot shim-boot-fuse.img`（**lk2nd 的 fastboot 里**）重刷；仍不行则回退到上一个可用镜像 |
| 能开机但极卡 | 说明 lk2nd 被覆盖：在 **aboot**（`WT86047`）里 `fastboot flash boot lk2nd-msm8916.img` 重新刷入，再回到步骤 5 |
| 完全黑屏 / 不进 fastboot | 音量下 + 电源进 bootloader；仍不行用 MiFlash/EDL 线刷官方包救砖 |
| 根文件系统写坏 | 重新执行步骤 3（`userdata` 可重写，不影响其它分区） |

### 六、执行纪律

- 每一步执行后先看输出是否 `OKAY`，再进行下一步；
- **不要**执行 `fastboot erase`、`fastboot format`、`fastboot oem unlock`（已解锁，重跑有风险）；
- 不确定时停下来报告当前 `fastboot getvar product` 的输出与屏幕状态，不要凭猜继续。

---

## 给提供方（你）的备注

- 设备的四核、30 Hz 显示、日志环、`fused` 显示路径都是**已验证项**；壁纸与关机落盘是**已知缺陷**，交付时应一并告知使用者，避免被当成部署失败。
- 若之后提供 rootfs，建议附上 sha256 与字节数，便于执行方校验后再刷写 `userdata`。
