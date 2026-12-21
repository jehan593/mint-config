#!/usr/bin/env bash
# Install user assets without running downloaded scripts or replacing existing directories.
set -eu
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fetch() {
    curl --fail --silent --show-error --location --max-time 120 "$1" -o "$2"
}
install_theme() {
    local repo=$1 name=$2 parent=$3 url src
    [[ ! -d "$parent/$name" ]] || return 0
    url=$(curl -fsSL --max-time 25 "https://api.github.com/repos/$repo/releases/latest" |
        jq -r --arg name "$name" '.assets[] | select((.name | ascii_downcase) == (($name | ascii_downcase) + ".tar.xz")) | .browser_download_url' | head -1)
    [[ -n "$url" ]] || return 1
    fetch "$url" "$tmp/$name.tar.xz" || return 1
    mkdir -p "$tmp/$name" "$parent" || return 1
    tar -xJf "$tmp/$name.tar.xz" -C "$tmp/$name" || return 1
    src=$(find "$tmp/$name" -mindepth 1 -type d -iname "$name" -print -quit)
    [[ -n "$src" ]] && cp -R "$src" "$parent/$name"
}
if ! fc-list : family | grep -qi MartianMono; then
    fonts="$HOME/.local/share/fonts/MartianMono"
    if fetch https://github.com/ryanoasis/nerd-fonts/releases/latest/download/MartianMono.zip "$tmp/font.zip"; then
        mkdir -p "$fonts"
        unzip -nqj "$tmp/font.zip" '*.ttf' -d "$fonts"
        fc-cache "$fonts"
    fi
fi
install_theme EliverLara/Nordic Nordic-bluish-accent-standard-buttons "$HOME/.themes" || echo "Nordic unavailable, keeping current theme"
cursor=Simp1e-Nord-Light
if [[ ! -d "$HOME/.icons/$cursor" && ! -d "/usr/share/icons/$cursor" ]]; then
    mkdir -p "$HOME/.icons"
    git clone --quiet --depth 1 https://github.com/anisbsalah/Simp1e-Cursors.git "$tmp/cursors" &&
        cp -R "$tmp/cursors/usr/share/icons/$cursor" "$HOME/.icons/" ||
        echo "Simp1e unavailable, keeping current cursor"
fi
