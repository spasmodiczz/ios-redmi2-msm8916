#!/usr/bin/env python3
"""把改造过的 DTB 换进 shim-boot.img 尾部的 QCDT。

为什么需要它：lk2nd 从 boot.img 的 QCDT 里取设备树，所以「删掉 /soc/qcom,ion、
补上 /reserved-memory/spin-table」这类改动必须落到尾部的 QCDT，而不是 mkadt 生成的
ADT。QCDT v2 的表头不动，后面的 24 条表项共用同一份 DTB（偏移 2048、长度 172032），
所以直接整体替换尾部等长区域即可。

用法：
    python3 inject-qcdt.py <shim-boot.img> <qcdt-mod.bin> <out.img>

校验：
    - 原图尾部必须是 QCDT 魔数；
    - 注入块长度必须与原尾部等长（不等长会错位，宁可报错也不要写）；
    - 可选的 --expect <sha256> 用于固定输入。
"""
import argparse
import hashlib
import sys


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("image")
    ap.add_argument("dtb")
    ap.add_argument("out")
    ap.add_argument("--expect", default=None, help="注入块的 sha256 期望值")
    args = ap.parse_args()

    img = bytearray(open(args.image, "rb").read())
    mod = open(args.dtb, "rb").read()

    if mod[:4] != b"QCDT":
        print("error: 注入块不是 QCDT（前 4 字节为 %r）" % mod[:4], file=sys.stderr)
        return 2
    if len(mod) > len(img):
        print("error: 注入块比镜像还长", file=sys.stderr)
        return 2
    if img[-len(mod):][:4] != b"QCDT":
        print("error: 镜像尾部不是 QCDT，偏移可能不对", file=sys.stderr)
        return 2
    if args.expect:
        got = hashlib.sha256(mod).hexdigest()
        if got != args.expect:
            print("error: sha256 %s != %s" % (got, args.expect), file=sys.stderr)
            return 2

    img[-len(mod):] = mod
    open(args.out, "wb").write(img)
    print("wrote %s (%d bytes, dtb %d)" % (args.out, len(img), len(mod)))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
