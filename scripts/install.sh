#!/usr/bin/env bash
# Replicate the AfroPK KOReader Android setup onto any ADB-connected Android phone or tablet.
# Works on macOS, Linux, and WSL. No personal history or credentials are included.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CACHE_DIR="$REPO_ROOT/_cache"
STAGE_DIR="$REPO_ROOT/_stage/koreader"
USER_AGENT="AfroPK-koreader-android-setup/1.0"

SERIAL=""
ABI=""
SKIP_APK=0
SKIP_FONTS=0
FRESH=0
NO_BACKUP=0
DRY_RUN=0
OPDS_TITLE="My Calibre Library"
OPDS_URL=""
OPDS_USER=""
KOSYNC_URL=""
KOSYNC_USER=""
KOSYNC_DEVICE=""

usage() {
    cat <<'EOF'
Usage: ./scripts/install.sh [options]

Options:
  --serial <id>           Target a specific ADB device serial
  --abi <abi>             Override CPU ABI (arm64-v8a | armeabi-v7a | x86_64)
  --skip-apk              Do not download or install the KOReader APK
  --skip-fonts            Do not download OFL static fonts
  --fresh                 Reset existing KOReader settings, history, and stats DB
  --no-backup             Skip on-device backup before overwriting settings
  --dry-run               Download & stage locally in _stage/koreader without ADB
  --opds-title <name>     Custom OPDS catalog display name (default: My Calibre Library)
  --opds-url <url>        Prepend a custom OPDS catalog URL (password entered on-device)
  --opds-user <user>      Optional OPDS username
  --kosync-url <url>      Configure custom KOSync server URL (password entered on-device)
  --kosync-user <user>    Optional KOSync username
  --kosync-device <name>  Optional KOSync device hostname label
  -h, --help              Show this help
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --serial)        SERIAL="$2"; shift 2 ;;
        --abi)           ABI="$2"; shift 2 ;;
        --skip-apk)      SKIP_APK=1; shift ;;
        --skip-fonts)    SKIP_FONTS=1; shift ;;
        --fresh)         FRESH=1; shift ;;
        --no-backup)     NO_BACKUP=1; shift ;;
        --dry-run)       DRY_RUN=1; shift ;;
        --opds-title)    OPDS_TITLE="$2"; shift 2 ;;
        --opds-url)      OPDS_URL="$2"; shift 2 ;;
        --opds-user)     OPDS_USER="$2"; shift 2 ;;
        --kosync-url)    KOSYNC_URL="$2"; shift 2 ;;
        --kosync-user)   KOSYNC_USER="$2"; shift 2 ;;
        --kosync-device) KOSYNC_DEVICE="$2"; shift 2 ;;
        -h|--help)       usage; exit 0 ;;
        *)               echo "Unknown option: $1" >&2; usage; exit 2 ;;
    esac
done

step() { printf '\n==> %s\n' "$1"; }
ok()   { printf '    [ok] %s\n' "$1"; }
warn() { printf '    [!]  %s\n' "$1"; }

need_cmd() {
    command -v "$1" >/dev/null 2>&1 || { echo "Missing required tool: $1" >&2; exit 1; }
}

need_cmd curl
need_cmd python3
need_cmd unzip

gh_api() {
    local url="$1"
    if [[ -n "${GITHUB_TOKEN:-}" ]]; then
        curl -fsSL -H "User-Agent: $USER_AGENT" -H "Authorization: Bearer $GITHUB_TOKEN" "$url"
    else
        curl -fsSL -H "User-Agent: $USER_AGENT" "$url"
    fi
}

download_cached() {
    local url="$1" out="$2"
    if [[ -s "$out" ]]; then
        ok "Using cached $(basename "$out")"
        return
    fi
    mkdir -p "$(dirname "$out")"
    printf '    Downloading %s...\n' "$(basename "$out")"
    curl -fsSL -A "$USER_AGENT" -o "$out" "$url"
}

find_release_asset() {
    local repo="$1" pattern="$2"
    gh_api "https://api.github.com/repos/$repo/releases/latest" | python3 -c '
import json, re, sys
pat = re.compile(sys.argv[1])
data = json.load(sys.stdin)
tag = data.get("tag_name", "latest")
for a in data.get("assets", []):
    if pat.search(a["name"]):
        print(tag + "\t" + a["name"] + "\t" + a["browser_download_url"])
        sys.exit(0)
sys.exit(1)
' "$pattern"
}

