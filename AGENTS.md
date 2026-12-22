# Working on DonoWall

Read the relevant rows of the [0.1.1 retrospective](docs/retrospective-0.1.1.md) before changing UI or preparing a release. Use [DECISIONS.md](DECISIONS.md) for architecture and [CHAT-FEATURES.md](CHAT-FEATURES.md) for viewer behavior. Carry settled preferences forward without asking the user to restate them.

- Design for everyday Mac viewers in a narrow window first. Preserve transcript space, native scrolling, quiet controls and keyboard access. Check the actual rendered UI before reporting visual fixes.
- Test the first untouched frame and the return path. Reproduce the user's sequence, then vary the channel, account, pane or window size. Add regression coverage for repeat failures.
- Put view modes in View. Keep menus, shortcuts, command palette, settings and guide consistent. Verify actions target the focused pane and respect Settings and sheets.
- Distinguish a source push, local install and public release. For an authorized release follow the [tap release instructions](https://github.com/ChethanRChittireddy/homebrew-tap#readme). Verify the archive, checksum, tap and installed version. Report Gatekeeper separately from code signing.

After testing changes to DonoWall on macOS, leave only the latest local build running. Use `./run.sh` to test and replace previous instances from this checkout. Verify with `swift scripts/launch.swift --list`. Avoid opening additional copies with `open -n`. Never force-quit or close unrelated installations.

For viewer-facing Twitch work, check the corresponding Chatterino implementation proactively. Maintain the coverage and priorities in CHAT-FEATURES.md. Compare behavior, defaults and edge cases, then implement a native Mac interaction appropriate for narrow windows. Do not copy source or assume every Chatterino option belongs in DonoWall.
