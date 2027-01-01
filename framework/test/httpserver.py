#!/usr/bin/env python3
"""The servers of urltest.m: python3 -I httpserver.py [CERT KEY], prints the ports it listens on: HTTP; with a certificate also HTTPS, an HTTP proxy
(absolute URIs and CONNECT) and a SOCKS 5 proxy.  Both proxies take any host name and serve it themselves, so no name has to resolve."""
import base64, gzip, hashlib, re, select, site, socket, socketserver, ssl, sys, os, threading, time, zlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


def md5(s):
    return hashlib.md5(s.encode()).hexdigest()


def authorised(value, scheme, realm, method):
    """alice's password is "secret" """
    if not value or not value.lower().startswith(scheme.lower() + " "):
        return False
    rest = value.split(" ", 1)[1]
    if scheme == "Basic":
        return base64.b64decode(rest).decode("utf-8", "replace") == "alice:secret"
    d = dict((k, v.strip('"')) for k, v in re.findall(r'(\w+)=("[^"]*"|[^,\s]*)', rest))
    a1, a2 = md5("alice:%s:secret" % realm), md5("%s:%s" % (method, d.get("uri", "")))
    want = md5("%s:%s:%s:%s:%s:%s" % (a1, d.get("nonce"), d.get("nc"), d.get("cnonce"), d.get("qop"), a2))
    return d.get("username") == "alice" and d.get("response") == want


DIGEST = 'Digest realm="digest realm", nonce="0123456789abcdef", qop="auth", opaque="op"'
CHALLENGES = {
    "/basic": ['Basic realm="basic realm"'], "/basic2": ['Basic realm="basic realm"'], "/other": ['Basic realm="other realm"'],
    "/digest": [DIGEST], "/both": ['Basic realm="basic realm"', DIGEST], "/unknown": ['Foo realm="x"'],
    "/dir/basic": ['Basic realm="basic realm"'], "/dir/sub/basic": ['Basic realm="basic realm"'], "/elsewhere/basic": ['Basic realm="basic realm"'],
}


