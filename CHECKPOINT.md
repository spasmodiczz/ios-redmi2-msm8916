# CHECKPOINT — 开工先读这一页

最后更新：2026-12-12 21:50

---

## 0.0000 2026-12-05 15:20 多核路线：lk2nd 实测（`[实测]`）

`fastboot boot lk2nd-msm8916.img`（不改分区）**可以起来**：`fastboot getvar` 返回
`product: lk2nd-msm8916`、`unlocked:yes`、`secure:no`，并且设备上有一个 **`lk2nd` 分区**
（`partition-type:lk2nd:raw`、`0x80000` = 512 KB），说明可以永久安装而不动 `aboot`。

lk2nd 的 SMP 机制（从其字符串读出，`[实测]`）：它不是提供 PSCI，而是提供 **spin table**：
`PSCI v%d.%d detected, skipping SMP spin table` / `lk2nd.spin-table=force` /
`Using reserved memory %s (%#08x size %#x) for SMP spin table` / `cpu-release-addr` /
`Failed to disable /psci node`。即：挑一块 reserved-memory → 给 `/cpus` 各节点写 `cpu-release-addr`
→ 改 `enable-method` → 禁 `/psci` → 自己把副核停在自旋点。

**当前阻塞**：`fastboot boot shim-boot-touch.img`（在 lk2nd 里）报
`Booting FAILED (remote: 'dtb not found')`。lk2nd 需要它**自己**的设备树：它会读 DTB 里的
`lk2nd,dtb-files`（`%s/qcom/%s.dtb`、`%s/qcom-%s.dtb`）并去某个分区加载，临时 `fastboot boot`
时这个环境不存在 ⇒ 必须先正式安装 lk2nd（`lk2nd` 分区）+ 提供对应 dtb 文件。

**下一步（按序）**：
1. 查清 lk2nd-msm8916 的安装方式：安装到 `lk2nd` 分区后由 stock aboot chainload 的机制、
   `lk2nd,dtb-files` 期望的路径（通常在 `boot` 分区文件系统或 `/dtb`），确认可回滚（官方 `boot.img` 在手）。
2. 让 lk2nd 引导我们的镜像成功（可用 `boot` 分区或 lk2nd 菜单）。
3. XNU 补 spin-table：DTB 读 `cpu-release-addr`、`start.s` 副核入口（`SCTLR_EL1=0x30D00800`、
   `cpu_phys_id = MPIDR.Aff0`）、`arm_init` 写 release 字 + `sev`；DTB 由 `mkadt.py` 生成，`/cpus` 可控。

---

## 0.000 2026-12-05 15:08 触控修好（`[实测]`，boot 40，用户确认「触控好了」）

**根因：驱动用错了引脚和供电轨。** DTB（官方 `boot.img` 解出的 `focaltech@38` 节点）写明：
`compatible = "focaltech,5x06"`、`focaltech,name = "ft6436"`、`family-id 0x36`，
`reset = &tlmm 12`、`irq = &tlmm 13`，I²C 是 **BLSP I²C-5（`0x78b9000`）用 θTLMM 18/19、pin-func 2**，
`vdd = 8916_l17`（2.85 V）、`vcc_i2c = 8916_l6`（1.8 V）。

驱动原来跑的是 `SDA 10 / SCL 11 / RST 64 / INT 65` + `L10 / L5` —— 复位脚完全不对，
芯片一直被按在复位里，所以日志恒为 `probe I2C NACK ... reg=0xbb`。

**修法（`0311-wt86047-touch-real-pins.patch`，CI `47490983676` success）**：只改 4 个宏 + 2 处 LDO 号：
`PIN_SDA 18 / PIN_SCL 19 / PIN_TOUCH_RST 12 / PIN_TOUCH_INT 13`，
`wt86047_rpm_ldo(17, 2850000)` + `wt86047_rpm_ldo(6, 1800000)`。
bit-bang 写入的 cfg 低两位为 0（FUNC=GPIO），所以把 I²C-5 的两个脚改成 GPIO 模式即可，不需 QUP 驱动。

**出包（当前唯一正确组合）**：
```
SWEET_FB_NATIVE=1 SWEET_FB_PANEL='720x1280@0' PERSISTLOG=1 \
SWEET_CMDLINE_EXTRA='sweetemu=3 sweetfbsurf=1 sweetsync=300 sweetsync_every=60' \
bash scripts/build-shim.sh <kernel 绝对路径> --rd-emmc
```
产物基线：`/d/01_手机与刷机/红米2/ios-port/boot/shim/shim-boot-touch.img`（kernel `kernel-out88`）。

**DTB 提取方法**（本轮新增，可复用于任何引脚/芯片核对）：从 `boot.img` 里按 `d00dfeed`
扫出 DTB（本次 `offset 0x98d000`、171448 B），`dtc -I dtb -O dts` 反编译后查节点；
`phandle` 反查 `qcom,pins` 即可得真实 TLMM 编号。

---

## 0.00 里程碑：2026-12-05 14:28 锁屏出现（`[实测]`，用户拍照，boot 38）

**画面：完整锁屏** —— 状态栏（`iOS·4:03` 时间条）、日期 `Wednesday, December 31`、
大号 `4:03` 时钟、电池图标、底部 Home 横条，全部正常渲染。720×1280 铺满。

**决定性改动只有一条：几何 1:1（`sweetfb_native=1` + ADT 原生画布）。**
出包方式：
```
SWEET_FB_NATIVE=1 SWEET_FB_PANEL='720x1280@0' PERSISTLOG=1 \
SWEET_CMDLINE_EXTRA='sweetemu=3 sweetfbsurf=1 ...' \
bash scripts/build-shim.sh <kernel 绝对路径> --rd-emmc      # 产物 /d/01_手机与刷机/红米2/ios-port/boot/shim/shim-boot-native.img
```
- `sweetfb_native=1` ⇒ `fLogicalW/H = fWidth/fHeight = 720×1280`，`fOffX=fOffY=0`，不再裁切；
- `SWEET_FB_PANEL=720x1280@0` 让 `mkadt.py` 的 `disp0` 也报 720×1280、canvas 720×1280；
- 此前 `sweetfb_native=0`（canvas 1125×2436 + 面板取中间 720×1280 窗口）时：内容**画得出来但不显示**
  （`FBSURF id2/id3 lit 2275/2949`，而 `id1` 面板 `lit 0`）。⇒ 印证 `tmp/research/no-gpu-lockscreen-report.md`
  的第 1 条硬条件：**几何必须 1:1，任何缩放/错位都会导致空白**。

**其余已验证无效/无关（不要再走）**：
- `sweetbl=1`（开 backlight 服务）→ 仍黑屏；
- `SBAutoLockTime=-1` / `SBAutoDimTime=-1`、`MCForceShowCloudConfigurationUI=false` → 仍黑屏；
- 关掉 `CommCenter*` / `mediaserverd` / `fairplayd.H2` / `bluetoothd`（launchd disabled.plist）→
  exec/crash 归零，但 swap 与黑屏不变，**证明 churn 不是原因**；
- SpringBoard 从未卡死：采样栈恒为 `UIApplicationMain → CFRunLoopRun → mach_msg2_trap`。

**遗留**：
1. **触控坏了**（用户实测）。内核里有 FT5x35/FT5435 触摸路径（`0162`、`0165`），需取日志看探针。
2. 苹果 logo 变小且略扁（`native` 后 ADT 报 720×1280，启动图按 720×1280 画，属预期但可调）。
3. 壁纸为纯黑（锁屏时钟能画，说明 CPU 合成路径可用；壁纸是另一条路，待查）。

---

## 0.0 最新：全屏成立 + 向导已跳过（2026-12-05 12:30，`[实测]`，boot 31/32）

**A. 全屏修好了（`0310`，CI `47471875261` success）。** 驱动不再信 `PE_Video`，改读 MDP pipe 真实几何：
pipe 基址 `0x1a15000`，`+0x00 = 0x050002D0`（720×1280）、`+0x14 = 0x83200000`、`+0x24 = 2160`。
`fPhys/fWidth/fHeight/fRowBytes` 全部改为 pipe 的值后，**面板扫满 1280 行**，用户目视确认全屏。
之前的 720×320 是因为驱动写在 `0x831FA400`，而 pipe 从 `0x83200000` 取，差 `0x5C00`（约 11 行）。
`fLogicalW/H` 仍是 1125×2436（`sweetfb_native=0`），`fOffY=(2436-1280)/2=578`、`fOffX=202` 居中裁切。

**B. 跳过 Setup Assistant 有效（不用整盘回写）。** 按 `ref/NOTES-sweet.md` 的 v14：
在 TWRP 里 `mount -t hfsplus -o rw,force /dev/block/bootdevice/by-name/userdata /mnt/ios`，
写 `/private/var/mobile/Library/Preferences/` 下四个 plist（`501:501`、`0600`）：
`com.apple.purplebuddy.plist`（`SetupDone`/`SetupFinishedAllSteps`=true、`SetupVersion`=11、
`daemonizeNeedsToRun`=false）、`com.apple.purplebuddy.notbackedup.plist`、
`com.apple.managedconfiguration.notbackedup.plist`（`LockdownActivationIndicatesCloudConfigurationAvailable`=false）、
`com.apple.springboard.plist`（`MCForceShowCloudConfigurationUI`=false）。
复测 boot 32：**`exec` 列表里没有 Setup，也没有 hello 画面** —— 向导确实被跳过。

**C. 但桌面还是黑的，原因不是向导。** boot 32 里 `SWEET FB: swap` 只有 11 次（752 s），
`SWEET ULOCK SB` 313 条、`SWEET TEXIT` 776 条 —— 与 boot 14 的「线程池爆炸 / 锁风暴」同形态，
`tid 212` 仍持 `0x21852bd04`。所以 Setup 跳过后直接撞上的是那条**未解决的活锁/播种**主线，
不是激活锁、不是向导。（激活相关的 ADT `/chosen` 字段 `mkadt.py` 早已写 0，走 native Hactivation 分支。）

**D. 4 核仍未驱动。** `cpus=1`；`SMC 0x84000000 → 0xffffffff`，无 PSCI。参考项目的 6×A55 是 PSCI 路线，
本项目要走 SCM + APCS ACC 上电（`tmp/multicore-research.md`、`tmp/coreprime-loader.md`），独立大工程。
单核下每帧要把 1125×2436→720×1280 在软件里转 BGR24（2.7 MB/帧），**是卡顿的来源之一，但不是黑屏的原因**。

**E. 跳过向导后黑屏的真正原因：SpringBoard 没卡住，是**没人画**（2026-12-05 13:40，`[实测]`，boot 35 采样）**
`smpsamp` 采样符号化（slide `0x12250000`，cache `/opt/work/dsc`）：
- **SpringBoard 主线程 tid 211** = `mach_msg2_trap → mach_msg → __CFRunLoopServiceMachPort →
  __CFRunLoopRun → CFRunLoopRunSpecific → GSEventRunModal → -[UIApplication _run] → UIApplicationMain →
  SBSystemAppMain → start`。**完整启动成功，正正常常待在运行循环里等事件**，不在锁上、不在 LS 上。
- **lsd 主线程 tid 365** = `__LSServerMain → runServerMainRunLoop → CFRunLoopRun → mach_msg2_trap`，空闲。
  lsd 的 t1/t3、backboardd 的 t15 都在 `___workq_kernreturn`（线程池空闲）。
- `backboardd` / `SpringBoard` 都在 `IOService::waitForMatching(AGXAccelerator) -> none`：**没有 GPU**。
- `SWEET FB: swap` 在 t≈160 s 之后完全停止（共 11 帧）。

⇒ 所以 300+ 条 `ULOCK` 与 777 条 `TEXIT` 是**无关噪声**（进程正常启停），真正的结论是
**系统已经起来且空闲，只是没有任何东西触发合成**。极可能是首页（壁纸/图标）走 Metal/AGX，
在没有 GPU 时静默产不出图层；而 Setup Assistant 的 UIKit/CA 软件路径能画（boot 31 出欢迎界面即证）。
这也与参考项目一致：他们公开的里程碑始终是 **Setup.app "Hello"**，从未有过桌面截图。

**F. 关掉无用守护进程已生效**（boot 34，`[实测]`）：把 `com.apple.CommCenter*`、`mediaserverd`、
`fairplayd.H2`、`bluetoothd` 写进 `/private/var/db/com.apple.xpc.launchd/disabled.plist` 后，
四个进程的 exec/crash 全部为 0（此前 CommCenter 244 崩、mediaserverd 168 崩、fairplayd 131 exec）。
但 swap 仍是 8、ULOCK 268 ⇒ 证明 churn 与这些守护进程无关。

**踩坑记录（本轮）**：
1. `build-shim.sh` 编译时会 `cd` 进构建目录，**payload 必须传绝对路径**，否则静默打成 995 KB 空包。
2. `fastboot boot` 必须用 `E:/...` 形式，`/e/...` 在 Windows fastboot 下报 no such file。
3. TWRP 的 `mount` **不跨 adb shell 会话保留**，`umount`/`mount`/写必须在同一次 `adb shell` 里。
4. 用 `rm -f` 删过再创建同名文件会因 HFS+ 残留目录项报 `nonexistent directory`，
   **`fsck.hfsplus -fy` 一次即可清掉**（本轮实测）。
5. 取环脚本里的 `$here` 在 Windows python 下会被解析成 `D:\d\...`，用 `tmp/pull-win.sh`（here 写死）。

> 本文件是**唯一的当前状态页**。稳定用法见 `PROJECT-GUIDE.md`，行为规则见 `AGENTS.md`。
> 证据与时间线见 `docs/topics/`，上一轮完整交接原文见 `docs/handoffs/2026-11-29.md`。
> **不要新建 `CHECKPOINT-<日期>.md`**；新快照追加到 `docs/handoffs/` 并先征得同意。

---

## 0. 里程碑：2026-12-05 05:47 设备进入欢迎界面（`[实测]`，boot 18）

**UI 起来了。** 用户目视确认：过了苹果 logo，进入 iOS 欢迎界面（Setup Assistant 首屏）。

