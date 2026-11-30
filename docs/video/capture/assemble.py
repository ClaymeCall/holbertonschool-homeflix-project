#!/usr/bin/env python3
"""Assemble the silent drafts of the video from the captures, the part 2 scenes and the animations.

Usage:
  python3 assemble.py part1 out/part1.mp4
  python3 assemble.py part2 out/part2.mp4
  python3 assemble.py full out/homeflix.mp4     part 1 then part 2
  python3 assemble.py clips out/clips/          each cut of both parts as its own numbered clip, no sound

Reads out/c1.mp4 to out/c6.mp4 (record.py), out/<scene>.mp4 for part 2 (part2.py) and the clips of
../animations/out/ (render.py). Follows the timing of script.md. The audio track is silent: the voice-over is
laid over it at the final edit. The clips are the same cuts, one file each, in the order of the video, to
edit to the recorded voice.
"""
import subprocess, sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
CAPTURES, ANIMATIONS = HERE / "out", HERE.parent / "animations" / "out"
SCENES = ("c1", "c2", "c3", "c4", "c5", "c6")
# Part 1, 0:22-1:35 of script.md (73 s): seconds given to each capture, which is sped up to fit.
TARGET = {"c1": 15.0, "c2": 7.8, "c3": 16.8, "c4": 15.0, "c5": 9.3, "c6": 9.4}
HOME_SECONDS = 8.0                                    # the home page shown after the intro (0:14-0:22)
# Part 2, 1:55-5:40 of script.md: (clip, start, end) cut from each clip, segment by segment of the script.
PART2 = [
    ("anim:divider", 0, 4), ("hold", 1),                                          # 1:55-2:00
    ("anim:design", 0, 22), ("adr", 0, 9), ("openapi", 0, 9),                     # 2:00-2:40
    ("anim:stack", 0, 32), ("compose", 0, 8),                                     # 2:40-3:20
    ("arch", 0, 25), ("jwt", 0, 20),                                              # 3:20-4:05
    ("db", 0, 25),                                                                # 4:05-4:30
    ("range", 0, 12), ("p2p", 0, 23),                                             # 4:30-5:05
    ("anim:agent", 0, 11), ("report", 0, 9),                                      # 5:05-5:25
    ("anim:outro", 0, 15),                                                        # 5:25-5:40
]
# File names of the clips, in the order of the video.
CLIPS = ["intro", "accueil", "c1-installation", "c2-profil", "c3-accueil-recherche-ma-liste", "c4-lecture-reprise",
         "c5-telechargement-p2p", "c6-lecture-sintel", "valeur",
         "intertitre-partie-2", "conception", "conception-adr", "conception-openapi", "stack", "stack-docker-compose",
         "architecture", "architecture-connexion-jwt", "bases-de-donnees", "streaming-http-range",
         "telechargement-p2p", "agent-ia", "agent-ia-rapport-001", "conclusion"]
NORM = "fps=30,scale=1920:1080,setsar=1,format=yuv420p"


def duration(path):
    out = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", str(path)],
                         capture_output=True, text=True, check=True).stdout
    return float(out)


def clip(name):
    return ANIMATIONS / f"{name[5:]}.mp4" if name.startswith("anim:") else CAPTURES / f"{name}.mp4"


def part1():
    """Inputs and filter chains of part 1: intro, home page, C1 to C6 sped up, value."""
    inputs = [ANIMATIONS / "intro.mp4", CAPTURES / "c3.mp4"] + [CAPTURES / f"{k}.mp4" for k in SCENES] \
        + [ANIMATIONS / "value.mp4"]
    check(inputs)
    lengths = {k: duration(CAPTURES / f"{k}.mp4") for k in SCENES}
    speed = {k: max(lengths[k] / TARGET[k], 1.0) for k in SCENES}
    chains = [NORM, f"trim=0:{HOME_SECONDS},setpts=PTS-STARTPTS,{NORM}"]
    chains += [f"setpts=PTS/{speed[k]:.4f},{NORM}" for k in SCENES] + [NORM]
    for k in SCENES:
        print(f"{k}: {lengths[k]:.1f} s, x{speed[k]:.2f}")
    return inputs, chains


def part2():
    """Inputs and filter chains of part 2: cuts of the animations and of the scenes, end to end."""
    inputs, chains = [], []
    for seg in PART2:
        if seg[0] == "hold":                         # freeze the last picture of the previous cut
            chains[-1] = chains[-1].replace(f",{NORM}", f",tpad=stop_mode=clone:stop_duration={seg[1]},{NORM}")
            continue
        name, start, end = seg
        inputs.append(clip(name))
        chains.append(f"trim={start}:{end},setpts=PTS-STARTPTS,{NORM}")
    check(inputs)
    return inputs, chains


def check(inputs):
    missing = sorted({str(p) for p in inputs if not p.exists()})
    if missing:
        sys.exit("Missing: " + ", ".join(missing))


def clips(outdir):
    """Each cut of both parts as its own clip, numbered in the order of the video."""
    inputs, chains = [], []
    for build in (part1, part2):
        i, c = build()
        inputs += i
        chains += c
    outdir = Path(outdir)
    outdir.mkdir(parents=True, exist_ok=True)
    for n, (src, chain, name) in enumerate(zip(inputs, chains, CLIPS), start=1):
        out = outdir / f"{n:02d}-{name}.mp4"
        subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", str(src), "-vf", chain, "-an", "-c:v", "libx264",
                        "-crf", "18", "-preset", "medium", "-pix_fmt", "yuv420p", "-movflags", "+faststart", str(out)],
                       check=True)
        print(out.name, f"{duration(out):.1f} s")


def main(which, out):
    if which == "clips":
        return clips(out)
    parts = {"part1": [part1], "part2": [part2], "full": [part1, part2]}[which]
    inputs, chains = [], []
    for build in parts:
        i, c = build()
        inputs += i
        chains += c
    n = len(inputs)
    graph = [f"[{i}:v]{c}[v{i}]" for i, c in enumerate(chains)]
    graph.append("".join(f"[v{i}]" for i in range(n)) + f"concat=n={n}:v=1:a=0[v]")
    cmd = ["ffmpeg", "-v", "error", "-y"]
    for p in inputs:
        cmd += ["-i", str(p)]
    cmd += ["-f", "lavfi", "-i", "anullsrc=r=48000:cl=stereo", "-filter_complex", ";".join(graph),
            "-map", "[v]", "-map", f"{n}:a", "-shortest", "-c:v", "libx264", "-crf", "18", "-preset", "medium",
            "-pix_fmt", "yuv420p", "-c:a", "aac", "-b:a", "128k", "-movflags", "+faststart", out]
    subprocess.run(cmd, check=True)
    print(out, f"{duration(out):.1f} s")


if __name__ == "__main__":
    if len(sys.argv) != 3 or sys.argv[1] not in ("part1", "part2", "full", "clips"):
        sys.exit(__doc__)
    main(sys.argv[1], sys.argv[2])
