# 🎬 yt-dlp-mac

A lightweight native macOS app for downloading YouTube videos, powered by [yt-dlp](https://github.com/yt-dlp/yt-dlp).
No terminal needed — just paste a URL and click Download.

[![Build & Release](https://github.com/lisenhuang/yt-dlp-mac/actions/workflows/build.yml/badge.svg)](https://github.com/lisenhuang/yt-dlp-mac/actions/workflows/build.yml)

![Main Window](assets/screenshot-main.png)

## ✨ Features

- 🔗 **One-click download** — paste a YouTube URL, pick quality, hit Download
- ⚡ **Multiple simultaneous downloads** — configurable concurrency (up to 10)
- 🎚️ **Quality selection** — Best, 1080p, 720p, 480p, or Audio Only
- 📊 **Live progress** — real-time progress bar, speed, and ETA for each download
- 📁 **Choose download folder** — save videos wherever you want
- 🖱️ **Drag & drop** — drop YouTube links directly onto the window
- 📋 **Smart paste** — auto-extracts YouTube URLs from clipboard text
- ⌨️ **Keyboard shortcuts** — `Cmd+Return` to download, `Cmd+D` to download from clipboard
- 🔔 **macOS notifications** — get notified when downloads finish
- 📂 **Open / Reveal** — open completed files or show them in Finder
- 🍪 **Cookie-free public downloads** — the app sets up a JavaScript runtime to handle YouTube’s challenges
- 🔄 **Auto-install yt-dlp** — downloads yt-dlp automatically on first launch, with one-click updates in Settings

## 📥 Download

> [**⬇️ Download yt-dlp-mac.dmg**](https://github.com/lisenhuang/yt-dlp-mac/releases/latest/download/yt-dlp-mac.dmg) — latest build, ready to use

## 📋 Requirements

- macOS 15.0 or later
- **No manual setup** — the app installs yt-dlp and uses an existing [supported Deno or Node.js](https://github.com/yt-dlp/yt-dlp/wiki/EJS) runtime. If neither is available, it installs Deno automatically. Check **Settings → yt-dlp** for runtime status.

## 🚀 Getting Started

```
 ┌──────────────────────────────────────────────────────┐
 │  1. Download yt-dlp-mac.dmg                          │
 │  2. Open DMG → drag yt-dlp-mac.app to Applications   │
 │  3. Allow the app to run (see below)                 │
 │  4. Paste a YouTube URL → click Download!            │
 └──────────────────────────────────────────────────────┘
```

1. **Download** [`yt-dlp-mac.dmg`](https://github.com/lisenhuang/yt-dlp-mac/releases/latest/download/yt-dlp-mac.dmg) or grab it from [Releases](https://github.com/lisenhuang/yt-dlp-mac/releases)
2. **Open** the DMG and drag `yt-dlp-mac.app` to your Applications folder
3. **First launch** — macOS will block the app because it's unsigned:

   You'll see this dialog — click **"Done"** (not "Move to Bin"):

   ![Gatekeeper dialog](assets/screenshot-gatekeeper.png)

   Then go to **System Settings → Privacy & Security**, find the blocked message, and click **"Open Anyway"**:

   ![Open Anyway](assets/screenshot-open-anyway.png)

   You only need to do this once.
4. On first launch, the app sets up yt-dlp and any needed JavaScript runtime in the background.

## 🎯 Usage

```
  Copy URL ──→ Paste ──→ Choose Quality ──→ Download!
     🔗          📋         🎚️ Best           ⬇️
                            🎚️ 1080p
                            🎚️ 720p
                            🎚️ 480p
                            🎵 Audio Only
```

1. **Copy** a YouTube video URL from your browser
2. **Paste** it into the URL field (or click the clipboard button to auto-paste)
3. **Choose quality** from the dropdown
4. **Click Download** — the video appears in the download list with live progress
5. Once complete, click **Open** to play or **Show in Finder** to locate the file

You can queue up multiple videos — they download concurrently based on your max concurrent setting.

## ⚙️ Settings

Open Settings via the gear icon or `Cmd+,`.

![Settings](assets/screenshot-settings.png)

| Setting | Description |
|---|---|
| 📁 **Download Folder** | Where videos are saved |
| 🎚️ **Default Quality** | Quality preset for new downloads |
| ⚡ **Max Concurrent Downloads** | How many videos download at once (1–10) |
| 🔧 **yt-dlp** | Auto-installed; shows version with one-click Update button |
| 🍪 **Cookies** | Optional — use your browser or a `cookies.txt` file |

### 🍪 Cookies

If a download fails, use **Cookie Settings…** or **Choose Folder…** on the failed row to fix the issue, then click **Retry**.

Leave **Cookie Source** set to **None** for public videos. The app uses JavaScript to handle YouTube’s challenges. Try cookies only for age-restricted, private, or members-only videos you can access, or if YouTube asks you to confirm you’re not a bot.

1. Open Settings → Cookies
2. Select **From Browser** to read fresh cookies from your browser on each download, or **From File** to choose a `cookies.txt` file

#### 🔓 Full Disk Access (required for Safari)

Safari stores its cookies in a macOS-protected location, so the app needs **Full Disk Access** to read them. If a download fails with an error like:

```
ERROR: [Errno 1] Operation not permitted: '…/Cookies.binarycookies'
```

then grant access:

1. Open **System Settings → Privacy & Security → Full Disk Access** (the app's *Open Full Disk Access Settings* button takes you straight there)
2. Click **+**, add **yt-dlp-mac.app** from your Applications folder, and turn its switch **on**
3. **Fully quit and reopen** yt-dlp-mac — macOS only applies the new permission to a freshly launched app

> **Note:** Adding the *yt-dlp binary* to Full Disk Access does **not** work. macOS attributes file access to the app that launches yt-dlp (this app), so the permission must be granted to **yt-dlp-mac.app** itself.
>
> Prefer not to grant Full Disk Access? Use **From File** instead — export a `cookies.txt` with a browser extension and select it in Settings.

## 🛠️ Building from Source

```bash
git clone https://github.com/lisenhuang/yt-dlp-mac.git
cd yt-dlp-mac
open ytdlmc.xcodeproj
```

Then hit `Cmd+R` in Xcode to build and run.

## 🤔 Why macOS Only? (Why Not iOS?)

Building this for iOS would be significantly harder due to platform restrictions:

```
                    macOS                          iOS
            ┌─────────────────┐          ┌─────────────────────┐
  yt-dlp    │ ✅ Run directly  │          │ ❌ Can't run Python  │
            │    via Process   │          │    or shell commands │
            ├─────────────────┤          ├─────────────────────┤
  Cookies   │ ✅ Export from   │          │ ❌ Apps are sandboxed│
            │    browser easily│          │    Can't read Safari │
            ├─────────────────┤          ├─────────────────────┤
  Files     │ ✅ Full file     │          │ ❌ Sandboxed storage │
            │    system access │          │    only              │
            ├─────────────────┤          ├─────────────────────┤
  Distribute│ ✅ Direct .dmg   │          │ ❌ App Store rejects │
            │    download      │          │    downloader apps   │
            └─────────────────┘          └─────────────────────┘
```

**The three main blockers:**

| # | Problem | Why it's hard on iOS |
|---|---|---|
| 1 | 🐍 **No yt-dlp** | yt-dlp is Python-based. iOS can't execute external binaries or scripts. You'd have to reimplement YouTube's extraction logic in Swift — and YouTube changes it constantly. |
| 2 | 🍪 **No cookies** | Each iOS app is sandboxed. Safari's cookies are invisible to other apps. There's no "export cookies" extension on mobile. The only workaround is an in-app WebView login, which Google may flag. |
| 3 | 🚫 **No App Store** | Apple rejects YouTube downloaders. You'd need to sideload via AltStore or a personal dev certificate (expires every 7 days on free accounts). |

A more practical iOS approach would be a **companion app** that remotely controls this macOS app over your local network — keeping yt-dlp and cookies on the Mac where they work natively.

## 📄 License

MIT
