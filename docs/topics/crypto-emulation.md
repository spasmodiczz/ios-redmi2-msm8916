# 密码学指令模拟：AES / SHA / PMULL

> 从旧版 `PROJECT-GUIDE.md` 的密码学章节拆出，保留原文证据与时间戳。当前状态见根目录 `CHECKPOINT.md`。

---

## 十、当前卡点的完整证据链

```
SWEET CACHE FIRST @0x1a1314000: [dyld_v1   arm64]      ← 映射忠实
SWEET SIGILL #1 pc=0x1f2e24900 lr=0x1f2e62784 i=4e284840 pp=9e8ef pp2=0
```

扣除 slide 后：

```
pc 0x1f2e24900 → 缓存内偏移 0x51b10900 → 子缓存 .25 文件偏移 0x11d4900
              → 文件该处 = 0x4e284840  ← 与 CPU 执行完全一致
              → 属于 image #851 /usr/lib/system/libcorecrypto.dylib，镜像内 +0x4900
```

`0x4e284840` 用 `llvm-mc -mattr=+crypto` 解码为 **`aese v0.16b, v2.16b`**。

**两条独立来源确认 MSM8916 无加密扩展**：sbc-bench 的 ARMv8 Crypto 文档把 Snapdragon 410 列为
"仅有的已知例外"；一份 MSM8916 实机 `/proc/cpuinfo` 的 `Features` 也没有 `aes`。

**内核却在对用户态撒谎**：

```c
/* osfmk/arm/commpage/commpage.c */
#if __ARM_V8_CRYPTO_EXTENSIONS__
    gARM_FEAT_PMULL = 1; gARM_FEAT_SHA1 = 1;
    gARM_FEAT_AES = 1;   gARM_FEAT_SHA256 = 1;
    bits |= kHasARMv8Crypto;
#endif
```

`sweet.h` 里定义了 `__ARM_V8_CRYPTO_EXTENSIONS__ 1`，于是无论硬件如何都上报"有 AES"。
`libcorecrypto` 据此选择 AES 指令实现 → UNDEFINED → SIGILL。

**已排除的假设**（均有实测证据）：页移错位（`PS=12`/`MP=12`）、
映射内容错误（回读到 `dyld_v1`）、I-cache 陈旧（全量刷新无效）、多 VA 别名（`pp2=0` 只是未缺页，不成立）、
`__ARM_MIXED_PAGE_SIZE__` 路线（要求 16 KB 内核，编译期 `#error`）。

---

## 十一、下一步方向（A 已落补丁，待 CI 与真机验证）

| 方案 | 做法 | 评估 |
|---|---|---|
| **A（推荐先试）** | 不给用户态宣称加密扩展：`__ARM_V8_CRYPTO_EXTENSIONS__` 置 0 或删掉，`gARM_FEAT_AES` 保持 0、commpage 不设 `kHasARMv8Crypto`；同时从 `-march` 去掉 `+crypto` | 一行级改动，可验证 Apple 用户态是否有软件回退路径 |
| B | 按真实硬件读 `ID_AA64ISAR0_EL1` 再决定上报，而不是按 board_config 硬编码 | 比 A 更正确，代码量略大 |
| C | 内核里模拟 `AESE/AESD/AESMC/AESIMC` | 治本但重：需在 UNDEF 处理里读写线程 NEON 寄存器并实现 AES 轮函数，性能差 |
| D | 替换/重建共享缓存里的 libcorecrypto | 不可行（无 dsc 重建工具链，且签名链断裂） |

**A 的前提假设**：Apple 的库在 `gARM_FEAT_AES == 0` 时会退回软件 AES 实现。
若 A 无效，说明 libcorecrypto 在该版本没有回退路径，则只能走 C。

