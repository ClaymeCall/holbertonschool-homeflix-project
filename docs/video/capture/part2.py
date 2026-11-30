#!/usr/bin/env python3
"""Render the scenes of part 2 that show the repository itself: its Mermaid diagrams and real terminal output.

Usage:
  python3 part2.py all                  render every scene into out/<scene>.mp4
  python3 part2.py arch db              render some scenes
  python3 part2.py arch prev 3,12,24    save JPEG previews of a scene at those seconds into out/

Scenes: adr openapi compose arch jwt db range p2p report (see README.md for what each shows).
The diagrams are read from the Mermaid blocks of docs/architecture/ at render time, so they always match the
documentation. What comes from the repository (diagrams, ADR titles, findings, code, terminal output) is shown in
English as written; the titles around it are in French, like the voice-over. compose and range run real commands against the demo stack, so it must be running (README.md);
range signs in with the demo member account (DEMO_MEMBER_PASSWORD).

Needs: python3, playwright (pip), Google Chrome or Chromium, ffmpeg, and network access for the fonts and Mermaid.
"""
import json, os, re, subprocess, sys, tempfile, urllib.request
from pathlib import Path
from playwright.sync_api import sync_playwright

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[2]
OUT = HERE / "out"
HTML = (HERE / "part2.html").as_uri()
BASE = os.environ.get("DEMO_URL", "http://localhost:8090")
PROJECT = os.environ.get("DEMO_PROJECT", "homeflix-demo")
MEMBER = ("famille@homeflix.test", os.environ.get("DEMO_MEMBER_PASSWORD", ""))
SCENES = ["adr", "openapi", "compose", "arch", "jwt", "db", "range", "p2p", "report"]
FPS = 30


def mermaid(path, index=0):
    return re.findall(r"```mermaid\n(.*?)```", (REPO / path).read_text(), re.S)[index]


def adr():
    rows = []
    for f in sorted((REPO / "docs/adr").glob("0*.md")):
        m = re.match(r"# ADR-(\d{4}): (.*)", f.read_text().splitlines()[0])
        rows.append({"n": m.group(1), "title": m.group(2).replace("`", "")})
    text = (REPO / "docs/adr/0008-rest-inter-service-communication.md").read_text()
    section = text.split("## Alternatives considered", 1)[1].split("\n## ", 1)[0].strip()
    first = section.splitlines()[0].lstrip("- ")
    first = re.sub(r"\*\*(.+?)\*\*", r"<b>\1</b>", first)
    return {"list": rows, "focus": "0008", "focusHeading": "Alternatives écartées", "focusText": first}


def openapi():
    lines = (REPO / "docs/api/library.yaml").read_text().splitlines()
    start = next(i for i, l in enumerate(lines) if l.strip() == "/media/{mediaId}/stream:")
    shown = [{"n": i + 1, "text": lines[i]} for i in range(start, start + 21)]
    first = next(i for i in range(start, start + 21) if "**Range requests" in lines[i])
    last = next(i for i in range(first, start + 21) if "Accept-Ranges: bytes" in lines[i])
    return {"lines": shown, "mark": list(range(first + 1, last + 2))}


def report():
    text = (REPO / "docs/team/ai-agent-reports/001.md").read_text()
    label = {"high": "haute", "medium": "moyenne", "low": "faible"}     # gravité, as in ../animations
    findings = [{"id": m.group(1), "sev": m.group(2), "sevLabel": label.get(m.group(2), m.group(2)), "title": m.group(3)}
                for m in re.finditer(r"^### (F\d+) \[(\w+)\]: (.*)$", text, re.M)]
    count = {k: sum(f["sev"] == k for f in findings) for k in label}
    summary = (f"{len(findings)} constats : {count['high']} haute, {count['medium']} moyennes, {count['low']} faibles"
               " · fichier, ligne et gravité pour chacun")
    return {"findings": findings, "summary": summary}


def compose():
    fmt = "table {{.Service}}\t{{.Status}}"
    out = subprocess.run(["docker", "compose", "-p", PROJECT, "ps", "--format", fmt], cwd=REPO,
                         capture_output=True, text=True, check=True).stdout.rstrip()
    return {"cmd": 'docker compose ps --format "table {{.Service}}\\t{{.Status}}"', "out": out}


def call(jar, method, path, body=None):
    cmd = ["curl", "-s", "-f", "-b", jar, "-c", jar, "-X", method, BASE + path]
    if body is not None:
        cmd += ["-H", "Content-Type: application/json", "--data-binary", "@-"]
    r = subprocess.run(cmd, input=json.dumps(body) if body is not None else None, capture_output=True, text=True)
    if r.returncode:
        sys.exit(f"{method} {path} failed (curl {r.returncode})")
    return json.loads(r.stdout) if r.stdout.strip() else None