**触发条件极其明确：跑满 30 分钟窗口。** 之前 15 分钟（boot 16）不出画面，这次 30 分钟出。

**这否证了我们此前「跨进程死锁」的判断**，与 UniXNU e5 的记录一致：
- e5 原文：`LS seeding group never returned to zero (E5LSD raw=fffffffb constant, t=1483.6s)` 是卡住那轮；
  成功那轮 `LS seeding group completed at 675.759s`，之后 SpringBoard 才进 `UIApplication` run loop。
- `dispatch_group_wait` 在此是 `DISPATCH_TIME_FOREVER`（`x1=-1`），所以「没有 wake 记录」**不等于**有环。
- 我们看到的 SpringBoard 持 LS 锁 + lsd 卡 `restoreInactiveInstalls`，是**冷重建期间的正常等待**，
  只是重建慢到超出此前所有观察窗口。

**结论修正**：卡点的性质是「LS 数据库冷重建耗时超出观察窗口」，不是逻辑死锁。
`0294` 之后的所有探针应据此重新解读：无 wake ≠ 死锁。

**待办**：
1. 取 boot 18 的环，量化 seeding 实际完成时刻（对照 e5 的 675 s ~ 1483 s）。
2. 分辨率：欢迎界面显示异常。当前 `sweetfbview=6` 裁的是 960–1279 行、720×320，
   而欢迎界面按 750×1334 布局，必然被裁。需确认 iOS 实际用什么分辨率与缩放，
   再决定是改裁切窗口还是补缩放。
3. 关掉 watchdogs 后跑长一点，确认能过欢迎界面进入桌面。

## 0.5 三个硬结论（2026-12-05 10:00，全部实测）

**A. 探针通道已打通。** 早期内核输出（`arm_init`、驱动 `start`）**无论如何都进不了持久日志环**：
- `_cnputc` 钩子无效（那个阶段 kprintf 走 `PE_putc` 直出串口，不经 console 子系统）；
- `IOLog` 在 `AppleCLCD::start` 里也进不了环（同一原因）；
- 在 `wt86047_log_start()` 之前 `wt86047_log_append` 的东西会被丢弃/暂存。
**唯一可靠位置：`bsd/dev/wt86047_sdhci.c` 的 `wt86047_log_start()` 之后用 `printf`。**
证据：`0306` 把探针放这里，`SWEET PROBE/MDP/CTL0/PSCI` 四行全部进环（boot 27）。

**B. `0x05e05000` 这套 MDP 地址在 MSM8916 上不存在，整块代码被条件编译掉。**
`SweetFramebuffer.cpp` 第 460–585 行在 `#if !defined(WT86047)` 内，第 452 行注释已写明
"MSM8916 has none of this hardware at these addresses"。之前 0293–0302 六轮改的都是这段 dead code。

**C. 真实显示控制器 = MDP5 v1.6，基址 `0x1a00000`（`board/WT86047.h`）。**
回读 `MDP+0x00 = 0x10060000` → MAJOR=1、MINOR=6，基址与总线均确认。
子块偏移两套候选，**Linux msm8x16 那套（+0x4000 系）读出全 0，是错的**；
CAF dts 那套（+0x5000 系）已写入 `0307` 待验证：
`CTL0 0x1a02000 / VIG0 0x1a05000 / LM0 0x1a45000 / INTF1 0x1a6b800`。

**D. PSCI 不存在**：`SMC 0x84000000 → 0xffffffff`（SMCCC 未实现）。多核只能走 APCS/SCM 路线。

**E. 脏块可以用 TWRP 里的 `fsck.hfsplus -fy` 修复（推翻此前"修不了"的判断）。**
`2026-12-05 10:09` 实测：
- 修前 `-n`：约 110 条 `Overlapped extent allocation` + 十余条 block/size/item count 不一致
  + `bitmap needs repair for under-allocation` + `Invalid volume free block count`；
- `-fy` 耗时 4 分 11 秒，`** The volume iOSRoot was repaired successfully.`；
- 修后 `-n`：13 行，`** The volume iOSRoot appears to be OK.`（零错误）。
关键：必须用**含 HFS+ 支持的那版 TWRP**（`自编译TWRP/Redmi2_64_HFS+support_v2.img`），
且先 `umount -l /data`。`/d/01_手机与刷机/红米2/ios-port/boot/platform/twrp.img` 里没有 `fsck.hfsplus`。
注意：修复只清结果，不解决产生机制——HFS 驱动的元数据不同步 bug 仍在，启动一次会重新产生。

## 1. 一句话现状

系统能启动、画苹果 logo、以 HFSX 可写根运行、`launchd` 拉起全部服务；`installd` 也**会被 exec**，
但应用安装数据库从未建立，LaunchServices 只能走「空库重建」。两种形态都已实测，不可混写：
首启（boot 42）SpringBoard 主线程停在运行循环空闲（`_mach_msg2_trap`）、无事可做；
同一卷二启（boot 43）回到 `_LSContextInitCommon → ___ulock_wait`，锁由活线程 317 持有不释放。
与此同时根卷在运行期被标记不一致（`hfs_mark_inconsistent`），这是当前两条主攻线。

当晚净结果：否证了 3 条卷损坏假设，把问题收敛到「高频 extent/位图更新丢一次」；
LS 阻塞找到 4 份同谱系外部项目记录，其中一份 11 分钟才出锁屏、一份给出具体 NOP 修复点。

> 2026-12-04 更正（按环日志核对）：`exec installd = 0` 只在 boot 33/42 成立。
> `log-output/console/2026-11-28-ring.txt` 中 boot 20 与 boot 40 都有 `exec installd`（第 39833 / 107490 行），
> boot 40 之后紧跟 `exec com.apple.MobileInstallationHelp`。准确表述是
> 「installd 会被拉起，但数据库没建成」，不是「从未被拉起」——排查方向因此不同。

---

## 2. 仓库与路径

| 项 | 值 |
|---|---|
| 工作目录 | `D:/01_手机与刷机/红米2` |
| 文档仓库 | `ios-port/`（本地 git，分支 `port-workspace`，HEAD `c87430f`，与 origin 同步） |
| 补丁仓库 | `ios-port/ios-santoni/`（GitHub `spasmodiczz/ios-redmi2-msm8916`） |
| 补丁目录 | `ios-port/ios-santoni/xnu/patches/`，编号即顺序，当前最大 `0280` |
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

### 3.1 日志与写持久性（2026-12-04 核对，`[实测]` 为离线读镜像，未上机）

| 事实 | 证据 |
|---|---|
| 卷**从未**有日志 | 卷头 `attributes`：干净镜像 `0x80000100`、设备 dump `0x80004000`；`kHFSVolumeJournaledMask=0x2000` 两次都未置，`journalInfoBlock` 恒为 0 |
| 内核侧日志实现完整且已编译 | `core/hfs_journal.c` 4,946 行；`SWEET_HFS_OBJS` 含 `hfs_journal.o`；`hfs_mountfs` 有 `hfs_early_journal_init` + `journal_open` 重放路径 |
| 缺的是「创建」，不是「支持」 | `journal_create()` 无任何调用者；创建逻辑只在 `newfs_hfs/makehfs.c`（`kJournalFileType 'jrnl'`） |
| 块设备不提供刷新语义 | `0142` 的 `DKIOCSYNCHRONIZE` / `DKIOCSYNCHRONIZECACHE` 直接 `return 0`，却声明 `DK_FEATURE_BARRIER` |

所以顺序不能反：日志的正确性依赖提交时的 flush 与写序。**先确认卡上有没有易失写缓存**
（`0279`，`sweetcsd=1` 读 EXT_CSD），再决定是关缓存、实现 flush，还是上日志。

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

**同步协议缺陷（2026-12-04 修正，`[实测]` 读 `0269` 源码）**：`0269` 的 `sweetsync` 是**一次性**的
（触发后 `reboot_at = 0`），因此任何运行时长超过 sync 点的实验，其后全部写入都没落盘。
boot 42 跑了 1,883 s，若 sync 在 300 s，断电时约有 26 分钟的元数据是脏的 —— 这本身足以产生
1,313 块欠账，不需要 HFS 有 bug。`0278` 改为周期性（`sweetsync_every`，默认 60 s，0 = 旧行为）。

**2026-12-04 晚实测（`[实测]`，`log-output/console/2026-12-04-ring.txt.bin` + `.hdr`，样本已按只追加保存）**

- 日志通道**恢复写入**，但启动计数被重置：头部为 `boot 1 cold, history restarts here`。
  即 `0277` 改环尺寸后留下的无效头被本次启动重建，旧历史（boot 43–48）仍残留在环里。
  本轮 `t` 起点约 3,609 s（arch timer 不随 warm reset 归零），`secs` 仍从 0 起算。
- **`0278` 生效**：`SWEET SYNC at 300 s → next sync in 60 s → at 360 s → next sync in 60 s`。
- **卡内写缓存存在但未启用**：`SWEET CSD: rev 7, sec_count 30777344, cache_size 65536,`
  `cache_ctrl 0x00, sec_feature 0x55`。`cache_ctrl` bit0 = 0 ⇒ 写完成即进闪存，
  设备层「写返回即落盘」成立 ⇒ **卷损坏不在卡缓存**（`cache_size` 的单位尚未核实，不影响该判断）。
- 本轮 `hfs_mark_inconsistent` 5,201 次、`BlockMarkFreeInternal` 9 次，但起跑卷是 boot 43–48
  已损坏的脏卷，**不能用于判断是否产生新损坏**。
- 旁证：`CRASH ScreenTimeAgent[370] sig 6` 在 t≈3,969 s，属用户态崩溃，与本轮改动无关。

**2026-12-04 干净卷 15 分钟复测（`[实测]`，`log-output/console/2026-12-04c-ring.txt.bin`、`-boot1.txt`、`-boot2.txt`）**

`fixed3-1128-1551.simg` 刷回 `userdata`（663.6 s，47/47 OKAY）后首启，实跑 1,004 s（`t` 722→1,726 s）：

| 判据 | 结果 | 对照 |
|---|---|---|
| `hfs_mark_inconsistent` | **0** | 脏卷同夜 5,201；`0276` 那轮 2,114 |
| `BlockMarkFreeInternal` | **0** | — |
| `SWEET SYNC` | 12 次，300/360/…/960 s，严格 60 s 间隔 | 旧版只有 1 次 |
| `SWEET ULOCK SB` | 74 条，末条 `owner_tid 6000` 仍是活线程 | 与 `14.5` 同形态 |
| `exec installd` | **0** | boot 20/40 曾有 |
| `exec frontboardd` | **0** | 与 `14.7` 一致 |
| 面板 | `lit 813 of 14400`，整轮仅 6 次 swap | 仍只有 logo |

结论：干净卷 + 周期性 sync 跑 16 分钟，运行时损坏标记为 0 ⇒ 此前的「每轮必坏」主要由
「一次性 sync + 断电」的实验协议造成，`0278` 把这条线压住了。**但标记只是检测点**，
卷是否真的一致仍需二次启动或 `fsck` 确认（见 §8-2）。
仍卡在 LaunchServices 空库路径，且 `installd` / `frontboardd` 在 16 分钟内**一次都没被拉起**。

**同一卷二次启动 + 卷头核对（`[实测]`，`log-output/console/2026-12-04d-boot3.txt`，20:26）**

| 检查 | 结果 |
|---|---|
| 二次启动 100 s 的 `hfs_mark_inconsistent` / `BlockMarkFreeInternal` | 0 / 0 |
| `userdata` 卷头 `attributes` | `0x80000000`：不一致位 `0x4000` **未置**、未正常卸载位 `0x100` 未置（硬断电，属预期）、日志位仍未置 |
| 对照：11-28 脏卷 dump 卷头 | `0x80004000`，不一致位是置的 |

三次证据一致 ⇒ 「干净卷 + 60 s 周期 sync」跑 17 分钟后，内核没有标记卷不一致。
**未排除的只剩 fsck 级别的静默损坏**（位图/卷头少记块这类不会置不一致位，需 dump + `fsck -n` 才能查）。

**2026-12-04 20:30 栈符号化：卡点不在 LaunchServices，也不缺 `frontboardd`（`[实测]`）**

用 `ipsw dyld a2s` 对 `2026-12-04c-boot2.txt` 的采样地址符号化（slide `0x18110000`，cache 内地址 = 运行地址 − slide）：

| 进程 / 批次 | 栈顶 | 含义 |
|---|---|---|
| SpringBoard t0（第 2–4 批） | `mach_msg2_trap → mach_msg_overwrite → mach_msg → _BKSDisplayServicesStart + 80 → -[BKSSystemShellService _activateServerConnectionWithIdleSleepInterval:] → -[FBSystemShell _initWithOptions:]` | **等 backboardd 的同步 XPC 回复**，不是 LS |
| SpringBoard t0（终态） | `___ulock_wait + 8` | 后期转为等 unfair lock |
| lsd t0（第 1 批，瞬时） | `___open + 8 → _CFReadBytesFromFile → __CFCopyVersionDictionary → _CFCopySystemVersionPlatformDictionary` | 读 `SystemVersion.plist` 的一次 open（后已返回，非终态） |
| lsd t0（终态） | `kevent_id + 8` | lsd 主线程**空闲**，不是在处理请求 |
| backboardd t0（全程） | `mach_msg_trap` | 空闲等消息，未卡死 |

镜像侧只读核查（逐条否证了旧前提）：

- `frontboardd` 全盘 **0 个匹配**；`com.apple.frontboard.systemappservices` 由
  **`com.apple.SpringBoard` 自己**（以及 ClarityBoard / checkerboard）注册 ⇒ 这个 iOS 16.7.16
  里 FrontBoard 已并入 SpringBoard，**不存在独立的 frontboardd 守护进程**。
- `com.apple.mobile.installd` 是纯 on-demand：`RunAtLoad=False`、只有一个 MachService、
  `POSIXSpawnType=Adaptive`、无 `KeepAlive` ⇒ **没有安装请求时不被拉起是设计行为**。
- `lsd` / `SpringBoard` / `backboardd` 的 `UserName` 都是 `mobile`，
  `~/Library/Caches/com.apple.LaunchServices` 是 `501:501 mode 700`，**写权限正常**。