**A 的实施状态（2026-11-27）**：`[实测]` 补丁
`ios-santoni/xnu/patches/0254-wt86047-stop-claiming-crypto.patch` 已提交（`55ace0b`）并推送，
CI run `45987055545` **conclusion=success**（build 17 分钟），build.log 第 317 行确认套用。
产物 `kernel-out39/kernel.development.wt86047`，sha256 `3eaf179b…ee7da413`；
出包 `shim-boot.img`（`--rd-emmc-ro-log`）sha256 `7ac7400a…4283573e`。
`[实测]` 静态核对：`kernel-out38` 里 `_commpage_populate` 有 4 条连续 `str w?, #1` 写
`gARM_FEAT_*`（`0x8b0/0x8b8/0x8bc/0x8c0`），`kernel-out39` 同页命中数 0 —— 能力位不再上报。

**A 的实测结论：失败（2026-11-27 19:33，`runlog/2026-11-27-boot7-decoded.txt`）**：`[实测]`
用 `kernel-out39` 出的 `shim-boot.img` 由 `fastboot boot` 内存加载，运行 62.6 s 后 launchd 仍在
同一条指令上崩：`SWEET SIGILL #1 pc=0x21e28c900 lr=0x21e2ca784 i=4e284840`（`aese v0.16b,v2.16b`），
`pid 1 exited -- exit reason namespace 2 subcode 0x4`。即能力位清零对代码路径**无影响**，
该版本 libcorecrypto 在 arm64 上无条件绑定 `AccelerateCrypto` 实现（与 `apple/corecrypto` 源码一致）。
**不要重复尝试 A**；`0254` 保留在补丁序列里（它让上报与硬件一致，是正确的语义），但它不解决卡点。

`-march=armv8-a+crypto` **有意保留**：`osfmk/arm64/corecrypto/sha256_compress_arm64.s` 直接汇编
`sha256h` / `aese`，实测 `llvm-mc`（21.1.8）在 `-mattr=+v8a` 下报 `instruction requires: sha2`，
而对外宣称与否只由板级宏决定，与 `-march` 无关。

**A 的离线预证（2026-11-27）**：`[实测]` 从 `E:/ios-rootfs/iOSRoot.img` 挂载取出
`dyld_shared_cache_arm64.25` 故障点前后字节：`pc` 落在叶子函数 `0x11d48c0` 内 —— 入口
`cbnz x2` / `ldr w5,[x0,#0xf0]`，对 `[x0+0xf0]` 的三个取值 `0x60`/`0xc0`/`0xe0` 分派、其余 `mov x0,#-1; ret`，
分支体内才是 `aese`+`aesmc` 轮循环（`0x11d4900` 即故障指令）。`[推断]` 因此 AES 指令属于"硬件实现"
变体，是否进入由上层 `ccaes` 分派的能力位决定，而非无条件执行 —— A 命中的正是该分派输入。

**方案 A 的可行性判据（2026-11-27，两方证据相反，仍待真机定论）**：

- 反面（源码）：`apple/corecrypto` main 分支的 `ccaes/src/ccaes_ecb_encrypt_mode.c` /
  `ccaes/src/arm/ccaes_arm_ecb_encrypt_mode.c` 在 `__arm64__` 下把 `.ecb` 直接绑到
  `AccelerateCrypto_ecb_AES_encrypt`，`cc_runtime_config.h` 只对 `SHA512/SHA3/DIT/SB` 做运行时判定，
  **AES 无运行时判定**（只有 Intel 的 `CC_HAS_AESNI()`）。若 2023 年的 dylib 与之一致，A 不会生效。
- 正面（本机二进制）：同一 `libcorecrypto.dylib`（`__TEXT` 基址 `0x1d1b0c000`）内确实存在软件 AES 表 ——
  S-box 在镜像 `+0x73a24`、Te0 在 `+0x73cc8` 与 `+0x78c28`，`[实测]` 说明该版本编译进了软件实现，
  因此仍可能有运行时回退。
- 结论：只能靠一次真机启动判定；A 无效则转 C（内核 UNDEF 里模拟 AES/SHA/PMULL）。

**验证方法**：改完后用 `--rd-emmc-ro-log` 临时启动，取回日志看 SIGILL 是否消失、
以及 `libcorecrypto` 之后的新报错。

**下一步：方案 C 的落点（2026-11-27 拟定，`[未执行]`，未改代码）**

