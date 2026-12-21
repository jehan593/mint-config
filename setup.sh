#!/bin/bash

# ==============================================================================
# MINT DOTFILES INSTALLER
# ==============================================================================

DOTDIR="$(cd "$(dirname "$(realpath "$0")")" && pwd)"

source "$DOTDIR/helpers/colors-standard.sh"
source "$DOTDIR/helpers/printer.sh"
source "$DOTDIR/helpers/pkg-list.sh"
source "$DOTDIR/helpers/theme-settings.sh"
source "$DOTDIR/helpers/repo-list.sh"
source "$DOTDIR/helpers/link-helpers.sh"
source "$DOTDIR/helpers/config-merge.sh"
source "$DOTDIR/helpers/t3-theme-helper.sh"

# ==============================================================================
# START
# ==============================================================================

printfc "$CYAN" "\n┌───────────────────────┐"
printfc "$CYAN" "│  Mint Dotfiles Setup  │"
printfc "$CYAN" "└───────────────────────┘"

# ==============================================================================
# 0. PREREQUISITES CHECK
# ==============================================================================

printfc "$BLUE" "\n>Pre-flight Checks\n"

if [[ "$EUID" -eq 0 ]]; then
    printfc "$RED" "Do not run this script as root."
    exit 1
fi

if [[ ! -d "$DOTDIR/tools" ]]; then
    printfc "$RED" "Unexpected repo layout: %s/tools not found" "$DOTDIR"
    printfc "$RED" "Make sure setup.sh is run from within a full mint-config checkout"
    echo ""
    exit 1
fi
printfc "$GREEN" "mint-config found at %s" "$DOTDIR"
if ! grep -Eq '^ID="?linuxmint"?$' /etc/os-release && ! grep -q "^RELEASE=" /etc/linuxmint/info 2>/dev/null; then
    echo "Run this installer on Linux Mint."
    exit 1
fi
printfc "$BLUE" "\n>Sudo Authentication\n"
sudo -v || { printfc "$RED" "Sudo authentication failed."; exit 1; }
printfc "$GREEN" "Sudo authenticated."
sudo apt-get update || exit 1
sudo apt-get install -y "${DEPENDENCIES[@]}" "${THEME_PACKAGES[@]}" || exit 1
for pkg in "${OPTIONAL_PACKAGES[@]}"; do
    if LC_ALL=C apt-cache policy "$pkg" | grep -Eq 'Candidate: [0-9]'; then
        sudo apt-get install -y "$pkg" || printfc "$YELLOW" "Optional install failed: %s" "$pkg"
    else
        printfc "$YELLOW" "No APT candidate for %s" "$pkg"
    fi
done
# ==============================================================================
bash "$DOTDIR/helpers/releases.sh"

# 1. ENVIRONMENT VARIABLE
# ==============================================================================

printfc "$BLUE" "\n>Environment Variable\n"

if printf "export MINT_CONFIG_PATH='%s'\n" "${DOTDIR//\'/\'\\\'\'}" | sudo tee /etc/profile.d/mint-config.sh >/dev/null; then
    printfc "$GREEN" "MINT_CONFIG_PATH set to %s" "$DOTDIR"
else
    printfc "$RED" "Failed to write /etc/profile.d/mint-config.sh"
    exit 1
fi

# ==============================================================================

# 2. USER CONFIG DIRECTORY
# ==============================================================================

printfc "$BLUE" "\n>User Config Directory\n"

mkdir -p "$HOME/.config/mint-config-files"
printfc "$GREEN" "Created ~/.config/mint-config-files (owned by %s)" "$USER"

# ==============================================================================
# 3. HOME FILES
# ==============================================================================

printfc "$BLUE" "\n>Linking Home Files\n"

_home_file_action() {
    local src="$1" target="$2"
    mkdir -p "$(dirname "$target")"

    if [[ ( -e "$target" || -L "$target" ) && "$(readlink "$target" 2>/dev/null)" != "$src" ]]; then
        local backup="$target.bak.$(date +%Y%m%d_%H%M%S)"
        mv "$target" "$backup"
        printfc "$YELLOW" "Backed up existing %s to %s" "$(basename "$target")" "$(basename "$backup")"
    fi

    ln -sf "$src" "$target"
    printfc "$GREEN" "Linked %s" "${target/#$HOME/\~}"
}
_each_home_file

# ==============================================================================
# 4. TOOLS
# ==============================================================================

printfc "$BLUE" "\n>Linking Tools\n"

_tool_file_action() {
    local name="$1" src="$2"
    if [[ -e /usr/local/bin/$name && $(readlink "/usr/local/bin/$name") != "$src" ]]; then
        printfc "$YELLOW" "Keeping existing command: %s" "$name"
        return
    fi
    chmod +x "$src"
    sudo ln -sf "$src" "/usr/local/bin/$name"
    printfc "$GREEN" "%s linked to /usr/local/bin/%s" "$name" "$name"
}
_each_tool_file

