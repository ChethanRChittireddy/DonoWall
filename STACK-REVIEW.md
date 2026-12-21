# DonoWall stack review

Recommendation for [DECISIONS.md](DECISIONS.md) · Mac first, Windows second. Revisit mobile and Linux after both desktop clients. Build for viewers and chatters first. Keep moderation actions out of v1.

## Keep the platform UIs native

| Area | Recommendation |
|---|---|
| Mac | SwiftUI for the app, windows, tabs, splits and settings. Embed the AppKit transcript with NSViewRepresentable. Use AppKit for specific window behavior as needed. Use a native text editor such as NSTextView so autocomplete respects marked text and input methods. |
| Transcript | Start with NSScrollView and a custom NSView document view. Use Core Text for wrapping and hit testing, Core Graphics for drawing and Core Animation for compositing. Measure before considering Metal. |
| Shared logic | Keep Rust for Twitch sessions, normalized events, emote providers and autocomplete ranking. Let each platform own fonts, layout, focus, accessibility and rendering. Share theme values and preferences where they have the same meaning. |
| Bridge | Use UniFFI for Swift. Pass batches of new events and updates by ID. Keep the retained history, decoded frames and drawing commands out of routine bridge calls. |
| Windows | C# and WinUI 3 are a good starting point. Test the third-party C# generator against the pinned UniFFI version before committing to a large API. Verify batching, Unicode, cancellation and shutdown. |

Separate native interfaces fit the product. Leave GPUI out. The main cost is implementing and testing the transcript twice. Share replay fixtures and expected behavior across platforms.

## First build on Mac

1. **Prove the reading experience in Swift.** Replay local messages with stable IDs. Include wrapped links, emoji, mixed writing directions, badges and animated emotes. Test copying across messages, VoiceOver navigation and keyboard scrolling early. A custom view must supply these behaviors. Use actual emote names in copied and accessible text.
2. **Prove scroll stability.** Follow the bottom only while the user is there. When they scroll up, preserve a visible message ID and its pixel offset through arrivals, eviction of earlier rows, resizing and late image loads. If the anchor itself expires, move to the nearest retained row and indicate the history limit. Offer a jump to live chat.
3. **Measure the entire path.** Feed the same replay through Rust and UniFFI before adding the rest of the UI. Compare against the Swift baseline to isolate copying, queueing and main-thread costs. Test typing and selecting while traffic spikes.
4. **Connect one real channel.** Sign in, read, send, reconnect, deduplicate, and reflect deletions and clears. Then add tabs, splits and the remaining appearance options. Repeat the load test with several splits visible.

### Performance checks

The reported 0.2 ms synthetic row result supports trying Core Text. It gives no on-screen frame-time measurement. At 120 Hz the whole frame has 8.33 ms. A full redraw of 42 similar rows at that cost would already take 8.4 ms before compositing. Reuse unchanged content.

- On the M1 Pro, record display refresh, viewport size, scale, build type and replay mix. Compare normal traffic with the planned 500 messages/s stress test. Specify whether that load is per split or total. Start with one visible channel at 500 messages/s.
- Record p95 and p99 frame intervals, missed refreshes, message arrival to display, input latency, queue depth, memory and CPU. Check that latency and memory stabilize once history fills. Smooth scrolling with a growing backlog fails.
- Keep Core Text layout objects confined to one work queue or operation. A worker can produce immutable images and hit-test geometry for visible rows plus a small margin. Measure bitmap memory and avoid rasterizing the entire history.
- Invalidate geometry on width, font, spacing, badge, timestamp or emote metric changes. Bound decoded image caches by bytes. Share animation timing and decoded frames across repeated emotes. Redraw only changed regions.
- Stop rendering and animation when occluded. Measure hidden idle and hidden busy channels separately. A live connection still has work to do. Coalesce UI updates and bound pending work so restoring a window does not replay every missed frame.

## Twitch and release

Use EventSub over WebSocket for signed-in reads and the Send Chat Message API for writes. Register the app before live integration. Request only the relevant chat scopes. The recorded anonymous read test is useful evidence for an optional guest path. Verify its transport, reconnect behavior, badges and emote coverage separately before promising it.

Preserve channel, user and message IDs, reply relationships and deletion events. Viewers need deleted messages and room clears reflected in their chat today. Moderator commands and extra permissions can wait.

Keep built-in emote sources behind a small provider interface. Defer runtime feature swapping, external plugin contracts and WebAssembly. File-based theme reload can ship independently.

For general users, plan a Developer ID signed and notarized Mac download. Keep a Homebrew tap as an optional install route. Test a clean install and an update on a separate Mac before publishing instructions.

## Technical references

- Apple documents [Core Text queue restrictions](https://developer.apple.com/documentation/coretext) and [accessibility for custom controls](https://developer.apple.com/documentation/appkit/accessibility-functions).
- [UniFFI language support](https://mozilla.github.io/uniffi-rs/next/) distinguishes Swift from third-party bindings. Microsoft documents [WinUI 3](https://learn.microsoft.com/en-us/windows/apps/winui) for native C# and C++ apps.
- Twitch covers [chat authentication](https://dev.twitch.tv/docs/chat/authenticating/) and [EventSub equivalents for IRC events](https://dev.twitch.tv/docs/chat/irc-migration/).
- Apple explains [macOS notarization](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution). Homebrew documents [tap trust](https://docs.brew.sh/Tap-Trust).

## What to borrow from Chatterino

Observations from the [source snapshot](https://github.com/Chatterino/chatterino2/tree/d0b309f7e3262c5a5e1159d2d32d47324e1e31dd), reviewed without running the Qt client.

- [Incoming chat](https://github.com/Chatterino/chatterino2/blob/d0b309f7e3262c5a5e1159d2d32d47324e1e31dd/src/providers/twitch/IrcMessageHandler.cpp#L308) uses IRC PRIVMSG. [Sending](https://github.com/Chatterino/chatterino2/blob/d0b309f7e3262c5a5e1159d2d32d47324e1e31dd/src/singletons/Settings.cpp#L1277-L1289) defaults to IRC with a Helix option. Keep Twitch transport details out of DonoWall's UI. Test guest reading separately from authenticated chat.
- [Third-party name resolution](https://github.com/Chatterino/chatterino2/blob/d0b309f7e3262c5a5e1159d2d32d47324e1e31dd/src/messages/MessageBuilder.cpp#L443-L502) checks channel emotes before globals, in FFZ, BTTV, 7TV order within each group. Use the same resolution rules for message rendering and autocomplete previews. Test duplicate names.
- [Zero-width emotes](https://github.com/Chatterino/chatterino2/blob/d0b309f7e3262c5a5e1159d2d32d47324e1e31dd/src/messages/MessageBuilder.cpp#L2825-L2866) can layer over a preceding emote. Represent a stack as one inline item with multiple images. Preserve each original token for copying.
- [Message painting](https://github.com/Chatterino/chatterino2/blob/d0b309f7e3262c5a5e1159d2d32d47324e1e31dd/src/messages/layouts/MessageLayout.cpp#L227-L260) reuses a static buffer and draws animated elements separately. Test that an emote frame change does not trigger layout of surrounding text.
- [ChannelView](https://github.com/Chatterino/chatterino2/blob/d0b309f7e3262c5a5e1159d2d32d47324e1e31dd/src/widgets/helper/ChannelView.cpp#L562-L670) tracks pause reasons and selection offsets. Test dragging a selection while messages arrive, then copying after older history expires.