- 钩子：`osfmk/arm64/sleh.c` 同步异常路径里 `ESR_EL1.EC == 0x00`（Unknown reason）的分支，
  用 `copyin` 取 `ELR_EL1` 处 4 字节指令字，按掩码分类；无法识别的编码保持原 SIGILL 行为。
- 需模拟的指令族（libcorecrypto 实际会用到）：`aese/aesd/aesmc/aesimc`（16B 形态）、
  `sha1c/sha1p/sha1m/sha1h/sha1su0/sha1su1`、`sha256h/sha256h2/sha256su0/sha256su1`、
  `pmull/pmull2`（GHASH）。编码表用 `llvm-mc -mattr=+crypto -show-encoding` 生成，不靠记忆。
- 寄存器访问：内核 `CPACR_EL1` 已是 `CPACR_FPEN_ENABLE`（`osfmk/arm64/locore.s`），且内核自身
  `_AccelerateCrypto_SHA256_compress` 就用 V 寄存器 → 可用 inline asm 直接读写 `v0..v31`，
  不必临时改 CPACR。模拟核心用 GPR 保存 16 字节状态，避免在异常上下文再碰 SIMD。
- 语义实现放纯 C（`-mgeneral-regs-only` 友好），先做主机向量测试（NIST AES-128/256 CBC、
  SHA-1/256、GHASH）通过后再进 CI，减少真机往返。
- 探针：每个指令族一个计数器 + 前 N 次打印 `SWEET EMU: op=... pc=...`，一次启动即可判断覆盖是否足够。
- 影响面：纯新增补丁，不动现有 4K / 共享缓存路径；风险在异常上下文的寄存器一致性与性能
  （软件 AES 慢 1–2 个数量级，启动阶段可接受）。

**C 的实施状态（2026-11-27 20:55 起，补丁 `0255`）**

- `[实测]` 探针三档（`sweetemu=0/1/2/3`，boot-arg 名**不能带 `-`**：`PE_parse_boot_argn` 把
  dash 前缀一律当布尔并写 1，忽略 `=value`）。boot 9 即因写成 `-sweetemu=2` 退化成 mode 1。
- `[实测]` boot 10（`runlog/2026-11-27-boot10-decoded.txt`，mode 2 跳过）：整段启动只用到
  `aese` 与 `aesmc` 各 3 次，全部落在镜像 `+0x900/+0x904`；跳过之后 launchd 继续跑完 boot task，
  `fsck[2] rv=0`、`mount[3] rv=0x100`，随后 `mount-phase-1` 退出 1 → 内核 panic。
  **结论：AES 结果是被消费的，必须给真值。**
- `[实测]` mode 3 已实现 AES 四个指令的真语义（S-box 由 GF(2^8) 逆 + 仿射现算，不查表；
  `aese/aesd` = ARK+SB+SR，`aesmc/aesimc` = (Inv)MixColumns；V 寄存器用整存整取 q0..q31）。
  主机向量测试通过 FIPS-197 C.1（`69c4e0d8…c55a`）与 `aesmc/aesimc` 互逆检查。
- `[重要]` 轮次组合：`AESE(x,k)` = `SR(SB(x^k))`，密钥在**下一轮开头**吸收，正确序列是
  `AESE(rk0)` → 9×`AESMC` → 明文 `EOR rk10`；写成「先异或 rk0、每轮 AESE+MC、最后 AESE(rk10)」
  会多一轮 SubBytes/ShiftRows（本轮踩过，向量测试发现）。
- `[未验证]` `sweetemu=3` 的真机启动尚未做（等 CI `46003550737` → `kernel-out42`）。

**boot 11（`sweetemu=3`，`runlog/2026-11-27-boot11-decoded.txt`）**：`[实测]` AES 模拟在真机上执行
（`aese/emul`、`aesmc/emul` 各 3 次，mode=3），launchd 走到 boot task 后**仍**在 `mount-phase-1` 失败，
返回码与 boot 10（垃圾结果）完全一致 → 该失败与加密无关，根因见第一节：
`open(/dev/emmcroot0)` EBUSY + `mount_hfs` EROFS。加密这条路在本阶段已不再是瓶颈；
后续若出现 `sha256h`/`pmull` 会由探针打印出来，再按需扩展模拟范围。

