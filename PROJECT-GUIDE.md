# wt86047（Redmi 2 / MSM8916）XNU 移植 — 项目手册

> 面向接手者，只记录**稳定的用法、事实与索引**。
> 当前状态、卡点、下一步不在本文件，见根目录 `CHECKPOINT.md`。
> 证据与时间线见 `docs/topics/`，历史报告见 `docs/archive/`，外部资料 `ref/` 只读。

最后更新：2026-11-29

---

## 一、目标与文档层级

目标：把 XNU（`xnu-8796.101.5` 起步，当前补丁基线 `xnu-8796.141.3`）移植到 Redmi 2（wt86047 / MSM8916 / 4×Cortex-A53），并启动 iPhone X（`iPhone10,3`）iOS 16.7.16（20H392）的原始用户态。

| 层级 | 文件 | 职责 |
|---|---|---|
| 行为规则 | `AGENTS.md` | AI 与协作方的工作约束 |
| 当前状态 | `CHECKPOINT.md` | **唯一**的当前卡点、待办、下一步 |
| 稳定手册 | 本文件 `PROJECT-GUIDE.md` | 命令、路径、稳定事实、排障索引 |
| 专题证据 | `docs/topics/*.md` | 按主题归档的实测证据与时间线 |
| 定点快照 | `docs/handoffs/*.md` | 某次交接的完整原文，只读 |
| 历史归档 | `docs/archive/*.md` | 早期报告与旧 checkpoint，只读 |
| 外部资料 | `ref/*.md` | 其他项目文档，只读，不属于本项目事实源 |

**写入纪律**：时间线证据不要写回本文件；稳定事实不要写进 `CHECKPOINT.md`；新专题先问，不要新建 `CHECKPOINT-*` 或 `REPORT-*`。

---

## 二、实际目录与路径

| 路径 | 作用 | 是否入库 / 权限 |
|---|---|---|
| `D:/01_手机与刷机/红米2/ios-port/` | 文档、脚本、shim、产物的工作区根 | 部分 |
| `ios-santoni/` | 补丁与工具的独立 git 仓库（fork 自 console-ramoops/ios-santoni） | 是；补丁真源 |
| `ios-santoni/xnu/patches/` | 补丁真源，四位编号即套用顺序 | 是；只在这里改补丁 |
| `D:/01_手机与刷机/红米2/xnu135/src` | 本地补丁基线，**xnu-8796.141.3**（与 CI 一致） | 否；铺 HFS 后套补丁用 |
| `D:/01_手机与刷机/红米2/hfs-src/hfs` | Apple HFS（`31d5ec2` / hfs-627.100.6） | 否 |
| `ios-port/upstream/xnu-xnu-8796.101.5/` | 旧基线，**不可用于生成新补丁** | 否；只读 |
| `build/wt86047/shim/` | shim 构建产物（`out/shim-boot.img`） | 否 |
| `build/wt86047/tools/` | 构建与解码工具（`mkiosroot.sh`、`check_patch.py` 等） | 否 |
| `ci-output/kernel-out<N>/` | 每次 CI 取回的内核，N 递增用于回溯；顶层只留最新 3 个 | 否（gitignore） |
| `log-output/console/` | 真机控制台日志样本（已解码 `.txt`、原始 `.bin`） | 否（gitignore） |
| `log-output/flash/` | `flash-logged.sh` 的写入动作日志 | 否（gitignore） |
| `boot/shim/`、`boot/platform/` | 启动镜像：shim 包；lk2nd / TWRP / 官方 boot | 否（gitignore） |
| `scripts/` | 长期工具：`build-shim.sh`、`mkroot.sh`、`dryrun-patch.sh` 等 | 是 |
| `scripts/_*.py` | 一次性历史脚本，非长期工具 | 是；不照抄 |
| `docs/topics/` | 专题证据 | 是；只读归档 |
| `docs/handoffs/` | 定点交接快照 | 是；只读 |
| `docs/archive/` | 早期报告与旧 checkpoint | 是；只读 |
| `ref/` | 外部项目资料 | 是；只读，非本项目事实源 |
| `D:/01_手机与刷机/红米2/tmp/` | 一次性脚本与截图，**不在本仓库** | 否 |
| `E:/ios-rootfs/` | 镜像产物：`rootfs/ userdata/ dtb/ log/ dmg/ archive/ tool/`（约 134 GB） | 否 |

---

## 三、核心命令

### 3.1 打启动镜像：`scripts/build-shim.sh`

```bash
bash scripts/build-shim.sh <kernel 绝对路径> [档位]
```

