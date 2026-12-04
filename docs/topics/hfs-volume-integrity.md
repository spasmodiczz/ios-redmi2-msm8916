# HFSX 卷一致性：迁移损坏、写入路径与否证假设

> 从旧版 `PROJECT-GUIDE.md` 的卷一致性与写入路径章节拆出，保留原文证据与时间戳。当前状态见根目录 `CHECKPOINT.md`。

---


**第 1 步结果：设备侧卷确实已损坏（2026-11-28 05:15，`[实测]`）**
导出 userdata 整块 14,253 MiB（分块 dd + 尺寸校验，14 分钟）后，在 PC 上 `fsck.hfsplus -n`：
```
Overlapped extent allocation (id = 339883, /private/var/mobile/Library/Spotlight/...)
Overlapped extent allocation (id = 339917, /private/var/db/systemstats/current_build)
… 共二十余处，全部位于 /private/var 下
** Volume bitmap needs minor repair for under-allocation
** Volume header needs minor repair
** The volume iOSRoot was found corrupt and needs to be repaired.
```
卷签名 `HX` = **HFSX（区分大小写、无日志）**。基线镜像 `E:/ios-rootfs/iOSRoot.img` 同时做同样的
`fsck -n` 为 `appears to be OK` —— 说明损坏是设备侧写入造成的，源镜像干净。

**损坏机制（本次真正的教训）**：卷**无日志**，而数据迁移在 `/private/var` 下持续写入近 79 分钟，
其间多次强制断电 → 区段重叠分配 + 位图下分配 → 目录结构与位图不一致。
containermanagerd 读到这些损坏项后崩溃循环，backboardd 因此拿不到容器、不初始化显示。
**所以「看不到 iOS 界面」的直接原因是卷损坏，不是显示驱动。**

**已执行的修复（第 2/3 步）**：在基线副本上补 `containers/{Bundle,Data/System,Shared/SystemGroup,Temp}`
（root:wheel 0755）、`Preferences/ByHost`、`com.apple.migration.plist`（`LastSystemVersion=20H392`，
501:501 0600），复查 `fsck -n` 通过，转 sparse：
`D:/ios-rootfs-work/fixed-1128-0454.simg`，11,583 MiB，sha256 `176390b1b9c68d10166850f820b03027…`。
用 `fastboot flash userdata` 回写（基线镜像保留，可随时重建）。

**回写后验证：崩溃链已切断（2026-11-28 08:05，boot 28，`[实测]`）**
| boot | containermanager 崩溃 | IOMFB 查找 | swap | 迁移标记 |
|---|---|---|---|---|
| 24–27（修复前） | 57 / 72 / 54 / **123** | 0 | 0 | 5–6 |
| **28（修复后）** | **0** | **1** | 有 | 4 |

并且面板缓冲恢复收到内容：`SWEET FBSURF id 1 720x320 ... lit 72 of 14400`，
`SWEET FBVIEW` 出现非空行（正中一块白色图形）：
```
|                          @@@@@@@@                          |
|                          +@@@@@@@                          |
```
即「卷损坏 → containermanagerd 崩溃循环 → backboardd 不初始化显示」这条链**已被切断**。
用户实机确认屏幕上出现了苹果标志（比例被 `fit=1` 压扁，属预期）。

**更正：迁移自 boot 21 起就没有再运行**（2026-11-28 08:10，按启动统计，`[实测]`）
| boot | `exec datamigrator`（查询服务） | `exec migrationpluginwrapper`（真正执行迁移） |
|---|---|---|
| 24–27 | 1–2 | **0** |
| 28 | 4 | **0** |

`datamigrator` 只是「是否需要迁移」的判定服务，被 launchd 反复拉起属于正常；
真正写盘的是 `migrationpluginwrapper`，而它自 boot 21 起**一次都没运行**。
所以此前「迁移仍未被抑制」是**把查询当成了执行**，结论作废。
因果链据此修正为：**损坏由 boot 20 那次 79 分钟迁移造成**；其后各次启动并未再迁移，
只是坏卷拖垮 containermanagerd，直到 boot 28 回写后恢复。
既然迁移不再运行，**再次损坏的概率很低**，`fixed-1128-0454.simg` 应视为恢复备份而非耗材。

**观察画面时应避开 `fit=1`**：它把 2436 行压进 320 行，垂直压缩约 7.6 倍，进度条几乎无法判读。
用默认（`fit=0`）的「舷窗」裁切——取画布中央 720×320、1:1 无缩放——logo 与进度条正好落在其中，
形态真实，适合目视判断。`fit=1` 只适合「确认整幅画面存在」，不适合读进度。

