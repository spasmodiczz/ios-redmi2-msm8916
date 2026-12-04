# 显示路径：黑屏判定、几何与全屏待办

> 从旧版 `PROJECT-GUIDE.md` 的显示章节拆出，保留原文证据与时间戳。当前状态见根目录 `CHECKPOINT.md`。

---

**boot 17（2026-11-28 00:39，`runlog/2026-11-27-boot17-decoded.txt`，`sweetfbview=6`）**：`[实测]`
`SWEET FBVIEW #1 720x320 stride 2880` 之后**再无第二次 dump**，22 行全为空格 —— 即整段 320 s 里
**合成帧是纯黑且签名从未变化**。同时 `display on` 正常、`SWEET SURF` 建了 720×1280 与 720×320
两套面、`FB: swap` 到 69 帧、无 `FBSDisplayMode` 报错。所以：
- 显示模式被 iOS 接受，像素路径没有花屏/错色问题；
- **没有任何人往呈现面上画东西**，不是格式或拷贝通道的错。

**与参考手记的对照（关键）**：`ref/NOTES-sweet.md` 明确记着「backboardd 调
`DMPerformMigrationIfNeeded`，并**把 SpringBoard 挂在 `checkInAndWaitForDataMigration` 里**直到
迁移返回」。我们的日志签名完全吻合：`exec SpringBoard` 一次 → `AKS sel 0/7` → 此后再无任何
SpringBoard 活动、也无崩溃。参考平台在迁移期间由 backboardd 画进度界面（1080×2400 双面，
5 分钟 13 000+ swaps）；我们只有 69 swaps 且全黑，说明**进度界面也没画出来**。

**离线读根镜像（`E:/ios-rootfs/iOSRoot.img`，只读挂载）**：`[实测]`
缺 `/private/var/mobile/Library/Preferences/com.apple.migration.plist`、缺 `Preferences/ByHost`、
缺 `com.apple.purplebuddy.plist`、缺 `/private/var/containers`；`/private/var/datamigrator` 存在但为空
（无 `migrate` 哨兵）。即参考手记 v12/v14 里用来「跳过迁移与 Setup」的那批标记，本镜像一个都没有。

**待判定的分叉（`0258`）**：`sweetfbsurf=1` 会打印每个活跃 IOSurface 的非黑像素数。
- 全为 `lit 0` → 确实没人画，下一步要用户栈（采样器在本树无输出，需改 `printf`→`IOLog`）；
- `id 2`（720×1280）有内容而 `id 3`（720×320，即 layer 0 呈现面）为空 → 是呈现选错了面。

**boot 18 判定（2026-11-28 01:22，`sweetfbsurf=1`）—— 黑屏根因确认**：`[实测]`
```
id 1 720x320   lit 0 of 14400      panel buffer，空
id 2 720x1280  lit 3739 of 57600   UI 画布，有内容（6.5%）
id 3 720x320   lit 0 of 14400      layer 0 呈现面，空
id 4 720x1280  lit 3740 of 57600   第二块画布，有内容
id 5 720x320   lit 0 of 14400      空
```
同时 `FB: swap 6600` —— 合成器实际出了 **6600 帧**。所以「只有 69 帧、画面静止」是前 8 帧日志闸门
造成的假象，backboardd 一直在正常合成与动画（6.5% 的覆盖率正好是黑底上的 logo + 进度条）。

**根因：显示几何自相矛盾**（同一份 `build-shim.sh` 里硬编码的两个值互相冲突）：
| 来源 | 值 | 由谁决定 |
|---|---|---|
| ADT `/arm-io/disp0` 的 `canvas-*` | 720×1280 | `mkadt.py --native` |
| IOMFB 上报用户态的尺寸 | 720×320 | `sweetfb_native=1` → `fLogicalH = fHeight` |

iOS 于是按 720×1280 渲染、再往 720×320 的呈现面**缩放**；缩放在 GPU 上，而 `IOAcceleratorES`
是本项目的空桩（`0138`）—— 所以呈现面永远是空的，面板自然全黑。