| 档位 | cmdline | 用途 |
|---|---|---|
| `--rd-emmc-ro` | `rd=emmcroot0` | 真正零写入，**不产生日志** |
| `--rd-emmc-ro-log` | 追加 `sweetlog=1` | 根只读 + 写 `system` 分区日志（调试用） |
| `--rd-emmc` | `emmcrw=1 rootrw=1` | 可写根，HFSX 下已知会自我损坏，实验限定 5 分钟 |

产物固定为 `build/wt86047/shim/out/shim-boot.img`。

```bash
fastboot boot  build/wt86047/shim/out/shim-boot.img      # 临时启动，首选
fastboot flash boot build/wt86047/shim/out/shim-boot.img # 常规验证，仅 boot 分区
fastboot flash boot ../boot.img                          # 回到 Android
```

试新内核优先 `boot`；常规验证 `flash boot` 已获用户授权。写 `userdata` / `system` 或 `erase` 必须单独确认；**禁止 `fastboot erase system`**（日志环在那里）。`fastboot boot <img>` 要求纯 ASCII 路径。

### 3.2 建根文件系统

包装脚本是 `scripts/mkroot.sh`，它调用 `build/wt86047/tools/mkiosroot.sh`。要点：

- `MAX_MIB` 默认 14100（分区 14,254 MiB，留余量）
- 必须 `NOJOURNAL=1`；带日志时 Linux `fsck` 恒报 `invalid primary VHB at 2 result 35`
- 脚本是 CRLF，转 LF 副本运行
- 硬链接 sysos 的共享缓存到 `System/Library/Caches/com.apple.dyld/`
- 自检核对文件数 179,359、`fsck appears to be OK`、dyld cache 存在

### 3.3 补丁验证三件套（每次改补丁必做）

```bash
python3 build/wt86047/tools/check_patch.py <patch>
bash scripts/dryrun-patch.sh <绝对路径> [前置补丁...]
# 用 git apply --include=<file> 按序套用所有改过该文件的前置补丁，重建真基线后再校验
```

- 基线必须是 `xnu135/src`（8796.141.3）+ 铺 HFS + 按编号套用全部补丁；用 8796.101.5 会有 30+ 补丁套不上。
- 补丁文件 CRLF、源码 LF；`git apply` 前先 `sed 's/\r$//'`，用字节读写避免 diff 变整文件。
- `patch` 会因权限位整体拒收，不用它。
- 生成后必须读回改动区域；新增行行首要写 `+`。
- `llvm-mc` 判指令合法性必须带 `-mattr=+crypto`。

### 3.4 日志通道（调试主力，详见 `DOC-console-log.md`）

```bash
bash scripts/build-shim.sh <kernel> --rd-emmc-ro-log
fastboot boot build/wt86047/shim/out/shim-boot.img
# 断电 → 音量下+电源进 fastboot → boot TWRP
sh ios-santoni/tools/sweet-log-pull.sh log-output/console/xxx.txt
python3 ios-santoni/tools/sweet-log.py log-output/console/xxx.txt.bin --list
python3 ios-santoni/tools/sweet-log.py log-output/console/xxx.txt.bin out.txt --boot N
```

- 环 16 MiB，在 `system` 分区开头 32769 扇区，跨启动累计，不碰 HFS 根。
- 头 v2 60 字节，`total` 只增不减，边界行 `=== WT86047LOG boot N`。
- 取回必须进 recovery（XNU 阶段无 adb）。**不得改动环尺寸或布局**。

### 3.5 诊断探针

| 补丁 | 输出 | 用途 |
|---|---|---|
| `0240` | `sweet_early_fixed(line, str)` | 底部 32 px、永不滚动的 2 行带 |
| `0244` | `SWEET SIGILL #n ...` | 用户态非法指令取证 |
| `0246` | `SRE=` / `SRP=` | 共享区域失败码与页移 |
| `0247` | `B0=` / `B1=` | 区域实际基址，判断 slide |
| `0252` | `SWEET CACHE FIRST @0x...` | 回读映射内容 |
| `0262` | `SMP ---` | 由日志刷写线程驱动的线程采样 |
| `0264` | `ulock_wait2` 阻塞详情 | 锁持有者判定 |
| `0270`–`0272` | `SWEET IPC R <from> -> <to> id <n>` | IPC 回复跟踪 |
| `0275` | `SWEET LOAN CENSUS` | 借款只读普查 |

固定带只有 2 行，多探针会互相覆盖。

### 3.6 主机侧一次性脚本（父目录 `tmp/`）

