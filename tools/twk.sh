#!/bin/bash

# Cinnamon/Linux tweaks (fzf picker). Reruns are idempotent: they fix missing or
# wrong values but do not reset unrelated user settings.

# Resolve the checkout through /usr/local/bin symlinks, even after sudo resets the environment.
script_path=$(realpath -- "${BASH_SOURCE[0]}") || exit 1
MINT_CONFIG_PATH=$(dirname -- "$(dirname -- "$script_path")") || exit 1
source "$MINT_CONFIG_PATH/helpers/colors-nord.sh" || exit 1
source "$MINT_CONFIG_PATH/helpers/printer.sh" || exit 1
source "$MINT_CONFIG_PATH/helpers/dep-checker.sh" || exit 1

missing_deps=$(_test_dependencies fzf gsettings dconf python3 curl jq apt-get dpkg-query) || {
    for dep in $missing_deps; do
        printfc "$NORD_RED" "Missing dependency: %s" "$dep"
    done
    exit 1
}

TWEAKS_DIR="$MINT_CONFIG_PATH"

TWK_GRUB_THEME_NAME="nord"
TWK_GRUB_THEME_SRC="$TWEAKS_DIR/data/grub/themes/$TWK_GRUB_THEME_NAME"
TWK_GRUB_THEME_DEST="/boot/grub/themes/$TWK_GRUB_THEME_NAME"
TWK_GRUB_THEME_TXT="$TWK_GRUB_THEME_DEST/theme.txt"
TWK_GRUB_DEFAULT="/etc/default/grub"

_twk_confirm() {
    local prompt="$1" reply
    printfc -n "$NORD_YELLOW" "%s [Y/n]: " "$prompt"
    read -r reply
    [[ -z "$reply" || "$reply" =~ ^[Yy]([Ee][Ss])?$ ]]
}

_twk_install_pkg() {
    local pkg="$1"
    if _twk_installed "$pkg" &>/dev/null; then
        printfc "$NORD_SNOW_1" "Already installed: %s" "$pkg"
        return 0
    fi
    printfc "$NORD_YELLOW" "Installing %s..." "$pkg"
    if sudo apt-get install -y "$pkg"; then
        printfc "$NORD_GREEN" "Installed: %s" "$pkg"
    else
        printfc "$NORD_RED" "Failed to install: %s" "$pkg"
        return 1
    fi
}

_twk_installed() {
    [[ $(dpkg-query -W -f='${db:Status-Status}' "$1" 2>/dev/null) == installed ]]
}

_twk_tmpdir() {
    local dir="${TMPDIR:-/tmp}"
    [[ -d "$dir" ]] || dir=/tmp
    printf '%s\n' "$dir"
}

_twk_install_spice() {
    # Install a Cinnamon spice from the Linux Mint store only when missing.
    local kind="$1" uuid="$2"
    local dest="$HOME/.local/share/cinnamon/${kind}s/$uuid"
    local system_dest="/usr/share/cinnamon/${kind}s/$uuid"
    if [[ -d "$dest" || -d "$system_dest" ]]; then
        printfc "$NORD_SNOW_1" "Spice already present: %s" "$uuid"
        return 0
    fi
    local tmp zipdir
    tmp="$(mktemp -d "$(_twk_tmpdir)/twk-spice.XXXXXX")" || {
        printfc "$NORD_RED" "Failed to create temp dir for spice: %s" "$uuid"
        return 1
    }
    zipdir="$tmp/$uuid"
    printfc "$NORD_YELLOW" "Downloading spice: %s" "$uuid"
    if ! curl -fsSL "https://cinnamon-spices.linuxmint.com/files/${kind}s/${uuid}.zip" -o "$tmp/$uuid.zip"; then
        printfc "$NORD_RED" "Failed to download spice: %s" "$uuid"
        rm -rf "$tmp"
        return 1
    fi
    if ! python3 -m zipfile -e "$tmp/$uuid.zip" "$tmp" >/dev/null 2>&1; then
        printfc "$NORD_RED" "Failed to extract spice: %s" "$uuid"
        rm -rf "$tmp"
        return 1
    fi
    # zip usually contains <uuid>/...
    if [[ ! -d "$zipdir" ]]; then
        zipdir="$(find "$tmp" -mindepth 1 -maxdepth 1 -type d | head -n1)"
    fi
    if [[ -z "$zipdir" || ! -d "$zipdir" ]]; then
        printfc "$NORD_RED" "Spice archive had no directory: %s" "$uuid"
        rm -rf "$tmp"
        return 1
    fi
    if [[ -f "$zipdir/metadata.json" ]] && mkdir -p "$(dirname "$dest")" && cp -R "$zipdir" "$dest"; then
        printfc "$NORD_GREEN" "Installed spice: %s" "$uuid"
        rm -rf "$tmp"
        return 0
    fi
    printfc "$NORD_RED" "Failed to install spice: %s" "$uuid"
    rm -rf "$tmp"
    return 1
}

_twk_ensure_gsetting() {
    local schema="$1" key="$2" want="$3"
    local current
    current="$(gsettings get "$schema" "$key" 2>/dev/null)" || {
        printfc "$NORD_RED" "Missing gsetting: %s %s" "$schema" "$key"
        return 1
    }
    if [[ "$current" == "$want" ]]; then
        printfc "$NORD_SNOW_1" "Already set: %s %s" "$schema" "$key"
        return 0
    fi
    if gsettings set "$schema" "$key" "$want"; then
        printfc "$NORD_GREEN" "Set: %s %s" "$schema" "$key"
    else
        printfc "$NORD_RED" "Failed to set: %s %s" "$schema" "$key"
        return 1
    fi
}

_twk_register_wallpaper_folder() {
    local wallpaper_dir="$1"
    python3 - "$wallpaper_dir" <<'PY2'
import os, pathlib, sys

folder = str(pathlib.Path(sys.argv[1]).resolve())
config_home = os.environ.get("XDG_CONFIG_HOME", os.path.expanduser("~/.config"))
new_path = pathlib.Path(config_home) / "cinnamon" / "backgrounds" / "user-folders.lst"
old_path = pathlib.Path.home() / ".cinnamon" / "backgrounds" / "user-folders.lst"
path = new_path if new_path.exists() or not old_path.exists() else old_path
path.parent.mkdir(parents=True, exist_ok=True)
folders = path.read_text(encoding="utf-8").splitlines() if path.exists() else []
if folder not in folders:
    folders.append(folder)
    path.write_text("".join(item + "\n" for item in folders), encoding="utf-8")
PY2
    local rc=$?
    if [[ $rc -eq 0 ]]; then
        printfc "$NORD_GREEN" "Registered wallpaper folder with Cinnamon: %s" "$wallpaper_dir"
    else
        printfc "$NORD_RED" "Could not register wallpaper folder with Cinnamon: %s" "$wallpaper_dir"
        return 1
    fi
}

_twk_set_native_cinnamon_slideshow() {
    local wallpaper_dir="$1"
    python3 - "$wallpaper_dir" <<'PY2'
import pathlib, sys

try:
    import gi
    sys.path.insert(0, "/usr/share/cinnamon/cinnamon-settings")
    import config
    config.add_private_typelib_path()
    gi.require_version("CinnamonBg", "1.0")
    from gi.repository import CinnamonBg, GLib
except (ImportError, ValueError):
    raise SystemExit(2)  # Older Cinnamon: use its GSettings slideshow keys.

folder = str(pathlib.Path(sys.argv[1]).resolve())
source = "directory://" + folder
bg_list = CinnamonBg.List.new()
loop = GLib.MainLoop()
result = {"done": False}

def configure_when_ready():
    if bg_list.get_n_items() == 0:
        return True
    count = 0
    for item in bg_list:
        item.props.slideshow_source = source
        item.props.slideshow = True
        if item.props.picture_options == "none":
            item.props.picture_options = "zoom"
        count += 1
    bg_list.save()
    result["done"] = True
    print(f"Enabled Cinnamon slideshow for {count} monitor(s): {source}")
    loop.quit()
    return False

def timeout():
    if not result["done"]:
        print("Cinnamon background list did not become ready", file=sys.stderr)
        loop.quit()
    return False

GLib.timeout_add(100, configure_when_ready)
GLib.timeout_add_seconds(15, timeout)
loop.run()
raise SystemExit(0 if result["done"] else 1)
PY2
    return $?
}