**下一步候选（`[未执行]`，等确认）**：①让内核不预挂根、交给 launchd 的 `mount`；②让
`mount-phase-1` 看到 `/` 已挂载而直接成功；③把该 boot task 标记为非必需。三者都要改引导/镜像侧，
不再涉及 CPU 指令模拟。

**AES 实现选型（2026-11-27，依据资料库《AES实现选型短报告》）**

- 报告推荐 Gladman AES 作为**内核侧**软件后端（API 与 `libkern/crypto/aes.h` 同源）。`[实测]` 该推荐
  不能直接用于指令模拟：`AESE` = ARK+SB+SR、`AESMC` = MC，而 Gladman 的 T-table 把 SR 与 MC 融在
  一次运算里，正好跨过我们两条指令的边界；整块库也没有「单条指令」入口。
- 可迁移的是「查表 + 用已验证数据」：S-box 仍按 GF(2⁸) 现算，但主机测试逐字节对照 Gladman
  `sb_data`（256/256 一致）；正向 MixColumns 改为 xtime 形式（每列 4 次 xtime，取代 4 次 GF 乘法），
  逆向路径保持简单直白（启动路径尚未用到 `aesd/aesimc`）。
- `[未验证]` 若后续内核自身需要 AES 后端（参考移植的 TCP/keybag 路径），再按报告把 Gladman 的
  `aescrypt/aeskey/aestab/aes_modes` 裁进内核，届时另开补丁，不混进 `0255`。

**SHA-1 / SHA-256 指令模拟（2026-11-27 21:40 起，同一补丁 `0255`）**

- 触发：boot 12 的 `fips` 任务 `FIPSPOST … FAILED: digest: sha1`（SIGABRT）。日志里出现的族正好是
  `sha1su0/c/h/su1/p/m` 与 `sha256su0/h/h2/su1`，没有新指令。
- 语义来源：QEMU `target/arm/tcg/crypto_helper.c`（Arm 伪码转写），要点：`sha1c/p/m` 一次四轮、
  状态保持 b-rotated；`sha1su0` 用两个 64 位半字；`sha1h` 只留 `ror32(w0,2)`；`sha256h` 消息走 n、
  `sha256h2` 消息走 d；字在寄存器内是小端，读写按字节拼装而非强制转换。
- 验证：十个指令 × 4 组随机向量 = 40 例，与**按 FIPS-180 定义重写**的 Python oracle 全等；
  AES 侧 FIPS-197 C.1 仍通过。`[未验证]` 真机 FIPS POST 结果（等 CI `46010061025` 出包后 boot 13）。

**关键坑：模拟结果必须写进异常上下文，不能写 live 寄存器（2026-11-27 22:10，boot 13）**

- `[实测]` boot 13 里 `aes/sha` 全部进了 `/emul` 分支，但 FIPS 三个 KAT 同时失败
  （`digest: sha1`、`digest: sha256`、`aes_ecb_encrypt cmp`）——即所有模拟都是**空操作**。
- 根因：`arm_context_t = { arm_saved_state ss; arm_neon_saved_state ns; }`，异常入口把 `q0..q31`
  存进 `context->ns`，返回时再从那里恢复；而 `sleh_synchronous` 只把 `&context->ss` 传进
  `handle_uncategorized`。写 live 的 V 寄存器在返回时被覆盖。
- 修法：`handle_uncategorized` 改收 `arm_context_t *`（内部保留 `state = &context->ss`，其余不动），
  探针通过 `neon_state64(&context->ns)->v.q[]` 读写。**顺带不再需要任何 EL1 FP 访问**，
  原来那套 `stp/ldp q0..q31` 全部删除。
- 主机测试新增断言：mode 3 必须把结果写进保存的 NEON 区（守护这次的回归）。

