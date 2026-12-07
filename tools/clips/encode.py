#!/usr/bin/env python3
"""Encode a PNG frame folder into a seamless landing-page loop: BASE.webm (VP9), BASE.mp4 (H.264, yuv420p,
faststart) and BASE.jpg (poster = first frame, 4:4:4 JPEG so pixel edges keep their colour).

usage: encode.py SRC_DIR BASE SECONDS FADE WEBM_MAX_BYTES MP4_MAX_BYTES
  SRC_DIR holds f00000.png.. at 30 fps.
  FADE > 0: SRC has (SECONDS + FADE) * 30 frames. Output frame k = src[FADE*30 + k]; over the last FADE seconds
    it cross-fades into src[0 ..] (the frames just BEFORE the output's first frame), so the last frame flows
    into the first. Anything that repeats every SECONDS shows no ghost at all.
  FADE = 0: SRC has SECONDS * 30 + 1 frames; the extra one (= one period after frame 0) is only used to check
    that the loop is seamless by period.
Each format is retried at a higher CRF until it fits its byte budget. Prints LOOPCHECK / ENCODE lines.
env SMALL=K:S  deliver at the design's art scale: the 1x art is taken from the master by sampling the centre pixel
    of every KxK block (K = the design's screen px per art px), then shown S x bigger (nearest neighbour), e.g.
    SMALL=3:2 turns 1920x1080 (k 3) into 1280x720 = 2 px per art px (so 4:2:0 chroma still has one sample per art px).
env MODE=probe  CRF probe instead of a clip: every frame (no loop), every CRF of WEBM_CRFS / MP4_CRFS, at full size and
    (if SMALL) small size: BASE.full.cNN.webm ..; prints PROBE lines with the size projected to PROJ_SECS seconds.
numpy is needed for SMALL only."""
import os, re, subprocess, sys

FPS = 30
src, base, secs, fade, webm_max, mp4_max = sys.argv[1], sys.argv[2], float(sys.argv[3]), float(sys.argv[4]), int(sys.argv[5]), int(sys.argv[6])
name = os.path.basename(base)
N = round(secs * FPS)
F = round(fade * FPS)
os.makedirs(os.path.dirname(base), exist_ok=True)
chk = os.path.join(os.path.dirname(os.path.dirname(base)), "check")
os.makedirs(chk, exist_ok=True)
pat = os.path.join(src, "f%05d.png")
lossless = base + ".lossless.mkv"


def ff(*args):
    r = subprocess.run(["ffmpeg", "-hide_banner", "-loglevel", "error", "-y", *args], capture_output=True, text=True)
    if r.returncode != 0:
        print("FFMPEG FAIL", " ".join(args)[:300], r.stderr[-800:])
    return r


def psnr(a, b):
    r = subprocess.run(["ffmpeg", "-hide_banner", "-i", a, "-i", b, "-lavfi", "psnr", "-f", "null", "-"], capture_output=True, text=True)
    m = re.search(r"average:(\S+)", r.stderr)
    return m.group(1) if m else "?"


def frame_png(video, idx, out):
    ff("-i", video, "-vf", f"select=eq(n\\,{idx})", "-frames:v", "1", out)




