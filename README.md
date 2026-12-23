# Vial

Vial records your Mac's screen and hands back a video that already looks finished. Press Record, do
your thing, press Stop. The zooms are in, the pointer is steady, your camera sits in the corner.
Change what you like, or nothing, and export. Or let Claude, Codex or another agent do the editing, because
Vial is an [MCP server](#let-an-agent-edit) too.

It is a native Mac app written in [Blood](https://blood-lang.org), with a thin layer of Objective-C
and Metal for the parts that only Apple's frameworks can do. It runs on macOS only. It needs no account and
sends nothing anywhere.

![The bar, before and during a recording](docs/pictures/bars.webp)
![Three moments of an exported video. The view goes to the clicks by itself](docs/pictures/video.webp)
![The editor](docs/pictures/editor.webp)

## Install it

You need macOS 26 on Apple silicon, Xcode's command line tools and Blood 0.0.19 in
`.toolchain/blood`.

    scripts/install.sh

That builds Vial and puts it into Applications. Press ⌘Space, type Vial, press ⏎. Run it again to update.
`scripts/bundle.sh` only builds, into `build/Vial.app`.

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

Recordings live in `~/Movies/Vial`. While one runs it is saved every second, so a crash or an empty battery
costs one second at most. That leaves nothing to clean up: it is the recording itself, not a second copy, and the
notes that Vial kept for a crash are deleted when you press Stop. The recording stays until you move it to the Trash.

## Let an agent edit

Vial speaks the [Model Context Protocol](https://modelcontextprotocol.io). Tell your agent about it once.

    claude mcp add --scope user vial -- /Applications/Vial.app/Contents/MacOS/Vial mcp
    codex mcp add vial -- /Applications/Vial.app/Contents/MacOS/Vial mcp

Any other agent that starts MCP servers itself takes the same program with `mcp` behind it. Then ask for what
you want.

> Cut the pauses and the ums out of my last recording, add captions and hide every mail address.
> Then export it for a phone.

| | |
| --- | --- |
| `recordings`, `look`, `frame`, `transcribe` | Find a recording, read what happens in it, see any moment as a picture |
| `cut`, `speed`, `zoom`, `crop` | Choose what is shown, how fast and how large |
| `hide`, `annotate`, `style` | Hide what nobody should read, write and point, set the whole look |
| `undo`, `export` | Take back its last change, make the MP4, GIF or ProRes |

- When you have the recording open, you see each change arrive and can undo it. Yours are kept.
- An agent never changes the recording itself, and cannot start one. That stays with you.
- The pictures and the transcript that it asks for go to whoever runs its model. Hidden parts are hidden in the
  pictures. The transcript has what is said in the video, without what is cut out.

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

## Credits

The person in the pictures is [Rain](https://studio.blender.org/characters/rain/v4/), (c) Blender Foundation,
[studio.blender.org](https://studio.blender.org), under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Vial's
pictures put Rain into a kitchen and have them talk. The kitchen, the recipe page and the pancakes were made for Vial and
are in `tools/demo`.
