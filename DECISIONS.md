# DonoWall decisions

The Mac client supports guest reading and signed-in Twitch chat. Replay is reserved for testing.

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

### Reading and interaction

Start with the familiar inline sender, colon and message. Use the Mac system font with semibold names and regular body text. Keep wrapped lines closer together than separate messages. Leave columns and stacked layouts as design experiments.

Use native AppKit scrolling with system elasticity. Follow new messages only at the bottom. Keep the transcript opaque for contrast. Use the native toolbar and reserve Liquid Glass for controls such as Jump to latest on macOS 26 and later.

## Version 1

Twitch only.

- Tabs and splits
- Reading and sending chat, with badges
- Twitch, 7TV, BTTV and FFZ emotes, including animated ones
- Emote autocomplete. Typing `:` plus a letter shows matches with previews, recently used first. Tab or Enter inserts one.
- Settings for font, text size, emote size, spacing, timestamps and theme
- Themes: native light and dark, the four Catppuccin flavors, Tokyo Night, Gruvbox and Rosé Pine
- Minimal mode, a frameless window with only chat. Restore controls with ⇧⌘M or the transcript context menu. Option-drag moves the window.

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

Rust generates deterministic messages. UniFFI sends batches to Swift. The Mac view keeps up to 4,096 rows, caches Core Text lines and draws visible rows. Use the provider's 1× dimensions for 7TV and FFZ when available, scaled at 100% by default. Reserve the full inline width before image loading. Each line grows only for its tallest emote. Overlay groups share one advance using the largest layer bounds. Cap dimensions at 144 by 64 points, preserving aspect ratio. ImageIO decodes off the main thread, with up to four simultaneous loads and a 48 MiB decoded cache shared across tabs. Animate only changed visible slots using GIF timing. Respect Reduce Motion. Render up to three badges before each sender, matching keys and versions to CDN artwork with a symbol fallback. The display link stops on pause or window occlusion. The replay caps catch-up at 250 ms per tick.

This baseline lays out text on the main thread, including reflow on resize. Profile that cost before moving layout and rasterization to a worker. Keep Core Text layout objects confined to their owning queue. The status counter measures callbacks, not presented frames. No performance target is certified yet.

## Code structure

Rust owns Twitch sessions, normalized events, emote resolution and autocomplete ranking. Each platform owns its UI, layout and rendering. Keep provider interfaces small. Defer external plugins, WebAssembly and runtime feature swapping. Theme and settings files may reload independently.

## Twitch onboarding

1. Give viewers immediate access to **Open channel** from the plus button, ⌘T or the ⌘K command palette. Accept a name or channel URL. Focus existing tabs on repeat opens. Exclude replay from the viewer workspace.
2. First launch and closing the last tab show the channel chooser. Replay is test-only. Resume the workspace on later launches. Guest mode uses one anonymous IRC WebSocket per tab in Swift for now. Rust parses [IRC tags and events](https://dev.twitch.tv/docs/chat/irc/). Guest access is best effort. Show connection state, empty chat, failure and retry in place. Keep existing messages during reconnect. Suspend sockets and display callbacks during sleep. Rejoin on wake. Ping idle or active sockets every 45 seconds with a 15-second deadline. The guest path has no sending or account permissions.
3. Use [Twitch authorization code with PKCE](https://dev.twitch.tv/docs/authentication/getting-tokens-oauth/) for the public desktop client. Accept a matching state once via loopback or manual return URL, with device authorization as a fallback. Keep the verifier in memory. Guest reading remains available. Request `user:write:chat` for Helix sends, `user:read:emotes` for the selected sender’s available emotes and `user:read:follows` for the launcher. Keep send-only sessions usable until the owner grants the extra access. Store the session in Keychain, check it on launch and periodically, and remove it on local sign-out. Temporarily disable sending during validation outages and retry validation with backoff. Never retry a send automatically. The Mac bundle includes the DonoWall public client ID. Keep client secrets out of the app.
4. Later, evaluate EventSub for authenticated reading. Defer moderator scopes until moderator features ship.

## Compact windows

Apply Twitch deletions, timeouts, bans and room clears silently to retained messages and queued messages in arrival order. Keep the recent-messages view in sync. Treat a missing target ID with a login as a user event.

Use a single 38-point row for window controls and channel actions. Hide the app title and omit the footer in guest chats. Each pane has a single channel selector with the name and chevron together. The avatar opens details. Keep viewer count below the name, with secondary actions under More. Manage provider accounts in Settings → Connections. Choose a sender per channel in More or beside the floating composer. Measure the composer overlay to keep the latest row fully readable. Fade the transcript only at covered vertical edges and leave the sides clear. Minimal mode hides the entire row and traffic lights. The signed-in composer is hidden by default and can be enabled in Settings → Chat. Keep Minimal mode names softly tinted and badges smaller. Clicking a sender or mention opens recent local messages for that channel. Support previous and next shortcuts and trackpad swipes. Represent a split as a persistent pair with overlapping channel images and stack below 620 points. Keep tabs in the header and reserve the active name when collapsing to overflow. Restore tabs and recent names across launches. Store no message archive by default. Each transcript has a circular jump button in its lower trailing corner. Standard and Minimal mode use solid chat backgrounds. Overlay mode floats the existing workspace on one glass surface. Keep text and emotes at full opacity, honor Reduce Transparency by default and restore the previous mode on exit. Store a separate palette for each appearance so Auto can follow macOS.

## Release

Publish Apple silicon previews through GitHub Releases and the [Homebrew tap](https://github.com/ChethanRChittireddy/homebrew-tap). Use a consistent Apple Development identity for preview builds. General distribution still needs Developer ID signing and notarization.

## Build order

1. Mac transcript with deterministic replay and performance instrumentation
2. Real emote decoding, selection, accessibility and recorded stress tests
3. Live Twitch integration for one channel
4. Tabs, splits, settings, themes and minimal mode
5. Mac release, then Windows

## Still open

- When to get the Apple Developer license
- The oldest macOS version we support

## Reading before joining

Offer an opt-in under Chat settings for the [recent-messages service](https://recent-messages.robotty.de/api). Fetch up to 50 earlier messages on first join, independently of live delivery. Send the public channel name without account credentials. Skip unavailable history silently. Filter out moderated messages, duplicate IDs and timestamps after joining. Cancel pending history on live moderation to avoid restoring removed content. Keep a single Joined chat divider in the transcript and preserve the scroll anchor. On reconnect, request up to 50 messages since the last live event if opted in. Reserve ordered IDs before live delivery resumes, then merge by remote ID.

## Reply context and local preferences

Resolve reply IDs against retained rows. Do not render a quoted body from IRC tags when the original is missing. The chain preview and sender history share a native popover and jump behavior. Keep mention notifications local and bounded. Hide rules remove matching rows from retained memory. No account credentials are needed for guest mentions.

## Feature review

Use [the everyday chat checklist](CHAT-FEATURES.md) when planning viewer features. Check Chatterino for use cases and edge cases, keep default controls sparse and verify at narrow widths. Keep chat on top is optional. Message search uses an in-memory snapshot, debounced input and up to 100 matches, with a jump to the original row.
