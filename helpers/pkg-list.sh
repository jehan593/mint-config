DEPENDENCIES=(
    wireguard-tools iproute2 plocate curl git fzf zoxide mpv xclip neovim
    ripgrep jq libimage-exiftool-perl smartmontools xdg-utils dconf-cli
    xdg-desktop-portal xdg-desktop-portal-gtk python3 fontconfig unzip
)
THEME_PACKAGES=(papirus-icon-theme)
OPTIONAL_PACKAGES=(starship wireproxy wgcf qview topgrade xdg-desktop-portal-xapp)
if ! command -v tldr >/dev/null; then OPTIONAL_PACKAGES+=(tealdeer); fi
