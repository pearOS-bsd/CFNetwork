# The HTTP/2 side of httpserver.py (needs the h2 package, https://github.com/python-hyper/h2): a TLS server that offers h2 and http/1.1.
import itertools, ssl

import h2.config, h2.connection, h2.events, h2.exceptions

connections = itertools.count(1)


def serve(sock):
    """one h2 connection"""
    number = next(connections)
    c = h2.connection.H2Connection(h2.config.H2Configuration(client_side=False, header_encoding="utf-8"))
    c.initiate_connection()
    sock.sendall(c.data_to_send())
    requests, pending = {}, {}

    def push(sid):
        """as much of the answer as the window of the stream allows"""
        while sid in pending:
            data = pending[sid]
            n = min(len(data), c.local_flow_control_window(sid), c.max_outbound_frame_size)
            if data and not n:
                return
            c.send_data(sid, data[:n], end_stream=n == len(data))
            if n == len(data):
                del pending[sid]
            else:
                pending[sid] = data[n:]

    heads = set()
    closing = []

    def answer(sid, status, body, more=()):
        if sid in heads:
            c.send_headers(sid, [(":status", str(status)), ("content-length", str(len(body)))] + list(more), end_stream=True)
            return
        c.send_headers(sid, [(":status", str(status)), ("content-type", "text/plain"), ("content-length", str(len(body)))] + list(more))
        pending[sid] = body
        push(sid)

    def handle(sid):
        headers, body = requests.pop(sid)
        h = dict(headers)
        path = h[":path"]
        if h[":method"] == "HEAD":
            heads.add(sid)
        if path == "/hello":
            answer(sid, 200, b"hello", [("X-Upper".lower(), "Kept"), ("x-twice", "one"), ("x-twice", "two")])
        elif path == "/headers":
            seen = "\n".join("%s: %s" % (k, v.rsplit(":", 1)[0] if k == ":authority" else v.replace("gzip, deflate, br", "gzip, deflate"))
                             for k, v in sorted(headers, key=lambda x: (not x[0].startswith(":"), "" if x[0].startswith(":") else x[0])))
            answer(sid, 200, seen.encode())
        elif path == "/conn":
            answer(sid, 200, ("connection %d stream %d" % (number, sid)).encode())
        elif path == "/echo":
            answer(sid, 200, b"got " + bytes(body))
        elif path == "/count":
            answer(sid, 200, ("got %d bytes" % len(body)).encode())
        elif path == "/big":
            answer(sid, 200, b"x" * 300000)
        elif path == "/redirect":
            answer(sid, 302, b"", [("location", "/hello")])
        elif path == "/reset":
            c.reset_stream(sid, error_code=2)
        elif path == "/goaway":
            c.close_connection(last_stream_id=0)
        elif path == "/basic":
            if h.get("authorization") == "Basic YWxpY2U6c2VjcmV0":
                answer(sid, 200, b"welcome " + bytes(body))
            else:
                answer(sid, 401, b"who are you", [("www-authenticate", 'Basic realm="two realm"')])
        elif path == "/close":
            answer(sid, 200, ("connection %d, closing" % number).encode())
            closing.append(True)
        elif path == "/cookie":
            answer(sid, 200, b"set", [("set-cookie", "a=1; Path=/"), ("set-cookie", "b=2; Path=/")])
        else:
            answer(sid, 404, b"no such page")

    try:
        while True:
            data = sock.recv(65536)
            if not data:
                break
            for e in c.receive_data(data):
                if isinstance(e, h2.events.RequestReceived):
                    requests[e.stream_id] = (e.headers, bytearray())
                elif isinstance(e, h2.events.DataReceived):
                    requests[e.stream_id][1].extend(e.data)
                    c.acknowledge_received_data(e.flow_controlled_length, e.stream_id)
                elif isinstance(e, h2.events.StreamEnded):
                    handle(e.stream_id)
                elif isinstance(e, h2.events.WindowUpdated):
                    for sid in list(pending):
                        push(sid)
            sock.sendall(c.data_to_send())
            if closing and not pending:
                break
    except (OSError, ssl.SSLError, h2.exceptions.H2Error):
        pass
