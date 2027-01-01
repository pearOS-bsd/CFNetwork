#!/bin/sh
# Our CFNetwork.framework, part 1 (streams, CFHost, CFNetService, proxies, CFHTTPMessage), from Apple's CFNetwork 129.20 (src/, APSL 2.0, adapted).
#   sh framework/build.sh [OUTDIR]
# On a Mac: the SDK of the command line tools.  On FreeBSD: the header tree of dyld/tools/sdk (SDK_WORK, default /root/oss).
# CF = the CoreFoundation repository (its private headers CFRuntime.h, CFStreamPriv.h, CFStreamAbstract.h).
# FreeBSD also reads headers of the SystemConfiguration and Security repositories (SC, SECURITY).
# Output: OUTDIR/CFNetwork.framework, OUTDIR/exports.txt (names of the Mac's CFNetwork that are defined here).
set -e
F_="$(cd "$(dirname "$0")" && pwd)"; R="$F_/.."; S="$R/src"
O="$(mkdir -p "${1:-$F_/out}" && cd "${1:-$F_/out}" && pwd)"
CFREPO="${CF:-$R/../CoreFoundation}"
mkdir -p "$O/o" "$O/hdr/CoreFoundation"
for h in CFRuntime.h CFStreamPriv.h CFStreamAbstract.h CFBundlePriv.h; do cp "$CFREPO/upstream/CF/$h" "$O/hdr/CoreFoundation/"; done
INC="-I$F_/compat -I$O/hdr -I$S/include -I$S/include/CFNetwork -I$S -I$S/HTTP -I$S/SharedCode -I$S/Stream -I$S/Host -I$S/NetServices -I$S/Proxies"
FLAGS="-std=gnu11 -fblocks -O1 -g -fPIC -Wno-everything -Werror=implicit-function-declaration"
if [ "$(uname)" = Darwin ]; then
	CC="clang -arch x86_64 -mmacosx-version-min=14.0"
else
	W="${SDK_WORK:-/root/oss}"; I="$W/sdk/usr/include"
	RES=$(ls -d /usr/local/llvm*/lib/clang/*/include | tail -1); LD=$(ls /usr/local/llvm*/bin/ld64.lld | tail -1); NM="${LD%ld64.lld}llvm-nm"
	CC="${CC:-/usr/local/llvm21/bin/clang} --target=x86_64-apple-macosx14.0 -nostdinc -isystem $RES -isystem $I"
	. "$F_/headers-freebsd.sh"
fi
SRC="CFNetwork Stream/CFSocketStream Host/CFHost NetServices/CFNetServices NetServices/CFNetServiceBrowser NetServices/CFNetServiceMonitor
Proxies/ProxySupport HTTP/CFHTTPMessage HTTP/CFHTTPAuthentication HTTP/CFHTTPStream HTTP/CFHTTPFilter
SharedCode/CFNetConnection SharedCode/CFNetworkSchedule SharedCode/CFNetworkThreadSupport"
OBJS=""; fail=0
for f in $SRC; do
	o="$O/o/$(basename "$f").o"; OBJS="$OBJS $o"
	$CC $INC $FLAGS -c "$S/$f.c" -o "$o" 2>"$o.log" || { fail=1; echo "FAILED $f"; grep error: "$o.log" | head; }
done
for f in "$F_"/src/*.c; do
	[ -f "$f" ] || continue
	o="$O/o/$(basename "$f" .c).o"; OBJS="$OBJS $o"
	$CC $INC $FLAGS -c "$f" -o "$o" 2>"$o.log" || { fail=1; echo "FAILED $f"; grep error: "$o.log" | head; }
done
# URL loading: Objective-C
OBJCINC=""
[ "$(uname)" = Darwin ] || . "$F_/objc-headers.sh"
for f in "$F_"/src/URL/*.m; do
	o="$O/o/$(basename "$f" .m).o"; OBJS="$OBJS $o"
	$CC $OBJCINC $INC -I"$F_/src/URL" -I"$F_/../upstream/nghttp2/include" -fobjc-arc -fobjc-runtime=macosx-14.0 -fblocks -O1 -g -fPIC -Wno-everything -c "$f" -o "$o" 2>"$o.log" || { fail=1; echo "FAILED $f"; grep error: "$o.log" | head -20; }
done
[ $fail = 0 ]

if [ "$(uname)" = Darwin ]; then nm -g -j -U $OBJS; else "$NM" --defined-only --extern-only --format=just-symbols $OBJS; fi | grep '^_' | LC_ALL=C sort -u > "$O/defined.txt"
LC_ALL=C comm -12 "$F_/mac-exports-26.7.2.txt" "$O/defined.txt" > "$O/exports.txt"
echo "exports of the Mac: $(wc -l < "$F_/mac-exports-26.7.2.txt" | tr -d ' '), defined here: $(wc -l < "$O/exports.txt" | tr -d ' ')"

V="$O/CFNetwork.framework/Versions/A"; mkdir -p "$V/Resources/en.lproj"
NAME=/System/Library/Frameworks/CFNetwork.framework/Versions/A/CFNetwork
if [ "$(uname)" = Darwin ]; then
	$CC -dynamiclib -install_name $NAME -compatibility_version 1 -current_version 129.20 -Wl,-exported_symbols_list,"$O/exports.txt" -o "$V/CFNetwork" $OBJS \
		-framework CoreFoundation -framework Foundation -framework SystemConfiguration -framework Security -lresolv -lz -lsqlite3 -lobjc
else
	. "$F_/link-freebsd.sh"
fi
cp "$S/Resources/PACSupport.js" "$V/Resources/"
cp "$R/upstream/publicsuffix/public_suffix_list.dat" "$V/Resources/"
cp "$R/upstream/apple-CFNetwork/English.lproj/Localizable.strings" "$V/Resources/en.lproj/"
cp "$F_/Info.plist" "$V/Resources/Info.plist"
ln -sfn A "$O/CFNetwork.framework/Versions/Current"
ln -sfn Versions/Current/CFNetwork "$O/CFNetwork.framework/CFNetwork"
ln -sfn Versions/Current/Resources "$O/CFNetwork.framework/Resources"
echo "built $O/CFNetwork.framework"
