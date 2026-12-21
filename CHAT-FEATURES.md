# Everyday chat checklist

The reference for this review is [Chatterino d0b309f](https://github.com/Chatterino/chatterino2/tree/d0b309f7e3262c5a5e1159d2d32d47324e1e31dd). Priorities reflect DonoWall’s focus on viewers with narrow windows.

## Mac viewer checklist

| Priority | Viewer need | Behavior to preserve |
| --- | --- | --- |
| 1 | Understand replies | Render one quiet parent line with a jump to the original when retained. Remove previews when the parent is moderated. Allow starting and cancelling a reply once sending is verified. |
| 2 | Read a moving chat | Optional pause on hover, freeze during selection, resume only when the user was following. Respect existing scroll position. |
| 3 | Notice a mention elsewhere | One understated indicator in the switcher, per-channel mute, jump to the first unread mention. Avoid publishing per-message SwiftUI changes. |
| 4 | Recover after a dropped connection | Fill a bounded time gap with consent. Deduplicate by ID and preserve the scroll anchor. Skip uncertain moderation history. |
| 5 | Choose what to see | Optional timestamps, font size, spacing, local ignores and keyword highlights. Test on narrow panes with CJK, Arabic and wide emotes. |
| 6 | Write comfortably | Verify Twitch authorization, sending, and account switching. Add recent input recall, emote favorites and slow-mode feedback. Keep drafts and input history isolated per account and channel. |

## Live metadata

Like [Chatterino’s split header](https://github.com/Chatterino/chatterino2/blob/d0b309f7e3262c5a5e1159d2d32d47324e1e31dd/src/widgets/splits/SplitHeader.cpp#L227-L229), show stream duration. Reuse the existing metadata refresh, preserve the viewer count when narrow, and offer local start time on hover and in details.

## Tabs

[Chatterino tab highlights](https://github.com/Chatterino/chatterino2/blob/d0b309f7e3262c5a5e1159d2d32d47324e1e31dd/src/widgets/helper/NotebookTab.cpp) distinguish chats needing attention. DonoWall groups split panes into one tab and surfaces unread mentions from either chat. An inactive tab uses cached metadata for hover details. Show overlapping avatars on the collapsed pair and one identity per visible pane. Share the add and More controls. Show × at the trailing edge on hover only. ⌘W closes the focused channel. ⌘T opens the channel picker. Recent channel pictures persist at up to 64 pixels on disk and update when the Twitch logo URL changes. Show the sender’s Twitch avatar next to the draft and float the Guest switcher at the bottom right of its own pane, below Jump to Latest. Hide the switcher in Minimal mode and Replay. Keep Replay in the picker when reading live channels.

## Conversation previews

[Chatterino threads](https://github.com/Chatterino/chatterino2/blob/d0b309f7e3262c5a5e1159d2d32d47324e1e31dd/src/widgets/dialogs/ReplyThreadPopup.cpp#L230-L269) and [user history](https://github.com/Chatterino/chatterino2/blob/d0b309f7e3262c5a5e1159d2d32d47324e1e31dd/src/widgets/dialogs/UserInfoPopup.cpp#L890-L937) retain channel messages. DonoWall uses the same message records and Core Text body layout in both previews. A thread keeps its root ID independently of its direct parent ID so a deletion does not orphan the whole branch. Never reconstruct deleted text from the reply tags.

## Already covered or partial

- [Channel and recent history](https://github.com/Chatterino/chatterino2/blob/d0b309f7e3262c5a5e1159d2d32d47324e1e31dd/src/providers/twitch/TwitchChannel.cpp#L1436-L1538) — optional initial history, automatic socket retries, bounded reconnect backfill with consent.
- [Reading and highlight preferences](https://github.com/Chatterino/chatterino2/blob/d0b309f7e3262c5a5e1159d2d32d47324e1e31dd/src/singletons/Settings.hpp) — always on top, Minimal mode, badges, emote sizing, sender history, clickable mentions, local search and highlight for the selected account. In-app mentions include per-channel mute. System notifications remain deferred.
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
