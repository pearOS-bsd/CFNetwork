#!/bin/sh
# sh framework/test/run-url.sh [OUTDIR] [SECTION ...]     on a Mac: urltest with the system's URL loading classes and with ours (framework/src/URL built into
# the same program under the names PEAR...), section by section, and compared.
H="$(cd "$(dirname "$0")" && pwd)"; O="${1:-$H/../out-url}"; mkdir -p "$O"; O="$(cd "$O" && pwd)"
[ $# -ge 1 ] && shift
R=""
for c in URLRequest MutableURLRequest URLResponse HTTPURLResponse HTTPCookie HTTPCookieStorage CachedURLResponse URLCache URLSession URLSessionConfiguration \
	URLSessionTask URLSessionDataTask URLDownload URLCredential URLProtectionSpace URLAuthenticationChallenge URLCredentialStorage URLProtocol URLSessionUploadTask URLSessionDownloadTask URLSessionWebSocketTask URLSessionWebSocketMessage URLSessionTaskMetrics URLSessionTaskTransactionMetrics URLConnection _NSHTTPAlternativeServicesStorage NetService NetServiceBrowser Host; do
	R="$R -DNS$c=PEAR$c"
done
F="-arch x86_64 -mmacosx-version-min=14.0 -fobjc-arc -w -I$H/../../upstream/nghttp2/include"
OBJS=""
for m in "$H"/../src/URL/*.m; do
	o="$O/$(basename "$m" .m).o"; OBJS="$OBJS $o"
	clang $F $R -DCFN_TEST=1 -c "$m" -o "$o" || exit 1
done
# CFN_OBJECTS=OUTDIR/o of framework/build.sh: our classes then use our C layer (streams, proxies), not the system's
own=
if [ -n "${CFN_OBJECTS:-}" ]; then
	for o in "$CFN_OBJECTS"/*.o; do
		[ -f "$H/../src/URL/$(basename "$o" .o).m" ] || own="$own $o"
	done
	own="$own -framework SystemConfiguration -lresolv"
	# the proxy auto-configuration functions are looked for beside the program
	mkdir -p "$O/Resources" && cp "$H/../../src/Resources/PACSupport.js" "$O/Resources/"
	cp "$H/../../upstream/publicsuffix/public_suffix_list.dat" "$O/Resources/"
fi
clang $F "$H/urltest.m" $OBJS $own -o "$O/urltest" -framework Foundation -framework CFNetwork -framework Security -framework SystemConfiguration -lz -lsqlite3 || exit 1
SERVER=
trap 'kill $SERVER $SERVER13 2>/dev/null' EXIT
# a server of its own for each run (it counts the requests); sets PORT once it listens
serve() {
	: > "$O/server.port"
	python3 -I "$H/httpserver.py" "$O/cert.pem" "$O/key.pem" > "$O/server.port" 2> "$O/server.log" & SERVER=$!
	i=0
	while [ ! -s "$O/server.port" ]; do
		i=$((i + 1)); [ $i -lt 240 ] || { echo "the test server did not start"; cat "$O/server.log"; exit 1; }
		sleep 0.5
	done
	read PORT TLSPORT PROXYPORT SOCKSPORT < "$O/server.port"
}
# a hung program ends, it does not hang the job
limit() { perl -e 'alarm shift; exec @ARGV' 180 "$@"; }
[ -n "${BUILD_ONLY:-}" ] && exit 0
cd "$O" || exit 1
# a certificate nobody trusts, for the servers of the tls and proxy sections
openssl req -x509 -newkey rsa:2048 -nodes -days 30 -subj /CN=tls.example -addext "subjectAltName=DNS:tls.example,DNS:proxied.example,IP:127.0.0.1" \
	-addext extendedKeyUsage=serverAuth -keyout key.pem -out cert.pem 2>openssl.log || { cat openssl.log; exit 1; }
# and one for the client, for the servers of the cert section
openssl req -x509 -newkey rsa:2048 -nodes -days 30 -subj /CN=client -addext extendedKeyUsage=clientAuth -keyout client.key -out client.pem 2>>openssl.log &&
	openssl pkcs12 -export -inkey client.key -in client.pem -passout pass:pw -out client.p12 2>>openssl.log || { cat openssl.log; exit 1; }
bad=0
# a server of TLS 1.3 only, for the tls13 section (Python's ssl of macOS has LibreSSL 2.8, without it)
export TLS13PORT=$(python3 -I -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
openssl s_server -accept $TLS13PORT -tls1_3 -www -quiet -cert cert.pem -key key.pem > server13.log 2>&1 & SERVER13=$!
# one side (system or ours) of the section $s
side() {
	w=$1
	# each in its own home, so that cookies and cache are those of this run ("stored" and "cached" read what the run before them wrote)
	case $s in stored|cached) ;; *) HOMEDIR=$(mktemp -d "$O/home-$w.XXXXXX"); echo "$HOMEDIR" > home-$w.path ;; esac
	HOMEDIR=$(cat home-$w.path); mkdir -p "$HOMEDIR/Library/Caches"
	serve
	# the keychain is the user's own: these sections are run by name only, not in the list above
	case $s in keychain|keyread) HOMEDIR=$HOME ;; esac
	[ $s != keyread ] || CFFIXED_USER_HOME="$HOMEDIR" limit ./urltest $w $PORT keychain > /dev/null 2>&1
	CFFIXED_USER_HOME="$HOMEDIR" limit ./urltest $w $PORT $s $TLSPORT $PROXYPORT $SOCKSPORT > $s.$w 2> $s.$w.err; echo "exit $?" >> $s.$w
	kill $SERVER; wait $SERVER 2>/dev/null
	cp server.log $s.$w.srv
}
# why a side's connections failed, as the server saw it (a handshake it refused) and as the program said on stderr
why() {
	for w in system ours; do
		grep -i -E "ssl[.a-z]*error" $s.$w.srv | sort | uniq -c | head -5 | sed "s/^/$s $w server: /"
		head -5 $s.$w.err | sed "s/^/$s $w stderr: /"
	done
}
for s in ${*:-request response cookie storage stored session delegate cache cached tls tls13 proxy auth cert h2 connection protocol local reuse download stream netservice nshost private cfurl suffix websocket metrics hsts webkit cfconnection resume}; do
	# NSNetService is compared over our CFNetService only: over the system's, one delegate line comes or goes
	[ $s != netservice ] || [ -n "$own" ] || { echo "netservice: skipped without CFN_OBJECTS"; continue; }
	side system
	side ours
	# Apple's classes do not always behave the same (on a loaded machine: a second connection where one was kept, a client certificate not sent, a close
	# frame that does not leave): if ours differs, ask Apple's again.  Ours is never run a second time, and the section passes only if ours is exactly
	# what Apple's classes printed.
	again=0
	until n=$(diff $s.system $s.ours | grep -c "^[<>]"); [ "$n" = 0 ]; do
		diff $s.system $s.ours | head -30
		why
		[ $again -lt 3 ] || break
		again=$((again + 1))
		echo "$s: $n differ, running the system's classes again ($again of 3)"
		side system
	done
	echo "$s: $(wc -l < $s.system | tr -d ' ') lines, $n differ"
	[ "$n" = 0 ] || bad=1
done
# the passwords one side kept, read by the other
if [ -f keyread.system ]; then
	for p in "system ours" "ours system"; do
		set -- $p
		serve
		limit ./urltest $1 $PORT keychain > /dev/null 2>&1
		limit ./urltest $2 $PORT keyread > keyread.$1-$2 2>&1; echo "exit $?" >> keyread.$1-$2
		kill $SERVER; wait $SERVER 2>/dev/null
		n=$(diff keyread.system keyread.$1-$2 | grep -c "^[<>]")
		echo "keychain written by $1, read by $2: $n differ"
		[ "$n" = 0 ] || bad=1
	done
fi
# the files of one read by the other: cookies ("stored") and cache ("cached")
for p in "system ours" "ours system"; do
	set -- $p
	for s in stored cached; do
		first=storage; [ $s = cached ] && first=cache
		[ -f home-$1.path ] && [ -f $first.$1 ] || continue
		HOMEDIR=$(mktemp -d "$O/home-x.XXXXXX"); mkdir -p "$HOMEDIR/Library/Caches"
		serve
		CFFIXED_USER_HOME="$HOMEDIR" limit ./urltest $1 $PORT $first > /dev/null 2>&1
		CFFIXED_USER_HOME="$HOMEDIR" limit ./urltest $2 $PORT $s > $s.$1-$2 2>&1; echo "exit $?" >> $s.$1-$2
		kill $SERVER; wait $SERVER 2>/dev/null
		n=$(diff $s.system $s.$1-$2 | grep -c "^[<>]")
		echo "$s written by $1, read by $2: $n differ"
		[ "$n" = 0 ] || bad=1
	done
done
exit $bad
