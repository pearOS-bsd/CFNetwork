#!/bin/sh
# sh framework/test/run.sh FRAMEWORK_PARENT [OUTDIR] [SECTION ...]     on a Mac or a pearOS system with the Mac's cache: the same program on the system's
# CFNetwork and on ours (FRAMEWORK_PARENT/CFNetwork.framework), section by section, and compared.  CFNETTEST=program uses one built before.
H="$(cd "$(dirname "$0")" && pwd)"; FW="$(cd "${1:?directory of CFNetwork.framework}" && pwd)"; O="${2:-$FW/test}"; mkdir -p "$O"; O="$(cd "$O" && pwd)"
[ $# -ge 2 ] && shift 2 || shift 1
T="${CFNETTEST:-$O/cfnettest}"
[ -n "${CFNETTEST:-}" ] || clang -arch x86_64 -w -o "$T" "$H/cfnettest.c" -framework CoreFoundation || exit 1
cd "$O" || exit 1
SYS=/System/Library/Frameworks/CFNetwork.framework/Versions/A/CFNetwork
OURS="$FW/CFNetwork.framework/Versions/A/CFNetwork"
bad=0
for s in ${*:-constants message auth host service stream tls proxy cfhttp}; do
	"$T" $SYS $s < "$H/../mac-exports-26.7.2.txt" > "$s.mac" 2> "$s.mac.err"; m=$?
	# DYLD_FRAMEWORK_PATH is not used: the test takes the functions from the file it is given
	"$T" "$OURS" $s < "$H/../mac-exports-26.7.2.txt" > "$s.ours" 2> "$s.ours.err"; o=$?
	sed 's/pear [0-9]*/pear N/; s/127\.0\.0\.1:[0-9]*/127.0.0.1:P/' "$s.mac" > "$s.mac.n"; sed 's/pear [0-9]*/pear N/; s/127\.0\.0\.1:[0-9]*/127.0.0.1:P/' "$s.ours" > "$s.ours.n"
	n=$(diff "$s.mac.n" "$s.ours.n" | grep -c "^[<>]")
	echo "$s: $(wc -l < "$s.mac" | tr -d ' ') lines, $n differ, exit $m/$o"
	[ "$n" = 0 ] && [ "$m" = "$o" ] || bad=1
done
exit $bad
