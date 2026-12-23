"""Writes a drive script for hands that press anything, anywhere.
  hands.py bar <seed> <seconds>
  hands.py desk <seed> <seconds> <folder.bloodshot>"""
import random
import sys

SHIFT, COMMAND, RIGHT = 2, 1, 1 << 16
NAMED = [27, 13, 32, 127, 9, 63232, 63233, 63234, 63235, 63272, 63273, 63275]
window, seed, seconds = sys.argv[1], int(sys.argv[2]), float(sys.argv[3])
r = random.Random(seed)
t = 1.0


def say(what):
    print(f"{t:.3f} {what}")


def spot(w, h):
    return f"{r.randint(1, w - 1)} {r.randint(1, h - 1)}"


def bar():
    global t
    z = r.random()
    if z < 0.44:
        # The size of each window, and a little beyond it.
        name, w, h = r.choice([("Bar", 560, 58)] * 6 + [("Menu", 290, 260)] * 2 + [("Picker0", 1728, 1117), ("Notes", 400, 320)])
        say(f"click {name} {spot(w, h)}")
        t += 0.1
    elif z < 0.6:
        name = r.choice(["Bubble", "Picker0", "Bar"])
        say(f"drag {name} {spot(300, 300)} {spot(1700, 1100)} 0.3")
        t += 0.35
    elif z < 0.64:
        say("type Notes hello")
    elif z < 0.69:
        say(f"scroll Bubble 0 {r.randint(-60, 60)}")
    elif z < 0.8:
        say("toggle")
        t += r.choice([0.05, 0.4, 3.4, 5])
    elif z < 0.86:
        say(f"key Desk {ord('w')} {COMMAND}")
    else:
        say(f"key {r.choice(['Bar', 'Bar', 'Bar', 'Picker0', 'Notes', 'Count'])} {r.choice(NAMED + [ord(c) for c in 'cmspnr1234'])}")


def desk():
    global t
    z = r.random()
    # Half of it on the timeline, where most can go wrong.
    y = r.choice([r.randint(1, 859), r.randint(610, 859)])
    if z < 0.42:
        say(f"click Desk {r.randint(1, 1359)} {y} {r.choice([0] * 8 + [SHIFT, RIGHT])}")
        t += 0.1
    elif z < 0.62:
        x, long = r.randint(1, 1359), r.uniform(0.08, 0.5)
        say(f"drag Desk {x} {y} {x + r.randint(-300, 300)} {y + r.randint(-60, 60)} {long:.2f}")
        # Now and then something happens before the hand lets go.
        t += long + r.choice([-0.05, 0.05])
    elif z < 0.86:
        say(f"key Desk {r.choice(NAMED + [ord(c) for c in 'zxschrrtfmubiwpvv?1234jjkll'])} {r.choice([0, 0, 0, SHIFT])}")
    elif z < 0.93:
        # Undo, redo, copy a picture or the video, save a picture.
        say(f"key Desk {ord(r.choice('zzzzcs'))} {r.choice([COMMAND, COMMAND | SHIFT])}")
        if r.random() < 0.3:
            say(r.choice(["target", f"target {sys.argv[4]}/../made"]))
    elif z < 0.97:
        say(f"scroll Desk {r.randint(-200, 200)} {r.randint(-200, 200)}")
    elif z < 0.985:
        say(f"size Desk {r.randint(900, 1700)} {r.randint(600, 1050)}")
    else:
        say("type Desk hello")


if window == "desk":
    say("key Bar 27")
    t += 0.1
    say(f"open {sys.argv[4]}")
    t += 1.2
while t < seconds:
    (bar if window == "bar" else desk)()
    t += r.choice([0.01, 0.03, 0.06, 0.12, 0.3])
# The first one closes the editor or ends a recording.
for _ in range(3):
    t += 1
    say("quit")
