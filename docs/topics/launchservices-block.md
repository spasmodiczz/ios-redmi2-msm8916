# LaunchServices 阻塞：SpringBoard / lsd 采样与锁归属

> 从旧版 `PROJECT-GUIDE.md` 的 LaunchServices 采样章节拆出，保留原文证据与时间戳。当前状态见根目录 `CHECKPOINT.md`。

---

## 十四、用户栈采样：SpringBoard 到底卡在哪（2026-11-28）

**采样器此前在本树从未工作**：整个 16 MiB 环里 `SMP` 行数为 0（不是「没采到进程」，是线程根本没跑）。
`0262` 把采样改由**日志刷写线程**驱动——它每秒醒一次的可靠性已被日志本身证明——立刻产出结果。

**SpringBoard 的符号化栈（boot 30，两次采样完全一致 → 稳定阻塞，非忙等）**：
```
pc ___ulock_wait + 8
lr __os_unfair_lock_lock_slow + 200
   _LSContextInitCommon(LSContext*, _LSDServiceDomain*, unsigned long, NSError**) + 212
   _LSContextInitWithOptions + 12
   LaunchServices::Database::Context::_get(_LSDServiceDomain*, unsigned long) + 108
   -[LSApplicationRecord _initWithNode:bundleIdentifier:placeholderBehavior:…] + 140
   -[LSApplicationRecord initWithBundleIdentifier:allowPlaceholder:error:] + 52
   -[CCSModuleRepository _queue_filterModuleMetadataByAssociatedBundleAvailability:]_block_invoke + 84
   _BSCollectionFilter + 216
   -[CCSModuleRepository _queue_filterModuleMetadataByAssociatedBundleAvailability:] + 48
```
含义：SpringBoard 初始化控制中心模块仓库 → 检查模块对应 App 是否存在 → 进 LaunchServices
数据库初始化 → **卡在 LSContext 的 unfair lock**。全进程只有 2 个线程，另一个是空闲的
`___workq_kernreturn`/`__pthread_wqthread`，**不是持锁者**。

**这与参考移植的结论不同**：参考记录的是 SpringBoard 阻塞在同步 XPC；本机是 unfair lock。

**工具（可复用）**
- 采样：boot-arg `sweetsample=a,b`；`0262` 在 120 s 起每 120 s 采一次，共 8 次。
- 符号化：`tmp/sym.sh <地址…>`，地址**必须先减 `slide`**（boot 30 是 `0x3a888000`）。
  依赖 `ipsw` 3.1.752（已装 `/usr/local/bin/ipsw`）与只读挂载的 `iOSRoot.img` 共享缓存。
- 注意：从 Windows 侧下载 release 时，`ipsw` 的资产名是 `ipsw_<ver>_linux_x86_64.tar.gz`
  （没有 `linux_amd64`）；WSL 内的 `127.0.0.1` 不是 Windows 的代理，需在 Windows 侧下载。

**下一步**：把 `lsd` 纳入采样（`sweetsample=SpringBoard,backboardd,lsd`），
确认 lsd 是否也阻塞在同一处 —— 若是，问题落在 LaunchServices 数据库本身
（`/private/var/containers`、`/private/var/mobile/Library/...`），而不在 SpringBoard。

### 14.1 密集采样与「没有活线程持锁」（2026-11-28 09:25）

`0263` 把采样节奏变成启动参数（`smpsamp_at/step/count`），本轮用 15 s 起、每 8 s、共 14 次
覆盖 15–119 s。SpringBoard 的时间线（`boot 32`，`[实测]`）：

| 批次 | 线程数 | t0 状态 |
|---|---|---|
| 1–2 | 1 | `mach_msg2_trap`（正常等消息）→ 后为 `…25030` |
| 3–4 | 4 | 仍空闲；**t3 在活跃执行** |
| **5（≈47 s）** | 3 | **转入 `___ulock_wait`，此后 13 次采样再未脱离** |
| 6–14 | 5→2→1 | 一直 `___ulock_wait` |

线程数从 4–5 递减到 1 是**正常**的：那些是工作队列线程，执行完就退出。
批次 3 的 t3 在做的其实是背景清理：
`-[BSUIMappedImageCache removeAllImagesWithCompletion:]` → `NSFileManager removeItemAtPath:`
→ `NSFilesystemItemRemoveOperation main` → `removefile_state_alloc` → `j__calloc`，
**不是持锁者**。

