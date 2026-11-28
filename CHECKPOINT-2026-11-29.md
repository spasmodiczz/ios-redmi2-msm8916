# CHECKPOINT 2026-11-29 00:10 — HFS 写入路径与 LS 阻塞的完整交接

> 这一页是**当晚（11-28 19:00 → 11-29 00:10）全部工作**的交接文档。
> 开工顺序：先读本页 → 再读 `CHECKPOINT.md`（架构与阶段划分）→ 需要细节时查 `PROJECT-GUIDE.md` §14。
> 目标：把「卷一致性」这条线的所有证据、否证、工具陷阱带到下一次，不必重新踩一遍。

---

## 1. 一句话现状

系统能启动、能画苹果 logo、能挂 HFS+ 根卷可写、`launchd` 拉起全部服务；
**SpringBoard 主线程停在 `_LSCopyServerStore → _LSContextInitCommon` 等 `lsd` 的同步 XPC 回复**。
与此同时，**根卷在运行期被标记为不一致**（`hfs_mark_inconsistent`），这是当晚主要攻关对象，
也是怀疑导致 LS 工作线程持锁死亡的上游原因。

**当晚净结果**：否证了 3 条关于卷损坏的假设，把问题收敛到「extent/位图更新在高频写时丢失」；
LS 阻塞的**外部同类项目记录**找到了 4 份，其中一份给出 11 分钟才出锁屏、一份给出具体 NOP 修复点。

---

## 2. 仓库与路径

| 项 | 值 |
|---|---|
| 工作目录 | `D:/01_手机与刷机/红米2` |
| 文档仓库 | `ios-port/`（本地 git，`PROJECT-GUIDE.md`、`CHECKPOINT.md`、本文件） |
| 补丁仓库 | `ios-port/ios-santoni/`（推到 GitHub `spasmodiczz/ios-redmi2-msm8916`） |
| 补丁目录 | `ios-port/ios-santoni/xnu/patches/`（编号即套用顺序，当前最大 0276） |
| HFS 源码 | `D:/01_手机与刷机/红米2/hfs-src/hfs`（`apple-oss-distributions/hfs` @ `31d5ec2`，即 hfs-627.100.6） |
| 本地基线源码 | `D:/01_手机与刷机/红米2/xnu135/src`（**xnu-8796.141.3**，与 CI 一致；旧的 `ios-port/upstream/` 是 8796.101.5，**不可用于生成补丁**） |
| CI | GitHub Actions，`push` 仅由 `xnu/patches/**` 与 `.github/workflows/xnu.yml` 触发 |
| 产物 | `artifacts` 分支：`build.log.gz` + `kernel.development.wt86047` |
| 镜像 | `E:/ios-rootfs/fixed3-1128-1551.simg`（干净卷，回写用）、`E:/ios-rootfs/userdata-dump-1128c.img`（整盘 dump） |

---

## 3. 硬件与启动事实（已验证）

- 可见 framebuffer：`0x831FA400`，照片里可见区 720×320，整幅 1200×1600。
- 4×A53 无 PSCI，只有 cpu0 可跑；`ml_set_max_cpus()` 不要在 `arm_init()` 前调用（要拿 `lck_mtx_lock`）。
- **无软重启**：`haltRestart` 返回 `ENOTSUP`；任何「重启」都等于断电。
- **断电流程**：长按电源 10–15 秒 → 「音量下 + 电源」进 fastboot。
- **启动**：`adb reboot bootloader`（TWRP 下）→ `fastboot boot build/wt86047/shim/out/shim-boot.img`。
- **判断内核是否启动：看是否出现苹果 logo**。`fastboot devices` 为空只说明「不是 fastboot 模式」，
  设备黑屏断电时同样为空——本轮曾因此误判为「运行中」。

### 日志通道（唯一可靠的观测手段）

- 位置：`system` 分区开头 **32769 扇区 = 1 头 + 16 MiB 环**（v2，补丁 `0253`）。
- 取法：`--rd-emmc-ro-log` 出包（`rd=emmcroot0 sweetlog=1`）→ 启动 → 断电 → TWRP →
  `tools/sweet-log-pull.sh` → `sweet-log.py --list/--boot N`。
- 自动化：`tmp/pull-loop.sh <轮次> <标签>`（等 fastboot → 启 TWRP → 分段取环 → 分析）。
- **不可改动环尺寸/布局**（见 §8）。

---

## 4. 出包与实验的标准命令