extract_koplugin() {
    local zip_path="$1" folder_name="$2" dest_plugins="$3"
    local tmp="$CACHE_DIR/_extract_$folder_name"
    rm -rf "$tmp"
    mkdir -p "$tmp"
    unzip -q "$zip_path" -d "$tmp"
    local meta
    meta="$(find "$tmp" -name "_meta.lua" -type f | head -n 1)"
    if [[ -z "$meta" ]]; then
        echo "Could not find _meta.lua in $zip_path" >&2
        exit 1
    fi
    local src_dir
    src_dir="$(dirname "$meta")"
    rm -rf "$dest_plugins/$folder_name"
    cp -R "$src_dir" "$dest_plugins/$folder_name"
    find "$dest_plugins/$folder_name" -name ".DS_Store" -delete 2>/dev/null || true
    rm -rf "$tmp"
    ok "Staged plugin $folder_name"
}

ensure_adb_online() {
    local s="$1" i st
    for i in 1 2 3 4 5; do
        st="$(adb -s "$s" get-state 2>/dev/null || true)"
        [[ "$st" == "device" ]] && return 0
        adb reconnect offline >/dev/null 2>&1 || true
        sleep 2
    done
    echo "ADB device '$s' is not online (check USB cable / unlock screen)." >&2
    exit 1
}

