# ios-santoni

> **This branch also carries the Xiaomi Redmi 2 / Qualcomm MSM8916 port
> (`wt86047`).** Everything below the horizontal rule is the original Redmi 4X
> work; the Redmi 2 state comes first because that is where development is.

## wt86047 — Redmi 2 / MSM8916

XNU 8796 with the iOS 16.7.16 userland on a 2015 Redmi 2. Four Cortex-A53 cores,
CPU display rendering, touch and the physical keys; no GPU acceleration, so every
frame is composited and converted by the CPU and written straight to the 24-bit
panel.

### Hardware facts this port depends on

| Item | Value |
| --- | --- |
| SoC | MSM8916, 4x Cortex-A53; only 4 KB / 64 KB pages, no 16 KB support |
| Crypto | no ARMv8 crypto extensions; AES/SHA/PMULL are emulated on the UNDEF path (`0255`) |
| PSCI | absent, cpu0 only; cores are brought up through lk2nd's single spin-table word |
| Soft reboot | none — `haltRestart` returns ENOTSUP, every "restart" is a power cut |
| Panel | visible window at `0x831FA400`, 720x1280, stride 2160, 24 bpp (BGR) |
| Console | 18 lines x 16 px plus a fixed 32 px band at the bottom |
| Watchdog | not armed by LK |

### State

| Area | Verified |
| --- | --- |
| SMP | 4/4 cores registered, `sgi_mask=0xf`, `max_cpu_id=3` |
| Display | CPU composition; full-screen frames take the fused path, the rest the copy path |
| Frame cost | 5.4-9.4 ms per frame on the fused path (22-31 ms before it) |
| Storage | SDHCI in PIO, 25 MHz 8-bit, read-write root |
| Console log | every console byte goes to a 16 MiB ring in the first 32769 sectors of `system` |
| Input | touch, volume and power keys |
| Build | reproducible in CI; `xnu/patches` (311 active, 10 archived) is the source of truth |

Frame numbers come from `SWEET FB cost:` and `SWEET FB measure:` lines in the
console ring; 67 of 73 sampled frames took the fused path in the last measured
boot. Raising `sweetfb_hz` from 30 to 60 made frames *slower* (75-81 ms), which
is why the work went into removing a pass over the frame rather than into the
present rate.

### Image and disk layout

IPSW `iPhone10,3,iPhone10,6_16.7.16_20H392_Restore.ipsw` (6,171,035,648 B);
three APFS volumes in a 5,635,047,424 B disk image; root filesystem
`iOSRoot.img` 14,784,921,600 B with journaling off; `userdata` 14,254 MiB.

### Known issues

- **Black wallpaper.** Not a pixel-format problem: `PosterBoard` aborts
  (`CRASH PosterBoard sig 6`, reason `ns 2 code 0x6`) and respawns in a loop, and
  in the same boot `assetsd` and `pipelined` die at the same `pc`/`lr`, so the
  common cause is in the media decode path rather than in the framebuffer.
- **Writes in flight at power-off are lost.** The eMMC keeps a write cache that
  `CACHE_CTRL` and `CMD6 FLUSH_CACHE` did not clear on this part, and reliable
  writes (`CMD23`) either wrote nothing at all or stretched the boot to minutes.
  The HFS dirty flag therefore survives a clean shutdown. Do not re-add those
  experiments: see `xnu/patches/_archive/README.md`.
- **SpringBoard restarts twice** on some boots; no panic, no `SIGSEGV`, cause not
  established.

### Working on it

Patch `0345` records the present path and frame interval, `0346` splits a frame
into composition and panel write-out, `0347` adds the fused path (disable with
`sweetfb_fuse=0`). Console output is read from the ring, not from a serial port:
there is no accessible UART on this board.

Workspace notes — `CHECKPOINT.md`, `PROJECT-GUIDE.md`, `TOOLS.md`,
`DOC-console-log.md` — live on the `port-workspace` branch of
`spasmodiczz/ios-redmi2-msm8916`.

---

Experimental iOS 16 / XNU 8796 bring-up for the Xiaomi Redmi 4X (`santoni`),
Qualcomm MSM8937 and Adreno 505.

The device boots the iOS interface with CPU display rendering, touch and
physical buttons. Development now includes an A505 submission path, owned GPU
buffers, Mesa freedreno/IR3, an EAGL adapter and an explicitly enabled UI loader.
Shader-driven iOS UI acceleration remains unproven on hardware.

## Current status — 2026-11-11

