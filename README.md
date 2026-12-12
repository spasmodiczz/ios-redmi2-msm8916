# ios-redmi2-msm8916

iOS 16.7.16 / XNU 8796 on the Xiaomi Redmi 2 (`wt86047`, Qualcomm MSM8916).

The device boots the iOS userland to SpringBoard with four Cortex-A53 cores, CPU
display rendering, touch and the physical keys. There is no GPU acceleration:
every frame is composited and converted by the CPU and written straight to the
24-bit panel.

This repository holds the kernel side — the numbered patch series, the boot shim
and the tools that turn a CI kernel into a bootable image. The workspace notes
(`CHECKPOINT.md`, `PROJECT-GUIDE.md`, `TOOLS.md`, `DOC-console-log.md`) live on
the `port-workspace` branch of this repository.

## Get ROM from https://t.me/+P8Lb2UPaRtY5YzM1

## Hardware facts this port depends on

| Item | Value |
| --- | --- |
| SoC | MSM8916, 4x Cortex-A53; only 4 KB and 64 KB pages, no 16 KB support |
| Crypto | no ARMv8 crypto extensions; AES/SHA/PMULL are emulated on the UNDEF path (`0255`) |
| PSCI | absent, cpu0 only; secondary cores are released through lk2nd's single spin-table word |
| Soft reboot | none — `haltRestart` returns ENOTSUP, so every "restart" is a power cut |
| Panel | visible window at `0x831FA400`, 720x1280, stride 2160, 24 bpp (BGR) |
| Console | 18 lines of 16 px, plus a fixed 32 px band along the bottom |
| Watchdog | not armed by LK |

## State

| Area | Verified |
| --- | --- |
| SMP | 4/4 cores registered, `sgi_mask=0xf`, `max_cpu_id=3` |
| Display | CPU composition; full-screen frames take the fused path, everything else the copy path |
| Frame cost | 5.4-9.4 ms of CPU per frame on the fused path, against 22-31 ms before it |
| Storage | SDHCI in PIO at 25 MHz, 8-bit; the HFS+ root is read-write |
| Console log | every console byte lands in a 16 MiB ring in the first 32769 sectors of `system` |
| Input | touch, volume and power keys |
| Build | reproducible in CI; `xnu/patches` is the source of truth (311 active, 10 archived) |

## Frame rendering

`AppleCLCD::present()` composites the layers the compositor hands it and writes
the panel itself. There is no scanout engine in use and no GPU path, so the cost
of a frame is entirely CPU work.

The measurement patches are `0345` (record the present path and the interval
between presents), `0346` (split a frame into composition and panel write-out)
and `0347` (the fused path). They print to the console ring:

```
SWEET FB measure: gpu|direct|fused|copy panel 720x1280 logical 720x1280 dt_us N frames N
SWEET FB cost: compose_us N panel_us N frames N
SWEET FB cost: fused_us N frames N
```

What the numbers said:

| Configuration | Result |
| --- | --- |
| `copy` path only | composition 17-25 ms, panel write-out 4-6 ms, 40-80 ms between presents |
| `sweetfb_hz=60` instead of 30 | frames got *slower* (75-81 ms), so the limit was CPU, not the present rate |
| fused path (`0347`) | 5.4-9.4 ms per frame; 67 of 73 sampled frames took it |

The fused path applies only to the shape a full-screen app produces: one layer,
single-element 32-bit pixels, origin 0,0, no scaling, covering the panel, no flip
buffer and no canvas offset. It converts the surface straight into the panel and
skips the back-buffer round trip, which halves the bytes touched per frame.
Everything else falls through to the existing path. `sweetfb_fuse=0` disables it
at boot.

## Storage and console

The eMMC is driven by an SDHCI driver in PIO mode. Reads and writes work; what
does not survive is a write that is still in flight when power is cut — see the
first known issue below.