```bash
# 出包（带采样 + 300 秒刷盘；需要自测时再加 sweetio=1）
MSYS_NO_PATHCONV=1 wsl -d Ubuntu-26.04 -- bash -lc "cd '/mnt/d/01_手机与刷机/红米2/ios-port' && \
  SWEET_FB_NATIVE=0 PERSISTLOG=1 \
  SWEET_CMDLINE_EXTRA='sweetemu=3 sweetfbview=6 sweetfbsurf=1 \
    sweetsample=SpringBoard,backboardd,lsd,containermanage,runningboardd \
    smpsamp_at=20 smpsamp_step=20 smpsamp_count=12 sweetsync=300' \
  bash scripts/build-shim.sh '<kernel 路径>' --rd-emmc"
```

- `sweetsync=<秒>`：到点执行一次 `sync(2)`，随后继续运行——**不是**「刷完即安全」，见 §6.4。
- `smpsamp_*`：采样 SpringBoard/backboardd/lsd 等线程的 pc 与 lr（`SMP ---` 分段输出）。

---

## 5. 架构事实（当晚确认）

1. **HFS 是内建的**，不是 kext：`0026-stage-hfs.sh` 把 `apple-oss-distributions/hfs`（`31d5ec2`）
   铺到 `bsd/sweet_hfs/`，再由 `0026` 加入 `conf/files`。Apple 公开的 `xnu-8796.101.5` **不含 `bsd/hfs`**。
2. 根卷挂载路径会打印：`hfs_mounthfsplus: SWEET: mounting dirty non-journaled root read-write`。
3. **`fsck` 从未运行**（boot 45 统计：`exec fsck = 0`、`fsck_hfs = 0`）。
4. 存储：eMMC 经 `wt86047_sdhci.c`；另有 `sweet_ufs.c`（UFS 路径）。日志与根卷都在前者。
5. 卷：HFSX、**非日志**、块大小 4096、3609600 块、分配文件在块 1 起 111 块。

---

## 6. 卷一致性问题：完整证据链

### 6.1 症状

运行期内核日志：

```
hfs: BlockMarkFreeInternal() trying to free unallocated blocks on volume iOSRoot <3062854, 1>
hfs_mark_inconsistent: Runtime corruption detected on iOSRoot, fsck will be forced on next mount.
```

对 dump 跑 `fsck.hfsplus -n`：

```
Overlapped extent allocation (id=321886, /private/var/db/diagnostics/Persist/…tracev3)
Incorrect block count for file Cache.db-wal        (27 instead of 0)
Incorrect block count for file …tracev3            (398 instead of 424)
Incorrect number of file hard links
Invalid directory item count                        (2 vs 1 / 7 vs 6 / 82 vs 81 / 5 vs 3)
```

### 6.2 位图与卷头自洽，但少标 1,313 块

| 镜像 | 位图已用 | 卷头已用 | 自洽 | fsck 真实已用 |
|---|---|---|---|---|
| fixed3（干净） | 3,041,117 | 3,041,117 | 是 | — |
| 运行后 dump | 3,087,356 | 3,087,356 | 是 | 3,088,669 |

两条独立记录同时缺失 1,313 块 ⇒ **不是写回丢失**，而是「分配了但没留下归属记录」。
报错涉及的块（3062854–3062856）在两个镜像里都标记为「未分配」。

### 6.3 已否证的三条假设（**不要重做**）

| 假设 | 补丁 | 做法 | 结果 |
|---|---|---|---|
| 512 字节块导致读-改-写丢更新 | `0273` | 向 BSD 层报告 4096 | 无效（1.8 → 3.2 次/分），已删 |
| 文件关闭时兑现延迟分配借款 | `0274` | `hfs_vnop_close` 里调 `ExtendFileC(…,0,…)` | **有害**（279 次），已删 |
| 关闭延迟分配可消除借款 | `0276` | `HFS_MAX_DEFERED_ALLOC = 0` | **有害**（2114 次），普查显示 0 借款，已删 |
| 设备写入不落地 | `0277` | 设备层写读自测 | **不可用**：改小日志环导致日志通道失效，已删 |

### 6.4 关键规律：损坏在首启静默写入，二次启动才被发现

| boot | 条件 | 标记数 | 时长 | 次/分 |
|---|---|---|---|---|
| 42 | 新卷首启 | 0 | 1883 s | 0.0 |
| 43 | 同卷二次 | 14 | 475 s | 1.8 |
| 44 | 新卷首启（带 4096 补丁） | 0 | 1273 s | 0.0 |
| 45 | 同卷二次 | 31 | 586 s | 3.2 |
| 47 | 同卷三次 | 279 | ~300 s | ~56 |
| 48 | 同卷四次 | 2114 | ~300 s | ~420 |