| Area | Verified status |
| --- | --- |
| Boot and CPU display | iOS UI works on identified hardware builds |
| Input | Touch, Power lock/wake and both volume buttons work on identified builds |
| Delivery baseline | Four Cortex-A53 cores and a configured 30 Hz CPU display path |
| GPU power and command processor | Power/clock checks and controlled command markers have hardware evidence |
| GPU copies | Two full-screen offscreen BGRA copy/readback jobs have hardware evidence |
| Panel presentation | GPU copies followed by CPU BGR24 presentation have hardware evidence |
| Mesa / EAGL / UI loader | Built and screened for Cortex-A53; kernel and adapter contracts tested |
| Shader UI and sustained 30 Hz | No accepted hardware proof yet |
| Wallpaper | Separate static-overlay draft; absent from the current delivered rootfs |
| PAS / TrustZone | Structural firmware checks and allocation are separate from authentication; PAS authentication remains unproven |

The latest audited development checkpoint is
`a688893`.
Its kernel and GLES/loader CI builds passed. The complete scalar, launcher,
renderer-client, live-copy and UI binary contracts also passed. Patch 0230 adds
bounded startup traces around renderer admission and VFS operations. A four-core,
30 Hz GLES/Mesa UI trial was delivered with an explicitly requested power-test
skip. The latest user report describes a console with no Apple logo or visible
error; its exact boot filename and current log are pending. Hardware qualification
and shader UI remain unproven. Earlier results apply to their identified kernels.

[Detailed status and evidence](docs/santoni-gpu-status.md) ·
[GPU implementation plan](docs/santoni-gpu-plan.md)

## Graphics architecture

The intended UI path is CoreAnimation/OpenGL ES through the EAGL adapter,
Mesa Gallium freedreno and IR3, the Santoni IOKit client, and the A505 backend.
CPU panel conversion and physical input remain the fallback. Metal and hardware
video decoding are separate capabilities.

GPU roles are explicitly selected by the controlled boot packager:

| Role | Behavior |
| --- | --- |
| Mode 0 | GPU diagnostic disabled |
| Mode 1 | Power/clock/readback and restoration diagnostic; UI acceleration disabled |
| Mode 2 | Command-processor/SMMU diagnostic |
| Mode 3 | Separately enabled execution, copy or renderer trials |
| Allocation preflight | Owned staging only; no SMC |
| Scalar SCM probe | Convention, availability and PAS-ID13 queries; no firmware upload or PAS load/auth/reset |

The userspace renderer uses `santonigpu_renderer=1` with the graphics/raster/GLES
roles and `santonigpu_ui=0`. The latter selects the userspace route rather than
the separate kernel UI-copy bridge. An enabled route is not a hardware result.
The packager binds each image to its commit, CI run, kernel hash and binary
certificates. Higher modes require the same kernel's identified power/input pass
by default. The renderer's explicit `--skip-mode1` option records omitted hardware
validation and keeps all software gates; it does not establish UI acceleration.

## Source and validation

| Path | Purpose |
| --- | --- |
| `xnu/patches/` | Numbered production changes applied to XNU in order |
| `tools/` | Firmware intake, actual-binary audits, controlled packaging and graphics adapters |
| `tests/` | Native C/C++ and Python contracts against reconstructed production sources |
| `shim/` | Boot shim and command-line recipe |
| `resources/` | Vendor and reference implementations |

The repository contains source and validation tools. Apple runtime files,
device firmware and device captures are supplied separately. Reconstructed
sources and build artifacts are not substitutes for numbered production patches.
Inherited Sweet/Topaz patch and shim names remain because Santoni depends on
that ordered source chain. Removing them would change the tested build.

Stored host-test receipts use `${PROJECT_ROOT}`, `${HOST_TMP}` and `${HOST_HOME}`
for machine paths. Each edited receipt identifies its original hash; recorded
results, source/input hashes, test cases and compiler flags are retained.

Local validation uses Python, clang/LLVM, git and bash:

```sh
git diff --check
bash tests/run_tests.sh
python3 -m unittest tests.test_santoni_gpu_driver
python3 -m unittest tests.test_santoni_gpu_prepare tests.test_santoni_gpu_boot_gates tests.test_santoni_gpu_kernel_audit
```

Native contracts use O0, O2 and UBSan. Kernel CI uses macOS 15, Xcode 16.0 and
`iig --deployment-target 13.5` for the XNU 8796 target. Downloaded binaries are
screened for Cortex-A53 instruction compatibility, real-register MMIO stores,
barriers, ownership and bounded failure paths.

## Project limits

This is research software with relaxed security and substantial unsupported
hardware. Experimental kernels use temporary RAM boot. The iOS HFS+ root resides
in `userdata`; writing a root image replaces that partition's contents. Boot
partitions, the partition table and the CPU display/input fallback are preserved
by the controlled bring-up process.

Source tests, binary models and CI validate software contracts. Hardware claims
require identified device results; allocation, command markers and successful
library linking do not establish shader pixels, UI performance or PAS acceptance.
