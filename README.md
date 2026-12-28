<p align="center">
  <img src=".github/assets/header.png" alt="KOREADER ANDROID: one command · clean dark ui" width="100%">
</p>

<p align="center">
  <img src="https://img.shields.io/badge/%7B%20template%20%7D-D6246E?style=for-the-badge&labelColor=0B0608" alt="{ template }">
  <img src="https://img.shields.io/badge/Android-0B0608?style=for-the-badge&labelColor=0B0608" alt="Android">
  <img src="https://img.shields.io/badge/KOReader-0B0608?style=for-the-badge&labelColor=0B0608" alt="KOReader">
  <img src="https://img.shields.io/badge/ADB-0B0608?style=for-the-badge&labelColor=0B0608" alt="ADB">
  <img src="https://img.shields.io/badge/status-ready-D6246E?style=for-the-badge&labelColor=0B0608" alt="status: ready">
</p>

<p><img src=".github/assets/section-about.png" alt="01 About" width="100%"></p>

**`{ koreader-android-setup }`**: a clean, reproducible KOReader setup template for any Android phone or tablet.

I got tired of rebuilding my KOReader layout, plugins, custom icons, fonts, margins, and footer presets by hand every time I set up a new tablet or a friend's phone. This repo stores my sanitized configuration and one-command ADB installers so either a human or an AI agent can clone the whole experience onto any Android device in under a minute — with zero personal history or credentials included.

> [!NOTE]
> Works on any Android phone or tablet (Android 10–17, `arm64-v8a` · `armeabi-v7a` · `x86_64`) with USB Debugging enabled. Tested on Samsung Galaxy Tab A11+ and Galaxy A57.

<p><img src=".github/assets/section-features.png" alt="02 Features" width="100%"></p>

| | Feature | What it does |
|---|---|---|
| 🌑 | **Simple UI v3 + OLED dark mode** | Opens straight to a dark home screen (Currently Reading, Recent, Goals, Stats) with a 5-tab bottom bar (`Library`, `History`, `Home`, `Continue`, `Stats`) and built-in `coverbrowser`. |
| 🔖 | **Bookends + Reading Ruler** | Installs Bookends (with `stamp` and `basic_bookends` presets) and Reading Ruler alongside 104 custom SVG icons and 3 reader footer presets. |
| 🔤 | **Official static reading fonts** | Fetches official OFL static TTF weights for **Atkinson Hyperlegible Next** (default), **Source Serif 4**, and **Source Sans 3** directly from upstream GitHub repos. |
| 🧹 | **Privacy-clean & zero-nag boot** | No history, no personal tokens, no shared `device_id`, pre-initialized empty `statistics.sqlite3` (schema `20221111`), and `simpleui_onboarding_done` pre-set so there are no first-run popups. |
| 📱 | **Cross-platform ADB installers** | Auto-detects CPU ABI, uses non-streamed `pm install` for Samsung USB stability, grants `MANAGE_EXTERNAL_STORAGE`, ART-compiles KOReader, and supports optional OPDS/KOSync flags. |

<p><img src=".github/assets/section-setup.png" alt="03 Setup" width="100%"></p>

**Needs:** `adb` (Android Platform Tools) · `curl` · `python3` · USB Debugging enabled on the Android device

**Windows (PowerShell):**

```powershell
git clone https://github.com/AfroPK/koreader-android-setup.git
cd koreader-android-setup
.\scripts\install.ps1 -Fresh
```

**macOS / Linux / WSL:**

```bash
git clone https://github.com/AfroPK/koreader-android-setup.git
cd koreader-android-setup
bash scripts/install.sh --fresh
```

1. Plug in the Android phone or tablet with **USB Debugging** on and approve the RSA prompt if asked.
2. Run the command above. If Google Play Protect prompts on the phone screen during APK install, tap **More details → Install anyway**.
3. Open **KOReader** on the device — it lands directly on the dark Simple UI Home Screen. Drop EPUB/PDF files into `/sdcard/Books` or download them from OPDS.