**修法（已改 `build-shim.sh`，不需要重编内核）**：新增 `SWEET_FB_NATIVE`（默认 1），
一个变量同时决定 cmdline 的 `sweetfb_native=` 与 mkadt 的 `--native`，两者不会再漂移。
取 `SWEET_FB_NATIVE=0` 时是参考移植原本的「舷窗」设计：iOS 认为屏幕是 1125×2436，
面板取**中心** 720×320 窗口（`fOffX/fOffY`），全程 1:1 无缩放，CPU 直接拷贝。
**boot 19 判定（2026-11-28 01:27）—— 面板首次出现 iOS 内容**：`[实测]`
```
id 1 720x320   lit 746 of 14400     ← 面板缓冲，第一次非空（5.2%）
id 2 1125x2436 lit 11018 of 171738  ← UI 画布
id 3 1125x2436 lit 11018 of 171738  ← layer 0 呈现面（现在是画布本身，1:1）
FB: swap 4800 layer 0 surface 2 1125x2436 ... b 0,0 1125x2436
```
`SWEET FBVIEW` 截到了实际画面（居中窗口里的斜向白色图形 = 苹果 logo 的一部分）：
```
|                                   +%@@@     |
|                                 -@@@@@@     |
|                                %@@@@@@@     |
|                               #@@@@@@@+     |
|                              .@@@@@@@@      |
|                 .#@@@@@@@@#:   .*%@@@@@@@@%=|
```
即：**几何自洽后链路全通** —— iOS 在 1125×2436 画布上绘制，backboardd 以 1:1 呈现，
内核按 `fOffX/fOffY` 取中心 720×320 窗口，CPU 直接拷贝到面板，全程不经过 GPU。

**当前可见范围**：1125×2436 的中央 720×320（物理落在面板 960~1279 行，即下方四分之一）。
要看到完整画面有两条路：
1. 让面板真正扫描 720×1280 并把 canvas 设成 720×1280（1:1 全屏，需显示驱动侧工作）；
2. 在拷贝路径上做一次 CPU 缩放，把 1125×2436 压进 720×320（能看全貌，但底部一条、
   非等比），或在 canvas 层面直接选一个与面板同比例的小尺寸。

**boot 20（2026-11-28 01:47，`sweetfb_fit=1`）**：`[实测]` 摄像头确认整幅画布被垂直压缩后
显示在面板**顶部** 320 行（其余区域仍是 LK 的 fastboot 残留画面）。两点结论：
- `0259` 的缩放生效，整屏内容确实都在正常渲染；
- **320 行窗口落在物理屏幕顶部**，不是此前假设的底部 —— 换成整屏 720×1280 后若出现上下翻转，
  需要在 `blitPanel()` 里补一次行序反转。

**迁移进度实测（2026-11-28 01:57–03:06，同一 boot）**：`[实测]` 用摄像头 + `tmp/bar.sh`
量化进度条长度（左端固定、右端增长）：
```
01:57 260  02:09 304  02:21 353  02:33 373  02:46 384  02:58 384
02:01 261  02:13 321  02:25 362  02:38 379  02:50 385  03:02 386
```
前 45 分钟稳定推进（+126 px），随后在 **384–386 px 抖动近 20 分钟不动** → 判定**迁移卡在末尾**。
参考手记里同阶段的失败模式是 `installcoordinationd` 报
`Failed to create data directory EACCES for /private/var/containers/...`；本镜像确实**没有**
`/private/var/containers`。下一步要给根镜像补 `containers/{Bundle,Data/System,Shared/SystemGroup,Temp}`
以及迁移/Setup 标记，而不是继续等。

**判定纪律（2026-11-28 03:20，两次误判后补充，务必遵守）**：
1. **解码出的某次启动，先看它的第一个 `[WT86047 t=...]` 时间戳。** boot 21 的日志从
   **t=74.67 s** 开始（前 74 秒不在保留段里），据此断言「没有 `SWEET FB` / `AppleCLCD`」
   是错的——`IOCoreSurfaceRoot registered` 在 boot 20 里正好是 t=76.6 s。凡首时间戳 > 10 s，
   该启动的早期事实一律视为**未知**，不能当「不存在」。