- 491 个 LaunchDaemon 里只有 11 个可执行文件缺失，全是相机/照片/sntpd 等非关键路径。
- `SystemVersion.plist` 存在且完整：`ProductVersion 16.7.16`、`ProductBuildVersion 20H392`。

`SWEET ULOCK` 末两条给出一个 ABBA 形态（`[实测]`，t≈1717 与 t≈1725）：

```
n 73: tid 6000 等 0x28273a4f0，owner_tid 6112
n 74: tid 6112 等 0x28273a310，owner_tid 6000
```

两个**不同**的锁地址互相指认；且 n72→n73 中同一线程 6000 等同一地址、owner 从 5514 变成 6112
（**锁被转手而等待者始终未被唤醒**）。但 n74 距日志结束仅约 1 秒，**不足以证明死锁持续**，
也解释不了 t=20 s 起就没有 UI —— 它更可能是后期现象，不能当作首因。

⇒ 当前最硬的一条事实是：**SpringBoard 从 t≈20 s 起就在等 backboardd 的 `BKSDisplayServicesStart`
同步回复，而 backboardd 主线程全程停在 `mach_msg_trap` 空闲**。这个组合只有两种解释：
请求没有投递到（A），或投递了但没有唤醒/没有处理（B）。

**2026-12-04 20:35 与 `ref/NOTES-sweet.md` 交叉核对（同源项目，同为 iOS 16.7.16 / 20H392 / iPhone X userland）**

NOTES 记载过形态高度相似的一段历史，可直接复用其结论与排除项：

- 参考项目在 `boot 0055n` 时也是 **SpringBoard 卡在 `-[BKSSystemShellService _checkIn]`**
  （对 backboardd 的同步 BSXPC 调用），根因是 **backboardd 调 `DMPerformMigrationIfNeeded`，
  把 SpringBoard 扣在 `checkInAndWaitForDataMigration` 直到数据迁移结束**；
  单核下迁移要 1 小时以上，且每轮启动重跑（NOTES 第 91/92/94 行）。
- **但我们的卡点比它更早一步**：我们的栈是 `_BKSDisplayServicesStart` ←
  `-[BKSSystemShellService _activateServerConnectionWithIdleSleepInterval:]` ←
  `-[BKSSystemShellService initWithConfigurator:]`，即**还在建立到 backboardd 的连接**，
  尚未走到 `_checkIn`。所以「迁移是门禁」不能直接套用到我们身上。
- 时间线也支持这点：`exec com.apple.datamigrator` 共 **7 次**（t=798/867/932/971/1037/1279/1708，
  间隔递增），而 `SWEET FB: swap` 只有 **6 次**（t=810–881 之后完全停止）。参考项目迁移期间
  backboardd 是 10 万次量级 swap（一直在画进度条）⇒ **我们的迁移并没有进入绘制阶段**。

按 NOTES 给的线索逐条核对本机，全部**否证**（`[实测]`，离线读镜像/源码）：

| 线索 | 本机结果 |
|---|---|
| 缺 `config_ext_resolver` 导致容器 ACL EACCES（NOTES Patch 0057） | 实际生效的 `config/MASTER.arm64` 的 `FILESYS_BASE` **不含** `config_ext_resolver` |
| 缺 `IOPlatformUUID` 导致 CurrentHost 偏好写不进去（NOTES 第 90 行） | `mkadt.py` 已写入 `unique-chip-id`/`chip-id`；`tmp/platform-uuid.py` 算出 `2A9A3CB8-9A63-582D-B863-291B2BD1CC0F`，与 prep 脚本写的 ByHost UUID **完全一致** |
| launchd 的 mach lookup 被 Sandbox 拒绝（NOTES 第 106 行，error 159） | `0050` 的 permissive Sandbox policy 在，`mpo_policy_syscall` 返回 0、容器 op 返回 ENOENT |
| 缺 work interval 特权（NOTES Patch 0064） | `0064-sweet-priv-work-interval.patch` 在，`PRIV_WORK_INTERVAL` 已放行 |

⇒ 因此下一步不是迁移，而是**确认 `com.apple.backboard.display.services` 这个端口有没有接收者**。
`0282` 在 `ipc_mqueue_post` 的「inactive port → 直接销毁消息」分支加了探针，只记录
**带 reply port（同步请求）** 的消息，判据写死：

- 出现 `SWEET DEADSEND 26 -> 57 id ...` ⇒ 请求落在了**无接收者**的端口上被静默丢弃（A）；
- 完全没有 DEADSEND、但也没有 `SWEET IPC R 57 -> 26` ⇒ backboardd 收到了却不回复（B）。

**启动时序（`[实测]`，同一份 boot2 日志）——这是 A 的具体机制候选**：

```
t=732  exec SpringBoard
t=740  exec backboardd     ← 比 SpringBoard 晚 8 秒
t=803  exec lsd
t=810  SWEET FB: display on
```

`ipc_mqueue_post` 在 `receiver == THREAD_NULL` 时用 `mqueue->imq_msgcount == 0` 判定
「端口一定是 inactive，直接销毁消息」（注释原文：*The message queue must belong to an inactive
port, so just destroy the message and pretend it was posted*）。这个判据**没有检查 port 是否 active**：
launchd 已经注册了 `com.apple.backboard.display.services` 的 receive right，但 backboardd 还没
开始 `mach_msg` 接收时，「active + 队列空 + 无接收线程」三个条件同时成立，首个同步请求就会被
销毁，发送方则永远等一个不可能到来的回复。SpringBoard 早于 backboardd 8 秒启动，正好落进这个窗口。

若 `0282` 证实，修法有两条，按风险排序：
1. **改启动顺序**（低风险）：让 backboardd 先于 SpringBoard 完成 checkin，绕开窗口；
2. **改销毁判据**（高风险、治本）：仅在 `ip_active(port)` 为假时销毁，否则入队等接收者。

**2026-12-04 21:35 上机实测：A/B 都不是，卡点是用户态 unfair lock（`[实测]`，`log-output/console/2026-12-04e-*`）**

内核 `kernel-out67`（含 `0280`/`0281`/`0282`，CI `47340962222` success），跑 307 s：

| 判据 | 结果 | 结论 |
|---|---|---|
| `SWEET DEADSEND` | **0** | 没有同步请求被投递到 inactive 端口 → **否证 A 的销毁形态** |
| `SWEET IPC R` 总量 | 36,495 | `0280` 生效，额度不再被自发自收吃光 |
| `exec <pid> <name>` | 21,007 行 | `0281` 生效；本轮 pid：SpringBoard **26**、backboardd **57**、lsd **97** |
| `57 -> 26` 回复 | **8 条**，t=81/92/93 s | **backboardd 确实回复了 SpringBoard** → 否证「从未回复」 |
| SpringBoard t0 采样 | 第 1 批后**全部** `___ulock_wait + 8`（t≥50 s） | 主线程早已不在等 mach_msg |

关键时序：**SpringBoard 在 t≈50 s 就转入 `___ulock_wait`，而 backboardd 的回复 t=81–93 s 才到。**
回复到达时主线程已不在 `mach_msg`，因此那些回复不可能是它等的那个；BKS/LS 都不是卡点。

`SWEET ULOCK` 本轮 31 条，末段仍是同一形态（`[实测]`）：

```
n 28: tid 502  等 0x281eda310，owner_tid 1847
n 29: tid 1847 等 0x281ed97d0，owner_tid 2018
n 30: tid 1847 等 0x281eda310，owner_tid 2018   ← 同一地址的 owner 已从 1847 变成 2018
n 31: tid 1847 等 0x281ed97d0，owner_tid 2018
```

⇒ **根因是 `__ulock_wait` 永不返回**，不是 LaunchServices、不是 frontboardd、不是数据迁移、
不是端口无接收者。`waitq`/`turnstile`/`ulock` 的实现本身**未被本项目修改过**（`0264`/`0265` 只加探针）。

**0283 上机验证：无效（`[实测]`，`log-output/console/2026-12-04f-boot5.txt`，CI `47345113988` success）**

`sys_ulock_wait2` 改为统一走 `thread_block_parameter()`（不再把唯一的 CPU handoff 给锁 owner），跑 307 s：

| 判据 | 结果 |
|---|---|
| SpringBoard t0 终态 | `0x2125ddad0 − slide(0x4ffcc000) = 0x1C2611AD0` ⇒ **仍是 `___ulock_wait + 8`** |
| `SWEET FB: swap` | 4（`0282` 那轮是 6），没有改善 |
| `SWEET DEADSEND` / `57 -> 26` | 0 / 8，与上轮一致 |

⇒ **`thread_handoff` 不是根因**，可回退（暂留，它不改变语义）。

**新认识：主线程等的不是 unfair lock（`[实测]`）**

`SWEET ULOCK` 的外层条件是 `if (set_owner)`，而 `set_owner` 只在 `opcode == UL_UNFAIR_LOCK`
时为真。本轮 30 条记录里**没有主线程 tid 212**，说明它等的 opcode 不是 `UL_UNFAIR_LOCK`
—— 而是 dispatch 信号量一类（`UL_COMPARE_AND_WAIT`）。这也解释了为什么它一直不在记录里。

那 30 条记录的形态是一条**不断延伸的等待链**（tid 递增、每环 owner 指向下一个 tid）：

```
n19 tid 403  等 0x280b42090，owner 575
n22 tid 575  等 0x280b421d0，owner 1594
n24 tid 1594 等 0x280b42310，owner 1757
n25 tid 1798 等 0x280b42310，owner 1909
n26 tid 1909 等 0x280b423b0，owner 1988
n29 tid 1988 等 0x280b41a50，owner 2244
n30 tid 2244 等 0x280b42450，owner 2359
```

不是闭环，而是每有新线程拿锁后就地接上链条。`[推断]` 这与 SpringBoard 线程数在各批次间
抖动（1→5→8→2→1→1→2→2→2）一致：接收线程被锁挡住 → 无法取队列里的消息 → 主线程等的
信号量永远不被 signal。

**0284（待上机）**：把探针外层条件放宽为 `set_owner || is_sb` 并在输出里加 `op %d`，
这样主线程的 dispatch 等待会带着 opcode 和 addr 一起出现，可据 addr 反查谁该 signal 它。

**2026-12-04 22:30–22:40 两轮上机：死锁形态已闭合（`[实测]`，boot 6 / boot 7）**

`0284`+`0285`（wait/wake 双探针，CI `47350210187` success）跑 397 s：

- 30 条 wait **全部是 `op 2`（`UL_UNFAIR_LOCK`）**，没有一条 dispatch 信号量 ⇒ 主线程确实在
  unfair lock 上等，此前「等 dispatch 信号量」的推断作废。
- **30 条里只有 1 条完全没有对应 wake**，而它正是主线程的终态：
  `tid 210 等 0x1e464a4b8，owner_tid 314`。即 **owner 314 从未调用过 `__ulock_wake`**。

密集采样轮（`smpsamp_at=8 step=4 count=25`，boot 7）把 owner 侧也拍到了：

| 线程 | pc（解 slide 后） | 含义 |
|---|---|---|
| **tid 210**（主线程） | `0x1C2611030` = **`_mach_msg2_trap + 8`** | **在等 XPC 回复**，同时**持有** `0x22837fd04` / `0x2283be4b8` |
| tid 305 / 315 / 326 | `___ulock_wait` | 都在等 210 持有的那两把锁 |
| tid 306 / 314 | `___workq_kernreturn` | 空闲，却仍被记为锁 owner |

⇒ **进程内死锁**：主线程持锁发起同步 XPC → 回复需要 SpringBoard 内的处理线程 → 那些线程要主线程
手里的锁 → 谁也走不动。这与 `57 -> 26` 有 8 条回复、`96 -> 26` 有 1 条**同时成立**，说明回复确实
到了这个进程，只是**没落到主线程正等的那条队列上**。

`0286`（CI `47356500122`，待上机）补上最后一个缺口：post 侧打印 `wq`，receive 侧（仅在真正
`THREAD_WAITING` 时，限 600 条）打印 `tid + wq`，用 tid 与采样头配对，直接回答
「主线程停的那条队列，和回复落下的那条队列，是不是同一条」。

**附带发现（`[实测]`，待查）**：`SWEET SYNC` 在 boot 4/5 为 **0 次**、boot 7 为 **0 次**、boot 6 为 1 次，
而同镜像在 12-04c 干净卷轮是 **12 次**。`sweetsync` 挂在 SDHCI tick 上，说明这几轮 SDHCI 的
tick 在 300 s 前就停了 —— 这与 `hfs_mark_inconsistent` 回升（boot 7 为 229）可能同源，
但**不是 UI 卡点的原因**，单独列出待办。

**2026-12-04 23:00–23:05 队列配对 + notifyd 采样：IPC 洗清，锁泄漏坐实（`[实测]`，boot 8 / boot 9）**

`0286`（CI `47356500122` success）给 post 侧加了 `wq`，receive 侧记录 `tid + wq`。配对结果：

```
主线程 tid 211 停在 wq 0xfffffff723cb5348
该队列上的回复: 92 -> 26 id 1123 / 1125 / 1112      (92 = notifyd)
                24 -> 26 id 11703
```

**主线程等的队列，就是回复落下的那条队列** ⇒ IPC 投递与队列选择都正常，此前怀疑的
「请求送达别处 / 端口无接收者 / 丢唤醒」全部洗清。主线程 t=72.8 进入 `mach_msg2_trap`，
t=80 短暂出来一次（处理了那条回复）后又进去，此后 80 秒没有变化。

真正卡住它的是锁。boot 9 加采 `notifyd` 后，全线程状态很清楚：

| 线程 | 终态 | 角色 |
|---|---|---|
| **tid 211**（主线程，t0） | `___ulock_wait + 8` | 等 `0x1e8b664b8` |
| **tid 310**（t1） | `___workq_kernreturn + 8`（**已回线程池空闲**） | **同时持有 `0x1e8b27d04` 与 `0x1e8b664b8`** |
| 318 / 337 / 411… | `___workq_kernreturn` | 318、337 都在等 310 持有的 `0x1e8b27d04` |