**脏卷上的计数不可跨轮比较**：每一轮都在更差的基线上加速。**只有干净卷首启的数据可比**（boot 42/44 均为 0）。

### 6.5 当前最佳解释（未经直接验证）

`ExtendFileC()` 的 `kEFDeferMask` 分支只登记 `ff_unallocblocks`、`c_blocks`（内存，标 `C_MINOR_MOD`），
**不置位、不建 extent**；兑现只发生在「下次写该文件」（`hfs_readwrite.c:3482`），
`hfs_sync`/unmount **没有兑现点**（子代理枚举了全部 `ff_unallocblocks` 引用点确认）。

断电留下的是「目录记录块数 > extent 描述块数」（`Cache.db-wal` 27 vs 0 正是此形态）。
但**关闭借款（0276）后损坏更严重**，说明真正的丢失点在高频 extent/位图更新时，
延迟分配只是把更新次数压低、从而掩盖了它。这与「记账在多次更新中丢一次」的形态一致。

---

## 7. LS 阻塞：外部同类项目记录（GitHub API 检索所得）

均在 **xnu-8796 + sweet_hfs 同谱系**，非 Apple 官方：

| 项目 | 记录 | 对我们的意义 |
|---|---|---|
| `akshaynexus/OneiOS` | 「lsd 跑 11 分钟、CPU 65–120%（首次注册应用），SpringBoard 主线程等 LaunchServices 数据库锁；**第 11 分钟锁屏出现**」 | **我们的 5 分钟窗口可能根本不够** |
| `Osilvfe/UniXNU-fairlady` | lsd 并非空闲，卡在 **数据库 seeding group 的无限等待**（`_LSDatabaseGetSeedingGroup` + `dispatch_group_wait`） | 解释「lsd 线程停在 ulock_wait 却无 CPU 占用」 |
| `lky005/ruby-ios-bringup` | lsd 两条线程经 **libMobileGestalt** 互等（`MIInstallationIdentity ← InstalledContentLibrary`）；把该 MG 调用改 NOP 后 **58 秒进锁屏** | 若确认同一路径，可直接参照 |
| `dipa-studio/ios-sweet` | 独立撞上同一 HFS 损坏，结论是「上 journaling」或「每次干净重刷」 | 与我们的处境一致，无第三条捷径 |

**我当晚的一个错误结论已更正**：csstore 的正确位置是
`private/var/mobile/Containers/Data/InternalDaemon/*/Library/Caches/*com.apple.LaunchServices-*.csstore`
（深度 8），我用 `find -maxdepth 7` 漏掉了它，「卷上完全没有 csstore」的说法不成立。

代码级事实（`search_code` 命中）：`__LAUNCH_SERVICES_WAS_ASKED_TO_PERFORM_BLOCKING_IO_ON_THE_MAIN_QUEUE__`
本身是**诊断包装**，出现它意味着代码正走「数据库 reseed/等待」分支。

---

## 8. 工具与陷阱（今晚踩过的，逐条记住）

### CI

1. **`push` 只认 `xnu/patches/**` 与 `.github/workflows/xnu.yml`**；空提交不触发。需要重建时改 `xnu/patches/NOTES.md`。
2. 判成功看 **`编译错误: 0` 与 `构建完成标记: True`** 同时成立；看 `conclusion`。
3. **瞬时失败**（与补丁无关，重跑即可）：
   - `curl: (56) Recv failure`（拉 xnu 源码）
   - `0020-stage-bearssl.sh` → `bearssl.org` 502
   - `0026-stage-hfs.sh` → hfs 拉取失败
4. **产物为空 + 编译错误 0** 也可能是**打包/发布**失败：
   `Package build tree` 曾因生成名为 `lib*.members.txt` 的文件（`KDKs/*/lib*.a` 无匹配时字面量）被拒；
   `Publish` 失败时 **artifacts 分支不更新，`build.log.gz` 是上一轮的**——必须先看 job steps 再读日志（我因此误读一次）。
5. 构建约 10–15 分钟；整盘回写约 11 分钟。

### 补丁生成

6. 本地基线必须是 **xnu-8796.141.3**（`xnu135/src`）＋ 铺 HFS ＋ **按编号套用全部补丁**；
   在 8796.101.5 上会有 30+ 个补丁套不上。