2. **摄像头只能做粗判**（屏幕是否有内容、大致位置、是否全屏覆盖）。分辨率不足以读文字，
   把模糊像素当字读会直接产生幻觉。任何文字结论必须来自内核日志。
3. 结论要写成「实测」时必须能指到日志行；否则写「推断」。

**日志读取的两个真实故障（2026-11-28 03:50，已修）**：`[实测]`
1. `sweet-log-pull.sh` 用单次 `adb dd` 读 16 MiB 环，会**短读**（曾只返回 9,527,xxx / 16,777,728 字节）
   却继续往下解码 —— 最新的那次启动被截断，于是「`AppleCLCD` 不存在」这种结论完全是假的。
   现改为 2 MiB 分块 + 短块重试 + 失败即停。`tmp/auto-log.sh` 也会在短读时直接中止。
2. `sweet-log.py --boot N` 的**分段不严格按时间**（boot 20 的解码末尾竟是早期 SDHCI 枚举），
   按段做「有无某行」的判断不可靠。改用 `tmp/ring-peek.py`：直接在原始环里搜关键串，
   并用最近的 `WT86047 LOG ... boot N` 标记归属，同时打印最新启动的尾部。

**显示几何的三个旋钮（改 `build-shim.sh` 环境变量即可，不需要重编内核）**：
| 变量 | 作用 |
|---|---|
| `SWEET_FB_NATIVE` | 0/1，同时决定 cmdline 的 `sweetfb_native=` 与 mkadt 的 `--native`，两者必须一致 |
| `SWEET_FB_PANEL` | `WxH` 或 `WxH@ROW`，决定 `sweet-fbcon` 的窗口大小与起始行 |
| `SWEET_FB_HZ` | `blitPanel()` 的扫描频率，整屏时转换开销是 320 行的 4 倍 |

`720x320@960` 精确复现旧默认（`0x831fa400`），用作偏移算式的自检。

**整屏尝试的现状**：把 `sweet-fbcon` 设为 `0x83000000` / 720×1280 后，系统仍能 `Early boot complete`、
`exec backboardd`，但**整次启动没有任何显示日志**（`AppleCLCD`、`IOCoreSurfaceRoot`、`FBSURF` 全无），
面板缓冲也不会被覆盖（摄像头可见 LK 的旧画面完好）。ADT 本身经核对含 `sweet,display`、
`display-subsystem`、`canvas-*`，`sweet-fbcon` 的 reg/height 也确为整屏值。
因此不是 ADT 问题，需要内核埋点定位 —— `0260`（`AppleCLCD::start` 入口 + PE video 实测值）就是为此加的。

**整屏几何已解决（2026-11-28 04:57，`0260` + `0261`）**：`[实测]`
- `0260` 埋点定性：`AppleCLCD::start enter provider=disp0` —— **驱动匹配正常**；
  但在 ADT 已含整屏 `sweet-fbcon` 的镜像上，`boot video phys` 仍报 `0x831fa400 720x320`。
  **结论：PE_Video 由引导器（LK）填入，ADT 的 `sweet-fbcon` 只能喂控制台**，所以
  此前所有靠改 ADT 的「整屏」尝试都是死路（这也解释了它们为何静默退回 320 行）。
- `0261` 在驱动里覆盖：`panel override rows 320 row 960: base 0x831fa400 -> 0x83000000,
  height 320 -> 1280`，随后 `AppleCLCD 720x1280 panel stride 2160 24-bpp at 0x83000000,
  frame stride 2880, presented as 720x1280`。几何**完全正确**。

**新的卡点：backboardd 不再使用显示（boots 21–25）**：`[实测]`
`present()` 未被调用（`SWEET FB: swap` = 0），`IOMobileFramebuffer` 查找 = 0，而 `exec backboardd`
有、`IOCoreSurfaceRoot registered` 有、`Early boot complete` 有。boot 24 跑到 t=265 s，不是时间不够。
`blitPanel()` 只在 `present()` 里调用，所以面板缓冲永远不会被刷 —— 屏幕上仍是 LK 的旧画面。