并且 `0x1e8b664b8` 在整个运行里**没有出现任何一条 `SWEET UWAKE`** —— 310 从未调用过解锁。
310 自己的 IPCR 记录是反复阻塞在 `wq 0xfffffff723cefe88`（该队列收到过 `92 -> 26 id 1112`
和 `96 -> 26 id 536870912`），说明它在正常干活后才回到线程池。

⇒ **形态确定为：一个 dispatch 工作线程在持有两把 `os_unfair_lock` 的情况下回到了线程池，
主线程与另外两个线程永久阻塞在这两把锁上。** 这不是唤醒丢失，是**解锁从未发生**（锁泄漏）。

`0287`（CI `47361416306`）给 `SWEET UWAKE` 补上 `tid`，用于最终确认「310 这个线程在整个
运行里确实一次 wake 都没发出」，而不是只是没发到目标地址。

**2026-12-04 23:20 上机：两条栈把死锁的两端都拍到了（`[实测]`，boot 10，`log-output/console/2026-12-04k-*`）**

本轮 21 条 wait / 21 条 wake，几乎一一对应，**唯一没有成功唤醒的是主线程最后一次等待
`0x1f83024b8`（owner_tid 318）**。锁值低位都是 `0x2`（waiters 位已置），所以不是丢唤醒。
两端符号化后（slide `0x16590000`）：

主线程 tid 210（等锁）——**与 11-28 的 boot 30 栈完全一致**：
```
___ulock_wait + 8
 _LSContextInitCommon + 212
  _LSContextInitWithOptions + 12
   LaunchServices::Database::Context::_get + 108
    -[LSApplicationRecord _initWithNode:...] + 140
     -[CCSModuleRepository _queue_filterModuleMetadataByAssociatedBundleAvailability:]_block_invoke
      _BSCollectionFilter + 216
```

tid 318（**持着这把锁**，在等 XPC）：
```
_mach_msg_overwrite → mach_msg
 _dispatch_mach_send_and_wait_for_reply + 532
  _xpc_connection_send_message_with_reply_sync + 236
   ___NSXPCCONNECTION_IS_WAITING_FOR_A_SYNCHRONOUS_REPLY__ + 12
    -[NSXPCConnection _sendSelector:withProxy:arg1:] + 112
     __NSXPCDistantObjectSimpleMessageSend1 + 56
```

⇒ **「LaunchServices 阻塞」这条线并没有被否定，而是被精确定位了**：不是主线程等回复，
而是**一个工作线程持着 LS 数据库的锁去做同步 XPC**，主线程随后要同一把锁。本轮 lsd 也有线程
停在 `___ulock_wait`，所以死锁的另一端很可能在 lsd 侧。

`0288`（CI `47364933292`）把锁探针扩展到 lsd，用来确认 lsd 卡在哪把锁、owner 是谁。
判据：若 lsd 的等待链最终收敛到 SpringBoard 的 pid，则为跨进程 ABBA；若收敛到 lsd 内部，
则 lsd 自身先坏。

**2026-12-04 23:47 上机：环落在 lsd 内部（`[实测]`，boot 11，`log-output/console/2026-12-04l-*`）**

`0288` 生效后第一次抓到 `op 1`（`UL_COMPARE_AND_WAIT`，dispatch 信号量）——3 条**全部属于 lsd(97)**：

```
op 1 pid 97 tid 371 addr 0x16fba52f0 val 0xffffffff   ← 等信号量
op 1 pid 97 tid 465 addr 0x109de7384 val 0x0
op 1 pid 97 tid 377 addr 0x109de7384 val 0x0
op 2 pid 97 tid 377 addr 0x1002b6a00 owner 371        ← 377 等 371 的锁
```

⇒ **lsd 内部是同一个形状**：371 持着 `0x1002b6a00` 去等一个 dispatch 信号量，377 则卡在
371 的锁上。而 SpringBoard 侧的 316 正持着 LS 数据库的锁等 lsd 的 XPC 回复，主线程 211 又等 316。

完整环路（四段，全部实测）：

```
主线程 211  ──等──▶  316 的 LS 锁
316         ──等──▶  lsd 的同步 XPC 回复
lsd 371     ──等──▶  dispatch 信号量 (0x16fba52f0)
lsd 377     ──等──▶  371 持有的 0x1002b6a00
```

每一段单独看都正常（都是"持锁做一次异步等待"），串起来才是死锁。这也解释了为什么此前无论
查 IPC、查端口、查卷、查迁移都找不到断点：**每一段都是通的，环在四段的组合里。**

`0289`（CI `47368892978`）把 `SWEET UWAKE` 也扩到 lsd，验证 `0x16fba52f0` 这个信号量在整个
运行里到底有没有被 signal 过：若从未出现，说明 signal 依赖的那个线程被 377 那把锁挡住，环闭合于
lsd 内部；若出现过，说明 signal 发了但等待者没跑，问题回到唤醒。

**2026-12-05 00:15 上机（`[实测]`，boot 12）与 0290 的失败**

- lsd 本轮 4 条 `op 1`（等信号量），而 **46 条 `SWEET UWAKE` 全是 `op 2`，没有一条 `op 1`**
  ⇒ 那 4 个 dispatch 信号量**从未被 signal**。但 lsd 的 387 末态是 `mach_msg2_trap`（不在信号量上），
  所以 lsd 侧未必是终点。
- 更关键的是 owner 的分布：主线程 211 等 `0x1f40424b8`，owner_tid **301**，而本轮采样
  `[211,310,334,392,393,394,470]` **没有 301**。历轮 owner（310、318、301）都有同一特征。
- `0290` 想直接打印 owner 的线程 state，但 **CI `47374601007` 编译失败**：
  `error: incomplete definition of type 'struct thread'` —— bsd 侧只有 `kern/thread.h` 的导出部分，
  `owner_thread->state` 不可达，且 `kern/thread_internal.h` 在内核树里不存在。已由 `0291` 回退该行。
- `0291`（CI `47378778815`）改在 `thread_terminate_self()` 里加 `SWEET TEXIT tid/pid`（限 800 条），
  把 `owner_tid` 与「实际退出的线程」直接比对：**出现 ⇒ 锁在退出时泄漏；不出现 ⇒ owner 还活着、
  只是没被调度**。这是二选一的硬判据，不再依赖不可达的 state 字段。

**2026-12-05 01:18 上机：锁泄漏被证实，但真正的终点是 lsd 的数据库播种（`[实测]`，boot 13）**

判据闭合：`SWEET TEXIT tid 509 pid 26` 与 `SWEET TEXIT tid 309 pid 26` 都在列表里，
且 509 的采样是 `___workq_kernreturn`（已回线程池空闲）后才退出 ⇒ **持锁线程确实会带着锁退出，
锁泄漏成立**。509 自己也发过 3 次成功 wake，说明它解锁能力正常。

但本轮主线程（210）并不在锁上，而是从 t=105 起连续 80 秒停在 `_mach_msg2_trap`，其调用链为：

```
_mach_msg_overwrite → _dispatch_mach_send_and_wait_for_reply
 _xpc_connection_send_message_with_reply_sync
  ___NSXPCCONNECTION_IS_WAITING_FOR_A_SYNCHRONOUS_REPLY__
   -[NSXPCConnection _sendSelector:withProxy:arg1:]
    _LSContextInitWithOptions → LaunchServices::Database::Context::_get
```

即**主线程自己持着 LS 锁在等 lsd**。而 `97 -> 26` 只有 1 条回复。

**lsd 侧的两条栈给出了终点**（slide `0x22784000`）：

```
tid 480（正在处理 SpringBoard 的请求）
  _dispatch_group_wait_slow + 52
   ___LAUNCH_SERVICES_CLIENTS_ARE_WAITING_FOR_THE_DATABASE_TO_FINISH_SEEDING__ + 32
    -[LSDatabaseBlockingFetchClient getServerStoreBlockingWithCompletionHandler:] + 48
     -[NSXPCConnection _decodeAndInvokeMessageWithEvent:reply:flags:]
tid 396
  _dispatch_group_wait_slow
   -[_LSInstallProgressService restoreInactiveInstalls] + 120
```

⇒ **「LS 库为空」的真实来源不是库丢失，而是 lsd 的数据库 seeding（播种）从未完成**，
所有 LS 客户端（SpringBoard、lsd 自己的 install-progress 线程）都在同一个 dispatch group 上等。
这与 `_LSCopyServerStore` 返回空、`ccsstore` 不存在等早期现象完全自洽，但因果方向被之前倒置了。

**2026-12-05 01:26–01:48 长跑 21 分钟：结论是「真卡住」，不是「慢」（`[实测]`，boot 14）**

`cpus=1` 下跑满 21 分钟（t=109→1347 s），结果否证了「再等等就好」：

| 指标 | 结果 | 含义 |
|---|---|---|
| `SWEET FB: swap` | **3** | backboardd 全程只提交 3 帧，没有画面推进 |
| 主线程 211 | 19 次采样全在 `_mach_msg2_trap` | 从未恢复 |
| SpringBoard 线程 tid | **211 → 9464**，采样命中 40 个不同 tid | **线程池爆炸**，不是死锁 |
| 锁等待 | 207 条，owner 全是新 tid（7561/9439/9440/9451…） | 锁在高频转手，典型**活锁** |
| `sweetsync=180/every=60` | `SWEET SYNC` **17 次**（正常触发） | 定时同步本身可用 |
| `hfs_mark_inconsistent` | **3991** | 即使 sync，卷仍在持续被标记不一致 |
| `CRASH` | **CommCenter 276 次**，locationd/driverkitd 各 4 | 无基带导致的 relaunch 风暴 |

补充排查（均排除）：
- **容器路径**：`containermanagerd` 正常，回复 lsd **69 次**、lsd→containermanagerd 25 次往返正常。
- **镜像缺目录**：`iOSRoot.img` 是 11-21 基线（prep 之前），缺 `private/var/containers` 属正常；
  设备上的卷是 prep 后的，不能用基线镜像判断。
- **调度器**：`CONFIG_SCHED_MULTIQ` 与 `CONFIG_SCHED_TRADITIONAL` 同时启用，配置在 build 期注入，
  改动风险高于潜在收益，暂缓。

⇒ **形态判定为活锁**：系统在运行（线程持续创建、锁持续转手），但主线程永远拿不到它要的进展。
这与死锁不同，说明修的方向不是「解环」而是「消除锁竞争风暴 / 让 seeding 能推进」。

**多核调研结论（2026-12-05 02:00，两份产出在 `tmp/`）**

- `tmp/multicore-research.md`：路线是「SCM 设冷启动入口 + APCS ACC 电源序列释放核」。
  `sev` 只对已上电在 `wfe` 自旋的核有效，**不能当启动手段**；顺序颠倒会让从核跳进 LK 残留的
  32 位入口直接挂死。
- `tmp/coreprime-loader.md`（同 SoC 的 XNU 多核实现逐行对照）：该仓库**没有 SCM 代码**，
  它依赖 `lk2nd` 先用 SCM 把冷启动地址设成自己的 spin-table pen，loader 只做 ACC 上电 +
  改写 `lk2nd` 的共享 release 字。
- **可直接照抄**：ACC 上电序列 `0x33 → GATE 0x10000001 → 0x31 → 0x39 → 0x00020038 →
  0x00020008 → 0x00020088`（`CORE_PWRD_UP = PWR_CTL bit7`）；`ACC = 0x0b088000 + 0x10000*n`，
  `PWR_CTL = ACC+0x04`，`GATE_CTL = ACC+0x14`；GICv2 全套双模改造（GICD `0x0b000000`、
  GICC `0x0b002000`）；入口 `ml_static_vtop(&LowResetVectorBase)`。
- **真正的坑不在 ACC**：HakiOS 那层 `psci_smp.c` + `GenericARMPE::startCPU()` +
  `start.s` 的 `LowSecondaryExceptionVectorBase` + `SCTLR_EL1=0x30D00800` + `arm_init_cpu`
  报到，裸 XNU 8796 全都没有。不是补一个 `PE_cpu_start` 就够。
- **两个硬约束**：从核进场 EL 必须与 cpu0 相同；`cpu_phys_id` 必须等于 MPIDR.Aff0
  （否则 `start.s` 里静默 `b .`）。`CPU_ON` 前必须 clean `__TEXT/__DATA*` 与 `cpu_datap()`
  —— Qualcomm hypervisor 下脏 cache line 对刚起的核不可见。
- **前置决策**：该路线依赖 `lk2nd`，本项目用的是小辣椒 LK，所以要么在 LK 里自己实现一次
  SCM 设入口，要么换 `lk2nd`。**且这一切都必须等卷修好之后再做。**

**下一步（按信息量排序）**：
1. **长跑验证播种是否会完成**（单核 + 慢 I/O 可能只是极慢；同源项目在 cpus=1 下迁移也要 1 小时）。
   注意 `sweetsync` 目前基本不触发，长跑会让卷更脏，需权衡。
2. 若长跑仍不完成，则查播种卡在哪一步：它是 dispatch group，
   `_LSInstallProgressService restoreInactiveInstalls` 与 seeding 是否同一个 group 需要确认。
3. 文件系统侧：本轮 `hfs_mark_inconsistent` 739 且 `SWEET SYNC` 仅 1 次，播种本身是重 I/O 过程，
   I/O 失败会让 group 永远不完成 —— 这两条线（卷一致性 / LS 播种）应合并排查，不再分开。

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
# 出包（可写根 + 采样 + 首次 300 秒 sync、之后每 60 秒一次；卡能力自检加 sweetcsd=1）
MSYS_NO_PATHCONV=1 wsl -d Ubuntu-26.04 -- bash -lc "cd '/mnt/d/01_手机与刷机/红米2/ios-port' && \
  SWEET_FB_NATIVE=0 PERSISTLOG=1 \
  SWEET_CMDLINE_EXTRA='sweetemu=3 sweetfbview=6 sweetfbsurf=1 \
    sweetsample=SpringBoard,backboardd,lsd,containermanage,runningboardd \
    smpsamp_at=20 smpsamp_step=20 smpsamp_count=12 \
    sweetsync=300 sweetsync_every=60 sweetcsd=1' \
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
| `0278` / `0279` | 周期性 sync / EXT_CSD 缓存能力自检（`sweetcsd=1`） |
| `0280` | IPC 回复跟踪：加 `spid != rpid` 过滤（自发自收曾吃光 3500 条额度） |
| `llvm-mc -mattr=+crypto` | 判指令合法性，不带该参数会误判 AES 指令 |
| CI 成功判据 | conclusion 成功 + `编译错误: 0` + `构建完成标记: True` |
| 产物为空 + 编译错误 0 | 可能是打包/发布失败；先看 job steps 再读日志 |