class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    ranges = []

    def auth(self, p, data):
        """the pages behind a password; each request is noted for /authlog"""
        value = self.headers.get("Authorization")
        H.authlog.append("%s %s %s" % (self.command, p, value.split(" ")[0] if value else "-"))
        offered = CHALLENGES[p]
        for c in offered:
            scheme = c.split(" ")[0]
            realm = c.split('"')[1]
            if scheme != "Foo" and authorised(value, scheme, realm, self.command):
                self.send(200, ("welcome by %s %s" % (scheme, data.decode("latin-1"))).encode(), [("Content-Type", "text/plain")])
                return
        self.send(401, b"who are you", [("WWW-Authenticate", c) for c in offered] + [("Content-Type", "text/plain")])

    def log_message(self, *a):
        pass

    def send(self, code, body, headers=(), chunked=False):
        self.send_response_only(code)
        for k, v in headers:
            self.send_header(k, v)
        if chunked:
            self.send_header("Transfer-Encoding", "chunked")
        else:
            self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if self.command == "HEAD":
            return
        if chunked:
            for i in range(0, len(body), 7):
                part = body[i:i + 7]
                self.wfile.write(b"%x\r\n%s\r\n" % (len(part), part))
            self.wfile.write(b"0\r\n\r\n")
        else:
            self.wfile.write(body)

    cid = None
    nreq = 0

    def connections(self, p, data, text):
        """which connection a request came over: each answer names it and its turn; /connlog tells what arrived, /connreset starts counting again"""
        with H.lock:
            if p == "/connreset":
                H.generation += 1
                H.cids = 0
                H.seen = []
            if self.cid is None or self.cid[0] != H.generation:
                H.cids += 0 if p in ("/connlog", "/connreset") else 1
                self.cid = (H.generation, H.cids)
                self.nreq = 0
            self.nreq += 1
            name = "conn %d turn %d" % (self.cid[1], self.nreq)
            if p not in ("/connlog", "/connreset"):
                H.seen.append("%s %s %s" % (name, self.command, p))
        if p == "/connlog":
            self.send(200, "\n".join(H.seen).encode(), text + [("Connection", "close")])
        elif p == "/connreset":
            self.send(200, b"", text + [("Connection", "close")])
        elif p.startswith("/conn/wait"):
            time.sleep(1)
            self.send(200, name.encode(), text)
        elif p == "/conn/close":
            self.send(200, name.encode(), text + [("Connection", "close")])
            self.close_connection = True
        elif p == "/conn/10":
            self.wfile.write(b"HTTP/1.0 200 OK\r\nContent-Length: %d\r\n\r\n%s" % (len(name), name.encode()))
        elif p == "/conn/drop":	# closed after the answer, without a word
            self.send(200, name.encode(), text)
            self.close_connection = True
        elif p == "/conn/die":	# a connection used before is closed without an answer
            if self.nreq > 1:
                self.close_connection = True
            else:
                self.send(200, name.encode(), text)
        elif p == "/conn/dead":
            self.close_connection = True
        elif p == "/conn/chunked":
            self.send(200, name.encode(), text, chunked=True)
        elif p.startswith("/conn/status/"):
            code = int(p[13:])
            self.send(code, b"" if code in (204, 304) else name.encode(), text)
        elif p == "/conn/extra":	# more bytes than it says
            self.send_response_only(200)
            self.send_header("Content-Length", str(len(name)))
            self.end_headers()
            self.wfile.write(name.encode() + b"junk")
        elif p == "/conn/large":
            self.send(200, b"x" * 3000000, text)
        else:
            self.send(200, name.encode(), text)

    wslog = []

    def frame(self, op, data, fin=True):
        n = len(data)
        head = bytes([(0x80 if fin else 0) | op])
        if n < 126:
            head += bytes([n])
        elif n < 65536:
            head += bytes([126]) + n.to_bytes(2, "big")
        else:
            head += bytes([127]) + n.to_bytes(8, "big")
        self.wfile.write(head + data)
        self.wfile.flush()

    def websocket(self, p):
        """RFC 6455: echoes; some texts are orders.  /wslog tells what came."""
        self.close_connection = True
        names = sorted(k.lower() for k in self.headers.keys())
        key = self.headers.get("Sec-WebSocket-Key", "")
        H.wslog.append("request %s %s" % (p, " ".join("%s=%s" % (n, self.headers[n] if n in ("upgrade", "connection", "sec-websocket-version",
            "sec-websocket-protocol", "sec-websocket-extensions", "x-test", "accept", "accept-encoding", "cookie", "origin") else "*") for n in names)))
        if p == "/ws401":
            self.send(401, b"no", [("WWW-Authenticate", 'Basic realm="ws"')])
            return
        accept = base64.b64encode(hashlib.sha1((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()).digest()).decode()
        if p == "/wsbad":
            accept = "AAAAAAAAAAAAAAAAAAAAAAAAAAA="
        self.send_response_only(101)
        self.send_header("Upgrade", "websocket")
        self.send_header("Connection", "Upgrade")
        self.send_header("Sec-WebSocket-Accept", accept)
        offered = self.headers.get("Sec-WebSocket-Protocol")
        if offered and p != "/wsnoproto":
            self.send_header("Sec-WebSocket-Protocol", offered.split(",")[-1].strip())
        deflate = p.startswith("/wsdeflate")
        if deflate:
            self.send_header("Sec-WebSocket-Extensions", "permessage-deflate")
        self.end_headers()
        self.wfile.flush()
        unpack, pack = zlib.decompressobj(-15), zlib.compressobj(6, zlib.DEFLATED, -15)
        while True:
            head = self.rfile.read(2)
            if len(head) < 2:
                H.wslog.append("eof")
                return
            op, n, masked = head[0] & 15, head[1] & 127, head[1] & 128
            if n == 126:
                n = int.from_bytes(self.rfile.read(2), "big")
            elif n == 127:
                n = int.from_bytes(self.rfile.read(8), "big")
            mask = self.rfile.read(4) if masked else b"\0\0\0\0"
            data = bytes(b ^ mask[i % 4] for i, b in enumerate(self.rfile.read(n)))
            H.wslog.append("frame %d fin %d masked %d length %d %s" % (op, head[0] >> 7, bool(masked), n, data[:40].hex() if op >= 8 else ""))
            if op == 8:
                try:
                    self.frame(8, data)
                except OSError:
                    pass
                return
            if op == 9:
                self.frame(10, data)
            if op not in (1, 2):
                continue
            if deflate:
                H.wslog.append("packed %d" % bool(head[0] & 0x40))
                if head[0] & 0x40:
                    data = unpack.decompress(data + b"\0\0\xff\xff")
                out = pack.compress(data) + pack.flush(zlib.Z_SYNC_FLUSH)
                out = out[:-4]
                n = len(out)
                self.wfile.write(bytes([0xc0 | op]) + (bytes([n]) if n < 126 else bytes([126]) + n.to_bytes(2, "big")) + out)
                self.wfile.flush()
                continue
            if data == b"frag":
                self.frame(1, b"one ", False)
                self.frame(9, b"mid")
                self.frame(0, b"two ", False)
                self.frame(0, b"three")
            elif data == b"ping":
                self.frame(9, b"are you there")
                self.frame(1, b"pinged")
            elif data.startswith(b"close:"):
                code, reason = data[6:].split(b":", 1)
                self.frame(8, int(code).to_bytes(2, "big") + reason if int(code) else b"")
                self.rfile.read(1)
                return
            elif data == b"drop":
                return
            elif data.startswith(b"big:"):
                self.frame(2, b"x" * int(data[4:]))
            elif data == b"badtext":
                self.frame(1, b"\xff\xfe")
            else:
                self.frame(op, data)

    def handle_any(self):
        n = int(self.headers.get("Content-Length") or 0)
        data = self.rfile.read(n) if n else b""
        p = self.path
        text = [("Content-Type", "text/plain; charset=utf-8")]
        if p.startswith("/ws") and p != "/wslog" and self.headers.get("Upgrade"):
            self.websocket(p)
        elif p == "/wslog":
            time.sleep(0.3)
            seen, H.wslog[:] = "\n".join(H.wslog), []
            self.send(200, seen.encode(), text)
        elif p.startswith("/conn"):
            self.connections(p, data, text)
        elif p in CHALLENGES:
            self.auth(p, data)
        elif p == "/authlog":
            seen, H.authlog[:] = "\n".join(H.authlog), []
            self.send(200, seen.encode(), text)
        elif p == "/certports":
            self.send(200, ("%d %d" % H.cert_ports).encode(), text)
        elif p == "/whoami":
            who = self.connection.getpeercert() or {}
            self.send(200, ("client %s" % dict(x[0] for x in who.get("subject", ())).get("commonName", "-")).encode(), text)
        elif p == "/h2port":
            self.send(200, str(H.h2_port).encode(), text)
        elif p.startswith("/sts"):	# /sts?max-age=100;includeSubDomains
            import urllib.parse
            value = urllib.parse.unquote(p.partition("?")[2])
            self.send(200, b"secured" if hasattr(self.connection, "getpeercert") else b"plain", text + ([("Strict-Transport-Security", value)] if value else []))
        elif p == "/hello":
            self.send(200, b"hello", text)
        elif p == "/echo":
            names = ("accept", "accept-encoding", "connection", "content-type", "content-length", "cookie", "x-test", "x-extra")
            lines = ["%s %s" % (self.command, p)]
            lines += ["%s: %s" % (k.lower(), v) for k, v in sorted(self.headers.items(), key=lambda kv: kv[0].lower()) if k.lower() in names]
            lines.append("body %s" % data.decode("latin-1"))
            self.send(200, "\n".join(lines).encode(), text)
        elif p == "/chunked":
            self.send(200, b"chunked body of some length", text, chunked=True)
        elif p == "/gzip":
            self.send(200, gzip.compress(b"compressed " * 20), text + [("Content-Encoding", "gzip")])
        elif p == "/deflate":
            self.send(200, zlib.compress(b"deflated " * 20), text + [("Content-Encoding", "deflate")])
        elif p.startswith("/status/"):
            self.send(int(p[8:]), b"status", text)
        elif p == "/redirect":
            self.send(302, b"", [("Location", "/hello")])
        elif p in ("/r301", "/r302", "/r303", "/r307", "/r308"):
            self.send(int(p[2:]), b"", [("Location", "/echo")])
        elif p == "/loop":
            self.send(302, b"", [("Location", "/loop")])
        elif p == "/setcookie":
            self.send(200, b"ok", text + [("Set-Cookie", "sid=42; Path=/"), ("Set-Cookie", "lang=ro; Path=/; Max-Age=600")])
        elif p == "/setcookie-redirect":
            self.send(302, b"", [("Set-Cookie", "hop=1; Path=/"), ("Location", "/echo")])
        elif p == "/slow":
            time.sleep(4)
            self.send(200, b"late", text)
        elif p == "/cache":
            H.hits += 1
            self.send(200, b"cache hit %d" % H.hits, text + [("Cache-Control", "max-age=300")])
        elif p == "/nostore":
            H.hits2 += 1
            self.send(200, b"nostore hit %d" % H.hits2, text + [("Cache-Control", "no-store")])
        elif p == "/close":
            self.send_response_only(200)
            self.send_header("Content-Type", "text/html")
            self.send_header("Connection", "close")
            self.end_headers()
            self.wfile.write(b"<html>until close</html>")
            self.close_connection = True
        elif p == "/proxy.pac":
            pac = "function FindProxyForURL(url, host) { return host == 'direct.example' ? 'DIRECT' : 'PROXY 127.0.0.1:%d'; }" % H.proxy_port
            self.send(200, pac.encode(), [("Content-Type", "application/x-ns-proxy-autoconfig")])
        elif p == "/lastconnect":
            self.send(200, H.connect.encode(), text)
        elif p == "/socks":
            self.send(200, H.socks_seen.encode(), text)
        elif p.startswith("/ranged"):	# /ranged[-noetag|-noranges|-plain|-changed|-cut]: a body that can be had in parts
            body = bytes(range(256)) * 1000
            seen = ["%s: %s" % (k, v) for k, v in self.headers.items() if k.lower() in ("range", "if-range", "if-match")]
            H.ranges.append("%s %s" % (p, "; ".join(seen) or "-"))
            start = 0
            m = re.match(r"bytes=(\d+)-", self.headers.get("Range") or "")
            if m and "changed" not in p:
                start = int(m.group(1))
            self.send_response_only(206 if start else 200)
            self.send_header("Content-Type", "application/octet-stream")
            self.send_header("Content-Length", str(len(body) - start))
            if start:
                self.send_header("Content-Range", "bytes %d-%d/%d" % (start, len(body) - 1, len(body)))
            if "plain" not in p:
                if "noetag" not in p:
                    self.send_header("ETag", '"r1"')
                self.send_header("Last-Modified", "Mon, 02 Nov 2026 10:00:00 GMT")
            if "noranges" not in p:
                self.send_header("Accept-Ranges", "bytes")
            self.end_headers()
            if start:
                self.wfile.write(body[start:])
            else:
                self.wfile.write(body[:100000])
                self.wfile.flush()
                time.sleep(0.7 if "cut" in p else 3)
                if "cut" not in p:
                    self.wfile.write(body[100000:])
                self.close_connection = True
        elif p == "/rangelog":
            self.send(200, "\n".join(H.ranges).encode(), text)
            del H.ranges[:]
        elif p in ("/cut", "/half"):	# half of what it says, then gone or silent
            self.send_response_only(200)
            self.send_header("Content-Type", "application/octet-stream")
            self.send_header("Content-Length", "200000")
            self.send_header("ETag", '"e1"')
            self.send_header("Accept-Ranges", "bytes")
            self.end_headers()
            self.wfile.write(b"h" * 100000)
            self.wfile.flush()
            time.sleep(4 if p == "/half" else 0.7)
            self.close_connection = True
        elif p in ("/trickle", "/trickle-gzip", "/trickle-length"):	# three pieces, a pause between them
            pieces = [b"first piece of the body " * 40, b"second piece of the body " * 40, b"third piece of the body " * 40]
            z = zlib.compressobj(wbits=31) if p == "/trickle-gzip" else None
            self.send_response_only(200)
            self.send_header("Content-Type", "application/octet-stream")
            if z:
                self.send_header("Content-Encoding", "gzip")
            if p == "/trickle-length":
                self.send_header("Content-Length", str(sum(map(len, pieces))))
            else:
                self.send_header("Transfer-Encoding", "chunked")
            self.end_headers()
            for i, part in enumerate(pieces):
                if z:
                    part = z.compress(part) + z.flush(zlib.Z_FINISH if i == 2 else zlib.Z_SYNC_FLUSH)
                self.wfile.write(part if p == "/trickle-length" else b"%x\r\n%s\r\n" % (len(part), part))
                self.wfile.flush()
                time.sleep(0.8)
            if p != "/trickle-length":
                self.wfile.write(b"0\r\n\r\n")
        elif p == "/large":
            self.send(200, b"0123456789" * 30000, [("Content-Type", "application/octet-stream"), ("Content-Disposition", 'attachment; filename="big name.bin"')])
        else:
            self.send(404, b"nothing here", text)

    lock = threading.Lock()
    generation = cids = 0
    seen = []
    hits = 0
    hits2 = 0
    http_port = tls_port = proxy_port = 0
    connect = socks_seen = "nothing"
    authlog = []
    cert_ports = (0, 0)
    h2_port = 0
    do_GET = do_POST = do_PUT = do_HEAD = do_DELETE = handle_any


class Server(ThreadingHTTPServer):
    def server_bind(self):	# not HTTPServer's: it looks up the host's name, which takes long on some machines
        socketserver.TCPServer.server_bind(self)
        self.server_name, self.server_port = self.server_address

    def handle_error(self, request, client_address):	# a client that refuses the certificate goes away
        pass


def tunnel(a, b):
    while True:
        r, _, _ = select.select([a, b], [], [], 30)
        if not r:
            return
        for s in r:
            data = s.recv(65536)
            if not data:
                return
            (b if s is a else a).sendall(data)


class Proxy(H):
    """absolute URIs are answered here; CONNECT goes to the HTTPS server, whatever the host"""

    cid = None
    nreq = 0

    def connections(self, p, data, text):
        """which connection a request came over: each answer names it and its turn; /connlog tells what arrived, /connreset starts counting again"""
        with H.lock:
            if p == "/connreset":
                H.generation += 1
                H.cids = 0
                H.seen = []
            if self.cid is None or self.cid[0] != H.generation:
                H.cids += 0 if p in ("/connlog", "/connreset") else 1
                self.cid = (H.generation, H.cids)
                self.nreq = 0
            self.nreq += 1
            name = "conn %d turn %d" % (self.cid[1], self.nreq)
            if p not in ("/connlog", "/connreset"):
                H.seen.append("%s %s %s" % (name, self.command, p))
        if p == "/connlog":
            self.send(200, "\n".join(H.seen).encode(), text + [("Connection", "close")])
        elif p == "/connreset":
            self.send(200, b"", text + [("Connection", "close")])
        elif p.startswith("/conn/wait"):
            time.sleep(1)
            self.send(200, name.encode(), text)
        elif p == "/conn/close":
            self.send(200, name.encode(), text + [("Connection", "close")])
            self.close_connection = True
        elif p == "/conn/10":
            self.wfile.write(b"HTTP/1.0 200 OK\r\nContent-Length: %d\r\n\r\n%s" % (len(name), name.encode()))
        elif p == "/conn/drop":	# closed after the answer, without a word
            self.send(200, name.encode(), text)
            self.close_connection = True
        elif p == "/conn/die":	# a connection used before is closed without an answer
            if self.nreq > 1:
                self.close_connection = True
            else:
                self.send(200, name.encode(), text)
        elif p == "/conn/dead":
            self.close_connection = True
        elif p == "/conn/chunked":
            self.send(200, name.encode(), text, chunked=True)
        elif p.startswith("/conn/status/"):
            code = int(p[13:])
            self.send(code, b"" if code in (204, 304) else name.encode(), text)
        elif p == "/conn/extra":	# more bytes than it says
            self.send_response_only(200)
            self.send_header("Content-Length", str(len(name)))
            self.end_headers()
            self.wfile.write(name.encode() + b"junk")
        elif p == "/conn/large":
            self.send(200, b"x" * 3000000, text)
        else:
            self.send(200, name.encode(), text)

    def handle_any(self):
        n = int(self.headers.get("Content-Length") or 0)
        if n:
            self.rfile.read(n)
        if self.path.startswith("http://auth."):
            value = self.headers.get("Proxy-Authorization")
            H.authlog.append("proxy %s %s %s" % (self.command, self.path, value.split(" ")[0] if value else "-"))
            if not authorised(value, "Basic", "proxy realm", self.command):
                self.send(407, b"proxy: who are you", [("Proxy-Authenticate", 'Basic realm="proxy realm"')])
                return
        lines = ["proxy got %s %s" % (self.command, self.path)]
        lines += ["%s: %s" % (k.lower(), v) for k, v in sorted(self.headers.items(), key=lambda kv: kv[0].lower())
                  if k.lower() in ("host", "connection", "proxy-connection", "proxy-authorization", "accept-encoding")]
        self.send(200, "\n".join(lines).encode(), [("Content-Type", "text/plain")])

    def do_CONNECT(self):
        H.connect = "%s %s %s\n" % (self.command, self.path, self.request_version) + "\n".join(
            sorted("%s%s" % (k.lower(), ": " + v if k.lower() != "user-agent" else "") for k, v in self.headers.items() if v))
        self.close_connection = True
        if self.path.startswith("refused.example:"):
            self.send(403, b"no", [])
            return
        if self.path.startswith("auth."):
            value = self.headers.get("Proxy-Authorization")
            H.authlog.append("proxy CONNECT %s %s" % (self.path, value.split(" ")[0] if value else "-"))
            if not authorised(value, "Basic", "proxy realm", "CONNECT"):
                self.close_connection = False
                self.send_response_only(407)
                self.send_header("Proxy-Authenticate", 'Basic realm="proxy realm"')
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
        other = socket.create_connection(("127.0.0.1", H.h2_port if self.path.startswith("two.") else H.tls_port))
        self.wfile.write(b"HTTP/1.1 200 Connection established\r\n\r\n")
        tunnel(self.connection, other)
        other.close()

    do_GET = do_POST = do_PUT = do_HEAD = do_DELETE = handle_any


class Socks(socketserver.BaseRequestHandler):
    def take(self, n):
        b = b""
        while len(b) < n:
            c = self.request.recv(n - len(b))
            if not c:
                raise OSError("closed")
            b += c
        return b

    def handle(self):
        ver, n = self.take(2)
        methods = self.take(n)
        self.request.sendall(b"\x05\x00")
        ver, cmd, _, kind = self.take(4)
        if kind == 3:
            host = self.take(self.take(1)[0]).decode()
        else:
            host = socket.inet_ntop(socket.AF_INET if kind == 1 else socket.AF_INET6, self.take(4 if kind == 1 else 16))
        port = int.from_bytes(self.take(2), "big")
        H.socks_seen = "socks %d cmd %d type %d host %s port %d" % (ver, cmd, kind, host, port)
        other = socket.create_connection(("127.0.0.1", H.tls_port if port == 443 else H.http_port))
        self.request.sendall(b"\x05\x00\x00\x01\x7f\x00\x00\x01\x00\x00")
        tunnel(self.request, other)
        other.close()


def start(server):
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server.server_address[1]


server = Server(("127.0.0.1", 0), H)	# a port nobody else has
H.http_port = server.server_address[1]
ports = [H.http_port]
if len(sys.argv) > 2:
    secure = Server(("127.0.0.1", 0), H)
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain(sys.argv[1], sys.argv[2])
    secure.socket = context.wrap_socket(secure.socket, server_side=True, do_handshake_on_connect=False)
    H.tls_port = start(secure)
    H.proxy_port = start(Server(("127.0.0.1", 0), Proxy))
    socketserver.ThreadingTCPServer.daemon_threads = True
    socks = start(socketserver.ThreadingTCPServer(("127.0.0.1", 0), Socks))
    ports += [H.tls_port, H.proxy_port, socks]
    # HTTP/2, where the h2 package is (python3 -I leaves the user's own packages out: add them last)
    sys.path.append(site.getusersitepackages())
    try:
        sys.path.append(os.path.dirname(os.path.abspath(__file__)))
        import h2server
    except ImportError as why:
        print("no HTTP/2: %s" % why, file=sys.stderr)
    else:
        class Two(Server):
            def finish_request(self, request, address):
                request.do_handshake()
                if request.selected_alpn_protocol() == "h2":
                    h2server.serve(request)
                else:
                    H(request, address, self)

        two = Two(("127.0.0.1", 0), H)
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.load_cert_chain(sys.argv[1], sys.argv[2])
        context.set_alpn_protocols(["h2", "http/1.1"])
        two.socket = context.wrap_socket(two.socket, server_side=True, do_handshake_on_connect=False)
        H.h2_port = start(two)
    # client.pem beside the certificate: two more servers, one that takes a client certificate and one that wants it
    client = os.path.join(os.path.dirname(os.path.abspath(sys.argv[1])), "client.pem")
    if os.path.exists(client):
        both = []
        for mode in (ssl.CERT_OPTIONAL, ssl.CERT_REQUIRED):
            server_ = Server(("127.0.0.1", 0), H)
            context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
            context.maximum_version = ssl.TLSVersion.TLSv1_2
            context.load_cert_chain(sys.argv[1], sys.argv[2])
            context.load_verify_locations(client)
            context.verify_mode = mode
            server_.socket = context.wrap_socket(server_.socket, server_side=True, do_handshake_on_connect=False)
            both.append(start(server_))
        H.cert_ports = tuple(both)
print(*ports, flush=True)
server.serve_forever()
