# ==============================================================================
# CONFIG MERGE (JSON / TOML)
# ==============================================================================
# Merges only the keys listed in _config_merge_targets into existing config
# files, so the rest of each file is kept. The original is saved to
# <file>.ai-bak once and put back by _restore_config_merges. A file that did
# not exist before setup is left in place on restore.
# Helpers print data only; the caller formats the output.
# Format per line: name|path|format|settings
#   json: settings is a JSON object, deep-merged into the file
#   toml: settings is space-separated key=value pairs (dotted = table.key)

_config_merge_targets() {
    cat <<EOF
OpenCode|$HOME/.config/opencode/opencode.jsonc|json|{"update":"disable","share":"disabled"}
OpenCode CLI|$HOME/.config/opencode/cli.json|json|{"theme":{"name":"nord","mode":"system"}}
Antigravity CLI|$HOME/.gemini/antigravity-cli/settings.json|json|{"showTips":false,"showFeedbackSurvey":false}
Codex|$HOME/.codex/config.toml|toml|check_for_update_on_startup=false analytics.enabled=false feedback.enabled=false tui.theme="nord"
T3 Code|$HOME/.t3/userdata/client-settings.json|json|{"browserDefaultAppearance":"system","appearanceContrast":100,"fontSizeInterface":15,"fontSizePrompt":14,"fontSizeCode":12,"fontSizeTerminal":12,"fontFamilySans":"MartianMono Nerd Font","fontFamilyCode":"MartianMono Nerd Font Mono","fontFamilyComposer":"","fontFamilyTerminal":"","fontSmoothing":true}
Zed|$HOME/.config/zed/settings.json|json|{"ui_font_family":"MartianMono Nerd Font","buffer_font_family":"MartianMono Nerd Font","markdown_preview":{"font_family":"MartianMono Nerd Font Mono"},"terminal":{"font_family":"MartianMono Nerd Font Mono"},"ui_font_size":14.0,"buffer_font_size":12.0,"theme":{"mode":"dark","light":"Nord Light","dark":"Nord Dark"},"telemetry":{"diagnostics":false,"metrics":false}}
EOF
}

_backup_merge_file() {
    local path="$1"
    if [[ -f "$path" && ! -e "$path.ai-bak" ]]; then
        cp -p "$path" "$path.ai-bak"
    fi
}

# Strips full-line // comments and trailing commas so a JSONC file can be parsed.
_strip_jsonc() {
    sed -E 's#^[[:space:]]*//.*$##' | sed -z -E 's#,([[:space:]]*[]}])#\1#g'
}