---

## 8. 待办（按优先级）

0. **下次开工第一步（2026-12-05 01:10 交接）**：`0291` 已 CI 成功（`47378778815`，14m14s），
   **内核尚未取回**（`kernel-out74` 未生成）。开工动作：从 artifacts 分支取出
   `kernel.development.wt86047` → 出包（`.config` 用 `sweetsample=SpringBoard,notifyd,backboardd,lsd`、
   `smpsamp_at=8 step=5 count=20`）→ 上机 130 s → 取环 → 用 `tmp/analyze-ulock.py` 与
   `grep "SWEET TEXIT"` 交叉比对 `owner_tid`。判据：owner 出现在 TEXIT 列表 ⇒ 锁在退出时泄漏；
   不出现 ⇒ owner 仍存活、只是没被调度。设备当前停在 TWRP，`boot` 分区未改写。
1. ~~验证回退 + 落地新补丁~~ **已完成（2026-12-04 19:45，`[实测]`）**：CI `47322462091` success
   （`XNU Build Done!`，7 条 `error:` 全部是 dxb 自带补丁被跳过）；`0278`/`0279` 在日志第 346/347 行确认套用。
   环恢复写入，但启动计数被重置为 `boot 1 cold`；`0278`、`0279` 均按预期输出，详见 §4 末。
2. **干净卷复测** ~~已完成（2026-12-04 20:26）~~：16 分钟标记 0、sync 12 次、二次启动标记 0、
   卷头不一致位未置。**运行时证据三向闭合**；只剩 `fsck` 级静默损坏未查（dump 约 15 分钟，可选）。
3. ~~`frontboardd` / `installd` 为何从未被拉起~~ **前提已否证（2026-12-04 20:30，`[实测]`）**：
   iOS 16.7.16 的 `com.apple.frontboard.systemappservices` 由 SpringBoard 自己注册，**该 rootfs 里
   没有也无需 `frontboardd`**；`installd` 是纯 on-demand，无安装请求时不启动属设计行为。
   两者「没有被 exec」都不是缺陷，不要再沿这条线排查。
4. ~~SpringBoard ↔ backboardd 的同步 XPC 不返回~~ **已定位（2026-12-04 21:35，`[实测]`）**：
   不是 XPC、不是 LS、不是端口无接收者。SpringBoard 主线程在 t≈50 s 已转入
   **`___ulock_wait`** 并再未离开；backboardd 的回复 t=81–93 s 才到，那时它已不在等 mach_msg。
   `SWEET ULOCK` 呈 ABBA 形态（tid 1847↔2018）。详见 §4 末。
5. **进程内死锁（当前主线，形态已闭合）**：主线程 tid 210 在 `_mach_msg2_trap` 等 XPC 回复，
   同时持有 `0x22837fd04` / `0x2283be4b8`；305/315/326 都阻塞在这两把锁上；而该锁的另一位 owner
   tid 314 从未调用过 `__ulock_wake`。`0286`（CI `47356500122`）用 `SWEET IPCR`（tid+wq）与
   `SWEET IPC R`（含 wq）配对，判定主线程等待的队列是否就是回复落下的那条。详见 §4 末。
   ~~`0283` 单核 handoff 修复~~ 已上机无效，不要再沿那条线改。
6. **`sweetsync` 失效（新，独立于 UI 问题）**：boot 4/5/7 的 `SWEET SYNC` 均为 0 次，
   12-04c 干净卷轮为 12 次。它挂在 SDHCI tick 上，说明 tick 在 300 s 前停了。
6. **卡内缓存的硬确认（低优先）**：`cache_ctrl = 0x00` 已指向「缓存未启用」，但 `0279` 的原始窗口只打了
   192/224 两段，未覆盖字节 32。要把这条当硬事实，下一版应补 32–47 窗口。
7. **延长运行窗口**：12–15 分钟，观察 LS 是否自行放行（OneiOS 记录 11 分钟）。有了周期性 sync，长跑不再必然损坏卷。
8. **符号化 lsd 等待线程**：确认是否停在 `dispatch_group_wait` / `_dispatch_semaphore_wait_slow`。
9. **检查 csstore 真实路径**：`private/var/mobile/Containers/Data/InternalDaemon/*/Library/Caches/*com.apple.LaunchServices-*.csstore`（深度 8）。
10. **卷一致性下一步**（缓存已被排除，重心回到文件系统层）：(a) HFS 层“写文件→读回→比对”；
   或 (b) 对 `buf_bwrite` 加同块覆盖时序记录；或 (c) 统计 `sync(2)` 返回时仍带 `B_DELWRI` 的缓冲区数量。
   (c) 最直接回答「sync 是否真的把 HFS 的脏数据推下去」。三者都不得触碰日志区。
11. **journaling（路径已澄清）**：卷从未有日志，内核实现完整，缺 `journal_create()` 的调用点。
   可行路径是内核一次性 provisioning：`VNOP_CREATE /.journal` → 写 8 MB → 设 `'jrnl'` + invisible →
   `journal_create()` → 置 bit13 → 刷卷头。设备层缓存已排除，障碍只剩「写序/落盘语义」这一层。
12. **长期**：即便日志开启也保留“每轮从干净卷起跑”的兜底；用户已反对把整盘回写当常规手段。
13. **用户指定**：全屏显示（720×1280）排在上述之后，参考 lk2nd / panel DSI 初始化，不要遗忘。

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

## 0. 2026-12-05 15:35 XNU 经 lk2nd 启动成功（`[实测]`，用户目视苹果 logo）

**关键：lk2nd 只认我们那张 QCDT 里的 174080 字节表。**
- V9.2.3.0 ROM 的 boot.img 抽出 811008 字节表 → lk2nd 报 `dtb not found`（不可用）；
- 另一张官方 boot.img 抽出 174080 字节表 → `Booting OKAY`，苹果 logo 起来。
出包时显式指定：`QCDT_SRC='/mnt/d/01_手机与刷机/红米2/boot.img'`（连同
`SWEET_FB_NATIVE=1 SWEET_FB_PANEL='720x1280@0'`），产物 `/d/01_手机与刷机/红米2/ios-port/boot/shim/shim-boot-qcdt2.img`。

**lk2nd 已装在 `lk2nd` 分区**（512 KB raw），stock aboot 会自动 chainload，成为默认引导器
（`getvar product` = `lk2nd-msm8916`）；回滚只需 `fastboot flash boot boot.img`（官方内核在手）。
**注意**：`fastboot boot boot-official.img` 成功只证明 lk2nd 能引导 QCDT 镜像，不代表我们的镜像能起；
判断"我们的内核是否在跑"只能看画面/日志，不能看返回码。

**下一步**：给 XNU 补 spin-table（DTB `cpu-release-addr` + `start.s` 副核入口 + `sev`），
然后把 `cpus=1` 放开验证 4 核。

## 0.0 2026-12-05 16:00 为 spin-table 改造 DTB 并重打 QCDT（`[实测]`）

**目标**：让 lk2nd 对这颗 SoC 执行 spin-table（它只要看到 DTB 里有 `/soc/qcom,ion` 就打
`BOOT_DOWNSTREAM` 并跳过）。我们的 stock 下游 DTB 正好有，且没有 `/reserved-memory`。

**DTB 手术（可复用流程）**：
1. 从 `boot.img` 抽 DTB：扫 `d00dfeed`（本次 `0x98d000`、171448 B）。
2. `dtc -I dtb -O dts` 反编译，删掉 `/soc/qcom,ion {...}` 整块（按 `{}` 配平，本次 8477–8522 行）。
3. 在根节点末尾插入：
   `reserved-memory { #address-cells=<2>; #size-cells=<2>; ranges; spin-table { reg=<0x0 0x8e580000 0x0 0x1000>; no-map; }; };`
   （`0x8e580000` 是 DTB 里 `rmtfs_sharedmem` 的洞，lk2nd 的 `map_reserved_table()` 明确允许回退用它）
4. `dtc -I dts -O dtb` 重编译；结构核对：`/soc/qcom,ion` 消失、`/reserved-memory/spin-table` 出现。

**QCDT 结构（实测）**：`QCDT` + LE `version=2` + `entries=24`；24 条表项**共用同一份 DTB**
（`dtb_offset=2048`、`dtb_size=172032`，表总长 174080）。所以替换 DTB 只需覆盖偏移 2048 起的
172032 字节并补零，**表头与条目完全不动**。镜像侧更简单：新表与旧表等长，直接覆盖 boot.img
末尾 174080 字节即可，`dt_size` 不用改。

**结果**：`shim-boot-spin.img`（= qcdt2 的包 + 改造 DTB + `lk2nd.spin-table=force`）已在 lk2nd 下
`Booting OKAY`。是否真的走了 spin-table，靠 `0312` 探针（读 `0x8e580000` 的 magic `spin-tab`
与 release 字）判定。

**CI 踩坑**：`0312` 第一版 hunk 锚在 `:2882`，CI 树上下文不匹配 → `Skipping patch ... patch failed`，
整轮失败。**改动 `wt86047_sdhci.c` 的补丁必须用最少上下文（`diff -U1`），并锚在独一无二的整行上**；
`0311` 能过是因为它的 hunk 落在无人改动的区域。

### 补丁上下文规则（2026-12-05 17:00，连续三次 CI 失败换来）

给 `bsd/dev/wt86047_sdhci.c` 打补丁，锚点必须满足**两个条件**，缺一就会 `patch failed` 被整轮跳过
（且 CI 有专门的 `Fail if any Santoni bring-up patch was skipped` 步骤，会判失败）：

1. **锚点行必须来自已提交的补丁**，不能来自本地 `p4gen` 的实验代码。
   本轮两次失败都是锚在 `SWEET PROBE: gcc` 那段——它只存在于本地副本，`grep patches/*.patch` 查不到。
2. **锚点及其相邻行必须反映「全部补丁依次套用后」的样子**。
   `0143` 里 `wt86047_log_start();` 后面紧跟 `return 0;`，但 `0151` 在这两者之间插入了
   `wt86047_keys_start();`。所以正确上下文是 `wt86047_keys_start();` + `return 0;`
   （第三次失败报的就是 `patch failed: ...:2854`）。

**正确做法**：先在本地把仓库补丁系列完整套用到一份干净 `xnu135/src`，再从那份树里取上下文生成补丁；
或用 `tmp/chkNNN` 造一个仿真片段验证 hunk 能带偏移落地（本轮即用此法）。

## 0.00000 2026-12-05 17:15 lk2nd 的 spin-table 已为我们生效（`[实测]`，boot 44）

探针输出（`0312`，`log-output/console/2026-12-05h-boot44.txt` 第 2 行）：

```
SWEET SPIN: magic 6261742d 6e697073 release 0 0 tag 1
```

- `magic = 0x6261742d6e697073` = `"spin-tab"`，`tag 1` ⇒ **lk2nd 确实执行了 spin-table 设置**；
- `release = 0` ⇒ **副核全部停在 lk2nd 的 32 位自旋码里等我们写入口**（`wfe; ldr lr,[pc,#124]; cmp lr,#0; beq`）。

**spin-table 内存布局（源码 `lk2nd/smp/spin-table/spin-table.c` + 实测）**：
基址 `0x8e580000`（我们 DTB 里 `/reserved-memory/spin-table` 指定），结构
`{ u8 code[128]; u64 magic; u64 release_addr; }` ⇒ **release 字物理地址 = `0x8e580088`**。
lk2nd 把每个 `/cpus/cpu@N` 的 `cpu-release-addr` 指向它、`enable-method="spin-table"`，
并通过 SCM `QCOM_SCM_BOOT_SET_ADDR_MC(0x11)` 把副核冷启动入口设成 `0x8e580000` 的自旋码，
再用 ACC 上电。它用 **write-through 映射**写这块区域，所以**内核侧写 release 字后必须自己
clean 到 PoC 再 `sev`**。

**下一步（XNU 侧，唯一未完成的一块）**：
1. 副核进入点：`start.s` 已有 `start_cpu` / `start_first_cpu` 与 `arm_init_cpu` 的 PSCI 复位向量模型，
   但 spin-table 的入口是**物理地址、MMU 关闭**下的任意跳转。需要一个落在固定物理页的
   小 trampoline（切 EL、`SCTLR_EL1=0x30D00800`、设 `cpu_phys_id = MPIDR.Aff0`），
   然后跳到 `start_cpu` 的物理等价地址（利用早期的 V=P 映射）或直接建 MMU。
2. `arm_init`：放开 `cpus=1` 前先确认 `ml_set_max_cpus` 不被早期调用（`0242` 的教训）；
   依次对 cpu1..3 写 `0x8e580088 = 入口物理地址`、`dsb sy`、`dc cvac`（或 `dc civac`）、`sev`，
   每颗等 `arm_init_cpu` 报到后再放下一个。
3. 判据：环里出现 4 个 `cpu_datap()` 的 `arm_init_cpu` 报到、`SWEET FB: swap` 频率明显上升。

**已排除的坑**：`fastboot flash lk2nd` 实际写 `boot` 分区前 512 KiB；回滚必须进 **stock** bootloader
执行 `fastboot flash boot 官方boot.img`（在 lk2nd 的 fastboot 里会写到 +512K，恢复不了）。

## 0. 2026-12-05 18:36 多核收尾状态（下次接这里）

