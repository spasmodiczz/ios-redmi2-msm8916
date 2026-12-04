#!/bin/bash
# Pinned, portable constant-time AES for the SWEET legacy CBC/ECB API.
set -euo pipefail
[[ "${MACHINE_CONFIG:-}" == SWEET || "${MACHINE_CONFIG:-}" == SANTONI || "${MACHINE_CONFIG:-}" == WT86047 ]] || exit 0
[[ -f libkern/crypto/corecrypto_aes.c ]] || exit 1
# touched to retrigger a CI run that failed without leaving a build log.
bearssl_sha=7bea48e5e850ab4cafbe68d3765cdaba13a86d6f
# Vendored copy first: bearssl.org answers 502 often enough that CI cannot
# depend on it. Same tree layout as upstream, so the staging below is unchanged.
bearssl_vendor="$(cd "$(dirname "$0")" && pwd)/vendor/bearssl"
if [[ -f "$bearssl_vendor/src/inner.h" && -f "$bearssl_vendor/inc/bearssl.h" ]]; then
    bearssl_tmp="$bearssl_vendor"
    echo "Using vendored BearSSL ($bearssl_sha), no network needed"
else
    bearssl_tmp=$(mktemp -d)
    trap 'rm -rf "$bearssl_tmp"' EXIT
    git init -q "$bearssl_tmp"
    # Plain fetch first; some TLS stacks reject bearssl.org's handshake, and
    # switching the ssl backend fixes it without touching the pinned commit.
    git -C "$bearssl_tmp" fetch -q --depth 1 \
        https://www.bearssl.org/git/BearSSL "$bearssl_sha" \
    || git -C "$bearssl_tmp" -c http.sslBackend=openssl fetch -q --depth 1 \
        https://www.bearssl.org/git/BearSSL "$bearssl_sha"
    git -C "$bearssl_tmp" checkout -q FETCH_HEAD
    [[ "$(git -C "$bearssl_tmp" rev-parse HEAD)" == "$bearssl_sha" ]]
fi
python3 - "$bearssl_tmp" <<'PY'
from pathlib import Path
import shutil
import sys

source = Path(sys.argv[1])
target = Path('libkern/crypto/sweet_bearssl')
if target.exists():
    raise SystemExit(f'refusing to overwrite existing AES source: {target}')
shutil.copytree(source / 'inc', target / 'inc')
(target / 'src/symcipher').mkdir(parents=True)
for file in ('inner.h', 'config.h'):
    shutil.copy2(source / 'src' / file, target / 'src' / file)
# XNU exports machine/limits.h instead of the userspace limits.h.
header = target / 'src/inner.h'
text = header.read_text()
assert text.count('#include <limits.h>') == 1
header.write_text(text.replace('#include <limits.h>',
    '#if defined(KERNEL)\n#include <machine/limits.h>\n'
    '#else\n#include <limits.h>\n#endif'))
for name in ('aes_ct', 'aes_ct_enc', 'aes_ct_dec', 'aes_ct_cbcenc', 'aes_ct_cbcdec'):
    shutil.copy2(source / 'src/symcipher' / (name + '.c'),
                 target / 'src/symcipher' / (name + '.c'))
# MD5, SHA-1 and SHA-384/512 for the legacy hash APIs, with their codecs.
for name in ('hash/md5.c', 'codec/dec32le.c', 'codec/enc32le.c',
             'hash/sha1.c', 'codec/dec32be.c', 'codec/enc32be.c',
             'hash/sha2big.c', 'codec/dec64be.c', 'codec/enc64be.c'):
    (target / 'src' / name).parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(source / 'src' / name, target / 'src' / name)
shutil.copy2(source / 'LICENSE.txt', target / 'LICENSE.txt')
PY
echo "Staged BearSSL portable AES, MD5, SHA-1 and SHA-384/512 ($bearssl_sha) for SWEET"