Console output never goes to a serial port: BLSP1_UART2 lands on unpopulated
pads on this board. Instead the kernel appends every console byte to a 16 MiB
ring in the first 32769 sectors of the `system` partition (one header sector plus
32768 sectors of ring). Reading it means booting TWRP and pulling the partition
with `tools/sweet-log.py`; the ring spans boots, so a panic is still there
afterwards.

## Disk and image layout

| Item | Size |
| --- | --- |
| IPSW `iPhone10,3,iPhone10,6_16.7.16_20H392_Restore.ipsw` | 6,171,035,648 B |
| APFS disk image (GPT plus one `Apple_APFS`) | 5,635,047,424 B |
| Root filesystem `iOSRoot.img`, journaling off | 14,784,921,600 B |
| `userdata` (holds the HFS+ root) | 14,254 MiB |
| `system` (first 16 MiB used by the console ring) | 100 MiB |

## Repository layout

| Path | Purpose |
| --- | --- |
| `xnu/patches/` | Numbered production changes, applied in numeric order |
| `xnu/patches/_archive/` | Experiments that are deliberately inactive; each entry says why |
| `shim/` | Boot shim and command-line recipe |
| `tools/` | Firmware intake, packaging, ring pull, CI wait |
| `tests/` | Host-side contracts against the reconstructed sources |
| `.github/workflows/xnu.yml` | Kernel build and artifact publication |

## Building

CI builds the kernel on macOS 15 with Xcode 16; each run publishes
`kernel.development.wt86047` to the `artifacts` branch. Turning that kernel into
a bootable image needs the workspace scripts (`scripts/build-shim.sh`,
`tools/inject-qcdt.py`) from the `port-workspace` branch, together with a
modified QCDT that carries the lk2nd spin-table node.

### Installing a kernel permanently

The `boot` partition holds both lk2nd and the kernel. Which fastboot you are in
decides what a `flash boot` does, and the two are not interchangeable:

| Fastboot reports | `fastboot flash boot <img>` writes to | Result |
| --- | --- | --- |
| `product: lk2nd-msm8916` | `boot + 512 KiB` | lk2nd keeps the start of the partition and boots the kernel by itself |
| `product: WT86047` (aboot) | offset 0 | lk2nd is overwritten; the device still boots, but with a single core |

So the permanent install is two steps: flash `lk2nd-msm8916.img` from aboot, let
the device come back up in lk2nd, then flash the kernel there. lk2nd is what
releases the secondary cores (there is no PSCI on this SoC), which is why losing
it shows up as a working but very slow system rather than a failure to boot.

Boot arguments used by the current images include `sweetfb_native=1`,
`sweetfb_hz=30`, `sweetlog=1`, `wtsec=1` and `lk2nd.spin-table=force`. Note that
`SWEET_CMDLINE_EXTRA` does not override values the script already sets — use the
script's own variables (`SWEET_FB_HZ`, `SWEET_FB_NATIVE`) instead, because the
kernel takes the first match and the built-in one comes first.

## Known issues

**Black wallpaper.** Not a pixel-format problem. `PosterBoard` aborts at startup
(`CRASH PosterBoard sig 6`, reason `ns 2 code 0x6`) and respawns in a loop, and
in the same boot `assetsd` and `pipelined` die at the same `pc`/`lr`. The common
cause therefore sits in the media decode path, not in the framebuffer, and is
still open.

**Writes in flight at power-off are lost.** This eMMC keeps a write cache that
`CACHE_CTRL` and `CMD6 FLUSH_CACHE` did not clear, and reliable writes (`CMD23`)
either wrote nothing at all or stretched the boot to minutes. The HFS dirty flag
survives a clean shutdown as a result. Do not re-add those experiments — the
evidence is in `xnu/patches/_archive/README.md`.

**SpringBoard restarts twice** on some boots. No panic and no `SIGSEGV`; the
cause is not established.

## Limits

Research software, with relaxed security and unsupported hardware. Kernels boot
from RAM, so nothing is written to the boot partition. Writing the root image
replaces the contents of `userdata`. Because `haltRestart` is unsupported, the
device cannot reboot itself: a restart is always a power cycle, which is also why
in-flight writes are lost.