_twk_resolve_spice_instance() {
    # Print the instance id used for a uuid in the current enabled-applets list.
    # Falls back to the provided default. Never prints an empty string.
    local uuid="$1" default_id="$2" current id
    current="$(gsettings get org.cinnamon enabled-applets 2>/dev/null)" || { printf '%s\n' "$default_id"; return 0; }
    id="$(python3 - "$uuid" "$default_id" "$current" <<'PY2'
import ast, sys
uuid, default, raw = sys.argv[1], sys.argv[2], sys.argv[3]
try:
    entries = ast.literal_eval(raw)
except Exception:
    print(default)
    raise SystemExit
for e in entries:
    parts = str(e).split(':')
    if len(parts) >= 5 and ':'.join(parts[3:-1]) == uuid:
        inst = parts[-1].strip()
        if inst:
            print(inst)
            raise SystemExit
print(default)
PY2
)" || id="$default_id"
    [[ -n "$id" ]] || id="$default_id"
    printf '%s\n' "$id"
}

_twk_cinnamon_layout() {
    # Desired layout captured from this machine. Instance IDs are kept stable so
    # copied spice config filenames match. On rerun we preserve existing instance
    # IDs for applets already present and only fill missing slots.
    cat <<'EOF'
panel1:left:1:separator@cinnamon.org:1
panel1:right:23:systray@cinnamon.org:3
panel1:right:24:xapp-status@cinnamon.org:4
panel1:right:25:notifications@cinnamon.org:5
panel1:right:26:printers@cinnamon.org:6
panel1:right:27:keyboard@cinnamon.org:8
panel1:right:29:network@cinnamon.org:10
panel1:right:30:sound@cinnamon.org:11
panel1:right:31:power@cinnamon.org:12
panel1:right:32:calendar@cinnamon.org:13
panel1:right:34:cornerbar@cinnamon.org:14
panel1:right:22:slideshow@cinnamon.org:15
panel1:left:0:Cinnamenu@json:16
panel1:right:21:color-picker@fmete:17
panel1:right:33:system-controls@rcalixte:18
panel1:right:20:force-quit@cinnamon.org:19
panel1:right:19:AlwaysOn@krivetochka:20
panel1:right:18:envycontrol@zamszowy:21
panel1:right:8:betterlock:33
panel1:left:2:grouped-window-list@cinnamon.org:41
EOF
}

_twk_apply_cinnamon_layout() {
    local desired current
    desired="$(_twk_cinnamon_layout)"
    if ! command -v envycontrol >/dev/null; then
        desired="$(grep -v envycontrol@ <<< "$desired")"
    fi
    if [[ ! -d "$HOME/.local/share/cinnamon/applets/Cinnamenu@json" && ! -d /usr/share/cinnamon/applets/Cinnamenu@json ]]; then
        desired="${desired/Cinnamenu@json/menu@cinnamon.org}"
    fi
    current="$(gsettings get org.cinnamon enabled-applets 2>/dev/null)" || {
        printfc "$NORD_RED" "Could not read org.cinnamon enabled-applets"
        return 1
    }

    local new_list
    new_list="$(python3 - "$desired" "$current" <<'PY'
import ast, sys

desired_raw = sys.argv[1].strip().splitlines()
try:
    current = ast.literal_eval(sys.argv[2])
except Exception:
    current = []

# map uuid -> existing instance id (keep user's instance where possible)
existing = {}
for entry in current:
    parts = entry.split(':')
    if len(parts) >= 5:
        uuid = ':'.join(parts[3:-1])
        existing.setdefault(uuid, parts[-1])

out = []
used = set()
for line in desired_raw:
    line = line.strip()
    if not line:
        continue
    parts = line.split(':')
    panel, zone, pos = parts[0], parts[1], parts[2]
    inst = parts[-1]
    uuid = ':'.join(parts[3:-1])
    # keep existing instance id for this uuid so its config file is preserved
    if uuid in existing and existing[uuid] not in used:
        inst = existing[uuid]
    # avoid accidental duplicate ids
    if inst in used:
        # pick a free numeric id
        n = 100
        while str(n) in used:
            n += 1
        inst = str(n)
    used.add(inst)
    out.append(f"{panel}:{zone}:{pos}:{uuid}:{inst}")

# gsettings expects single-quoted strings
def gvariant_str_list(items):
    def esc(s):
        return "'" + s.replace("'", "\\'") + "'"
    return '[' + ', '.join(esc(x) for x in items) + ']'

print(gvariant_str_list(out))
PY
)" || { printfc "$NORD_RED" "Failed to build applet layout"; return 1; }

    if [[ "$current" == "$new_list" ]]; then
        printfc "$NORD_SNOW_1" "Already set: panel applet layout"
        return 0
    fi
    if gsettings set org.cinnamon enabled-applets "$new_list"; then
        printfc "$NORD_GREEN" "Set: panel applet layout (order/positions/extra applets removed)"
    else
        printfc "$NORD_RED" "Failed to set panel applet layout"
        return 1
    fi
}
_twk_copy_spice_config() {
    # Copy a spice config only when the target instance file is missing. This
    # preserves user customizations on rerun.
    local rel="$1"   # e.g. Cinnamenu@json/16.json
    local src="$TWEAKS_DIR/data/cinnamon/spices/$rel"
    local dest="$HOME/.config/cinnamon/spices/$rel"
    if [[ ! -f "$src" ]]; then
        printfc "$NORD_RED" "Missing bundled spice config: %s" "$rel"
        return 1
    fi
    if [[ -f "$dest" ]]; then
        printfc "$NORD_SNOW_1" "Config exists, keeping user settings: %s" "$rel"
        return 0
    fi
    mkdir -p "$(dirname "$dest")"
    if cp "$src" "$dest"; then
        printfc "$NORD_GREEN" "Installed spice config: %s" "$rel"
    else
        printfc "$NORD_RED" "Failed to install spice config: %s" "$rel"
        return 1
    fi
}