# Adds missing keys to a JSONC file as new lines, so its comments survive.
# Only missing keys are added; a key that exists with another value returns 1
# for a hand edit. Echoes "changed" or "unchanged".
_set_jsonc_settings() {
    local path="$1" settings="$2" stripped k sub want cur
    local -a lines=() edits=()
    [[ -f "$path" ]] || return 1
    stripped="$(_strip_jsonc < "$path")"
    jq -e . >/dev/null 2>&1 <<< "$stripped" || return 1
    mapfile -t lines < "$path"

    while IFS= read -r k; do
        if ! jq -e --arg k "$k" 'has($k)' >/dev/null 2>&1 <<< "$stripped"; then
            edits+=("|$k|$(jq -c --arg k "$k" '.[$k]' <<< "$settings")")
        elif [[ "$(jq -c --arg k "$k" '.[$k]|type' <<< "$settings")" == '"object"' ]]; then
            while IFS= read -r sub; do
                want="$(jq -c --arg k "$k" --arg s "$sub" '.[$k][$s]' <<< "$settings")"
                cur="$(jq -c --arg k "$k" --arg s "$sub" '.[$k][$s]' <<< "$stripped")"
                if [[ "$cur" == "null" ]]; then
                    edits+=("$k|$sub|$want")
                elif [[ "$cur" != "$want" ]]; then
                    return 1
                fi
            done < <(jq -r --arg k "$k" '.[$k]|keys[]' <<< "$settings")
        else
            want="$(jq -c --arg k "$k" '.[$k]' <<< "$settings")"
            cur="$(jq -c --arg k "$k" '.[$k]' <<< "$stripped")"
            [[ "$cur" != "$want" ]] && return 1
        fi
    done < <(jq -r 'keys[]' <<< "$settings")

    (( ${#edits[@]} == 0 )) && { echo "unchanged"; return 0; }

    local e parent key valjson i opener closer last indent idx
    for e in "${edits[@]}"; do
        IFS='|' read -r parent key valjson <<< "$e"
        opener=-1; closer=-1; indent=""
        if [[ -z "$parent" ]]; then
            for i in "${!lines[@]}"; do
                [[ "${lines[i]//[[:space:]]/}" == "{" ]] && { opener=$i; break; }
            done
            for i in "${!lines[@]}"; do
                [[ "${lines[i]//[[:space:]]/}" == }* ]] && closer=$i
            done
        else
            for i in "${!lines[@]}"; do
                if [[ "${lines[i]}" =~ ^([[:space:]]*)\"$parent\"[[:space:]]*:[[:space:]]*\{[[:space:]]*$ ]]; then
                    opener=$i; indent="${BASH_REMATCH[1]}"; break
                fi
            done
            (( opener >= 0 )) || return 1
            for ((i = opener + 1; i < ${#lines[@]}; i++)); do
                [[ "${lines[i]}" == "$indent}"* ]] && { closer=$i; break; }
            done
        fi
        (( opener >= 0 && closer > opener )) || return 1

        last=$opener
        for ((i = opener + 1; i < closer; i++)); do
            [[ -n "${lines[i]//[[:space:]]/}" && "${lines[i]}" != *"//"* ]] && last=$i
        done
        if (( last == opener )); then
            indent="$indent  "
        else
            [[ "${lines[last]}" == *, ]] || lines[last]="${lines[last]},"
            indent="$(sed -E 's#^([[:space:]]*).*#\1#' <<< "${lines[last]}")"
        fi
        idx=$((last + 1))
        lines=("${lines[@]:0:idx}" "$indent\"$key\": $valjson" "${lines[@]:idx}")
    done

    printf '%s\n' "${lines[@]}" > "$path.tmp"
    if ! jq -e . >/dev/null 2>&1 < <(_strip_jsonc < "$path.tmp"); then
        rm -f "$path.tmp"
        return 1
    fi
    _backup_merge_file "$path"
    mv "$path.tmp" "$path"
    echo "changed"
}

# Echoes "changed" or "unchanged". Plain JSON is merged and rewritten. A file
# with // comments goes through _set_jsonc_settings so the comments survive.
# Returns 2 when jq is missing, so the caller can report that instead of
# blaming the file's contents.
_set_json_settings() {
    local path="$1" settings="$2" current merged
    command -v jq >/dev/null 2>&1 || return 2
    if [[ -f "$path" ]]; then current="$(cat "$path")"; else current="{}"; fi
    [[ -z "${current//[[:space:]]/}" ]] && current="{}"

    if ! merged="$(jq --argjson s "$settings" '. * $s' <<< "$current" 2>/dev/null)"; then
        _set_jsonc_settings "$path" "$settings"
        return $?
    fi
    if [[ "$(jq -S . <<< "$current")" == "$(jq -S . <<< "$merged")" ]]; then
        echo "unchanged"
        return 0
    fi

    _backup_merge_file "$path"
    mkdir -p "$(dirname "$path")"
    jq . <<< "$merged" > "$path" || return 1
    echo "changed"
}

# Sets one key in a TOML file in place. dotted = "table.key" or "key".
_set_toml_key() {
    local file="$1" dotted="$2" value="$3" table="" key="$2"
    [[ "$dotted" == *.* ]] && { table="${dotted%%.*}"; key="${dotted#*.}"; }

    local -a lines=()
    [[ -f "$file" ]] && mapfile -t lines < "$file"

    local start=0 i
    if [[ -n "$table" ]]; then
        local header=-1
        for i in "${!lines[@]}"; do
            if [[ "${lines[i]//[[:space:]]/}" == "[$table]" ]]; then header=$i; break; fi
        done
        if (( header < 0 )); then
            (( ${#lines[@]} > 0 )) && [[ -n "${lines[-1]//[[:space:]]/}" ]] && lines+=("")
            lines+=("[$table]" "$key = $value")
            printf '%s\n' "${lines[@]}" > "$file"
            return 0
        fi
        start=$((header + 1))
    fi

    local end=${#lines[@]}
    for ((i = start; i < ${#lines[@]}; i++)); do
        if [[ "${lines[i]}" =~ ^[[:space:]]*\[ ]]; then end=$i; break; fi
    done

    for ((i = start; i < end; i++)); do
        if [[ "${lines[i]}" =~ ^[[:space:]]*${key}[[:space:]]*= ]]; then
            lines[i]="$key = $value"
            printf '%s\n' "${lines[@]}" > "$file"
            return 0
        fi
    done

    local at=$start
    for ((i = start; i < end; i++)); do
        [[ -n "${lines[i]//[[:space:]]/}" ]] && at=$((i + 1))
    done
    lines=("${lines[@]:0:at}" "$key = $value" "${lines[@]:at}")
    printf '%s\n' "${lines[@]}" > "$file"
}

# Echoes "name|path|changed|unchanged|error" per target.
_set_config_merges() {
    local name path format settings status tmp kv rc
    while IFS='|' read -r name path format settings; do
        if [[ "$format" == "json" ]]; then
            status="$(_set_json_settings "$path" "$settings")"
            rc=$?
            case "$rc" in
                0) echo "$name|$path|$status" ;;
                2) echo "$name|$path|error: jq not installed, cannot merge JSON" ;;
                *) echo "$name|$path|error: wrong existing value or invalid JSON, edit by hand" ;;
            esac
            continue
        fi

        tmp="$(mktemp)"
        [[ -f "$path" ]] && cp "$path" "$tmp"
        for kv in $settings; do
            _set_toml_key "$tmp" "${kv%%=*}" "${kv#*=}"
        done

        if [[ -f "$path" ]] && cmp -s "$tmp" "$path"; then
            echo "$name|$path|unchanged"
        else
            _backup_merge_file "$path"
            mkdir -p "$(dirname "$path")"
            cp "$tmp" "$path"
            echo "$name|$path|changed"
        fi
        rm -f "$tmp"
    done < <(_config_merge_targets)
}

# Echoes "name|path|restored|none|error" per target.
_restore_config_merges() {
    local name path format settings
    while IFS='|' read -r name path format settings; do
        if [[ -f "$path.ai-bak" ]]; then
            if mv -f "$path.ai-bak" "$path"; then
                echo "$name|$path|restored"
            else
                echo "$name|$path|error"
            fi
        else
            echo "$name|$path|none"
        fi
    done < <(_config_merge_targets)
}
