#!/usr/bin/env python3
"""Worst cases for copying new screenshots and for picking pictures whose file is gone, against a
test build of Stash with a scratch STASH_HOME. Your clipboard is saved first and put back after.

Usage: ./build.sh test && Tests/e2e/screenshots.py

"Nothing should happen" cases don't wait a fixed time: a second, valid screenshot (a sentinel) goes
in right after, and Stash handles folder events one at a time in order, so once the sentinel is in
the history the file before it has been dealt with.
"""
import json, os, shutil, sqlite3, subprocess, sys, tempfile, time

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "../.."))
APP = os.path.join(ROOT, "Stash.app/Contents/MacOS/Stash")
SCRATCH = os.path.realpath(tempfile.mkdtemp(prefix="stash-shots-"))
HOME, SHOTS, OTHER, STAGE = (os.path.join(SCRATCH, d) for d in ("home", "shots", "other", "stage"))
for d in (HOME, SHOTS, OTHER, STAGE):
    os.makedirs(d)
DUMP = os.path.join(SCRATCH, "dump.json")
STASHCTL, CLIPCTL = os.path.join(SCRATCH, "stashctl"), os.path.join(SCRATCH, "clipctl")
passed = failed = 0
seed = 100


def check(ok, msg):
    global passed, failed
    if ok:
        passed += 1
    else:
        failed += 1
        print(f"  FAIL: {msg}")


def wait_until(fn, timeout=15):
    """Polls a condition for the test's sake; the timeout only stops a failing test from hanging."""
    end = time.time() + timeout
    while time.time() < end:
        value = fn()
        if value:
            return value
        time.sleep(0.05)
    return None


def ctl(command):
    subprocess.run([STASHCTL, command], check=True)
    time.sleep(0.15)


def clip(*args):
    return subprocess.run([CLIPCTL, *args], check=True, capture_output=True, text=True).stdout


def show():
    return json.loads(clip("show"))


def dump():
    if os.path.exists(DUMP):
        os.remove(DUMP)
    ctl(f"dump:{DUMP}")
    wait_until(lambda: os.path.exists(DUMP) and os.path.getsize(DUMP) > 0, 5)
    return json.load(open(DUMP))


def items():
    db = sqlite3.connect(f"file:{HOME}/history.sqlite?mode=ro", uri=True)
    try:
        return db.execute("SELECT id, kind, preview, files, image, copies FROM items ORDER BY id").fetchall()
    finally:
        db.close()


def named(name):
    return [row for row in items() if row[2] == name]


def footprint(pid):
    out = subprocess.run(["footprint", "-p", str(pid)], capture_output=True, text=True).stdout
    for line in out.splitlines():
        if "phys_footprint:" in line:
            value, unit = line.split(":")[1].split()
            return float(value) / (1024 if unit == "KB" else 1)
    return -1


def picture(name, w=900, h=600, tag=True, folder=STAGE):
    """A PNG with its own pixels, marked as a screenshot unless tag=False."""
    global seed
    seed += 1
    path = os.path.join(folder, name)
    clip("make", path, str(w), str(h), str(seed))
    if tag:
        clip("tag", path)
    return path


def move_in(path, folder=SHOTS):
    """macOS writes the screenshot elsewhere and moves it into the folder."""
    dest = os.path.join(folder, os.path.basename(path))
    os.rename(path, dest)
    return dest


def sentinel(folder=SHOTS):
    """Moves a valid screenshot in and waits for it; everything before it has been handled then."""
    name = f"Sentinel {seed + 1}.png"
    move_in(picture(name), folder)
    return wait_until(lambda: named(name)) is not None


def put_with_link(png, link):
    """Copies a picture with a file link, like Droppy; checks from outside that the link stuck."""
    for _ in range(5):
        clip("put", png, link)
        if show().get("file") == link:
            return True
    return False


for src, out in (("stashctl.swift", STASHCTL), ("clipctl.swift", CLIPCTL)):
    subprocess.run(["swiftc", "-O", os.path.join(os.path.dirname(__file__), src), "-o", out], check=True)