_twk_merge_grouped_window_pins() {
    # Ensure required pins exist in grouped-window-list; keep any other pins and
    # the user's order. Missing required pins are appended. Never removes pins.
    local dest="$1" src="$2"
    local required=(
        "$(if command -v velocitty >/dev/null; then echo org.x.velocitty.desktop; else echo org.gnome.Terminal.desktop; fi)"
        "nemo.desktop"
        "org.x.editor.desktop"
        "org.gnome.Calculator.desktop"
    )

    mkdir -p "$(dirname "$dest")"
    if [[ ! -f "$dest" ]]; then
        if [[ -f "$src" ]] && cp "$src" "$dest"; then
            if ! command -v velocitty >/dev/null; then
                sed -i "s/org.x.velocitty.desktop/org.gnome.Terminal.desktop/g" "$dest"
            fi
            printfc "$NORD_GREEN" "Installed grouped-window-list config: %s" "$(basename "$dest")"
        else
            printfc "$NORD_RED" "Missing grouped-window-list config: %s" "$dest"
            return 1
        fi
    fi

    python3 - "$dest" "${required[@]}" <<'PY2'
import json, sys
path = sys.argv[1]
required = sys.argv[2:]
data = json.load(open(path))
pins = data.get('pinned-apps', {}).get('value')
if not isinstance(pins, list):
    raise SystemExit(2)
changed = False
for app in required:
    if app not in pins:
        pins.append(app)
        changed = True
if changed:
    data['pinned-apps']['value'] = pins
    json.dump(data, open(path, 'w'), indent=4, ensure_ascii=False)
    open(path, 'a').write('\n')
PY2
    local rc=$?
    if [[ $rc -eq 2 ]]; then
        printfc "$NORD_YELLOW" "Skipped grouped-window-list pins: unexpected config shape (kept user config)"
        return 0
    elif [[ $rc -ne 0 ]]; then
        printfc "$NORD_RED" "Failed to update grouped-window-list pins"
        return 1
    fi

    local missing=0 app
    for app in "${required[@]}"; do
        python3 - "$dest" "$app" <<'PY2'
import json, sys
pins = json.load(open(sys.argv[1])).get('pinned-apps', {}).get('value', [])
raise SystemExit(0 if sys.argv[2] in pins else 1)
PY2
        rc=$?; [[ $rc -ne 0 ]] && missing=1
    done
    if [[ $missing -eq 0 ]]; then
        printfc "$NORD_GREEN" "Pinned apps present: terminal, nemo, xed, calculator (kept existing pins)"
    else
        printfc "$NORD_RED" "Failed to verify grouped-window-list pins"
        return 1
    fi
}

_twk_patch_system_controls_hibernate() {
    # The upstream applet exposes Hibernate even on systems where it is not
    # wanted. Remove only the menu item block, leaving the surrounding controls.
    local applet_dir="$HOME/.local/share/cinnamon/applets/system-controls@rcalixte"
    [[ -d "$applet_dir" ]] || {
        printfc "$NORD_YELLOW" "System Controls applet directory not found; skipped Hibernate patch"
        return 1
    }
    python3 - "$applet_dir" <<'PY2'
import pathlib, re, sys

root = pathlib.Path(sys.argv[1])
files = list(root.rglob("applet.js"))
if not files:
    raise SystemExit("No system-controls applet.js found")

pattern = re.compile(
    r"(?m)^([ \t]*)item = new PopupMenu\.PopupIconMenuItem\(_\(\"Hibernate\"\), [^\n]*\n"
    r"\1item\.connect\('activate', Lang\.bind\(this, function \(\) \{\n"
    r"\1    launcher\.spawnv\(\[\"systemctl\", \"hibernate\"\]\);\n"
    r"\1\}\)\);\n"
    r"\1this\.menu\.addMenuItem\(item\);\n"
)
patched = 0
for path in files:
    text = path.read_text(encoding="utf-8")
    updated, count = pattern.subn("", text)
    if count:
        path.write_text(updated, encoding="utf-8")
        patched += count
if patched:
    print(f"Removed Hibernate from system-controls ({patched} applet file(s))")
elif all('_("Hibernate")' not in p.read_text(encoding="utf-8") for p in files):
    print("Hibernate already absent from system-controls")
else:
    raise SystemExit("Found Hibernate entry but could not match its source block")
PY2
    local rc=$?
    if [[ $rc -eq 0 ]]; then
        printfc "$NORD_GREEN" "System Controls Hibernate patch applied"
    else
        printfc "$NORD_RED" "Failed to patch Hibernate from system-controls"
        return 1
    fi
}