def range_requests():
    """Two real range requests on Sintel, as the member: the start of the file, then the middle."""
    if not MEMBER[1]:
        sys.exit("Set DEMO_MEMBER_PASSWORD (the demo member account, see README.md).")
    with tempfile.TemporaryDirectory() as tmp:
        jar = str(Path(tmp) / "cookies.txt")
        call(jar, "POST", "/api/identity/auth/sign-in", {"email": MEMBER[0], "password": MEMBER[1]})
        alex = next(p for p in call(jar, "GET", "/api/identity/profiles") if p["name"] == "Alex")
        call(jar, "POST", f"/api/identity/profiles/{alex['id']}/select")
        sintel = next(m for m in call(jar, "GET", "/api/library/media?limit=100") if m["title"] == "Sintel")
        url = f"{BASE}/api/library/media/{sintel['id']}/stream"
        shown_url = url.replace(sintel["id"], sintel["id"][:8] + "…")
        steps = []
        for rng in ("bytes=0-1023", "bytes=64592304-64593327"):
            r = subprocess.run(["curl", "-s", "-o", "/dev/null", "-D", "-", "-H", f"Range: {rng}", "-b", jar, url],
                               capture_output=True, text=True, check=True)
            keep = [l for l in r.stdout.replace("\r", "").splitlines()
                    if l.split(":")[0].lower() in ("content-type", "content-length", "content-range", "accept-ranges")
                    or l.startswith("HTTP/")]
            steps.append({"cmd": f'curl -sD - -o /dev/null -b cookies.txt \\\n    -H "Range: {rng}" \\\n    {shown_url}',
                          "out": "\n".join(keep)})
        return steps


def data_for(scene):
    if scene == "arch":
        return {"arch": mermaid("docs/architecture/overview.md")}
    if scene == "jwt":
        return {"jwt": mermaid("docs/architecture/identity-and-permissions.md")}
    if scene == "db":
        return {"db": [mermaid("docs/architecture/data-model.md", i) for i in range(3)]}
    if scene == "p2p":
        return {"p2p": mermaid("docs/architecture/consistency-rules.md")}
    if scene == "adr":
        return {"adr": adr()}
    if scene == "openapi":
        return {"openapi": openapi()}
    if scene == "report":
        return {"report": report()}
    if scene == "compose":
        return {"compose": compose()}
    if scene == "range":
        return {"range": range_requests()}
    raise SystemExit(f"Unknown scene: {scene}")


def open_scene(p, scene):
    try:
        b = p.chromium.launch(channel="chrome", args=["--force-device-scale-factor=1"])
    except Exception:
        b = p.chromium.launch(args=["--force-device-scale-factor=1"])
    pg = b.new_page(viewport={"width": 1920, "height": 1080})
    pg.goto(HTML)
    pg.wait_for_function("!!window.mermaid && typeof window.load === 'function'")
    pg.evaluate("document.fonts.ready")
    dur = pg.evaluate("([n, d]) => load(n, d)", [scene, data_for(scene)])
    pg.wait_for_timeout(200)
    return b, pg, dur


def preview(scene, times):
    OUT.mkdir(exist_ok=True)
    with sync_playwright() as p:
        b, pg, _ = open_scene(p, scene)
        for t in times:
            pg.evaluate(f"renderAt({t})")
            pg.wait_for_timeout(30)
            pg.screenshot(path=str(OUT / f"{scene}_{t:05.1f}.jpg"), type="jpeg", quality=90)
        b.close()


def render(scene):
    OUT.mkdir(exist_ok=True)
    out, tmp = OUT / f"{scene}.mp4", OUT / f"{scene}.tmp.mp4"
    with sync_playwright() as p:
        b, pg, dur = open_scene(p, scene)
        ff = subprocess.Popen(["ffmpeg", "-y", "-loglevel", "error", "-f", "image2pipe", "-framerate", str(FPS),
                               "-c:v", "mjpeg", "-i", "-", "-c:v", "libx264", "-crf", "18", "-preset", "veryfast",
                               "-pix_fmt", "yuv420p", "-r", str(FPS), "-movflags", "+faststart", str(tmp)],
                              stdin=subprocess.PIPE)
        prev = data = None
        for i in range(int(round(dur * FPS))):
            key = pg.evaluate(f"renderAt({i / FPS})")
            if key != prev:                      # only screenshot when the picture changed
                data = pg.screenshot(type="jpeg", quality=92)
                prev = key
            ff.stdin.write(data)
        ff.stdin.close()
        rc = ff.wait()
        b.close()
    if rc:
        sys.exit(f"{scene}: ffmpeg failed ({rc})")
    tmp.rename(out)
    print(scene, "ok", f"{dur}s")


if __name__ == "__main__":
    args = sys.argv[1:]
    if not args:
        sys.exit(__doc__)
    if len(args) == 3 and args[1] == "prev":
        preview(args[0], [float(x) for x in args[2].split(",")])
    else:
        for s in (SCENES if args == ["all"] else args):
            render(s)