**已完成**：`0313`（CI `47508790611` success，kernel `kernel-out90`）实现「把
`ml_static_vtop(&sweet_secondary_entry)` 写进 lk2nd 的 release 字 `0x8e580088` + `dsb` + `sev`」，
只改 `iokit/Kernel/arm/SweetCPU.cpp`，`wtsec=0` 默认、行为不变。
**关键设计依据**（子代理源码核对）：`start.s` 的 `sweet_secondary_entry` 已有 EL1/EL2 分支，
`reset_vector` 在 MMU 关、PC 为物理地址时按 `MPIDR` 查 `CpuDataEntries` 得到 `cpu_data`，
所以**不需要邮箱、也不需要新 stub**；`arm_init` 太早（`cpu_data` 由 `cpu_start()` 才建立），
发起位置必须是 `startCPU()`。
**我加的保护**：`startAll` 从 `i=0` 起，`processor_start(cpu0)` 也会进 `startCPU`，
所以在那里写 release 字会让 cpu1..3 在 `cpu_data` 未建好时被一起放行 → 只有非引导核才发布。

**出包参数（4 核）**：
```
SWEET_CPUS=4 SWEET_CPUS_ARG=4 SWEET_WTSEC=1 \
QCDT_SRC='/mnt/d/.../boot.img' SWEET_FB_NATIVE=1 SWEET_FB_PANEL='720x1280@0' PERSISTLOG=1 \
SWEET_CMDLINE_EXTRA='sweetemu=3 sweetsync=300 sweetsync_every=60 lk2nd.spin-table=force' \
/usr/bin/bash scripts/build-shim.sh '<kernel-out90 绝对路径>' --rd-emmc
```
产物再注入改造 DTB：`img[-174080:] = tmp/qcdt-mod.bin` → `/d/01_手机与刷机/红米2/ios-port/boot/shim/shim-boot-4core.img`。
（`SWEET_CPUS` 让 `mkadt.py` 声明 4 个 CPU 节点；默认 1，因为 `ml_wait_max_cpus()` 会等永远不来的核。）

**待判读**：`shim-boot-4core.img` 已于 18:36:17 经 lk2nd 引导，设备未复位、画面未记录。
下次要做：断电 → TWRP → `tmp/pull-win.sh` 取环 → 查
`WT SEC: cpuN spin table ... magic ok` 与 `WT SEC: cpuN up after ... us` 是否出现 4 次，
以及 `SWEET FB: swap` 频率是否上升。若 cpu1..3 起不来，先看 `reset=0x...` 落在哪个 trace 点
（`SweetCPU.cpp` 的 startup trace）。

**踩坑**：`build-shim.sh` 被编辑后必须是 **LF**，否则 `set -euo pipefail` 报
`pipefail: invalid option name`（dash 风格报错其实是 `\r` 混进选项名）。

## 0. 2026-12-05 19:22 四核未真正启动的根因（`[实测]`）

`cpus=4 wtsec=1` 能出界面（`0314` 解掉了 `ml_wait_max_cpus` 死锁），**但四个核并没有真的被拉起**：

- 环里 `WT SEC:` 与 `SWEET CPU:` 一次都没出现，而它们分别由 `SweetCPU::startCPU()`（0313）
  与 `SweetCPU::startAll()` 打印；
- 回查历史日志（boot 35 / 44 / 45），**单核时代也从未出现过 `SWEET CPU: cpu=0 came alive`**
  ⇒ **`SweetCPU::startAll()` 从来没被执行过**，所以 `0313` 的释放逻辑（在 `startCPU` 里）不可能生效。
- 用户主观感受「略好」而非明显变快，与此一致：第二个核根本没上线，改善来自 `0314` 少了一次等待。

**调用链（源码）**：`SweetCPU::start()`（`0065`）→ `kernel_thread_start(&SweetCPU::startAll)`
→ `processor_start()` → `osfmk/kern/processor.c:806/915 cpu_start()` → `PE_cpu_start()`
→ `IOCPU.cpp:90` → `SweetCPU::startCPU()`。**断点在最上游**：`SweetCPU::start()` 没有被调到，
或它在早退分支里静默 `return false`（`0065` 里 `logical >= num_cpus`、`reg != phys_id` 都是静默失败）。

**下一步（下次接手从这里开始）**：
1. 给 `SweetCPU::start()` 的每个早退分支加一行 `printf`（或用现有 `IOLog`），确认是「没匹配到 provider」
   还是「provider 属性不符」；同时确认 `SweetCPU` 的 provider 由谁发布（`0018-sweet-boot-cpu-driver.patch`，
   `sweet,boot-cpu` 节点来自 ADT，由 `mkadt.py` 生成）。
2. 若 ADT 只生成了一个 `sweet,boot-cpu`（对应 cpu0），那 `startAll` 的 `for i < num_cpus` 里
   `sweet_cpus[1..3]` 全是空指针 —— 需要为 cpu1..3 也生成 provider 节点，或被 `SweetCPU::start`
   拒掉的正是这一点。
3. 拿到 `SweetCPU::start` 的真实执行痕迹后，再谈 spin table 释放能否生效。

**附带发现（用户关心）**：环里 `hfs_mounthfsplus: SWEET: mounting dirty non-journaled root read-write`
——HFS 根卷每次硬断电后都是 dirty 挂载，这是之前反复断电取日志的直接结果，稍后可单独查脏块与 fsck 结果。

## 2026-12-05 20:10 四核真正的卡点：IONameMatch 比的是「节点名」不是 compatible

`SweetCPU` 的 personality 是 `IONameMatch = 'qcom,kryo470'`（`0018`）。`0016` 的
`SweetPlatformExpert::processTopLevel` 确实会把 `/cpus` 的子节点用 `createNubs` 发布成
`IOPlatformDevice`，但 IOKit 的 `IONameMatch` 比对的是 nub 的 **IOName（等于节点名）**，
而 `mkadt.py` 生成的节点名是 `cpu0..cpu3`。
已做：给 CPU 节点补了 `qcom,kryo470`（compatible）与 `logical-cpu-id`，ADT 里确认各出现 4 次；
**但节点名仍是 cpu0..cpu3，所以仍不匹配** —— boot 48 全程无 `SWEET CPU START`，系统跑到 t=249 s、有触摸事件。
**下一步**：把 `/cpus` 子节点名改成 `qcom,kryo470`（或按 `cpu0..cpu3` 各写一条 personality），再验证。

## 2026-12-05 23:30 四核：卡在 sgi=0，0321 未生效（`[实测]` boot 51/52）

**已确认的进展**（这是今天最大的一步，全部实测）：
- `SweetCPU` 现在**真的会被匹配并运行**：panics 里的 `SWEET CPU START` / `startup detail`
  证明 `IOPlatformDevice` 匹配成功。关键是 ADT 里 `/cpus` 子节点的**节点名**必须是
  `qcom,kryo470`（`IONameMatch` 比的是节点名，不是 compatible）。
- `0318` 让断言接受 `MPIDR 0`（`0082` 把 topaz 的 `0x100` 写死了）。
- `0313` 的 spin-table 释放有效：cpu1 会被放行并**完整跑完 `initCPU`**：
  `arm_cpu_init(): cpu 1 online` / `cpu=1 entered initCPU mpidr=0x1 EL1 IRQs=0` /
  `startup detail cpu=1 init=1 sgi=0 reset=0x500 reset_mpidr=0x1`。
- `0320`：把副核 MPIDR 写进 `sweet_secondary_trace`，panic 屏幕直接可见（不依赖 flash 冲刷）。

**当前唯一卡点**：`sgi=0` —— `sweet_cpu_signal_is_enabled(1)` 恒假，即 cpu1 的
`cpu_data->cpu_signal` 里 `SIGPdisabled` 从未清除。`0321`（在 `initCPU` 里写
`GICD_ISENABLER0` 使能 SGI 1 + 优先级 0xa0）**实测无效**，`sgi` 仍为 0。

**下一步要验证的三个假设**（按可能性排序）：
1. `gicd_base` 在 `SweetCPU.cpp` 里是否为 0（若映射失败，0321 整块被跳过）；
   打印 `gicd_base` 与 `*(uint32_t*)(gicd_base+0x100)` 的回读值。
2. cpu1 完成 `initCPU` 之后**是否真的解除了 IRQ 屏蔽**（`IRQs=0` 是常态，
   但 `slave_main` → idle 线程应最终开中断）；若从未开，SGI 永远 pending。
3. SGI 是否真的 pending（读 `GICD_ISPENDR0` bit1）。若 pending 且已使能，
   则问题在 `cpu_signal_handler` 的 ID 判断或向量表。

**方法论提醒**：panic 在 5 s 内发生时日志环不会落盘，任何诊断信息要么写进
`sweet_secondary_trace`（panic 屏幕可见），要么直接进 panic 字符串。

## 2026-12-11 20:05 四核起来了：0322 + `nointr_consio=1`（`[实测]` 环日志 + `[推断]` 四核）

- `0322`（CI `48769516308` success，内核 `kernel-out98`）做了三件事：`initCPU` 里回读本核私有
  GIC bank 写进 `sweet_secondary_trace`；`machine_idle` 打 `0x600`、`sleh` 定时器 `0x680`、
  IPI `0x700`；`startAll` 等待期间每 20 ms 由 cpu0 重发一次 SGI。
- **首次上机（不带开关）在 cpu1 上 panic**：`Console I/O from interrupt-disabled context
  @//serial_console.c/:169`。根因是 `console_io_allowed()`：`startup_phase >= STARTUP_SUB_EARLY_BOOT`
  且 `DAIF.I=1` 时禁止 kprintf；开关是 TUNABLE `nointr_consio`（`osfmk/console/serial_console.c:117`）。
  由此可判定 `0320` 留在 `initCPU` 里的那行 `kprintf(...entered initCPU...)` 本身是非法调用点。
- 出包加 `nointr_consio=1` 后：无 panic，直达苹果 logo 与上层。取环得到
  `log-output/console/2026-12-11a-ring.txt(.bin)` 与 `2026-12-11a-boot53.txt`：`boot 53` 连续运行
  **1,150 s**，`mounting dirty non-journaled root read-write`、`SWEET SYNC at 1020 s`、
  `vfs_unmountall` 全部正常。
- `[推断]` 四核握手全部通过（依据见下，未有屏幕级直接证据）：
  `startAll` 对每一核都是「5 s 内 `initialized==0 || sgi==0` 即 panic」，能跑 19 分钟并正常挂载/同步
  ⇒ cpu1–cpu3 都清除了 `SIGPdisabled`，`ml_set_max_cpus()` 也执行到。
- 环里取不到 `came alive` / `WT SEC` 两行：它们在 `log_start` 之前，环只记后期（已知限制）。
- 结论修正：`SIGPdisabled` 只在 `cpu_signal_handler_internal(FALSE)`（`osfmk/arm/cpu_common.c:597`）
  清除；`PE_init_cpu()`（`arm_init.c:742`，每核 `pe_init_fiq` 建 GIC bank）**先于** `initCPU()`
  （`slave_machine_init` → `cpu_machine_init`），所以 `0321` 写 `GICD_ISENABLER0` 是冗余的；
  真正起作用的是 `0322` 的重发。`GICD_SGIR` 编码本身无误（`CPUTargetList` 在 bits[23:16]，
  `TargetListFilter` 在 bits[25:24]，自核用 `0b10`）。

**待办**
1. `0323`（未执行）：把 `initCPU` 里那行 `kprintf` 删掉，之后出包不再需要 `nointr_consio=1`，
   避免全局放宽 console 策略。
2. `[待确认]` 视频里 `cpu_start() cpu: 2` / `cpu: 3`、`WT SEC: cpu2/cpu3 up` 是否出现。
3. 未量化：四核是否缩短了到 SpringBoard 的时间；上层链路卡点仍在。
## 2026-12-11 22:02 修正：`startAll` 从未跑完，系统实际一直是单核（`[实测]` 屏幕 + `[源码证据]`）

**上一段“四核已起”的判断要下调**。`0324` 的每核时间戳上机后只有 `cpu=0` 一行，
**没有**汇总行 `SWEET CPU: X/Y registered, sgi_mask=0x…`，且全程无 panic。

- `[源码证据]` `startAll` 的超时检查在 `while` 内、panic 只在 `processor_start()` **返回之后**才可能触发；
  汇总行在循环之后打印。只出 cpu0 一行 + 无 panic + 无汇总 ⇒ **`startAll` 卡在 `cpu=1` 的等待循环里，
  且 5 秒判据再也没被检查过**。
- `[推断]` 卡点是我在 `0322` 引入的 `IOSleep(1)`：第一轮检查 `sgi=0` → 进 `IOSleep` → 该线程再没被唤醒，
  因此既不重发 SGI、也不判超时，`ml_set_max_cpus()` / `ml_cpu_init_completed()` 永远到不了。
  这与“用起来像单核”一致，也解释了此前 19:42 那次“能到 UI”的真相。
- `[实测]` 主线时间账：`cpus=4` 到存储栈就绪 116.8 s（boot 53），`cpus=1` 50.4 s（boot 54），
  差 66.4 s ≈ 3 × 22 s/核；`cpu=0` 自身整链只用 **62 ms**（started/init/sgi 同为 62）。
- `[实测]` 两次 console panic 都来自“副核在 `DAIF.I=1` 时打印”：先是我删掉的 `initCPU` 那行（`0323`），
  后是 `0167` 的每核 `SWEET GIC: cpu=…`。`0325` 把 `nointr_consio` 在 WT86047 下默认置 true，
  命令行不再需要带该开关。
- `[实测]` CI 卡在 `brew install llvm` 升级 cmake 上；加 `HOMEBREW_NO_*` 三个环境变量后单次构建 12–14 分钟。

**已提交但未验证**：`0326` —— 把等待循环里的 `IOSleep(1)` 换成基于 `mach_absolute_time()` 的
`delay` 忙等，并在 `processor_start` 前后各打一行（`enter` / `leave kr=`）。

**判据（下次上机）**
- 若出现 `cpu=1..3` 的多行时间戳与 `sgi_mask=0xf` ⇒ 四核真正跑起来，`[实测]` 成立；
- 若只看到 `processor_start enter` 没有 `leave` ⇒ 卡在 `processor_start` 内部，与 `IOSleep` 无关；
- 若出现 `leave kr=…` 之后仍无后续 ⇒ 再看是否 `sgi` 一直为 0（重发或 GIC 侧问题）。

## 2026-12-11 22:12 卷修复完成 + 改只读启动（`[实测]` TWRP 内 fsck）

