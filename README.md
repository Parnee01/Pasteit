<div align="center">

<img src="site/img/pasteit-icon.png" width="128" height="128" alt="Pasteit's icon: a white card with a paper clip on yellow">

# Pasteit

**Everything you copy, one key away.**

A free, open-source clipboard manager for the Mac. Pasteit keeps what you copy as cards you can search, pin and paste again,
types your snippets for you, and keeps it all on your Mac.

[Website](https://parnee01.github.io/Pasteit/) · [Guide](https://parnee01.github.io/Pasteit/docs.html) · [Download](https://github.com/Parnee01/Pasteit/releases/latest/download/Pasteit.dmg)

[![Download Pasteit](https://img.shields.io/badge/Download-Pasteit%20for%20Mac-f9c623?style=for-the-badge&logo=apple&logoColor=3b2c05&labelColor=ffe372)](https://github.com/Parnee01/Pasteit/releases/latest/download/Pasteit.dmg)
[![Buy me a coffee](https://img.shields.io/badge/Buy%20me%20a%20coffee-ffdd00?style=for-the-badge&logo=buymeacoffee&logoColor=black)](https://buymeacoffee.com/parneeai20w)

Or with Homebrew: `brew install --cask parnee01/tap/pasteit`

**Pasteit is free, with every feature included.** If it saves you time, please [buy me a coffee](https://buymeacoffee.com/parneeai20w) ☕

![macOS 14 or later](https://img.shields.io/badge/macOS-14%20or%20later-1b1c1f?style=flat-square)
![Apple silicon and Intel](https://img.shields.io/badge/Apple%20silicon%20%26%20Intel-universal-1b1c1f?style=flat-square)
![Free](https://img.shields.io/badge/price-free-2fb457?style=flat-square)
![MIT licence](https://img.shields.io/badge/licence-MIT-1b1c1f?style=flat-square)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="site/img/tray-dark.jpg">
  <img src="site/img/tray-light.jpg" width="860" alt="The Pasteit tray: a row of cards with recent copies (a note, a link, a colour, a picture) along the bottom of the screen">
</picture>

</div>

## What it does

| | |
|---|---|
| **History, as cards** | Text, links, pictures, files and colours you copy are kept as cards. Press **⌃⌥V** and paste any of them again with **↩**. |
| **Find anything** | Start typing to search; capitals and accents don't matter. Filter by kind, app or date, and find words inside pictures. |
| **Pinboards** | Keep what you use all the time (addresses, replies, links, colours) on named, coloured pinboards. |
| **Typed snippets** | Give a pinned item an abbreviation such as `;sig` and type it in any app: Pasteit swaps it for the text. |
| **Templates** | `{date}`, `{time}`, `{clipboard}` and `{cursor}` are filled in when a snippet is used. |
| **Paste Stack** | Copy several things, then paste them one after the other with ⌘V. |
| **Paste as…** | 39 changes before pasting, each with a preview: UPPER, Title Case, one line, sorted lines, clean link, pretty JSON and more. |
| **Copy text from the screen** | **⌃⌥C**, drag over any text you can see, and it is copied. |
| **Colours** | A colour shows as a colour, in Hex, RGB, HSL and SwiftUI, made lighter, darker or opposite. |
| **Five layouts** | A shelf at the bottom or top, a side panel, a grid, a list with a preview, or a small list at the pointer. |
| **Private by design** | No account, no server, no analytics. Copies from password managers are never kept, and you choose apps to ignore. |

<p align="center">
  <img src="site/img/search-light.jpg" width="49%" alt="Search with filters in the tray">
  <img src="site/img/boards-light.jpg" width="49%" alt="Pinboards with snippets and their abbreviations">
</p>

## Download and install

The guide has every step in words: [Install and permissions](https://parnee01.github.io/Pasteit/docs.html#install). In short:

1. **[Download Pasteit](https://github.com/Parnee01/Pasteit/releases/latest/download/Pasteit.dmg)**: the file is `Pasteit.dmg`.
2. Open it and drag **Pasteit** onto **Applications**.
3. Open Pasteit from Applications. The first time, macOS asks you to confirm (below).

Pasteit is free and is not sold through Apple, so it isn't notarized by Apple. macOS checks with you once before it opens it:

<table>
<tr><th>macOS 15 Sequoia and later</th><th>macOS 14 Sonoma</th></tr>
<tr valign="top"><td>

1. Open Pasteit. macOS says it can't verify it: click **Done**.
2. Open **System Settings › Privacy & Security**.
3. Scroll to **Security**, find *"Pasteit" was blocked*, and click **Open Anyway**.
4. Enter your Mac's password, then click **Open**.

</td><td>

1. In Applications, **Control-click** (or right-click) Pasteit.
2. Choose **Open**.
3. Click **Open** again.

</td></tr>
</table>

You only do this once. After that Pasteit opens like any other app, and updates keep the permissions you gave it.

**With Homebrew**, one line in Terminal, and no Open Anyway step:

```sh
brew install --cask parnee01/tap/pasteit
```

<details>
<summary>Check that your download is the real Pasteit</summary>

Every release lists the SHA-256 of its disk image. In Terminal:

```sh
shasum -a 256 ~/Downloads/Pasteit-*.dmg
```

The app is signed with the **Pasteit Release** certificate. Its SHA-256 fingerprint is
`3E:0B:72:15:F3:51:51:68:B5:3D:F5:58:56:19:66:07:35:33:4C:D2:5B:99:28:C4:D0:D7:ED:7A:6D:93:D1:5D`. To see the one your copy carries:

```sh
codesign -d --extract-certificates=/tmp/pasteit-cert /Applications/Pasteit.app
openssl x509 -inform DER -in /tmp/pasteit-cert0 -noout -fingerprint -sha256
```
</details>

## First steps

When Pasteit opens for the first time, its **Welcome Guide** walks you through everything below, with buttons that open the
right place in System Settings. You can open the guide again any time from the menu bar icon or from **Settings › Help**.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="site/img/guide/guide-1-dark.png">
    <img src="site/img/guide/guide-1-light.png" width="49%" alt="The Welcome Guide's first page: Welcome to Pasteit">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="site/img/guide/guide-4-dark.png">
    <img src="site/img/guide/guide-4-light.png" width="49%" alt="The Welcome Guide's step that lets Pasteit paste for you, with a button to allow it">
  </picture>
</p>

1. **Copy something**, anything, in any app.
2. **Press ⌃⌥V.** Your copies appear as cards.
3. **Choose one** with the arrow keys and press **↩** to paste it. **⇧↩** pastes it as plain text, **Esc** closes.

Pasteit lives in the menu bar (the paper clip). Click it for Settings, the Welcome Guide, pausing and the Paste Stack.

### The permissions, and why

Pasteit asks only for what a feature needs, and only when you use that feature. The guide explains each one: [The permissions](https://parnee01.github.io/Pasteit/docs.html#install-permissions).

| Permission | What it is for | Where to turn it on |
|---|---|---|
| **Clipboard access** | Reading what you copy, to keep a history | macOS 15.4 and later: **Ask Now** in Pasteit (Welcome Guide or Settings), then **Allow** |
| **Accessibility** | Pressing ⌘V for you, the Paste Stack, typing snippets | System Settings › Privacy & Security › Accessibility |
| **Input Monitoring** | Hearing a snippet's abbreviation as you type | System Settings › Privacy & Security › Input Monitoring |
| **Screen Recording** | Copying text from the screen (⌃⌥C) | System Settings › Privacy & Security › Screen & System Audio Recording |

Without Accessibility, Pasteit still copies: choose a card and press ⌘V yourself.

## Keyboard shortcuts

| Anywhere | |
|---|---|
| Open or close the clipboard | **⌃⌥V** |
| Copy text from the screen | **⌃⌥C** |
| Pause or resume the history | **⌃⌥P** |
| Start or end a Paste Stack | **⌃⌥S** |
| With a stack on: paste the next, or all that's left | **⌘V** · **⌃⌥⌘V** |

| In the clipboard | |
|---|---|
| Move along the cards; five at a time; first and last | **← →** · **⌥← →** · **⌘← →** |
| Paste; as plain text; Paste as… | **↩** · **⇧↩** · **⌥↩** |
| Paste card 1 to 9 | **⌘1 … ⌘9** |
| Copy without pasting | **⌘C** |
| Preview; filters; show in its list | **Space** · **⌘F** · **⌘J** |
| Pin; edit; new item | **⌘P** · **⌘E** · **⌘N** |
| Delete | **⌘⌫** |
| Words in a picture; turn a picture | **⌘T** · **⌘R** |
| Mark several; Paste Stack from the marked | **⌘-click**, **⇧-click** · **⇧⌘C** |
| Close | **Esc** |

Change any of them in **Settings › Shortcuts**. Every feature is explained in the [Pasteit guide](https://parnee01.github.io/Pasteit/docs.html).

## Privacy

- **Nothing leaves your Mac.** Pasteit has no account, no server, no analytics and no network code.
- Your history is one folder: `~/Library/Application Support/Pasteit`.
- Copies that apps mark as secret (password managers do) are never kept. Add other apps to ignore in Settings, pause with **⌃⌥P**,
  or clear the history when Pasteit quits.
- In screen sharing, Pasteit's windows can be hidden from others (Settings).

## Build it yourself

You need macOS 14 or later and Apple's Command Line Tools (`xcode-select --install`).

```sh
git clone https://github.com/Parnee01/Pasteit.git
cd Pasteit
scripts/install.sh      # builds, signs with a certificate made on your Mac, installs to ~/Applications and opens it
swift test              # the tests
```

An app you build on your own Mac opens without the first-launch check. Pasteit is SwiftPM and Swift with AppKit and SwiftUI,
and has no dependencies. `scripts/release.sh` makes a release's disk image (see the notes at its top).

## Support Pasteit

Pasteit is free, with every feature included. If it saves you time, you can buy me a coffee:

<a href="https://buymeacoffee.com/parneeai20w"><img src="https://cdn.buymeacoffee.com/buttons/v2/default-yellow.png" alt="Buy me a coffee" height="54"></a>

Starring Pasteit here on GitHub and telling a friend helps too.

## Licence

[MIT](LICENSE). Pasteit is not affiliated with Paste or any other clipboard app.
