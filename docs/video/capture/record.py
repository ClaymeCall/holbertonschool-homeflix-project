#!/usr/bin/env python3
"""Record the screen captures C1 to C6 of the video (script.md) on a separate demo stack.

Usage:
  python3 record.py c1 setup c2 c3 c4 c5 c6     the order matters: setup creates the member account

Each recorded scene is saved as out/<scene>.mp4 (1920x1080, 30 fps, no sound). Sessions are kept in
state/ between runs. Both folders are ignored by git. See README.md for the demo stack and the variables.

Needs: python3, playwright (pip), Google Chrome, ffmpeg, a demo stack started as in README.md.
"""
import base64, json, os, shutil, subprocess, sys, time
from pathlib import Path
from playwright.sync_api import sync_playwright

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[2]
OUT, STATE = HERE / "out", HERE / "state"
BASE = os.environ.get("DEMO_URL", "http://localhost:8090")
PROJECT = os.environ.get("DEMO_PROJECT", "homeflix-demo")   # docker compose project of the demo stack
VIEW = {"width": 1536, "height": 864}          # 125 % zoom once scaled to 1920x1080
ADMIN = ("admin@homeflix.test", os.environ.get("DEMO_ADMIN_PASSWORD", ""))
MEMBER = ("famille@homeflix.test", os.environ.get("DEMO_MEMBER_PASSWORD", ""))
SINTEL_HASH = "4e626263b96d72a36b1b963f44188bf937004d5f"
SEEDER = os.environ.get("DEMO_SEEDER")         # ip:port of a peer seeding Sintel, added by hand if set


CURSOR = """
(() => {
  const draw = () => {
    if (document.getElementById('__cursor')) return;
    const c = document.createElement('div');
    c.id = '__cursor';
    c.style.cssText = 'position:fixed;z-index:2147483647;pointer-events:none;width:24px;height:24px;transform:translate(-2px,-1px)';
    c.innerHTML = '<svg width="24" height="24" viewBox="0 0 24 24"><path d="M3 2 L3 19 L7.8 14.6 L11 21.5 L13.8 20.2 L10.7 13.6 L17 13.6 Z" fill="#fff" stroke="#111" stroke-width="1.5" stroke-linejoin="round"/></svg>';
    const p = JSON.parse(sessionStorage.getItem('__cursor') || '[768,432]');
    c.style.left = p[0] + 'px'; c.style.top = p[1] + 'px';
    document.documentElement.appendChild(c);
  };
  document.addEventListener('mousemove', e => {
    const c = document.getElementById('__cursor');
    if (c) { c.style.left = e.clientX + 'px'; c.style.top = e.clientY + 'px'; }
    sessionStorage.setItem('__cursor', JSON.stringify([e.clientX, e.clientY]));
  }, true);
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', draw); else draw();
  new MutationObserver(draw).observe(document, {childList: true, subtree: true});
})();
"""