**boot 15 里程碑（2026-11-27 23:30，`runlog/2026-11-27-boot15-decoded.txt`）**：`[实测]`
FIPS POST 全项 PASSED，`Returned from calling the FIPS_POST function: result = true`；
`Early boot complete. Continuing system boot.`；482 次 `exec`（SpringBoard、backboardd、
CommCenter、searchd、accountsd 等）。日志 1.32 MB / 363 次 flush / 456 s。
新卡点：`backboardd` 反复 `IOServiceMatching failed for: AppleM2ScalerCSCDriver`（12 689 次）。
后续工作从「CPU 指令模拟」转到「IOKit 显示栈补齐」，与加密无关。

**boot 16 与两处纠正（2026-11-28 00:20，`runlog/2026-11-27-boot16-decoded.txt`）**：`[实测]`
`0256` 的去重把日志从 976 KB 压到 143 KB（2173 行），于是看到真相：
- `IOServiceMatchingfailed` 只有 **3 条**（不是 12 689）；`IOAcceleratorES` 是**找到了**的。
- 系统真的引导完成：`Early boot complete`、约 200 个服务 `exec`、`SWEET FB: display on`、
  `SWEET SURF` 建了 720×1280 与 720×320 两种面、`SWEET EMU` 16 个 opcode **全是 `/emul`**（无 `/skip`）。
- 但「只出了 16 帧」是日志闸门 `sweet_fb_swaps_logged < 16` 造成的假象 → `0257` 改为前 8 + 每 300 帧。

`0257`（帧缓冲文本视图）：`sweetfbview=N` 把即将呈现的那一帧降采样到 60×22 网格，每格取**最亮**
像素（细笔画降采样后不丢），映射成明暗字符，每行一条 `SWEET FBVIEW|…|`。同签名帧跳过，
所以 N 计的是「不同的屏」。主机测试覆盖默认关闭、上限、签名去重、行宽、黑白两端、短 stride 拒绝。

---

## 附：旧版手册 §1 的早期状态与两处纠正（从备份保留）

**当前状态（2026-11-28 00:30，boot 16 实测，已纠正 boot 15 的两处误判）**：密码学墙已越过 ——
FIPS POST 全项通过（含 `aes_gcm`，靠 `0255` 的 AES/SHA/PMULL 指令模拟 + 「写回异常上下文而非
live 寄存器」的修复）。系统**已经完整引导**：`Early boot complete`，约 200 个服务被 `exec`
（SpringBoard、backboardd、CommCenter、securityd、lsd、coreduetd…），`SWEET FB: display on`，
合成器实际出帧 **384 帧**，`SWEET SURF` 建面 720×1280 与 720×320 两种。

**boot 15 的两处误判（`0256` 去重后暴露）**：
1. `IOServiceMatchingfailed … AppleM2ScalerCSCDriver` 不是 12 689 行死循环，而是**同一条消息被
   `/dev/null` tee 重复捕获**；去重后只有 **3 条**，且 `IOAcceleratorES` 是**匹配到的**
   （`-> IOAcceleratorES`），不是缺失。
2. 「出帧停在第 16 帧」是假象：`present()` 里的日志闸门是硬编码 `sweet_fb_swaps_logged < 16`，
   之后的出帧不再打印。**日志安静并不能证明合成器停了** —— 已由 `0257` 改成「前 8 帧 + 每 300 帧」。

**当时尚未解决、按证据强弱排序（历史记录，当前状态以 `CHECKPOINT.md` 为准）**：
- 屏幕到底显示什么**未知**（无相机）；`0257` 的 `sweetfbview=N` 用于一次判定。
- `kAKSWrapKey`（选择子 10）未实现 → `kIOReturnUnsupported`，`securityd` 两批各 32 次重试。
- 可写根被反复标记不一致：`hfs_mark_inconsistent` 23 次、`BlockMarkFreeInternal` 5 次。
- `/private/var` 没有 Data Protection，系统走 `datamigrator` + `migrationpluginwrapper` 分支。
- 崩溃循环（非致命）：`fairplayd.H2` 28 次、`bluetoothd` 26 次、`CommCenter` 6 次 `exec`。

