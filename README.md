# DonoWall

A native Twitch chat client in development. The first macOS prototype runs entirely offline using a deterministic Rust replay, UniFFI, SwiftUI and an AppKit transcript.

## Run on Mac

Use macOS 14 or newer with Apple Command Line Tools or Xcode and a recent Rust toolchain including Cargo. The first build downloads the locked Rust dependencies.

```sh
./build.sh
open .build/DonoWall.app
```

Choose 2, 20, 100 or 500 messages per second. Scroll up to stop following incoming messages. Use **Jump to latest** to follow again. **⌘P** pauses or resumes the simulation. Older rows expire when the history limit is reached.

The footer shows display-link callbacks per second. It does not measure presented frames. Hearts are synthetic animation fixtures. Twitch networking, real emotes, selection and message composition are still to come.

## Verify

```sh
cargo test --locked --manifest-path core/Cargo.toml --lib
./build.sh
.build/DonoWall.app/Contents/MacOS/DonoWall --smoke-test
```

Keep the test window visible. The test runs a short 500 msg/s replay, captures the transcript to `.build/transcript.png`, and checks scroll anchoring and history eviction.

See [decisions](DECISIONS.md) and [stack review](STACK-REVIEW.md) for design goals and Chatterino source references.
