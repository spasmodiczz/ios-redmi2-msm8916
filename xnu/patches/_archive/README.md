# Archived: 2026-12-12 dirty-block / write-cache experiments

These patches are **not applied**. They were archived after the investigation showed
the eMMC write cache cannot be controlled through our SDHCI path, and that per-write
flushes or CMD23 reliable writes cost far more performance than they are worth.

Evidence and reasoning: see `ios-port/CHECKPOINT.md`, section
"2026-12-12 15:40 收线：写缓存/可靠写这条路线放弃".

Summary of the dead ends kept here for the record:

| Patch | What it did | Why it was dropped |
|---|---|---|
| 0333 | print on-disk attributes at mount, vcbAtrb at unmount | diagnostics only |
| 0334 | trace every `hfs_flushvolumeheader` | diagnostics only |
| 0335 | read the header back after writing | read hit the buffer cache, proved nothing |
| 0336 | count header writes, show them in the halt panic | diagnostics only |
| 0337 | trace small SDHCI writes and read them back | compared signature+version, which never changes |
| 0338 | clear CACHE_CTRL in the enumeration path | that path never runs on this device |
| 0339 | clear CACHE_CTRL in init | the card ignores it until a power cycle |
| 0340 | flush the device cache after every header write | card accepts CMD6 FLUSH_CACHE but drops the data |
| 0342 | trace the attribute word actually written | proved kernel-side data and LBA are correct |
| 0343 | CMD23 reliable writes, correct command sequence | boot became minutes of stalled I/O |

Do **not** re-add these without a new storage-stack approach (boot-time fsck,
HFS journaling, or a different root filesystem).