同时点采 `lsd`、`runningboardd`、`backboardd`：全在 `kevent_id`/`mach_msg2_trap`/`__dlock_wait`
——**空闲**。unfair lock 是进程内内存锁，跨进程不可能持有。因此结论是：
**没有任何活着的线程持有那把 LSContext 锁**。

**由此锁定的根因候选（离线核对支持）**：基线镜像里 LaunchServices 所需的用户态数据**全部缺失**
```
缺  mobile/Library/Caches/com.apple.mobile.installation.plist
缺  mobile/Library/MobileInstallation/            （整个目录）
缺  mobile/Library/FrontBoard/
缺  mobile/Library/Caches/com.apple.LaunchServices
缺  installd/Library/MobileInstallation/
```
`/private/var/mobile/Library` 下只有 `AddressBook`、`Caches`、`Preferences` 等空壳。
即 iOS 首次启动应建立的数据结构一个都没有，LaunchServices 只能在空库上**从零重建**；
而重建路径正是它**持锁后重入**（`os_unfair_lock` 非递归）的地方 → 自死锁。
这与「没有活线程持锁」完全自洽（等待者与持有者是同一个线程）。

**下一步动作**：写一份补齐脚手架的镜像并回写 userdata，一次覆盖三件事：
1. `containers/{Bundle,Data/System,Shared/SystemGroup,Temp}`；
2. `mobile/Library/{MobileInstallation,FrontBoard,Caches/com.apple.LaunchServices}`、
   `installd/Library/MobileInstallation` 等目录（按 iOS 的属主/权限）；
3. 迁移抑制：普通域 + **ByHost（大小写两份，UUID `2A9A3CB8-9A63-582D-B863-291B2BD1CC0F`）**。

若补齐后仍卡在同一处，则自死锁假说被推翻，转向「`__ulock_wake` 唤醒丢失」的内核侧排查
（在 `bsd/kern/sys_ulock.c` 加计数与超时检测）。

### 14.2 第 2 轮修复镜像（E 盘重建，2026-11-28 10:06）

**为什么换到 E 盘**：实测 `D:` 顺序写 **86.6 MB/s**、`E:` 顺序写 **1208 MB/s**（NVMe）。
WSL 走 `/mnt/*` 的 9p 通道更慢（img2simg 读 `/mnt/d` 仅 **4.4 MB/s**，14.8 GB 要一小时）。
所以：**所有大文件操作都在 E 盘、用 Windows 原生 I/O 做**，WSL 只做挂载/fsck 这类元数据操作。

**工具（`tmp/img2simg.py`）**：自实现的 raw→sparse。标准 `img2simg` 在本机只能吃 9p 速率，
这个用 29.5 s 转完 14.78 GB（约 500 MB/s）。三个必须记住的格式细节：
- `total_sz` **包含 12 字节 chunk 头**（写成 payload 大小会让 `simg2img` 全盘错位）；
- 单 chunk 块数受 32 位限制，raw 累计上限按**块数**（256 MiB / 4096）算，不能写成字节；
- 一次 `read()` 可能在返回多个整块后又带一个不足块的尾部，按 `len//BLK` 切片会**静默丢掉尾部**，
  必须按块对齐累积 `carry`。
正确性用两种方式验过：小样本经标准 `simg2img` 还原后**逐字节一致**；
成品用 `--verify` 直接与源镜像逐字节比对（14.78 GB / 29.7 s）。

**成品（`E:/ios-rootfs/`）**
| 文件 | 大小 | 说明 |
|---|---|---|
| `fixed2-1128-1003.img` | 14,784,921,600 | raw，fsck `appears to be OK` |
| `fixed2-1128-1003.simg` | 12,406,751,992 | sparse，61 chunks，跳过 2.38 GB 零块 |
| sha256 | `527a679082f6d88d03afa0d8d6407afacaa1835e97d215764ed1e188f9e0fb71` | |

**内容（已逐项复核）**：`containers/{Bundle,Data/System,Shared/SystemGroup,Temp}` `0:0 755`；
`mobile/Library/{MobileInstallation,FrontBoard,Caches/com.apple.LaunchServices,Caches/com.apple.springboard,Preferences/ByHost}` `501:501`；
`installd/Library/MobileInstallation` `33:33 755`；迁移标记三份（普通域 + ByHost 大写/小写）
`501:501 600`，均含 `LastSystemVersion=20H392`。

