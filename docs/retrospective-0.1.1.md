# DonoWall retrospective · 0.1.1

The most useful bug reports described a transition. A click made the avatar appear. Typing fixed the caret. Reopening a window moved its controls. A screenshot taken after interacting with the app could hide all three. We should catch these before asking someone to try a build.

## What worked

- Start with the viewer’s task in a narrow window. Chatterino is a strong reference for behavior and edge cases. Rex and Messages helped us make the controls quieter. Keep familiar inline chat typography and let messages carry the visual weight.
- Reuse the existing transcript, panes and drafts across modes. One glass background can change opacity without fading text or adding work to each row. Keep high-frequency updates out of the SwiftUI window hierarchy.
- Turn a specific report into a general test. Viewer count and uptime now have boundary cases. The menu tests inspect real commands and invoke Overlay Mode. Apply the same approach when another issue recurs.

## Where we spent extra rounds

Use the rows relevant to the change. Check the first visible state before clicking, then repeat after the transition.

| What we missed | What to verify next time |
| --- | --- |
| Traffic lights drifted and a Settings title overlapped content. | Inspect the main window and Settings at launch, after switching sections, resizing and reopening. Compare the centers of the controls. Check narrow tabs, overflow and splits on both sides of 620 pt. |
| Channel and account photos appeared only after opening a menu. | Join an uncached channel, then restart with a saved sender. Wait without clicking. Test a delayed response, a changed photo and switching channels before the first request completes. |
| The empty caret jumped and tagging from history lost focus. | Click an empty composer before typing. Insert a mention from history, type immediately, insert an animated emote, wrap past four lines, then clear. Verify the caret, draft, focus and last visible message in both panes. |
| The text cursor won over clickable targets. | Move from selectable text across names, badges, emotes, avatars, restriction icons and back. Check while scrolling and after a popover closes. Match cursor, hit area and actual action. |
| A feature existed in the palette but View was empty. A shortcut collided with macOS. | Try the feature through the native menu, shortcut and palette. Check labels, enabled states and checkmarks with no chat, a focused split, Settings and a sheet. Check system conflicts on the target Mac. |
| A correct build was mistaken for a published update. | Report source, running build, installed copy, GitHub release and Homebrew version separately when relevant. Verify each claimed result directly. |

## How to close a change

1. Reproduce the reported sequence. Check a neighboring case with different data. For UI work, inspect the rendered result at a realistic size and keep private account details out of shared screenshots.
2. Add a regression check where feasible. Exercise normal, Minimal and Overlay transitions when relevant, including returning to the prior scroll position and draft. Check Light, Dark and Reduce Transparency for material changes.
3. Say what was tested and what remains unverified. Replay cannot establish live Twitch delivery. A translucent fallback cannot establish how Liquid Glass looks. A valid development signature cannot establish Gatekeeper acceptance.

## Handoff at 0.1.1

[Release 0.1.1](https://github.com/ChethanRChittireddy/DonoWall/releases/tag/v0.1.1) and the [Homebrew tap](https://github.com/ChethanRChittireddy/homebrew-tap) were published and the local Homebrew upgrade was verified. Gatekeeper rejected the development-signed app. Developer ID signing and notarization remain open. Keep live Twitch verification in the [viewer checklist](../CHAT-FEATURES.md).
