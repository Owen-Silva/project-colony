# Lane v021-mp-lag: a TCP proxy that delays every byte by a one-way delay (+- jitter) in BOTH directions, so a guest
# connected through it sees a round trip of about 2 x one_way ms. Byte order is kept (a later chunk never overtakes an
# earlier one, like TCP head-of-line blocking). The delay is read from CTRL (a text file "one_way_ms jitter_ms"), re-read
# every 200 ms, so a soak can change the ping while players are connected.
# python3 tools/qa/mplag_proxy.py LISTEN_PORT TARGET_PORT CTRL_FILE
import asyncio, os, random, socket, sys, time

LISTEN, TARGET, CTRL = int(sys.argv[1]), int(sys.argv[2]), sys.argv[3]
_cache = [0.0, 0.0, 0.0]   # read at, one_way, jitter


def params():
    now = time.monotonic()
    if now - _cache[0] > 0.2:
        _cache[0] = now
        try:
            a = open(CTRL).read().split()
            _cache[1], _cache[2] = float(a[0]), float(a[1]) if len(a) > 1 else 0.0
        except Exception:
            pass
    return _cache[1], _cache[2]


def nodelay(w):
    s = w.get_extra_info("socket")
    if s is not None:
        s.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)


async def pipe(reader, writer):
    q = asyncio.Queue()
    last = [0.0]

    async def rd():
        try:
            while True:
                data = await reader.read(65536)
                if not data:
                    break
                ow, jit = params()
                d = max(0.0, ow + random.uniform(-jit, jit)) / 1000.0
                due = max(time.monotonic() + d, last[0])
                last[0] = due
                q.put_nowait((due, data))
        finally:
            q.put_nowait((0.0, None))

    async def wr():
        while True:
            due, data = await q.get()
            if data is None:
                break
            wait = due - time.monotonic()
            if wait > 0:
                await asyncio.sleep(wait)
            writer.write(data)
            await writer.drain()
        try:
            writer.close()
        except Exception:
            pass

    await asyncio.gather(rd(), wr(), return_exceptions=True)


async def handle(cr, cw):
    try:
        sr, sw = await asyncio.open_connection("127.0.0.1", TARGET)
    except Exception as e:
        print("proxy: connect failed", e, flush=True)
        cw.close()
        return
    nodelay(cw)
    nodelay(sw)
    print("proxy: guest connected", flush=True)
    await asyncio.gather(pipe(cr, sw), pipe(sr, cw), return_exceptions=True)
    print("proxy: guest closed", flush=True)


async def main():
    srv = await asyncio.start_server(handle, "127.0.0.1", LISTEN)
    print("proxy: %d -> %d ctrl %s" % (LISTEN, TARGET, CTRL), flush=True)
    async with srv:
        await srv.serve_forever()


asyncio.run(main())
