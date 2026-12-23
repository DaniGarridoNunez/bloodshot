# What building Bloodshot says about Blood

Bloodshot was also a test of [Blood](https://blood-lang.org) 0.0.19, a pre-alpha language. This page keeps
what the test showed. Everything here came up while Bloodshot was built. Numbers are from one M4 Pro.

## Can it make a real Mac app?

Yes. Blood draws the windows, the glass, every control, the timeline and all text. It holds the
edit, the zooms, the pointer smoothing, the timing and the files. No Swift or web view is involved
in any of that.

Apple's frameworks for screen, camera, video files and speech have no Blood binding. That part is
Objective-C, Metal and one small Swift helper behind a C interface that Blood calls sixty times a
second.

## What worked well

- **It builds fast.** From nothing, `check` takes 2.3 s, a development build 12 s and a release build 17 s, for
  22,000 lines and with a third of the Mac busy with other work. After a change to one file a build takes 2 s.
- **It ships small.** The release program is 5.0 MB, with its user interface library and all of Bloodshot inside.
- **C fits in without a tool.** A flat record goes over as a struct pointer and `[T]` as a pointer
  and a length. `blood` compiles the Objective-C files itself. `scripts/abi.sh` writes the header.
- **Effects are part of a function's type.** `needs { std.sys.Fs }` says that a function touches
  files. `reel` needs nothing, and the compiler holds it to that. That is why most of the logic can
  be tested without a screen.
- **Tests are quick to write and to run.** Layers replace the capture host with one in memory.
  A second run only repeats what changed.
- **Property tests find what nobody thinks of.** `blood test --seeds 5000:200` runs them with fresh numbers. Shortly
  before 1.0, 3000 of those found four faults that 700 other tests had missed. One was a short cover that moved away
  from what it hid.
- **The user interface library is a good one.** Glass, springs, focus, text and accessibility are
  there, and a window can show a Metal texture without a copy.

## What got in the way

Compiler and language:

- A test the compiler refuses is not a failed test. The last line has to be read for `refused=` too.
- `blood test` on code that does not compile can hang for minutes. `blood check` first, always.
- Two builds or tests in one checkout end each other. A second checkout gets around it.
- A test cannot print. What it wants to say has to go into an `assert` that fails.
- `if x == Point { a: 1 }` is refused, and so is a `const` inside a function.
- `[a, b]` of two borrowed values counts as moving both.
- `let x = [a]` is an array of fixed size with no `push`. The error only shows up later.
- Character literals are ASCII only. `'⏎'` fails with `construct: malformed`.
- A comprehension given to a `[T]` parameter reports a type error that points the wrong way.
- `priv const` names have to be unique in the whole package, test files included.
- An extern service cannot be replaced in a test. It took a second service in front of it.
- Closures cannot be kept in a variable, so a helper inside a test becomes a function of the file.
- A function that takes `mut v` cannot also be given something that `v` answers. That goes into a `let` first.
- The C files of a package share one namespace, so two `static`-less helpers collide at link time.

User interface library:

- A window that was given a texture through the raw C call is never drawn. `present` has to know.
- `Window.screenshot` is refused between a texture swap and the next frame.
- A picture that is uploaded before its window exists is lost.
- Colours are blended in linear light, so a white of 10 % is far brighter than in other Mac apps.
- A Mac window never hears the right button or a pinch. The toolkit knows the button, its Mac half does not send
  it. Bloodshot takes both from its own event monitor and hands them in.
- What lies over everything else (`overlay`) hears all keys. Nothing under it does.
- Only the first `on_input` of a node is called.
- `on_input` goes to the node that was just closed, while `on_click` and `on_drag` go to the last one
  that was declared.
- `Window.set_logical_size` does not call `on_change`.
- Negative insets become 0. Long text wraps, and nothing cuts it with an ellipsis.

None of these stopped the work. Each has a way around it, and the source is readable enough to find it.
