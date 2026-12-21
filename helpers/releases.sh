#!/usr/bin/env bash
# Pinned releases for tools absent from the configured repositories.
set -u
[[ $(dpkg --print-architecture) == amd64 ]] || exit 0
tmp=$(mktemp -d) || exit 1
trap 'rm -rf "$tmp"' EXIT
install_release() {
    local name=$1 url=$2 digest=$3 dir="$tmp/$1" file
    command -v "$name" >/dev/null && return 0
    [[ ! -e /usr/local/bin/$name ]] || return 1
    mkdir "$dir" || return 1
    curl -fsSL --retry 2 --max-time 120 "https://github.com/$url" -o "$dir/download" || return 1
    printf '%s  %s\n' "$digest" "$dir/download" | sha256sum -c - || return 1
    file="$dir/download"
    if [[ $url == *.tar.gz ]]; then
        tar -xzf "$file" -C "$dir" || return 1
        file=$(find "$dir" -type f -name "$name" -print -quit)
    fi
    [[ -f "$file" ]] && sudo install -m755 "$file" "/usr/local/bin/$name"
}
while read -r name url digest; do
    install_release "$name" "$url" "$digest" </dev/null || echo "Optional download failed for $name" >&2
done <<'RELEASES'
starship starship/starship/releases/download/v1.28.1/starship-x86_64-unknown-linux-gnu.tar.gz 8bff47a7f67f38cd540eb2de91e7a9664b23653de6721484e248e86aa948a0b0
topgrade topgrade-rs/topgrade/releases/download/v18.0.0/topgrade-v18.0.0-x86_64-unknown-linux-gnu.tar.gz ef5b43e97bb61f6330c39ad4722a169363e61a3aa9cac41a4aabb2e3848bfd9c
wgcf ViRb3/wgcf/releases/download/v2.3.1/wgcf_2.3.1_linux_amd64 4fb7a136aa470ece11d17949c7db07b040ec9c604742dc8680bcf1889f85d0c8
wireproxy windtf/wireproxy/releases/download/v1.1.3/wireproxy_linux_amd64.tar.gz e88c1d090740373fc606c1bafd81d9a5eadc642cce5667616e20e9d7a444f51c
RELEASES