7. 已知 3 个「仅本地失败」：`0031`、`0041`、`0275`（CI 中均成功），生成补丁时可容忍。
8. **补丁必须先转 LF 再 `git apply`**；用 `read_text()` 读源文件会把 CRLF 归一化，导致 diff 变成「整个文件全改」。
   涉及 CRLF 文件时用字节读写，并让锚点按实际行尾构造。
9. 生成后必须 `check_patch.py` ＋ `git apply --check`，并**读回改动区域**（曾有 `int` 与函数签名被插断）。

### 内核代码

10. **内核栈 16 KiB**：函数内不得放大数组。曾用两个 16 KiB 局部数组，直接崩机退回 fastboot。改 `static`。
11. **不得改动日志环尺寸/布局**：把 16 MiB 改 15 MiB 后，内核照常启动（有 logo）但**日志一条不写**，
    与自测函数无关（去掉 `sweetio=1` 仍无日志）。
12. 设备层自测若重做：**不要借用日志区**。优先改为 HFS 层「写文件→读回→比对」，它同时是真实故障路径。

### 观测

13. **截屏读不了文字**（720×320 帧缓冲嵌在 1200×1600 照片里；本机无 PIL/ImageMagick/ffmpeg）。
    截屏只能判断「画面是否变化」，文字必须走日志环。
14. `remind` 用位置参数；`-Title/-Message` 会在控制台回显乱码（通知本身正常）。

---

## 9. 实验操作规范（下次照此执行）

1. **单变量**：一轮只改一处，先 `git rm` / 新增一个补丁，避免叠加。
2. **干净基线**：跨轮比较只能用「干净卷首启」；脏卷上的标记数只能做定性判断。
3. **判据写在前面**：本轮看哪个数字、期望值、若不成立说明什么。
4. **先只读后写**：能用只读普查回答的，不要先改代码（`0275` 就是成功范例）。
5. **改动面最小化**：不要为了测试方便去动与本问题无关的通路（本轮三次失误的共性）。

---

## 10. 待办（按优先级）

1. **验证回退**：启动 `576930e` 构建（已回退 `0277`，环恢复 16 MiB），确认环内出现 boot 49、日志恢复。
2. **延长运行窗口**：A 修好后（或至少旧卷上），把实验从 5 分钟延长到 **12–15 分钟**，
   观察 LS 是否自行放行（OneiOS 记录为 11 分钟）。这是**成本最低、信息量最高**的一步。
3. **符号化 lsd 等待线程**：确认是否停在 `dispatch_group_wait`/`_dispatch_semaphore_wait_slow`；
   现有采样已能给出 pc/lr，只需逐个 unslide 后比对符号。
4. **检查 csstore 真实路径**（见 §7），确认数据库是否已种子化。
5. **卷一致性的下一步（二选一）**：
   - (a) 在 HFS 层做「写文件→读回→比对」，区分「驱动丢写」与「HFS 缓冲区覆盖」；
   - (b) 对 `buf_bwrite` 加「同一设备块被哪些缓冲区写过」的时序记录，抓覆盖者。
   两者都以**不触碰日志区**为前提。
6. **长期**：非日志卷在断电场景下不可靠是设计事实；长期解法是 journaling（工作量大）
   或接受「每轮从干净卷起跑」（eMMC 磨损，用户已明确反对作为常规手段）。

---

## 11. 补丁索引（当前有效）

| 编号 | 作用 |
|---|---|
| `0253` | 日志 v2：system 分区 32769 扇区（1 头 + 16 MiB 环） |
| `0267` | 每秒 tick（采样、`sweetsync` 触发点） |
| `0269` | `sweetsync=<秒>`：到点一次 `sync(2)` |
| `0270`–`0272` | IPC 回复跟踪（`SWEET IPC R <from> -> <to> id <n>`） |
| `0275` | 借款普查：`hfs_sync` 处只读遍历 vnode，打印 `SWEET LOAN CENSUS` |
| 已删 | `0273`（4096 块大小）、`0274`（close 兑现）、`0276`（关闭延迟分配）、`0277`（设备自测） |

---

## 12. 一句话结论给下一次的自己

**卷损坏这条线：三条假设已被干净否证，问题收敛到「高频 extent/位图更新丢一次」，
且脏卷上的计数不可用；下一次不要再从文件系统内部猜，先做「写文件→读回」这一层验证，
并先把 LS 的运行时间放到 11 分钟以上再看结论。**
