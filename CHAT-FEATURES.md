# Everyday chat checklist

The reference for this review is [Chatterino d0b309f](https://github.com/Chatterino/chatterino2/tree/d0b309f7e3262c5a5e1159d2d32d47324e1e31dd). Priorities reflect DonoWall’s focus on viewers with narrow windows.

## Mac viewer checklist

[Chatterino overlay](https://github.com/Chatterino/chatterino2/blob/master/src/widgets/OverlayWindow.cpp) supports background opacity. DonoWall floats the same panes with ⌥⌘O, preserving drafts, accounts and splits. Minimal mode can keep the signed-in composer visible. Themes remember separate light and dark palettes.

Appearance offers searchable installed Mac font families for chat, with System as the default, and optional alternating message backgrounds. Keep wrapped lines together, preserve shading when prepending history or evicting rows, and give mention and search highlights priority.

View includes shortcuts to enlarge, reduce and reset chat text. Next for reading comfort, add a small sample transcript to Appearance and a reset for typography alone. Follow the Mac clock preference for timestamps and offer seconds for busy rooms. [Chatterino’s settings](https://github.com/Chatterino/chatterino2/blob/d0b309f7e3262c5a5e1159d2d32d47324e1e31dd/src/singletons/Settings.hpp) include a configurable timestamp format.

| Priority | Viewer need | Behavior to preserve |
| --- | --- | --- |
| 1 | Understand replies | Render one quiet parent line with a jump to the original when retained. Remove previews when the parent is moderated. Allow starting and cancelling a reply once sending is verified. |
| 2 | Read a moving chat | Optional pause on hover, freeze during selection, resume only when the user was following. Respect existing scroll position. |
| 3 | Notice a mention elsewhere | One understated indicator in the switcher, per-channel mute, jump to the first unread mention. Avoid publishing per-message SwiftUI changes. |
| 4 | Recover after a dropped connection | Fill a bounded time gap with consent. Deduplicate by ID and preserve the scroll anchor. Skip uncertain moderation history. |
| 5 | Choose what to see | Optional timestamps, font size, spacing, local ignores and keyword highlights. Test on narrow panes with CJK, Arabic and wide emotes. |
| 6 | Write comfortably | Verify Twitch authorization, sending, and account switching. Add recent input recall, emote favorites and slow-mode feedback. Keep drafts and input history isolated per account and channel. |

## Live metadata

Like [Chatterino’s split header](https://github.com/Chatterino/chatterino2/blob/d0b309f7e3262c5a5e1159d2d32d47324e1e31dd/src/widgets/splits/SplitHeader.cpp#L227-L229), show stream duration. Refresh elapsed time locally each minute. As the header narrows, drop minutes from hour-long streams, then hide duration before the viewer count. Use Live if the localized count cannot fit. Hover for exact viewers and local start time or open channel details.

## Tabs

[Chatterino tab highlights](https://github.com/Chatterino/chatterino2/blob/d0b309f7e3262c5a5e1159d2d32d47324e1e31dd/src/widgets/helper/NotebookTab.cpp) distinguish chats needing attention. DonoWall groups split panes into one tab and surfaces unread mentions from either chat. An inactive tab uses cached metadata for hover details. Show overlapping avatars on the collapsed pair and one identity per visible pane. Share the add and More controls. Show × at the trailing edge on hover only. ⌘W closes the focused channel. ⌘T opens the channel picker. First joins request a small Twitch thumbnail, fall back to the original, and reuse pending downloads from channel selection. Recent channel pictures persist at up to 64 pixels on disk and update when the Twitch logo URL changes. Show the sender’s Twitch avatar next to the draft and float the Guest switcher at the bottom right of its own pane, below Jump to Latest. Hide the switcher in Minimal mode. Show an empty channel chooser after the last chat closes. Reserve Replay for automated tests.

## Conversation previews

[Chatterino threads](https://github.com/Chatterino/chatterino2/blob/d0b309f7e3262c5a5e1159d2d32d47324e1e31dd/src/widgets/dialogs/ReplyThreadPopup.cpp#L230-L269) and [user history](https://github.com/Chatterino/chatterino2/blob/d0b309f7e3262c5a5e1159d2d32d47324e1e31dd/src/widgets/dialogs/UserInfoPopup.cpp#L890-L937) retain channel messages. DonoWall uses the same message records and Core Text body layout in both previews. The @ action closes user history before handing keyboard focus back to the originating composer. Typing continues after the mention and space. A thread keeps its root ID independently of its direct parent ID so a deletion does not orphan the whole branch. Never reconstruct deleted text from the reply tags.

## Already covered or partial

- [Channel and recent history](https://github.com/Chatterino/chatterino2/blob/d0b309f7e3262c5a5e1159d2d32d47324e1e31dd/src/providers/twitch/TwitchChannel.cpp#L1436-L1538) — optional initial history, automatic socket retries, bounded reconnect backfill with consent.
- [Reading and highlight preferences](https://github.com/Chatterino/chatterino2/blob/d0b309f7e3262c5a5e1159d2d32d47324e1e31dd/src/singletons/Settings.hpp) — always on top, Minimal mode, badges, emote sizing, sender history, clickable mentions, local search and highlight for the selected account. In-app mentions include per-channel mute. System notifications are opt-in for unread mentions, replies and selected live channels.
- [Input](https://github.com/Chatterino/chatterino2/blob/d0b309f7e3262c5a5e1159d2d32d47324e1e31dd/src/widgets/splits/SplitInput.cpp) — Reply composition, emote favorites and input recall. Real Twitch sending needs end-to-end verification.
- [Moderation](https://github.com/Chatterino/chatterino2/blob/d0b309f7e3262c5a5e1159d2d32d47324e1e31dd/src/providers/twitch/IrcMessageHandler.cpp#L495-L610) — silent removals. Defer moderator tools, logs and elevated permissions.

## Performance checks

Run `./scripts/test-app.sh --soak` after building. For a longer run use `SOAK_SECONDS=120 ./scripts/test-app.sh --soak`. If macOS occludes the test after warmup, the harness runs the message pipeline on a timer and omits display statistics. Production views still stop updating when hidden. The display callback distribution includes scheduling delays and is not a measurement of input latency or rendered frame rate. The standard layout baseline handled 30,012 replay messages in 60.03 seconds. Callback time was 8.34 ms at p50, 17.95 ms at p95 and 30.60 ms at p99. Keep profiling slow frames before claiming sustained 120 Hz.

## Sign-in and recovery

[Chatterino login](https://github.com/Chatterino/chatterino2/blob/d0b309f7e3262c5a5e1159d2d32d47324e1e31dd/src/widgets/dialogs/LoginDialog.cpp#L82-L108) offers browser login and manual login paste. DonoWall uses browser approval with PKCE for a configured public client and supports device authorization as a fallback. A pasted localhost return URL must match the current login. A channel stays readable during approval. When a single account is connected, unassigned chats adopt it. Explicit Guest and sender choices persist. With several accounts a new chat requires a sender choice. A manual identity choice cancels pending assignment. Guest sockets reconnect on wake. The smoke suite covers split identity changes, session validation failures, slow-mode rejection, unconfirmed delivery and native preview keyboard navigation.

## Before authenticated sending

- Keep the guest reader available throughout connection, cancellation and session expiration. The Mac app now bundles the registered public client ID so viewers can sign in directly.
- Exercise account changes with pending drafts and reply targets in two chats. Use a registered test account to confirm Keychain restore, refresh after a real outage and sign-out. Simulated checks cover rotated tokens and duplicate submissions.
- Verify VoiceOver labels, keyboard focus and pointer transitions across scrolling messages, preview rows and native controls in a narrow window. Keep a real send test for a controlled channel with explicit permission.

## Before a Mac release

Exercise reconnects and sleep/wake, VoiceOver, multi-hour CPU and memory use across inactive tabs, and bursts of animated emotes. Measure input latency and frame times separately from display callback frequency. Test signed delivery on a clean Mac before opening the Windows workstream.

## Composer

[Chatterino’s input popup](https://github.com/Chatterino/chatterino2/blob/d0b309f7e3262c5a5e1159d2d32d47324e1e31dd/src/widgets/splits/InputCompletionPopup.cpp) separates chatter and emote completion. DonoWall keeps five prefix matches above the field, with recent sender identities for @ and animated emote previews for colon searches. Arrow keys navigate before history recall. Tab or Return accepts a suggestion and Escape dismisses it before cancelling a reply. Chatterino inserts completion text in SplitInput. DonoWall uses native single-character attachments for accepted emotes and mentions, with plain codes for copying and sending. Keep the code visible inside a chip if artwork fails.


Like [Chatterino’s tooltip refresh](https://github.com/Chatterino/chatterino2/blob/d0b309f7e3262c5a5e1159d2d32d47324e1e31dd/src/widgets/TooltipWidget.cpp#L80-L96), limit playback to animated content. Draft attachments, autocomplete, enlarged previews and reply or history rows sample the transcript cache at up to 30 fps. Retain the poster when motion is disabled. Frame changes should redraw the existing attachment without touching text, selection or undo.

## Viewer milestones

- The [Chatterino emote browser](https://github.com/Chatterino/chatterino2/blob/d0b309f7e3262c5a5e1159d2d32d47324e1e31dd/src/widgets/dialogs/EmotePopup.cpp) groups emote sets. DonoWall combines search, provider filters, favorites and recents in a compact popover. Use Twitch’s available user emotes with broadcaster context only for the sender. Render received Twitch emotes from message tags.
- The [followed channels window](https://github.com/Chatterino/chatterino2/blob/d0b309f7e3262c5a5e1159d2d32d47324e1e31dd/src/widgets/FollowedChannelsWindow.cpp) includes offline channels. DonoWall puts live follows in ⌘T and keeps direct opening independent of directory requests.
- Compare [shared notices](https://github.com/Chatterino/chatterino2/blob/d0b309f7e3262c5a5e1159d2d32d47324e1e31dd/src/providers/twitch/IrcMessageHandler.cpp#L739) with the Rust fixtures. Keep origin metadata separate from reply hit areas. Use native link previews, a quiet trailing-edge reply arrow and an optional right swipe that slides the message to reveal Reply in place of chat switching, opt-in unread alerts and silent moderation.
- Verify real Twitch entitlement changes, moderator exemptions from slow mode, shared chat attribution, notification delivery and account renewal in controlled live channels before release.

[Chatterino’s split header](https://github.com/Chatterino/chatterino2/blob/d0b309f7e3262c5a5e1159d2d32d47324e1e31dd/src/widgets/splits/SplitHeader.cpp#L65-L96) abbreviates room modes inline. Start with one line and grow to four wrapped lines before scrolling. Keep the empty caret aligned with the first typed character, including after clearing a scrolled draft. Align mention suggestions by the widest visible badge group. Show one quiet restriction icon per restricted pane in the header, including for guests. Prioritize follower and subscriber locks. List every rule on hover and share the details with the channel popover. Show the send cooldown in the send button’s space.

## Connections and writing

Keep provider accounts together in Settings → Connections. [Chatterino’s account page](https://github.com/Chatterino/chatterino2/blob/d0b309f7e3262c5a5e1159d2d32d47324e1e31dd/src/widgets/settingspages/AccountsPage.cpp) manages saved identities. DonoWall keeps sender choice per pane, with Twitch as the first supported provider. Keep every settings section the same size so the sidebar and standard window buttons stay in place.

Restore the sender photo from a separate account cache and refresh it on session validation, even when the account menu stays closed. The Mac composer floats over the transcript. Its measured height adds end clearance without changing message coordinates. Exclude the composer from transcript cursor updates and hover pauses. Keep the send arrow inside the composer and the avatar and optional emote picker separate. Hiding the picker button preserves ⌘/ and inline completion. Suppress edge fades in Minimal mode. Verify that changing composer height preserves scroll position while reading history.