`extract_apfs.py`、`build-rootfs.sh`、`table25.py` / `slide-fix.py`、`which-image.py`、`scan-all.py`、`pc-in-gap.py`、`pull-loop.sh`、`pull-ring-robust.sh`、`prep-fixed4.sh`。这些脚本不在 git 中，重要逻辑应固化到 `scripts/`。

---

## 四、工具链与环境

| 组件 | 要点 |
|---|---|
| WSL | Ubuntu 26.04；`/tmp` 是 tmpfs，产物写 `/opt/work` |
| WSL 内核 | `linux-msft-wsl-6.6.87.2` + `CONFIG_HFSPLUS_FS=y`；`arch/x86/Makefile` 加 `REALMODE_CFLAGS += -std=gnu11` |
| `.wslconfig` | `kernel=E:\WSL\bzImage-hfsplus-6.6.87.2` |
| apfs-fuse | `-DCMAKE_POLICY_VERSION_MINIMUM=3.5`；GCC 15 加 `-include cstdint -include cstring` |
| adb / fastboot | Windows 侧 `adb 1.0.41`；recovery 下 `adb devices` 显示 `recovery` |
| 代理 | Windows `http://127.0.0.1:7897`；WSL `172.30.224.1:7897` |
| GitHub | SSH 22 不通，走 `ssh.github.com:443`；artifacts 用 HTTPS + 代理 |

---

## 五、镜像链路（实测数据，勿重测）

| 项 | 值 |
|---|---|
| IPSW | `iPhone10,3,iPhone10,6_16.7.16_20H392_Restore.ipsw`，6,171,035,648 B |
| BuildManifest | `087-86698`=OS；`087-86593`=Cryptex1,SystemOS；`087-86715`=Cryptex1,AppOS |
| OS dmg | 4,730,814,044 B（zip 内 stored） |
| APFS 整盘 | 5,635,047,424 B，GPT + 单 `Apple_APFS` |
| 三个卷 | os 7,569 MiB / 179,359 文件；sysos 3,204 MiB；appos 7 MiB |
| 共享缓存 | 42 子缓存 + 主文件（384 KB = 总头 + 子缓存表） |
| `userdata` | 14,946,303,488 B = 14,254 MiB |
| `system` | 100 MiB，前 16 MiB 被日志环占用 |
| 根镜像 | `E:/ios-rootfs/iOSRoot.img`，14,784,921,600 B，journal=off |
| sha256 | `f4b2a072…b5221b9` |
| 刷入 | `fastboot -S 256M flash userdata`，47 个稀疏块 |

---

## 六、补丁体系

- 位置：`ios-santoni/xnu/patches/NNNN-<slug>.patch`，CI 按字典序套用。
- 编号有重复：`0082/0084/0085/0093/0094/0095/0097/0098` 各两个（`topaz-*` 与 `wt86047-*`），目前目标文件不重叠。
- 守卫宏：`ARM64_BOARD_CONFIG_WT86047`，新补丁一律包住。
- CI 只认 `xnu/patches/**` 与 `.github/workflows/xnu.yml` 的 push；空提交不触发。
- 构建 10–15 分钟；产物回推是 `if: always()`，**失败也发布**，判成功看 conclusion 与 `编译错误: 0` / `构建完成标记: True`。

关键分组：`0004/0081/0085/0094` 机器配置与 CPU 指令；`0082/0084/0093/0097` 4 KB 地址空间；`0142/0253` eMMC 与日志；`0244/0246/0247/0252` 诊断；`0248–0251` 4 KB 用户态；`0254/0255` AES/SHA 模拟；`0267/0269` 采样与 sync；`0270–0272` IPC；`0275` 借款普查。已删除：`0273/0274/0276/0277`。

---

## 七、运行与调试流程

```
改补丁 → check_patch + dryrun + git apply --check
      → commit + push mine HEAD:main
      → CI（10–15 分钟；判结论，不看有无产物）
      → artifacts → kernel-out<N>
      → strings 校验探针字符串
      → build-shim.sh --rd-emmc-ro-log 或 --rd-emmc
      → fastboot boot / flash boot
      → 断电 → TWRP → sweet-log-pull.sh → sweet-log.py --boot N
      → 按专题文档判读
```

---

## 八、硬件与启动事实（写死，不要再猜）