_twk_apply_cinnamon_setup() {
    printfc "$NORD_BLUE" "\n>Cinnamon Setup\n"

    # Packages/apps
    _twk_install_pkg xed || true
    for pkg in unfold velocitty; do
        if LC_ALL=C apt-cache policy "$pkg" | grep -Eq "Candidate: [0-9]"; then
            _twk_install_pkg "$pkg" || true
        fi
    done
    _twk_install_pkg gnome-calculator || true
    _twk_install_pkg x11-utils || true
    _twk_install_pkg python3-xlib || true
    _twk_install_pkg switcheroo-control || true

    # Cinnamon's "Run with dedicated GPU" right-click item comes from libxapp,
    # which only lists a second GPU when this system service is running.
    if _twk_installed switcheroo-control &>/dev/null && { ! systemctl is-enabled --quiet switcheroo-control.service || ! systemctl is-active --quiet switcheroo-control.service; }; then
        printfc "$NORD_YELLOW" "Enabling switcheroo-control (Run with dedicated GPU)..."
        if sudo systemctl enable --now switcheroo-control.service; then
            printfc "$NORD_GREEN" "switcheroo-control enabled"
        else
            printfc "$NORD_YELLOW" "Could not enable switcheroo-control"
        fi
    elif _twk_installed switcheroo-control &>/dev/null; then
        printfc "$NORD_SNOW_1" "Already enabled: switcheroo-control"
    fi

    # Required Cinnamon applets (from Linux Mint store) when missing.
    # force-quit/separator/systray/xapp-status/keyboard/network/sound/power/
    # calendar/cornerbar/slideshow/notifications/printers/
    # force-quit/grouped-window-list
    # are stock Cinnamon applets.
    local sp
    for sp in Cinnamenu@json color-picker@fmete system-controls@rcalixte AlwaysOn@krivetochka envycontrol@zamszowy betterlock force-quit@cinnamon.org; do
        if [[ "$sp" == envycontrol@* ]] && ! command -v envycontrol >/dev/null; then continue; fi
        _twk_install_spice applet "$sp" || true
    done
    _twk_patch_system_controls_hibernate || true

    # Panel position + layout (removes extra applets, preserves existing IDs)
    _twk_ensure_gsetting org.cinnamon panels-enabled "['1:0:top']" || true
    _twk_apply_cinnamon_layout || true

    # Applet settings: copy only when the target config file is missing, so user
    # customizations survive reruns. Use the actual instance IDs in the layout.
    local id src dest
    id="$(_twk_resolve_spice_instance Cinnamenu@json 16)"
    src="$TWEAKS_DIR/data/cinnamon/spices/Cinnamenu@json/16.json"
    dest="$HOME/.config/cinnamon/spices/Cinnamenu@json/${id}.json"
    if [[ -n "$id" && ! -e "$dest" ]]; then
        mkdir -p "$(dirname "$dest")"
        jq --arg home "$HOME" 'walk(if . == "$HOME" then $home else . end)' "$src" > "$dest" ||
            { rm -f "$dest"; return 1; }
    fi

    id="$(_twk_resolve_spice_instance calendar@cinnamon.org 13)"
    src="$TWEAKS_DIR/data/cinnamon/spices/calendar@cinnamon.org/13.json"
    dest="$HOME/.config/cinnamon/spices/calendar@cinnamon.org/${id}.json"
    if [[ -z "$id" ]]; then printfc "$NORD_RED" "Could not resolve instance id for calendar@cinnamon.org"; elif [[ -f "$dest" ]]; then printfc "$NORD_SNOW_1" "Config exists, keeping user settings: calendar@cinnamon.org/${id}.json"; else mkdir -p "$(dirname "$dest")" && cp "$src" "$dest" && printfc "$NORD_GREEN" "Installed spice config: calendar@cinnamon.org/${id}.json"; fi

    id="$(_twk_resolve_spice_instance cornerbar@cinnamon.org 14)"
    src="$TWEAKS_DIR/data/cinnamon/spices/cornerbar@cinnamon.org/14.json"
    dest="$HOME/.config/cinnamon/spices/cornerbar@cinnamon.org/${id}.json"
    if [[ -z "$id" ]]; then printfc "$NORD_RED" "Could not resolve instance id for cornerbar@cinnamon.org"; elif [[ -f "$dest" ]]; then printfc "$NORD_SNOW_1" "Config exists, keeping user settings: cornerbar@cinnamon.org/${id}.json"; else mkdir -p "$(dirname "$dest")" && cp "$src" "$dest" && printfc "$NORD_GREEN" "Installed spice config: cornerbar@cinnamon.org/${id}.json"; fi

    id="$(_twk_resolve_spice_instance sound@cinnamon.org 11)"
    src="$TWEAKS_DIR/data/cinnamon/spices/sound@cinnamon.org/sound@cinnamon.org.json"
    for dest in "$HOME/.config/cinnamon/spices/sound@cinnamon.org/${id}.json" "$HOME/.config/cinnamon/spices/sound@cinnamon.org/sound@cinnamon.org.json"; do
        [[ "$(basename "$dest")" == ".json" ]] && continue
        if [[ -f "$dest" ]]; then printfc "$NORD_SNOW_1" "Config exists, keeping user settings: sound@cinnamon.org/$(basename "$dest")"; else mkdir -p "$(dirname "$dest")" && cp "$src" "$dest" && printfc "$NORD_GREEN" "Installed spice config: sound@cinnamon.org/$(basename "$dest")"; fi
    done

    id="$(_twk_resolve_spice_instance printers@cinnamon.org 6)"
    src="$TWEAKS_DIR/data/cinnamon/spices/printers@cinnamon.org/6.json"
    dest="$HOME/.config/cinnamon/spices/printers@cinnamon.org/${id}.json"
    if [[ -z "$id" ]]; then printfc "$NORD_RED" "Could not resolve instance id for printers@cinnamon.org"; elif [[ -f "$dest" ]]; then printfc "$NORD_SNOW_1" "Config exists, keeping user settings: printers@cinnamon.org/${id}.json"; else mkdir -p "$(dirname "$dest")" && cp "$src" "$dest" && printfc "$NORD_GREEN" "Installed spice config: printers@cinnamon.org/${id}.json"; fi

    for rel in \
        "power@cinnamon.org/power@cinnamon.org.json" \
        "notifications@cinnamon.org/notifications@cinnamon.org.json" \
        "network@cinnamon.org/network@cinnamon.org.json" \
        "AlwaysOn@krivetochka/AlwaysOn@krivetochka.json" \
        "betterlock/betterlock.json" \
        "color-picker@fmete/color-picker@fmete.json" \
        "envycontrol@zamszowy/envycontrol@zamszowy.json"; do
        _twk_copy_spice_config "$rel" || true
    done

    # Grouped window list: copy config only when missing, then merge required pins
    # without removing/reordering existing pins.
    id="$(_twk_resolve_spice_instance grouped-window-list@cinnamon.org 41)"
    src="$TWEAKS_DIR/data/cinnamon/spices/grouped-window-list@cinnamon.org/41.json"
    dest="$HOME/.config/cinnamon/spices/grouped-window-list@cinnamon.org/${id}.json"
    if [[ -z "$id" ]]; then
        printfc "$NORD_RED" "Could not resolve instance id for grouped-window-list@cinnamon.org"
    else
        _twk_merge_grouped_window_pins "$dest" "$src" || true
    fi

    # Default terminal = velocitty (Cinnamon reads these keys)
    if command -v velocitty >/dev/null; then
        _twk_ensure_gsetting org.cinnamon.desktop.default-applications.terminal exec "'velocitty'" || true
    _twk_ensure_gsetting org.cinnamon.desktop.default-applications.terminal exec-arg "'--'" || true
    fi
    # Nemo defaults (only these keys)
    _twk_ensure_gsetting org.nemo.preferences default-folder-viewer "'compact-view'" || true
    _twk_ensure_gsetting org.nemo.preferences show-hidden-files "true" || true

    # Install the GtkSourceView style before selecting it in Xed.
    local xed_style_dir
    for xed_style_dir in "$HOME/.local/share/gtksourceview-3.0/styles" "$HOME/.local/share/gtksourceview-4/styles" "$HOME/.local/share/gtksourceview-4.0/styles"; do
        if mkdir -p "$xed_style_dir" && cp "$TWEAKS_DIR/data/xed/styles/nord.xml" "$xed_style_dir/nord.xml"; then
            :
        else
            printfc "$NORD_RED" "Could not install Xed Nord style in: %s" "$xed_style_dir"
        fi
    done

    # Xed Nord theme (only these keys)
    _twk_ensure_gsetting org.x.editor.preferences.editor scheme "'nord'" || true
    _twk_ensure_gsetting org.x.editor.preferences.editor prefer-dark-theme "false" || true

    if command -v velocitty >/dev/null; then
        # Velocitty custom palette lives in its user data directory.
        local velocitty_palette_dir="$HOME/.local/share/velocitty/palettes"
        if mkdir -p "$velocitty_palette_dir" && cp "$TWEAKS_DIR/data/velocitty/palettes/Nord.palette" "$velocitty_palette_dir/Nord.palette"; then
            printfc "$NORD_GREEN" "Installed Velocitty Nord palette"
        else
            printfc "$NORD_RED" "Could not install Velocitty Nord palette"
        fi
        _twk_ensure_gsetting org.x.velocitty palette "'Nord'" || true
        _twk_ensure_gsetting org.x.velocitty color-scheme "'dark'" || true

    fi

    # Wallpaper slideshow. Register the folder, set an initial real image so the
    # desktop background is initialized, then enable rotation.
    local wallpaper_dir="$HOME/Pictures/my-wallpapers"
    if mkdir -p "$wallpaper_dir"; then
        _twk_register_wallpaper_folder "$wallpaper_dir" || true
        _twk_ensure_gsetting org.cinnamon.desktop.background.slideshow delay "10" || true
        local first_wallpaper wallpaper_uri
        first_wallpaper="$(find "$wallpaper_dir" -maxdepth 1 -type f \( \
            -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o -iname '*.webp' \
            -o -iname '*.bmp' -o -iname '*.gif' -o -iname '*.tif' -o -iname '*.tiff' \
        \) -print -quit)"
        if [[ -n "$first_wallpaper" ]]; then
            wallpaper_uri="$(python3 - "$first_wallpaper" <<'PY2'
import pathlib, sys
print(pathlib.Path(sys.argv[1]).resolve().as_uri())
PY2
)"
            local native_rc=0
            _twk_set_native_cinnamon_slideshow "$wallpaper_dir" || native_rc=$?
            if [[ $native_rc -eq 0 ]]; then
                printfc "$NORD_GREEN" "Applied slideshow through Cinnamon's background API"
            elif [[ $native_rc -eq 2 ]]; then
                # Older Cinnamon versions use GSettings directly. Set the initial
                # image before enabling the legacy slideshow service.
                _twk_ensure_gsetting org.cinnamon.desktop.background.slideshow image-source "'directory://${wallpaper_dir}'" || true
                _twk_ensure_gsetting org.cinnamon.desktop.background picture-uri "'${wallpaper_uri}'" || true
                _twk_ensure_gsetting org.cinnamon.desktop.background.slideshow slideshow-enabled "true" || true
            else
                printfc "$NORD_RED" "Cinnamon's background API could not apply the slideshow"
            fi
        else
            printfc "$NORD_YELLOW" "No image files found in wallpaper folder; slideshow stays disabled: %s" "$wallpaper_dir"
        fi
    else
        printfc "$NORD_RED" "Could not create wallpaper folder, skipping slideshow: %s" "$wallpaper_dir"
    fi

    printfc "$NORD_YELLOW" "Note: log out/in or restart Cinnamon (Alt+F2, r) to fully apply panel/applet changes."
}