**【待办 · 全屏显示，用户指定优先方向】**（记于 2026-11-28 08:20）
目标：让面板真正全屏（720×1280）显示，而不是现在的 320 行窗口。
事实基础：LK/ABL 自己能把 720×1280 全屏铺满，说明面板与 DSI 链路支持全屏，
缺的是内核侧把同样的时序/扫描配置程序化 —— 属于显示驱动工作（`wt86047_gpu.c` 的 MDP/DSI
初始化与面板初始化序列），不是 ADT 或 boot-arg 能解决的。
**用户要求：参考 lk2nd 等现成方案**（lk2nd 是 MSM8916 上的二级引导器，其 panel/DSI 初始化、
simplefb 交接与 `msm-fb-refresher` 一类做法可借鉴；仓库本地已有 `lk2nd-msm8916.img`）。
实现时优先查：DSI 时序参数来源、MDP 扫描行数与 stride、面板上电序列、以及 LK 到内核的
framebuffer 交接约定。此项排在「SpringBoard 能跑起来」之后，但不要遗忘。

**设备操作纠正（2026-11-27，实测）**：`fastboot reboot recovery` 返回 OKAY 但不进 recovery；
`fastboot oem reboot-recovery` 报 `unknown command`；`fastboot boot <img>` **可用但要求纯 ASCII 路径**
（中文文件名会导致失败），把 TWRP 复制成 `tmp/twrp.img` 即可；`fastboot boot` 传输中断后
fastboot 协议层会卡死（连 `getvar` 都 5 s 超时），**拔插 USB** 即恢复。

---

---

### 14.10 写入路径的确切缺陷：512 字节块导致分配位图丢更新（2026-11-28 19:10）

**证据链**。导出的 userdata 做 `fsck -n`，损坏形态非常具体：

```
Overlapped extent allocation (id=321886, /private/var/db/diagnostics/Persist/…tracev3)
Overlapped extent allocation (id=323230, …/com.apple.transparencyd/httpstorages.sqlite-shm)
Incorrect block count for file Cache.db-wal        (27 instead of 0)
Incorrect number of file hard links
Invalid directory item count                        (2 vs 1 / 7 vs 6 / 82 vs 81)
```
内核日志里每个运行时标记都伴随同一句：
```
hfs: BlockMarkFreeInternal() trying to free unallocated blocks on volume iOSRoot <3062854, 1>
```
块号连续、位于卷尾、都是刚用过不久的块 → **分配位图丢了一次更新**，于是同一批块被分给两个文件，
后释放者看到它是空闲的。

**为什么只有位图丢**。`sweet_ufs` 向 BSD 层报告 512 字节块（`su.secsize = DEV_BSIZE`），
而设备原子块是 `UFS_BLOCK`=4096。于是设备层对每个 512 字节写都要「读 4 KiB → 合并 → 写回」。
HFS 里恰好只有**分配位图**是按 512 字节扇区更新的，其余元数据都是整块读写——所以只有它受损。

**修法**（`0273`）：向 BSD 层报告 4096，使所有写覆盖完整设备块，读-改-写路径消失；
`DKIOCSETBLOCKSIZE` 若请求更小值则打印并拒绝，防止被调用方改回 512。

**判据**：启动 5 分钟后 `BlockMarkFreeInternal` 与 `hfs_mark_inconsistent` 应为 0。

**顺带的两条工程事实**：
1. Apple 公开的 `xnu-8796.101.5` **不含 `bsd/hfs`**；本移植编译的是
   `apple-oss-distributions/hfs` 的 `hfs-627.100.6`（commit `31d5ec2`），由
   `0026-stage-hfs.sh` 拉取，源码可离线审阅；
2. CI 偶发在源码下载阶段失败（`curl: (56) Recv failure`），此时产物为空、编译错误为 0，
   重跑即可，不要误判为补丁问题。

### 14.11 位图与卷头自洽，但少标 1,313 块（2026-11-28 20:15）

**先更正 14.10 的结论**：512→4096 的块大小改动（`0273`）**无效**，已回退。按运行时长归一化后：

| boot | 卷状态 | 标记数 | 时长 | 次/分 |
|---|---|---|---|---|
| 42 | 新卷首启，无修复 | 0 | 1883 s | 0.0 |
| 43 | 同卷二次，无修复 | 14 | 475 s | 1.8 |
| 44 | 新卷首启，有 4096 | 0 | 1273 s | 0.0 |
| 45 | 同卷二次，有 4096 | 31 | 586 s | 3.2 |

**真正的规律不是时长，而是「第几次启动」**：新卷首启跑 21–31 分钟都是 0；同卷二次启动 2 分钟内
即连发标记。所以 `BlockMarkFreeInternal` 是**检测点**，损坏发生在首次启动的分配过程中，当时没有释放
操作，故静默。

**位图对比（离线，不需要开机）**。分配文件（extent = 块 1 起 111 块）在两份镜像中逐位比较：

```
               位图已用     卷头已用     两者是否一致     fsck 真实已用
fixed3         3041117      3041117       一致             —
运行后 dump    3087356      3087356       一致             3088669
```
位图与卷头**完全自洽**，但比真实占用少 1,313 块；出问题的块（3062854–3062856）在两个镜像里都标记
为「未分配」。

**推论**：不是「位图写回丢失」（否则卷头计数会与位图不一致），而是**某条分配路径分配了块却没有置位**
——两条记录同时缺失，所以彼此自洽。这些块对分配器而言仍「空闲」，随后被二次分配，形成 fsck 报的
`Overlapped extent allocation`。