saved_clipboard = os.path.join(SCRATCH, "clipboard.plist")
clip("save", saved_clipboard)
proc = subprocess.Popen([APP], env=dict(os.environ, STASH_HOME=HOME), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

try:
    time.sleep(2)
    pid = proc.pid
    ctl(f"screenshotfolder:{SHOTS}")
    check(os.path.realpath(dump()["screenshotFolder"]) == SHOTS, "watches the folder it's pointed at")
    base = footprint(pid)

    print("• a screenshot moved into the folder, the way macOS saves one")
    dest = move_in(picture("Screenshot one.png", 1200, 800))
    row = wait_until(lambda: named("Screenshot one.png"))
    check(row is not None, "it's in the history")
    s = show()
    check(s.get("file") == dest and s.get("fileExists"), f"the clipboard links to the file ({s.get('file')})")
    check(s.get("png") == [1200, 800], f"and holds the full-size picture ({s.get('png')})")
    check(row and row[0][1] == 2 and row[0][4] is not None, "saved as the file with its picture")

    print("• later writes to a copied screenshot don't copy it again")
    with open(dest, "ab") as f:
        f.write(b"\0")
    clip("tag", dest)
    check(sentinel(), "sentinel copied")
    check([r[5] for r in named("Screenshot one.png")] == [1], "still one item, copied once")

    print("• two at once (one per display)")
    a, b = picture("Screenshot two.png"), picture("Screenshot two (2).png")
    move_in(a), move_in(b)
    both = wait_until(lambda: named("Screenshot two.png") and named("Screenshot two (2).png"))
    check(both, "both are in the history")

    print("• a burst of 12")
    burst = [picture(f"Burst {i}.png", 1600, 1000) for i in range(12)]
    for path in burst:
        move_in(path)
    got = wait_until(lambda: all(named(f"Burst {i}.png") for i in range(12)), 60)
    check(got, f"all 12 saved ({sum(bool(named(f'Burst {i}.png')) for i in range(12))})")

    print("• a picture without the screenshot tag is ignored")
    move_in(picture("Not a screenshot.png", tag=False))
    check(sentinel(), "sentinel copied")
    check(not named("Not a screenshot.png"), "untagged picture not copied")

    print("• a tagged file that isn't a picture is ignored")
    movie = os.path.join(STAGE, "Recording.mov")
    open(movie, "wb").write(b"not a movie")
    clip("tag", movie)
    move_in(movie)
    check(sentinel(), "sentinel copied")
    check(not named("Recording.mov"), "screen recording not copied")

    print("• an old screenshot moved in is ignored")
    old = picture("Old screenshot.png")
    clip("age", old)
    move_in(old)
    check(sentinel(), "sentinel copied")
    check(not named("Old screenshot.png"), "old screenshot not copied")

    print("• the tag arrives after the file (apps that write in place)")
    late = picture("Tag later.png", tag=False, folder=SHOTS)
    check(sentinel(), "sentinel copied")
    check(not named("Tag later.png"), "not copied before it's tagged")
    clip("tag", late)
    check(wait_until(lambda: named("Tag later.png")), "copied once tagged")

    print("• a half-written file is copied only once it's complete")
    full = picture("Half written.png", 1400, 900)
    data = open(full, "rb").read()
    os.remove(full)
    half = os.path.join(SHOTS, "Half written.png")
    with open(half, "wb") as f:
        f.write(data[: len(data) // 2])
    clip("tag", half)
    check(sentinel(), "sentinel copied")
    check(not named("Half written.png"), "not copied while half-written")
    with open(half, "ab") as f:
        f.write(data[len(data) // 2:])
    row = wait_until(lambda: named("Half written.png"))
    check(row is not None, "copied once complete")
    check(len(named("Half written.png")) == 1, "exactly once")
    if row and show().get("file") == half:
        check(show().get("png") == [1400, 900], "full picture on the clipboard")

    print("• a file that never becomes a picture doesn't stop the watcher")
    junk = os.path.join(STAGE, "Broken.png")
    open(junk, "wb").write(b"\x89PNG not really")
    clip("tag", junk)
    move_in(junk)
    check(sentinel(), "sentinel after the broken file still copied")
    check(not named("Broken.png"), "broken file not copied")

    print("• a screenshot app already copied the same picture (Droppy)")
    same = picture("Screenshot same.png")
    tool_copy = os.path.join(STAGE, "DroppyCapture", "Screenshot same.png")
    os.makedirs(os.path.dirname(tool_copy))
    shutil.copy(same, tool_copy)
    before = len(items())
    check(put_with_link(tool_copy, tool_copy), "tool's copy is on the clipboard with its link")
    wait_until(lambda: len(items()) > before)
    change = show()["change"]
    move_in(same)
    check(sentinel(), "sentinel copied")
    rows = named("Screenshot same.png")
    check(len(rows) == 1 and tool_copy in rows[0][3].replace("%20", " "), "only the tool's copy is in the history")

    print("• a different picture on the clipboard doesn't stop the copy")
    other = picture("Clipboard picture.png")
    clip("put", other)
    dest = move_in(picture("Screenshot after copy.png"))
    check(wait_until(lambda: named("Screenshot after copy.png")), "copied")
    check(show().get("file") == dest, "and on the clipboard")

    print("• switched off, then on again")
    ctl("screenshots:0")
    move_in(picture("While off.png"))
    ctl("screenshots:1")
    check(sentinel(), "sentinel copied after switching on")
    check(not named("While off.png"), "nothing copied while off")

    print("• the screenshot folder changes while running")
    ctl(f"screenshotfolder:{OTHER}")
    check(os.path.realpath(dump()["screenshotFolder"]) == OTHER, "follows the new folder")
    move_in(picture("Old folder.png"), SHOTS)
    check(sentinel(OTHER), "a screenshot in the new folder is copied")
    check(not named("Old folder.png"), "the old folder isn't watched any more")
    ctl(f"screenshotfolder:{SHOTS}")

    print(f"• picking a screenshot whose file is gone, {os.environ.get('PICKS', '25')} times")
    gone_png = picture("Screenshot_gone.png", 1000, 700, tag=False)
    gone = os.path.join(STAGE, "DroppyCapture-gone", "Screenshot_gone.png")
    os.makedirs(os.path.dirname(gone))
    os.rename(gone_png, gone)
    before = len(items())
    check(put_with_link(gone, gone), "tool's copy on the clipboard")
    wait_until(lambda: named("Screenshot_gone.png"))
    shutil.rmtree(os.path.dirname(gone))
    gone_id = named("Screenshot_gone.png")[0][0]
    done = os.path.join(SCRATCH, "done")
    good, links = 0, set()

    def pick(item_id, has_files):
        if os.path.exists(done):
            os.remove(done)
        start = time.time()
        ctl(f"pasteitem:{item_id}:{1 if has_files else 0}:{done}")
        answered = wait_until(lambda: os.path.exists(done) and os.path.getsize(done) > 0, 20)
        # A lost request is a test harness problem (the notification never reached the app), not a
        # paste that went wrong; say which it was.
        check(answered, f"the app answered pick request for item {item_id}")
        return time.time() - start

    picks = int(os.environ.get("PICKS", "25"))
    for i in range(picks):
        took = pick(gone_id, True)
        s = show()
        if s.get("fileExists") and s.get("png") == [1000, 700] and s.get("file", "").startswith(os.path.join(HOME, "Pasted")):
            good += 1
            links.add(s["file"])
        elif os.path.exists(done):
            s.pop("text", None)
            print(f"  pick {i + 1}: took {took:.2f} s, app: {open(done).read()}, clipboard {s}")
        if os.environ.get("PICKS_VERBOSE"):
            print(f"  pick {i + 1}/{picks}: {took:.2f} s, app: {open(done).read()}")
    check(good == picks, f"a working file link every time ({good}/{picks})")
    check(len(links) == 1 and links.pop().endswith("/Screenshot_gone.png"), "the same file, with the original name")

    print("• the exported file deleted between picks")
    shutil.rmtree(os.path.join(HOME, "Pasted"))
    pick(gone_id, True)
    check(show().get("fileExists"), "written again on the next pick")

    print("• a file link that never comes doesn't hang the paste")
    before = len(items())
    clip("put", picture("Image only.png", tag=False))
    image_only = wait_until(lambda: [r for r in items()[before:] if r[1] == 1])
    image_id = image_only[0][0] if image_only else -1
    took = pick(image_id, True)
    check(took < 8, f"gave up after its limit ({took:.1f} s), didn't hang")
    took = pick(gone_id, True)
    check(show().get("fileExists"), "the next pick still works")

    print("• another copy during that wait ends it at once")
    if os.path.exists(done):
        os.remove(done)
    start = time.time()
    ctl(f"pasteitem:{image_id}:1:{done}")
    time.sleep(0.3)
    clip("text", "copied meanwhile")
    wait_until(lambda: os.path.exists(done) and os.path.getsize(done) > 0, 20)
    took = time.time() - start
    check(took < 2, f"returned as soon as something else was copied ({took:.1f} s)")

    print("• for comparison: the paste helper without Stash waiting on it")
    lost = 0
    for _ in range(10):
        subprocess.run([APP, "--paste", str(gone_id)], env=dict(os.environ, STASH_HOME=HOME),
                       stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL)
        lost += 0 if show().get("fileExists") else 1
    print(f"  link lost {lost}/10 times when the helper exits on its own (the race the handshake closes)")

    print("• memory and health")
    end = footprint(pid)
    print(f"  footprint {base:.0f} → {end:.0f} MB")
    check(end - base < 15, "no memory growth from copying and pasting pictures")
    check(proc.poll() is None, "app still running")
finally:
    proc.terminate()
    proc.wait(timeout=5)
    clip("restore", saved_clipboard)
    shutil.rmtree(SCRATCH, ignore_errors=True)

print(f"\n{passed} passed, {failed} failed")
sys.exit(1 if failed else 0)
