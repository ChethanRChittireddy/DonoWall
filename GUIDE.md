# DonoWall guide

[Back to DonoWall](README.md)

## Run from source on Mac

Use macOS 14 or newer with Apple Command Line Tools or Xcode and a recent Rust toolchain including Cargo. The first build downloads the locked Rust dependencies.

```sh
./build.sh
open .build/DonoWall.app
```

For development, `./run.sh` tests both modes, then quits old copies from this checkout and launches the new build. Restarting drops in-memory history and drafts.

On first launch, enter a channel name or Twitch URL and press Return to read as a guest. You can also connect Twitch or reopen a recent channel. Returning users resume their previous workspace.

Press **⌘K** to search commands or type `#channel`. Use ↑/↓ and Return to choose, Esc to dismiss. **⌘T** or the plus button accepts a channel login or Twitch channel URL. Opening a channel starts an anonymous read-only Twitch IRC connection. Enable **Settings → Chat → Load earlier messages on join** for up to 50 earlier messages. This shares the channel name with [recent-messages](https://recent-messages.robotty.de/). A Joined chat divider separates earlier messages from live chat. History is best effort and kept in memory. Reopen an existing channel to switch to it. Dropped connections retry with increasing delays up to about a minute. Use **Reconnect channel** for an immediate attempt. With history enabled the app also requests up to 50 messages missed on reconnect. Messages can still be missing if the service has incomplete coverage or moderation interrupts the request. DonoWall restores your open channels, current chat and split when you restart. The channel menu keeps 12 recent names and caches small channel pictures locally. Recent rows use the saved pictures without requesting channel data. Live metadata refreshes changed pictures. Clearing recent channels removes their disk cache. Message bodies stay in memory and expire with the session.

Press **⌘F** to search retained messages by name or text. Results show the latest 100 matches at query time. Use the arrow keys and Return to jump. Each pane also has Find in chat in its menu.

The header shows live duration beside the viewer count when space permits. Hover over the channel name for the local start time, or click the channel picture for the title, category, audience, start time, elapsed time and chat restrictions. Visible channel names are sent to IVR for public Twitch metadata about once a minute. An unavailable response is distinct from an offline channel.

Settings → Chat → Trackpad swipe can switch chats (default), swipe right to prepare a reply on the starting message, or disable horizontal gestures. Slide the message right until the arrow lights up and release to prepare the reply. Slide back to cancel. Sending still requires confirmation in the composer.

Click a channel name to switch, swipe horizontally or use **⇧⌘[** and **⇧⌘]**. With multiple chats the title bar shows tabs and a +N overflow picker. Hover over an inactive tab for its last known details. An @ marks unread mentions in either pane. Use **… → Split with** to pair two chats. Switching tabs keeps the pair together. Close split separates them. Each pane has its own channel picker and sender. Hover over a tab, pane header or switcher row to reveal × on the right. **⌘W** closes the focused chat and leaves the window open. Closing the last chat returns to the empty channel chooser. Use the shared **…** menu to swap panes, change the second chat or manage each channel. Right-click a channel name for its actions. Panes stack below 620 points and sit side by side in wider windows. The down arrow in the lower right of each transcript returns to the newest message.

Scroll up to stop following incoming messages. Use **Jump to latest** to follow again. Older rows expire when the history limit is reached. Replay runs only in the test harness.

Live chat uses Twitch IRC emote tags and fetches global and per-room catalogs from FrankerFaceZ, BetterTTV and 7TV. This shares the numeric channel ID with those providers. Global badge metadata comes from IVR. Signed-in sessions also request channel badge metadata from Twitch. Images are fetched from the providers and Twitch's CDN. Missing role artwork falls back to symbols where available.

## Appearance and overlay

Use **View** for Minimal Mode (⇧⌘M), Overlay Mode (⌥⌘O), Keep Chat on Top, text size and message display options. **File** opens and closes chats. **Edit** searches the focused chat. **Chat** contains the command palette, mentions, tab navigation and split controls.

Choose Auto, Light or Dark in **Settings → Appearance**. In **Themes**, select one palette for light mode and another for dark mode. Auto switches between them with macOS.

Press **⌥⌘O** in a chat to float the messages above other windows. Option-drag to move, then press **⌥⌘O** again or right-click and choose **Exit Overlay Mode**. The previous window and composer settings return. Overlay mode lasts for the current session. The opacity slider adjusts the background alone. On macOS 26 and later the overlay uses Liquid Glass. With Reduce Transparency enabled the background stays solid unless you choose **Allow translucency in overlay**, which uses a simple tint.

## Everyday reading

- Click a reply preview or right-click a parent and choose **View reply chain**. Replies show the sender, available badges, timestamp and a one-line quote. Click a quote to focus its parent inside the conversation. Click a message to jump to chat. Missing or deleted parents stay unavailable. Preview emotes share the chat animation setting.
- **⇧⌘I** opens Mentions across open channels. Guest readers can enter a username under **Settings → Filters**. Each channel menu can mute incoming mentions. The inbox keeps the latest 100 matches in memory.
- **Settings → Chat** offers pause on hover. Text selection holds the view during the drag. Scrolling away from the bottom keeps the viewport anchored until you return.
- **Settings → Appearance** changes text size, timestamps, spacing and badges. **Filters** accepts comma-separated ignored usernames, hidden phrases and highlights. Applying a filter removes matching rows from retained history. Removing it only affects future messages.
- Right-click an emote to favorite it. Open the smile button beside the composer or press ⌘/ in the field. Hide the button in Settings → Emotes to widen the field. Type to search, choose a provider or Recent or Favorites, use the arrow keys and press Return to insert. The star toggles the selected favorite. Availability varies by channel. Hover a message to reply using the trailing arrow, or right-click it. Escape cancels the reply. Drafts wrap to four lines before scrolling. Up and Down navigate wrapped text or recall sent messages in a single-line draft.

## Reading and sending

**⇧⌘M** toggles Minimal mode. It hides window buttons, channel controls and by default the composer, and softens username colors and badges. Enable **Settings → Chat → Show composer in Minimal mode** to keep typing in signed-in chats. Option-drag the transcript to move the window. Right-click the transcript or press **⇧⌘M** again to restore controls. Click a name or @mention to view up to 30 retained messages from that user in the current channel. The header shows the latest retained identity and badges, with times alongside each message. Click an entry to jump to it, or use the @ button to mention the sender. In a thread or user history, ↑/↓ moves between messages, Return jumps to chat and Escape closes the preview. Timestamps use local receipt times for live messages and Twitch send times for earlier messages. Type @ in a connected composer for recent participants.

Click your Twitch picture beside the message field to switch accounts. Guest mode replaces the composer with a floating avatar at the bottom right of each chat. Click it to choose an account. Jump to Latest appears above it when you scroll back. Minimal mode hides the avatar. With one connected account, chats without a saved choice show its composer automatically. With multiple accounts, choose a sender per chat. An explicit Guest selection stays read-only. Drafts and input recall reset when changing identities. Signing out removes the local Keychain session. The account picker is also available in each split.

Twitch moderation events remove content from the transcript and recent messages. CLEARMSG targets one message ID. CLEARCHAT with a target removes that user’s messages by ID, falling back to login when an ID is missing. A duration identifies a timeout. A target without a duration identifies a ban. A room clear removes earlier messages in the channel. These events are silent. There is no moderation log, ban list or local send countdown.

The emote scale defaults to 100% of the 1× asset dimensions for 7TV and FFZ when available. The renderer uses higher resolution images for display. Replay includes real 7TV WideEgg and Sadge examples.


Hover an emote for its name and provider. Click to enlarge it or copy its code. Drag to select across messages, double-click a word or triple-click a row. Use ⌘C or right-click for copy options. HTTP and HTTPS links open in your default browser.

Open **Settings (⌘,)** to adjust emote scale, previews, animations, badges and swiping. Choose **Settings → Connections → Twitch → Sign In with Twitch** to approve sending, available emotes and live follows in your browser. Existing accounts can use **Enable…** beside **Twitch emotes and live follows** and approve the same account to update access. DonoWall includes its public client ID. Each chat can use a different account.

The app listens on IPv4 loopback for up to five minutes. If automatic return fails while the request is pending, copy the full localhost URL from the browser and use **Paste return link**. The app also offers Twitch device codes. Never paste an access token or another application's login data. The app saves the session in macOS Keychain. Reading still uses guest IRC. A connected account enables a floating composer in live channels. The send arrow appears when you type. Following chat keeps the latest message clear of the composer and its suggestions. Type `:kek` to preview matching emotes or `@` to see recent chatters with their badges. Use ↑/↓ to select, Tab or Return to insert, and Escape to dismiss. Completed emotes and mentions are single items in the field. Arrow keys move across each item in one step. Copy and send use the original emote code or @login. Animated emotes play in suggestions, drafts, enlarged previews, reply chains and user history unless Reduce Motion is on or Animate emotes is off. Return sends when the menu is closed. Failed or uncertain deliveries keep the draft for review. For a separate development registration, create a **Public** application in the [Twitch console](https://dev.twitch.tv/console/apps) with the exact redirect URL `http://localhost:53682/authorize`. Build with `TWITCH_CLIENT_ID=your_public_id ./run.sh` to override the bundled ID. No client secret is needed.

## Everyday chat

- In **⌘T**, type a channel name or URL. Signed-in searches go to Twitch after a short pause. The launcher shows live follows with category and viewers when authorized. Press ⌥Return on a channel or select the split icon to open beside the current chat. Guest and offline users can still open exact names.
- Hover over the restriction icon in the channel header for a summary or click it for details. A lock indicates follower or subscriber restrictions. Other modes use a smile, speech bubble or timer. During slow mode, a countdown temporarily replaces the send arrow. Twitch decides eligibility for restricted chats. DonoWall keeps rejected drafts and never automatically resends a message.
- Subscriptions, gifts, raids, announcements and cheers appear inline. Shared messages identify their origin when available, with a room ID fallback.
- **Settings → Notifications** controls unread mentions and replies. Choose **More → Notify When Live** in a channel to add it to live alerts, up to 10 channels. Live alerts use api.ivr.fi every 90 seconds while the app runs. The first observation sets a baseline. Muting mentions leaves live alerts unchanged.
- Right-click an HTTPS link and choose **Preview Link** for a native link card. Automatic hover previews are off by default. Enabling them allows requests to supported Twitch, YouTube and Vimeo links. Previewing a link can contact the linked site.

## Verify

```sh
cargo test --locked --manifest-path core/Cargo.toml --lib
./build.sh
.build/DonoWall.app/Contents/MacOS/DonoWall --smoke-test
```

Add `--check-emotes` to the smoke command to require both remote GIFs to load. Use `SOAK_SECONDS=120 ./scripts/test-app.sh --soak` for a longer run. Add `--soak` alongside `--smoke-test` for a minute-long run and a public provider catalog check. Keep the test window visible for display timing. Occluded tests continue measuring replay throughput and omit display statistics. The test runs a short 500 msg/s replay, captures the transcript to `.build/transcript.png`, and checks scroll anchoring and history eviction.

See [decisions](DECISIONS.md) and [stack review](STACK-REVIEW.md) for design goals and Chatterino source references.

The replay smoke test reports warmup separately and measures display callback intervals for two seconds. A hidden window pauses the simulation and resets the sample. Use Instruments to measure actual frame presentation.

## Icon

Local builds select the sole valid Apple Development signing identity when available. Set `DONOWALL_SIGN_IDENTITY` to a specific signing identity fingerprint if you have several. Without a unique identity the build falls back to ad hoc signing, which can prompt for Keychain access after rebuilds. Switching signatures may require approving the saved session once.

The build copies the precompiled macOS asset catalog and fallback icon. After editing `icon/DonoWall.icon` in Icon Composer, run `./icon/render.sh` with Xcode 26 or newer installed, then rebuild the app.

## Provider marks

The resource bundle includes the site icons of [Twitch](https://assets.twitch.tv/assets/favicon-32-5c61aa63605bca4f740d.png), [7TV](https://7tv.app/favicon.svg), [BetterTTV](https://betterttv.com/favicon.png) and [FrankerFaceZ](https://github.com/FrankerFaceZ/Extension/blob/HEAD/src/icon48.png) for provider identification.