resolve_adb_device() {
    need_cmd adb
    adb start-server >/dev/null
    if adb devices | grep -qE $'\toffline$'; then
        adb reconnect offline >/dev/null 2>&1 || true
        sleep 2
    fi
    if [[ -n "$SERIAL" ]]; then
        ensure_adb_online "$SERIAL"
        return
    fi
    local devs=()
    local line
    while IFS= read -r line; do
        [[ -n "$line" ]] && devs+=("$line")
    done < <(adb devices | awk '$2=="device"{print $1}')
    if [[ ${#devs[@]} -eq 0 ]]; then
        echo "No online ADB device detected. Enable USB Debugging and authorize this computer." >&2
        exit 1
    fi
    if [[ ${#devs[@]} -gt 1 ]]; then
        echo "Multiple ADB devices detected (${devs[*]}). Re-run with --serial <id>." >&2
        exit 1
    fi
    SERIAL="${devs[0]}"
}

# --- 1. Detect device & ABI ---
DEVICE_MODEL="Android"
if [[ "$DRY_RUN" -eq 0 ]]; then
    step "Detecting ADB device"
    resolve_adb_device
    DEVICE_MODEL="$(adb -s "$SERIAL" shell getprop ro.product.model | tr -d '\r')"
    ANDROID_VER="$(adb -s "$SERIAL" shell getprop ro.build.version.release | tr -d '\r')"
    if [[ -z "$ABI" ]]; then
        ABI="$(adb -s "$SERIAL" shell getprop ro.product.cpu.abi | tr -d '\r')"
    fi
    ok "Target: $DEVICE_MODEL (serial=$SERIAL, Android $ANDROID_VER, ABI=$ABI)"
else
    step "Dry-run mode (local staging only, no ADB changes)"
    [[ -z "$ABI" ]] && ABI="arm64-v8a"
    ok "Simulated ABI=$ABI"
fi

case "$ABI" in
    arm64*)   APK_PATTERN='^koreader-android-arm64-.*\.apk$' ;;
    armeabi*) APK_PATTERN='^koreader-android-arm-.*\.apk$' ;;
    x86*)     APK_PATTERN='^koreader-android-x86-.*\.apk$' ;;
    *)        APK_PATTERN='^koreader-android-arm64-.*\.apk$' ;;
esac

# --- 2. Download upstream releases ---
mkdir -p "$CACHE_DIR"
rm -rf "$STAGE_DIR"
mkdir -p "$STAGE_DIR/plugins" "$STAGE_DIR/icons" "$STAGE_DIR/fonts" "$STAGE_DIR/settings" "$STAGE_DIR/patches"

APK_LOCAL=""
if [[ "$SKIP_APK" -eq 0 ]]; then
    step "Fetching latest KOReader Android APK ($ABI)"
    IFS=$'\t' read -r _ko_tag _ko_name _ko_url < <(find_release_asset "koreader/koreader" "$APK_PATTERN")
    APK_LOCAL="$CACHE_DIR/$_ko_name"
    download_cached "$_ko_url" "$APK_LOCAL"
fi

step "Fetching latest plugins (Simple UI, Bookends, Reading Ruler)"
for spec in \
    'doctorhetfield-cmd/simpleui.koplugin|simpleui\.koplugin\.zip$|simpleui.koplugin' \
    'AndyHazz/bookends.koplugin|bookends\.koplugin.*\.zip$|bookends.koplugin' \
    'Syakhisk/readingruler.koplugin|readingruler\.koplugin\.zip$|readingruler.koplugin'
do
    IFS='|' read -r p_repo p_pat p_dir <<< "$spec"
    IFS=$'\t' read -r p_tag p_name p_url < <(find_release_asset "$p_repo" "$p_pat")
    p_zip="$CACHE_DIR/${p_dir}-${p_tag}-${p_name}"
    download_cached "$p_url" "$p_zip"
    extract_koplugin "$p_zip" "$p_dir" "$STAGE_DIR/plugins"
done

if [[ "$SKIP_FONTS" -eq 0 ]]; then
    step "Fetching official OFL static fonts (Atkinson Hyperlegible Next, Source Sans 3, Source Serif 4)"
    mkdir -p "$CACHE_DIR/fonts"
    gh_api "https://api.github.com/repos/googlefonts/atkinson-hyperlegible-next/contents/fonts/ttf" | python3 -c '
import json, sys
want = {
    "AtkinsonHyperlegibleNext-Regular.ttf", "AtkinsonHyperlegibleNext-Italic.ttf",
    "AtkinsonHyperlegibleNext-Medium.ttf", "AtkinsonHyperlegibleNext-MediumItalic.ttf",
    "AtkinsonHyperlegibleNext-SemiBold.ttf", "AtkinsonHyperlegibleNext-SemiBoldItalic.ttf",
    "AtkinsonHyperlegibleNext-Bold.ttf", "AtkinsonHyperlegibleNext-BoldItalic.ttf",
}
for f in json.load(sys.stdin):
    if f["name"] in want:
        print(f["name"] + "\t" + f["download_url"])
' | while IFS=$'\t' read -r fname furl; do
        download_cached "$furl" "$CACHE_DIR/fonts/$fname"
        cp "$CACHE_DIR/fonts/$fname" "$STAGE_DIR/fonts/$fname"
    done

    IFS=$'\t' read -r _ss3_tag _ss3_name _ss3_url < <(find_release_asset "adobe-fonts/source-sans" '^TTF-source-sans-.*\.zip$')
    download_cached "$_ss3_url" "$CACHE_DIR/$_ss3_name"
    rm -rf "$CACHE_DIR/_ss3" && mkdir -p "$CACHE_DIR/_ss3"
    unzip -q "$CACHE_DIR/$_ss3_name" -d "$CACHE_DIR/_ss3"
    python3 - "$CACHE_DIR/_ss3" "$STAGE_DIR/fonts" '^SourceSans3-(Regular|It|Semibold|SemiboldIt|Bold|BoldIt)\.ttf$' <<'PY'
import pathlib, re, shutil, sys
src, dst, pat = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2]), re.compile(sys.argv[3])
for f in src.rglob("*.ttf"):
    if pat.match(f.name):
        shutil.copy2(f, dst / f.name)
PY
    rm -rf "$CACHE_DIR/_ss3"

    IFS=$'\t' read -r _sf4_tag _sf4_name _sf4_url < <(find_release_asset "adobe-fonts/source-serif" '^source-serif-.*_Desktop\.zip$')
    download_cached "$_sf4_url" "$CACHE_DIR/$_sf4_name"
    rm -rf "$CACHE_DIR/_sf4" && mkdir -p "$CACHE_DIR/_sf4"
    unzip -q "$CACHE_DIR/$_sf4_name" -d "$CACHE_DIR/_sf4"
    python3 - "$CACHE_DIR/_sf4" "$STAGE_DIR/fonts" '^SourceSerif4-(Regular|It|Semibold|SemiboldIt|Bold|BoldIt)\.ttf$' <<'PY'
import pathlib, re, shutil, sys
src, dst, pat = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2]), re.compile(sys.argv[3])
for f in src.rglob("*.ttf"):
    if pat.match(f.name):
        shutil.copy2(f, dst / f.name)
