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
Only ffmpeg is needed (no numpy on the runner)."""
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

# 2. poster = first output frame, from the lossless PNG
ff("-i", first_src, "-q:v", "1", "-pix_fmt", "yuvj444p", base + ".jpg")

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


def vp9(c, extra):
    return ["-c:v", "libvpx-vp9", "-crf", str(c), "-pix_fmt", "yuv420p", "-row-mt", "1", "-deadline", "good",
            "-g", str(N), "-an", *extra]


# webm: constant quality (crf 30) if it fits; else two-pass constrained quality at the budget's bitrate
target = int(webm_max * 8 * 0.93 / secs)
# CRF ladders (env, lowest = sharpest first): the lowest CRF that fits the budget wins
WEBM_CRFS = [int(x) for x in os.environ.get("WEBM_CRFS", "30").split()]
MP4_CRFS = [int(x) for x in os.environ.get("MP4_CRFS", "18 21 24 27 30 33 36").split()]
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
mc, ms = fit("mp4", MP4_CRFS,
             lambda c: ["-c:v", "libx264", "-preset", "slow", "-tune", "animation", "-crf", str(c), "-pix_fmt", "yuv420p",
                        "-maxrate", str(int(mp4_max * 8 * 0.93 / secs)), "-bufsize", str(int(mp4_max * 8 * 0.93 / secs) * 2),
                        "-profile:v", "high", "-movflags", "+faststart", "-an"], mp4_max)
for ext, c, s, cap in (("webm", wc, ws, webm_max), ("mp4", mc, ms, mp4_max)):
    p = subprocess.run(["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries", "stream=width,height,r_frame_rate,nb_frames,codec_name,pix_fmt:format=duration",
                        "-of", "compact=p=0:nk=1", base + "." + ext], capture_output=True, text=True).stdout.replace("\n", " ")
    print(f"ENCODE {name}.{ext} crf {c} size {s} ({'OK' if s <= cap else 'OVER'} cap {cap}) probe {p.strip()} method={method}")
os.remove(lossless)
