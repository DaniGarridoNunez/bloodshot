# Vial

Vial records your Mac's screen and hands back a video that already looks finished. Press Record, do
your thing, press Stop. The zooms are in, the pointer is steady, your camera sits in the corner.
Change what you like, or nothing, and export.

It is a native Mac app written in [Blood](https://blood-lang.org), with a thin layer of Objective-C
and Metal for the parts that only Apple's frameworks can do. It needs no account and sends nothing
anywhere.

![The bar, before and during a recording](docs/pictures/bars.webp)
![Three moments of an exported video. The view goes to the clicks by itself](docs/pictures/video.webp)
![The editor](docs/pictures/editor.webp)

## Build it

You need macOS 26 on Apple silicon, Xcode's command line tools and Blood 0.0.19 in
`.toolchain/blood`.

    scripts/bundle.sh
    open build/Vial.app

macOS asks for screen recording once. It asks for the camera and the microphone when you turn them on.

## Use it

| | |
| --- | --- |
| ⇧⌘2 | Start or stop, from anywhere |
| ⇧⌘1 | Mark a moment while recording. It becomes a zoom |
| ⏎ | Record, or skip the countdown |
| Esc | Put the bar away |

**Record** a display, a window or an area, with your camera, your microphone and the sound of the Mac.
Speaker notes stay out of the recording and scroll with your voice. An iPhone on its cable is one more
thing to record. Any `.mp4` or `.mov` opens as if Vial had recorded it.

**Edit** what Vial made. Drag the camera, a zoom or the end of a clip to where you want it. Everything
else has a button and a key.

| | |
| --- | --- |
| T | Cut the pauses |
| S, X, ⇧X | Split, remove what is before, remove what is after |
| Z, C | A zoom, the camera over the whole picture |
| W, P | Words and arrows, typed and drawn right on the picture |
| H, U, M | Hide, light up or magnify a part of it |
| ⌘F | Find passwords, addresses, faces or a word of your own, and hide them wherever they go |
| V | Speak over it. Your voice goes wherever its picture goes |
| R | Crop |
| A | Add another recording or a movie |
| J, K, L | Wind back, stop, wind forward |
| ? | All keys |

Captions are written on the Mac itself, light up with the voice and stand where you drag them. You can cut
the video by its words. The plus behind the last clip records more, and clips change places when you drag
them. A tall video is filled, and the view follows the pointer from side to side.
An edit never changes the recording.

**Export** MP4 up to 4K at 60 frames, GIF or ProRes. It starts while you are still choosing the name. Then
copy it, share it or show it in the Finder. ⌘C copies the picture you are looking at.

**Let an agent do it.** `claude mcp add vial -- $PWD/build/Vial.app/Contents/MacOS/Vial mcp`, or the same with
`codex`, lets it look at your recordings, edit and export them. You see each change arrive and can undo it.

Recordings live in `~/Movies/Vial`. They are saved every second, so a crash or an empty battery costs
one second at most.

## More

- [How it is built](docs/design.md), with every file format and test switch
- [What Blood was like to work with](docs/blood.md)

## Test it

    blood test                    # the rules about time, zoom, pointer and both windows
    blood test --seeds 5000:200   # the same rules with other made up recordings and edits
    scripts/test_first.sh         # four clicks from the first launch to a finished file
    scripts/test_app.sh           # records a clock with the real app and reads every exported frame
    scripts/test_edit.sh          # cuts, covers and a crop, read back from the finished file
    scripts/test_join.sh          # records more, moves it to the front, read back from the finished file
    scripts/test_bring.sh         # opens movies from elsewhere, cuts, adds and exports them, read back from the file
    scripts/test_safety.sh        # quits and kills it while it records
    scripts/test_compose.sh       # picture, sound, preview and export
    scripts/test_music.sh         # a song under the voice, read back from the finished file
    scripts/test_over.sh          # speaking over the finished video, read back from the finished file
    scripts/test_hands.sh         # presses anything, anywhere
    scripts/test_words.sh         # captions
    scripts/test_text.sh          # words and arrows, read back from the finished file
    scripts/test_secrets.sh       # finds what nobody should read, wherever it scrolls
    scripts/test_agents.sh        # what an agent does over the pipe, alone and while you edit
    scripts/test_capture.sh       # ScreenCaptureKit. Needs an unlocked Mac