**下一步（插桩，非通读）**：`BlockAllocate` 是正常写路径的统一入口（`FileExtentMapping.c:1072`、
`hfs_catalog.c:2358` 等）。在 `bsd/sweet_hfs/core/VolumeAllocation.c` 里对
`BlockAllocate` 成功返回的块做一次自检（回读位图位），不一致即打印块号与调用者，即可直接定位。
HFS 源码由 `0026-stage-hfs.sh` 铺设到 `bsd/sweet_hfs/`，可以正常打补丁。

### 14.12 真正丢失的是 extent 记录，不是位图（2026-11-28 20:25）

fsck 的两个计数错误指向不同机制：

| 文件 | 目录记录块数 | extent 实际描述 | 含义 |
|---|---|---|---|
| `…/diagnostics/Persist/0000000000000001.tracev3` | 424 | 398 | 目录记录多出 26 块 |
| `Cache.db-wal` | 27 | **0** | 数据写了，extent 记录完全没落盘 |

`HFS+ Private Data` 为空、`temp323737` 已删除，**排除「unlink-but-open 提前释放」**这一假设。

**更正 14.11 的推论**：不是「分配未置位」，而是**文件扩展时 extent 记录（fork 数据 / 溢流 B 树）
的更新丢失**。extent 一丢，这些块就无主；下一次启动把它们当空闲块回收，才出现重叠分配，以及
`BlockMarkFreeInternal` 的「释放未分配块」。

**下一步插桩位置**：`FileExtentMapping.c` 的 `hfs_extendfile` / 溢流 B 树更新路径
（`FileExtentMapNew`、`FileExtentMapReserve`、`InsertExtentRecord`），记录每次 extent 写入的
（startBlock, blockCount, 结果）。判据：若出现「返回成功但记录未见于 B 树」的实例，即可定位。

### 14.13 借款理论被否证（2026-11-28 22:15）

`0275` 的普查（`hfs_sync` 处只读遍历 vnode，统计 `ff_unallocblocks`）与 `0276`
（`HFS_MAX_DEFERED_ALLOC = 0`）同轮验证，结果：

```
SWEET LOAN CENSUS: 0 files, 0 blocks unallocated     ← 补丁确实生效
hfs_mark_inconsistent: 2114                           ← 比修复前更差
```

**借款不是成因。** 延迟分配之所以让损坏看起来「有界」，是因为它把分配批处理成
「每次文件增长一次元数据更新」，而不是「每次写一次」；关掉它等于把 extent 与位图更新
次数放大若干倍，损坏次数随之放大。

**方法论教训（重要）**：脏卷上的计数**不能跨轮比较**。boot 48 起跑时卷已被 boot 47
（279 次标记）损伤，boot 47 又起跑于 boot 45 的损伤之上——每一轮都在更差的基线上加速，
所以 2114 与 279 的对比无意义。**只有干净卷首启的数据可比**（boot 42/44 均为 0）。

已回退 `0276`（`3d0882c`），恢复上游默认。

**下一步应当脱离 HFS，直接测设备层写入完整性**：在 `cache` 分区（可丢弃）上做
「写模式 → 读回 → 逐字节比对」，覆盖 4 KiB 对齐/非对齐、单块/多块、并发与交错写入。
判据：

- 若出现读回不一致 → 缺陷在我们的 PIO 驱动（写未落地、bounce 复用、缺 flush）；
- 若全部一致 → 缺陷在 HFS 的缓冲区使用方式（同一设备块的不同缓冲区并发写、或 extent
  记录写入被覆盖），届时再对 `buf_bwrite` 路径加时序日志。

这条路**不需要整盘回写**，也不依赖 HFS 状态。

### 14.14 日志通道的副作用边界（2026-11-29 00:05）

`0277`（设备层写读自测）引入的**唯一与问题无关的改动**——把日志环从 16 MiB 缩到 15 MiB，
以腾出末尾 1 MiB 作擦写区——直接让日志通道失效：

| 事实 | 说明 |
|---|---|
| 两次启动都出现苹果 logo | 内核正常启动，非早期崩溃 |
| 环内无新标记（最大仍 boot 48） | 日志刷写完全没有发生 |
| 去掉 `sweetio=1` 后仍然无日志 | 与自测函数无关，是环尺寸改动 |

**结论**：日志通道与日志区布局是强耦合的，任何对 `WT86047_LOG_SIZE` / 环布局的改动都可能
静默切断唯一可用的观测手段。已回退 `0277`（`576930e`）。

**后续规则（必须遵守）**：

1. **不得为了腾地方而改动日志环尺寸或布局**；诊断代码需要擦写区时，必须选在日志路径
   完全不会触及的区域，或干脆不用内核自发测试；
2. 设备层自测若重做，优先改为**在 HFS 层做「写文件→读回→比对」**——它同时是真实故障路径，
   且不引入额外区域；
3. 判断「内核是否启动」不能只看有无 fastboot 设备，**苹果 logo 是否出现**是更可靠的一手信号
   （本轮正是这条信息纠正了误判）。
