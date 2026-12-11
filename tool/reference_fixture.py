"""Loopback HTTP/TLS fixtures shared by the desktop authenticated-reference checks."""

import http.server
import re
import ssl
import struct
import sys
import threading
import urllib.parse


TOKEN = "lineup-synthetic-reference-test"
SESSION_PREFIX = "/video/:/transcode/universal/session/synthetic-reference/base"


class Server(http.server.ThreadingHTTPServer):
    daemon_threads = True
    block_on_close = False
    allow_session = False

    def __init__(self, *args, **kwargs):
        super().__init__(*args, **kwargs)
        self.lock = threading.Lock()
        self.responses_finished = threading.Condition(self.lock)
        self.failed = False
        self.errors = []
        self.errors_omitted = 0
        self.accepted_connections = 0
        self.total_accepted_connections = 0
        self.response_records = []
        self.track_bodies = False

    def wait_for_responses(self, paths, timeout):
        """Snapshot finished write attempts, or incomplete records at the deadline."""
        with self.responses_finished:
            self.responses_finished.wait_for(
                lambda: all(row["finished"] for row in self.response_records if row["path"] in paths),
                timeout=timeout)
            return [dict(row) for row in self.response_records if row["path"] in paths]

    def record_error(self, error, phase):
        # Keep peer disconnects distinct from fixture faults. In particular,
        # the wrong-CA client can close before sending any HTTP request.
        if isinstance(error, (ConnectionResetError, BrokenPipeError, ssl.SSLEOFError)):
            code = "peer_disconnect"
        elif (phase == "tls_accept" and isinstance(error, ssl.SSLError) and
              getattr(error, "reason", None) in ("TLSV1_ALERT_UNKNOWN_CA", "SSLV3_ALERT_BAD_CERTIFICATE")):
            code = "certificate_rejected"
        else:
            code = "unexpected_error"
        # Never include exception text, arbitrary class names, addresses, or
        # traceback data: these can contain request URLs or credentials.
        classes = (ConnectionResetError, BrokenPipeError, ssl.SSLEOFError,
                   ssl.SSLError, TimeoutError, OSError, RuntimeError, ValueError)
        category = next((kind.__name__ for kind in classes if isinstance(error, kind)), "Exception")
        diagnostic = {"phase": phase, "code": code, "exception": category}
        for name in ("errno", "winerror"):
            value = getattr(error, name, None)
            diagnostic[name] = value if type(value) is int else None
        with self.lock:
            if code == "unexpected_error":
                self.failed = True
            for entry in self.errors:
                if all(entry[key] == value for key, value in diagnostic.items()):
                    entry["count"] += 1
                    break
            else:
                if len(self.errors) < 16:
                    self.errors.append({**diagnostic, "count": 1})
                else:
                    self.errors_omitted += 1

    def handle_error(self, *_):
        self.record_error(sys.exc_info()[1], "handler")

    def get_request(self):
        connection, address = super().get_request()
        with self.lock:
            self.accepted_connections += 1
            self.total_accepted_connections += 1
        connection.settimeout(3)
        if self.context is None:
            return connection, address
        try:
            return self.context.wrap_socket(connection, server_side=True), address
        except Exception as error:
            connection.close()
            self.record_error(error, "tls_accept")
            # BaseServer consumes OSError from get_request, without calling
            # handle_error. Record it above, including unexpected runtime
            # faults, and let the listener continue without a raw traceback.
            raise OSError("fixture_tls_accept_failed") from None
        except BaseException:
            connection.close()
            raise


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_GET(self):
        self.serve_resource(send_body=True)

    def do_HEAD(self):
        self.serve_resource(send_body=False)

    def serve_resource(self, send_body):
        range_header = self.headers.get("Range")
        decoded_path = urllib.parse.unquote(self.path)
        token_url = TOKEN in decoded_path or "x-plex-token" in decoded_path.lower()
        with self.server.lock:
            self.server.requests.append((self.path, any(name.lower() == "x-plex-token" or TOKEN in value
                                                  for name, value in self.headers.items()), token_url))
            if range_header:
                self.server.range_requests = getattr(self.server, "range_requests", 0) + 1
        session = self.server.allow_session and self.path.startswith(SESSION_PREFIX + "/")
        if (self.server.authenticated and not session and
                self.headers.get("X-Plex-Token") != TOKEN):
            self.send_response(401)
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        if (self.path.startswith("/redirect") or
                self.path in getattr(self.server, "redirect_paths", ())):
            self.send_response(302)
            self.send_header("Location", self.server.redirect)
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        body, content_type = self.server.files.get(self.path, (b"", "application/octet-stream"))
        size = len(body)
        first, last = 0, size - 1
        # The adversarial nested probe serves its complete tiny bodies with 200
        # even if a client asks for a range, matching the measured control.
        if self.path in getattr(self.server, "whole_body_paths", ()):
            range_header = None
        partial = bool(range_header and size)
        if partial:
            match = re.fullmatch(r"bytes=(\d*)-(\d*)", range_header)
            valid = match is not None and any(match.groups())
            if valid:
                start, end = match.groups()
                if start:
                    first = int(start)
                    last = min(int(end), size - 1) if end else size - 1
                    valid = first < size and first <= last
                else:
                    suffix = int(end)
                    valid = suffix > 0
                    first = max(0, size - suffix)
            if not valid:
                self.send_response(416)
                self.send_header("Content-Range", f"bytes */{size}")
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
            with self.server.lock:
                self.server.partial_responses = getattr(self.server, "partial_responses", 0) + 1
        status = 206 if partial else 200 if body else 404
        response_record = None
        if self.server.track_bodies:
            response_record = {"path": self.path, "method": self.command, "status": status,
                               "bytes": 0, "complete": False, "finished": False}
            with self.server.lock:
                self.server.response_records.append(response_record)
        written, complete = 0, False
        try:
            self.send_response(status)
            self.send_header("Accept-Ranges", "bytes")
            self.send_header("Content-Type", content_type)
            self.send_header("Content-Length", str(last - first + 1 if size else 0))
            if partial:
                self.send_header("Content-Range", f"bytes {first}-{last}/{size}")
            self.end_headers()
            if send_body:
                payload = body[first:last + 1]
                written = self.wfile.write(payload)
                self.wfile.flush()
                complete = written == len(payload)
        finally:
            if response_record is not None:
                with self.server.responses_finished:
                    response_record.update(bytes=written, complete=complete, finished=True)
                    self.server.responses_finished.notify_all()