刷写：`fastboot flash userdata E:/ios-rootfs/fixed2-1128-1003.simg`

### 14.3 第 2 轮修复镜像的实测结果（boot 33，2026-11-28 11:30）

**刷写**：`fixed2-c64.simg`（12.41 GB，197 chunks）→ 实际被 fastboot 按 `max-download-size`
重新分块为 47 块，**47/47 OKAY，总耗时 660 s**。注意 `max-download-size = 0x10000000`（256 MiB），
chunk 的 `total_sz` 若刚好超过它会让 fastboot 走异常路径，保险起见按 64 MiB 打包。
两次失败均为 `Write to device failed (no link)`（USB 会话失效），需物理重插，与镜像无关。

**结果：LS 自死锁仍在，但形态变了**（`[实测]`，`sweetfbsurf`/采样器）
- 面板只有 `lit 813 of 14400`（5.6%），`SWEET FBVIEW` 11 行非空 = 苹果标志，无进度条；
- `exec` 总数 **1056**（此前约 400），`Early boot complete` 出现，说明整体启动更靠前了一步；
- SpringBoard 主线程 t0 **空闲在 `_mach_msg2_trap`**（不再是持锁等待），线程数 1→5→7；
- 阻塞转移到 **t2**：
```
___ulock_wait
  _LSContextInitCommon + 212
  _LSContextInitWithOptions
  LaunchServices::Database::Context::_get
  -[LSApplicationRecord _initWithNode:…]
  -[_LSDBEnumerator countByEnumeratingWithState:objects:count:] + 72
  -[FBApplicationDataStoreRepositoryManager clearExpiredUninstalledApplicationsFromStoreIfNecessary] + 124
  _dispatch_call_block_and_release
```
**同一线程已在 LS 数据库遍历内部，再创建 record 时重入同一把非递归 unfair lock** → 自死锁成立
（不再是「唤醒丢失」）。补齐的 `containers` 与 LS 脚手架**改变了调用入口**（从 CCSModuleRepository
变成 FBApplicationDataStore 的清理 block），但没有消除根因。

**根因方向（`[实测]` 支持）**：`exec installd` = **0**，`mobile_installation` = 0，
`installcoordinationd` = 1。即**应用数据库从未建立**，LS 永远走「空库重建」分支，而该分支会重入锁。

**已排除的一条捷径**：`E:/ios-rootfs/os-apfs.img` 是 **APFS**、且 `SystemVersion` 同为 **20H392**，
可只读挂载（`apfs-fuse -v 0`，数据卷在 `root/private/var`，`private-dir` 因缺执行位不可遍历）。
但其 `mobile/Library` 只有骨架目录、`datamigrator`/`buddy` 为空，**同样没有 LS 数据库与
MobileInstallation**，无法用来补齐。

**下一步的三个方向（需权衡）**
1. **让 installd 先跑起来**：查 launchd 为何不拉起 `com.apple.mobile.installd`
   （Mach service 是否被请求、job 是否因缺少路径/权限未加载）。根因层，成本中等。
2. **绕开触发点**：屏蔽 `FBApplicationDataStoreRepositoryManager` 的清理 block 与
   `CCSModuleRepository` 的可用性过滤。需要向 SpringBoard 注入代码，依赖签名关闭，风险高。
3. **内核侧记录 ulock 现场**：在 `__ulock_wait` 记录锁地址、等待线程与返回值，并统计
   「同一地址永不被 wake」的样本，用于证实自死锁归属。只能证实，不能修复。

### 14.4 ignition 等级与 lsd/backboardd 的实测（2026-11-28 12:45）

**`ignition_level=2` 已试并否决**（`boot 34`，`[实测]`）：
```
libignition: ignition level : 0x2
libignition: ignition blob not available      ← 授权 blob 缺失
launchd: entering ondemand mode               ← 仍进入 ondemand
exiting ondemand: 0 次
WT86047: suppressing critical exit panic for launchd[6] (rv=0x1)
AppleCLCD: 0 次                               ← 显示驱动完全没初始化，屏幕连苹果标志都没有
```
即提高等级只改变了 launchd 的期望，没有带来它需要的 preboot 授权；代价是显示驱动不再初始化。
`build-shim.sh` 已把该值参数化为 `SWEET_IGNITION`（默认 1），**保持 1**。

