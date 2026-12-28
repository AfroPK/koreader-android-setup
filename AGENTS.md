# Agent Playbook — Replicating This KOReader Android Setup

This document is for AI coding agents (Antigravity, Claude Code, Codex, Pi, Hermes, etc.) asked to deploy this template onto a connected Android phone or tablet over ADB.

## Fast Path

1. Verify an Android device is connected and online (`adb devices -l`). If the status is `offline`, run `adb reconnect offline` (or `adb kill-server && adb start-server`).
2. Run the platform installer from the repo root:
   - **Windows PowerShell:** `.\scripts\install.ps1` (add `-Fresh` for a brand-new / friend's device, or `-Serial <id>` when multiple devices are connected)
   - **macOS / Linux / WSL:** `bash scripts/install.sh` (add `--fresh` / `--serial <id>`)
3. If the user wants their own OPDS catalog or KOSync server pre-filled (username + URL only — **never accept, log, or commit passwords**):
   - PowerShell: `-OpdsTitle "My Library" -OpdsUrl "https://..." -OpdsUser "<user>" -KosyncUrl "https://..." -KosyncUser "<user>"`
   - Bash: `--opds-title "My Library" --opds-url "https://..." --opds-user "<user>" --kosync-url "https://..." --kosync-user "<user>"`

## Critical Android & KOReader Gotchas (Already Handled by the Scripts)

1. **Simple UI v3+ vs Project: Title:** Simple UI `v3.x` explicitly conflicts with `projecttitle.koplugin` and legacy Project: Title patches. Keep built-in `coverbrowser` enabled (`plugins_disabled` must **not** disable `coverbrowser`) and never install `projecttitle.koplugin` alongside Simple UI v3.
2. **Pre-initializing `statistics.sqlite3` (schema `20221111`):** On a fresh device with Simple UI enabled, Simple UI's `stats_ledger` can open `statistics.sqlite3` before `statistics.koplugin` initializes it, leaving an empty 0-schema SQLite file that triggers `"Cannot open database... Do you want to create an empty database?"` and `no such table: page_stat`. Always generate a clean empty `20221111` database using `scripts/init_empty_stats_db.py` when deploying fresh.
3. **Skip redundant Simple UI onboarding:** `config/settings.reader.lua` sets `["simpleui_onboarding_done"] = true` (migrated into `settings/simpleui/sui_settings.lua` on first launch) and `["quickstart_shown_version"] = 202607000000` so KOReader opens directly to the pre-configured dark Simple UI Home Screen.
4. **Never share `device_id` across devices:** `config/settings.reader.lua` intentionally omits `device_id` so each Android device generates its own unique ID on first launch. Sharing a `device_id` breaks KOSync between devices.
5. **Samsung / Android 15–17 streamed-install drops:** `adb install` streamed installs frequently drop USB connections on Samsung devices. Always push the APK to `/data/local/tmp/koreader.apk` first, run `adb shell pm install -r /data/local/tmp/koreader.apk`, then delete `/data/local/tmp/koreader.apk`.
6. **Google Play Protect dialog:** If `pm install` hangs for >15 seconds, check `adb shell dumpsys window | grep -E 'mCurrentFocus|mFocusedApp'`. If `PlayProtectDialogsActivity` is focused, **do not attempt to bypass it** — ask the user to unlock the device and tap **More details → Install anyway**.
7. **Android 11–17 storage access:** Always run `adb shell appops set org.koreader.launcher MANAGE_EXTERNAL_STORAGE allow` so KOReader can read `/sdcard/koreader` and `/sdcard/Books` without a manual permission prompt.
8. **Static TTF fonts, not variable fonts:** KOReader's CREngine needs **static** TTF weights (Regular, Italic, Medium, SemiBold, Bold) rather than variable `[wght]` TTFs for reliable bold/weight rendering. The installers download official static TTFs directly from `googlefonts/atkinson-hyperlegible-next`, `adobe-fonts/source-sans`, and `adobe-fonts/source-serif`.
9. **Privacy & secrets boundary:** Never commit, print, or copy another device's `cloudstorage.lua`, `kosync.lua` `userkey`, `opds.lua` passwords, `statistics.sqlite3` rows, `history.lua`, or `readest_sync` tokens into this repo or onto another person's device.

## Post-Install Verification Checklist

Run after install (while the device screen is unlocked):

```bash
adb shell "pidof org.koreader.launcher; ls -1 /sdcard/koreader/plugins; ls -1 /sdcard/koreader/fonts | wc -l; ls -1 /sdcard/koreader/icons | wc -l; appops get org.koreader.launcher MANAGE_EXTERNAL_STORAGE"
adb shell "test -f /sdcard/koreader/crash.log && tail -n 30 /sdcard/koreader/crash.log || echo 'NO crash.log'"
```

Expected:
- `plugins`: `bookends.koplugin`, `readingruler.koplugin`, `simpleui.koplugin`
- `fonts`: `20` static TTF files (`AtkinsonHyperlegibleNext-*`, `SourceSans3-*`, `SourceSerif4-*`)
- `icons`: `104` SVG files
- `MANAGE_EXTERNAL_STORAGE: allow`
- `NO crash.log` (and zero errors in `logcat -d -s KOReader:V AndroidRuntime:E`)
