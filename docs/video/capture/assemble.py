#!/usr/bin/env python3
"""Assemble the silent draft of part 1 (product and demo) from the captures and the animations.

Usage:
  python3 assemble.py out/part1.mp4

Reads out/c1.mp4 to out/c6.mp4 (record.py) and ../animations/out/intro.mp4 and value.mp4 (render.py).
Follows the timing of script.md: intro, home page (C3), C1 to C6 sped up to fit 0:22-1:35, then value.
The audio track is silent: the voice-over is laid over it at the final edit.
"""
import subprocess, sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
CAPTURES, ANIMATIONS = HERE / "out", HERE.parent / "animations" / "out"
SCENES = ("c1", "c2", "c3", "c4", "c5", "c6")
# Seconds given to each scene in 0:22-1:35 of script.md (73 s): each capture is sped up to fit its length.
TARGET = {"c1": 15.0, "c2": 7.8, "c3": 16.8, "c4": 15.0, "c5": 9.3, "c6": 9.4}
HOME_SECONDS = 8.0                                    # the home page shown after the intro (0:14-0:22)
NORM = "fps=30,scale=1920:1080,setsar=1,format=yuv420p"


def duration(path):
    out = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", str(path)],
                         capture_output=True, text=True, check=True).stdout
    return float(out)


def main(out):
    inputs = [ANIMATIONS / "intro.mp4", CAPTURES / "c3.mp4"] + [CAPTURES / f"{k}.mp4" for k in SCENES] \
        + [ANIMATIONS / "value.mp4"]
    missing = [str(p) for p in inputs if not p.exists()]
    if missing:
        sys.exit("Missing: " + ", ".join(missing))
    lengths = {k: duration(CAPTURES / f"{k}.mp4") for k in SCENES}
    speed = {k: max(lengths[k] / TARGET[k], 1.0) for k in SCENES}
    graph = [f"[0:v]{NORM}[v0]", f"[1:v]trim=0:{HOME_SECONDS},setpts=PTS-STARTPTS,{NORM}[v1]"]
    for n, k in enumerate(SCENES, start=2):
        graph.append(f"[{n}:v]setpts=PTS/{speed[k]:.4f},{NORM}[v{n}]")
    graph.append(f"[8:v]{NORM}[v8]")
    graph.append("".join(f"[v{i}]" for i in range(9)) + "concat=n=9:v=1:a=0[v]")
    cmd = ["ffmpeg", "-v", "error", "-y"]
    for p in inputs:
        cmd += ["-i", str(p)]
    cmd += ["-f", "lavfi", "-i", "anullsrc=r=48000:cl=stereo", "-filter_complex", ";".join(graph),
            "-map", "[v]", "-map", "9:a", "-shortest", "-c:v", "libx264", "-crf", "18", "-preset", "medium",
            "-pix_fmt", "yuv420p", "-c:a", "aac", "-b:a", "128k", "-movflags", "+faststart", out]
    subprocess.run(cmd, check=True)
    for k in SCENES:
        print(f"{k}: {lengths[k]:.1f} s, x{speed[k]:.2f}")
    print(out, f"{duration(out):.1f} s")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    main(sys.argv[1])
