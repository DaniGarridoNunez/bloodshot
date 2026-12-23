# Contributing

Faults, ideas and changes are welcome. For anything large, open an issue first, so that nobody works for nothing.

## Set up

    scripts/blood.sh             # fetches Blood 0.0.19 into .toolchain
    export PATH="$PWD/.toolchain/blood:$PATH"
    blood check                  # always before blood test, which can hang on code that does not compile
    blood test
    scripts/bundle.sh --test     # the app that the test scripts use

[How it is built](docs/design.md) explains the packages, the file formats and the test switches.

## Before a pull request

- `blood check` and `blood test` pass, and so do the scripts in the README that belong to what you changed. They play
  a made up screen and camera, so nothing of yours is recorded, and most need `ffmpeg`.
  Run them one at a time. They click at fixed seconds and share the Mac's video encoder.
- A new rule comes with a test that fails without it.
- Rules about time, zoom and edits belong into `reel`, which touches no file and no framework. Only `lens` may call
  Apple's frameworks.
- Use made up names, keys and faces in tests and pictures, never real ones.

`scripts/release.sh` makes the download. It needs a paid Apple developer account, so you can leave it alone.

What you send in is under the [MIT licence](LICENSE), like the rest.