def make_small(src_mkv, dst_mkv, spec=None):
    """Centre pixel of every KxK block (the art px), each shown SxS (nearest): exact pixel art at a smaller size."""
    import numpy as np
    k, sc = (int(x) for x in (spec or os.environ["SMALL"]).split(":"))
    w, h = (int(x) for x in subprocess.run(["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries", "stream=width,height",
                                            "-of", "csv=p=0", src_mkv], capture_output=True, text=True).stdout.strip().split(","))
    dec = subprocess.Popen(["ffmpeg", "-hide_banner", "-loglevel", "error", "-i", src_mkv, "-f", "rawvideo", "-pix_fmt", "rgb24", "-"],
                           stdout=subprocess.PIPE)
    enc = subprocess.Popen(["ffmpeg", "-hide_banner", "-loglevel", "error", "-y", "-f", "rawvideo", "-pix_fmt", "rgb24",
                            "-s", f"{w // k * sc}x{h // k * sc}", "-framerate", str(FPS), "-i", "-", "-c:v", "ffv1", "-pix_fmt", "bgr0", dst_mkv],
                           stdin=subprocess.PIPE)
    fs, c = w * h * 3, k // 2
    nfr = 0
    while True:
        b = dec.stdout.read(fs)
        if len(b) < fs:
            break
        a = np.frombuffer(b, np.uint8).reshape(h, w, 3)[c::k, c::k]
        enc.stdin.write(np.ascontiguousarray(a.repeat(sc, 0).repeat(sc, 1)).tobytes())
        nfr += 1
    enc.stdin.close()
    enc.wait()
    dec.wait()
    print(f"SMALL {name}: {nfr} frames {w}x{h} -> art {w // k}x{h // k} (centre of each {k}x{k}) -> {w // k * sc}x{h // k * sc} (nearest x{sc})")


def vp9(c, extra):
    return ["-c:v", "libvpx-vp9", "-crf", str(c), "-pix_fmt", "yuv420p", "-row-mt", "1", "-deadline", "good",
            "-g", str(N), "-an", *extra]


def x264(c, cap):
    return ["-c:v", "libx264", "-preset", "slow", "-tune", "animation", "-crf", str(c), "-pix_fmt", "yuv420p",
            "-maxrate", str(int(cap * 8 * 0.93 / secs)), "-bufsize", str(int(cap * 8 * 0.93 / secs) * 2),
            "-profile:v", "high", "-movflags", "+faststart", "-an"]


WEBM_CRFS = [int(x) for x in os.environ.get("WEBM_CRFS", "30").split()]
MP4_CRFS = [int(x) for x in os.environ.get("MP4_CRFS", "18 21 24 27 30 33 36").split()]