**关键排除：`lsd` 与 `backboardd` 都健康**（`boot 33`，最后一次采样，`[实测]`）
| 线程 | 状态 | 符号 |
|---|---|---|
| `lsd` t0 / t6 | 空闲 | `__dispatch_kq_poll` |
| `lsd` t1 / t3 | 空闲 | `__dlock_wait`（libdispatch 内部锁，正常） |
| `lsd` t2 | 空闲 | `mach_msg2_trap` |
| `backboardd` t11 | **正在唤醒** | `___ulock_wake ← __os_unfair_lock_unlock_slow` |
| `backboardd` t15 | 线程退出中 | `___bsdthread_terminate ← __pthread_terminate` |

结论：**内核的 ulock 唤醒路径是工作的**（backboardd 正在 wake），`lsd` 也没有被锁住。
所以只剩两种可能，且都在 SpringBoard 进程内：
1. 同一线程重入非递归锁（自死锁）；
2. 持锁线程已终止，锁被泄漏。

**判定手段：`0264`**（在 `ulock_wait2` 阻塞前打印 `pid/tid/addr/val/self/owner_tid`）。
`self=1` → 自重入；`owner_tid=-1` → 锁字无法解析为活线程（泄漏）。上限 120 行。

### 14.5 LS 锁的归属已定：活线程 317 持锁不放（2026-11-28 12:25）

`0264`（全量前 24 行）+ `0265`（按进程名过滤）在 `boot 36` 给出决定性输出：
```
SWEET ULOCK SB pid 26 tid 306 addr 0x1fecfbd04 val 0x1202 self 0 owner_tid 317   ← 连续 3 次
```
三条同时成立，排除了此前两个候选：
1. **不是自死锁**（`self 0`）；
2. **不是锁泄漏**（owner 解析到**活线程 317**，不是 `-1`）；
3. 锁字 `0x1202` 三次完全相同 → **317 持锁后一直没有释放**。

所以真正的阻塞点是 **317 号线程**：它持有 LS 上下文锁，自己却卡在别处。
这与此前参考手记里「SpringBoard 阻塞在同步 XPC」的描述在机制上相容——很可能是 317 持锁后
发起同步调用（如对 `lsd` 的 XPC）等不到回复。

**判定工具补充**：`0264` 的前 24 行配额在启动最初几秒就被 launchd 自己的锁用光（24 行全部
`self 0`、owner 均可解析，属正常竞争）；`0265` 改为读 `p->p_comm` 过滤（不加锁，因为探针运行在
ulock 哈希锁内），SpringBoard 上限 400 行，其他进程只记两种异常形态。

**下一步（`0266`）**：采样器输出加入线程 id（`SMP <name> tN tid <tid> pc …`），
这样 ulock 报出的 `owner_tid 317` 能直接对上采样行，读出 317 的 pc/lr/bt。

### 14.6 自动重启失败的原因：平台没有复位路径（2026-11-28 14:05）

`boot 37` 之后加了 `sweetreboot=200`，运行到 200 秒时内核确实进入关机流程，但 30 秒后 panic：
```
SWEET EARLY PANIC: Halt/Restart Timeout @PlatformExpert.cpp:884
```
`IOPlatformExpert.cpp` 的 `PEHaltRestartInternal()` 会先装一个 `halt_restart_timeout`（默认 30 s，
可用 boot-arg 覆盖）的定时器，再请求平台复位；`SweetPlatformExpert`（`0016`）**没有重写
`haltRestart`**，于是没有任何复位动作，定时器到期即 panic。对一个没有复位通路的平台，这是正确行为。

**结论：重启不是这里该追求的目标**。真正需要的是「断电前把 HFSX 卷的写入静止」。所以 `0269`
把 `sweetreboot` 改为 `sweetsync=<秒>`：到点打印标记 → 调 `sync(2)` 的内核实现
`sync((struct proc *)NULL, NULL, NULL)`（与 `kern_shutdown.c` 同一写法）→ 再打印标记。
没有复位、没有 panic、没有超时，标记行明确说明何时可以安全断电。

**遗留可选项**：若确实需要自动重启（例如想省掉每次按键），要么给 `SweetPlatformExpert` 实现真实
`haltRestart`（msm8916 需确认 PSHOLD / `restart` syscon 的物理地址，属猜测性改动，需实机验证），
要么向 `/misc` 分区写 BCB 的 `boot-fastboot` 命令让 LK 直接进 fastboot。两者都排在「让系统能起来」之后。