class Scene:
    def __init__(self, browser, name, role=None, record=True):
        state = STATE / f"{role}.json" if role else None
        kw = {"viewport": VIEW, "device_scale_factor": 1.25}
        if state and state.exists():
            kw["storage_state"] = str(state)
        self.name, self.role, self.record = name, role, record
        self.ctx = browser.new_context(**kw)
        self.ctx.add_init_script(CURSOR)
        self.page = self.ctx.new_page()
        self.pos = (768, 432)
        self.frames = []
        if record:
            # The browser's own frames at device resolution (1536x864 at 125 % = 1920x1080), sharper than
            # Playwright's video. Each frame is shown until the next one, so the timing is kept.
            self.cdp = self.ctx.new_cdp_session(self.page)
            self.cdp.on("Page.screencastFrame", self._frame)
            self.cdp.send("Page.startScreencast", {"format": "jpeg", "quality": 92, "maxWidth": 1920, "maxHeight": 1080})

    def _frame(self, event):
        self.frames.append((event["metadata"]["timestamp"], event["data"]))
        try:
            self.cdp.send("Page.screencastFrameAck", {"sessionId": event["sessionId"]})
        except Exception:
            pass

    def goto(self, path, wait=1.2):
        self.page.goto(BASE + path)
        self.page.wait_for_load_state("networkidle")
        self.pause(wait)

    def pause(self, s):
        self.page.wait_for_timeout(int(s * 1000))

    def move(self, locator, steps=28):
        locator.scroll_into_view_if_needed()
        box = locator.bounding_box()
        x, y = box["x"] + box["width"] / 2, box["y"] + box["height"] / 2
        self.page.mouse.move(x, y, steps=steps)
        self.pos = (x, y)

    def click(self, locator, after=0.6):
        self.move(locator)
        self.pause(0.25)
        self.page.mouse.click(*self.pos)
        self.pause(after)

    def type(self, locator, text, after=0.4):
        self.click(locator, after=0.2)
        self.page.keyboard.type(text, delay=65)
        self.pause(after)

    def scroll(self, dy, steps=12):
        for _ in range(steps):
            self.page.mouse.wheel(0, dy / steps)
            self.page.wait_for_timeout(45)

    def close(self):
        if self.role:
            STATE.mkdir(exist_ok=True)
            self.ctx.storage_state(path=str(STATE / f"{self.role}.json"))
        if self.record:
            self.page.wait_for_timeout(300)
            self.cdp.send("Page.stopScreencast")
            end = time.time()
        self.ctx.close()
        if self.record:
            self._encode(end)

    def _encode(self, end):
        work = OUT / f"{self.name}-frames"
        shutil.rmtree(work, ignore_errors=True); work.mkdir(parents=True)
        lines = ["ffconcat version 1.0"]
        frames = sorted(self.frames)
        for i, (ts, data) in enumerate(frames):
            f = work / f"{i:06d}.jpg"
            f.write_bytes(base64.b64decode(data))
            nxt = frames[i + 1][0] if i + 1 < len(frames) else end
            lines += [f"file '{f.name}'", f"duration {max(nxt - ts, 0.001):.4f}"]
        lines.append(f"file '{len(frames) - 1:06d}.jpg'")         # the last frame is listed twice (concat demuxer)
        (work / "list.txt").write_text("\n".join(lines) + "\n")
        out = OUT / f"{self.name}.mp4"
        subprocess.run(["ffmpeg", "-v", "error", "-y", "-f", "concat", "-safe", "0", "-i", str(work / "list.txt"),
                        "-vf", "scale=1920:1080:flags=lanczos,fps=30", "-c:v", "libx264", "-crf", "17", "-preset", "medium",
                        "-pix_fmt", "yuv420p", "-movflags", "+faststart", str(out)], check=True)
        shutil.rmtree(work)
        print(self.name, "saved", len(frames), "frames")


def api(scene, method, path, body=None):
    r = scene.ctx.request.fetch(BASE + path, method=method, data=json.dumps(body) if body is not None else None,
                                headers={"Content-Type": "application/json"} if body is not None else None)
    if not r.ok:
        raise RuntimeError(f"{method} {path}: {r.status} {r.text()[:200]}")
    return r.json() if r.headers.get("content-type", "").startswith("application/json") else None


def c1(b):
    """First installation: the administrator account, then the films folder and a scan."""
    s = Scene(b, "c1", role="admin")
    s.goto("/setup", 1.5)
    p = s.page
    s.type(p.get_by_label("Email address"), ADMIN[0])
    s.type(p.get_by_label("Password", exact=True), ADMIN[1])
    s.type(p.get_by_label("Confirm password"), ADMIN[1])
    s.click(p.get_by_role("button", name="Create the administrator account"), after=2)
    if "/sign-in" in p.url:
        s.type(p.get_by_label("Email address"), ADMIN[0])
        s.type(p.get_by_label("Password", exact=True), ADMIN[1])
        s.click(p.get_by_role("button", name="Sign in"), after=2)
    s.goto("/admin/library", 1.2)
    s.type(p.get_by_label("Folder to add"), "/media/library")
    s.click(p.get_by_role("button", name="Add the folder"), after=1.5)
    s.click(p.get_by_role("button", name="Scan the folders"), after=1)
    p.get_by_role("list", name="Titles").wait_for(timeout=60000)
    s.pause(1.5)
    s.scroll(500)
    s.pause(2.5)
    s.close()