| 项 | 值 |
|---|---|
| SoC | MSM8916，4×Cortex-A53，仅 4 KB / 64 KB 页粒度，无 16 KB |
| 加密扩展 | 硬件无 ARMv8 Crypto；由 `0255` 在 UNDEF 路径模拟 AES/SHA/PMULL |
| PSCI | 无，只有 cpu0；`ml_set_max_cpus()` 不要在 `arm_init()` 前调用 |
| 软重启 | 无：`haltRestart` 返回 ENOTSUP；任何“重启”等于断电 |
| framebuffer | 可见区 `0x831FA400`，buffer 行 960–1279，720×320，stride 2160，24bpp |
| 控制台 | 18 行 × 16 px；底部 32 px 固定带（2 行） |
| `ignition_level` | 保持 1；设 2 会导致 `ignition blob not available` |
| 看门狗 | LK 未开启 |
| 判断内核启动 | 看苹果 logo 是否出现；`fastboot devices` 为空也可能是断电 |

---

## 九、共享缓存结构备忘

主文件 `dyld_shared_cache_arm64` 只有 384 KB，是“总头 + 子缓存表”：

| 偏移 | 内容 |
|---|---|
| `0xE0` | `sharedRegionStart` = `0x180000000` |
| `0xE8` | `sharedRegionSize` = `0xaade8000` |
| `0x188` | `subCacheArrayOffset` |
| `0x18C` | `subCacheArrayCount` = 42 |
| 表项 | 56 字节：`uuid[16] + vmOffset[8] + 后缀名[16] + 保留[16]` |

两个致命陷阱：表项步长是 **56**；换算 pc → 文件偏移必须先扣 dyld 的 slide（`cache_offset = pc - (0x180000000 + slide)`）。`imagesText` 头 `0x88` 为偏移、`+8` 为条目数、条目 32 字节。`check_np` 失败与 `not in trust cache` 都是跟踪输出，不致命。

---

## 十、工程坑清单

1. WSL `/tmp` 是 tmpfs，VM 回收即清空；产物写 `/opt/work`。
2. `wsl ... bash -c '...'` 内联引号会被提前展开，带变量逻辑写成 `.sh`。
3. apfs-fuse 挂载随 WSL VM 回收消失，一次调用内完成“挂载 → 干活”。
4. `dryrun-patch.sh` 与打包脚本必须传绝对路径。
5. 生成补丁按文件筛前置补丁；自家 `diff -u` 没有 `diff --git` 行。
6. 补丁 CRLF、源码 LF，`git apply` 前转 LF；不用 `patch`。
7. 内核栈 16 KiB，函数内禁止大数组，改 `static`。
8. 不得改日志环尺寸/布局；改小会导致日志一条不写。
9. 取环用分段脚本；一次性读 16 MiB 常短读。
10. `adb shell dd` 会经 pty 把 `0x0A` 扩成 `0x0D 0x0A`，必须 `adb exec-out`。
11. 截屏读不了文字，文字结论必须走日志环。
12. `fastboot reboot recovery` 不进 recovery；`fastboot oem reboot-recovery` 无效。

---

## 十一、快速排障索引

| 现象 | 先查 |
|---|---|
| 屏幕无输出 | 是否 `--rd-emmc-*` 档位；`sweetfb_native` 与 logo |
| `no shared region` | `0246` 的 `SRE=`；map/子映射页移 |
| `Library not loaded: libSystem` | 共享缓存是否映射成功 |
| `SWEET SIGILL` | `0244` 行；扣 slide 后定位 dylib |
| `hfs_mark_inconsistent` | `docs/topics/hfs-volume-integrity.md` |
| SpringBoard 卡住 | `docs/topics/launchservices-block.md`；`CHECKPOINT.md` |
| 取不到日志 | 进 recovery；`adb devices` 应显示 `recovery` |
| CI 失败 | 先看 job steps，再拉 `build.log.gz`；`grep "error:"` |
| 补丁套不上 | 用 `git apply --include=<file>` 重建基线 |

---

## 十二、专题索引

| 文档 | 内容 |
|---|---|
| `docs/topics/crypto-emulation.md` | AES/SHA/PMULL 指令模拟、方案 A 失败与 C 实施、早期启动里程碑 |
| `docs/topics/display-path.md` | 黑屏判定、显示几何、`0260/0261`、全屏显示待办 |
| `docs/topics/hfs-volume-integrity.md` | HFSX 卷损坏、迁移写入、三条否证假设、日志通道副作用 |
| `docs/topics/launchservices-block.md` | SpringBoard/lsd 采样、LS 锁归属、容器属主修正、外部同类项目 |
| `docs/handoffs/2026-11-29.md` | 2026-11-28 19:00 → 11-29 00:10 的完整交接原文 |