### 14.7 容器属主修正：LS 死锁离开主线程（boot 42，2026-11-28 16:30）

**导出实测**（`adb exec-out dd`，14.9 GB；注意 `adb shell dd` 会因 pty 换行翻译而损坏，
文件比分区大 54 MB，必须用 `exec-out`）：
```
fsck.hfsplus -n : The volume iOSRoot was found corrupt（496568 vs 500480）
containers/Bundle/Application : 0 项，root:root
containers/Data/Application   : 0 项，root:root     ← 真机应为 mobile
Caches/com.apple.LaunchServices : 空，无任何 csstore
installd/Library/MobileInstallation : 仅 LastBuildInfo.plist（记录系统版本 20H392），无应用数据库
```

**修法**（`tmp/prep-fixed4.sh`，唯一变量）：`containers/Data/Application` 改为 `501:501`，
新建 `mobile/Library/MobileInstallation`（501:501），`Bundle/Application` 保持 root（与真机一致）。

**结果（boot 42，5 分钟短跑）**：
```
exec 626 / xpcproxy 305 / hfs_mark_inconsistent 0 / SWEET SYNC 300 s OK
t0（主线程）：12 个批次全部停在 0x1c2611030 = _mach_msg2_trap（运行循环空闲）
tid 496：0x1c2611ad0 ← lr 0x18db38908(__dlock_wait)，libdispatch 空闲线程，非死锁
SpringBoard 线程数 3–5（此前是 2，且主线程卡在 LS）
```
**结论：主线程不再被 LS 上下文锁阻塞**。boot 39/40 时 t0 直接停在
`_LSContextInitCommon → ___ulock_wait`；现在改为运行循环空闲。属主假设得到支持。

**当前残留阻塞**：SpringBoard 只有 3 个线程、主线程空闲等消息，面板仍只有启动 logo
（`lit 813 of 14400`）。其余服务同样空闲（`runningboardd` 6 线程全空闲、`backboardd` 18 线程、
`lsd` 7 线程）。`exec frontboard = 0`、`installd = 0`、`assertiond = 0`。
即 SpringBoard 停在启动序列里**等待某个同步调用返回**，不再是被锁阻塞。

**取环工具**：`tmp/pull-ring-robust.sh` —— 分段 1 MiB + 每段独立重试。此前一次性 16 MiB
传输经常中途 `no devices/emulators found`，导致短读、分析到旧数据，已多次误判。

### 14.8 接续入口

自本轮起，开工先读仓库根的 `CHECKPOINT.md`：它是一页式现状（当前卡点、已排除路径、
标准实验流程、工具清单），细节仍在本文件与 `DOC-console-log.md`。

### 14.9 属主修正只在首启有效（boot 42 vs boot 43，2026-11-28 17:30）

同一份 `fixed3` 镜像连续两次启动，结果不同：

| 启动 | 主线程状态 | 卷损坏标记 |
|---|---|---|
| **boot 42**（刷入后第一次） | 12 个批次全部 `_mach_msg2_trap`（运行循环空闲） | 0 |
| **boot 43**（第二次） | t0（tid 211）停在 `___ulock_wait`，栈为 `_LSContextInitCommon → Context::_get → LSApplicationRecord → CCSModuleRepository 过滤` | 14 |

结论：**容器属主修正只解除了首次启动的阻塞**，第二次启动又回到同一个 LS 锁死锁，且
`hfs_mark_inconsistent` 同时回归。合理推断是「首启时 LS 库里没有内容可枚举，过滤器被跳过；
第二次启动库里已有首启写入的状态，过滤器真正开始枚举，于是走到泄漏锁的那条路径」。
待 `userdata-dump-1128b.img` 核对：若 `Caches/com.apple.LaunchServices` 已出现 csstore，
该推断成立。

**同时修正两处工具缺陷**：
1. `tmp/pull-loop.sh` 改用 `tmp/pull-ring-robust.sh` 分段取环（此前 16 MiB 一次性传输经常短读，
   本轮又出现 8 MB 短读）；
2. IPC 探针（`0270`/`0271`）的 2500 行额度在启动最初几秒被 **launchd 自己（`pid 2 -> 2`）**的
   回复刷满，SpringBoard 的窗口完全没覆盖到。`0272` 改为要求收发双方 pid 均 ≥ 16，额度提到 3500。