_twk_preview_cinnamon_setup() {
    printfc "$NORD_BLUE" "\nPreview: Cinnamon Setup\n"
    printfc "$NORD_SNOW_1" "  - Set panel to top (org.cinnamon panels-enabled)"
    printfc "$NORD_SNOW_1" "  - Set enabled applets to the captured layout/order (removes extra applets; keeps existing instance IDs where present)"
    printfc "$NORD_SNOW_1" "  - Install missing applets: Cinnamenu, color-picker, system-controls, Force Quit, AlwaysOn, envycontrol, betterlock"
    printfc "$NORD_SNOW_1" "  - Copy bundled applet configs only when missing (no user-setting overwrite)"
    printfc "$NORD_SNOW_1" "  - Ensure grouped-window-list pins include terminal/nemo/xed/calculator (append only; keep other pins)"
    printfc "$NORD_SNOW_1" "  - Install xed, unfold, velocitty, gnome-calculator, python3-xlib, switcheroo-control if missing"
    printfc "$NORD_SNOW_1" "  - Use Velocitty when available and keep existing terminals"
    printfc "$NORD_SNOW_1" "  - Nemo: compact view + show hidden files (only these keys)"
    printfc "$NORD_SNOW_1" "  - Xed: Nord color scheme (only these keys)"
    printfc "$NORD_SNOW_1" "  - Velocitty: install and select Nord palette"
    printfc "$NORD_SNOW_1" "  - Enable switcheroo-control so app right-click menus offer Run with dedicated GPU"
    printfc "$NORD_SNOW_1" "  - Register ~/Pictures/my-wallpapers, select an image, then enable its 10 min slideshow"
    printfc "$NORD_SNOW_1" "  - Remove Hibernate from the system-controls applet"
}

_twk_grub_theme_current() {
    # Prints the active GRUB_THEME value from /etc/default/grub, or empty.
    [[ -r "$TWK_GRUB_DEFAULT" ]] || return 0
    python3 - "$TWK_GRUB_DEFAULT" <<'PY2'
import re, sys
path = sys.argv[1]
val = ''
for line in open(path, encoding='utf-8', errors='ignore'):
    m = re.match(r'^\s*GRUB_THEME\s*=\s*(.*)\s*$', line)
    if m:
        v = m.group(1).strip()
        if len(v) >= 2 and ((v[0] == '"' and v[-1] == '"') or (v[0] == "'" and v[-1] == "'")):
            v = v[1:-1]
        val = v
print(val)
PY2
}

_twk_grub_get_key() {
    # Print raw value of a GRUB key from /etc/default/grub (last assignment wins).
    local key="$1"
    [[ -r "$TWK_GRUB_DEFAULT" ]] || return 0
    python3 - "$TWK_GRUB_DEFAULT" "$key" <<'PY2'
import re, sys
path, key = sys.argv[1], sys.argv[2]
val = ''
for line in open(path, encoding='utf-8', errors='ignore'):
    m = re.match(r'^\s*' + re.escape(key) + r'\s*=\s*(.*)\s*$', line)
    if m:
        val = m.group(1).strip()
print(val)
PY2
}

_twk_grub_set_key() {
    # Set KEY=VALUE in /etc/default/grub (idempotent). Empty VALUE removes key.
    # VALUE is written as-is (caller controls quoting).
    local key="$1" value="$2" tmp
    tmp="$(mktemp "$(_twk_tmpdir)/twk-grub.XXXXXX")" || {
        printfc "$NORD_RED" "Failed to create temp file"
        return 2
    }
    python3 - "$TWK_GRUB_DEFAULT" "$key" "$value" > "$tmp" <<'PY2'
import re, sys
path, key, value = sys.argv[1], sys.argv[2], sys.argv[3]
lines = open(path, encoding='utf-8', errors='ignore').read().splitlines()
out = []
found = False
for line in lines:
    if re.match(r'^\s*#?\s*' + re.escape(key) + r'\s*=', line):
        found = True
        if value != '':
            out.append(f'{key}={value}')
        # empty => drop (also removes commented form)
    else:
        out.append(line)
if value != '' and not found:
    inserted = False
    for i in range(len(out) - 1, -1, -1):
        if out[i].startswith('GRUB_'):
            out.insert(i + 1, f'{key}={value}')
            inserted = True
            break
    if not inserted:
        out.append(f'{key}={value}')
sys.stdout.write('\n'.join(out) + '\n')
PY2
    if cmp -s "$TWK_GRUB_DEFAULT" "$tmp"; then
        rm -f -- "$tmp"
        return 1  # no change
    fi
    if sudo cp "$tmp" "$TWK_GRUB_DEFAULT"; then
        rm -f -- "$tmp"
        return 0
    fi
    rm -f -- "$tmp"
    printfc "$NORD_RED" "Failed to update %s" "$TWK_GRUB_DEFAULT"
    return 2
}

_twk_grub_mkconfig() {
    local log
    log="$(_twk_tmpdir)/twk-update-grub.log"
    printfc "$NORD_YELLOW" "Regenerating GRUB config..."
    if sudo update-grub >"$log" 2>&1; then
        printfc "$NORD_GREEN" "Regenerated GRUB config"
        return 0
    fi
    printfc "$NORD_RED" "update-grub failed (log: %s)" "$log"
    return 1
}

_twk_grub_tty_block() {
    # Prints the managed 40_custom block for a TTY boot entry, derived from the
    # current grub.cfg's first Linux Mint menuentry. Uses the real boot params.
    sudo python3 - /boot/grub/grub.cfg <<'PY2'
import re, sys
cfg = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
# find first Linux Mint menuentry block
m = re.search(r"(?ms)^menuentry 'Linux Mint[^']*' .*?^\}", cfg)
if not m:
    raise SystemExit(1)
block = m.group(0)
# Preserve the generated root selection, filesystem modules and conditional logic.
body = block.split("\n", 1)[1]
if not re.search(r'(?m)^\s*initrd(?:efi)?\s+', body):
    raise SystemExit(2)
def tty(match):
    line = re.sub(r'\s+systemd\.unit=\S+', '', match.group(0))
    return line + ' systemd.unit=multi-user.target'
body, count = re.subn(r'(?m)^[ \t]*linux(?:efi)?[ \t]+[^\n]+', tty, body)
if count != 1:
    raise SystemExit(2)
print("# BEGIN mint-config twk grub-tty")
print("menuentry 'Linux Mint (TTY)' --class linuxmint --class gnu-linux --class gnu --class os {")
print(body)
print("# END mint-config twk grub-tty")
PY2
}

