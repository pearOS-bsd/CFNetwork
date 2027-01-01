#!/bin/sh
# sh framework/test/run-url-remote.sh DIR SSH-COMMAND [SECTION ...]     the test of run-url.sh on a system without compiler and Python (a pearOS machine):
# DIR holds urltest built on a Mac (BUILD_ONLY=1 sh run-url.sh DIR), PACSupport.js in DIR/Resources if it was built with CFN_OBJECTS.  The servers run here
# and ssh forwards their ports, so the machine under test reaches them on 127.0.0.1.  SSH-COMMAND takes a shell command and reads standard input,
# for example "ssh -p 2222 root@localhost".  REMOTE_TMP: a directory of the machine with room (/tmp).  Output: DIR/SECTION.system (the machine's CFNetwork) and DIR/SECTION.ours.
H="$(cd "$(dirname "$0")" && pwd)"; O="$(cd "${1:?directory with urltest}" && pwd)"; SSH="${2:?ssh command}"; shift 2
R=${REMOTE_TMP:-/tmp}/urltest.$$
cd "$O" || exit 1
openssl req -x509 -newkey rsa:2048 -nodes -days 30 -subj /CN=tls.example -addext "subjectAltName=DNS:tls.example,DNS:proxied.example,IP:127.0.0.1" \
	-addext extendedKeyUsage=serverAuth -keyout key.pem -out cert.pem 2>openssl.log || { cat openssl.log; exit 1; }
openssl req -x509 -newkey rsa:2048 -nodes -days 30 -subj /CN=client -addext extendedKeyUsage=clientAuth -keyout client.key -out client.pem 2>>openssl.log &&
	openssl pkcs12 -export -inkey client.key -in client.pem -passout pass:pw -out client.p12 2>>openssl.log || { cat openssl.log; exit 1; }
tar -cf - client.p12 urltest $([ -d Resources ] && echo Resources) | $SSH "mkdir -p $R && tar -xf - -C $R" || exit 1
SERVER=
trap 'kill $SERVER $SERVER13 2>/dev/null; $SSH "rm -rf $R" < /dev/null' EXIT
# a server of TLS 1.3 only, for the tls13 section
TLS13PORT=$(python3 -I -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')
openssl s_server -accept $TLS13PORT -tls1_3 -www -quiet -cert cert.pem -key key.pem > server13.log 2>&1 & SERVER13=$!
serve() {
	: > server.port
	python3 -I "$H/httpserver.py" cert.pem key.pem > server.port 2> server.log & SERVER=$!
	i=0
	while [ ! -s server.port ]; do
		i=$((i + 1)); [ $i -lt 60 ] || { cat server.log; exit 1; }
		sleep 0.5
	done
	read PORT TLSPORT PROXYPORT SOCKSPORT < server.port
}
# run IMPLEMENTATION HOME SECTION: the program on the machine under test
run() {
	L=; for p in $PORT $TLSPORT $PROXYPORT $SOCKSPORT $TLS13PORT; do L="$L -R $p:127.0.0.1:$p"; done
	# the servers of the cert and h2 sections have ports of their own
	for q in certports h2port; do
		for p in $(python3 -c "import urllib.request; print(urllib.request.urlopen('http://127.0.0.1:$PORT/$q').read().decode())"); do
			[ "$p" = 0 ] || L="$L -R $p:127.0.0.1:$p"
		done
	done
	$SSH_PROG $L $SSH_REST "mkdir -p $R/$2/Library/Caches && cd $R && CFFIXED_USER_HOME=$R/$2 TLS13PORT=$TLS13PORT ${URLTEST_POKE:+URLTEST_POKE=1} timeout ${REMOTE_LIMIT:-180} ./urltest $1 $PORT $3 $TLSPORT $PROXYPORT $SOCKSPORT; echo exit \$?" < /dev/null
}
SSH_PROG=${SSH%% *}; SSH_REST=${SSH#* }; [ "$SSH_REST" = "$SSH" ] && SSH_REST=
bad=0; n=0
for s in ${*:-request response cookie storage stored session delegate cache cached tls proxy auth cert h2 connection tls13 protocol local reuse download stream nshost private resume}; do
	for w in system ours; do
		case $s in stored|cached) ;; *) n=$((n + 1)); eval home_$w=home-$w.$n ;; esac
		eval h=\$home_$w
		# "keyread" reads what "keychain" of the same implementation has just written
		[ $s != keyread ] || { serve; run $w $h keychain > /dev/null 2>&1; kill $SERVER; wait $SERVER 2>/dev/null; }
		serve
		run $w $h $s > $s.$w 2> $s.$w.err
		kill $SERVER; wait $SERVER 2>/dev/null
	done
	d=$(diff $s.system $s.ours | grep -c "^[<>]")
	echo "$s: $(wc -l < $s.system | tr -d ' ') lines, $d differ"
	[ "$d" = 0 ] || bad=1
done
exit $bad
