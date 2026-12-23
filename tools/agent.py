"""The two sessions of scripts/test_agents.sh.

    agent.py alone|along PROGRAM HOME
"""
import base64, fcntl, glob, json, os, queue, subprocess, sys, threading, time

part, app, home = sys.argv[1:]
dir = f"{home}/Movies/Bloodshot/Clock.bloodshot"
bad = 0
def check(ok, what):
    global bad
    bad += not ok
    print("ok  " if ok else "FAIL", what)

class Agent:
    """What Claude Code does with a server it was given."""
    def __init__(self, **env):
        self.p = subprocess.Popen([app, "mcp"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, env={**os.environ, "HOME": home, **env})
        self.last, self.notes, self.heard = 0, [], queue.Queue()
        threading.Thread(target=self.read, daemon=True).start()
        self.about = self.ask("initialize", protocolVersion="2025-11-25", capabilities={}, clientInfo={"name": "claude-code", "version": "2"})["result"]
        self.send(method="notifications/initialized")
    def read(self):
        for line in self.p.stdout: self.heard.put(json.loads(line))
    def send(self, **m):
        self.p.stdin.write(json.dumps({"jsonrpc": "2.0", **m}).encode() + b"\n")
        self.p.stdin.flush()
    def begin(self, method, **params):
        self.last += 1
        self.send(id=self.last, method=method, params=params)
        return self.last
    def answer(self, id):
        while (m := self.heard.get(timeout=20)).get("id") != id: self.notes.append(m)
        return m
    def ask(self, method, **params): return self.answer(self.begin(method, **params))
    def call(self, tool, **given):
        """What the tool says, with the picture it shows in `self.picture`."""
        r = self.ask("tools/call", name=tool, arguments=given, _meta={"progressToken": 1})["result"]
        self.wrong = r["isError"]
        for c in r["content"]:
            if c["type"] == "image":
                self.picture = f"{home}/{self.last}.jpg"
                open(self.picture, "wb").write(base64.b64decode(c["data"]))
        return "\n".join(c["text"] for c in r["content"] if c["type"] == "text")
    def end(self):
        self.p.stdin.close()
        return self.p.wait(5)

APP = 0.1527777, 0.1418979, 0.6944444, 0.7162041
def clock(path, where=APP):
    """The (frame time, clock) pairs of a video or a picture without a border, in which the app is `where`. None is
    where nobody can read it."""
    out = subprocess.check_output([sys.executable, "tools/stage/read.py", path, *map(str, where)], text=True)
    return [(float(t), None if c == "-" else float(c)) for t, c in (l.split() for l in out.splitlines())]
def red(path, x, y, at=0):
    """Whether a picture is red there, or a video at that second."""
    r, g, b = subprocess.check_output(["ffmpeg", "-v", "error", *(["-ss", str(at)] if at else []), "-i", path, "-frames:v", "1", "-vf", f"crop=2:2:{x}*iw:{y}*ih,scale=1:1", "-f", "rawvideo", "-pix_fmt", "rgb24", "-"])
    return r > 180 and g < 90 and b < 90
def middle(path):
    """The (frame time, clock) pairs of a 9:16 video or picture that the recording fills without a border and without a
    pointer to follow, so that its middle shows. Ten of the clock's twenty bits are in sight, which tell 32 ms apart."""
    w, h = map(int, subprocess.check_output(["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries", "stream=width,height", "-of", "csv=p=0", path], text=True).split(","))
    wide = 3456 / 2234 * h / w
    at = [int(w * (0.5 + wide * (APP[0] + APP[2] * (b + 0.5) / 20 - 0.5))) for b in range(5, 15)]
    row = int((APP[1] + APP[3] * (1 - 12 / 600)) * h) & ~1
    line = subprocess.check_output(["ffmpeg", "-v", "fatal", "-i", path, "-vf", f"crop={w}:2:0:{row},format=gray", "-fps_mode", "passthrough", "-f", "rawvideo", "-"])
    out = []
    for i in range(len(line) // (2 * w)):
        bits = [line[i * 2 * w + x] for x in at]
        out.append((i / 30, sum((v > 127) << (14 - b) for b, v in enumerate(bits)) / 1000 if all(v < 60 or v > 195 for v in bits) else None))
    return w, h, out
def edit(): return json.load(open(f"{dir}/edit.json"))
def until(done, seconds=5):
    """How long it took."""
    start = time.time()
    while not done() and time.time() < start + seconds: time.sleep(0.01)
    return time.time() - start

def alone():
    words = f"{home}/said.json"
    said = [("This", 0.2, 0.6), ("um", 0.9, 1.2), ("is", 1.5, 1.8), ("Bloodshot.", 2.0, 2.4), ("Two", 5.0, 5.3), ("words.", 5.4, 5.7)]
    json.dump({"language": "en-US", "words": [{"text": t, "a": a, "b": b} for t, a, b in said]}, open(words, "w"))
    a = Agent(BLOODSHOT_WORDS=words)
    tools = [t["name"] for t in a.ask("tools/list")["result"]["tools"]]
    check(a.about["serverInfo"]["name"] == "bloodshot" and tools == "recordings look frame transcribe cut zoom hide annotate crop speed style undo export".split(), f"tools: {' '.join(tools)}")
    check(a.call("recordings") == "Clock, 2025-12-23 " + time.strftime("%H:%M", time.localtime(1766448000)) + ", 8 s", "the list has name, date and length")

    a.call("style", backdrop="#000000", padding=0, corners=0, shadow=0, pointer=False)
    a.call("frame", at=5)
    check(abs(clock(a.picture)[0][1] - 5) < 0.02, f"the picture of second 5 shows the clock at {clock(a.picture)[0][1]}")

    first = edit()
    told = a.call("crop", seen_at=5, **dict(zip("xywh", APP)))
    check(told.startswith("Cropped the screen to 2400 × 1600 pixels.") and abs(clock(a.picture, (0, 0, 1, 1))[0][1] - 5) < 0.02, "a crop to the app shows all of it and nothing else")
    a.call("hide", x=0, y=0.9, w=1, h=0.1, seen_at=5)
    check(clock(a.picture, (0, 0, 1, 1))[0][1] is None, "what is hidden in the crop cannot be read")
    a.call("crop", all=True, seen_at=5)
    check(clock(a.picture)[0][1] is None and edit()["crop"] == first["crop"], "nor once all of the screen shows again")
    finder = f"{dir}/QuickLook/Preview.jpg"
    until(lambda: os.path.exists(finder))
    check(clock(finder)[0][1] is None, "nor in the picture that the Finder has")
    for _ in range(3): a.call("undo")
    check(edit() == first, "undo takes all three back")
    until(lambda: os.path.exists(finder))
    check(clock(finder)[0][1] is not None, "also in the Finder")
    a.call("annotate", words="Look\nhere", colour="#FF0000", x=0.5, y=0.5, size=10, seen_at=1, **{"from": 0, "to": 2})
    check(red(a.picture, 0.5, 0.41) and not red(a.picture, 0.5, 0.3), "words stand on their plate where they were wanted")
    a.call("annotate", colour="#FF0000", x=0.8, y=0.8, to_x=0.3, to_y=0.3, seen_at=1, **{"from": 0, "to": 2})
    check(red(a.picture, 0.325, 0.309) and "\"Look\\nhere\"" in a.call("look"), "an arrow points where it was told to")
    a.call("annotate", remove=True, **{"from": 0, "to": 2})
    check(edit() == first, "and both go again")
    told = a.call("style", shape="9:16")
    check("shape 9:16, fit fill" in told, "a tall video begins with a picture as high as it is")
    a.call("annotate", words="Here", colour="#FF0000", x=0.3, y=0.3, size=8, seen_at=1, **{"from": 0, "to": 2})
    a.call("export", size=720, fps=30, to=f"{home}/tall.mp4")
    w, h, read = middle(f"{home}/tall.mp4")
    right = [c for t, c in read if c is not None and -0.005 <= t - c < 0.07]
    check((w, h) == (720, 1280) and len(right) == len(read) == 240, f"{len(right)} of the {len(read)} frames of a {w} x {h} file show the middle of the clock at its time")
    check(red(a.picture, 0.3, 0.27) and red(f"{home}/tall.mp4", 0.3, 0.27, at=1), "and words stand where the frame showed the place")
    told = a.call("style", shape="16:9", fit="fill")
    check(a.wrong and "is for a video that is narrower" in told, f"16:9: {told}")
    a.call("undo"), a.call("undo")
    check(edit() == first, "undo makes it wide again")
    start = time.time()
    told = a.call("hide", word="budget")
    check(told.startswith("Hid “budget” in ") and len(edit()["covers"]) > 0, f"{told} It took {time.time() - start:.1f} s")
    a.call("undo")
    a.call("hide", x=0, y=0, w=1, h=1, seen_at=1)
    said = [a.call("hide", word=w) for w in ("budget", "zeppelin")]
    check(said[0].replace("budget", "zeppelin") == said[1] and len(edit()["covers"]) == 1, f"under a cover it is as if it were not there: {said[0]}")
    a.call("undo")

    check("This um is Bloodshot." in a.call("transcribe"), "what is said is written down")
    told = a.call("cut", every="um"), a.call("look")
    check(told[0].startswith("Took out 1 “um”.") and "0.2–0.6 This\n" in told[1] and "1.5–2.4 is Bloodshot.\n" in told[1], "the um is cut")
    before = edit()["clips"]
    check(a.call("cut", every="pause").startswith("Cut 1 pause") and edit()["clips"] != before, "so is the pause")
    check(a.call("undo").startswith("Took back: cut 1 pause") and edit()["clips"] == before, "and undo brings the pause back")
    check(a.call("cut", words="two words").startswith("Cut “two words”."), "words are cut by what is said")
    a.call("zoom", **{"from": 0, "to": 0.8, "level": 3, "x": 0.5, "y": 0.5, "seen_at": 0.4})
    check(clock(a.picture)[0][1] != 0.4 and edit()["zooms"][0]["level"] == 3, "a zoom is there and seen")
    a.call("undo")
    a.call("speed", **{"from": 7, "to": 7.5, "speed": 2})
    a.call("hide", x=0.15, y=0.14, w=0.7, h=0.72, seen_at=6.2, **{"from": 6, "to": 7})
    check(clock(a.picture)[0][1] is None, "nobody can read the clock in the picture of what was just hidden")
    a.call("frame", at=6.8, width=2560)
    check(clock(a.picture)[0][1] is None, "nor in a larger one of another second")

    for given, want in [(("cut", {"recording": "Demo"}), "No recording is called “Demo”. There is 1 recording: “Clock”."),
                        (("frame", {"at": 5.35}), "Second 5.35 is not in the video. It has "),
                        (("hide", {"x": 200, "y": 90, "w": 100, "h": 50, "seen_at": 1}), "Points and boxes are shares"),
                        (("zoom", {"from": 2}), "zoom needs “to”")]:
        said = a.call(given[0], **given[1])
        check(a.wrong and said.startswith(want), f"{given[0]} {given[1]}: {said}")
    check(a.ask("tools/call", name="record", arguments={})["error"]["code"] == -32602, "a tool that is not there is an error")

    a.notes.clear()
    start = time.time()
    told = a.call("export", size=720, fps=30, to=f"{home}/out.mp4")
    took = time.time() - start
    steps = [n["params"]["progress"] for n in a.notes]
    check(told.startswith(f"Exported to {home}/out.mp4: ") and len(steps) > 3 and steps == sorted(steps), f"{told} It took {took:.1f} s and said {len(steps)} times how far it was")
    clips = [(c["at"]["a"], c["at"]["b"], c["speed"]) for c in edit()["clips"]]
    def source(t):
        for x, y, speed in clips:
            if t < (y - x) / speed - 1e-6: return x + t * speed
            t -= (y - x) / speed
        return clips[-1][1]
    read = [(source(t), c) for t, c in clock(f"{home}/out.mp4")]
    # It fades in before its time and out after it, where the video runs twice as fast.
    inside, outside = [c for t, c in read if 6.02 < t < 6.98], [(t, c) for t, c in read if not 5.85 < t < 7.3]
    check(len(inside) > 20 and not any(inside), f"nobody can read the clock in the {len(inside)} frames of the file that hide it")
    right = [c for t, c in outside if c is not None and abs(t - c) < 0.035]
    check(len(right) == len(outside) > 100, f"{len(right)} of the {len(outside)} others show the time that the edit gives them")

    b = Agent()
    both = [(x, x.begin("tools/call", name="export", arguments={"size": 720, "fps": 30})) for x in (a, b)]
    told = [x.answer(id)["result"]["content"][0]["text"] for x, id in both]
    files = sorted(glob.glob(f"{home}/Movies/Bloodshot/Exports/*"))
    check(b.end() == 0 and [os.path.basename(f) for f in files] == ["Clock (2).mp4", "Clock.mp4"] and all(any(t.startswith(f"Exported to {f}: ") for t in told) for f in files), f"two exports at the same time: {told}")
    check(len(clock(files[0])) == len(clock(files[1])) == len(read), "are two whole files")

    # Nobody waits for it any more, and then the agent's program ends in the middle of another one.
    long = a.begin("tools/call", name="export", arguments={"size": 2160, "to": f"{home}/never.mp4"}, _meta={"progressToken": 2})
    until(lambda: a.heard.qsize() > 1)
    a.send(method="notifications/cancelled", params={"requestId": long})
    a.ask("ping")
    check(not any(n.get("id") == long for n in a.notes) and not glob.glob(f"{home}/*never*"), "an export that is cancelled gets no answer and leaves no file")
    a.begin("tools/call", name="export", arguments={"size": 2160, "to": f"{home}/never.mp4"}, _meta={"progressToken": 3})
    until(lambda: a.heard.qsize() > 1)
    check(a.end() == 0 and not glob.glob(f"{home}/*never*"), "nor does one whose agent is gone, and the server ends")

def along():
    a = Agent()
    a.call("style", padding=0)
    whole, padded = edit()["clips"], edit()["look"]["pad"]
    # The hand is on Padding in the inspector from 5 to 6 seconds.
    open(f"{home}/drive", "w").write(f"0.6 open {dir}\n1.0 size Desk 1360 860\n4.0 shot Desk {home}/desk.png\n4.4 key Desk 122 1\n5.0 drag Desk 1100 407 1300 407 1\n8.0 drag Desk 1300 407 1200 407 0.5\n10.5 quit\n")
    start = time.time()
    with open(f"{home}/err.txt", "w") as err:
        bloodshot = subprocess.Popen([app], stderr=err, env={**os.environ, "HOME": home, "BLOODSHOT_FAKE": "1", "BLOODSHOT_DRIVE": f"{home}/drive"})
    def at(t): time.sleep(max(0, start + t - time.time()))
    def said(): return not json.load(open(f"{dir}/agent.json"))["news"]
    try:
        at(3)
        icons = [subprocess.run(["lsappinfo", "find", f"pid={p.pid}"], capture_output=True, text=True).stdout.strip() for p in (bloodshot, a.p)]
        check(icons[0] != "" and icons[1] == "", "the server is no app to the Mac, which has no icon for it")
        a.call("cut", **{"from": 2, "to": 3})
        took = until(said)
        check(said() and len(edit()["clips"]) == 2, f"a change is in the open editor after {took * 1000:.0f} ms")
        at(4.8)
        check(edit()["clips"] == whole, "Command Z takes it back")
        check(a.call("undo").endswith("The person had taken this back already: cut 1 s."), "and the agent is told so")
        at(5.5)
        a.call("cut", **{"from": 5, "to": 6})
        a.call("style", padding=10)
        time.sleep(0.2)
        check(not said(), "a change waits as long as a hand is on the document")
        at(6.5)
        until(said)
        e = edit()
        check(said() and len(e["clips"]) == 2 and e["look"]["pad"] not in (padded, 0.025), f"what the agent cut and what the hand set are both kept, padding {e['look']['pad']:.3f}")
        check(a.call("look").startswith("The person has changed this recording since your last call."), "and the agent hears that the person did something")

        # An agent that was stopped in the middle of a change keeps the lock.
        stuck = open(f"{home}/Library/Application Support/Bloodshot/recordings.lock", "r+")
        fcntl.flock(stuck, fcntl.LOCK_EX)
        old = open(f"{dir}/edit.json").read()
        at(9)
        waits = glob.glob(f"{dir}/waiting-*.json")
        check(len(waits) == 1 and open(f"{dir}/edit.json").read() == old and not glob.glob(f"{dir}/QuickLook/*.jpg"), "while an agent is stuck, what the hand does is on the disk beside the edit")
        now = json.loads(json.load(open(waits[0]))["now"])["look"]["pad"]
        check(now != e["look"]["pad"] and f"padding {round(now * 400)}%" in a.call("look"), "and every agent sees it")
        # It goes on and writes what it had.
        open(f"{dir}/edit.json", "w").write(old)
        fcntl.flock(stuck, fcntl.LOCK_UN)
        until(lambda: not glob.glob(f"{dir}/waiting-*"))
        check(not glob.glob(f"{dir}/waiting-*") and edit()["look"]["pad"] == now, f"it is still there after the agent wrote its older edit, padding {now:.3f}")
        check(bloodshot.wait(6) == 0 and open(f"{home}/err.txt").read() == "", "the app ends as always")
    finally: bloodshot.kill()
    a.end()

globals()[part]()
sys.exit(bad > 0)
