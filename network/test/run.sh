#!/bin/sh
# SPDX-License-Identifier: BSD-2-Clause
# On macOS: network_test.c linked to the system's Network.framework, and linked to ours (network.tar in DIR, from network/build.sh).
#   sh network/test/run.sh DIR
set -e
H="$(cd "$(dirname "$0")" && pwd)"; D="$(cd "${1:?}" && pwd)"
mkdir -p "$D/fw" && tar -C "$D/fw" -xf "$D/network.tar"
codesign -f -s - "$D/fw/Network.framework/Versions/A/Network"
clang -fblocks "$H/network_test.c" -framework Network -o "$D/test.system"
clang -fblocks "$H/network_test.c" "$D/fw/Network.framework/Versions/A/Network" -o "$D/test.ours"
"$D/test.system" > "$D/system.txt"
DYLD_FRAMEWORK_PATH="$D/fw" "$D/test.ours" > "$D/ours.txt"
cat "$D/system.txt"
diff "$D/system.txt" "$D/ours.txt" && echo "Network: the same answers as the system's"
