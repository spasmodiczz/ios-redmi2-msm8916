# AGENTS.md — ios-port 工作约束

本文件只规定「怎么干活」，不记载「干到哪了」。当前状态与卡点写在 `CHECKPOINT.md`，稳定用法写在 `PROJECT-GUIDE.md`，实测证据写在 `docs/topics/`，不要写进这里。

## 0. 事实源与优先级

从高到低：

1. 用户本轮明确指令
2. **实测证据**：真机日志、`log-output/console/`、`git` 当前输出、CI conclusion、命令输出
3. 本文件 `AGENTS.md`（行为规范）
4. `CHECKPOINT.md`（**唯一当前状态页**：卡点、待办、下一步）
5. `PROJECT-GUIDE.md`（稳定手册：命令、目录、硬件事实、排障索引）
6. `DOC-console-log.md`、`board/hw-facts.md`、`docs/topics/`、`patches-8916/README-DEPRECATED.md`（专题权威）
7. `ref/NOTES-sweet.md`：外部项目笔记，含金量高但很长；不要整篇读入，按关键词检索
8. `docs/handoffs/` 与 `docs/archive/`（定点快照与历史归档，只读参考）

**文档内容与命令输出冲突时，以命令输出为准。** `PROJECT-GUIDE.md` 已修正旧版中的 HEAD、临时脚本目录和 `mkiosroot.sh` 路径错误；仍须先核对实际路径。

历史报告里做过某事，**不等于本轮授权**。

---

## 1. 会话开始：按固定顺序恢复上下文

1. `git status --short`，记录任务开始前已有的未提交改动。用户已有改动不覆盖、不还原、不 `stash`、不 `clean`、不带进本次交付。
2. 读 `CHECKPOINT.md` 全文（当前状态、卡点、已否证路径、待办）。
3. 需要命令或稳定事实时读 `PROJECT-GUIDE.md`；需要历史证据时按 `CHECKPOINT.md` 第 9 节索引进入 `docs/topics/`，不整篇通读。
4. 看 `log-output/console/` 中时间最新的文件；涉及补丁时再读 `ios-santoni.rev`。
5. 动手前用三句话复述：当前卡点、本轮目标、本轮验证方式。用户纠正后再继续。
6. 不要通读归档或 236 个补丁。只读与任务相关的章节。

---

## 2. 文档职责：一个事实只写一处

| 文件                                  | 职责                | 写入规则                                       |
| ----------------------------------- | ----------------- | ------------------------------------------ |
| `AGENTS.md`                         | 行为规范              | 只写规则；不写状态、不写进度                             |
| `CHECKPOINT.md`                     | **唯一的当前状态页**      | 状态变化更新这里并改「最后更新」；禁止新建 `CHECKPOINT-<日期>.md` |
| `PROJECT-GUIDE.md`                  | 稳定手册              | 只放命令、目录、稳定硬件/镜像事实、排障与专题索引；禁止按日期追加时间线       |
| `DOC-console-log.md`                | 持久日志通道的唯一操作参考     | 只写该通道格式、命令、判读清单                            |
| `board/hw-facts.md`                 | 硬件实测证据            | 只写 DTB / 上机读回的事实                           |
| `docs/topics/*.md`                  | 按主题归档的证据与时间线      | 只读归档；新专题先问用户                               |
| `docs/handoffs/*.md`                | 某次交接的完整原文         | 只读；新快照须先确认                                 |
| `docs/archive/`                     | 早期报告与旧 checkpoint | 只读；确需补记只在末尾追加 `## YYYY-MM-DD HH:MM 更正：...` |
| `README.md`                         | 旧入口，内容可能过期        | 只读；不要据此判断当前状态或命令                           |
| `patches-8916/README-DEPRECATED.md` | 补丁快照废弃说明          | 只读；防止把旧快照覆盖回真源                             |
| `ref/*.md`                          | 外部项目资料            | 只读；按关键词检索，不整篇读入                            |
| 新建 md                               | 默认禁止              | 确需新建先问用户，并说明现有文件为什么装不下                     |

补充规则：

