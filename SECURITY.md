# Security

Bloodshot may see your screen, your camera and your microphone, so a fault in it matters.

## Report one

Please use **Report a vulnerability** under the Security tab of this repository, and not a public issue. Say what
somebody could do with it and how to see it happen. Only the newest version is looked after.

## What Bloodshot promises

- It sends nothing anywhere. There is no account, no telemetry and no check for updates.
- An agent that is connected over MCP cannot start a recording and never changes the recording itself.
- No other program can borrow Bloodshot's permission to see the screen. It is signed with the hardened runtime, and the
  switches for tests work only in a test build. `scripts/test_guard.sh` tries both.

## What to know

- A build from `scripts/bundle.sh --test` obeys scripts from any program. Do not keep one for daily use, and never
  hand one out.
- What an agent asks for, pictures and the transcript, goes to whoever runs its model.
- Text in a recording can be written to mislead an agent. Look at what it did before you share the video.
- "Hide secrets" and "Hide faces" can miss some. Watch the video before you publish it.
- Recordings lie in `~/Movies/Bloodshot` as ordinary files. They are not encrypted.
- Bloodshot is written in Blood, which is pre-alpha. Its own checks for memory safety have known gaps.