- 修前 `fsck.hfsplus -n`：**58 条 `Overlapped extent allocation`**、3 条 `Incorrect block count`、
  位图孤儿块/欠分配、`Invalid volume free block count (464498 vs 466553)`，结论
  `** The volume iOSRoot was found corrupt and needs to be repaired.`（`rc=8`）。
- `fsck.hfsplus -fy`：`rc=0`，`** The volume iOSRoot was repaired successfully.`
- 修后 `-n`：`rc=0`，13 行，`** The volume iOSRoot appears to be OK.`
- 用的是工作区 `boot/platform/twrp.img`（用户已换成含 `fsck.hfsplus` 的版本，路径 `/sbin/fsck.hfsplus`）；
  修复前先 `umount -l /data`。报告留在设备 `/tmp/fsck-n.txt`、`/tmp/fsck-y.txt`、`/tmp/fsck-n2.txt`。
- **策略变更（用户 2026-12-11 22:04 指示）**：此后的启动包一律用 `--rd-emmc-ro-log`
  （`rd=emmcroot0 sweetlog=1`，根只读、只写 `system` 的日志环），避免继续产生脏块。
  `--rd-emmc`（`emmcrw=1 rootrw=1`）暂停使用，直到 HFS 驱动的元数据不同步问题有结论。
- 已知副作用：根只读后 iOS 用户态写 `/private/var` 会失败，启动可能停得更早；早期 CPU 启动段不受影响。

## 2026-12-11 22:24 忙等生效：cpu1 470 ms 起来；新卡点是重发早于目标 GIC 初始化（`[实测]` 屏幕）

`0326`（`IOSleep(1)` → `mach_absolute_time()` 忙等）上机，屏幕原始输出：

```
SWEET CPU: cpu=0 processor_start leave kr=0
SWEET CPU: cpu=0 ms started=108 init=125 sgi=108 idle=0 stage=0x500
SWEET CPU: cpu=1 processor_start enter
cpu_start() cpu: 1
SWEET CPU: cpu=1 processor_start leave kr=0
SWEET GIC: cpu=1 mpidr=0x1 target=0x02 gic_iface=1
arm_cpu_init(): cpu 1 online
SWEET CPU: cpu=1 ms started=194 init=469 sgi=470 idle=470 stage=0x700
SWEET CPU: cpu=2 processor_start enter
cpu_start() cpu: 2
SWEET CPU: cpu=2 processor_start leave kr=0
SWEET EARLY PANIC: SWEET CPU: cpu=2 has invalid GIC Interface 4294967295 @//sweetcpu.cpp/:632
```

- `[实测]` **“25 秒/核”不是硬件慢，是 `IOSleep(1)` 那条线程被永久挂起**。改成忙等后 cpu1 从释放到清掉
  `SIGPdisabled` 只用 **470 ms**（`started=194`、`init=469`、`sgi=470`、`stage=0x700` 说明 IPI 真的被取走）。
  之前 66 s 的“四核 vs 单核”差值与 25 s 停顿，都是这个挂起造成的假象。
- `[实测]` `processor_start` 本身没问题：cpu0/1/2 都有 `enter` + `leave kr=0`，耗时在百毫秒级。
- `[实测]` 新卡点：`0322` 引入的 20 ms 重发在 cpu2 的 `pe_init_fiq()` 之前就调用
  `signalCPU()`，此时 `sweet_cpu_targets[2]` 仍为 0，`sweet_gic_cpu_iface(2)` 返回 `0xffffffff` → panic。
- `[源码证据]` 重发只是“补一脚”，真正的路径是该核 `initCPU` 里的自 IPI（cpu1 的 `stage=0x700` 已证）；
  目标接口未知时应当跳过，不该 panic —— 这就是 `0327`。

**待验证**：`0327`（CI `48801771846`）。若成功，`cpu=2/3` 应各自复现 cpu1 的路径，并出现
`SWEET CPU: 4/4 registered, sgi_mask=0xf`。

## 2026-12-12 00:32 四核真正成立（`[实测]` 屏幕，0329）

```
SWEET GIC: cpu=2 mpidr=0x2 target=0x04 gic_iface=2
SWEET GIC: cpu=1 mpidr=0x1 target=0x02 gic_iface=1
SWEET GIC: cpu=3 mpidr=0x3 target=0x08 gic_iface=3
arm_cpu_init(): cpu 2 online / cpu 3 online / cpu 1 online
SWEET CPU: cpu=1 ms started=188 init=1448 sgi=1441 idle=1441 stage=0x700
SWEET CPU: cpu=2 ms started=188 init=1002 sgi=1315 idle=1002 stage=0x700
SWEET CPU: cpu=3 ms started=188 init=1002 sgi=1190 idle=1002 stage=0x700
SWEET CPU: 4/4 registered, sgi_mask=0xf, max_cpu_id=3
```

- `[实测]` **四个核全部在线**：`sgi_mask=0xf` 是主核在 IRQ 打开时逐个读取 `cpu_signal` 得到的位图，
  四核都清掉了 `SIGPdisabled`；三核的 `stage=0x700`（IPI 真正被取走）。
- `[实测]` 三核并行进入 `initCPU`（`init` 1002/1002/1448 ms），而非此前那种“串行 20 多秒/核”。
- **根因链条（最终版）**：
  1. `IOSleep(1)` 在等待循环里让 `startAll` 线程永久挂起（`0326` 改忙等）——这是“25 秒/核”与
     “有时多核有时单核”的真凶；
  2. lk2nd 的 spin-table 只有**一个** release 字（`msm8916-mainline/lk2nd`,
     `lk2nd/smp/spin-table/spin-table.c`：跳板 `code[128]` @+0x00、magic @+0x80、`release_addr` @+0x88，
     所有 `cpu@N` 指向同一地址，读到非 0 一起跳走且不清零），所以**逐核写同一个字等于让 cpu2/cpu3 抢跑**
     （它们的 `cpu_data` 还没建好，直接死掉、trace 全 0）——`0329` 改成“先 `processor_start` 全部核、
     再一次性写 +0x88”后成立；
  3. 副核在 `DAIF.I=1` 时打印会触发 `serial_console.c:168` 的 panic（`0323` 删打印、`0325` 默认放开）。
- `[实测]` 卷已用 TWRP 的 `fsck.hfsplus -fy` 修好（58 条 extent 重叠清零，复检 OK）；
  当前启动一律 `--rd-emmc-ro-log`（根只读）。

**下一步候选**：四核下重新评估启动到 SpringBoard 的时间与稳定性；根只读后用户态写失败的位置需要记录
（`/private/var` 相关），以区分“只读导致”与“原有多核/调度问题”。

## 2026-12-12 01:24 四核读写启动回归（2 次采样，`[实测]` 环日志）

| 启动 | boot | `exec` 数 | 首个 `t=` | SIGILL | LSContextInit / ulock_wait | hfs_mark_inconsistent | 卷不一致条目 |
|---|---|---|---|---|---|---|---|
| 00:35 读写 | 61 | 686 | — | 0 | 0 / 0 | 0 | 1（`state.sqlite-wal` 块计数） |
| 01:04 冷启动(1) | 62 | 691 | **47.622 s** | 0 | 0 / 0 | 0 | 1（同一文件） |

- `[实测]` **四核稳定且不再拖慢启动**：首个日志落盘时刻 47.6 s，优于单核 50.4 s（boot 54）、
  远优于 `IOSleep` 时代四核的 116.8 s（boot 53）。即“逐核串行 + 挂死”时的 66 s 代价已彻底消失。
- `[实测]` 两种启动都到达 SpringBoard（`exec 26 SpringBoard`、`backboardd`、`runningboardd`、`lsd`、
  `appstored`），触摸事件正常上报；历史上必现的 `SIGILL` 与 LaunchServices 死锁**均未出现**。
- `[实测]` **卷损伤签名稳定为同一条**：`Incorrect block count for file state.sqlite-wal`
  （即 `/private/var/db/analyticsd/state.sqlite-wal`，与此前 58 条 extent 重叠里的头号条目同名）。
  每次读写启动 +1 条，`fsck -fy` 后可清零并复检 OK。**这条签名是 HFS 同步问题的下手点**：
  是某个写在关机前没落盘（WAL 已写、块计数未更新），而不是随机损坏。
- 用户口径修正：锁屏/桌面/设置**单核时代即可达**；四核带来的是流畅度提升。顶部红条与
  `rdar:45025538` 横幅为既有现象，About 页黑带是机身屏幕硬件缺陷，都不算系统问题。

**下一步（待定）**：① 收敛 `0322`–`0329` 的临时打印；② 针对 `state.sqlite-wal` 追 HFS/VFS 的
writability/sync 语义；③ 图标缓存 `Waiting...`（`iconscache`）。

## 2026-12-12 02:52 脏块根因锁定：关机流程在 30 秒看门狗处 panic（`[实测]` 卷头 + 源码）

**现象**：设置 → 关机 → `SWEET EARLY PANIC: Halt/Restart Time out @ ioplatformexpert.cpp:884`。
加 `halt_restart_timeout=180` 后**仍然超时** ⇒ 不是“某驱动慢”，而是**某驱动永不回 ack**。

**卷头实测**（关机后先 `dd` 扇区 2、**未跑 fsck**）：

| 字段 | 值 | 结论 |
|---|---|---|
| `attributes` | `0x80000800` | `BootVolumeInconsistent` 置位，`Unmounted` **未**置位 |
| `journalInfoBlock` | `0` | 卷确实**无日志** |
| `signature` | `0x4858` | HFSX（case-sensitive） |
| `lastMountedVersion` | `0x482B7338` | 内核挂载标记（非 fsck） |

**结论链**：卷是**无日志 HFSX** → 元数据更新非原子；关机时 `vfs_unmountall` 能走到
`hfs: unmount initiated on iOSRoot`，但 `PEHaltRestart` 的 30 秒看门狗随后 panic，
卷头“干净”标记与最后一批元数据没落盘 → 每次读写启动都在 `state.sqlite-wal` 上留**一条**
`Incorrect block count`。`fsck -fy` 可清零，但下次启动复现。

**用户观察（已采信）**：用「设置 → 关机」比长按断电损伤小得多（前者至少跑完卸载、后者连
`vfs_unmountall` 都到不了）。

**已推送待验证**（CI 一直被 runner 卡住）：
- `0331`（单文件版）：`PMHaltWorker::checkTimeout` 在等待超过 30 s 时直接
  `panic("SWEET: halt/restart stuck on %s after %llu ms", me->service->getName(), …)`，
  把那个不 ack 的驱动名字打到屏幕上。**不要**再用跨文件 `extern` 版本（第一次那样写在
  `IOPMrootDomain.cpp` + `IOPlatformExpert.cpp` 之间加全局，虽未证实有罪，但单文件版更稳）。
- `0330`：删掉 `0247:16-20` 的 `wt86047_sr_band("B0"/"B1")` 调用，去掉屏幕底部固定调试字；
  `SRE=`/`SRP=` 失败上报保留。

**CI 经验（今天踩齐）**：
1. `Build` 步骤第一行 `ccache -z` 在 ccache 未安装时 exit 127，导致“一个文件都没编译却报 Build 失败”
   ——已改为探测到才调用；
2. `Deps` 的依赖探测必须用 `command -v`，不能用 `brew list`（镜像自带 bash/cmake/ninja 不归 brew 管）；
3. Homebrew 在慢网络下会逐个拉 formula（日志里 34 次 `Downloading …Formulas/*.rb`），看门狗已放宽到 15 分钟；
4. runner 饥饿两次：job 排队 15–30 分钟后被 `cancelled` 且一个步骤都没跑——重跑即可，与代码无关。

**接续入口**：CI `79d5fed`（含 0330+0331）跑通后 → `fetch-kernel.sh 105` → `--rd-emmc` 出包
（**不带** `halt_restart_timeout`）→ 设置里关机 → 拍 panic 那行的服务名 → 针对该驱动修 shutdown ack。

## 2026-12-12 05:45 关机链全通、脏块根因落在 HFS 的 Inconsistent 判定（`[实测]`+`[源码]`）

**`0332` 实测（屏幕）**：`Halt/Restart Timed Out in phase 'done'` —— 关机通知链
（`nvramSync` → `priorityClients` → `notifyDrivers` → `quiescePM` → `done`）**全部走完**，
`0331` 的 `stuck on <驱动>` 从未触发 ⇒ **没有任何驱动卡住**。

**panic 的真相**：`halt_all_cpus()` 最后是 `while (1);`，我们**没有真正的断电实现**；
四核下另一颗 CPU 上的 30 秒定时器照常触发 → panic。**panic 是“没断电”的副作用，不是原因。**

**脏块根因（源码级）**：`hfs-src/hfs/core/hfs_vfsops.c` 的 `hfs_unmount()`：

```c
if (hfsmp->vcbAtrb & kHFSVolumeInconsistentMask)
        vcbAtrb &= ~kHFSVolumeUnmountedMask;   /* 保持脏，不写干净标记 */
else
        vcbAtrb |=  kHFSVolumeUnmountedMask;
retval = hfs_flushvolumeheader(hfsmp, HFS_FVH_WAIT);
```

即**卷上带 `Inconsistent` 位时，HFS 故意拒绝写“已卸载”标记**（macOS 设计：未经 fsck 的
脏卷不许标干净）。而 `hfs_mark_inconsistent()` 的三种打印（`Runtime corruption detected` /
`Failed to roll back` / `Failed to complete operation`）在 boot 61/62/63 日志里**一条都没有**，
所以这个位不是本 boot 运行时设的，只能来自**上一次关机的残留**。来源尚未钉死 → 已出 `0333`。

**`0333`（已推送 `5d417e2`，CI 待跑）**：在 HFS 里加三处打印
1. `hfs_mounthfsplus`：挂载时打印磁盘卷头 `attributes`（`unmounted` / `inconsistent` / `jnl`）；
2. `hfs_unmount`：判定前打印 `vcbAtrb`；
3. `hfs_flushvolumeheader` 之后打印 `retval` 与结果 `vcbAtrb`。
一次读写启动 + 关机即可判定“位是进来就带着，还是被谁设的”“写回到底发生没有”。