- 别处引用事实时用相对链接指向权威文件，不复制内容。
- 追加内容时**不得改动已有行的换行符、行尾空格、标点或 Markdown 排版**，不做格式化清理。`docs/archive/REPORT-阶段2-M3.md` 曾出现 79 行尾随空格变更，这类改动一律禁止。
- 每条状态句带时间戳和证据来源：`log-output/console/` 文件名、CI run id、命令输出或照片。
- 「下一步」「候选方案」「建议」必须显式标注**未执行**。

---

## 3. 标注事实等级

写进文档或汇报的每条结论必须归入：

- `[实测]` 真机 / CI / 命令输出直接支持，附证据位置。
- `[推断]` 基于实测的推理，说明依据，不得写成事实。
- `[未验证]` 已做但未拿到结果，写明卡在哪一步。
- `[待确认]` 需要用户决定的事项。

禁止：

- 把推测写成硬事实，把历史结论写成当前结论。
- 声称执行了实际没执行的命令、测试、上机或 CI 检查。
- 用「应该好了」「大概可以」掩盖不确定性。

`PROJECT-GUIDE.md` 的硬件常量、镜像参数、共享缓存偏移均标注为实测/勿重测，直接引用；专题证据以 `docs/topics/` 中带时间戳的原文为准。

---

## 4. 改动范围

- 每行改动都能追溯到本轮用户请求；追溯不到的行不要改。
- 不顺手「改善」相邻代码、注释、格式、import、换行符；不把清理伪装成重构。
- 发现无关问题：在结束报告里提一句，不动手。
- 新增文件、依赖、抽象层、脚本前先确认现有实现可复用；重大架构/方案变化先给方案、影响和替代项，等确认。
- 只打开相关文件：先本轮目标涉及的代码，再调用链，再配置/文档，最后才扩大范围。

---

## 5. 设备与 Git 红线

- **试新内核、新补丁优先 `fastboot boot`（内存运行）。** 常规验证 `fastboot flash boot` 已由用户 2026-11-21 明确授权，但只允许写 `boot` 分区，并须说明镜像路径。
- 写 `userdata` / `system`、`fastboot erase`、改分区表，必须在本轮对话再次确认；`fastboot erase system` **禁止**（持久日志在那里）。
- 回到 Android 用父目录的 `boot.img`：`fastboot flash boot ../boot.img`。
- 日志通道：需要持久日志用 `--rd-emmc-ro-log`（写 `system` 开头 32769 扇区）；`--rd-emmc-ro` 是真正零写入、**不产生日志**。
- `--rd-emmc-ro` 与 `PERSISTLOG=1` 互斥；`--rd-emmc` 才带 `emmcrw=1 rootrw=1`，HFSX 下已知会自我损坏，实验限定 5 分钟。
- 未经明确要求，不执行 `git commit` / `push` / `reset` / `restore` / `checkout --` / `clean` / `rebase`；不删文件，不改 CI secrets。
- CI 成功只看 run 的 **conclusion**，并核对 `编译错误: 0` / `构建完成标记: True`；产物 zip 在 `if: always()` 流程里发布，有 zip 不代表通过。
- `fastboot boot <img>` 要求纯 ASCII 路径；`fastboot reboot recovery` 不进 recovery。

---

## 6. 补丁与构建固定动作

**补丁真源是 `ios-santoni/xnu/patches/`。** `patches-8916/` 是单向生成的产物快照，**禁止反向拷贝**。改完补丁后更新 `ios-santoni.rev` 的 pin。

每次改补丁后三步，缺一不算完成：

```bash
python3 build/wt86047/tools/check_patch.py <patch>
bash scripts/dryrun-patch.sh <绝对路径> [前置补丁...]
# 用 git apply --include=<file> 按序套用所有改过该文件的前置补丁，重建真基线后再校验
```

补充铁律：

