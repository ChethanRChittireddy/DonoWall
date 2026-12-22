<p align="center">
  <img src="icon/DonoWall.png" width="88" alt="">
</p>
<h1 align="center">DonoWall</h1>
<p align="center">Twitch chat for Mac. Read two chats side by side or tuck one chat beside your video.</p>
<p align="center">
  <a href="#install">Install</a> ·
  <a href="GUIDE.md">User guide</a> ·
  <a href="https://github.com/ChethanRChittireddy/DonoWall/releases">Releases</a>
</p>

![Two sample Twitch chats in DonoWall, each with its own viewer count and live duration](docs/split.png)

**Open a channel** with <kbd>⌘ T</kbd>. Paste a Twitch link or type a channel name. Read as a guest, or connect Twitch in **Settings → Connections** to join the conversation.

**Watch two chats** with **… → Split with**. Each side keeps its own sender and draft. On narrow windows, the chats stack vertically.

## Just the messages

<p align="center">
  <img src="docs/minimal.png" width="460" alt="Minimal mode with sample messages and no title bar or composer">
</p>

Press <kbd>⇧ ⌘ M</kbd> to hide the controls. Option-drag to move the window. Use the same shortcut to bring the controls back.

| Catch up | How |
| --- | --- |
| Read a conversation | Click a quoted reply |
| See what someone said | Click their name or @mention |
| Find a message | <kbd>⌘ F</kbd> |
| Check mentions across chats | <kbd>⇧ ⌘ I</kbd> |

## Install

**Private preview · Apple silicon · macOS 14+**

You’ll need access to both private repositories, a GitHub SSH key and a signed-in GitHub CLI. [Setup and updates](https://github.com/ChethanRChittireddy/homebrew-tap#readme)

```sh
brew tap chethanrchittireddy/tap git@github.com:ChethanRChittireddy/homebrew-tap.git
brew install --cask chethanrchittireddy/tap/donowall
```

> [!IMPORTANT]
> Version 0.1.0 is development-signed and unnotarized. Gatekeeper may block launch. You can also [build locally](GUIDE.md#run-from-source-on-mac).

[Build and test](GUIDE.md#verify) · [Design decisions](DECISIONS.md) · [Roadmap](CHAT-FEATURES.md)

Thanks to the [Chatterino](https://github.com/Chatterino/chatterino2) contributors for the inspiration and for sharing how they handle Twitch chat, emotes and reply threads.
