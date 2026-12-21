# ==============================================================================
# T3 CODE THEME (NORD)
# ==============================================================================
# Publishes the bundled Nord theme with `t3 theme set`. T3 stores the active
# theme in ~/.t3/userdata/settings.json, so setup backs that file up once (as
# well as any published theme at the same id) and reset restores it, which puts
# the previous theme back without a separate state file. Reuses
# _backup_merge_file from config-merge.sh. Helpers emit data only; the caller
# formats the output.

_T3_THEME_ID="ovx-theme-8791bd992bea"

_t3_theme_set_paths() {
    local repo="$1" home="${2:-$HOME}"
    T3_THEME_SOURCE="$repo/data/t3code/themes/$_T3_THEME_ID.json"
    T3_THEME_SETTINGS="$home/.t3/userdata/settings.json"
    T3_THEME_DEST="$home/.t3/userdata/themes/$_T3_THEME_ID.json"
}

# Echoes the active theme id, empty when none is set; fails if unreadable.
_t3_theme_current() {
    local out
    out="$("$1" theme show 2>&1)" || return 1
    grep -q '^Environment theme:' <<< "$out" || return 1
    sed -n 's/^Environment theme: "\([^"]*\)".*/\1/p' <<< "$out"
}

_set_t3_theme() {
    local name="T3 Code Nord theme" cmd current
    cmd="$(command -v t3 2>/dev/null || true)"
    [[ -n "$cmd" ]] || { echo "$name||error: t3 CLI not installed"; return 1; }
    [[ -f "$T3_THEME_SOURCE" ]] || { echo "$name||error: theme file not found: $T3_THEME_SOURCE"; return 1; }

    current="$(_t3_theme_current "$cmd")" || { echo "$name||error: could not read current theme"; return 1; }
    if [[ "$current" == "$_T3_THEME_ID" && -f "$T3_THEME_DEST" ]] && cmp -s "$T3_THEME_DEST" "$T3_THEME_SOURCE"; then
        echo "$name|$T3_THEME_DEST|unchanged"
        return 0
    fi

    _backup_merge_file "$T3_THEME_SETTINGS"
    _backup_merge_file "$T3_THEME_DEST"
    if ! "$cmd" theme set --id "$_T3_THEME_ID" "$T3_THEME_SOURCE" >/dev/null 2>&1; then
        echo "$name||error: t3 theme set failed"
        return 1
    fi
    echo "$name|$T3_THEME_DEST|changed"
}

_restore_t3_theme() {
    local name="T3 Code Nord theme" cmd
    [[ -e "$T3_THEME_DEST" || -e "$T3_THEME_DEST.ai-bak" || -e "$T3_THEME_SETTINGS.ai-bak" ]] || {
        echo "$name|$T3_THEME_DEST|none"
        return 0
    }

    if [[ -f "$T3_THEME_SETTINGS.ai-bak" ]]; then
        mv -f "$T3_THEME_SETTINGS.ai-bak" "$T3_THEME_SETTINGS"
    elif [[ -f "$T3_THEME_SETTINGS" ]]; then
        cmd="$(command -v t3 2>/dev/null || true)"
        [[ -n "$cmd" ]] || { echo "$name||error: T3 CLI unavailable; could not clear its theme"; return 1; }
        "$cmd" theme clear >/dev/null 2>&1 || { echo "$name||error: t3 theme clear failed"; return 1; }
    fi

    if [[ -f "$T3_THEME_DEST.ai-bak" ]]; then
        mv -f "$T3_THEME_DEST.ai-bak" "$T3_THEME_DEST"
    else
        rm -f "$T3_THEME_DEST"
    fi
    echo "$name|$T3_THEME_DEST|restored"
}
