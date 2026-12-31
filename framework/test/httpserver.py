#!/usr/bin/env python3
"""The servers of urltest.m: python3 -I httpserver.py [CERT KEY], prints the ports it listens on: HTTP; with a certificate also HTTPS, an HTTP proxy
(absolute URIs and CONNECT) and a SOCKS 5 proxy.  Both proxies take any host name and serve it themselves, so no name has to resolve."""
import gzip, select, socket, socketserver, ssl, sys, threading, time, zlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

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

    def handle_any(self):
        n = int(self.headers.get("Content-Length") or 0)
        data = self.rfile.read(n) if n else b""
        p = self.path
        text = [("Content-Type", "text/plain; charset=utf-8")]
        if p == "/hello":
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
        elif p == "/large":
            self.send(200, b"0123456789" * 30000, [("Content-Type", "application/octet-stream"), ("Content-Disposition", 'attachment; filename="big name.bin"')])
        else:
            self.send(404, b"nothing here", text)

    hits = 0
    hits2 = 0
    http_port = tls_port = proxy_port = 0
    connect = socks_seen = "nothing"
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

    def handle_any(self):
        n = int(self.headers.get("Content-Length") or 0)
        if n:
            self.rfile.read(n)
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
        other = socket.create_connection(("127.0.0.1", H.tls_port))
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
print(*ports, flush=True)
server.serve_forever()