PY
    rm -rf "$CACHE_DIR/_sf4"

    ok "Staged $(find "$STAGE_DIR/fonts" -maxdepth 1 -type f | wc -l | tr -d ' ') static TTF fonts"
fi

# --- 3. Stage sanitized config, icons, optional OPDS/KOSync, and empty stats DB ---
step "Staging template configs and custom icons"
cp "$REPO_ROOT/config/settings.reader.lua" "$STAGE_DIR/settings.reader.lua"
cp -R "$REPO_ROOT/config/settings/." "$STAGE_DIR/settings/"
rm -f "$STAGE_DIR/settings/kosync.lua.example"
cp "$REPO_ROOT/icons/"* "$STAGE_DIR/icons/"

if [[ -n "$OPDS_URL" ]]; then
    python3 - "$STAGE_DIR/settings/opds.lua" "$OPDS_TITLE" "$OPDS_URL" "$OPDS_USER" <<'PY'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
title, url, user = sys.argv[2], sys.argv[3], sys.argv[4]
esc = lambda s: s.replace("\\", "\\\\").replace('"', '\\"')
txt = p.read_text(encoding="utf-8").replace("\r\n", "\n")
for i in range(20, 0, -1):
    txt = txt.replace(f"        [{i}] = {{", f"        [{i+1}] = {{")
entry = f'        [1] = {{\n            ["title"] = "{esc(title)}",\n            ["url"] = "{esc(url)}",\n'
if user:
    entry += f'            ["username"] = "{esc(user)}",\n'
entry += "        },\n"
txt = txt.replace('    ["servers"] = {\n', '    ["servers"] = {\n' + entry, 1)
p.write_text(txt, encoding="utf-8", newline="\n")
PY
    ok "Prepended custom OPDS server '$OPDS_TITLE' ($OPDS_URL) -- enter password on-device"
fi

if [[ -n "$KOSYNC_URL" ]]; then
    HOST_LABEL="${KOSYNC_DEVICE:-$DEVICE_MODEL}"
    python3 - "$STAGE_DIR/settings/kosync.lua" "$KOSYNC_URL" "$KOSYNC_USER" "$HOST_LABEL" <<'PY'
import pathlib, sys
p = pathlib.Path(sys.argv[1])
url, user, host = sys.argv[2], sys.argv[3], sys.argv[4]
esc = lambda s: s.replace("\\", "\\\\").replace('"', '\\"')
user_line = f'        ["username"] = "{esc(user)}",\n' if user else ""
body = f"""-- /storage/emulated/0/koreader/settings/kosync.lua
return {{
    ["settings"] = {{
        ["auto_sync"] = true,
        ["checksum_method"] = 0,
        ["custom_server"] = "{esc(url)}",
        ["kosync_hostname"] = "{esc(host)}",
        ["send_metadata"] = false,
        ["sync_backward"] = 1,
        ["sync_forward"] = 1,
{user_line}    }},
}}
"""
p.write_text(body, encoding="utf-8", newline="\n")
PY
    ok "Configured KOSync server ($KOSYNC_URL) -- log in on-device to enter password"
fi

python3 "$REPO_ROOT/scripts/init_empty_stats_db.py" "$STAGE_DIR/settings/statistics.sqlite3"

ok "Staged bundle ready at $STAGE_DIR"
if [[ "$DRY_RUN" -eq 1 ]]; then
    printf '\nDry-run complete. Inspect %s to verify staged files.\n' "$STAGE_DIR"
    exit 0
fi

# --- 4. Non-streamed APK install ---
if [[ "$SKIP_APK" -eq 0 ]]; then
    step "Installing KOReader APK via non-streamed pm install"
    ensure_adb_online "$SERIAL"
    adb -s "$SERIAL" push "$APK_LOCAL" /data/local/tmp/koreader.apk
    printf '    If Google Play Protect prompts on screen, tap "More details -> Install anyway".\n'
    set +e
    adb -s "$SERIAL" shell pm install -r /data/local/tmp/koreader.apk
    rc=$?
    set -e
    adb -s "$SERIAL" shell rm -f /data/local/tmp/koreader.apk >/dev/null 2>&1 || true
    if [[ $rc -ne 0 ]]; then
        echo "pm install failed (exit $rc). Unlock device, approve Play Protect if shown, and re-run." >&2
        exit "$rc"
    fi
    ok "Installed KOReader APK"
