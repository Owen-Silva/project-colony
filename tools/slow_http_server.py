#!/usr/bin/env python3
"""A throttled HTTP file server for the updater's slow-link gate (tools/cloud_updater_slow.sh; lane updater-dl).

Serves files under --dir at no more than --rate bytes per second per response (a slow home link), answers
"Range: bytes=N-" and "bytes=N-M" with 206 + Content-Range (or 416 past the end), and can break one download on
purpose:
  --drop-at N   the first response that would send byte N closes the connection right there (a dropped link);
  --stall-at N  the first response that would send byte N stops sending there and holds the connection open,
                silent, for --stall-s seconds before closing it (a stalled link: the client's watchdog must act).
Both apply once per server run, to the file named by --break-file (default: every file over 1 MB).
Every response is logged to stderr: "GET <path> range=<start>-<end> -> <code> sent=<bytes> <what> <seconds> s"
(<end> = the last byte the response covers).
"""
import argparse
import os
import socket
import struct
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

ARGS = None
LOCK = threading.Lock()
USED = {"drop": False, "stall": False}


def log(msg):
    sys.stderr.write(time.strftime("%H:%M:%S ") + msg + "\n")
    sys.stderr.flush()


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt, *a):
        pass

    def do_GET(self):
        rel = self.path.split("?", 1)[0].lstrip("/")
        path = os.path.realpath(os.path.join(ARGS.dir, rel))
        root = os.path.realpath(ARGS.dir)
        if not path.startswith(root + os.sep) or not os.path.isfile(path):
            self.send_response(404)
            self.send_header("Content-Length", "0")
            self.end_headers()
            log("GET /%s -> 404" % rel)
            return
        size = os.path.getsize(path)
        start, end = 0, size - 1
        rng = self.headers.get("Range", "")
        part = rng[6:].split("-") if rng.startswith("bytes=") else []
        if len(part) == 2 and part[0].isdigit() and (part[1] == "" or part[1].isdigit()):
            start = int(part[0])
            if part[1] != "":
                end = min(int(part[1]), size - 1)
            if start >= size or end < start:
                self.send_response(416)
                self.send_header("Content-Range", "bytes */%d" % size)
                self.send_header("Content-Length", "0")
                self.end_headers()
                log("GET /%s range=%d- -> 416" % (rel, start))
                return
            self.send_response(206)
            self.send_header("Content-Range", "bytes %d-%d/%d" % (start, end, size))
        else:
            rng = ""
            self.send_response(200)
        self.send_header("Content-Length", str(end + 1 - start))
        self.send_header("Content-Type", "application/octet-stream")
        self.send_header("Accept-Ranges", "bytes")
        self.end_headers()
        breakable = (os.path.basename(path) == ARGS.break_file) if ARGS.break_file else size > (1 << 20)
        stop, what = end + 1, "full"
        with LOCK:
            for kind, at in (("drop", ARGS.drop_at), ("stall", ARGS.stall_at)):
                if breakable and at > 0 and not USED[kind] and start < at <= end:
                    USED[kind] = True
                    stop, what = at, kind
                    break
        t0 = time.time()
        sent = 0
        step = max(1024, ARGS.rate // 20)
        with open(path, "rb") as f:
            f.seek(start)
            try:
                while start + sent < stop:
                    n = min(step, stop - start - sent)
                    buf = f.read(n)
                    if not buf:
                        break
                    self.wfile.write(buf)
                    sent += len(buf)
                    ahead = sent / float(ARGS.rate) - (time.time() - t0)
                    if ahead > 0:
                        time.sleep(ahead)
            except (BrokenPipeError, ConnectionResetError, ConnectionAbortedError, OSError) as e:
                what = "client closed (%s)" % e.__class__.__name__
        if what == "stall":
            log("GET /%s stalling at byte %d for %d s" % (rel, stop, ARGS.stall_s))
            time.sleep(ARGS.stall_s)
        if what in ("drop", "stall"):
            try:   # an abrupt close (RST), like a link that went away
                self.connection.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack("ii", 1, 0))
            except OSError:
                pass
            self.close_connection = True
        log("GET /%s range=%d-%d -> %d sent=%d %s %.1f s" % (rel, start, end, 206 if rng else 200, sent, what, time.time() - t0))


class Server(ThreadingHTTPServer):
    # HTTPServer sets SO_REUSEADDR. On Windows that lets this server bind a port another process still listens on, and
    # the client may land on the old listener (run 50243478623: case C's server saw 0 requests). Bind exclusively there,
    # so a held port fails loudly here instead.
    allow_reuse_address = os.name != "nt"

    def server_bind(self):
        if os.name == "nt" and hasattr(socket, "SO_EXCLUSIVEADDRUSE"):
            self.socket.setsockopt(socket.SOL_SOCKET, socket.SO_EXCLUSIVEADDRUSE, 1)
        super().server_bind()


def main():
    global ARGS
    p = argparse.ArgumentParser()
    p.add_argument("--port", type=int, required=True)
    p.add_argument("--dir", required=True)
    p.add_argument("--rate", type=int, default=300000, help="bytes per second per response")
    p.add_argument("--drop-at", type=int, default=0)
    p.add_argument("--stall-at", type=int, default=0)
    p.add_argument("--stall-s", type=int, default=70)
    p.add_argument("--break-file", default="")
    ARGS = p.parse_args()
    srv = Server(("127.0.0.1", ARGS.port), Handler)
    srv.daemon_threads = True
    log("serving %s on 127.0.0.1:%d at %d B/s drop-at=%d stall-at=%d" % (ARGS.dir, ARGS.port, ARGS.rate, ARGS.drop_at, ARGS.stall_at))
    srv.serve_forever()


if __name__ == "__main__":
    main()