_twk_grub_install_tty_entry() {
    # Install/refresh managed TTY entry in /etc/grub.d/40_custom. Idempotent.
    local block tmp cur rc
    block="$(_twk_grub_tty_block)" || {
        printfc "$NORD_RED" "Could not derive TTY boot entry from /boot/grub/grub.cfg"
        return 1
    }
    tmp="$(mktemp "$(_twk_tmpdir)/twk-40custom.XXXXXX")" || { printfc "$NORD_RED" "Failed to create temp file"; return 2; }
    cur="$(mktemp "$(_twk_tmpdir)/twk-40custom-cur.XXXXXX")" || { rm -f -- "$tmp"; printfc "$NORD_RED" "Failed to create temp file"; return 2; }
    cat /etc/grub.d/40_custom > "$cur" 2>/dev/null || sudo cat /etc/grub.d/40_custom > "$cur" 2>/dev/null || {
        # recreate minimal file
        printf '%s\n' '#!/bin/sh' 'exec tail -n +3 $0' '# This file provides an easy way to add custom menu entries.  Simply type the' '# menu entries you want to add after this comment.  Be careful not to change' "# the 'exec tail' line above." > "$cur"
    }
    python3 - "$cur" "$block" > "$tmp" <<'PY2'
import sys, re
cur = open(sys.argv[1], encoding='utf-8', errors='ignore').read().rstrip('\n')
block = sys.argv[2].rstrip('\n')
pattern = r'(?ms)^# BEGIN mint-config twk grub-tty\n.*?^# END mint-config twk grub-tty\n?'
if re.search(pattern, cur):
    out = re.sub(pattern, lambda _: block + '\n', cur)
else:
    out = cur + '\n\n' + block + '\n'
sys.stdout.write(out if out.endswith('\n') else out + '\n')
PY2
    if cmp -s "$cur" "$tmp"; then
        rm -f -- "$tmp" "$cur"
        printfc "$NORD_SNOW_1" "Already present: TTY GRUB entry in /etc/grub.d/40_custom"
        return 1  # no change
    fi
    if sudo cp "$tmp" /etc/grub.d/40_custom && sudo chmod 755 /etc/grub.d/40_custom; then
        rm -f -- "$tmp" "$cur"
        printfc "$NORD_GREEN" "Installed: TTY GRUB entry in /etc/grub.d/40_custom"
        return 0
    fi
    rm -f -- "$tmp" "$cur"
    printfc "$NORD_RED" "Failed to update /etc/grub.d/40_custom"
    return 2
}

_twk_grub_remove_tty_entry() {
    local tmp cur
    tmp="$(mktemp "$(_twk_tmpdir)/twk-40custom.XXXXXX")" || { printfc "$NORD_RED" "Failed to create temp file"; return 2; }
    cur="$(mktemp "$(_twk_tmpdir)/twk-40custom-cur.XXXXXX")" || { rm -f -- "$tmp"; printfc "$NORD_RED" "Failed to create temp file"; return 2; }
    cat /etc/grub.d/40_custom > "$cur" 2>/dev/null || sudo cat /etc/grub.d/40_custom > "$cur" 2>/dev/null || { rm -f -- "$tmp" "$cur"; printfc "$NORD_SNOW_1" "No /etc/grub.d/40_custom present"; return 1; }
    python3 - "$cur" > "$tmp" <<'PY2'
import sys, re
cur = open(sys.argv[1], encoding='utf-8', errors='ignore').read()
pattern = r'(?ms)\n?# BEGIN mint-config twk grub-tty\n.*?^# END mint-config twk grub-tty\n?'
out = re.sub(pattern, '\n', cur)
out = re.sub(r'\n{3,}', '\n\n', out)
if not out.endswith('\n'):
    out += '\n'
sys.stdout.write(out)
PY2
    if cmp -s "$cur" "$tmp"; then
        rm -f -- "$tmp" "$cur"
        printfc "$NORD_SNOW_1" "TTY GRUB entry not present in /etc/grub.d/40_custom"
        return 1
    fi
    if sudo cp "$tmp" /etc/grub.d/40_custom && sudo chmod 755 /etc/grub.d/40_custom; then
        rm -f -- "$tmp" "$cur"
        printfc "$NORD_GREEN" "Removed: TTY GRUB entry from /etc/grub.d/40_custom"
        return 0
    fi
    rm -f -- "$tmp" "$cur"
    printfc "$NORD_RED" "Failed to update /etc/grub.d/40_custom"
    return 2
}

_twk_apply_grub() {
    printfc "$NORD_BLUE" "\n>GRUB Tweak\n"

    if [[ ! -f "$TWK_GRUB_THEME_SRC/theme.txt" ]]; then
        printfc "$NORD_RED" "Missing bundled theme: %s" "$TWK_GRUB_THEME_SRC/theme.txt"
        return 1
    fi

    local changed=0 rc

    # Nord theme files
    if test -f "$TWK_GRUB_THEME_TXT" && diff -rq "$TWK_GRUB_THEME_SRC" "$TWK_GRUB_THEME_DEST" >/dev/null 2>&1; then
        printfc "$NORD_SNOW_1" "Already installed: %s" "$TWK_GRUB_THEME_DEST"
    else
        printfc "$NORD_YELLOW" "Installing GRUB theme to %s..." "$TWK_GRUB_THEME_DEST"
        if sudo mkdir -p "$(dirname "$TWK_GRUB_THEME_DEST")" && sudo rm -rf "$TWK_GRUB_THEME_DEST" && sudo cp -r "$TWK_GRUB_THEME_SRC" "$TWK_GRUB_THEME_DEST"; then
            printfc "$NORD_GREEN" "Installed GRUB theme: %s" "$TWK_GRUB_THEME_DEST"
            changed=1
        else
            printfc "$NORD_RED" "Failed to install GRUB theme"
            return 1
        fi
    fi

    # GRUB_THEME key
    local current
    current="$(_twk_grub_theme_current)"
    if [[ "$current" == "$TWK_GRUB_THEME_TXT" ]]; then
        printfc "$NORD_SNOW_1" "Already set: GRUB_THEME=%s" "$TWK_GRUB_THEME_TXT"
    else
        _twk_grub_set_key "GRUB_THEME" "\"$TWK_GRUB_THEME_TXT\""; rc=$?
        if [[ $rc -eq 0 ]]; then printfc "$NORD_GREEN" "Set: GRUB_THEME=%s" "$TWK_GRUB_THEME_TXT"; changed=1
        elif [[ $rc -eq 1 ]]; then printfc "$NORD_SNOW_1" "Already set: GRUB_THEME=%s" "$TWK_GRUB_THEME_TXT"
        else return 1; fi
    fi

    # Disable auto-select timeout (wait indefinitely at menu)
    local timeout timeout_style
    timeout="$(_twk_grub_get_key GRUB_TIMEOUT)"
    timeout_style="$(_twk_grub_get_key GRUB_TIMEOUT_STYLE)"
    if [[ "$timeout" == "-1" ]]; then
        printfc "$NORD_SNOW_1" "Already set: GRUB_TIMEOUT=-1"
    else
        _twk_grub_set_key "GRUB_TIMEOUT" "-1"; rc=$?
        if [[ $rc -eq 0 ]]; then printfc "$NORD_GREEN" "Set: GRUB_TIMEOUT=-1 (auto-select disabled)"; changed=1
        elif [[ $rc -eq 1 ]]; then printfc "$NORD_SNOW_1" "Already set: GRUB_TIMEOUT=-1"
        else return 1; fi
    fi
    if [[ "$timeout_style" == "menu" ]]; then
        printfc "$NORD_SNOW_1" "Already set: GRUB_TIMEOUT_STYLE=menu"
    else
        _twk_grub_set_key "GRUB_TIMEOUT_STYLE" "menu"; rc=$?
        if [[ $rc -eq 0 ]]; then printfc "$NORD_GREEN" "Set: GRUB_TIMEOUT_STYLE=menu"; changed=1
        elif [[ $rc -eq 1 ]]; then printfc "$NORD_SNOW_1" "Already set: GRUB_TIMEOUT_STYLE=menu"
        else return 1; fi
    fi

    # Enable OS prober so other OSes are detected (common on dual-boot)
    local os_prober
    os_prober="$(_twk_grub_get_key GRUB_DISABLE_OS_PROBER)"
    if ! _twk_installed os-prober &>/dev/null; then
        printfc "$NORD_YELLOW" "os-prober not installed; installing (needed to detect other OSes)..."
        if sudo apt-get install -y os-prober; then
            printfc "$NORD_GREEN" "Installed: os-prober"
            changed=1
        else
            printfc "$NORD_RED" "Failed to install os-prober; cannot enable other-OS detection"
            return 1
        fi
    else
        printfc "$NORD_SNOW_1" "Already installed: os-prober"
    fi
    if [[ "$os_prober" == "false" ]]; then
        printfc "$NORD_SNOW_1" "Already set: GRUB_DISABLE_OS_PROBER=false"
    else
        _twk_grub_set_key "GRUB_DISABLE_OS_PROBER" "false"; rc=$?
        if [[ $rc -eq 0 ]]; then printfc "$NORD_GREEN" "Set: GRUB_DISABLE_OS_PROBER=false (other-OS detection enabled)"; changed=1
        elif [[ $rc -eq 1 ]]; then printfc "$NORD_SNOW_1" "Already set: GRUB_DISABLE_OS_PROBER=false"
        else return 1; fi
    fi
    # TTY boot entry
    _twk_grub_install_tty_entry; rc=$?
    if [[ $rc -eq 0 ]]; then changed=1
    elif [[ $rc -eq 2 ]]; then return 1
    fi

    if [[ $changed -eq 1 ]]; then
        _twk_grub_mkconfig || return 1
    else
        printfc "$NORD_SNOW_1" "GRUB config unchanged; skipping update-grub"
    fi
}