# ==============================================================================
# 5. ETC FILES
# ==============================================================================

printfc "$BLUE" "\n>Installing Etc Files\n"

_etc_file_action() {
    local src="$1" dest="$2"
    if sudo test -e "$dest" && ! sudo cmp -s "$src" "$dest"; then
        printfc "$YELLOW" "Keeping existing policy: %s" "$dest"
        return
    fi
    sudo mkdir -p "$(dirname "$dest")"
    sudo cp "$src" "$dest"
    sudo chmod 644 "$dest"
    sudo chown root:root "$dest"
    printfc "$GREEN" "Installed policy: %s" "$dest"
}
_each_etc_file

# ==============================================================================

printfc "$YELLOW" "Initializing plocate database..."
sudo updatedb

# Older Tealdeer clients may point to a retired archive endpoint.
_seed_tealdeer_pages() (
    set -o pipefail
    local cache="${XDG_CACHE_HOME:-$HOME/.cache}/tealdeer/tldr-pages" tmp
    tldr --version | grep -qi tealdeer || return 1
    tmp=$(mktemp -d) || return 1
    trap 'rm -rf "$tmp"' EXIT
    curl -fsSL --retry 2 --max-time 120 https://codeload.github.com/tldr-pages/tldr/tar.gz/refs/heads/main |
        tar -xz -C "$tmp" --strip-components=1 tldr-main/pages || return 1
    [[ -f "$tmp/pages/common/ls.md" ]] || return 1
    mkdir -p "$cache" && cp -R "$tmp/pages" "$cache/" && tldr ls >/dev/null
)
if command -v tldr >/dev/null; then
    if tldr --update || _seed_tealdeer_pages; then
        printfc "$GREEN" "tldr pages updated."
    else
        printfc "$YELLOW" "Could not refresh optional tldr pages."
    fi
fi
# ==============================================================================
# 8b. CONFIG MERGES
# ==============================================================================

# Runs after dependencies so jq (from DEPENDENCIES) exists to merge JSON.
printfc "$BLUE" "\n>Merging App Config Keys\n"

while IFS='|' read -r name path status; do
    case "$status" in
        changed)   printfc "$GREEN" "Updated %s: %s" "$name" "${path/#$HOME/\~}" ;;
        unchanged) printfc "$GREEN" "Already set: %s" "$name" ;;
    skipped) printfc "$YELLOW" "Skipping theme because T3 CLI is unavailable." ;;
        *)         printfc "$RED" "%s (%s): %s" "$name" "${path/#$HOME/\~}" "$status" ;;
    esac
done < <(_set_config_merges)

# ==============================================================================
# 8c. T3 CODE NORD THEME
# ==============================================================================

printfc "$BLUE" "\n>T3 Code Nord Theme\n"

_t3_theme_set_paths "$DOTDIR" "$HOME"
IFS='|' read -r name path status < <(_set_t3_theme)
case "$status" in
    changed)   printfc "$GREEN" "Set %s: %s" "$name" "${path/#$HOME/\~}" ;;
    unchanged) printfc "$GREEN" "Already set: %s" "$name" ;;
    skipped) printfc "$YELLOW" "Skipping theme because T3 CLI is unavailable." ;;
    *)         printfc "$RED" "%s: %s" "$name" "$status" ;;
esac

# ==============================================================================

# 12. CLONE REPOS
# ==============================================================================

printfc "$BLUE" "\n>Cloning Repos\n"

for entry in "${CLONE_REPOS[@]}"; do
    IFS='|' read -r repo_url repo_dest <<< "$entry"
    repo_path="${repo_dest/#\~/$HOME}"
    repo_name="${repo_url##*/}"
    repo_name="${repo_name%.git}"
    repo_path="$repo_path/$repo_name"

    if [[ -d "$repo_path/.git" ]]; then
        printfc "$GREEN" "%s already cloned at %s" "$repo_name" "${repo_path/#$HOME/\~}"
    elif [[ -e "$repo_path" ]]; then
        printfc "$YELLOW" "Destination %s already exists, skipping %s" "${repo_path/#$HOME/\~}" "$repo_name"
    else
        printfc "$YELLOW" "Cloning %s..." "$repo_name"
        if git clone --depth 1 "$repo_url" "$repo_path"; then
            printfc "$GREEN" "Cloned %s to %s" "$repo_name" "${repo_path/#$HOME/\~}"
        else
            printfc "$RED" "Failed to clone %s." "$repo_url"
        fi
    fi
done

# ==============================================================================
# 13. THEMES
# ==============================================================================

