#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause
# Network.framework (network.c), built on FreeBSD against the header tree of dyld/tools/sdk.
#   sh network/build.sh OUT     SDK_WORK (default /root/oss)
# Output: OUT/Network.framework.
set -e
H="$(cd "$(dirname "$0")" && pwd)"; O="$(mkdir -p "${1:?}" && cd "${1:?}" && pwd)"; W="${SDK_WORK:-/root/oss}"
CC="${CC:-/usr/local/llvm21/bin/clang}"; LD="${CC%clang}ld64.lld"; RES=$("$CC" -print-resource-dir)/include
mkdir -p "$O/inc"; cp "$W/Libinfo/gen.subproj/ifaddrs.h" "$O/inc/"	# not in the header tree
"$CC" --target=x86_64-apple-macosx14.0 -D__DARWIN_ONLY_UNIX_CONFORMANCE=1 -nostdinc -isystem "$RES" -isystem "$W/sdk/usr/include" -idirafter "$W/sdk/stubs" -idirafter "$O/inc" \
	-fblocks -O2 -Wall -Werror=implicit-function-declaration -fvisibility=hidden -c "$H/network.c" -o "$O/network.o"
printf -- "--- !tapi-tbd\ntbd-version:     4\ntargets:         [ x86_64-macos ]\ninstall-name:    '/usr/lib/libSystem.B.dylib'\ncurrent-version: 1\nexports:\n  - targets:         [ x86_64-macos ]\n    symbols:         [ dyld_stub_binder ]\n...\n" > "$O/libSystem.tbd"
V="$O/Network.framework/Versions/A"; mkdir -p "$V"
"$LD" -arch x86_64 -platform_version macos 14.0 26.7 -dylib -install_name /System/Library/Frameworks/Network.framework/Versions/A/Network \
	-compatibility_version 1 -current_version 1 -undefined dynamic_lookup -o "$V/Network" "$O/network.o" "$O/libSystem.tbd"
ln -sfn A "$O/Network.framework/Versions/Current"; ln -sfn Versions/Current/Network "$O/Network.framework/Network"
echo "built $V/Network"