GENRES = {
    "Big Buck Bunny": (["Animation", "Comedy"], "A giant rabbit takes on three bullies of the forest. Open movie by the Blender Foundation (2008)."),
    "Tears of Steel": (["Science fiction"], "A group of warriors and scientists try to save the world in a future Amsterdam. Open movie by the Blender Foundation (2012)."),
    "Spring": (["Animation", "Fantasy"], "A shepherd girl and her dog face ancient spirits to continue the cycle of life. Open movie by the Blender Foundation (2019)."),
    "Sprite Fright": (["Animation", "Comedy", "Horror"], "Teenagers on a forest outing meet the sprites who live there. Open movie by Blender Studio (2021)."),
    "Coffee Run": (["Animation"], "A young woman runs on coffee through a hard week. Open movie by the Blender Foundation (2020)."),
    "Wing It!": (["Animation", "Comedy"], "A cat and a dog build a rocket in a barn. Open movie by Blender Studio (2023)."),
    "Hero": (["Animation", "Action"], "A short film made with the Grease Pencil tool of Blender 2.80. Open movie by the Blender Foundation (2018)."),
    "Cosmos Laundromat": (["Animation", "Science fiction"], "A sheep meets a mysterious salesman who offers him a new life. Open movie by the Blender Foundation (2015)."),
    "Charge": (["Action", "Science fiction"], "A thief breaks into a power plant guarded by a robot. Open movie by Blender Studio (2022)."),
    "Elephants Dream": (["Animation", "Science fiction"], "Two men explore a strange mechanical world. The first open movie of the Blender Foundation (2006)."),
    "Caminandes 3 - Llamigos": (["Animation", "Comedy"], "Koro the llama meets a penguin in Patagonia. Open movie by the Blender Foundation (2016)."),
}


DURATIONS = {"Big Buck Bunny": 634, "Tears of Steel": 734, "Spring": 464, "Sprite Fright": 630, "Coffee Run": 185,
             "Wing It!": 238, "Hero": 237, "Cosmos Laundromat": 731, "Charge": 263, "Elephants Dream": 654,
             "Caminandes 3 - Llamigos": 150, "Sintel": 888}


def setup(b):
    """Off camera: the downloads folder, the member account with two profiles, and the films' details."""
    s = Scene(b, "setup", role="admin", record=False)
    s.goto("/", 0.5)
    roots = api(s, "GET", "/api/library/roots")
    if not any(r["path"] == "/media/downloads" for r in roots):
        api(s, "POST", "/api/library/roots", {"path": "/media/downloads"})
    accounts = api(s, "GET", "/api/identity/accounts")
    if not any(a["email"] == MEMBER[0] for a in accounts):
        api(s, "POST", "/api/identity/accounts", {"email": MEMBER[0], "password": MEMBER[1]})
    for item in api(s, "GET", "/api/library/media?limit=100"):
        meta = GENRES.get(item["title"])
        if meta:
            api(s, "PUT", f"/api/library/media/{item['id']}", {"title": item["title"], "genres": meta[0],
                "description": meta[1], "durationSeconds": DURATIONS[item["title"]], "posterUrl": None})
    s.close()
    m = Scene(b, "member-setup", role="member", record=False)
    m.goto("/", 0.3)
    api(m, "POST", "/api/identity/auth/sign-in", {"email": MEMBER[0], "password": MEMBER[1]})
    names = [p["name"] for p in api(m, "GET", "/api/identity/profiles")]
    for name in ("Alex", "Sam"):
        if name not in names:
            api(m, "POST", "/api/identity/profiles", {"name": name})
    # Alex starts clean: nothing in My List, no progress.
    alex = next(p for p in api(m, "GET", "/api/identity/profiles") if p["name"] == "Alex")
    api(m, "POST", f"/api/identity/profiles/{alex['id']}/select")
    for fav in api(m, "GET", "/api/library/favourites"):
        api(m, "DELETE", f"/api/library/favourites/{fav['id']}")
    for prog in api(m, "GET", "/api/library/progress"):
        api(m, "DELETE", f"/api/library/progress/{prog['mediaId']}")
    m.ctx.clear_cookies()
    m.close()
    print("setup done")


def c2(b):
    """A member signs in and picks a profile."""
    s = Scene(b, "c2", role="member")
    s.goto("/sign-in", 1.2)
    p = s.page
    s.type(p.get_by_label("Email address"), MEMBER[0])
    s.type(p.get_by_label("Password", exact=True), MEMBER[1])
    s.click(p.get_by_role("button", name="Sign in"), after=1.5)
    s.click(p.get_by_role("button", name="Alex"), after=2.5)
    s.close()


def c3(b):
    """Home page, search, and a film added to My List."""
    s = Scene(b, "c3", role="member")
    s.goto("/", 2)
    p = s.page
    s.scroll(450); s.pause(1.5); s.scroll(450); s.pause(1.5); s.scroll(-900); s.pause(0.8)
    s.click(p.get_by_role("link", name="Search", exact=True), after=0.8)
    s.type(p.get_by_role("searchbox"), "sprite", after=2)
    s.click(p.get_by_role("link", name="Sprite Fright").first, after=2)
    s.click(p.get_by_role("button", name="My List"), after=1.5)
    s.click(p.get_by_role("link", name="HomeFlix, home"), after=1.5)
    s.move(p.get_by_role("heading", name="My List")); s.pause(2.5)
    s.close()


