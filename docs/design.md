# Bloodshot design

Bloodshot records a Mac screen and hands back a polished video. It is written in Blood. A thin
Objective-C and Metal host does the work that only Apple frameworks can do.

The goal is that somebody presses Record, does their thing, presses Stop, and already likes what
they see. Everything after that is optional.

## Packages

| Package | Holds | May touch |
| --- | --- | --- |
| `reel` | The take, the edit, every rule about time, zoom, pointer and camera | Nothing. Pure functions |
| `lens` | Capture, camera, compositing, playback, export | Apple frameworks, through one polled C interface |
| `bloodshot.kit` | Colours, type, springs, shared controls | `ui` |
| `bloodshot.deck` | The recording side: bar, picker, countdown, camera bubble | `reel`, `lens`, `bloodshot.kit` |
| `bloodshot.desk` | The editor | `reel`, `lens`, `bloodshot.kit` |
| `bloodshot.agent` | `Bloodshot mcp`, the server for agents | `reel`, `lens`, `bloodshot.desk` without its window |
| `bloodshot` | Windows, menu bar item, hotkey, settings, routing between deck and desk | All of the above |

One idea carries the whole app. `reel.bake` turns an edit into a flat list of `reel.Frame`, one for
each output frame, and the host draws frame `i` when asked for output time `i / fps`. The preview
and the export draw the same list with the same shader, so they cannot disagree. No Blood code runs
on a foreign thread. Everything interesting can be tested without a screen.

## Files of a recording

`~/Movies/Bloodshot/<name>.bloodshot/` holds:

| File | Written by | Holds |
| --- | --- | --- |
| `screen.mov` | `lens` | HEVC picture with no pointer in it, or the H.264 of a movie that was opened, then up to two audio tracks: system, mic |
| `camera.mov` | `lens` | HEVC camera picture, no sound. Absent without a camera |
| `cursor-<n>.png`, `cursors.txt` | `lens` | Each pointer picture seen. A line `<n> <hot x> <hot y> <w> <h>` in points for each. Absent for a phone |
| `events.bin` | Bloodshot | Packed `reel.Event` |
| `take.json` | Bloodshot | `reel.Take` |
| `face.rgba` | Bloodshot | A small picture from its middle for lists: 108 rows of RGBA8. Made when the editor first shows it |
| `edit.json` | Bloodshot | `reel.Edit`. A recording without one, or with one that cannot be read, has lost it: it had one before it had a `take.json` |
| `waiting-<number>.json` | Bloodshot | What the person did while an agent had the lock, see Agents. Absent but for a moment |
| `left.json` | `bloodshot` | The output second at which the editor was closed. Absent until then |
| `words.json` | `lens` | `reel.Transcript`, what was said. Absent until somebody asks for it |
| `agent.json` | Bloodshot | `bloodshot.agent.Trail`: what agents changed, for their undo and for the line that tells the person. Absent until one did |
| `events.part` | `lens` | The rows of `events.bin` so far, while recording |
| `draft.json` | Bloodshot | `bloodshot.Draft`, while recording |
| `voice.m4a` | `lens` | The microphone cleaned and evened out, once somebody asked for it |
| `music-<n>.*` | `lens` | A copy of the song under the video, as it came. `Edit.music` says which. The others are deleted when the editor closes |
| `over-<n>.m4a` | `lens` | What somebody said over the finished video. `Edit.overs` says which are heard. The others are deleted when the editor closes |
| `mask.mov` | `lens` | Where the person is in each picture of `camera.mov`, light on dark, once the background was blurred or removed |
| `faces.bin` | `lens` | Where the face is in `camera.mov`, five `reel.Face` a second |
| `QuickLook/Thumbnail.jpg`, `QuickLook/Preview.jpg` | `lens` | A moment of the finished video, for the Finder and its space bar. Gone with each change of the edit, and made anew when the editor closes or an agent has changed something |

A recording is whole once it has a `take.json`, and `events.part` and `draft.json` are gone then. If Bloodshot dies
before that, `bloodshot.rescue` makes it whole at the next launch from those two and the length of the
picture, which is on disk to the last whole second.

`voice.m4a`, `mask.mov`, `faces.bin` and `QuickLook/` are made from the recording and may be deleted: they are made
again when they are needed.

The Finder needs both pictures, the small one for its lists and the large one for the space bar, and nothing in the
bundle of the app. They come from the middle of the video, or from the nearest moment at which nothing is magnified, so
that the backdrop shows. What is covered in the video is covered in them. They are written after the editor is gone,
and Bloodshot waits up to 3 s for them when it quits.

`~/Movies/Bloodshot/Exports/` holds the videos made for "Copy video", which asks nobody where to put them.
`~/Movies/Bloodshot/.export/` is where every export is made, and `.export.png` a picture for the clipboard. What a
crash left there goes at the next launch.