**已验证可用的最后配置（boot 20）**：`native=0` + `sweetfb_fit=1`，出帧 **196,200** 次、
`SWEET FBSURF id 1 720x320 ... lit 929 of 14400`（内容确实到过面板）。恢复命令：
`SWEET_FB_NATIVE=0 SWEET_CMDLINE_EXTRA='... sweetfb_fit=1'`（zài 默认 320 行 ADT 上）。

**下一步要查的**：为什么 `native=1` / 整屏 override 之后 backboardd 跳过显示初始化。
建议在 `IOMobileFramebufferUserClient::initWithTask` 与 `AppleCLCD::addClient` 加埋点，
并对比 boot 20 与 boot 24 的 backboardd IOK `sweetiolog` 序列。

**【用户纠正 · 前提事实，优先级高于本节任何推断】**
1. 本项目**从未实现全屏**：shim 从最开始到现在**都没有突破上半屏**。所以「320 行窗口在屏幕
   底部/顶部」「整屏几何已解决」这类表述都只是**内核模型**层面的变化，**不代表面板真的全屏显示**。
   `0261` 让驱动以为自己驱动 720×1280，但硬件扫描仍是 LK 设定的那一部分，屏幕上「毫无变化」
   与此完全一致——不是回归，也不是几何算错。
2. 因此后续任何与「全屏」有关的结论，必须**同时**有面板实测（可见区域扩大到多少）支撑，
   不能只凭 `AppleCLCD ... 720x1280` 这行日志。日志只证明内核侧的模型，不证明硬件扫描。
3. 措辞统一为**内存临时启动**（`fastboot boot`，不写任何分区），不要用「刷入/刷机」。
   判断是否真的完成传输，必须看到 `Sending 'boot.img' (…KB) OKAY` 这一行；只有 `Booting` 说明
   镜像未传输，设备会继续正常启动（现象：出现 MI 标志而不是 iOS 画面）。

**【用户补充的现场判定标准，优先采用】**
- 是否在 fastboot：**以 `fastboot` 命令为准**，不看屏幕。
- FB 模式下 **MI 标志与米兔都可能出现**，两者都属正常，不能据此推断状态。
- 镜像是否真的启动：看**屏幕上半部分是否出现白条状小字**（内核控制台输出）。

**boot 20 之后显示彻底消失的真正原因（2026-11-28 05:00，按启动统计，`[实测]`）**：
| boot | containermanager 崩溃 | `IOMobileFramebuffer` 查找 | `SWEET FB: swap` |
|---|---|---|---|
| 18 | 0 | 1 | 有 |
| 19 | 0 | 1 | 有 |
| 20 | 0 | 1 | 有（196,200 次） |
| **21** | **126** | **0** | **0** |
| 22 | 78 | 0 | 0 |
| 23–25 | 57–72 | 0 | 0 |

分界线精确落在 **boot 20 之后**，而 boot 20 正是那次持续 79 分钟、大量写入可写根的数据迁移。
推断（`[推断]`，证据强）：**迁移把设备上的 userdata 写坏 → containermanagerd 崩溃循环 →
backboardd 拿不到容器 → 不再初始化显示**。这与「进不到 iOS 界面」完全一致，
且与显示驱动、几何参数**无关**。

注意：`E:/ios-rootfs/iOSRoot.img` 是 **PC 上的源镜像**，设备写入的是**手机 userdata 分区**，
所以本地检查只反映基线（基线本身就没有 `/private/var/containers`，而 boots 18–20 崩溃为 0）。
要看设备侧的真实状态，必须在 TWRP 里挂载 userdata 检查。

**下一步（优先于任何显示工作）**：
1. TWRP 内只读检查设备 userdata 的 `/private/var`（containers 是否被写成半成品、权限是否错乱）；
2. 用已知良好的 `iOSRoot.img` 重新制 `.simg` 并回写 userdata，把损坏复位；
3. 回写后**先抑制迁移**（参考手记 v12 做法：`LastSystemVersion` + `containers` 目录齐备），
   再启动，避免再次被同一个迁移写坏。