**Optional — pre-wire your own OPDS catalog or KOSync server (passwords are never passed on the command line; enter them once inside KOReader):**

```powershell
.\scripts\install.ps1 -Fresh `
  -OpdsTitle "My Calibre" -OpdsUrl "https://books.example.com/opds" -OpdsUser "yourname" `
  -KosyncUrl "https://kosync.example.com" -KosyncUser "yourname"
```

```bash
bash scripts/install.sh --fresh \
  --opds-title "My Calibre" --opds-url "https://books.example.com/opds" --opds-user "yourname" \
  --kosync-url "https://kosync.example.com" --kosync-user "yourname"
```

<p><img src=".github/assets/section-for-agents.png" alt="04 For agents" width="100%"></p>

Point any coding agent (Antigravity, Claude Code, Codex, Pi, Hermes) at this repo and [`AGENTS.md`](AGENTS.md). It documents the exact install command, Samsung streamed-install workaround, Android 11–17 `MANAGE_EXTERNAL_STORAGE` grant, Play Protect handling, `statistics.sqlite3` schema `20221111` pre-initialization, and post-install verification checks.

Prompt example:
```text
Clone https://github.com/AfroPK/koreader-android-setup, read AGENTS.md, and deploy this KOReader setup onto my connected Android device.
```

<p><img src=".github/assets/section-how-it-works.png" alt="05 How it works" width="100%"></p>

The repo stays lightweight by storing only sanitized Lua templates, 104 custom SVG icons, and scripts. At install time, `install.ps1` / `install.sh`:

1. Queries the connected device's CPU ABI (`ro.product.cpu.abi`) and downloads the matching official KOReader APK plus the latest upstream releases of **Simple UI**, **Bookends**, **Reading Ruler**, and the three OFL font families into a local `_cache/` folder (reused across devices).
2. Builds a clean empty `statistics.sqlite3` at schema `20221111` via `scripts/init_empty_stats_db.py` (preventing the first-run `Simple UI stats_ledger` / `statistics.koplugin` race bug) unless preserving an existing device database.
3. Installs the APK via `/data/local/tmp/koreader.apk` + `pm install -r` (avoiding Samsung USB streaming disconnects), grants `MANAGE_EXTERNAL_STORAGE`, pushes the staged `/sdcard/koreader` tree, and ART-compiles KOReader (`speed-profile`).

<p><img src=".github/assets/section-notes.png" alt="06 Notes" width="100%"></p>

- **No `Project: Title`:** Simple UI v3+ replaces `Project: Title` and requires KOReader's built-in `coverbrowser`. Re-running without `-Fresh` preserves your existing `statistics.sqlite3` and backs up prior settings to `/sdcard/koreader/backup_<timestamp>/`.
- **Offline dictionaries:** Not bundled to keep the repo small — grab any language inside KOReader via **Search → Dictionary settings → Download dictionaries**.
- **Dry-run local test:** Pass `-DryRun` (PowerShell) or `--dry-run` (Bash) to download and stage into `_stage/koreader` without touching any connected Android device.
- **Credits & licences:** Template configs and scripts are MIT ([`LICENSE`](LICENSE)). Upstream projects installed at runtime remain under their own licences: [KOReader](https://github.com/koreader/koreader) (AGPL-3.0), [Simple UI](https://github.com/doctorhetfield-cmd/simpleui.koplugin) (MIT), [Bookends](https://github.com/AndyHazz/bookends.koplugin) (GPL-3.0), [Reading Ruler](https://github.com/Syakhisk/readingruler.koplugin) (MIT), [Atkinson Hyperlegible Next](https://github.com/googlefonts/atkinson-hyperlegible-next) · [Source Serif 4](https://github.com/adobe-fonts/source-serif) · [Source Sans 3](https://github.com/adobe-fonts/source-sans) (SIL OFL-1.1).

<p align="center">
  <img src=".github/assets/footer.png" alt="play games · make games" width="100%">
</p>