A take is never changed after recording stops, except that another one can come behind it (see "Several
recordings in one"). All editing lives in `edit.json`. A field that is added later has a default, so an
old file keeps opening and looks as it did.

An event never says which letter was typed. A key keeps its name only when it is part of a shortcut
or has no letter, like ⏎ and the arrows. A letter is written as "something was typed", so a password
cannot be read out of a recording. ⇧ alone does not make a shortcut.

## Time

Source seconds are positions in the take with pauses removed. Output seconds are positions in the
finished video. Clips, zooms, scenes, covers and callouts are stored in source seconds, so trimming the start
never moves a zoom off the click it belongs to. `Edit.to_src` and `Edit.to_out` are the only
conversions. Key labels are in source seconds too. The host draws covers, callouts and labels by `Frame.src`.

## Units on the canvas

x runs 0..1 across the canvas and y runs 0..1 down it. Any other length is a share of canvas
height. A canvas point `p` is drawn at `(p - c) * zoom + 0.5`, where `c` is `Frame.cx, Frame.cy`.
The camera bubble is drawn after that, straight on the output, so zooming never moves it. A cover's
box is in shares of the recorded picture, so it stays on what it hides or lights while zoomed.
Text is drawn last, at the size of the output, and keeps clear of the camera, see Captions.

`Look.fit` says how the picture lies in a video that is narrower than what shows of it (`reel.narrow`). `Whole`
shows all of it. `Fill` makes it as high as the padding lets it be, so `Style.card` begins left of 0 and ends right
of 1, and `cx` goes past the canvas on both sides. What shows is a frame that stands still between the padding, with
the corners, the bezel and the shadow, and the picture slides under it. `Frame.cut_l` and `Frame.cut_r` say how much
of the picture's width that frame leaves out. The view still rests at 1x, so the camera and the backdrop take no
notice, and a zoom of 2x shows everything twice as large as filled. In a video that is not narrower `fit` says nothing.
An edit without the word is `Whole`, as it always was.

A cover fades outside of its span, never inside, so what it hides is hidden from the first frame. Its
colour comes from the picture around it. What is under any cover is never read, so it cannot be
worked out from the colour.

A loupe is a cover too. It shows its box twice as large, or as large as the canvas has room for, from the
pixels of the recording, so small text gets sharper as well as bigger. It grows out of the box in the 0.45 s
before its span and goes back after it, always lies over the box it came from, and moves with the zoom.
In the editor it is taken hold of where it is seen, not where it looks. What is hidden is hidden in it as
well. A light does not dim it. The pointer is enlarged with the rest and passes under the rim. The camera
and the captions lie on top.

A callout is words or an arrow that somebody put on the picture (`Edit.callouts`, `lens/mac/callout.m`). Like a
cover it is placed in shares of the recorded picture, so it stays on what it points at and grows with the zoom. It
lies over the picture, the pointer and every cover, and under the camera and the captions. Words lie over arrows, so an
arrow can start under them.

- It is whole from its first second to its last, so what the playhead shows is what was made. Words spring up in the
  0.42 s before it, an arrow draws itself from its tail to its head in the 0.35 s before it, and both fade in the
  0.18 s after it. These are seconds of the video, whatever the speed of the clip.
- The type is SF Pro semibold with the system's fonts for emoji and other scripts. Its size is a share of the
  height of the picture. A line that would be wider than the picture breaks at a word, or in it when it is one long word.
- With a plate the words are black or white, whichever reads better on it. Without one, and round an arrow, there is an
  edge of the opposite lightness and a soft shadow. So any colour reads on any picture.
- An arrow bends upwards whichever way it points, its line gets wider towards the head, and both shrink when it
  is short.
- The type is set once at 100 points and scaled, so a line breaks at the same letter in the window and in a 4K file.
  Letters are printed at 1.5 times the pixels they cover at the zoom of the moment, and again when the zoom doubles.
- They have a layer of their own that is drawn again only when something in it moved. A still frame at 3840x2160
  takes 2.3 ms of the GPU, and 2.5 with words and an arrow on it. One that zooms takes 4.3 and 6.0. Without
  callouts it costs what it did before there were any (M4 Pro, `tools/lens_test`).

## Backdrops

`reel.meshes()` has the drawn ones: five colours, a seed and the way they are put together. The first twelve melt their
colours into each other (`mesh` in `lens/mac/compose.metal`). The others are cloth, waves, light and petals
(`lens/mac/scenery.metal`), and have edges, so they can be blurred as a picture can. A project stores the index, so new
ones go to the end. All fit any canvas: a wide one shows more to the sides, a tall one more above and below.

The Backdrop page shows one kind at a time: Soft, Scenes, or the wallpapers of macOS. It opens at the one in use. What it
does not show is not made.

- Wallpapers belong to Apple, so none is in Bloodshot. It reads those that the Mac has where macOS keeps them:
  `Desktop Pictures`, and the programs that draw the newest. It also looks where macOS 14 put those that System Settings
  fetched. Whether macOS 26 still puts them there was not tried. What is narrower than 2560 pixels is only the small
  picture of one and is left out.
- A project stores the path. A file with two pictures has one for the day and one for the night, and `#1` behind the
  path stands for the second. On a Mac without that file the video has a dark colour there, as with any lost picture.
- Seventeen of them are there in small after about a second, one after the other in the background.

`scripts/test_compose.sh` holds each small picture against the backdrop that the video gets.

## The crop

`Edit.crop` is the part of the recorded picture that shows, in shares of it, on whole pixels and at least
64 of them each way. It belongs to one recording: no preset and no next recording takes it over. A file
that says nothing about it shows everything.

Zooms, covers, pointer and clicks stay in shares of everything that was recorded, so choosing another part
moves none of them off its place. `reel` looks through the crop in one place, `Take.through` and
`Edit.through`, before it bakes. From there on the part is the picture: a pointer beyond it is like
one that left a recorded window, and a zoom or a camera scene does what it did for a recording of that size.
`Edit.recrop` changes it. Zooms that a person made stay as they are, and the ones that Bloodshot chose are chosen again.

- `Style.crop` tells the host the part. The shader reads only pixels inside of it, for the picture, the blur, the
  loupe and the colour of a cover, so nothing beyond its edge bleeds in.
- With `Look.bezel` the corners shrink with the shorter side. A phone without its status bar is still a phone, and
  a small part of it gets small corners.
- `lens.Host.whole` gives the bare recorded picture at the playhead as a second texture, with every hidden
  part hidden. `lens.Host.edges` finds the long straight lines in it.

## Motion

Motion is critically damped unless a drag gave it speed. It is simulated in output time, so a clip
at 4x does not make the zoom four times as fast. Pointer smoothing is done in source time.

- Zoom level eases in log space, so 1x to 2x feels like 2x to 4x.
- While following, the view holds still until the pointer leaves the middle 40 percent of it.
- A picture that fills the video is not tracked. `reel/bake_pan.blood` plans over the whole video where the view
  rests, as the camera's way out of the pointer's is planned: missing a click costs much, missing the pointer
  something, and so does every move. So it stands still for small movements, for a short trip and while somebody
  types, goes in one glide that is slower than a zoom, is there before a click, and moves on a cut if it can. In a
  zoom the zoom decides. Where nobody pointed, as on a phone, the middle shows. A zoom that holds a spot goes there.
- The view never shows anything outside the canvas, or outside the picture that fills it. Magnified and at rest it shows only the picture and
  its bezel, or has them in the middle when they are smaller than the view.
- Side by side the view is less than 1x, which makes the picture smaller and moves it over. The
  backdrop stays as it is. In a tall video that is filled, screen and camera take half of the height each.
- When a cut skips content the view snaps to where it was going. The cut hides it.
- The smoothed pointer passes exactly through every click.
- With `Pointer.loop` the pointer glides back to where it began in the last 0.6 s. Zooms and camera do
  not, so a zoom at the very end still jumps when the video repeats.

A click is a guess at what matters, a mark is not. The person makes a mark with a hotkey while they
record, and it always gets a zoom. A mark alone holds the place that was pointed at. A mark among
clicks joins their zoom. A mark made with the button in the capsule is moved to where the pointer
last rested or clicked before it came to the bar.

## Camera

The camera makes way when the pointer comes to work under it. It has a home and three other places,
the mirror images of home. All of the pointer's visits are known before the first frame, so the moves
are planned over the whole video at once, and the calmest plan wins. The camera leaves 0.5 s early,
ignores a pointer that only crosses it, and stays away while the pointer keeps coming back. It fades
out only when no place is free. While somebody drags the camera in the editor, bake with
`Camera.dodge` off, or it may stand elsewhere than the hand.

`Style.cam_back` tells the host what to do with the room behind the person. With `CAM_REMOVE` there is
no bubble: the camera rect has the camera picture's own aspect, no corners, no border and no shadow,
and the host draws only the person in it. Placed near the bottom, the rect stands on the edge of the
canvas, because a person cut off in mid air looks wrong.

With `Camera.follow` the part of the camera picture inside the shape goes with the face: the face in the middle,
the eyes a third of the way down. A new edit has it on, and an old file that says nothing about it has it
off. `lens.Host.faces` finds the face with Vision on the GPU, five times a second of film and about fifteen times
as fast as the film plays. `reel.bake` turns that into `Frame.cam_dx` and `cam_dy`.

- It is a calm operator, not a tracker. The video is sorted into stretches in which one framing fits, within
  8 percent of what shows. The framing stands perfectly still in each and glides to the next, leaving a little
  before the person does. What is over in half a second moves nothing.
- It never shows anything outside the camera picture and never magnifies. In a square at `crop` 1 there is room
  to the sides and none above or below. A camera that fills the canvas shows all of its picture.
- While nobody is found it stays where it was. A cut lands in place.
- Bake again as more rows come in. The preview glides from what it showed to what it shows now, so a face that is
  found late is no jump. The editor does so around the playhead twice a second and for all of the video at the end,
  never during a drag. An export draws the frames it was given, so it waits until `faced` says `DONE` or `FAILED`,
  and then draws the edit as it was when Export was pressed.

## Looks of the camera

`Camera.tone` is five numbers, -1..1, and 0 is as recorded: `light`, `warmth`, `tint` (green to pink), `punch`
and `color`. `reel.grades` names good sets of them. The look on screen is the one whose numbers are the camera's. A
preset carries them. The editor shows every look on the camera's own picture at the playhead, which
`lens.Host.portraits` makes in 0.2 s. "Webcam" is for a camera that is dark, flat and greenish. When the camera is far off, only the
numbers bring it back.

The host works in linear light, after the person is cut out and before the border. White balance keeps grey as light
as it was. One curve then moves light: 0 and 1 stay where they are and it never folds, so nothing burns out and
nothing drowns. Colour thins out towards white as on film. That is what keeps a bright face from turning orange.
`scripts/test_compose.sh` holds every look to that on five shades of skin.

## Cutting for the person

`reel.tighten` cuts the pauses and `reel.hurry` speeds up long typing. Both depend on the take alone,
so doing one twice changes nothing. Each is one step of undo.

- A pause is where nobody speaks and no hand moves. A pointer that drifts less than 0.4 percent of the
  picture is at rest.
- 2.8 s stay after anything the hands did, to read the result. A zoom is over by then, so the cut
  does not show. 0.7 s stay before the hands move again, 0.4 s before a voice and 0.5 s after it.
- A cut must save 1 s. So 4.5 s without a hand moving is the shortest pause that is cut.
- The wait before the first action and the way to the stop button go first. They need to save only
  0.3 s, because no jump is seen there.
- The room and the voice are both told from the take's own loudness, because microphones differ.
  Speech has to get half the way from one to the other, in decibels. In doubt the sound stays.
- A take in which nobody did or said anything stays whole. The picture must be what matters.
- Typing plays normally for 0.6 s, then at 2, 4 or 8 times, whichever first brings it under 6 s.
  Stretches under 5 s stay. A click, a shortcut or a word ends a stretch.
- Neither knows whether the picture itself moves. A video that plays while nobody touches anything
  counts as a pause unless its sound is in `loud`, so pass the louder of the microphone and the
  system sound when that sound matters.

## Music

`Edit.music` is one song for the whole video. It lies under the finished video, so a cut or a speed never touches
it. `lay_song` builds it for preview and export alike.

- It is copied into the recording's folder and listened to once. That gives its loudness by BS.1770, its peak, and
  where it begins and ends without the silence around it.
- Its level hangs on the voice of this take, measured where somebody speaks: 8 dB below it in the pauses, 20 dB
  below it under words, which is what WCAG 1.4.7 asks for. Where nobody speaks in the whole take it plays at
  -16 LUFS, as loud as a clean voice. So a song sounds the same whatever it was mastered at. `Music.level` turns all of it.
- Whoever speaks is the microphone, or without one the Mac's sound. Words are told from the loudness that draws the
  waveform, by the rule of `reel.tighten`. It is down when the first word begins, and pauses under 2.2 s do not
  bring it back.
- When it is shorter than the video it begins again over its own last 30 ms. It starts within 0.8 s and fades out over the last 2.5 s.
- A song that cannot be read is said on the page and in a note, plays nowhere, and stops an export with sound.
- `AVMutableAudioMixInputParameters` takes as long for a ramp as it has ramps already, so a glide is one ramp.

## Voice-overs

V, or the microphone among the tools of the timeline, counts down and plays the video from the playhead, and what is
said becomes a voice in a lane of its own. `Edit.overs` holds them: the number of the file, the part of it that is
heard, a volume, and one second of the recording.

- That second is the picture that showed at the first word. It is a second of the recording and not of the finished
  video, because no cut, speed or new order moves it. So a voice goes wherever its picture goes. A second for the end
  as well would have to stretch or cut words when the picture under them gets shorter, so there is none: from its
  first word on a voice runs as it was spoken.
- When the video gets so short that two voices would meet, the later one waits for the earlier one and is in step
  again after the next pause. A voice whose picture was cut out is heard where the cut is. Nothing but the end of the
  video ends a voice early. The block then has an amber end, its page says how many seconds are lost, and the change
  that did it is told in a note with Undo.
- "Cut the pauses" and the speed for long typing leave the picture under a voice alone, for somebody speaks there.
- While somebody speaks the video is silent and nothing else can be changed. It ends with Space, Return, Esc or Stop,
  at the end of the video or where the next voice begins. There `speak.m` stops by itself, whether anybody asks it to
  or not. Less than 0.3 s, or perfect silence in all of the wave, leaves nothing behind. All of it is one step for Undo.
- "Say it again" lets go of the old voice only when the new one is whole: finished, read once more, and with something
  to hear in it. Until then `edit.json` holds both, so a crash leaves both, one after the other. When the new one
  fails, the old one is back, and a window that was to close stays open to say why. When the microphone goes away in
  the middle, what was said stays, and Undo in the message brings the old one back.
- A file is never written over. The editor counts on from the highest number that lies in the folder, also when the
  edit that has it cannot be read, and `lens` refuses a number that is taken. So Undo always finds the file it needs.
- The file grows on the disk every second, as `screen.mov` does, and `edit.json` hears of it as often. A crash costs a
  second at most.
- What the encoder does not take, because it or the disk is busy, waits in memory and goes out in order. `Sound` in
  `movie.m` does that, so a recording loses no sound either. After ten seconds speaking ends, says so, and what can be
  read stays. In a recording silence takes the place of what comes after those ten seconds.
- A trim moves one end only, and never changes whose turn it is: the start of a voice goes no further than the picture
  of the next one.
- `lay_overs` builds them for preview and export alike. Each is brought to -16 LUFS by one gain for the
  whole file, or to less where its peaks would go over -1.4 dB. The microphone of the recording is silent
  for as long as the edit says that the voice is, also when a crash left less of it or its file is gone. The Mac's
  sound goes down by 20 dB and a song gives way as it does to the microphone, and all come back
  after it. An export of a video whose voice cannot be read stops and says so.
- "Clean voice" does not work on them yet. `Voice` in `voice.m` reads the microphone's track of a take, and would have
  to take a file as well and keep a clean copy beside each.
- They are not in the captions. For that `hear` has to listen to each file, `words.json` has to keep the words by the
  number of the file, and `reel.captions` has to take their times from `Edit.voices` and leave out what the
  microphone says under them. Cutting the video by those words means shortening the voice and not the video.

`scripts/test_over.sh` speaks over a video in the real app and finds each beep of the test microphone in the exported
file at the picture it was heard at.

## Click sound

`Pointer.sound` lets a mouse button be heard at every click that is in the video, to the sample. The sound is
computed, five of them in turn so that no two neighbours are the same, with its peak at -16 dB full scale. Nobody
has judged it by ear yet, and it is off unless somebody turns it on. Preview and export get it from `lay_clicks`.

## Background of the camera

Vision finds the person in every camera picture, on the GPU, for the neural engine can hang. What it
gives is 512 by 384 and off by some pixels, so a guided filter moves its edges onto those of the full
picture, and a mask that only trembles is held still. The masks are a film of their own beside the take.
Preview and export read it like the camera, so both show the same edge.

- Until the film is there the preview makes the masks it needs one by one. While one is missing the last
  picture stays, so the room is never seen by mistake. An export waits, and fails rather than show it.
- A pixel on the rim takes its colour from the person beside it, or the old wall would shine round the hair.
- The blur is that of a wide open lens, and only the room goes into it, so the person casts no glow.
- Masks are made while the take is open, about 1.4 times as fast as a camera of 30 pictures a second.

## Voice

With `Sound.clean` the microphone track is replaced by one made from it. Apple's sound isolation unit
takes out what is not a voice, a gain that turns slowly makes loud and quiet speech alike, and a limiter
that looks 5 ms ahead keeps the peaks under -1 dB. The gain listens to the speech within about three
seconds, so it does not pump, and a pause keeps the gain of the words around it, so silence stays silent.
An export of the microphone alone comes out at -16 LUFS.

## Secrets and faces

`lens.Host.search` reads the text on the screen, finds the faces in it, and `reel.hide_secrets` makes covers for
what nobody should see: mail addresses, phone and card numbers, keys, tokens and passwords, and faces. The editor
adds the ones that were asked for with `Edit.add_covers`, one step to undo. What was read stays in memory and is
never written down.

- The host goes through the film once and reads only the rows that changed, up to ten times a second. It
  uses Vision's fast reader. The accurate one needs the neural engine.
- The fast reader mixes up what looks alike and puts spaces into long words, so the rules ask for less
  than a key has. A long hexadecimal number is a commit or an id unless something calls it a key.
- It tears passwords apart, too, and takes an icon in their field for a letter. So beside or under "Password" a
  line counts as one when most of its pieces are no words. "At least 8 characters" does not.
- Between two looks nobody knows what was on the screen. So a cover begins with the first change before its
  text was read, ends with the look that no longer finds it, and holds the whole way of text that moved.
- Text goes where the lines around it go. That tells where a key was before it could be read, half
  behind the edge of a page.
- Lines that are on the screen only once say how far the page went. Rows of a list look alike, and after
  a flick each of them seems to have gone a few rows.
- A key that is misread later keeps its cover, also where its page has scrolled to, and one that was typed gets it from
  its first letter on. A line that a page leaves half cut off by its edge stays covered until something changes there.
- What was found has `Cover.found`. In the timeline all of it is one bar, "12 places and 3 faces hidden", with
  dashes where something is hidden. A click takes the one at that moment, shows each in the lane, and the panel goes
  from one to the next. Deleting one goes on to the next as well.
- Text that is there for less than a tenth of a second can be missed.

A face goes through the same rules as a line of text. It is a `Row` without letters.

- Vision sees a face only when it is a twentieth as wide as the picture it is given. So `lens/mac/crowd.m` cuts out
  of the screen whatever has the colours of a photo, and puts many cuttings onto one sheet. Each cutting is as
  bright as the others there, or dark faces are found less often than light ones.
- Vision overlooks a face now and then. So one that was found stays while its pixels do, and one that is found
  late has been there since half of the picture around it is what it is. `Row.from` is that millisecond.
- A head that turns away is no face to Vision. So the last place of a face stays covered until somebody is found
  there or its picture has gone. That is judged in three ways:
  - Most of it, with some room around the head, is another picture than when the face was found, and no photo is left
    there (`reel.BARE`). A page that is scrolled and a window that closes over text end like that. A turning head
    changes less than half, and leaves a photo.
  - Most of it changed (`reel.LEFT`) and that was over within 0.4 s: a cut, or a window that closes over a colourful
    desktop. A camera that is carried around changes all of the picture too, but for longer.
  - The same picture is somewhere else now (`reel.WENT`). Then the cover goes there. A window can be dragged while
    the person in it looks away.
  What is not sure stays hidden. So a cover stays too long when a page with hardly any text is scrolled slowly and a
  photo without anybody stops at the place of a face that was not found. And it ends too early when somebody who
  looks away jolts their camera for less than 0.4 s and is not found again.
- A face has a number, `Cover.face`, that all its covers share. Deleting one of them lets that person go wherever
  the page scrolls. Who comes in a cut to the place of somebody has a number of their own, so somebody who comes and
  goes in a call has several. `Edit.add_covers` gives numbers that no other face in the edit has: each search counts
  from 1 on, and the recording may be made of two.
- The cover of a profile picture hides all of the picture. In a larger one it hides the head with its hair.
- Nothing is followed from one recording into another that was added to it. The first picture after the cut mostly has a
  time some microseconds before it, because a film rounds down. It counts as after the cut.
- The host tells of one picture in a glance for each stretch of rows that changed, all with the same time. They are
  judged together, as one look.
- One pass finds both. Whoever asks for faces after secrets has the answer at once.
- `test_secrets.sh` draws its people, from a profile picture of 24 points to a video call. On a display
  with one pixel to a point a look misses half of those of 24 points, which the next looks make up for. It misses
  hardly any at 40 points or on a Retina screen, and most people that are drawn with a few flat shapes. Photos in
  black and white are not looked at. Nobody has tried this on a real face.
- Looking for faces as well takes about a tenth to a fifth longer.
- A minute of a Retina screen at 60 pictures a second takes 11 s when somebody types and 18 s when much
  scrolls (M4 Pro).

## Devices that fail

`lens.Host.state` says whether the open camera or microphone gives anything. What somebody picked and does
not work is told when it happens, never only at the end:

- The idle bar marks the control and says in one sentence what is wrong and what to do.
- A recording that would lack a picked device asks first, also when it is lost during the countdown.
- Whatever the capsule has to say, its right side stands still and it grows to the left, so Stop stays under the hand.
  Without room there it moves over once and stays. A drag of it says where the right side stands.
- While recording the capsule says so until the device is back. Bloodshot opens it again every two seconds, and
  it goes on in the same recording. One the recording started without is not said again.
- A microphone that has given perfect silence since it was opened is probably muted by its own switch. That
  is said and keeps nobody from recording.

When the Mac is locked a recording pauses, so the lock screen is in no video. It goes on when it is asked to.

## When macOS asks again

Now and then macOS wants to know whether Bloodshot may go on seeing the screen without its own picker. It asks when a
stream of pictures starts and lets the stream run meanwhile, so the question was in the first second of the recording.

So a stream that nobody sees starts with the countdown (`lens/mac/knock.m`). 0.1 s later the question stands there if
there is one, as a window of `UserNotificationCenter`. While it does, the countdown is put away, because it would lie
over the button to press, and a line above the bar says what it waits for. After the answer it counts from three again.
Without a question that is known 0.7 s after Record, and nobody notices. Return, which skips the countdown, waits for it.

- A question that was there before is not taken for this one, whoever it is from.
- When the stream does not start, the countdown goes on after 4 s, and the recording says what is wrong.
- A phone has no part in this. To macOS it is a camera.

The real question comes about once a month. `scripts/test_capture.sh` puts another alert of the same process in its
place, and `scripts/test_first.sh` holds up the first recording of the real app.

## An iPhone or iPad

macOS shows the screen of a device on the cable as a capture device, once a program sets
`kCMIOHardwarePropertyAllowScreenCaptureDevices`. The host sets it on its scan queue after the first
list is out. It takes up to 90 ms there and keeps a helper of Apple's running with 10 MB. Nothing is
captured by that, and the device shows nothing. Reading its screen needs the camera permission.

- Its first picture sets the size of the video. Once it is turned, its picture is fitted into that size, on black.
- There is no pointer and no key in such a take, and a mark is in the middle.
- A device that is locked, or does not trust this Mac yet, gives nothing or black. The recording waits for
  its first real picture as long as it takes.
- Pictures and sound may arrive half a second late. They are placed by the time they were made.
- In the bar it stands beside Display, Window and Area under its own name, with the next number as its key.
  That moves the buttons beside it, so while the pointer is near only the tip says that it is there.
- The phone that was recorded last is chosen again when it comes back. Until then the last choice of the
  Mac counts.
- It lies on no display. The countdown and the camera bubble are where the bar is.

The edit opens with the phone lying on a wide canvas in `Look.bezel`, a dark edge with a line of metal
around it, which the shader draws outside of the picture and inside of the padding and the shadow.

- The corners start as a share of the picture's shorter side: a seventh for a phone without a home button, a
  fiftieth for everything else. The edge follows them. The resolution does not say which model it was.
- The camera stands beside it, their lower edges level, if the canvas has room. A phone on its side leaves none.
- It takes the backdrop and the shadow of the last edit, and hands on only those. So does a preset, unless it
  was made from a phone.
- Nobody can tell when it was touched. So only a mark makes a zoom, on the middle, and no pause is cut.
- A zoom on a phone always stays at a point, because there is no pointer to follow. The editor leaves out what
  goes by one: its page is called Zoom, and Cut the pauses, Follow and Avoid the pointer are not there.
- The Backdrop page has a switch for the frame, and Corners goes up to 80 instead of 40.

## Movies from elsewhere

Bloodshot opens any `.mp4`, `.mov` and `.m4v` that macOS can play: from the bar's menu, the menu bar, "Open with" in the
Finder and the Dock icon. It becomes a recording of its own that is named after the file, and the file is only read.
The same choice behind the plus on the timeline puts a movie behind the open recording.

`lens.Host.adopt` writes the `screen.mov` in a folder of its own, on the disk of the recordings, which macOS empties
after a crash. `bloodshot/film.blood` writes the rest beside it and moves the folder to the recordings in one step, so the
list never shows half of one. One that is added to a recording is joined from there and never gets into the list.

- The pictures are copied when the editor can work with them: H.264 or HEVC in 8 bit, upright, in square pixels, not
  over 61 a second or 7680 wide, in one piece. No jump may have to decode more than 600 million pixels first, which
  takes up to half a second. That lets the usual key frame every 250 pictures through in 1080p, but not in 4K.
- Everything else is encoded again as the recorder writes it, upright, in the colours of a screen, with an even
  number of pixels each way. Pictures keep their times. Over 61 a second becomes 60.
- HDR goes through `CIToneMapHeadroom`, because what AVFoundation makes of it by itself turns white into a grey of
  187. With it white stays white and other colours are up to 14 levels of 255 off.
- All sound becomes one track in the place of the microphone's, because there the speech engine, Clean voice and
  music look for it. The Sound page calls it Sound.
- A call that was recorded has holes in its sound. macOS closes them up and plays what follows too early, so the
  pieces are laid out one by one. The packets beside a hole are left out, 70 ms in all: a reader that starts on the
  long one is a packet late, or reads nothing more.
- Nobody can tell what the hand did in it. As on a phone, what goes by the pointer is left out, a zoom holds a spot
  and no pause is cut. It has no frame, and it gets the look of the last edit as a recording of the Mac does.
- `Take.scale` says that its shorter side is 1000 points, so that corners and shadows look as on a recording.
- A file without a picture, a damaged or protected one and a full disk are one sentence each, and leave nothing behind.
- Ten minutes of H.264 in 1080p are open after 3 s, most of which goes to the sound. What has to be encoded takes a
  sixth of its length in 1080p60 and half of it at 3456x2232 (M4 Pro).

`scripts/movies.sh` makes such movies, `compose_test adopt` reads back what becomes of each, and
`scripts/test_bring.sh` opens, cuts, zooms, adds and exports with the real app.

## Several recordings in one

The plus behind the last clip brings in another recording: one made now, or one that is there. Out of the two comes
one, with one `screen.mov`, one `camera.mov`, one `events.bin` and one edit, so nothing else in Bloodshot knows of it.
`Take.parts` says what it was made of.

- The new one begins `reel.SEAM` after the end of the first, 1.25 s in which nothing was recorded. No clip shows
  them, and they keep a camera picture or a resting pointer of the one out of the other.
- The edit of the first stays as it is. The new one brings its clips, zooms, scenes, covers, callouts and
  corrections, and leaves its look and its crop behind.
- The crop of the first goes over both. The zooms that Bloodshot chose for the new one are chosen again when either of
  them is cropped, for what will show of it.
- `lens.Host.join` copies the pictures when both films have the same size and format. Otherwise it encodes the new
  one again, whole and in the middle of the shape of the first, on black. So a phone behind a Mac stands between two
  black sides, and a Mac behind a phone lies across its middle. The sound becomes one AAC track of each kind, silent
  where one had none.
- Everything is made in a folder of its own on the same disk, which macOS empties after a crash. `lens.Host.swap`
  exchanges it with the old folder in one step, and that one goes to the Trash. So at any moment there is the old
  recording or the new one, each whole, and nothing is lost. The name and the path stay.
- What was made from the first alone (`mask.mov`, `faces.bin`, `voice.m4a`) goes, and is made again when it is
  needed. The words of both are put together when both were written down in one language. Otherwise the old ones stay
  on show until all of it was written down again, and in `words.json` with how far they go, so that the next launch
  goes on when this one ends too early.
- The second recording is read again before the folders change places, because somebody may have hidden something in
  it while the films were made. When it was moved or is another one by then, both stay as they were. The join waits as
  long as an agent has the lock.
- What a recording says it has and its films have not, a camera or a sound, stops it too, and is named.
- What agents did before a join they cannot take back after it: an undo would write a part of the first alone into
  both. The joined recording begins without `agent.json`'s steps, and the agent hears why.
- A film, a camera or an edit that cannot be read stops it, because a part that is missing or no longer hidden would
  not be noticed. Once the folders have changed places nothing in Bloodshot deletes the old one but the Trash.
- The editor can be used meanwhile. It takes the new recording when no hand is on it and nothing plays, and undo
  takes the new part out again.
- "Record more" goes to the bar as it was for this recording, with a way back. What is recorded there goes to the
  Trash once it is in, and stays when something fails. One added from the list always stays. When the edit of this
  recording cannot be read any more by then, the new one opens on its own and says so.
- Two of ten minutes at 3456x2234 are one after 9 s. One of another size takes nearly as long as it plays: the
  hardware encoder does 70 to 120 pictures of that size a second (M4 Pro).

`scripts/test_join.sh` does it with the real app and reads every frame of the export.

## Speaker notes

A glass panel under the camera holds the words somebody wants to say. It is out while the bar is
idle, for writing. While recording it is a teleprompter that cannot take the keys. Neither is in the
video, like every window of Bloodshot.

- With a microphone the words move while somebody speaks and wait while they are silent. A voice is
  7 dB louder than the quietest moments of the last seconds, and a gap of 0.6 s is a breath. Without
  a microphone they go by at a steady pace.
- A line takes as long as its letters need. An empty line is a breath.
- Scrolling always wins. A small correction also teaches the pace: half of the way to how fast the
  words were really said since the last one. Four lines and more only look for another place.
- A click stops the words and another lets them go on.

## Words

`lens.Host.hear` writes down what was said. Apple's speech engine does it on the Mac itself, and no sound
leaves it. Only Swift reaches that engine, and it can hang for good, so it runs in a program of its own,
`Contents/Helpers/bloodshot-words`. The host kills it after 45 s without a sign of life, or at once when
somebody stops it, and it ends by itself when Bloodshot does. `words.json` is saved whole or not at all.

- `Edit.language` says which words the corrections are about. Words in another language take the corrections with
  them, and undo brings both back.
- The words never change. A word that is cut out is one the clips do not have, so undo, trimming and
  `reel.said` always agree. A corrected word is a `reel.Fix` in the edit.
- A cut never touches the words beside it. It takes half of the silence on each side along, up to 0.25 s,
  so a pause of the usual length is left. `keep_words` undoes `cut_words`.
- Captions follow the BBC's and Netflix's guides as far as nobody has to check them by hand: two lines of
  42 characters, breaks at sentence ends, commas, pauses and before "and" rather than after a small
  word, 1 to 7 s on screen where the speech allows it, and no gap under 1 s between two of them. The
  breaks are chosen over the whole video at once. A caption mends the sentence that a cut left: "Um, so we start" reads "So we start".
- `reel.fillers` finds only sounds that mean nothing in the language spoken. "um" is a word in German
  and in Portuguese. "like", "pues" or "alors" are often meant, so they stay.
- `reel.captions` is in source seconds for the host, `reel.srt` in output seconds for the file.

## Captions

The word being said is in the light and the ones around it are calm. Its time is the one in `words.json`, so a
corrected word keeps it, and a word that is cut has none. `reel.captions` gives each caption a `reel.Beat` for every
word: when it is said and where its text begins. `lens.Host.labels` gets them with the text.

- `Edit.lettering` says how they look, `Edit.captions` whether they show. An edit from before there was a choice
  has no `lettering` and keeps its plate with all words alike. A new one, and an old one without words, begins with
  `reel.LETTERING`, or with what the last edit had.
- Three looks. A plate, large words with an edge that come two to four at a time, and a quiet line with a shadow.
  `Auto` is the large one in a tall video and the plate in every other, and stays `Auto` for as long as the chosen
  look is the one it gives, so a video that becomes tall changes with it, by its shape or by a crop. The letters are
  a share of the video, so a crop does not make them larger.
- The light is yellow, because it is the one colour that is seen on the plate, over white and over a dark recording.
  Beside white light the other words are dimmed. With a colour they stay white, which is easier to read.
- `lens/mac/ink.m` sets a caption once, into two textures: the words as they look, and for each pixel how much of a
  letter it is and of which word. A frame only says how much light each word has, so the light costs no layout. It
  goes from word to word within two frames on each side, and the new word is the brighter one from the first frame
  that has its time.
- `lens.Host.caption` tells the editor where the caption at a moment is drawn, so what the hand takes is what is seen.

Where they stand is `Lettering.at`, from 0 at the top to 1 at the bottom, inside of `CaptionStyle.top` and `.bottom`.
In a tall video these leave out the parts that phones cover with their own buttons and text. A caption never lies over
the camera if there is another way. `room_for` takes the first of these that has room:

1. where it belongs, in the middle of the picture,
2. the same place, but narrower and still in the middle,
3. beside the camera, on the side with more room,
4. above or below the camera, whichever is nearer.

A camera that takes 60% of the width or more is read over, because there is no beside. Its own width counts, not the
way it goes while the caption shows. Pressed keys stay at the bottom, and make way for a caption that is there too.

## The editor

- Every change is one step of undo, and is in `edit.json` when the hand lets go. When the disk refuses,
  the editor says so once, tries again with the next change, and asks before it closes.
- Whole and Fill stand under the shapes, where the video is narrower than what shows. 4:5 and 9:16 begin with Fill, because
  a display is too small to read across a phone, and other shapes with Whole. So do a recording of a
  phone and a movie, which have no pointer that tells which part of them matters. Once somebody chose
  (`Look.fit_chosen`), every shape keeps it, and so do the next recording and a look.
- A zoom that holds a spot is aimed on all of the picture, also when that fills the video. The frame has the size and
  the shape of what the video will show.
- A drag bakes only the 35 s around the playhead (`reel.bake_near`), because all of a half hour costs
  two frames for each step of the hand. The rest follows when the hand lets go or rests for 0.25 s.
- A cover is drawn on the picture as it is seen, zoomed or not, and stored on the recording. The pencil
  opens a menu with Hide, Light up, Magnify, "Hide secrets", "Hide faces" and "Hide a word…". H, U, M and ⌘F do the
  first four. Doing anything else ends the wait for the drag: one tool is in hand at a time, and a test takes up every
  pair of them.
- With a zoom selected a drag of more than 4 points on the picture aims it there, also one that followed the pointer.
  Without that drag the press is a click, and plays. A camera or caption that was dragged has its page open after it,
  as after a click.
- "Hide secrets" and "Hide faces" also stand beside the hint that H shows, and in the inspector of a cover. They are
  two answers and not one with a switch: somebody who hides an address may want the people to be seen. What they find
  are covers like any other, added in one step. The answer says what was looked for and that something can be missed,
  also when nothing was found.
- Nothing is said on the picture below an open menu or the list of shortcuts, and what floats lets nothing through: the
  toolkit blurs only what does not float itself.
- "Hide a word…" in the same menu hides a name wherever it stands, such as that of a client. Its row turns into the
  field. `reel/named.blood` compares letters and digits only, and forgives one misread letter in a long word. The
  reader knows Latin letters. Whoever types a second word has the answer at once.
- Hide lasts the whole video, because what nobody should see is rarely there only once. Light up and
  Magnify last a moment, 3 s from the playhead. One click in the panel changes either to the other. When clips change
  places a Hide becomes one for each part of the video, and what is cut out stays covered for when it comes back. The
  recording that another one is added to keeps its Hide to itself.
- Their lane is always there, also while it is empty, so that the first word, arrow or cover moves nothing under the
  hand. A click in it opens the same menu for that moment. Only in a window lower than 700 points does the lane come
  with the first one and go with the last.
- Covers overlap in their lane. One that begins later or ends sooner lies higher, so that something of each can be
  taken. The selected one comes up, but not over what lies all inside it.
- The same menu begins with Text (W, for write) and Arrow (P, for point). They share the lane and all the ways of a
  cover, and last 3 s from the playhead on. A click with W opens a pen right where the words will stand, in the size
  and look they will have, `bloodshot/desk/pen.blood`. Return, Escape or a click elsewhere ends it, ⇧Return starts a
  line, and what is empty goes without a trace. All that was typed is one step of undo.
- What is written while the video is zoomed looks as large as what was written before, so it is smaller on the
  picture. Words stay on the picture while they are typed and dragged, also when it was clicked near a side.
- Words that are dragged snap to the middle of the picture and to the middles and sides of other words that
  are there at the time, and a line shows to what.
- Both have five colours and words a plate, and nothing else to choose. The next one starts with the last choice.
  Until there is one, words stand on a white plate and an arrow is red.
- A callout takes part in what happens to clips: it moves with its clip, is parted like a zoom when clips
  change places, and comes along when a recording is joined to another, at the same height of type.
- The page of the text is the transcript itself. A click on a word goes to its time, a selection and
  Delete cut it out of the video, and a cut word stays readable, so a click brings it back. What can be
  done with a selection stands right beside it. When no "ums" are found the page says that Macs often
  leave them out, because the speech engine does.
- A change that shows somewhere else than under the playhead can be looked at. "Cut the pauses" says how many
  went, marks each on the film while it says so, and "See it" beside "Undo" plays the next of them. A control
  of the camera goes to the nearest moment that shows the camera when a scene covers it.
- A caption is taken on the picture itself, up or down, and settles at the top, in the middle and at the bottom. Its
  corner makes the letters larger. The outline under the pointer says so, as it does for the camera. How captions look
  is on the page of the words, and only while they are on.
- A video opens where it was closed, `left.json`.
- A recording is called by its day until somebody names it. The folder takes the name when the editor
  closes, and not earlier, because the host reads the movies from it.
- R, or Crop under Shape, chooses what of the recording shows. The picture grows from where it lies in the
  video to everything that was recorded, and back. A drag on the frame changes it, one inside moves it, one
  outside draws a new one, and while everything shows so does one anywhere. The frame settles on the sides
  of windows and on the edges of the picture, ⌘ frees it, and a side that has settled is red. The arrows
  move it by 2 pixels, with ⇧ by 20.
- A double click puts the frame around the window under the pointer. Its four lines are the ones that end where they
  meet, so the title bar and the side bar inside of it do not win.
- Return, Done or going on to something else accepts the crop, Escape leaves it as it was. The document hears of it
  only then, so a visit is one step of undo however often the frame changed. Playing and looking around stay
  in the visit. A camera in its corner, or beside a phone, stays there.
- The last look is where the next recording starts, unless a saved look was chosen for that. "Zoom to clicks" is a
  part of it, `Motion.clicks`. Off takes away the zooms that Bloodshot chose and on chooses them anew. What somebody
  marked while recording and what they made by hand stays.
- The film has a handle at its start and its end, beside the picture strip, where the playhead never
  covers them. X removes what the clip under the playhead has before it, ⇧X what it has after.
- Clips play in the order in which they stand in `Edit.clips`, whatever that is in the recording. One is
  dragged over half of its neighbour to change places with it, and what lies on it goes along. A zoom, a scene or a
  cover ends where the video goes on with another part of the recording.
- A right click on the timeline goes there, selects and offers a menu. Every row is a shortcut, so
  the menu teaches them and offers nothing of its own. The song on the page for sound has one too, to
  put another in its place at the same level.
- A right click on the picture offers to copy or to save it: the moment at the playhead as the finished video shows
  it, a PNG as large as the recording.
- J, K and L play backwards, pause and play. J and L double the speed with each press, up to 8 times. Beyond the
  normal speed there is no sound, and any other key or a click stops. Scrolling the timeline does not.
- The export begins when Export is pressed, behind the save panel, whose answer only says where the file goes.
- Only what the person chose in the save panel replaces a file. "Copy video" and agents ask nobody, so `lens` takes a
  name that no file has once the video is whole, with a number behind it when another export was quicker, and says
  which one it is.
  Cancel leaves nothing. An older file of that name stays until the new one is whole.
- Nothing behind an overlay hears a key. A panel or menu that wants the shortcuts declares them itself.
- A click on a zoom or a camera scene goes to the pointer, but no earlier than its first second, in
  which it is still on its way in.
- "?" shows all shortcuts, and so does the button at the right end of the tools.

What a key or a click changes is there at once. Pages do not fade, because the empty panel between two of
them reads as a blink. Only what was moved glides: clips and blocks that close up, the pill under a tab, and
Export, which grows into its panel, shrinks into its ring and opens again with the file.

- At another speed the pictures shown are always the same ones, every second at 2x. A film can only be decoded
  forwards from a key frame, so on the way back they are asked for in stretches of 16, the latest first, and one run
  of the decoder makes a stretch. At -8x only the first half after each key frame is shown. In 4K an M4 Pro
  that also had other work showed 57 to 60 pictures a second from 1x to 8x and at -2x, 53 at -4x and 33 at -8x.
- A jump shows the key frame before that moment first, with the zoom and the pointer of the moment itself. The
  exact picture can lean on a second of pictures and follows when they are decoded.
- The shaders are read while the files of a recording are closed, so that the editor has its picture 0.33 s
  after Stop, also the first time. 0.2 s of that is closing the files.
- The size of a GIF is guessed from what moves in it, within half of the real one for the demo of
  `scripts/pictures.sh`. An MP4 says "Up to", because a still screen needs only a quarter of its rate.

## Agents

`Bloodshot.app/Contents/MacOS/Bloodshot mcp` is a server for the Model Context Protocol. Claude, Codex and others start it
themselves and talk to it over stdin and stdout, one JSON message a line. It opens no port and no window, has no
icon, asks for no permission and ends when the agent's program does. Nothing of it runs in the app.

- It is the editor without a window: the same `bloodshot.desk.Desk`, the same `reel` functions, the same picture and
  export from `lens`. So an agent can do nothing to a recording that a person could not, and sees what they see.
- Thirteen tools. Every time is a second of the recording, which no cut moves. Where a second of the finished video
  is meant, it says so. A place is a share of the picture that `frame` gave, with the second at which it was taken,
  because a model measures in the picture it sees. The server turns it into a share of the whole recorded picture,
  whatever zoom, crop and border lie between the two. What goes wrong is said so that the next call is right.
- The list of recordings gives their names, dates and lengths, and nothing of what is in them. A covered
  part is covered in every picture it gives, and `look` does not say where on the screen covers are. What the search
  finds under a cover, beside the crop or in a part that is cut out counts as not found, in the same words, or an
  agent could ask for one word after the other. What counts is the box of the letters alone, where and when they were
  read and not where they may have come from: `reel.find_secrets`. A gap between covers shows something when a square
  of an eighth of a line fits into it. Then nothing changes at all, so it has to search again once more of the screen
  shows. When some of it can be seen, the rest beside the crop is hidden along with it. A recording whose edit cannot
  be read is refused altogether, because what was hidden in it would show, until the person has opened it in the app.
- `server/discover` and the version from 2026-07-28 are answered as well as `initialize` and the four versions
  before it.
- It is told where the person speaks over the video, and cannot change that.
- It cannot record. That needs the screen permission of the program that runs it, and a person who knows.

The app and the server are two processes that write the same `edit.json`. Both take `recordings.lock` beside the
settings before they read, change and write, for a few milliseconds. The system lets go of it when one of them
dies.

- Nobody writes `edit.json` without the lock. An agent may be stopped in the middle of a change, go on minutes later
  and write what it has. The editor does not wait for that longer than 30 ms: it writes what the person did into
  `waiting-<number>.json`: the edit as the editor wrote it last, and as it is now. What they do next goes into another
  file with the next number. No agent ever writes over these files. They are a chain, so doing them again to an edit
  that has them already changes nothing, wherever Bloodshot stopped.
- `bloodshot.kept` is the one way to read an edit, for the app and for agents. It puts what waits together with
  `edit.json`, so what the person hid is hidden from the moment that the hand let go. Whoever has the lock next writes
  that down and drops the files (`bloodshot.fold`), the oldest first and by name, so one that comes meanwhile stays. Nobody
  writes `edit.json` while an older one waits there, or that would be done to it again. If the disk does not let go of
  one, or is full, the editor's next change waits behind it and an agent is refused.
- `Trail.was`, which Undo in the app comes back to, gets what waited too, and before `edit.json` does. So Undo of what
  an agent did never takes away what the person did meanwhile, nor what they do later when the agent's change did not
  last.
- The editor asks for the lock at each turn, and when it is closed before it gets it, the next one to have it does all
  this.
- An edit that cannot be read, or is not there, is never taken for a new one. An agent is refused, and the app says
  that what was hidden shows again and keeps the old file as `edit-unreadable.json`. When only the disk did not answer,
  a save of the open editor waits beside it and nothing is put aside.

- While the editor is open, the app looks after each turn whether `edit.json` is the file it wrote last, by time
  and inode, and takes in another one as one step with a line that says who did what and Undo beside it. As long as
  a hand or the keyboard is on the document, or a crop is being chosen, it waits.
- `words.json` is watched the same way, because words that are written down once more in the same language leave the
  edit as it is. A finished export of the old words is not offered any more.
- `bloodshot.keep` takes the Finder's picture away, before it writes the edit and after. `lens` takes it away as well when
  the edit became another one while it was made. So it never shows what was hidden since, and may be missing for a
  while. The agent's server has a new one made after each change, because nobody closes an editor for it.
- When both changed it, `reel.merge` puts both together: field by field against what they last agreed on. Where
  both changed the same, the person's stays, and both are told. No cover is ever lost that way, and words and
  arrows of both are there unless both changed the same one.
- What an agent did while the recording was closed is said when it opens, and Undo takes all of it back.
- `undo` of an agent takes back what an agent did last and leaves what the person did since. It says so when the
  person changed the same thing, and does nothing then.

`scripts/test_agents.sh` plays two sessions against the real program, one of them with the app open.

## Presets

A `reel.Preset` is the look, the pointer, the camera and the motion under a name. Applying one keeps
what fits this recording alone: everything on the timeline, the sound, the music, the captions, the key labels, and of the
camera whether it shows, where it stands, its mirroring and how the face is cropped.

## Look

Dark, quiet, almost no chrome. White ink at three strengths, one crimson accent, SF Pro. The bar and
its menus are real Liquid Glass (`NSGlassEffectView` through `Window.set_glass`). Controls answer on
press, not release. Nothing explains itself in a sentence where a symbol and a tooltip will do.

The icon is a bloodshot eye. Its iris is the record button and its pupil a lens. `tools/icon.py` draws the layers, and
`mac/Bloodshot.icon` says which of them are glass and how it looks in the dark. The menu bar has the same eye in one colour.

The editor is lit by the video. The chosen backdrop shines dimly into the window and through the
panels, which are panes of glass (`bloodshot.kit.pane`). What opens above them is frosted
(`bloodshot.kit.floating`). A bright backdrop shines less, so that the ink on a panel has the same
contrast over white as over the darkest one. A picture shines without its shapes.

## Test switches

The host reads these once in `lens_boot`. None of them does anything when unset.

Only a Bloodshot from `scripts/bundle.sh --test` obeys them. Any other one says so and ends, because a program that may not see
the screen could start it with a script and look through its eyes. The test build carries `BloodshotTestSwitches` in its
`Info.plist`, which the signature covers, and `install.sh` refuses to install it.

| Variable | Effect |
| --- | --- |
| `BLOODSHOT_FAKE=<words>` | `1` adds a camera `fake:camera` (a drawn person in a room, 1920x1080 at 30 a second; sixteen lights on the clock at the left count the pictures in binary, thirty to a second of the host clock, and a square crop leaves them out. twice a minute the person leans over for five seconds, once to each side. Vision finds the face in the drawing, but not the person, so the outline is taken from the drawing itself) and a microphone `fake:mic` (a 440 Hz beep for 100 ms at each whole second). Both keep to whole seconds of the host clock, come first in the lists, and need no permission: `allowed` answers granted for camera and microphone. More words, with spaces between them: `fail` cannot open them, `mute` gives perfect silence, `unplug=3-6` takes them away from second 3 to second 6, `busy=3-6` lets no sound reach the disk in that time, `alone` leaves the real devices out of the lists, `question=3-6` has macOS ask whether Bloodshot may go on for that time, `ask` wants every permission asked for first and grants it a second later, `refuse` refuses it. For the phone of `BLOODSHOT_PHONE`: `turn=3-6` lays it on its side for that time, `pull=3-6` takes it off the cable, and from `mum=0-2` comes nothing, from `dark=0-2` a black picture |
| `BLOODSHOT_POINTER=<file>` | Reads the pointer from a script in place of the real one. Lines `<seconds> <x> <y> <what>` with global points and `move`, `down`, `up`, `scroll`, `mark` or `key`. After `key` may come what is kept of it, such as `⇧⌘P` or `⏎`. Without that it is a letter. Seconds count from the first recorded frame and run on during a pause. Straight lines between points |
| `BLOODSHOT_SCREEN=<movie>` | Plays a movie over and over in place of the main display. The lists then hold that display and one window, `Launch plan`, 1200 by 800 points in its middle. No screen permission is needed, and it works on a locked Mac. `tools/stage` draws such a movie with a clock in its pixels, and `tools/stage/read.py` reads the clock back |
| `BLOODSHOT_CAMERA=<movie>` | Plays that movie over and over as `fake:camera`, from its start when the camera opens. `tools/demo` has one of a person who talks |
| `BLOODSHOT_PHONE=<movie>` | Adds an iPhone on the cable, `Test iPhone`, and leaves out real ones. It shows `<movie>-tall.mov`, or `<movie>-wide.mov` on its side, a fifth of a second late, and beeps with 880 Hz for 100 ms at each whole second. `stage phone` draws both |
| `BLOODSHOT_WORDS=<json>` | Read by `hear`. Takes the words from this file in place of the speech engine, in 1.2 s and through the same phases. With a file that is not there it fails as a stuck engine does |
| `BLOODSHOT_TRASH=<folder>` | What goes to the Trash goes there |
| `BLOODSHOT_DRIVE=<file>` | Read by the app. Plays the script below against its own windows |

A drive script has one command on each line, `<seconds> <command> <arguments>`. Lines starting with
`#` are ignored. A window is named after its variant, with its number if it has one: `Bar`,
`Picker1`, `Desk`. Points are from the window's top left. The events go into Bloodshot's own queue, so
they take the path a real click takes and never move the real pointer.

| Command | Does |
| --- | --- |
| `move <window> <x> <y>` | Moves the pointer over the window |
| `click <window> <x> <y> [<modifier bits>]` | Moves, presses and releases. An `x` below 0 counts from the right edge of a window of the bar |
| `drag <window> <x0> <y0> <x1> <y1> <seconds>` | Presses, moves at 60 Hz and releases |
| `scroll <window> <dx> <dy> [<modifier bits>]` | Scrolls at the last place moved to |
| `key <window> <key> [<modifier bits>]` | Presses a key: 27 Escape, 13 Return, 127 Backspace, 63232 Up, 63233 Down, or the character code of a letter. Not the Mac's own key codes |
| `type <window> <word>` | Types plain letters. A space is `key <window> 32` |
| `focus <window>` | Tells the window that the keys go to it, which a locked Mac never does |
| `shot <window> <file.png>` | Writes the window's own pixels, without the glass behind them. One a turn, so a row of them shows what a person saw |
| `open <folder.bloodshot>` | Opens a recording in the editor, or a movie as one |
| `size <window> <w> <h>` | Resizes the window |
| `target <file>` | What the save panel answers, without a file for Cancel. Presses Export first when no panel is open |
| `image <file>` | Takes that picture as the backdrop, as the open panel's answer does |
| `add <folder.bloodshot>` | Adds that recording or movie behind the open one, as the open panel's answer does |
| `music <file>` | Puts that song under the video, as the open panel's answer does |
| `toggle` | Does what the hotkey does: starts, or stops a recording |
| `quit` | Quits as Command Q does: a recording is saved first |

Set `HOME` to an empty folder as well, so a scripted run keeps its own recordings and settings.
With a script, Export, Copy, Share, Show in Finder and the panels that open a file do nothing outside of
Bloodshot, and the preview plays without a sound. `target`, `image`, `add` and `music` stand for the answer of
a panel. Only the clipboard of a text field is real.