def c4(b):
    """Play a film, jump to the middle, close, and resume from where it stopped."""
    s = Scene(b, "c4", role="member")
    s.goto("/search", 0.6)
    p = s.page
    s.type(p.get_by_role("searchbox"), "coffee", after=1.5)
    s.click(p.get_by_role("link", name="Coffee Run").first, after=1.5)
    s.click(p.get_by_role("link", name="Play"), after=4)
    bar = p.get_by_role("slider", name="Playback position")
    p.mouse.move(768, 600, steps=10); s.pause(0.3)
    box = bar.bounding_box()
    x, y = box["x"] + box["width"] * 0.5, box["y"] + box["height"] / 2
    p.mouse.move(x, y, steps=25); s.pause(0.3); p.mouse.click(x, y); s.pos = (x, y)
    s.pause(6)
    p.mouse.move(768, 300, steps=10)
    s.click(p.get_by_role("link", name="Back"), after=2.5)
    resume = p.get_by_role("link", name="Resume from")
    s.move(resume); s.pause(1.5)
    s.click(resume, after=5)
    s.close()


def add_seeder():
    """Point the demo stack's qBittorrent at the seeder, with its credentials read inside the container."""
    if not SEEDER:
        return
    cmd = ("C=/tmp/c.txt; B=http://localhost:$WEBUI_PORT/api/v2; "
           "curl -s -c $C --data-urlencode \"username=$QBITTORRENT_USERNAME\" --data-urlencode \"password=$QBITTORRENT_PASSWORD\" $B/auth/login >/dev/null; "
           f"curl -s -o /dev/null -b $C --data \"hashes={SINTEL_HASH}&peers={SEEDER}\" $B/torrents/addPeers")
    subprocess.run(["docker", "compose", "-p", PROJECT, "exec", "-T", "qbittorrent", "sh", "-c", cmd],
                   cwd=str(REPO), check=False)


def c5(b):
    """Administration > Downloads: the rights reminder, the start, and the progress to the end."""
    s = Scene(b, "c5", role="admin")
    s.goto("/admin/downloads", 1.5)
    p = s.page
    entry = p.get_by_role("article").filter(has_text="Sintel")
    if entry.count() == 0:
        entry = p.locator("li").filter(has_text="Sintel")
    s.move(entry.first); s.pause(1.5)
    s.click(entry.first.get_by_role("button", name="Download"), after=2.5)
    s.click(p.get_by_role("button", name="I understand"), after=1.5)
    p.mouse.move(768, 250, steps=20)
    for i in range(60):                                   # up to 5 minutes
        if i % 6 == 0:
            add_seeder()
        p.wait_for_timeout(5000)
        if p.get_by_text("Completed").count() > 0:
            break
    s.pause(3)
    s.close()


def c6(b):
    """The downloaded film is in the catalogue and plays."""
    a = Scene(b, "sintel-meta", role="admin", record=False)
    a.goto("/", 0.3)
    for item in api(a, "GET", "/api/library/media?limit=100"):
        if item["title"] == "Sintel":
            api(a, "PUT", f"/api/library/media/{item['id']}", {"title": "Sintel", "genres": ["Animation", "Fantasy"],
                "description": "A young woman searches for the baby dragon she once saved. Open movie by the Blender Foundation (2010).",
                "durationSeconds": DURATIONS["Sintel"], "posterUrl": None})
    a.close()
    s = Scene(b, "c6", role="member")
    s.goto("/", 2)
    p = s.page
    s.click(p.get_by_role("link", name="Sintel").first, after=2)
    s.click(p.get_by_role("link", name="Play"), after=7)
    s.close()


if __name__ == "__main__":
    if not (ADMIN[1] and MEMBER[1]):
        sys.exit("Set DEMO_ADMIN_PASSWORD and DEMO_MEMBER_PASSWORD (demo accounts only, see README.md).")
    scenes = {"c1": c1, "setup": setup, "c2": c2, "c3": c3, "c4": c4, "c5": c5, "c6": c6}
    with sync_playwright() as pw:
        browser = pw.chromium.launch(channel="chrome", headless=True, args=["--autoplay-policy=no-user-gesture-required"])
        for name in sys.argv[1:]:
            scenes[name](browser)
        browser.close()