printfc "$BLUE" "\n>Installing Themes\n"

# ==============================================================================
# 14. APPLY THEME & FONT SETTINGS
# ==============================================================================

printfc "$BLUE" "\n>Applying Theme & Font Settings\n"

bash "$DOTDIR/helpers/appearance.sh" || printfc "$YELLOW" "Some appearance assets were unavailable."
for entry in "${THEME_SETTINGS[@]}"; do
    IFS='|' read -r schema key value <<< "$entry"
    case "$value" in
        Nordic*) [[ -d /usr/share/themes/$value || -d "$HOME/.themes/$value" ]] || continue ;;
        Simp1e*) [[ -d /usr/share/icons/$value || -d "$HOME/.icons/$value" ]] || continue ;;
        Martian*) fc-list : family | grep -qi MartianMono || continue ;;
    esac
    gsettings set "$schema" "$key" "$value" \
        && printfc "$GREEN" "%s %s -> %s" "$schema" "$key" "$value" \
        || printfc "$RED" "Failed to set %s %s" "$schema" "$key"
done

# Cinnamon uses the XApp settings portal for appearance preferences. Select it
# first, with GTK as the fallback for portal interfaces XApp does not provide.
PORTAL_CONF_DIR="$HOME/.config/xdg-desktop-portal"
PORTAL_CONF="$PORTAL_CONF_DIR/x-cinnamon-portals.conf"
if [[ -f "$PORTAL_CONF" ]]; then
    printfc "$GREEN" "Keeping existing Cinnamon portal config: %s" "$PORTAL_CONF"
elif mkdir -p "$PORTAL_CONF_DIR" && cat > "$PORTAL_CONF" <<'EOF'
[preferred]
default=xapp;gtk;
EOF
then
    printfc "$GREEN" "Configured Cinnamon to use XApp then GTK desktop portals."
else
    printfc "$RED" "Failed to configure the Cinnamon desktop portal backend."
fi

# Libadwaita/GTK4 apps ignore the system GTK theme by default; symlink the
# selected theme's gtk-4.0 assets into ~/.config/gtk-4.0 so they follow Nord.
GTK_THEME="Nordic-bluish-accent-standard-buttons"
THEME_GTK4_DIR="/usr/share/themes/${GTK_THEME}/gtk-4.0"
[[ ! -d "$HOME/.themes/$GTK_THEME/gtk-4.0" ]] || THEME_GTK4_DIR="$HOME/.themes/$GTK_THEME/gtk-4.0"
GTK4_CONFIG_DIR="$HOME/.config/gtk-4.0"
if [[ -n "$GTK_THEME" && -d "$THEME_GTK4_DIR" ]]; then
    mkdir -p "$GTK4_CONFIG_DIR"
    for gtk4_item in gtk.css gtk-dark.css assets; do
        src="$THEME_GTK4_DIR/$gtk4_item"
        dest="$GTK4_CONFIG_DIR/$gtk4_item"
        [[ -e "$src" || -L "$src" ]] || continue
        if [[ -L "$dest" && "$(readlink -f "$dest")" == "$(readlink -f "$src")" ]]; then
            printfc "$GREEN" "GTK4 theme %s already linked." "$gtk4_item"
        elif [[ -e "$dest" && ! -L "$dest" ]]; then
            backup="$dest.bak.$(date +%s)"
            if cp -a "$dest" "$backup"; then
                printfc "$YELLOW" "Backed up existing %s to %s" "$dest" "$backup"
            else
                printfc "$RED" "Failed to back up %s, skipping." "$dest"
                continue
            fi
            if ln -sfn "$src" "$dest"; then
                printfc "$GREEN" "Linked GTK4 theme %s -> %s" "$gtk4_item" "$src"
            else
                printfc "$RED" "Failed to link GTK4 theme %s" "$gtk4_item"
            fi
        elif ln -sfn "$src" "$dest"; then
            printfc "$GREEN" "Linked GTK4 theme %s -> %s" "$gtk4_item" "$src"
        else
            printfc "$RED" "Failed to link GTK4 theme %s" "$gtk4_item"
        fi
    done
else
    printfc "$YELLOW" "GTK4 theme directory not found for %s, skipping libadwaita theme links." "${GTK_THEME:-<unset>}"
fi

if systemctl --user is-active --quiet xdg-desktop-portal.service; then
    if systemctl --user restart xdg-desktop-portal.service; then
        printfc "$GREEN" "Restarted the desktop portal to load its Cinnamon configuration."
    else
        printfc "$YELLOW" "Could not restart the desktop portal; log out and back in to reload it."
    fi
fi

# ==============================================================================
# DONE
# ==============================================================================

printfc "$GREEN" "Setup complete."
printfc "$YELLOW" "Restart your shell: source ~/.bashrc"
