import socketserver
#!/usr/bin/env python3
"""The HTTP/1.1 server of urltest.m: python3 -I httpserver.py, prints the port it listens on"""
import gzip, sys, time, zlib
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
        elif p == "/large":
            self.send(200, b"0123456789" * 30000, [("Content-Type", "application/octet-stream"), ("Content-Disposition", 'attachment; filename="big name.bin"')])
        else:
            self.send(404, b"nothing here", text)

    hits = 0
    hits2 = 0
    do_GET = do_POST = do_PUT = do_HEAD = do_DELETE = handle_any


class Server(ThreadingHTTPServer):
    def server_bind(self):	# not HTTPServer's: it looks up the host's name, which takes long on some machines
        socketserver.TCPServer.server_bind(self)
        self.server_name, self.server_port = self.server_address


server = Server(("127.0.0.1", 0), H)	# a port nobody else has
print(server.server_port, flush=True)
server.serve_forever()