- 本地基线是 `xnu135/src`（8796.141.3）+ 铺 HFS + 按编号套用全部补丁；旧 `upstream/` 不可用于生成新补丁。
- 补丁文件 CRLF、源码 LF；`git apply` 前先转 LF。用字节读写，避免 diff 变整文件。
- 补丁中新增的行行首必须是 `+`；生成后必须读回改动区域。
- panic 路径只能用 `sweet_early_putc`，禁止 `printf` / kprintf；禁止走帧指针链。
- `llvm-mc` 判指令合法性必须带 `-mattr=+crypto`。
- 内核栈 16 KiB，函数内禁止大数组，改 `static`。
- 不得改动日志环尺寸/布局；改小会导致日志一条不写。
- `dryrun-patch.sh` 和打包脚本要求绝对路径（脚本中途会 `cd`）。
- 打包命令（宿主 Windows）：

```bash
wsl -d Ubuntu-26.04 -- bash -lc "cd /mnt/d/01_手机与刷机/红米2/ios-port && \
  bash scripts/build-shim.sh /mnt/d/01_手机与刷机/红米2/ios-port/kernel-outN/kernel.development.wt86047"
```

- `wsl ... bash -c '...'` 内联引号会被提前展开；带变量的逻辑写成 `.sh` 再执行。
- WSL 的 `/tmp` 是 tmpfs，产物写 `/opt/work` 或仓库内目录。
- 代理：Windows 侧 `http://127.0.0.1:7897`，WSL 内 `172.30.224.1:7897`；GitHub SSH 走 `ssh.github.com:443`。

---

## 7. 实际目录组织

| 路径                             | 性质               | 规则                                      |
| ------------------------------ | ---------------- | --------------------------------------- |
| `ios-santoni/`                 | 补丁与工具的独立 git 仓库  | 真源在此；改动只在这里发生                           |
| `xnu135/src/`（父目录）             | 补丁基线 8796.141.3  | 只读基线；生成补丁时复制使用                          |
| `hfs-src/hfs/`（父目录）            | Apple HFS 源码     | 只读                                      |
| `upstream/xnu-xnu-8796.101.5/` | 旧基线              | 只读；禁止用于生成新补丁                            |
| `scripts/`                     | 长期工具             | `scripts/_*.py` 是一次性历史脚本，非模板            |
| `build/wt86047/`               | 生成的 shim 与 tools | 可重建，不手工存放成果                             |
| `ci-output/kernel-out<N>/`     | CI 内核产物          | 只追加新编号，不覆盖/改名；顶层只留最新 3 个，更早的进 `_archive/<YYYY-MM>/` |
| `log-output/console/`          | 真机控制台日志          | 只追加；不删不改原始日志；默认不归档（是证据） |
| `log-output/flash/`            | 写入设备动作日志         | `flash-logged.sh` 自动写；默认不归档 |
| `boot/`                        | 启动镜像（shim / lk2nd / TWRP / 官方 boot） | 只移动不改名；实验结束的包进 `boot/shim/_archive/` |
| `docs/topics/`                 | 专题证据             | 只读归档                                    |
| `docs/handoffs/`               | 定点交接快照           | 只读归档                                    |
| `docs/archive/`                | 早期报告             | 只读归档                                    |
| `ref/`                         | 外部项目资料           | 只读；按关键词检索                               |
| `红米2/tmp/`（父目录）                | 一次性脚本与截图，不在本仓库   | 不作为长期工具；重要逻辑固化到 `scripts/`              |
| `E:/ios-rootfs/`               | 镜像产物，分区 `rootfs/ userdata/ dtb/ log/ dmg/ archive/ tool/` | 不在工作区，不纳入 git；启动镜像已移到 `boot/` |

---

## 8. 结束前自检与报告

1. `git status --short` + `git diff --stat`，确认本次改动与请求一致、没有格式化噪音。
2. 跑与本轮改动匹配的验证；跑了什么写什么，没跑就写没跑及原因。
3. 状态只更新 `CHECKPOINT.md` 一处；证据进 `docs/topics/`；稳定事实进 `PROJECT-GUIDE.md`。

结束报告格式（没有的项省略）：

```
本轮目标：...
改动：做了什么，涉及哪些文件/补丁
验证：命令/方式 + 结果；未验证项及原因
事实标注：哪些实测，哪些仍是推断或未验证
遗留 / 待确认：...
设备状态：当前模式、是否写过分区；未写就明确写未写
```

---

## 9. 冲突与工具兼容