def atom(name, body):
    return struct.pack(">I", len(body) + 8) + name.encode("ascii") + body


def finish_servers(servers, threads):
    for index, server in enumerate(servers):
        # A thread may have failed to start. shutdown() waits for serve_forever.
        if index < len(threads) and threads[index].is_alive():
            server.shutdown()
        server.server_close()
    for thread in threads:
        thread.join(timeout=3)
        if thread.is_alive():
            raise RuntimeError("server termination timed out")
    # TLS accept runs on the listener thread and can record an error after
    # the final per-case audit. Its completed sticky failure must still fail
    # the matrix, even if every earlier row had a clean snapshot.
    for server in servers:
        with server.lock:
            if server.failed:
                raise RuntimeError("fixture_server_error")


def direct_cases(root, duration, a, b):
    origin_a = f"https://127.0.0.1:{a.server_port}"
    origin_b = f"https://127.0.0.1:{b.server_port}"
    hostname_b = f"https://localhost:{b.server_port}"

    def hls(url):
        return (f"#EXTM3U\n#EXT-X-TARGETDURATION:{duration}\n#EXTINF:{duration},\n" + url + "\n#EXT-X-ENDLIST\n").encode()

    dash = (root / "media.mpd").read_text(encoding="utf-8")
    dash = dash.replace('initialization="', 'initialization="' + origin_b + "/")
    dash = dash.replace('media="', 'media="' + origin_b + "/")
    cases = [
        ("mp4", "/media.mp4", None, True),
        ("mkv", "/media.mkv", None, True),
        ("hls-hostname", "/hostname.m3u8", hls(hostname_b + "/segment.ts"), False),
        ("hls-port", "/port.m3u8", hls(origin_b + "/segment.ts"), False),
        ("hls-same-origin", "/same.m3u8", hls(origin_a + "/segment.ts"), False),
        ("hls-master", "/master.m3u8", ("#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=100000\n" + origin_b + "/child.m3u8\n").encode(), False),
        ("hls-key", "/key.m3u8", ("#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI=\"" + origin_b + "/key.bin\"\n" + hls(origin_b + "/segment.ts").decode().split("\n", 1)[1]).encode(), False),
        ("dash", "/media.mpd", dash.encode(), False),
        ("playlist", "/playlist.m3u", ("#EXTM3U\n" + origin_b + "/media.mp4\n").encode(), False),
        ("edl", "/media.edl", ("# mpv EDL v0\n" + origin_b + "/media.mp4\n").encode(), False),
        ("cue", "/media.cue", ('FILE "' + origin_b + '/media.mp4" WAVE\n  TRACK 01 AUDIO\n    INDEX 01 00:00:00\n').encode(), False),
        ("mov-reference", "/reference.mov", atom("moov", atom("rmra", atom("rmda", atom("rdrf", b"\0\0\0\0url " + struct.pack(">I", len(origin_b + "/media.mp4") + 1) + (origin_b + "/media.mp4\0").encode())))), False),
        ("concat", "/media.ffconcat", ("ffconcat version 1.0\nfile '" + origin_b + "/media.mp4'\n").encode(), False),
        ("concat-relative", "/relative.ffconcat", b"ffconcat version 1.0\nfile 'media.mp4'\n", False),
        ("imf", "/cpl.xml", b"<CompositionPlaylist><Id>urn:uuid:00000000-0000-0000-0000-000000000001</Id><ContentTitle>synthetic</ContentTitle><EditRate>10 1</EditRate><SegmentList/></CompositionPlaylist>", False),
        ("sdp", "/media.sdp", ("v=0\no=- 0 0 IN IP4 127.0.0.1\ns=synthetic\nc=IN IP4 127.0.0.1\nt=0 0\nm=video 0 RTP/AVP 96\na=rtpmap:96 H264/90000\na=control:" + origin_b + "/media.mp4\n").encode(), None),
        ("vobsub", "/sidecar.idx", b"# VobSub index file, v7 (do not modify this line!)\nsize: 64x64\nid: en, index: 0\ntimestamp: 00:00:00:000, filepos: 000000000\n", False),
        ("redirect-https", "/redirect-https", None, False),
        ("redirect-http", "/redirect-http", None, False),
    ]
    b.files["/child.m3u8"] = (hls(origin_b + "/segment.ts"), "application/vnd.apple.mpegurl")
    b.files["/key.bin"] = (bytes(16), "application/octet-stream")
    a.files["/sidecar.sub"] = (b"invalid synthetic subtitle", "application/octet-stream")
    return origin_a, origin_b, cases