if os.environ.get("MODE") == "probe":
    n = len([f for f in os.listdir(src) if f.endswith(".png")])
    N = n
    secs = n / FPS
    proj = float(os.environ.get("PROJ_SECS", secs))
    ff("-framerate", str(FPS), "-i", pat, "-c:v", "ffv1", "-pix_fmt", "bgr0", lossless)
    variants = [("full", lossless)]
    if os.environ.get("SMALL"):
        make_small(lossless, base + ".small.mkv")
        variants.append(("small", base + ".small.mkv"))
    if os.environ.get("ART"):                       # also the bare art scale (K:1, e.g. 640x360)
        make_small(lossless, base + ".art.mkv", os.environ["ART"])
        variants.append(("art", base + ".art.mkv"))
    AV1_CRFS = [int(x) for x in os.environ.get("AV1_CRFS", "").split()]
    for tag, m in variants:
        frame_png(m, n // 2, os.path.join(chk, f"{name}.{tag}_mid0.png"))
        for ext, crfs in (("webm", WEBM_CRFS), ("mp4", MP4_CRFS), ("av1.webm", AV1_CRFS)):
            for c in crfs:
                out = f"{base}.{tag}.c{c}.{ext}"
                args = (vp9(c, ["-b:v", "0", "-cpu-used", "2"]) if ext == "webm" else x264(c, 10 ** 9) if ext == "mp4" else
                        ["-c:v", "libsvtav1", "-crf", str(c), "-preset", "6", "-g", str(N), "-svtav1-params", "scm=1", "-pix_fmt", "yuv420p", "-an"])
                ff("-i", m, *args, out)
                sz = os.path.getsize(out)
                print(f"PROBE {name} {tag} {ext} crf {c}: {sz} bytes for {n} frames -> {sz * proj / secs / 1e6:.2f} MB projected for {proj:g} s")
        os.remove(m)
    sys.exit(0)

# 1. lossless master of exactly N frames
if F > 0:
    flt = (f"[0:v]split[x][y];[x]trim=start_frame={F},setpts=PTS-STARTPTS[a];"
           f"[y]trim=end_frame={F},setpts=PTS-STARTPTS[b];"
           f"[a][b]xfade=transition=fade:duration={fade}:offset={secs - fade},format=rgb24[o]")
    ff("-framerate", str(FPS), "-i", pat, "-filter_complex", flt, "-map", "[o]", "-frames:v", str(N), "-c:v", "ffv1", lossless)
    first_src = os.path.join(src, "f%05d.png" % F)
    method = f"crossfade {fade:g}s (period-aligned window)"
else:
    ff("-framerate", str(FPS), "-i", pat, "-frames:v", str(N), "-c:v", "ffv1", "-pix_fmt", "bgr0", lossless)
    first_src = os.path.join(src, "f00000.png")
    method = "seamless by period"
    print(f"LOOPCHECK {name} period: frame {N} (one period on) vs frame 0 PSNR {psnr(os.path.join(src, 'f%05d.png' % N), first_src)} dB (inf = identical)")

if os.environ.get("SMALL"):
    make_small(lossless, base + ".small.mkv")
    os.replace(base + ".small.mkv", lossless)

# 2. poster = first output frame (of the master: already small when SMALL)
ff("-i", lossless, "-vf", "select=eq(n\\,0)", "-frames:v", "1", "-q:v", "1", "-pix_fmt", "yuvj444p", base + ".jpg")

# 3. seam check on the master: last -> first vs a typical neighbour pair mid-clip
last, first, m0, m1 = (os.path.join(chk, f"{name}_{s}.png") for s in ("last", "first", "mid0", "mid1"))
frame_png(lossless, N - 1, last)
frame_png(lossless, 0, first)
frame_png(lossless, N // 2, m0)
frame_png(lossless, N // 2 + 1, m1)
print(f"LOOPCHECK {name} {method}: seam last->first PSNR {psnr(last, first)} dB, typical neighbour PSNR {psnr(m0, m1)} dB")
ff("-i", last, "-i", first, "-filter_complex", "[0][1]hstack,scale=iw/2:ih/2:flags=neighbor", os.path.join(chk, f"{name}_seam.png"))

# 4. encodes, CRF raised until each fits its budget
def fit(ext, crfs, args, cap):
    out = base + "." + ext
    for c in crfs:
        r = ff("-i", lossless, *args(c), out)
        size = os.path.getsize(out) if os.path.exists(out) else 0
        if r.returncode == 0 and size <= cap:
            return c, size
    return c, size


# webm: constant quality (crf 30) if it fits; else two-pass constrained quality at the budget's bitrate
target = int(webm_max * 8 * 0.93 / secs)
# CRF ladders (env WEBM_CRFS / MP4_CRFS, lowest = sharpest first): the lowest CRF that fits the budget wins
wc, ws = fit("webm", WEBM_CRFS, lambda c: vp9(c, ["-b:v", "0", "-cpu-used", "2"]), webm_max)
if ws > webm_max:
    for k in (1.0, 0.85, 0.7):
        tb = int(target * k)
        log = base + ".vp9log"
        ff("-i", lossless, *vp9(30, ["-b:v", str(tb), "-cpu-used", "4", "-pass", "1", "-passlogfile", log, "-f", "webm"]), "/dev/null")
        ff("-i", lossless, *vp9(30, ["-b:v", str(tb), "-cpu-used", "2", "-pass", "2", "-passlogfile", log]), base + ".webm")
        ws = os.path.getsize(base + ".webm")
        wc = f"30 + 2-pass cap {tb // 1000} kb/s"
        if ws <= webm_max:
            break
mc, ms = fit("mp4", MP4_CRFS, lambda c: x264(c, mp4_max), mp4_max)
for ext, c, s, cap in (("webm", wc, ws, webm_max), ("mp4", mc, ms, mp4_max)):
    p = subprocess.run(["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries", "stream=width,height,r_frame_rate,nb_frames,codec_name,pix_fmt:format=duration",
                        "-of", "compact=p=0:nk=1", base + "." + ext], capture_output=True, text=True).stdout.replace("\n", " ")
    print(f"ENCODE {name}.{ext} crf {c} size {s} ({'OK' if s <= cap else 'OVER'} cap {cap}) probe {p.strip()} method={method}")
os.remove(lossless)
