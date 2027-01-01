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
# The system's side: $s.mac and its exit code in m.  Ours: $s.ours, o.
system_side() { "$T" $SYS $s < "$H/../mac-exports-26.7.2.txt" > "$s.mac" 2> "$s.mac.err"; m=$?; }
normal() { sed 's/pear [0-9]*/pear N/; s/127\.0\.0\.1:[0-9]*/127.0.0.1:P/' "$1" > "$1.n"; }
compare() { normal "$s.mac"; n=$(diff "$s.mac.n" "$s.ours.n" | grep -c "^[<>]"); [ "$n" = 0 ] && [ "$m" = "$o" ]; }
for s in ${*:-constants message auth host service stream tls proxy cfhttp}; do
	system_side
	# DYLD_FRAMEWORK_PATH is not used: the test takes the functions from the file it is given
	"$T" "$OURS" $s < "$H/../mac-exports-26.7.2.txt" > "$s.ours" 2> "$s.ours.err"; o=$?
	normal "$s.ours"
	# Apple's framework does not always give the same answer (real servers in "tls", a loaded machine): if ours differs, ask the system's again.  Ours is
	# never run a second time, and the section passes only if ours is exactly what the system's framework printed.
	again=0
	until compare; do
		diff "$s.mac.n" "$s.ours.n" | head -30
		[ $again -lt 3 ] || break
		again=$((again + 1))
		echo "$s: $n differ, running the system's framework again ($again of 3)"
		sleep 5
		system_side
	done
	echo "$s: $(wc -l < "$s.mac" | tr -d ' ') lines, $n differ, exit $m/$o"
	compare || bad=1
done
exit $bad