fi

# --- 5. Grant storage permissions ---
step "Granting Android storage access (MANAGE_EXTERNAL_STORAGE)"
ensure_adb_online "$SERIAL"
adb -s "$SERIAL" shell appops set org.koreader.launcher MANAGE_EXTERNAL_STORAGE allow
adb -s "$SERIAL" shell pm grant org.koreader.launcher android.permission.READ_EXTERNAL_STORAGE >/dev/null 2>&1 || true
adb -s "$SERIAL" shell pm grant org.koreader.launcher android.permission.WRITE_EXTERNAL_STORAGE >/dev/null 2>&1 || true
ok "$(adb -s "$SERIAL" shell appops get org.koreader.launcher MANAGE_EXTERNAL_STORAGE | tr -d '\r')"

# --- 6. Backup / prepare device storage & push bundle ---
step "Pushing KOReader bundle to /sdcard/koreader"
ensure_adb_online "$SERIAL"
adb -s "$SERIAL" shell am force-stop org.koreader.launcher

if [[ "$NO_BACKUP" -eq 0 ]]; then
    TS="$(date +%Y%m%d_%H%M%S)"
    adb -s "$SERIAL" shell "if [ -f /sdcard/koreader/settings.reader.lua ]; then mkdir -p /sdcard/koreader/backup_$TS && cp -a /sdcard/koreader/settings.reader.lua /sdcard/koreader/settings /sdcard/koreader/backup_$TS/ 2>/dev/null; echo BACKED_UP_$TS; fi"
fi

if [[ "$FRESH" -eq 1 ]]; then
    adb -s "$SERIAL" shell "rm -rf /sdcard/koreader/plugins/projecttitle.koplugin /sdcard/koreader/plugins/readest.koplugin /sdcard/koreader/patches/2-* /sdcard/koreader/patches/20-* /sdcard/koreader/settings/simpleui /sdcard/koreader/settings/statistics.sqlite3* /sdcard/koreader/settings/cloudstorage.lua* /sdcard/koreader/settings/bookinfo_cache.sqlite3* /sdcard/koreader/history.lua* /sdcard/koreader/crash.log /sdcard/koreader/cache/*"
else
    HAS_STATS="$(adb -s "$SERIAL" shell '[ -s /sdcard/koreader/settings/statistics.sqlite3 ] && echo YES || echo NO' | tr -d '\r')"
    if [[ "$HAS_STATS" == "YES" ]]; then
        rm -f "$STAGE_DIR/settings/statistics.sqlite3"
        ok "Preserving existing device statistics.sqlite3 (pass --fresh to reset)"
    fi
    adb -s "$SERIAL" shell "rm -rf /sdcard/koreader/plugins/projecttitle.koplugin /sdcard/koreader/settings/simpleui /sdcard/koreader/crash.log"
fi

adb -s "$SERIAL" shell "mkdir -p /sdcard/Books /sdcard/koreader/plugins /sdcard/koreader/icons /sdcard/koreader/fonts /sdcard/koreader/settings /sdcard/koreader/patches"
adb -s "$SERIAL" push "$STAGE_DIR/." /sdcard/koreader/

# --- 7. ART compile & verify ---
step "ART-compiling KOReader and verifying installation"
ensure_adb_online "$SERIAL"
adb -s "$SERIAL" shell cmd package compile -m speed-profile -f org.koreader.launcher >/dev/null
adb -s "$SERIAL" shell "echo 'Plugins:'; ls -1 /sdcard/koreader/plugins; echo -n 'Fonts: '; ls -1 /sdcard/koreader/fonts | wc -l; echo -n 'Icons: '; ls -1 /sdcard/koreader/icons | wc -l"

printf '\nDone! Unlock your Android device and open KOReader.\n'
printf 'Optional next steps on-device:\n'
printf '  1. Drop EPUB/PDF books into /sdcard/Books (or download via OPDS).\n'
printf '  2. Offline dictionary: Search -> Dictionary settings -> Download dictionaries.\n'
[[ -n "$OPDS_URL" ]]   && printf '  3. OPDS: long-press "%s" -> Edit -> enter your password.\n' "$OPDS_TITLE"
[[ -n "$KOSYNC_URL" ]] && printf '  4. KOSync: Tools -> Progress sync -> Register / Login -> enter your password.\n'