_twk_revert_grub() {
    printfc "$NORD_BLUE" "\n>Revert GRUB Tweak\n"

    local changed=0 rc current

    # TTY entry
    _twk_grub_remove_tty_entry; rc=$?
    if [[ $rc -eq 0 ]]; then changed=1
    elif [[ $rc -eq 2 ]]; then return 1
    fi

    # Theme key (only if it points to our managed theme)
    current="$(_twk_grub_theme_current)"
    if [[ "$current" == "$TWK_GRUB_THEME_TXT" ]]; then
        _twk_grub_set_key "GRUB_THEME" ""; rc=$?
        if [[ $rc -eq 0 ]]; then printfc "$NORD_GREEN" "Removed GRUB_THEME from %s" "$TWK_GRUB_DEFAULT"; changed=1
        elif [[ $rc -eq 1 ]]; then printfc "$NORD_SNOW_1" "GRUB_THEME already absent"
        else return 1; fi
    elif [[ -z "$current" ]]; then
        printfc "$NORD_SNOW_1" "GRUB_THEME already unset"
    else
        printfc "$NORD_YELLOW" "GRUB_THEME points to a different theme; leaving it unchanged: %s" "$current"
    fi

    # Theme dir (only our managed path)
    if sudo test -d "$TWK_GRUB_THEME_DEST"; then
        if sudo rm -rf "$TWK_GRUB_THEME_DEST"; then
            printfc "$NORD_GREEN" "Removed theme directory: %s" "$TWK_GRUB_THEME_DEST"
            changed=1
        else
            printfc "$NORD_RED" "Failed to remove theme directory: %s" "$TWK_GRUB_THEME_DEST"
            return 1
        fi
    else
        printfc "$NORD_SNOW_1" "Theme directory not present: %s" "$TWK_GRUB_THEME_DEST"
    fi

    # Timeout: restore default (5s/menu) only when it is our disabled value.
    local timeout
    timeout="$(_twk_grub_get_key GRUB_TIMEOUT)"
    if [[ "$timeout" == "-1" ]]; then
        _twk_grub_set_key "GRUB_TIMEOUT" "5"; rc=$?
        if [[ $rc -eq 0 ]]; then printfc "$NORD_GREEN" "Set: GRUB_TIMEOUT=5 (restored default)"; changed=1
        elif [[ $rc -eq 1 ]]; then printfc "$NORD_SNOW_1" "Already set: GRUB_TIMEOUT=5"
        else return 1; fi
    else
        printfc "$NORD_SNOW_1" "GRUB_TIMEOUT is not -1; leaving unchanged: %s" "${timeout:-<unset>}"
    fi
    local timeout_style
    timeout_style="$(_twk_grub_get_key GRUB_TIMEOUT_STYLE)"
    if [[ "$timeout_style" == "menu" ]]; then
        printfc "$NORD_SNOW_1" "GRUB_TIMEOUT_STYLE already menu (left as-is)"
    fi

    # OS prober: revert to safe default (disabled) only if we see it set to false.
    # (Does not remove os-prober package; package may be user-managed.)
    local os_prober
    os_prober="$(_twk_grub_get_key GRUB_DISABLE_OS_PROBER)"
    if [[ "$os_prober" == "false" ]]; then
        _twk_grub_set_key "GRUB_DISABLE_OS_PROBER" "true"; rc=$?
        if [[ $rc -eq 0 ]]; then printfc "$NORD_GREEN" "Set: GRUB_DISABLE_OS_PROBER=true (restored default)"; changed=1
        elif [[ $rc -eq 1 ]]; then printfc "$NORD_SNOW_1" "Already set: GRUB_DISABLE_OS_PROBER=true"
        else return 1; fi
    else
        printfc "$NORD_SNOW_1" "GRUB_DISABLE_OS_PROBER not 'false'; leaving unchanged: %s" "${os_prober:-<unset>}"
    fi

    if [[ $changed -eq 1 ]]; then
        _twk_grub_mkconfig || return 1
    else
        printfc "$NORD_SNOW_1" "Nothing to revert"
    fi
}

_twk_preview_grub() {
    printfc "$NORD_BLUE" "\nPreview: GRUB Tweak\n"
    printfc "$NORD_SNOW_1" "  - Install bundled Nord GRUB theme to %s" "$TWK_GRUB_THEME_DEST"
    printfc "$NORD_SNOW_1" "  - Set GRUB_THEME=%s in %s" "$TWK_GRUB_THEME_TXT" "$TWK_GRUB_DEFAULT"
    printfc "$NORD_SNOW_1" "  - Disable auto-select: GRUB_TIMEOUT=-1, GRUB_TIMEOUT_STYLE=menu"
    printfc "$NORD_SNOW_1" "  - Enable other-OS detection: install os-prober if missing, set GRUB_DISABLE_OS_PROBER=false"
    printfc "$NORD_SNOW_1" "  - Add 'Linux Mint (TTY)' menu entry (systemd.unit=multi-user.target) via /etc/grub.d/40_custom"
    printfc "$NORD_SNOW_1" "  - Regenerate /boot/grub/grub.cfg via update-grub (only when changed)"
    printfc "$NORD_SNOW_1" "  - Revert (-r): remove TTY entry, remove theme only if managed, restore GRUB_TIMEOUT=5 only if currently -1, set GRUB_DISABLE_OS_PROBER=true only if currently false, regenerate grub config"
}