**HFS 补丁的正确做法（重要，容易白跑 CI）**：`bsd/sweet_hfs` 的源码不是本仓库文件，
而是 `0026-stage-hfs.sh` 在构建时从 `apple-oss-distributions/hfs` 的固定 commit
`31d5ec238dfab485e78a9a30b8b92d13e8914f03`（hfs-627.100.6）拉取并 stage 的。因此在本地
重建基线时必须：
1. `git fetch` 该 commit 到临时目录；
2. **把文件转成 LF**（Windows 本地 clone 因 `core.autocrlf` 会变成 CRLF，而 CI 上是 LF，
   不转换会出现“补丁莫名 applied 失败”）；
3. 依次应用 `0026` → `0031` → `0275`（顺序不能反，0031/0275 都依赖前一步的上下文）；
4. 再插桩、`git diff` 生成补丁。
`hfs-src/` 本地副本与固定 commit 已核对**完全一致**，可放心当参考。

**CI 侧今日三坑（全部已修）**：
1. `Build` 步骤第一行 `ccache -z`，ccache 缺失时 exit 127 → 一个文件都没编译却报失败；
2. `Deps` 用 `brew list` 判依赖，把镜像自带的 bash/cmake/ninja 误判为缺失 → 触发 brew；
   而 `gum` 依赖 `go`，是“一直在下载”的来源（构建脚本只在交互菜单和一处存在性检查里用它，
   CI 非交互永远不进菜单）→ 改用**桩程序**；
3. `ci-wait.sh` 用 `api.github.com` 轮询，被限流后返回空体，脚本把 `None` 当“未完成”无限空转
   → 改为 **git 协议轮询 `artifacts` 分支头**（提交信息含 `ci <sha> run <id>`），并明确
   “失败不推送 artifacts”。

**下一步（睡醒后）**：
1. CI 跑通后 `fetch-kernel.sh 107` → `--rd-emmc` 出包 → 启动 → 关机 → 进 TWRP 取环；
2. 看 `SWEET HFS: mount attributes=` 的 `inconsistent` 位是否为 1：为 1 ⇒ 位是上次残留；
3. 看 `SWEET HFS: unmount atrb=` 与 `flush retval=` ⇒ 判定 HFS 是否真的写了卷头；
4. 若确认“带位就永不写干净”，修法有两条：给关机流程加真正断电（PMIC/PS_HOLD），或在
   确认卷一致后由我们的代码强制清 `Inconsistent` + 置 `Unmounted` 再 flush。

## 2026-12-12 06:25 `0333` 实测：内核说“写干净了”，磁盘不是（矛盾已确认）

boot 67（`out107`，含 0333）三行 `[实测]`：

```
SWEET HFS: mount attributes=0x80000100 unmounted=1 inconsistent=0 jnl=0   ← 进 boot 是干净的
SWEET HFS: unmount atrb=0x80000000                                       ← 判定时 Inconsistent 未置位
SWEET HFS: unmount flush retval=0 atrb=0x80000100                        ← 声称写成功
```

关机后**直接读扇区 2**：`attributes=0x80000800`（`Inconsistent` 置位、`Unmounted` 清零），
`fsck -n` 仍是 `Incorrect block count for state.sqlite-wal`。

⇒ **内核视角与介质不一致**。两个候选，`0334` 一次区分：
1. `hfs_mark_inconsistent()` 在 `HFS_READ_ONLY` 时被调用——置位/标脏照做，但那三句打印被
   `if (!HFS_READ_ONLY)` 吞掉（**这是最可疑的一条**，因为磁盘值只能是某次带 0x800 的写入）；
2. 写没到介质：`VNOP_BWRITE` 返回 0 但数据丢失（SDHCI 对 `DKIOCSYNCHRONIZE` 直接返回 0，
   无 eMMC cache flush）。

`0334`（`3eb8c33`，内核 `out108`，已出包 `boot/shim/shim-boot-vhwrite.img`）加的打印：
- `hfs_mark_inconsistent` 入口**无条件**打印 `reason` / `read_only` / `__builtin_return_address(0)`；
- `hfs_flushvolumeheader` 三处：进入 `opts`+`atrb`、写入 header 的 `atrb`、结束 `retval`+`atrb`。

**判读**：出现 `mark_inconsistent` 行 ⇒ 第 1 条；一条都没有 ⇒ 第 2 条，转做卷头写后读回校验。

**注意**：HFS 补丁必须在“pinned + 0031 + 0275 + 0333”这一基线上生成（0334 就是这么做的），
且源文件要转 LF，否则本地 `git apply` 会假失败。

## 2026-12-12 12:20 脏块根因定死：eMMC 写缓存未提交（`[实测]` 驱动级证据）

**证据链（boot 70/71，`[实测]`）**：
- `0336`：一次 boot 内卷头共写 12 次，panic 里 `vh_writes=12` ⇒ **卸载写之后再无任何写**；磁盘仍为挂载时的旧值。
- `0337`（`sdhci_vw=1`）在驱动层记录每次 ≤8 块写并**立即从卡上读回**：
  `SWEET SDHCI: wr lba=1585314 n=1 wrote=05005848 read=05005848`（卷头 LBA，12 次全部一致）。
  ⇒ **写确实被卡接受，读也正确，但断电后介质回旧值** = **写缓存在起作用**，读命中缓存。

**HFS 侧已彻底排除**：`hfs_mark_inconsistent` 从未调用；`hfs_unmount` 判定的是 `kHFSVolumeInconsistentMask (0x4000)`，
与磁盘上的 `kHFSBootVolumeInconsistentMask (0x800)` 不是同一个位；卸载逻辑本身正确（置 `0x100` 并 flush，`retval=0`）。

**`0338` 失败原因（重要）**：把 `CACHE_CTRL=0` 写在枚举分支里，而**本机枚举路径从不执行**
（boot 72 日志无 `HS_TIMING`/`BUS_WIDTH`/`enumeration complete`，卡由 bootloader 交付时已初始化）。
另外 `hfs_flushvolumeheader` 只在 `critical`（finderInfo 变化或 extents/catalog 改动）时才 `hfs_flush`，
卸载那次写不满足条件 —— boot 72 里最后一次 `FLUSH_CACHE` 在卸载写之前约 5500 行。

**已推送 `0339` + `0340`（`a2652ca`，CI 单并发，等本轮结束再动）**：
- `0339`：`CACHE_CTRL=0` 移到 `wt86047_sdhci_init()` 的 `se.ready = true` 之前（每次启动必经），
  打印 `write cache disabled` / `enabled (flush required)`；
- `0340`：`HFS_FVH_WAIT` 的每次同步写后都 `hfs_flush(HFS_FLUSH_CACHE)`。

**判读**：日志出现 `write cache disabled` 且关机后卷头 `0x80000900`、`fsck -n` 无
`Incorrect block count for file state.sqlite-wal` ⇒ 脏块问题解决。若显示 `enabled (flush required)`，
则须确认卸载写后紧邻出现 `CMD6 FLUSH_CACHE`。

**流程约束（新增，务必遵守）**：
1. GitHub CI **同一时刻只允许一个 run**，`concurrency: cancel-in-progress` 会杀掉正在跑的；
   **本轮未结束前不要推送任何东西**（含文档）。
2. 文档类改动只本地提交，等 CI 空窗再推。
3. 网络现状：`api.github.com` 被限流/空响应（不要轮询 API）；SSH 443 常被 reset；
   推送/拉取用 **HTTPS 直连**（代理有时 TLS 握手失败）；大文件用
   `git clone --filter=blob:none --no-checkout` + `git restore` 重试。

## 2026-12-12 15:40 收线：写缓存/可靠写这条路线放弃（`[实测]`，勿重复尝试）

**结论**：`0333`–`0344` 这一组“脏块 / 写持久化”试验**没有产生任何用户可见收益**，
且引入两次回归（`0341` 写全丢、`0343` 启动被拖到分钟级）。用户判断：
这些版本都不如最早“四核驱动打通”时流畅。**停止该方向。**

**已验证的事实（可复用，不必重做）**：
1. 关机能走完整个通知链：`phase='done'`，`0331` 的“驱动卡住”假设不成立；
2. 脏块不是 HFS 逻辑造成的：`hfs_mark_inconsistent()` 从未被调用；
   `hfs_unmount` 判的是 `kHFSVolumeInconsistentMask = 0x4000`，
   磁盘上的 `0x800` 是 `kHFSBootVolumeInconsistentMask`（“上次未干净卸载”），两者不是同一位；
3. 卷头写入**数据与地址都正确**：最后一次写 `attr=00090080`（即 `0x80000900`）、
   LBA 1585314，而 `userdata` 起始 LBA 实测 1585312（`/sys/class/block/mmcblk0p30/start`）——
   即内核交给卡的内容正确、落点正确，介质却保持不变；
4. 该卡为 eMMC（`type=MMC`，Toshiba `R1J96N`）。`CACHE_CTRL=0` 与 `CMD6 FLUSH_CACHE(32)`
   均无效果；`CMD23` 可靠写（无论是否带 `BLK_CNT_EN`/`AC12`）要么静默丢弃写、要么把启动拖慢到分钟级。

**推论**：这颗卡的写缓存无法由我们的 SDHCI 路径可靠控制。若将来还要解决脏块，应换思路：
启动早期做一次轻量一致性检查、或启用 HFS 日志、或改用非 HFS 的根文件系统；
**不要再在 `wt86047_sdhci` 里尝试缓存/可靠写控制**。

**性能观察（重要）**：任何“每写必等闪存”的改动都会让整套系统明显变慢；
在保持流畅的前提下，当前最好状态是四核打通时的基线（`<= 0332`）。

## 2026-12-12 20:40 流畅性突破（`[实测]`）与壁纸黑屏的真正原因

### 融合直写（`0345`–`0347`，已合入，有效）
- `0345`：在 `present()` 记录呈现路径与帧间隔 → 实测**每一帧都走 `copy`**，
  `logical 720x1280`（即 iPhone X 的 1125×2436 画布在当前参数下并未生效），
  交互期 `dt` 40–67 ms；把 `sweetfb_hz` 提到 60 后反而 75–81 ms ⇒ **CPU 受限，不是节流**。
- `0346`：拆分帧开销 → `compose_us` 17–25 ms、`panel_us` 4–6 ms ⇒ 后缓冲那趟搬运是主因。
- `0347`（审计后修正版）：单层全屏帧跳过“合成进后缓冲再读回”，直接把源表面转 BGR24 写面板。
  命中条件严格（单层、32 位单元素、原点 0,0、`fOffX/fOffY==0`、`fFlip[0]==NULL`、
  且 `offset+(h-1)*stride+w*4 <= memory->getLength()`），否则落回原路径；`sweetfb_fuse=0` 可关。
- **结果**：67 帧走 `fused`、6 帧走 `copy`；`fused_us` **5.4–9.4 ms**（原 22–31 ms），
  用户体感“明显变流畅”。**这是本轮唯一真正改善体感的改动。**

### 壁纸全黑：根因是 PosterBoard 崩溃，不是帧缓冲格式
`boot 82` 的崩溃记录（内核日志直接打印）：
```
exec 133 PosterBoard
CRASH PosterBoard[133] sig 6 code 0x0 reason ns 2 code 0x6
CRASH PosterBoard pc 0x1e730b198 lr 0x1f689a5f8
exec 316 PosterBoard          <- 第二次，崩溃循环
```
同一 boot 内 `assetsd`(×2)、`pipelined`、`MobileSafari`(SIGKILL) 也崩，
且 **`pc` 与 `lr` 完全相同**（`0x1e730b198` / `0x1f689a5f8`）⇒ 它们死在同一个
`abort` 路径上。共性：全部涉及**图像/媒体解码**（PosterBoard 画壁纸快照、
assetsd 管照片库、pipelined 是相机管线）。

因此“壁纸黑 + 图标 Dock 正常”不是帧格式（`w30r`/`b3a8`）问题，而是
**PosterBoard 起不来**（无壁纸层可合成）。上游 `NWylynko/ios-flame`
记录过同类现象：PosterBoard 崩溃循环 → 壁纸黑；其修法是补 ADT 的
`mac-address-wifi0` 与 SweetAMFI 信任缓存应答（针对 appex 被拒），
与我们这个“媒体解码路径 abort”不一定同因，**需先定位那个共用 abort 点**。

**结论**：壁纸修复不是一行改动，属用户态/媒体栈欠账；本次不修，记录在此。

### SpringBoard 两次重启
日志中无 panic/`SIGSEGV`/`SIGBUS`，`jetsam` 仅 1 次；`SpringBoard` 只有 1 次 exec 记录。
**未能定性**：可能与上述用户态 abort 潮同期，也可能是正常重拉。查询需保留 `CRASH` 上下文。

## 2026-12-12 21:50 固化启动：lk2nd 与内核可共存（`[实测]`）

**正确做法**：`boot` 分区同时容纳 lk2nd 与内核，靠 512 KiB 偏移分开。
判据是 **fastboot 的 product 字段**：

| `fastboot getvar product` | `fastboot flash boot <img>` 落到 | 结果 |
|---|---|---|
| `lk2nd-msm8916` | `boot + 512 KiB` | lk2nd 保留在分区开头，**开机自动引导内核**（已实测可进桌面） |
| `WT86047`（aboot） | 偏移 0 | **覆盖 lk2nd**；仍能开机，但**只有单核、极卡**（已实测） |

**因此固化分两步**：aboot 里刷 `lk2nd-msm8916.img` → 重启进 lk2nd → 在 lk2nd 里刷内核镜像。
依据是 lk2nd 官方 README 原文：`fastboot flash boot boot.img` will flash the actual
boot image with 512 KiB offset into the boot partition. This is done to avoid replacing
lk2nd (since it is also booted from the boot partition)。

**注意**：第一次在 aboot 里覆盖 lk2nd 后，设备表现为「能开机但极卡」而不是起不来，
很容易误判为性能回归；此时回刷 `lk2nd-msm8916.img` 即可恢复。QCDT 里补的
`/reserved-memory/spin-table` 节点**不能**替代 lk2nd：它只提供内核写 release 字的落点，
副核的跳板仍需 lk2nd 建立。