- 规则冲突、文档与实测冲突：停下说明冲突内容，不自行挑一条忽略。
- 用户明确指令优先于本文件，但不得违反设备安全红线和构建硬约束。
- 若工具只加载 `CLAUDE.md`，在其中写一行 `@AGENTS.md` 引用本文件，**不要复制内容**。
- 本文件保持短小：发现 agent 反复犯同一个错才加一条规则；过时规则直接删除。

---

## 10. 脚本工具使用要求

**能用脚本的，一律用脚本；不要现场手打长命令，也不要把一次性命令堆进对话。**

1. **先查 `TOOLS.md`**：取环、出包、等 CI、注入 DTB、推送，全部已有固定脚本与固定参数。
   做这些动作前先读 `TOOLS.md` 对应小节，按其中命令执行，不要凭记忆重写参数。
2. **重复三次以上即成脚本**：任何手工序列（多步 fastboot、连续 curl、多次 python 拼装）
   第三次出现时，必须写进 `ios-port/tools/` 并在 `TOOLS.md` 登记用途、参数、陷阱。
3. **脚本必须可重复执行**：幂等或至少「失败即停并报错」。破坏性动作（写 flash、改分区、
   `fsck -y`）不得藏在循环或默认路径里，必须有显式参数与长度/魔数校验。
4. **调用方式固定**：
   - 用绝对路径：`bash /d/01_手机与刷机/红米2/ios-port/tools/ci-wait.sh <run_id>`；
   - 需要 WSL 时显式写 `/usr/bin/bash`，并注意 `bash -lc "..."` 的引号会被宿主提前展开；
   - 长任务用后台执行 + 完成通知，**禁止** `sleep`/轮询式等待。
5. **写入设备一律经 `flash-logged.sh`**：便于把「哪个包、几点、结果」落到 `log-output/console/`，
   这是事后复盘时间线的唯一依据。
6. **脚本文件行尾必须是 LF**：`build-shim.sh`、`pull-win.sh` 这类以 `set -euo pipefail`
   开头的脚本，一旦被编辑器写成 CRLF，会报 `pipefail: invalid option name` 这种误导性错误。
7. **改脚本后立刻验证**：至少跑一次 `bash -n <script>` 做语法检查；`python` 脚本跑 `--help`。
8. **不要在 `tmp/` 里长期存放工具**：`tmp/` 是实验场，可复用的脚本收进 `ios-port/tools/`，
   并同步更新 `TOOLS.md`；`tmp/` 里的历史实验脚本不构成事实源。

---

## 11. 产物、日志与归档

1. **CI 产物只进 `ci-output/`**：目录名 `kernel-out<N>`，编号递增，只追加、不改名。
   顶层只留最新 3 个编号，更早的移到 `ci-output/_archive/<YYYY-MM>/`（按目录 mtime 归月）。
2. **日志只进 `log-output/`**：真机控制台进 `console/`，写入设备的动作日志进 `flash/`
   （`tools/flash-logged.sh` 自动写）。**日志默认不归档**：体积小，且 `CHECKPOINT.md` 与
   `docs/` 大量按文件名引用，移走会断证据链。确需归档时才显式指定天数，并同步改引用它的文档。
3. **启动镜像只进 `boot/`**：`boot/shim/` 放 shim 包，`boot/platform/` 放 lk2nd、TWRP、官方 boot。
   文件名一律不改（`shim-boot-smp.img` 永远是这个名字），否则日志与 `CHECKPOINT.md` 里的证据链会断。
   一个实验有结论后，把该实验的包移到 `boot/shim/_archive/`。
4. **文档里 `kernel-out<N>` 是编号名，不是路径**：解析时先看 `ci-output/kernel-out<N>/`，
   不存在再到 `ci-output/_archive/<YYYY-MM>/kernel-out<N>/`。
5. **归档只做移动，不做删除**。删除必须逐项得到用户确认；给出路径、大小、替代品三项再问。
6. **归档统一走脚本**：`bash tools/archive-old.sh`（默认 dry-run，`--apply` 才移动）。
7. 归档动作写在本轮结束报告的「改动」里；目录结构本身只改 `PROJECT-GUIDE.md` 第二节，不写进 `CHECKPOINT.md`。