_twk_apply_lightdm() {
    local config=/etc/lightdm/slick-greeter.conf tmp rc background
    printfc "$NORD_BLUE" "\n>LightDM Setup\n"
    _twk_install_pkg numlockx || return 1
    background="$HOME/Pictures/my-wallpapers/lock_screen/3uNZbhP7k8Oz.png"
    if [[ ! -f "$background" ]]; then
        printfc "$NORD_YELLOW" "Current greeter background is missing: %s" "$background"
        return 1
    fi
    # The greeter runs before login and may have no access to the home directory.
    sudo install -Dm644 "$background" /usr/share/backgrounds/mint-config/greeter.png || return 1
    background=/usr/share/backgrounds/mint-config/greeter.png
    tmp=$(mktemp) || return 1
    if [[ -r "$config" ]]; then cp "$config" "$tmp"; else printf '[Greeter]\n' >"$tmp"; fi
    python3 - "$tmp" "$background" <<'PY'
import sys
p, bg = sys.argv[1:]
values = {
    'background': bg,
    'background-color': '#323542',
    'content-align': 'center',
    'theme-name': 'Nordic-bluish-accent-standard-buttons',
    'icon-theme-name': 'Papirus-Dark',
    'cursor-theme-name': 'Simp1e-Nord-Light',
    'activate-numlock': 'true',
}
from pathlib import Path
for key, folder in [('theme-name', 'themes'), ('cursor-theme-name', 'icons'), ('icon-theme-name', 'icons')]:
    if not (Path('/usr/share') / folder / values[key]).is_dir():
        del values[key]
lines = open(p, encoding='utf-8').read().splitlines()
out, section, seen = [], None, set()
for line in lines:
    s = line.strip()
    if s.startswith('[') and s.endswith(']'):
        if section == 'Greeter':
            out.extend(f'{k}={v}' for k, v in values.items() if k not in seen)
        section, seen = s[1:-1], set()
        out.append(line)
    elif section == 'Greeter' and '=' in line and not s.startswith('#'):
        key = line.split('=', 1)[0].strip()
        if key in values:
            out.append(f'{key}={values[key]}')
            seen.add(key)
        else:
            out.append(line)
    else:
        out.append(line)
if section == 'Greeter':
    out.extend(f'{k}={v}' for k, v in values.items() if k not in seen)
else:
    out.extend(['[Greeter]', *(f'{k}={v}' for k, v in values.items())])
open(p, 'w', encoding='utf-8').write('\n'.join(out) + '\n')
PY
    rc=$?
    if [[ $rc -eq 0 ]] && sudo install -o root -g root -m 0644 "$tmp" "$config"; then
        printfc "$NORD_GREEN" "Updated managed Slick Greeter settings"
    else
        printfc "$NORD_RED" "Failed to update Slick Greeter settings"
        rm -f "$tmp"
        return 1
    fi
    rm -f "$tmp"
}

_twk_registry() {
    cat <<'EOF'
01|Cinnamon Setup|Restore Cinnamon panel/layout, applets, default apps and Nemo/Xed defaults
02|GRUB Tweak|Install Nord GRUB theme, disable timeout, enable OS prober, add TTY boot entry
03|LightDM Setup|Set Slick Greeter layout, Nord themes, background, and Num Lock
EOF
}

_twk_has_revert() {
    case "$1" in
        02) return 0 ;;
        *) return 1 ;;
    esac
}

_twk_run() {
    local id="$1" mode="$2"
    case "$id" in
        01)
            if [[ "$mode" == "revert" ]]; then
                printfc "$NORD_YELLOW" "No revert defined for: Cinnamon Setup"
                return 0
            fi
            _twk_apply_cinnamon_setup
            ;;
        02)
            if [[ "$mode" == "revert" ]]; then _twk_revert_grub; else _twk_apply_grub; fi
            ;;
        03)
            if [[ "$mode" == "revert" ]]; then printfc "$NORD_YELLOW" "No revert defined for: LightDM Setup"; else _twk_apply_lightdm; fi
            ;;
        *) printfc "$NORD_RED" "Unknown tweak: %s" "$id"; return 1 ;;
    esac
}

_twk_preview() {
    local id="$1"
    case "$id" in
        01) _twk_preview_cinnamon_setup ;;
        02) _twk_preview_grub ;;
        03)
            printfc "$NORD_BLUE" "\nPreview: LightDM Setup\n"
            printfc "$NORD_SNOW_1" "  - Install numlockx and enable Num Lock in Slick Greeter"
            printfc "$NORD_SNOW_1" "  - Set centered layout, current background/color, available system themes and icons"
            ;;
    esac
}

# ── Picker / dispatch ────────────────────────────────────────────────────────

mapfile -t _TWK_LINES < <(_twk_registry)

TWK_MODE="apply"
if [[ "${1:-}" == "--yes" || "${1:-}" == "-y" ]]; then
    TWK_YES=1
    shift
fi
if [[ "${1:-}" == "-r" || "${1:-}" == "--revert" || "${1:-}" == "--reset" ]]; then
    TWK_MODE="revert"
    shift
fi
if [[ "${1:-}" == "--yes" || "${1:-}" == "-y" ]]; then
    TWK_YES=1
    shift
fi

if [[ "$TWK_MODE" == "revert" ]]; then
    revert_lines=()
    for line in "${_TWK_LINES[@]}"; do
        IFS='|' read -r id _ <<< "$line"
        _twk_has_revert "$id" && revert_lines+=("$line")
    done
    _TWK_LINES=("${revert_lines[@]}")
fi

if [[ ${#_TWK_LINES[@]} -eq 0 ]]; then
    if [[ "$TWK_MODE" == "revert" ]]; then
        printfc "$NORD_YELLOW" "No tweaks have a reset defined."
    else
        printfc "$NORD_YELLOW" "No tweaks defined."
    fi
    exit 0
fi

if [[ "${1:-}" == "--list" ]]; then
    for line in "${_TWK_LINES[@]}"; do
        IFS='|' read -r id name desc <<< "$line"
        printf '%s  %-28s %s\n' "$id" "$name" "$desc"
    done
    exit 0
fi

chosen_ids=()
if [[ $# -gt 0 ]]; then
    for arg in "$@"; do
        if printf '%s\n' "${_TWK_LINES[@]}" | grep -q "^${arg}|"; then
            chosen_ids+=("$arg")
        else
            printfc "$NORD_RED" "Unknown tweak id: %s" "$arg"
            exit 1
        fi
    done
else
    items=()
    for line in "${_TWK_LINES[@]}"; do
        IFS='|' read -r id name desc <<< "$line"
        items+=("$(printf '%s  %-28s %s' "$id" "$name" "$desc")")
    done

    fzf_header="Tweaks (Tab: multi-select, Enter: apply)"
    fzf_prompt="twk> "
    if [[ "$TWK_MODE" == "revert" ]]; then
        fzf_header="Tweaks (Tab: multi-select, Enter: REVERT)"
        fzf_prompt="twk-revert> "
    fi
    selected=$(printf '%s\n' "${items[@]}" | fzf --exact --multi --reverse \
        --header "$fzf_header" \
        --prompt "$fzf_prompt")

    [[ -z "$selected" ]] && exit 0

    while IFS= read -r line; do
        [[ -z "$line" ]] && continue
        chosen_ids+=("${line%%[[:space:]]*}")
    done <<< "$selected"
fi

if [[ "$TWK_MODE" == "revert" ]]; then
    printfc "$NORD_BLUE" "\nSelected tweaks (REVERT):"
else
    printfc "$NORD_BLUE" "\nSelected tweaks:"
fi
for id in "${chosen_ids[@]}"; do
    line=$(printf '%s\n' "${_TWK_LINES[@]}" | grep "^${id}|" | head -n1)
    IFS='|' read -r _ name _ <<< "$line"
    printfc "$NORD_SNOW_1" "  %s  %s" "$id" "$name"
    _twk_preview "$id"
done

confirm_prompt=$'\nApply selected tweaks?'
[[ "$TWK_MODE" == "revert" ]] && confirm_prompt=$'\nRevert selected tweaks?'
if [[ "${TWK_YES:-}" != "1" ]]; then
    if ! _twk_confirm "$confirm_prompt"; then
        printfc "$NORD_YELLOW" "Cancelled."
        exit 0
    fi
fi

for id in "${chosen_ids[@]}"; do
    line=$(printf '%s\n' "${_TWK_LINES[@]}" | grep "^${id}|" | head -n1)
    IFS='|' read -r _ name _ <<< "$line"
    printfc "$NORD_BLUE" "\n[%s] %s (%s)" "$id" "$name" "$TWK_MODE"
    _twk_run "$id" "$TWK_MODE"
done
