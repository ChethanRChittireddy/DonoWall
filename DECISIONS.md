# DonoWall decisions

Last updated 2026-12-21. The first Mac renderer prototype runs on a local Rust replay.

DonoWall is a native Twitch chat client for everyday viewers and chatters. Moderator tools may follow later.

## What we are building

A native Twitch chat client in the spirit of Chatterino, built the way TablePlus builds its apps, with a separate native client for each OS. Version 1 is the shared core plus a Mac client.

Platform order:

1. Mac
2. Windows
3. Reassess mobile and Linux after both desktop clients.

## Stack

| Part | Choice |
|---|---|
| Core | Rust. Twitch connection, messages, emote lookup, autocomplete, settings, themes. |
| Bridge | UniFFI for the Swift bindings. `uniffi-bindgen-cs`, a separate project, for C# later. |
| Interface | SwiftUI for the app lifecycle, windows, tabs, splits, settings and autocomplete |
| Chat list | AppKit NSScrollView and NSView embedded through NSViewRepresentable. Core Text handles layout, Core Graphics draws and Core Animation composites. |
| Mac integration | AppKit for specialized window behavior and NSTextView for composition |
| Windows | C# with the latest WinUI 3 |
| Linux | GTK4 |

We can build and run the Mac app from the terminal. SwiftUI needs Xcode's toolchain installed, but nobody has to open Xcode.

### Why not GPUI

GPUI would give us one UI codebase for all three desktop systems. It also draws its own controls, so we would rebuild menus, text selection, input methods and accessibility ourselves. We want the real ones. The cost is writing each UI feature once per OS.

### Why the transcript uses AppKit

SwiftUI owns the application. The transcript needs pixel-level scroll anchoring, selection across messages and independent redraws of animated emotes inside wrapped text. AppKit gives us direct control over these operations. This is a control and measurement decision. We have no comparative SwiftUI benchmark. Custom drawing also makes us responsible for selection, copying, keyboard navigation and accessibility.

## Version 1

Twitch only.

- Tabs and splits
- Reading and sending chat, with badges
- Twitch, 7TV, BTTV and FFZ emotes, including animated ones
- Emote autocomplete. Typing `:` plus a letter shows matches with previews, recently used first. Tab or Enter inserts one.
- Settings for font, text size, emote size, spacing, timestamps and theme
- Themes: native light and dark, the four Catppuccin flavors, Tokyo Night, Gruvbox and Rosé Pine
- Minimal mode, a frameless window with only chat. Controls appear on hover. Always-on-top is optional.

Not in version 1: mod tools, outside plugins, and any service other than Twitch.

## Scrolling performance

This is the feature that matters most. We build the chat list first and add nothing else until it passes these targets on an M1 Pro:

- 120 fps scrolling with no visible hitches at 500 messages per second, with emotes from all four sources animating
- No jump when you scroll up while new messages arrive
- Near-zero CPU use when the window is hidden

Rules for getting there:

1. Parse, match emotes and lay out text off the main thread. Update the UI at most once per frame.
2. Draw only visible rows and cap the history kept per channel.
3. Cache each row's layout until the width or font changes.
4. Decode each emote once. All emotes share one animation clock, and only visible ones animate.
5. Draw nothing when the window is hidden or idle.
6. Test with recorded chat replayed far faster than real life.

The earlier synthetic Core Text row measurement of roughly 0.2 ms is a starting point. Measure presented frame intervals, input latency, memory and backlog with real emotes before deciding on Metal.

### Current prototype

Rust generates deterministic messages. UniFFI sends batches to Swift. The Mac view keeps up to 4,096 rows, caches Core Text lines and draws visible rows with pulsing vector hearts as emote placeholders. The display link stops on pause or window occlusion. The replay caps catch-up at 250 ms per tick.

This baseline lays out text on the main thread, including reflow on resize. Profile that cost before moving layout and rasterization to a worker. Keep Core Text layout objects confined to their owning queue. The status counter measures callbacks, not presented frames. No performance target is certified yet.

## Code structure

Rust owns Twitch sessions, normalized events, emote resolution and autocomplete ranking. Each platform owns its UI, layout and rendering. Keep provider interfaces small. Defer external plugins, WebAssembly and runtime feature swapping. Theme and settings files may reload independently.

## Twitch

- Start with authenticated EventSub reads and Helix sends. Register the Twitch app before live integration.
- Anonymous reading worked in an earlier experiment. Verify guest IRC behavior separately before promising it.
- Preserve stable channel, message and user IDs, replies, deletions and chat clears. Moderator actions and permissions can wait.

## Release

Use local ad hoc signing for the prototype. Plan a Developer ID signed and notarized Mac download for general users. A Homebrew tap can be an additional installation path.

## Build order

1. Mac transcript with deterministic replay and performance instrumentation
2. Real emote decoding, selection, accessibility and recorded stress tests
3. Live Twitch integration for one channel
4. Tabs, splits, settings, themes and minimal mode
5. Mac release, then Windows

## Still open

- Who registers the Twitch app, and when
- When to get the Apple Developer license
- The oldest macOS version we support
