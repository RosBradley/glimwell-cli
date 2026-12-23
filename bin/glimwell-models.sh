#!/bin/bash
# glimwell - Ollama models.
# Checks the installed models for updates and installs the ones picked,
# downloads models from Ollama's library, adds MLX models from Hugging Face,
# and removes models. When Ollama is off it offers to turn it on, and turns
# it off again when done.
# glimwell-models-go does the looking and the Hugging Face downloads; this
# script shows the lists and runs `ollama pull`, `ollama create` and
# `ollama rm`.

set -euo pipefail

# User state and installed tools must never run with inherited root privileges.
if [[ "$EUID" -eq 0 ]]; then
    printf '%s\n' 'Run glimwell without sudo.' >&2
    exit 1
fi

# shellcheck disable=SC2154
# External variables set by menu_paginated.sh
declare MOLE_SELECTION_RESULT

export MOLE_CURRENT_COMMAND="${MOLE_CURRENT_COMMAND:-models}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/../lib/core/common.sh"
source "$SCRIPT_DIR/../lib/ui/menu_paginated.sh"
source "$SCRIPT_DIR/../lib/glimwell/runs.sh"
source "$SCRIPT_DIR/../lib/glimwell/details.sh"

MODELS_HELPER="$SCRIPT_DIR/glimwell-models-go"
MODELS_OPEN=/usr/bin/open
MODELS_OSASCRIPT=/usr/bin/osascript
MODELS_START_WAIT=20
# Tests swap in a fake helper, open and osascript, never outside test mode.
if [[ "${MOLE_TEST_MODE:-0}" == "1" ]]; then
    MODELS_HELPER="${GLIMWELL_TEST_MODELS_HELPER:-$MODELS_HELPER}"
    MODELS_OPEN="${GLIMWELL_TEST_OPEN:-$MODELS_OPEN}"
    MODELS_OSASCRIPT="${GLIMWELL_TEST_OSASCRIPT:-$MODELS_OSASCRIPT}"
    MODELS_START_WAIT="${GLIMWELL_TEST_START_WAIT:-$MODELS_START_WAIT}"
fi
readonly MODELS_FIELD_SEP=$'\x1f'
# The models Glimwell added from Hugging Face ("name<TAB>repo<TAB>commit"),
# so Ollama models can check them with Hugging Face, and where their files
# wait while Ollama adds them.
HF_RECORD="$HOME/.config/mole/glimwell-hf-models"
# Not in ~/Library/Caches: clean sweeps Glimwell's cache there whole, and
# would take a download under way, or one kept to be picked up, with it. The
# Glimwell app keeps its downloads in the same folder and lists what's left.
HF_STAGING="$HOME/Library/Application Support/Glimwell/models/hf"
# Where they waited before; a download kept there moves when it's started again.
HF_STAGING_OLD="$HOME/Library/Caches/glimwell/models/hf"
readonly HF_REPO_RE='^[A-Za-z0-9][A-Za-z0-9._-]*/[A-Za-z0-9][A-Za-z0-9._-]*$'

MODE="update"
OLLAMA_APP=""
OLLAMA_CLI=""
OLLAMA_RUNNING=0
MAC_MEMORY=0
# 1 on Apple silicon, where MLX versions of models run.
MODELS_APPLE_SILICON=0
# How this run turned Ollama on, to turn it off again: app, serve or "".
STARTED=""
SERVE_PID=""

# Installed models.
M_NAME=()
M_SIZE=()
M_MODIFIED=()
M_STATUS=()
M_LOADED=()
M_REPO=()
M_MLX=()
# Better versions of installed models for this Mac (glimwell-models-go
# better): the installed model, its replacement, why (mlx or newer), the
# replacement's size, whether it is MLX, and a note.
B_FROM=()
B_TO=()
B_KIND=()
B_BYTES=()
B_MLX=()
B_NOTE=()
# Models in Ollama's library.
L_NAME=()
L_CAPS=()
L_PULLS=()
L_UPDATED=()
L_INSTALLED=()
L_SIZES=()
L_MLX=()
L_BYTES=()
L_DESC=()
# The versions of the models picked for download, from their tags pages.
T_NAME=()
T_BYTES=()
T_SIZE=()
T_CONTEXT=()
T_INPUT=()
T_MLX=()
T_DEFAULT=()
T_INSTALLED=()
T_UPDATED=()
# MLX models on Hugging Face that Ollama runs.
H_REPO=()
H_FAMILY=()
H_QUANT=()
H_BYTES=()
H_DOWNLOADS=()
H_UPDATED=()
H_INSTALLED=()
H_INPUT=()
H_CREATED=()
# Exact download sizes, read when a model's details are opened.
H_EXACT=()
NOTICE_KEYS=()
NOTICE_TEXTS=()

total_done=0
total_failed=0
FAILURES=()
SUMMARY_NOTES=()
SUMMARY_SHOWN=false
# Downloads from Hugging Face that stopped partway, kept to continue.
HF_KEPT=()
# The check model hf_install has added to Ollama, while it is there; a run
# stopped then (Ctrl-C while it starts, say) removes it on the way out.
HF_TRIAL=""

cleanup() {
    if [[ -n "$HF_TRIAL" && -n "$OLLAMA_CLI" ]] && "$OLLAMA_CLI" rm "$HF_TRIAL" > /dev/null 2>&1; then
        log_operation "${MOLE_CURRENT_COMMAND:-models}" "REMOVED" "$HF_TRIAL" "unfinished check, cancelled" > /dev/null 2>&1 || true
    fi
    HF_TRIAL=""
    turn_off_if_started > /dev/null 2>&1 || true
    show_cursor
    cleanup_temp_files
}
trap cleanup EXIT
trap 'trap - EXIT; cleanup; exit 130' INT TERM

show_models_help() {
    cat << 'EOF'
Usage: glimwell models [OPTIONS]

Check your Ollama models for updates and install the ones you pick,
download new models from Ollama's library, or remove models.
Nothing starts selected; you pick. If Ollama is off, it offers to turn
it on, and turns it off again when done.

Options:
  --download        Browse ollama.com/library; a model's screen downloads its versions
  --huggingface     Browse MLX models on Hugging Face and add them to Ollama (Apple silicon)
  --remove          Pick installed models to remove
  -n, --dry-run     List, without downloading or removing anything
  --debug           Show detailed logs
  -h, --help        Show this help message
EOF
}

# Whether someone is there to answer: a terminal on both ends. Tests replace it.
interactive() {
    [[ -t 0 && -t 1 ]]
}

run_helper() {
    "$MODELS_HELPER" "$@" 2> /dev/null || true
}

spin() {
    [[ -t 1 ]] && start_inline_spinner "$1"
    return 0
}

unspin() {
    [[ -t 1 ]] && stop_inline_spinner
    return 0
}

read_status() {
    local line
    OLLAMA_APP="" OLLAMA_CLI="" OLLAMA_RUNNING=0 MAC_MEMORY=0
    while IFS= read -r line; do
        case "$line" in
            app=*) OLLAMA_APP="${line#app=}" ;;
            cli=*) OLLAMA_CLI="${line#cli=}" ;;
            running=*) OLLAMA_RUNNING="${line#running=}" ;;
            memory=*) MAC_MEMORY="${line#memory=}" ;;
            mlx=*) MODELS_APPLE_SILICON="${line#mlx=}" ;;
        esac
    done < <(run_helper status)
    [[ "$MAC_MEMORY" =~ ^[0-9]+$ ]] || MAC_MEMORY=0
}

# Make sure Ollama's service runs: offer to turn it on, then wait for it.
# Returns 1 when it can't run, 2 when the user would rather not.
ensure_ollama() {
    read_status
    if [[ -z "$OLLAMA_CLI" && -z "$OLLAMA_APP" ]]; then
        echo -e "${YELLOW}${ICON_WARNING}${NC} Ollama isn't installed on this Mac."
        echo "Get it at https://ollama.com/download, or with Homebrew: brew install --cask ollama"
        return 1
    fi
    [[ "$OLLAMA_RUNNING" == "1" ]] && return 0
    if [[ "$MODE" == "install-updates" ]]; then
        echo -e "${GRAY}Ollama is off; turning it on for the model updates, and off again after.${NC}"
    elif ! interactive; then
        echo -e "${YELLOW}${ICON_WARNING}${NC} Ollama is off."
        echo "Open the Ollama app, then run glimwell models again."
        return 1
    fi
    if [[ "$MODE" != "install-updates" ]]; then
        if [[ "${MOLE_DRY_RUN:-0}" == "1" ]]; then
            echo -e "${YELLOW}${ICON_WARNING}${NC} Ollama is off, and a dry run doesn't turn it on."
            echo "Open the Ollama app, then run this again to see its models."
            return 2
        fi

        echo -e "${GRAY}Ollama is off. It needs to be on to look at its models; it goes off again when this is done.${NC}"
        echo -ne "${PURPLE}${ICON_ARROW}${NC} Turn Ollama on?  ${GREEN}Enter${NC} turn on, ${GRAY}ESC${NC} cancel: "
        local key
        IFS= read -r -s -n1 key || key="cancel"
        printf '\n'
        case "$key" in
            "" | $'\n' | $'\r') ;;
            *)
                glimwell_note_cancel
                return 2
                ;;
        esac
    fi

    if [[ -n "$OLLAMA_APP" ]]; then
        # The app starts the service with its own settings, such as where
        # models are kept.
        "$MODELS_OPEN" -g -a "$OLLAMA_APP" 2> /dev/null || true
        STARTED="app"
    else
        local serve_log
        serve_log=$(create_temp_file)
        "$OLLAMA_CLI" serve > "$serve_log" 2>&1 &
        SERVE_PID=$!
        STARTED="serve"
    fi

    spin "Turning Ollama on..."
    local waited=0
    while ((waited < MODELS_START_WAIT * 2)); do
        read_status
        [[ "$OLLAMA_RUNNING" == "1" ]] && break
        sleep 0.5
        waited=$((waited + 1))
    done
    unspin
    if [[ "$OLLAMA_RUNNING" != "1" ]]; then
        echo -e "${YELLOW}${ICON_WARNING}${NC} Ollama didn't start within ${MODELS_START_WAIT} seconds."
        echo "Open the Ollama app, then run glimwell models again."
        turn_off_if_started || true
        return 1
    fi
    return 0
}

# Leave Ollama as it was found: off again if this run turned it on.
turn_off_if_started() {
    case "$STARTED" in
        app)
            local name="${OLLAMA_APP##*/}"
            "$MODELS_OSASCRIPT" -e "quit app \"${name%.app}\"" > /dev/null 2>&1 || true
            ;;
        serve)
            if [[ -n "$SERVE_PID" ]]; then
                kill "$SERVE_PID" 2> /dev/null || true
                wait "$SERVE_PID" 2> /dev/null || true
            fi
            ;;
        *) return 0 ;;
    esac
    STARTED=""
    SERVE_PID=""
    SUMMARY_NOTES+=("Ollama was off, so it is off again")
}

add_notice() {
    NOTICE_KEYS+=("$1")
    NOTICE_TEXTS+=("$2")
}

print_notices() {
    local i
    for ((i = 0; i < ${#NOTICE_TEXTS[@]}; i++)); do
        echo -e "${YELLOW}${ICON_WARNING}${NC} $(mole_terminal_safe_text "${NOTICE_TEXTS[i]}")"
    done
    [[ ${#NOTICE_TEXTS[@]} -eq 0 ]] || printf '\n'
}

# Read installed models ("model name size modified status loaded repo mlx");
# repo is the Hugging Face model it was added from by Glimwell, and mlx is 1
# for a model Ollama runs on its MLX engine.
load_models() {
    local kind name size modified status loaded repo mlx
    while IFS="$MODELS_FIELD_SEP" read -r kind name size modified status loaded repo mlx || [[ -n "${kind:-}" ]]; do
        case "$kind" in
            notice) add_notice "$name" "$size" ;;
            model)
                M_NAME+=("$name")
                M_SIZE+=("${size:-0}")
                M_MODIFIED+=("${modified:-0}")
                M_STATUS+=("$status")
                M_LOADED+=("${loaded:-0}")
                M_REPO+=("${repo:-}")
                M_MLX+=("${mlx:-0}")
                ;;
        esac
    done
}

# Read the library ("model name capabilities pulls updated installed sizes
# mlx bytes description"), one row per model; mlx is how many MLX versions it
# has, and bytes the download size of what its name alone downloads.
load_library() {
    local kind name caps pulls updated installed sizes mlx bytes desc
    while IFS="$MODELS_FIELD_SEP" read -r kind name caps pulls updated installed sizes mlx bytes desc || [[ -n "${kind:-}" ]]; do
        case "$kind" in
            notice) add_notice "$name" "$caps" ;;
            model)
                L_NAME+=("$name")
                L_CAPS+=("$caps")
                L_PULLS+=("$pulls")
                L_UPDATED+=("${updated:-0}")
                L_INSTALLED+=("${installed:-0}")
                L_SIZES+=("$sizes")
                L_MLX+=("${mlx:-}")
                L_BYTES+=("${bytes:-0}")
                L_DESC+=("$desc")
                ;;
        esac
    done
}

# Read the versions of the picked models ("tag name bytes size context input
# mlx default installed"). TAGS_FAILED holds the models whose tags page
# couldn't be read.
TAGS_FAILED=()
load_tags() {
    local kind name bytes size context input mlx default installed updated
    while IFS="$MODELS_FIELD_SEP" read -r kind name bytes size context input mlx default installed updated || [[ -n "${kind:-}" ]]; do
        case "$kind" in
            notice) [[ "$name" != "tags-failed" ]] || TAGS_FAILED+=("$bytes") ;;
            tag)
                T_NAME+=("$name")
                T_BYTES+=("${bytes:-0}")
                T_SIZE+=("$size")
                T_CONTEXT+=("$context")
                T_INPUT+=("$input")
                T_MLX+=("${mlx:-0}")
                T_DEFAULT+=("${default:-0}")
                T_INSTALLED+=("${installed:-0}")
                T_UPDATED+=("${updated:-0}")
                ;;
        esac
    done
}

# Read the MLX models on Hugging Face ("hf repo family quant bytes downloads
# updated installed input created").
load_hf() {
    local kind repo family quant bytes downloads updated installed input created
    while IFS="$MODELS_FIELD_SEP" read -r kind repo family quant bytes downloads updated installed input created || [[ -n "${kind:-}" ]]; do
        case "$kind" in
            notice) add_notice "$repo" "$family" ;;
            hf)
                [[ "$repo" =~ $HF_REPO_RE ]] || continue
                H_REPO+=("$repo")
                H_FAMILY+=("$family")
                H_QUANT+=("$quant")
                H_BYTES+=("${bytes:-0}")
                H_DOWNLOADS+=("${downloads:-0}")
                H_UPDATED+=("${updated:-0}")
                H_INSTALLED+=("${installed:-0}")
                H_INPUT+=("$input")
                H_CREATED+=("${created:-0}")
                ;;
        esac
    done
}

# A model whose tags page couldn't be read still offers its sizes, without
# the details the page gives.
add_plain_versions() {
    local i="$1" size
    local -a sizes=()
    [[ -z "${L_SIZES[i]}" ]] || IFS=',' read -r -a sizes <<< "${L_SIZES[i]}"
    [[ ${#sizes[@]} -gt 0 ]] || sizes=(latest)
    for size in "${sizes[@]}"; do
        T_NAME+=("${L_NAME[i]}:$size")
        T_BYTES+=(0)
        T_SIZE+=("")
        T_CONTEXT+=("")
        T_INPUT+=("")
        T_MLX+=(0)
        T_DEFAULT+=(0)
        T_INSTALLED+=(0)
        T_UPDATED+=(0)
    done
}

# The lists have hundreds of rows, so building one forks nothing: these
# helpers set TEXT, and the row builders set ROW, instead of printing for a
# $(...) to read. (With a fork per cell, 553 Hugging Face rows took 21s.)
TEXT=""
ROW=""

# A size as bytes_to_human gives it (3.30GB, 512.0MB, 20KB), or "size unknown".
size_text() {
    local bytes="$1" scaled
    if [[ ! "$bytes" =~ ^[0-9]+$ || "$bytes" -eq 0 ]]; then
        TEXT="size unknown"
    elif ((bytes >= 1000000000)); then
        scaled=$(((bytes * 100 + 500000000) / 1000000000))
        printf -v TEXT '%d.%02dGB' $((scaled / 100)) $((scaled % 100))
    elif ((bytes >= 1000000)); then
        scaled=$(((bytes * 10 + 500000) / 1000000))
        printf -v TEXT '%d.%01dMB' $((scaled / 10)) $((scaled % 10))
    elif ((bytes >= 1000)); then
        TEXT="$(((bytes + 500) / 1000))KB"
    else
        TEXT="${bytes}B"
    fi
}

human_size() {
    size_text "$1"
    printf '%s' "$TEXT"
}

# A model needs about its file size in memory, plus room for what it reads.
fit_text() {
    local bytes="$1"
    [[ "$bytes" =~ ^[0-9]+$ && "$bytes" -gt 0 && "$MAC_MEMORY" -gt 0 ]] || return 0
    local share=$((bytes * 100 / MAC_MEMORY)) memory
    memory=$(bytes_to_human "$MAC_MEMORY")
    if ((share <= 50)); then
        printf 'fits in %s memory' "$memory"
    elif ((share <= 75)); then
        printf 'tight in %s memory: close other apps first' "$memory"
    else
        printf 'too big for %s memory' "$memory"
    fi
}

# One word for whether a download fits this Mac's memory, as fit_text says.
fit_word() {
    local bytes="$1" share
    TEXT=""
    [[ "$bytes" =~ ^[0-9]+$ && "$bytes" -gt 0 && "$MAC_MEMORY" -gt 0 ]] || return 0
    share=$((bytes * 100 / MAC_MEMORY))
    if ((share <= 50)); then
        TEXT="fits"
    elif ((share <= 75)); then
        TEXT="tight"
    else
        TEXT="too big"
    fi
}

# A model's registry check in words; "short" gives the list's first column.
status_text() {
    local short="${2:-}"
    case "$1" in
        update) TEXT="update available" ;;
        current) TEXT="up to date" ;;
        local) TEXT="made on this Mac" ;;
        unknown) TEXT="couldn't check" ;;
        *) TEXT="$1" ;;
    esac
    if [[ -n "$short" ]]; then
        case "$1" in
            update) TEXT="update" ;;
            local) TEXT="made here" ;;
            unknown) TEXT="unchecked" ;;
        esac
    fi
}

# Add text to ROW, cut or padded to width, after two spaces unless it's the
# first cell. Control characters can't reach the terminal. Width counts
# characters, which is right for every name these lists show.
cell() {
    local text="$1" width="$2" chars pad=""
    [[ "$width" =~ ^[0-9]+$ ]] || width=0
    text="${text//[$'\t\n\r']/ }"
    text="${text//[[:cntrl:]]/?}"
    local LC_ALL=en_US.UTF-8
    chars=${#text}
    if ((chars > width)); then
        if ((width > 3)); then text="${text:0:width-3}..."; else text="${text:0:width}"; fi
        chars=$width
    fi
    ((chars >= width)) || printf -v pad '%*s' "$((width - chars))" ""
    ROW+="${ROW:+  }$text$pad"
}

# The same, lined up on the right, for numbers.
rcell() {
    local text="$1" width="$2" pad=""
    ((${#text} >= width)) || printf -v pad '%*s' "$((width - ${#text}))" ""
    ROW+="${ROW:+  }$pad$text"
}

# The terminal's width: COLUMNS, else the terminal itself, else 100.
terminal_cols() {
    local cols="${COLUMNS:-}"
    if [[ ! "$cols" =~ ^[0-9]+$ ]]; then
        cols=$(stty size < /dev/tty 2> /dev/null) || cols=""
        cols="${cols##* }"
    fi
    [[ "$cols" =~ ^[0-9]+$ && "$cols" -gt 0 ]] || cols=100
    printf '%s' "$cols"
}

# The width of the longest name, at least 12 and at most MODELS_NAME_MAX.
name_width() {
    local width=12 name LC_ALL=en_US.UTF-8
    for name in "$@"; do
        ((${#name} <= width)) || width=${#name}
    done
    ((width <= ${MODELS_NAME_MAX:-36})) || width=${MODELS_NAME_MAX:-36}
    printf '%s' "$width"
}

# The name column's width in a list whose other columns take $1 cells: the
# longest name ($3...), cut to the room the window leaves after the row's
# $2 leading cells (arrow and checkbox), and at least 12.
fit_name_width() {
    local others="$1" lead="$2" room longest
    shift 2
    longest=$(name_width "$@")
    room=$(($(terminal_cols) - lead - others - 1))
    ((room >= 12)) || room=12
    ((room <= longest)) || room=$longest
    printf '%s' "$room"
}

# Whether the library shows its Sizes column: it goes first when the window
# is too narrow for the rest, so the dates stay whole.
LIB_SHOW_SIZES=1

# The library's name width (LIB_NAME_W), after its other columns: Status 9,
# MLX 3 on Apple silicon, Size 8, Sizes 12, Pulls 6, Updated 10, two spaces
# between, and $1 leading cells. A window too narrow for a 16-cell name
# drops the Sizes column (LIB_SHOW_SIZES).
LIB_NAME_W=12
library_fit() {
    local lead="$1" others=45 cells=6
    if [[ "${MODELS_APPLE_SILICON:-0}" == "1" ]]; then
        others=$((others + 3))
        cells=$((cells + 1))
    fi
    LIB_SHOW_SIZES=1
    LIB_NAME_W=$(fit_name_width "$((others + 2 * (cells - 1)))" "$lead" "${L_NAME[@]}")
    if ((LIB_NAME_W < 16 && LIB_NAME_W < $(name_width "${L_NAME[@]}"))); then
        LIB_SHOW_SIZES=0
        LIB_NAME_W=$(fit_name_width "$((others - 12 + 2 * (cells - 2)))" "$lead" "${L_NAME[@]}")
    fi
}

# An installed model: its status first, on Apple silicon MLX when Ollama runs
# it on its MLX engine, then name, size, and whether it's in use or came from
# Hugging Face.
model_row_text() {
    local i="$1" width="$2" extra mlx=""
    size_text "${M_SIZE[i]}"
    extra="$TEXT"
    [[ "${M_LOADED[i]}" != "1" ]] || extra+=" · in use"
    [[ -z "${M_REPO[i]:-}" ]] || extra+=" · from Hugging Face"
    ROW=""
    status_text "${M_STATUS[i]}" short
    cell "$TEXT" 10
    if [[ "${MODELS_APPLE_SILICON:-0}" == "1" ]]; then
        [[ "${M_MLX[i]:-0}" != "1" ]] || mlx="MLX"
        cell "$mlx" 3
    fi
    cell "${M_NAME[i]}" "$width"
    ROW+="  $extra"
}

# Each list's column headings, built with its rows' cells so they line up;
# they set COLUMNS_HEADER, which pick shows under the search line.
COLUMNS_HEADER=""
model_header() {
    ROW=""
    cell "Status" 10
    [[ "${MODELS_APPLE_SILICON:-0}" != "1" ]] || cell "MLX" 3
    cell "Name" "$1"
    ROW+="  Size"
    COLUMNS_HEADER="$ROW"
}

library_header() {
    ROW=""
    cell "Status" 9
    [[ "${MODELS_APPLE_SILICON:-0}" != "1" ]] || cell "MLX" 3
    cell "Name" "$1"
    rcell "Size" 8
    [[ "$LIB_SHOW_SIZES" != "1" ]] || cell "Sizes" 12
    rcell "Pulls" 6
    cell "Updated" 10
    COLUMNS_HEADER="$ROW"
}

tag_header() {
    ROW=""
    cell "Status" 9
    cell "Memory" 7
    cell "Version" "$1"
    cell "Size" 11
    cell "Updated" 9
    if [[ "$VER_SHOW_CI" == "1" ]]; then
        cell "Context" 7
        cell "Input" 12
    fi
    [[ "${MODELS_APPLE_SILICON:-0}" != "1" ]] || ROW+="  MLX"
    COLUMNS_HEADER="$ROW"
}

hf_header() {
    ROW=""
    cell "Status" 7
    cell "Name" "$1"
    cell "Bits" 6
    cell "Size" 9
    cell "Can do" 6
    rcell "Downloads" 9
    cell "Published" 10
    COLUMNS_HEADER="$ROW"
}

# The sizes a model comes in: "8b, 70b", or the smallest to the largest.
sizes_text() {
    local -a sizes=()
    TEXT=""
    [[ -n "$1" ]] || return 0
    IFS=',' read -r -a sizes <<< "$1"
    if [[ ${#sizes[@]} -le 2 ]]; then
        TEXT="${1//,/, }"
    else
        TEXT="${sizes[0]}–${sizes[${#sizes[@]} - 1]}"
    fi
}

# A library model: installed first, and on Apple silicon MLX when it has MLX
# versions, then name, the download size of what its name alone downloads,
# its sizes, pulls and when Ollama last updated it. What it can do is on its
# screen.
library_row_text() {
    local i="$1" width="$2" mlx="" status=""
    [[ "${L_INSTALLED[i]}" != "1" ]] || status="installed"
    ROW=""
    cell "$status" 9
    if [[ "${MODELS_APPLE_SILICON:-0}" == "1" ]]; then
        [[ ! "${L_MLX[i]:-}" =~ ^[1-9][0-9]*$ ]] || mlx="MLX"
        cell "$mlx" 3
    fi
    cell "${L_NAME[i]}" "$width"
    TEXT=""
    [[ ! "${L_BYTES[i]:-0}" =~ ^[1-9][0-9]*$ ]] || size_text "${L_BYTES[i]}"
    rcell "$TEXT" 8
    if [[ "$LIB_SHOW_SIZES" == "1" ]]; then
        sizes_text "${L_SIZES[i]}"
        cell "$TEXT" 12
    fi
    pulls_number "${L_PULLS[i]}"
    count_text "$TEXT"
    [[ "$TEXT" != "0" ]] || TEXT=""
    rcell "$TEXT" 6
    date_cell_text "${L_UPDATED[i]}"
    cell "$TEXT" 10
}

# The library's pull count as a number: 30.1M is 30100000, 2,538 is 2538;
# 0 when it can't be read.
pulls_number() {
    local text="${1//,/}" unit=1 whole frac=""
    TEXT=0
    case "$text" in
        *K) unit=1000 ;;
        *M) unit=1000000 ;;
        *B) unit=1000000000 ;;
    esac
    ((unit == 1)) || text="${text%?}"
    [[ "$text" =~ ^([0-9]+)(\.([0-9]))?$ ]] || return 0
    whole="${BASH_REMATCH[1]}"
    frac="${BASH_REMATCH[3]:-0}"
    TEXT=$((10#$whole * unit + 10#$frac * unit / 10))
}

# A model family as people say it: qwen3_5_moe is Qwen 3.5 MoE.
family_text() {
    case "$1" in
        qwen3_5) TEXT="Qwen 3.5" ;;
        qwen3_5_moe) TEXT="Qwen 3.5 MoE" ;;
        qwen3_5_text) TEXT="Qwen 3.5 text" ;;
        qwen4_exp) TEXT="Qwen 4 exp" ;;
        gemma4) TEXT="Gemma 4" ;;
        nemotron_h) TEXT="Nemotron H" ;;
        nemotron_h_omni) TEXT="Nemotron H omni" ;;
        lfm3) TEXT="LFM3" ;;
        lfm3_vl) TEXT="LFM3 VL" ;;
        lfm3_omni) TEXT="LFM3 omni" ;;
        lfm3_audio) TEXT="LFM3 audio" ;;
        laguna) TEXT="Laguna" ;;
        cohere2_moe) TEXT="Cohere 2 MoE" ;;
        muse_glimmer) TEXT="Muse Glimmer" ;;
        *) TEXT="$1" ;;
    esac
}

# A count with one decimal and its unit, so every row reads alike: 3.5K,
# 719.8K, 30.1M, 1.2B; under a thousand as it is.
count_text() {
    local n="$1" unit="" div=1
    TEXT=""
    [[ "$n" =~ ^[0-9]+$ ]] || return 0
    if ((n >= 1000000000)); then
        unit=B div=1000000000
    elif ((n >= 1000000)); then
        unit=M div=1000000
    elif ((n >= 1000)); then
        unit=K div=1000
    else
        TEXT="$n"
        return 0
    fi
    TEXT="$((n / div)).$((n % div * 10 / div))$unit"
}

# A date as 2026-10-14 (UTC), worked out without a fork; empty for none.
date_cell_text() {
    local t="$1" z era doe yoe y doy mp d m
    TEXT=""
    [[ "$t" =~ ^[0-9]+$ && "$t" -gt 0 ]] || return 0
    z=$((t / 86400 + 719468))
    era=$((z / 146097))
    doe=$((z - era * 146097))
    yoe=$(((doe - doe / 1460 + doe / 36524 - doe / 146096) / 365))
    y=$((yoe + era * 400))
    doy=$((doe - (365 * yoe + yoe / 4 - yoe / 100)))
    mp=$(((5 * doy + 2) / 153))
    d=$((doy - (153 * mp + 2) / 5 + 1))
    if ((mp < 10)); then m=$((mp + 3)); else m=$((mp - 9)); fi
    ((m > 2)) || y=$((y + 1))
    printf -v TEXT '%04d-%02d-%02d' "$y" "$m" "$d"
}

# What a library model can do, in short words: tools vision think.
caps_text() {
    local cap
    TEXT=""
    for cap in ${1//,/ }; do
        case "$cap" in
            thinking) cap=think ;;
            embedding) cap=embed ;;
            decision) cap=decide ;;
        esac
        TEXT+="${TEXT:+ }$cap"
    done
}

# A Hugging Face model: added, or else whether it fits, first, then name,
# quantization, about how big, vision when it reads images, downloads in
# the last month and when it was published. The family is on the details
# screen, and search finds it; most names say it anyway.
hf_row_text() {
    local i="$1" width="$2"
    ROW=""
    fit_word "${H_BYTES[i]}"
    [[ "${H_INSTALLED[i]}" != "1" ]] || TEXT="added"
    cell "$TEXT" 7
    cell "${H_REPO[i]}" "$width"
    cell "${H_QUANT[i]}" 6
    if [[ "${H_BYTES[i]}" =~ ^[1-9][0-9]*$ ]]; then
        size_text "${H_BYTES[i]}"
        TEXT="~$TEXT"
    else
        TEXT="?"
    fi
    cell "$TEXT" 9
    TEXT=""
    [[ "${H_INPUT[i]}" != *Image* ]] || TEXT="vision"
    cell "$TEXT" 6
    count_text "${H_DOWNLOADS[i]}"
    rcell "$TEXT" 9
    date_cell_text "${H_CREATED[i]:-0}"
    cell "$TEXT" 10
}

# The width left for Hugging Face names: the row's other columns take 59,
# and the list's arrow and checkbox 5. At least 20, at most 50.
hf_name_width() {
    local room longest
    room=$(($(terminal_cols) - 64))
    longest=$(MODELS_NAME_MAX=50 name_width "${H_REPO[@]}")
    ((room >= 20)) || room=20
    ((room <= longest)) || room=$longest
    printf '%s' "$room"
}

# A version: installed or latest (what the model's name alone downloads,
# which Ollama tags latest) and its memory fit first, then name, size,
# context window, input, and MLX.
tag_row_text() {
    local i="$1" width="$2" status=""
    [[ "${T_DEFAULT[i]}" != "1" ]] || status="latest"
    [[ "${T_INSTALLED[i]}" != "1" ]] || status="installed"
    ROW=""
    cell "$status" 9
    fit_word "${T_BYTES[i]}"
    cell "$TEXT" 7
    cell "${T_NAME[i]}" "$width"
    cell "${T_SIZE[i]:-?}" 11
    age_text "${T_UPDATED[i]:-0}"
    cell "$TEXT" 9
    if [[ "$VER_SHOW_CI" == "1" ]]; then
        cell "${T_CONTEXT[i]}" 7
        cell "${T_INPUT[i]}" 12
    fi
    [[ "${T_MLX[i]}" != "1" ]] || ROW+="  MLX"
}

# Whether a model's versions show their Context and Input columns, which a
# narrow window drops for the names.
VER_SHOW_CI=1

# How long ago a time was, as the tags page rounds it: "3 days", "2 weeks",
# "5 months", "2 years"; into TEXT, empty for none. NOW_EPOCH is now.
NOW_EPOCH=0
age_text() {
    local t="$1" d
    TEXT=""
    [[ "$t" =~ ^[0-9]+$ && "$t" -gt 0 && "$NOW_EPOCH" -gt 0 ]] || return 0
    d=$(((NOW_EPOCH - t) / 86400))
    ((d >= 0)) || d=0
    if ((d < 1)); then
        TEXT="today"
    elif ((d < 14)); then
        TEXT="$d day"
        ((d == 1)) || TEXT+="s"
    elif ((d < 60)); then
        TEXT="$((d / 7)) weeks"
    elif ((d < 365)); then
        TEXT="$((d / 30)) months"
    else
        TEXT="$((d / 365)) year"
        ((d < 730)) || TEXT+="s"
    fi
}

# An age's choice ids, each window it falls in: the last week, month, three
# months or year, or older; into TEXT.
AGE_CHOICES=$'ag_w\tin the last week\nag_m\tin the last month\nag_3m\tin the last 3 months\nag_y\tin the last year\nag_old\tover a year ago\nag_none\tnot known'
age_ids() {
    local t="$1" d
    if [[ ! "$t" =~ ^[0-9]+$ || "$t" -le 0 || "$NOW_EPOCH" -le 0 ]]; then
        TEXT="ag_none"
        return 0
    fi
    d=$(((NOW_EPOCH - t) / 86400))
    TEXT=""
    ((d > 7)) || TEXT+="ag_w "
    ((d > 31)) || TEXT+="ag_m "
    ((d > 92)) || TEXT+="ag_3m "
    ((d > 365)) || TEXT+="ag_y "
    ((d <= 365)) || TEXT+="ag_old"
    TEXT="${TEXT% }"
}

# The details screen of a pick list's row. DETAILS_KIND says which list it
# is; DETAILS_MAP turns a row into its model when the list shows only some.
DETAILS_KIND=""
DETAILS_MAP=()
# What D does in the pick list, shown in its keys.
DONE_LABEL=""
show_model_details() {
    local i="${DETAILS_MAP[$1]:-$1}"
    case "$DETAILS_KIND" in
        installed)
            if [[ "$i" == b:* ]]; then
                better_details "${i#b:}"
            else
                installed_details "$i"
            fi
            ;;
        hf) hf_details "$i" ;;
    esac
}

# Who makes a model, and the country it's from, for its screen: from a
# hand-kept list of the families in Ollama's library and Hugging Face's MLX
# models, by name. Empty when the model isn't on the list, never a guess.
maker_text() {
    local name="${1%%:*}" nocase=false
    name="${name##*/}"
    # Matched without regard to case, and without a fork: lists of
    # thousands of models ask for each.
    shopt -q nocasematch && nocase=true
    shopt -s nocasematch
    case "$name" in
        llama2 | llama3 | llama3.1 | llama3.2 | llama3.2-vision | llama3.3 | llama4 | codellama | llama-guard3 | llama-guard4) TEXT="Meta (United States)" ;;
        gemma* | codegemma* | shieldgemma* | embeddinggemma* | medgemma*) TEXT="Google (United States)" ;;
        qwen* | qwq* | codeqwen*) TEXT="Alibaba Cloud (China)" ;;
        mistral | mistral-nemo | mistral-small* | mistral-large* | mixtral | codestral | devstral* | magistral | ministral* | mathstral) TEXT="Mistral AI (France)" ;;
        deepseek*) TEXT="DeepSeek (China)" ;;
        phi | phi[0-9]* | orca2) TEXT="Microsoft (United States)" ;;
        granite*) TEXT="IBM (United States)" ;;
        nemotron*) TEXT="NVIDIA (United States)" ;;
        command-r* | command-a* | aya* | cohere*) TEXT="Cohere (Canada)" ;;
        gpt-oss*) TEXT="OpenAI (United States)" ;;
        olmo* | tulu*) TEXT="Ai2 (United States)" ;;
        falcon*) TEXT="Technology Innovation Institute (United Arab Emirates)" ;;
        exaone*) TEXT="LG AI Research (South Korea)" ;;
        glm* | codegeex*) TEXT="Zhipu AI (China)" ;;
        kimi*) TEXT="Moonshot AI (China)" ;;
        yi | yi-coder*) TEXT="01.AI (China)" ;;
        internlm*) TEXT="Shanghai AI Laboratory (China)" ;;
        minicpm*) TEXT="OpenBMB (China)" ;;
        smollm*) TEXT="Hugging Face (United States)" ;;
        stablelm* | stable-code*) TEXT="Stability AI (United Kingdom)" ;;
        nomic-embed*) TEXT="Nomic AI (United States)" ;;
        mxbai*) TEXT="Mixedbread (Germany)" ;;
        bge*) TEXT="BAAI (China)" ;;
        snowflake-arctic*) TEXT="Snowflake (United States)" ;;
        solar*) TEXT="Upstage (South Korea)" ;;
        lfm*) TEXT="Liquid AI (United States)" ;;
        cogito*) TEXT="Deep Cogito (United States)" ;;
        hermes3 | nous-hermes*) TEXT="Nous Research (United States)" ;;
        ernie*) TEXT="Baidu (China)" ;;
        hunyuan*) TEXT="Tencent (China)" ;;
        minimax*) TEXT="MiniMax (China)" ;;
        seed-oss*) TEXT="ByteDance (China)" ;;
        sailor*) TEXT="Sea AI Lab (Singapore)" ;;
        *) TEXT="" ;;
    esac
    [[ "$nocase" == true ]] || shopt -u nocasematch
}

date_text() {
    [[ "$1" =~ ^[0-9]+$ && "$1" -gt 0 ]] || return 0
    "$_DATE_CMD" -u -r "$1" '+%-d %B %Y' 2> /dev/null || true
}

# A model's page: ollama.com for its registry, huggingface.co for a model
# from there.
model_page() {
    local name="${1%:latest}"
    case "$name" in
        hf.co/* | */*/*) ;;
        */*) printf 'https://ollama.com/%s' "$name" ;;
        *) printf 'https://ollama.com/library/%s' "$name" ;;
    esac
}

installed_details() {
    local i="$1" in_use=""
    [[ "${M_LOADED[i]}" != "1" ]] || in_use="yes, loaded in memory now"
    detail_name "${M_NAME[i]}"
    status_text "${M_STATUS[i]}"
    detail_line "Status" "$TEXT"
    detail_line "Size on disk" "$(human_size "${M_SIZE[i]}")"
    if [[ "${M_MLX[i]:-0}" == "1" ]]; then
        detail_line "Runs on" "Ollama's MLX engine, for Apple silicon"
    else
        detail_line "Runs on" "Ollama's standard engine (GGUF), not MLX"
    fi
    detail_line "Changed" "$(date_text "${M_MODIFIED[i]}")"
    detail_line "In use" "$in_use"
    if [[ -n "${M_REPO[i]:-}" ]]; then
        detail_line "Added from" "Hugging Face, ${M_REPO[i]}"
        detail_line "Page" "https://huggingface.co/${M_REPO[i]}"
    else
        detail_line "Page" "$(model_page "${M_NAME[i]}")"
    fi
}

# The exact download size of Hugging Face model i, asked once.
hf_exact_size() {
    local i="$1" kind repo sha bytes count rest
    [[ -z "${H_EXACT[i]:-}" ]] || return 0
    H_EXACT[i]="-"
    while IFS="$MODELS_FIELD_SEP" read -r kind repo sha bytes count rest || [[ -n "${kind:-}" ]]; do
        [[ "$kind" == "files" && "$bytes" =~ ^[1-9][0-9]*$ ]] && H_EXACT[i]="$bytes $count"
    done < <(run_helper hf-files "${H_REPO[i]}" 2> /dev/null)
}

hf_details() {
    local i="$1"
    local size="" downloads="" added="" name bytes="${H_BYTES[i]}"
    name="hf.co/$(printf '%s' "${H_REPO[i]}" | LC_ALL=C tr '[:upper:]' '[:lower:]')"
    hf_exact_size "$i"
    if [[ "${H_EXACT[i]}" != "-" ]]; then
        bytes="${H_EXACT[i]%% *}"
        size="$(bytes_to_human "$bytes") in ${H_EXACT[i]#* } files"
    elif [[ "$bytes" =~ ^[1-9][0-9]*$ ]]; then
        size="about $(bytes_to_human "$bytes"); Hugging Face couldn't give the exact size"
    fi
    [[ ! "${H_DOWNLOADS[i]}" =~ ^[0-9]+$ ]] || downloads="${H_DOWNLOADS[i]} in the last month"
    [[ "${H_INSTALLED[i]}" != "1" ]] || added="yes"
    detail_name "${H_REPO[i]}"
    maker_text "${H_FAMILY[i]}"
    [[ -n "$TEXT" ]] || maker_text "${H_REPO[i]}"
    detail_line "Made by" "$TEXT"
    family_text "${H_FAMILY[i]}"
    detail_line "Family" "$TEXT"
    detail_line "Quantization" "${H_QUANT[i]}"
    detail_line "Size" "$size"
    detail_line "Memory" "$(fit_text "$bytes")"
    detail_line "Input" "${H_INPUT[i]}"
    detail_line "Downloads" "$downloads"
    detail_line "Published" "$(date_text "${H_CREATED[i]:-0}")"
    detail_line "Updated" "$(date_text "${H_UPDATED[i]}")"
    detail_line "Added" "$added"
    detail_line "In Ollama as" "$name"
    detail_line "Page" "https://huggingface.co/${H_REPO[i]}"
}

print_model_list() {
    local width i total=0
    width=$(name_width "${M_NAME[@]}")
    model_header "$width"
    echo -e "${PURPLE_BOLD}${#M_NAME[@]} models${NC}"
    printf '  %s%s%s\n' "$GRAY" "$COLUMNS_HEADER" "$NC"
    for ((i = 0; i < ${#M_NAME[@]}; i++)); do
        model_row_text "$i" "$width"
        printf '  %s\n' "$ROW"
        [[ "${M_SIZE[i]}" =~ ^[0-9]+$ ]] && total=$((total + M_SIZE[i]))
    done
    printf '\n%sTogether %s on disk; models share some files, so it may be less.%s\n' "$GRAY" "$(bytes_to_human "$total")" "$NC"
}

# Ask a yes-or-no question with Enter and ESC; a failed read cancels.
confirm() {
    local key
    echo -ne "${PURPLE}${ICON_ARROW}${NC} $1  ${GREEN}Enter${NC} confirm, ${GRAY}ESC${NC} cancel: "
    if ! IFS= read -r -s -n1 key; then
        printf '\n'
        return 1
    fi
    case "$key" in
        "" | $'\n' | $'\r')
            printf '\r\033[K\n'
            return 0
            ;;
    esac
    printf '\n'
    return 1
}

record_result() {
    local name="$1" ok="$2" action="$3" detail="$4"
    if [[ "$ok" == "true" ]]; then
        total_done=$((total_done + 1))
        log_operation "$MOLE_CURRENT_COMMAND" "$action" "$name" "$detail"
        install_result "done" "$name"
    else
        local reason
        reason=$(glimwell_run_error_line)
        reason="${reason:-ollama reported an error}"
        total_failed=$((total_failed + 1))
        FAILURES+=("$name: $reason")
        log_operation "$MOLE_CURRENT_COMMAND" "FAILED" "$name" "$reason"
        install_result failed "$name" "$reason"
    fi
}

# For Software updates: add one model's result to the file it named, as
# each model finishes, so a run that stops partway still says how the
# finished ones went. Lines are "done<TAB>name", "failed<TAB>name<TAB>reason"
# or, from write_install_results, "note<TAB>text".
install_result() {
    [[ "$MODE" == "install-updates" && -n "${GLIMWELL_MODELS_RESULTS:-}" ]] || return 0
    local IFS=$'\t'
    printf '%s\n' "$*" >> "$GLIMWELL_MODELS_RESULTS"
}

# Pull each model, with Ollama's own progress on screen.
# Each model's heading while it downloads, with how far along the run is
# (2 of 3) when there are several. Callers set PROGRESS_TOTAL first.
PROGRESS_N=0
PROGRESS_TOTAL=0
model_heading() {
    local count=""
    PROGRESS_N=$((PROGRESS_N + 1))
    ((PROGRESS_TOTAL <= 1)) || count="  ${GRAY}${PROGRESS_N} of ${PROGRESS_TOTAL}${NC}"
    echo -e "${BLUE}${ICON_ARROW} $(mole_terminal_safe_text "$1")${NC}${count}"
}

pull_models() {
    local action_detail="$1"
    shift
    local name
    GLIMWELL_RUN_ERRORS=$(create_temp_file)
    for name in "$@"; do
        model_heading "$name"
        if glimwell_run_shown "$OLLAMA_CLI" pull "$name"; then
            record_result "$name" true "REBUILT" "$action_detail"
        else
            record_result "$name" false "" ""
        fi
        printf '\n'
    done
}

show_summary() {
    local heading="$1" done_label="$2"
    local -a details=()
    [[ $total_failed -eq 0 ]] || heading="Some models did not finish"
    if [[ $total_done -gt 0 ]]; then
        details+=("$done_label ${GREEN}$total_done${NC}")
    else
        details+=("Nothing was changed")
    fi
    local item
    for item in "${FAILURES[@]+"${FAILURES[@]}"}"; do
        details+=("${ICON_WARNING} Not done: $(mole_terminal_safe_text "$item")")
    done
    for item in "${SUMMARY_NOTES[@]+"${SUMMARY_NOTES[@]}"}"; do
        details+=("$item")
    done
    print_summary_block "$heading" "${details[@]}"
    printf '\n'
    SUMMARY_SHOWN=true
}

# Where a Hugging Face model's files wait while Ollama adds it.
hf_staging_dir() {
    printf '%s/%s' "$HF_STAGING" "${1//\//--}"
}

# A download an earlier version kept in the old folder moves to the one used
# now, so starting it again still continues it. Leaves it where one is
# already in the new folder, or it isn't a plain folder.
hf_adopt_old_staging() {
    local dir="$1" old
    old="$HF_STAGING_OLD/${dir##*/}"
    [[ "$dir" == "$HF_STAGING"/* && "$dir" != *..* ]] || return 0
    [[ -d "$old" && ! -L "$old" && ! -e "$dir" ]] || return 0
    mkdir -p "$HF_STAGING" 2> /dev/null || return 0
    chmod 700 "$HF_STAGING" 2> /dev/null || true
    mv "$old" "$dir" 2> /dev/null || true
}

hf_record_remove() {
    local name="$1" line kept
    [[ -f "$HF_RECORD" ]] || return 0
    kept=$(create_temp_file)
    while IFS= read -r line || [[ -n "$line" ]]; do
        [[ "${line%%$'\t'*}" == "$name" ]] || printf '%s\n' "$line"
    done < "$HF_RECORD" > "$kept"
    cat "$kept" > "$HF_RECORD"
}

hf_record_add() {
    local name="$1" repo="$2" sha="$3"
    mkdir -p "${HF_RECORD%/*}"
    hf_record_remove "$name"
    printf '%s\t%s\t%s\n' "$name" "$repo" "$sha" >> "$HF_RECORD"
}

# Remove hf_install's check model from Ollama.
hf_drop_trial() {
    [[ -n "$HF_TRIAL" ]] || return 0
    "$OLLAMA_CLI" rm "$HF_TRIAL" > /dev/null 2>&1 || true
    HF_TRIAL=""
}

# `ollama create` reads the Modelfile in the folder it runs in.
ollama_create_in() {
    (cd "$1" && "$OLLAMA_CLI" create "$2")
}

# Add one model from Hugging Face as NAME: download its files at commit SHA,
# checked, add them under a name of their own, start that once, and only
# when it works give it NAME. A model that fails leaves NAME as it was.
hf_install() {
    local repo="$1" sha="$2" name="$3" detail="$4" dir trial reason=""
    # Ollama lists a model without a tag as :latest.
    [[ "${name##*/}" == *:* ]] || name+=":latest"
    [[ "$repo" =~ $HF_REPO_RE && "$sha" =~ ^[0-9a-f]{40}$ ]] || {
        record_hf_failure "$name" "not a Hugging Face model"
        return 0
    }
    dir=$(hf_staging_dir "$repo")
    hf_adopt_old_staging "$dir"
    trial="${name%:latest}-glimwell-check"
    model_heading "$repo"
    if ! glimwell_run_shown "$MODELS_HELPER" hf-download "$repo" "$sha" "$dir"; then
        reason=$(glimwell_run_error_line)
        HF_KEPT+=("$dir")
        record_hf_failure "$name" "${reason:-the download stopped}"
        return 0
    fi
    HF_TRIAL="$trial"
    if ! glimwell_run_shown ollama_create_in "$dir" "$trial"; then
        reason=$(glimwell_run_error_line)
        hf_drop_trial
        hf_remove_staging "$dir"
        record_hf_failure "$name" "Ollama couldn't add it: ${reason:-ollama create failed}"
        return 0
    fi
    hf_remove_staging "$dir"

    spin "Starting it once to check that it works..."
    local kind key text verified=false
    while IFS="$MODELS_FIELD_SEP" read -r kind key text || [[ -n "${kind:-}" ]]; do
        case "$kind" in
            verified) verified=true ;;
            notice) reason="$text" ;;
        esac
    done < <(run_helper hf-verify "$trial")
    unspin
    if [[ "$verified" != "true" ]]; then
        hf_drop_trial
        record_hf_failure "$name" "it was removed again because ${reason:-it did not start}"
        return 0
    fi
    if ! "$OLLAMA_CLI" cp "$trial" "$name" > /dev/null 2>&1; then
        hf_drop_trial
        record_hf_failure "$name" "Ollama couldn't name it $name"
        return 0
    fi
    hf_drop_trial
    hf_record_add "$name" "$repo" "$sha"
    echo -e "${GREEN}${ICON_SUCCESS}${NC} Added as $(mole_terminal_safe_text "$name"), and it works"
    total_done=$((total_done + 1))
    log_operation "$MOLE_CURRENT_COMMAND" "REBUILT" "$name" "$detail from Hugging Face $repo at ${sha:0:7}"
    install_result "done" "$name"
    printf '\n'
}

record_hf_failure() {
    local name="$1" reason="$2"
    total_failed=$((total_failed + 1))
    FAILURES+=("$name: $reason")
    log_operation "$MOLE_CURRENT_COMMAND" "FAILED" "$name" "$reason"
    install_result failed "$name" "$reason"
    echo -e "${YELLOW}${ICON_WARNING}${NC} $(mole_terminal_safe_text "$name"): $(mole_terminal_safe_text "$reason")"
    printf '\n'
}

# The staging folder is Glimwell's own copy of the download; Ollama keeps
# its own once the model is added.
hf_remove_staging() {
    local dir="$1"
    [[ "$dir" == "$HF_STAGING"/* && "$dir" != *..* && -d "$dir" ]] || return 0
    rm -rf "$dir" # SAFE: Glimwell's own Hugging Face download folder under ~/Library/Application Support/Glimwell/models/hf, already added to Ollama
}

# Read hf-files rows ("files repo sha bytes count name") into the F_ arrays;
# a model Hugging Face couldn't give is named in a warning.
F_REPO=()
F_SHA=()
F_BYTES=()
F_NAME=()
load_hf_files() {
    local kind repo sha bytes count name
    F_REPO=() F_SHA=() F_BYTES=() F_NAME=()
    while IFS="$MODELS_FIELD_SEP" read -r kind repo sha bytes count name || [[ -n "${kind:-}" ]]; do
        case "$kind" in
            files)
                [[ "$repo" =~ $HF_REPO_RE && "$sha" =~ ^[0-9a-f]{40}$ ]] || continue
                F_REPO+=("$repo")
                F_SHA+=("$sha")
                F_BYTES+=("${bytes:-0}")
                F_NAME+=("$name")
                ;;
            notice) echo -e "${YELLOW}${ICON_WARNING}${NC} Couldn't get $(mole_terminal_safe_text "$sha") from Hugging Face." ;;
        esac
    done
}

# Download Hugging Face models again at their newest commit, each entry
# "name<TAB>repo".
update_from_hf() {
    local entry name repo j
    for entry in "$@"; do
        name="${entry%%$'\t'*}"
        repo="${entry#*$'\t'}"
        load_hf_files < <(run_helper hf-files "$repo")
        if [[ ${#F_REPO[@]} -eq 0 ]]; then
            record_hf_failure "$name" "couldn't get it from Hugging Face"
            continue
        fi
        for ((j = 0; j < ${#F_REPO[@]}; j++)); do
            hf_install "${F_REPO[j]}" "${F_SHA[j]}" "$name" "updated"
        done
    done
}

# Read the better versions ("better from to kind bytes mlx note").
load_better() {
    local kind from to why bytes mlx note
    B_FROM=() B_TO=() B_KIND=() B_BYTES=() B_MLX=() B_NOTE=()
    while IFS="$MODELS_FIELD_SEP" read -r kind from to why bytes mlx note || [[ -n "${kind:-}" ]]; do
        [[ "$kind" == "better" && -n "$from" && -n "$to" ]] || continue
        B_FROM+=("$from")
        B_TO+=("$to")
        B_KIND+=("$why")
        B_BYTES+=("${bytes:-0}")
        B_MLX+=("${mlx:-0}")
        B_NOTE+=("$note")
    done
}

# A better version's row: "better", MLX on Apple silicon when it is, the
# installed model and its replacement, the replacement's size and why.
better_row_text() {
    local k="$1" width="$2" mlx=""
    ROW=""
    cell "better" 10
    if [[ "${MODELS_APPLE_SILICON:-0}" == "1" ]]; then
        [[ "${B_MLX[k]:-0}" != "1" ]] || mlx="MLX"
        cell "$mlx" 3
    fi
    cell "${B_FROM[k]} → ${B_TO[k]}" "$width"
    size_text "${B_BYTES[k]}"
    ROW+="  $TEXT · ${B_NOTE[k]}"
}

better_details() {
    local k="$1" mlx="no"
    [[ "${B_MLX[k]:-0}" != "1" ]] || mlx="yes, runs on Ollama's MLX engine for Apple silicon"
    detail_name "${B_FROM[k]} → ${B_TO[k]}"
    detail_line "Why" "${B_NOTE[k]}"
    detail_line "Size" "$(human_size "${B_BYTES[k]}")"
    detail_line "Memory" "$(fit_text "${B_BYTES[k]}")"
    detail_line "MLX" "$mlx"
    detail_line "Replacing" "Downloads ${B_TO[k]} and starts it once to check that it works; only then is ${B_FROM[k]} removed. Ollama deletes it; it doesn't go to the Trash."
    detail_line "Page" "$(model_page "${B_TO[k]}")"
}

# Replace installed model $1 with $2: download $2, start it once to check
# that it works, and only then remove $1. A model that doesn't work is
# removed again, and $1 stays.
REPLACED=()
replace_model() {
    local from="$1" to="$2" reason="" kind key text verified=false r
    model_heading "$from → $to"
    if ! glimwell_run_shown "$OLLAMA_CLI" pull "$to"; then
        record_result "$to" false "" ""
        printf '\n'
        return 0
    fi
    spin "Starting it once to check that it works..."
    while IFS="$MODELS_FIELD_SEP" read -r kind key text || [[ -n "${kind:-}" ]]; do
        case "$kind" in
            verified) verified=true ;;
            notice) reason="$text" ;;
        esac
    done < <(run_helper hf-verify "$to")
    unspin
    if [[ "$verified" != "true" ]]; then
        "$OLLAMA_CLI" rm "$to" > /dev/null 2>&1 || true
        record_hf_failure "$from" "kept: $to was removed again because ${reason:-it did not start}"
        return 0
    fi
    log_operation "$MOLE_CURRENT_COMMAND" "REBUILT" "$to" "downloaded to replace $from"
    # Picked twice (an MLX version and a newer one): the second keeps both.
    for r in "${REPLACED[@]+"${REPLACED[@]}"}"; do
        if [[ "$r" == "$from" ]]; then
            echo -e "${GREEN}${ICON_SUCCESS}${NC} Added $(mole_terminal_safe_text "$to"); $(mole_terminal_safe_text "$from") was already replaced"
            total_done=$((total_done + 1))
            printf '\n'
            return 0
        fi
    done
    "$OLLAMA_CLI" stop "$from" > /dev/null 2>&1 || true
    if "$OLLAMA_CLI" rm "$from" > /dev/null 2>&1; then
        REPLACED+=("$from")
        [[ -z "$(hf_record_repo "$from")" ]] || hf_record_remove "$from"
        log_operation "$MOLE_CURRENT_COMMAND" "REMOVED" "$from" "replaced by $to"
        echo -e "${GREEN}${ICON_SUCCESS}${NC} Replaced $(mole_terminal_safe_text "$from") with $(mole_terminal_safe_text "$to"), and it works"
    else
        echo -e "${YELLOW}${ICON_WARNING}${NC} Added $(mole_terminal_safe_text "$to"), and it works, but Ollama couldn't remove $(mole_terminal_safe_text "$from")"
    fi
    total_done=$((total_done + 1))
    printf '\n'
}

# Update: check every model with its registry, then pull the picked ones.
run_update() {
    spin "Checking models with Ollama's registry..."
    load_models < <(run_helper list --check)
    unspin
    print_notices
    if has_notice service-failed; then
        return 1
    fi
    if [[ ${#M_NAME[@]} -eq 0 ]]; then
        echo -e "${GREEN}${ICON_SUCCESS}${NC} No models installed. Download one with Add Ollama models."
        return 0
    fi
    # Better versions for this Mac: MLX ones, and newer generations.
    spin "Looking for better versions for this Mac..."
    load_better < <(run_helper better)
    unspin

    local -a updates=()
    local i unchecked=0
    for ((i = 0; i < ${#M_NAME[@]}; i++)); do
        case "${M_STATUS[i]}" in
            update) updates+=("$i") ;;
            unknown) unchecked=$((unchecked + 1)) ;;
        esac
    done
    local unchecked_note=""
    ((unchecked == 0)) || unchecked_note="${YELLOW}${ICON_WARNING}${NC} Couldn't check $unchecked of ${#M_NAME[@]} models with their registry. Check the internet connection, then try again."
    if [[ "${MOLE_DRY_RUN:-0}" == "1" || $((${#updates[@]} + ${#B_FROM[@]})) -eq 0 ]] || ! interactive; then
        print_model_list
        if [[ -n "$unchecked_note" ]]; then
            printf '\n'
            echo -e "$unchecked_note"
        elif [[ ${#updates[@]} -eq 0 ]]; then
            printf '\n'
            echo -e "${GREEN}${ICON_SUCCESS}${NC} No updates: every model the registry knows is up to date"
        fi
        if [[ ${#B_FROM[@]} -gt 0 ]]; then
            printf '\n%sBetter versions for this Mac:%s\n' "$PURPLE_BOLD" "$NC"
            for ((i = 0; i < ${#B_FROM[@]}; i++)); do
                printf '  %s → %s  %s%s · %s%s\n' "$(mole_terminal_safe_text "${B_FROM[i]}")" "$(mole_terminal_safe_text "${B_TO[i]}")" \
                    "$GRAY" "$(human_size "${B_BYTES[i]}")" "$(mole_terminal_safe_text "${B_NOTE[i]}")" "$NC"
            done
        fi
        if [[ $((${#updates[@]} + ${#B_FROM[@]})) -gt 0 && "${MOLE_DRY_RUN:-0}" != "1" ]]; then
            printf 'Run glimwell models in a terminal to choose updates.\n'
        fi
        return 0
    fi
    [[ -z "$unchecked_note" ]] || echo -e "$unchecked_note"

    # The list: updates, then better versions ("b:N"), each row's item in
    # items for the columns, the details and what was picked.
    local -a rows=() names=() repos=() items=() better_names=()
    local width k
    for ((k = 0; k < ${#B_FROM[@]}; k++)); do
        better_names+=("${B_FROM[k]} → ${B_TO[k]}")
    done
    width=$(name_width "${M_NAME[@]}" ${better_names[@]+"${better_names[@]}"})
    model_header "$width"
    for i in ${updates[@]+"${updates[@]}"}; do
        model_row_text "$i" "$width"
        rows+=("$ROW")
        names+=("${M_NAME[i]}")
        repos+=("${M_REPO[i]:-}")
        items+=("$i")
    done
    for ((k = 0; k < ${#B_FROM[@]}; k++)); do
        better_row_text "$k" "$width"
        rows+=("$ROW")
        names+=("")
        repos+=("")
        items+=("b:$k")
    done
    local -a sizes_kb=() search=()
    for i in "${items[@]}"; do
        if [[ "$i" == b:* ]]; then
            sizes_kb+=("$((${B_BYTES[${i#b:}]:-0} / 1024))")
            search+=("${better_names[${i#b:}]} better ${B_KIND[${i#b:}]}")
        else
            sizes_kb+=("$((${M_SIZE[i]:-0} / 1024))")
            search+=("${M_NAME[i]}")
        fi
    done
    local MOLE_MENU_META_SIZEKB MOLE_MENU_FILTER_NAMES
    MOLE_MENU_META_SIZEKB=$(
        IFS=','
        printf '%s' "${sizes_kb[*]}"
    )
    MOLE_MENU_FILTER_NAMES=$(printf '%s\n' "${search[@]}")
    local -a MOLE_MENU_SORT_COLUMNS=() MOLE_MENU_SORT_KEYS=() MOLE_MENU_COL_VALUES=() MOLE_MENU_COL_CHOICES=()
    installed_columns "${items[@]}"
    local MOLE_MENU_SORT_MODE=name MOLE_MENU_SORT_REVERSE=false
    DETAILS_KIND=installed
    DETAILS_MAP=("${items[@]}")
    DONE_LABEL=Update
    if ! pick "Select model updates to install" "${rows[@]}"; then
        glimwell_note_cancel
        return 0
    fi
    local -a chosen=() from_hf=() replace=()
    for i in "${PICKED[@]}"; do
        if [[ "${items[i]}" == b:* ]]; then
            replace+=("${items[i]#b:}")
        elif [[ -n "${repos[i]}" ]]; then
            from_hf+=("${names[i]}"$'\t'"${repos[i]}")
        else
            chosen+=("${names[i]}")
        fi
    done

    echo -e "${PURPLE_BOLD}Models to update:${NC}"
    local name entry
    for name in "${chosen[@]+"${chosen[@]}"}"; do
        printf '  %s%s%s %s\n' "$GREEN" "$ICON_SUCCESS" "$NC" "$(mole_terminal_safe_text "$name")"
    done
    for entry in "${from_hf[@]+"${from_hf[@]}"}"; do
        printf '  %s%s%s %s %sfrom Hugging Face%s\n' "$GREEN" "$ICON_SUCCESS" "$NC" "$(mole_terminal_safe_text "${entry%%$'\t'*}")" "$GRAY" "$NC"
    done
    local fit
    for k in "${replace[@]+"${replace[@]}"}"; do
        fit=$(fit_text "${B_BYTES[k]}")
        printf '  %s%s%s Replace %s with %s %s%s%s · %s%s\n' "$GREEN" "$ICON_SUCCESS" "$NC" "$(mole_terminal_safe_text "${B_FROM[k]}")" "$(mole_terminal_safe_text "${B_TO[k]}")" \
            "$GRAY" "$(human_size "${B_BYTES[k]}")" "${fit:+ · $fit}" "$(mole_terminal_safe_text "${B_NOTE[k]}")" "$NC"
    done
    printf '\n'
    [[ ${#chosen[@]} -eq 0 ]] || printf '%sOllama downloads only the parts that changed.%s\n' "$GRAY" "$NC"
    [[ ${#from_hf[@]} -eq 0 ]] || printf '%sModels from Hugging Face download again in full, and replace the old version only once the new one starts.%s\n' "$GRAY" "$NC"
    [[ ${#replace[@]} -eq 0 ]] || printf "%sEach replacement downloads in full and starts once to check that it works; only then is the old model removed (Ollama deletes it; it doesn't go to the Trash).%s\n" "$GRAY" "$NC"
    if ! confirm "Update $((${#chosen[@]} + ${#from_hf[@]} + ${#replace[@]})) models"; then
        glimwell_note_cancel
        return 0
    fi
    log_operation_session_start "$MOLE_CURRENT_COMMAND"
    PROGRESS_TOTAL=$((${#chosen[@]} + ${#from_hf[@]} + ${#replace[@]}))
    [[ ${#chosen[@]} -eq 0 ]] || pull_models "updated" "${chosen[@]}"
    if [[ ${#from_hf[@]} -gt 0 ]]; then
        GLIMWELL_RUN_ERRORS=$(create_temp_file)
        update_from_hf "${from_hf[@]}"
    fi
    if [[ ${#replace[@]} -gt 0 ]]; then
        GLIMWELL_RUN_ERRORS=$(create_temp_file)
        for k in "${replace[@]}"; do
            replace_model "${B_FROM[k]}" "${B_TO[k]}"
        done
    fi
    log_operation_session_end "$MOLE_CURRENT_COMMAND" "$total_done" 0
    turn_off_if_started
    show_summary "Models updated" "Updated"
}

# The Hugging Face model a model was added from by Glimwell, or nothing.
hf_record_repo() {
    local line
    [[ -f "$HF_RECORD" ]] || return 0
    while IFS= read -r line || [[ -n "$line" ]]; do
        if [[ "${line%%$'\t'*}" == "$1" ]]; then
            line="${line#*$'\t'}"
            printf '%s' "${line%%$'\t'*}"
            return 0
        fi
    done < "$HF_RECORD"
}

# For Software updates (bin/glimwell-updates.sh), which already listed and
# confirmed these models: update each, as Ollama model updates would. Its
# session holds the log rows; each model's result goes to the file it names
# in GLIMWELL_MODELS_RESULTS as the model finishes (install_result).
run_install_updates() {
    local -a chosen=() from_hf=()
    local name repo
    for name in "$@"; do
        repo=$(hf_record_repo "$name")
        if [[ "$repo" =~ $HF_REPO_RE ]]; then
            from_hf+=("$name"$'\t'"$repo")
        else
            chosen+=("$name")
        fi
    done
    PROGRESS_TOTAL=$#
    [[ ${#chosen[@]} -eq 0 ]] || pull_models "updated" "${chosen[@]}"
    if [[ ${#from_hf[@]} -gt 0 ]]; then
        GLIMWELL_RUN_ERRORS=$(create_temp_file)
        update_from_hf "${from_hf[@]}"
    fi
    turn_off_if_started
    local dir
    for dir in "${HF_KEPT[@]+"${HF_KEPT[@]}"}"; do
        SUMMARY_NOTES+=("The downloaded part is kept in $(mole_terminal_safe_text "$dir"), so trying again continues; delete that folder to free the space instead")
    done
}

# Hand the notes of run_install_updates to Software updates, after the
# models' own results.
write_install_results() {
    local item
    for item in "${SUMMARY_NOTES[@]+"${SUMMARY_NOTES[@]}"}"; do
        install_result note "$item"
    done
}

# Join the arguments with the unit separator into TEXT: one column's sort
# keys for a pick list's MOLE_MENU_SORT_KEYS.
sort_keys() {
    local IFS=$'\x1f'
    TEXT="$*"
}

# Sort ranks, small first: an installed model's status, updates first; a
# download's fit in memory, fits first.
status_rank() {
    case "$1" in
        update) TEXT=0 ;;
        unknown) TEXT=1 ;;
        local) TEXT=2 ;;
        current) TEXT=3 ;;
        *) TEXT=4 ;;
    esac
}

fit_rank() {
    fit_word "$1"
    case "$TEXT" in
        fits) TEXT=0 ;;
        tight) TEXT=1 ;;
        "too big") TEXT=2 ;;
        *) TEXT=3 ;;
    esac
}

# The columns of a pick list being built, as the menu reads them (see
# lib/ui/menu_paginated.sh): menu_column adds one, with its spec, its sort
# keys, each item's choice ids and its choices, any of the last three empty.
# Callers declare MOLE_MENU_SORT_COLUMNS, MOLE_MENU_SORT_KEYS,
# MOLE_MENU_COL_VALUES and MOLE_MENU_COL_CHOICES local.
menu_column() {
    local i=${#MOLE_MENU_SORT_COLUMNS[@]}
    MOLE_MENU_SORT_COLUMNS+=("$1")
    MOLE_MENU_SORT_KEYS[i]="$2"
    MOLE_MENU_COL_VALUES[i]="$3"
    MOLE_MENU_COL_CHOICES[i]="$4"
}

# A list's saved filters ($1, "Label=ids;Label=ids") with field $2 set to
# ids $3.
menu_filter_set() {
    local out="" part
    local -a saved_parts=()
    IFS=';' read -r -a saved_parts <<< "$1"
    for part in ${saved_parts[@]+"${saved_parts[@]}"}; do
        [[ -z "$part" || "${part%%=*}" == "$2" ]] || out+="${out:+;}$part"
    done
    printf '%s' "${out:+$out;}$2=$3"
}

# Keep, of the choice lines in $1 ("id<TAB>label", or a group
# "+<TAB>label<TAB>ids"), those some item has, the items' ids being the
# rest of the arguments; into TEXT.
present_choices() {
    local lines="$1" line id ids keep
    shift
    local all=" $* "
    TEXT=""
    while IFS= read -r line || [[ -n "$line" ]]; do
        [[ -n "$line" ]] || continue
        keep=false
        if [[ "$line" == "+"$'\t'* ]]; then
            ids="${line##*$'\t'}"
            for id in $ids; do
                [[ "$all" != *" $id "* ]] || keep=true
            done
        else
            id="${line%%$'\t'*}"
            [[ "$all" != *" $id "* ]] || keep=true
        fi
        [[ "$keep" != true ]] || TEXT+="${TEXT:+$'\n'}$line"
    done <<< "$lines"
}

# A download size's choice ids, into TEXT: "fit" when it fits this Mac's
# memory, and its range.
SIZE_CHOICES=$'fit\tfits this Mac\nsz1\tunder 1GB\nsz4\t1-4GB\nsz8\t4-8GB\nsz16\t8-16GB\nsz32\t16-32GB\nsz99\t32GB or more\nszu\tsize unknown'
size_ids() {
    local bytes="$1" ids=""
    if [[ ! "$bytes" =~ ^[1-9][0-9]*$ ]]; then
        TEXT="szu"
        return 0
    fi
    fit_word "$bytes"
    [[ "$TEXT" != "fits" ]] || ids="fit "
    if ((bytes < 1000000000)); then
        ids+="sz1"
    elif ((bytes < 4000000000)); then
        ids+="sz4"
    elif ((bytes < 8000000000)); then
        ids+="sz8"
    elif ((bytes < 16000000000)); then
        ids+="sz16"
    elif ((bytes < 32000000000)); then
        ids+="sz32"
    else
        ids+="sz99"
    fi
    TEXT="$ids"
}

# A count's range, into TEXT: pulls on Ollama's library, or a month's
# downloads on Hugging Face (the second argument "month").
PULLS_CHOICES=$'pl4\t10M or more\npl3\t1M-10M\npl2\t100K-1M\npl1\tunder 100K'
DOWNLOADS_CHOICES=$'dl4\t100K or more\ndl3\t10K-100K\ndl2\t1K-10K\ndl1\tunder 1K'
count_ids() {
    local n="$1" kind="${2:-}"
    [[ "$n" =~ ^[0-9]+$ ]] || n=0
    if [[ "$kind" == "month" ]]; then
        if ((n >= 100000)); then TEXT=dl4; elif ((n >= 10000)); then TEXT=dl3; elif ((n >= 1000)); then TEXT=dl2; else TEXT=dl1; fi
    else
        if ((n >= 10000000)); then TEXT=pl4; elif ((n >= 1000000)); then TEXT=pl3; elif ((n >= 100000)); then TEXT=pl2; else TEXT=pl1; fi
    fi
}

# A date's month id ("m2026-11"), into TEXT; empty for none.
month_id() {
    date_cell_text "$1"
    [[ -z "$TEXT" ]] || TEXT="m${TEXT:0:7}"
}

# The month choices for these month ids, newest first, each year a group
# before its months; into TEXT.
month_choices() {
    local id year last_year="" out="" months="" month_items=""
    local -a names=(January February March April May June July August September October November December)
    local -a sorted=()
    while IFS= read -r id; do
        [[ -z "$id" ]] || sorted+=("$id")
    done < <(printf '%s\n' "$@" | LC_ALL=C sort -ru)
    for id in ${sorted[@]+"${sorted[@]}"}; do
        year="${id:1:4}"
        if [[ "$year" != "$last_year" ]]; then
            [[ -z "$last_year" ]] || out+="${out:+$'\n'}+"$'\t'"$last_year"$'\t'"$months"$'\n'"$month_items"
            last_year="$year"
            months=""
            month_items=""
        fi
        months+="${months:+ }$id"
        month_items+="${month_items:+$'\n'}$id"$'\t'"${names[10#${id:6:2} - 1]} $year"
    done
    [[ -z "$last_year" ]] || out+="${out:+$'\n'}+"$'\t'"$last_year"$'\t'"$months"$'\n'"$month_items"
    TEXT="$out"
}

# A size tag's parameters in millions: 270m is 270, 1.5b is 1500, e2b
# (Gemma's effective size) is 2000, 8x7b is 56000; 0 when it can't be read.
param_millions() {
    local t="${1#e}" n unit mult=1 whole frac=0
    TEXT=0
    if [[ "$t" =~ ^([0-9]+)x(.+)$ ]]; then
        mult="${BASH_REMATCH[1]}"
        t="${BASH_REMATCH[2]}"
    fi
    unit="${t: -1}"
    n="${t%?}"
    [[ "$n" =~ ^([0-9]+)(\.([0-9]+))?$ ]] || return 0
    whole="${BASH_REMATCH[1]}"
    [[ -z "${BASH_REMATCH[3]}" ]] || frac="${BASH_REMATCH[3]:0:1}"
    case "$unit" in
        m | M) TEXT=$((10#$whole * mult)) ;;
        b | B) TEXT=$(((10#$whole * 1000 + 10#$frac * 100) * mult)) ;;
        *) TEXT=0 ;;
    esac
}

# A library model's sizes as choice ids ("has a version of up to 8b"...)
# and its smallest size in millions, for sorting: into TEXT and PARAMS_MIN.
SIZES_CHOICES=$'le3\tup to 3b\nle8\tup to 8b\nle14\tup to 14b\nle32\tup to 32b\nle70\tup to 70b\ngt70\tover 70b'
PARAMS_MIN=0
sizes_ids() {
    local size min=0 max=0 ids="" t
    local -a sizes=()
    [[ -z "$1" ]] || IFS=',' read -r -a sizes <<< "$1"
    for size in ${sizes[@]+"${sizes[@]}"}; do
        param_millions "$size"
        ((TEXT > 0)) || continue
        ((min == 0 || TEXT < min)) && min=$TEXT
        ((TEXT > max)) && max=$TEXT
    done
    PARAMS_MIN=$min
    if ((min > 0)); then
        for t in 3 8 14 32 70; do
            ((min > t * 1000)) || ids+="${ids:+ }le$t"
        done
        ((max <= 70000)) || ids+="${ids:+ }gt70"
    fi
    TEXT="$ids"
}

# Who makes a model and its country, as two choice ids for the hidden Maker
# and Country fields; into MAKER_ID and COUNTRY_ID, with their labels in
# MAKER_LABEL and COUNTRY_LABEL. Empty when the model isn't on the list.
maker_ids() {
    maker_text "$1"
    MAKER_LABEL="${TEXT% (*}"
    COUNTRY_LABEL=""
    [[ "$TEXT" != *"("*")" ]] || COUNTRY_LABEL="${TEXT##*(}"
    COUNTRY_LABEL="${COUNTRY_LABEL%)}"
    [[ -n "$TEXT" ]] || MAKER_LABEL=""
    MAKER_ID="mk_${MAKER_LABEL//[^A-Za-z0-9]/_}"
    COUNTRY_ID="ct_${COUNTRY_LABEL//[^A-Za-z0-9]/_}"
    [[ -n "$MAKER_LABEL" ]] || MAKER_ID="mk_none"
    [[ -n "$COUNTRY_LABEL" ]] || COUNTRY_ID="ct_none"
}

# The choices of ids whose labels are kept in parallel arrays: unique, in
# label order, "not on the list" last; into TEXT. $1 is the label for none.
label_choices() {
    local none="$1" i
    shift
    local -a pairs=("$@")
    TEXT=$(printf '%s\n' "${pairs[@]}" | LC_ALL=C sort -t $'\t' -k2,2f -u | grep -v '_none'$'\t' || true)
    for i in "${pairs[@]}"; do
        if [[ "$i" == *"_none"$'\t'* ]]; then
            TEXT+="${TEXT:+$'\n'}${i%%$'\t'*}"$'\t'"$none"
            break
        fi
    done
}

# A version's tag in parts, for filtering a model's many versions: its
# parameters ("8b", "35b-a3b"; TAG_PARAMS, and TAG_PARAMS_M in millions),
# its quantization ("q4_K_M", "bf16", "mlx"; TAG_QUANT) and the rest of its
# words ("instruct", "text", "distill-llama"; TAG_VARIANT, "" for none).
tag_parts() {
    local tag="${1#*:}" word
    local -a words=()
    TAG_PARAMS="" TAG_PARAMS_M=0 TAG_QUANT="" TAG_VARIANT=""
    IFS='-' read -r -a words <<< "$tag"
    for word in ${words[@]+"${words[@]}"}; do
        case "$word" in
            [0-9]*[bBmM] | e[0-9]*[bB] | [0-9]*x[0-9]*[bB])
                if [[ -z "$TAG_PARAMS" ]]; then
                    TAG_PARAMS="$word"
                    param_millions "$word"
                    TAG_PARAMS_M=$TEXT
                    continue
                fi
                ;;
            a[0-9]*[bB])
                # The active parameters of a mixture of experts: 35b-a3b.
                if [[ -n "$TAG_PARAMS" ]]; then
                    TAG_PARAMS+="-$word"
                    continue
                fi
                ;;
            q[0-9] | q[0-9]_* | fp16 | bf16 | fp32 | fp8 | int4 | int8 | mxfp4 | mxfp8 | nvfp4 | qat | mlx)
                TAG_QUANT+="${TAG_QUANT:+-}$word"
                continue
                ;;
        esac
        TAG_VARIANT+="${TAG_VARIANT:+-}$word"
    done
}

# The columns of a list of installed models (M_ indices): Status, updates
# first; on Apple silicon MLX; Name; Size. Each filters by its values.
# Callers declare the MOLE_MENU_* column arrays local.
installed_columns() {
    local i
    local -a ranks=() status=() mlx=() sizes=()
    for i in "$@"; do
        if [[ "$i" == b:* ]]; then
            # A better version to replace a model with.
            i="${i#b:}"
            ranks+=(0)
            status+=(st_better)
            mlx+=("${B_MLX[i]:-0}")
            size_ids "${B_BYTES[i]:-0}"
            sizes+=("$TEXT")
            continue
        fi
        status_rank "${M_STATUS[i]}"
        ranks+=("$TEXT")
        case "${M_STATUS[i]}" in
            update | current | local) status+=("st_${M_STATUS[i]}") ;;
            *) status+=(st_unknown) ;;
        esac
        mlx+=("${M_MLX[i]:-0}")
        size_ids "${M_SIZE[i]}"
        sizes+=("$TEXT")
    done
    MOLE_MENU_SORT_COLUMNS=() MOLE_MENU_SORT_KEYS=() MOLE_MENU_COL_VALUES=() MOLE_MENU_COL_CHOICES=()
    local keys vals
    sort_keys "${ranks[@]}"
    keys="$TEXT"
    sort_keys "${status[@]}"
    vals="$TEXT"
    present_choices $'st_update\tupdate available\nst_better\tbetter version for this Mac\nst_current\tup to date\nst_local\tmade on this Mac\nst_unknown\tcouldn\'t check' "${status[@]}"
    menu_column "Status|num||updates first|updates last" "$keys" "$vals" "$TEXT"
    if [[ "${MODELS_APPLE_SILICON:-0}" == "1" ]]; then
        sort_keys "${mlx[@]}"
        menu_column "MLX|filter" "$TEXT" "" ""
    fi
    menu_column "Name|name" "" "" ""
    sort_keys "${sizes[@]}"
    vals="$TEXT"
    present_choices "$SIZE_CHOICES" "${sizes[@]}"
    menu_column "Size|size" "" "$vals" "$TEXT"
}

# Show a pick list; PICKED holds the picked indices. Callers set the list's
# MOLE_MENU_* options as locals. Lists with a heading line also name their
# sortable columns (MOLE_MENU_SORT_COLUMNS, MOLE_MENU_SORT_KEYS), which
# Up from the first row reaches.
PICKED=()
pick() {
    local title="$1"
    shift
    MOLE_SELECTION_RESULT=""
    PICKED=()
    # Saving with nothing picked picks nothing, never the row under the cursor.
    # Enter shows the row's details.
    local rc=0 _MOLE_MENU_KEEP_EMPTY="${PICK_KEEP_EMPTY:-true}" MOLE_MENU_DETAILS_FN="" MOLE_MENU_DONE_LABEL="${DONE_LABEL:-Save}"
    local MOLE_MENU_COLUMNS_HEADER="$COLUMNS_HEADER"
    [[ -z "$DETAILS_KIND" ]] || MOLE_MENU_DETAILS_FN=show_model_details
    hide_cursor
    paginated_multi_select "$title" "$@" || rc=$?
    show_cursor
    [[ $rc -eq 0 && -n "$MOLE_SELECTION_RESULT" ]] || return 1
    IFS=',' read -r -a PICKED <<< "$MOLE_SELECTION_RESULT"
}

# The removal list opens A-Z; S sorts by size, then by date.
pick_to_remove() {
    local -a sizes_kb=() epochs=()
    local i
    for ((i = 0; i < ${#M_NAME[@]}; i++)); do
        sizes_kb+=("$((${M_SIZE[i]:-0} / 1024))")
        epochs+=("${M_MODIFIED[i]:-0}")
    done
    local MOLE_MENU_META_SIZEKB MOLE_MENU_META_EPOCHS MOLE_MENU_FILTER_NAMES
    MOLE_MENU_META_SIZEKB=$(
        IFS=','
        printf '%s' "${sizes_kb[*]}"
    )
    MOLE_MENU_META_EPOCHS=$(
        IFS=','
        printf '%s' "${epochs[*]}"
    )
    MOLE_MENU_FILTER_NAMES=$(printf '%s\n' "${M_NAME[@]}")
    local -a MOLE_MENU_SORT_COLUMNS=() MOLE_MENU_SORT_KEYS=() MOLE_MENU_COL_VALUES=() MOLE_MENU_COL_CHOICES=() all=()
    for ((i = 0; i < ${#M_NAME[@]}; i++)); do
        all+=("$i")
    done
    installed_columns "${all[@]}"
    local MOLE_MENU_SORT_MODE=name MOLE_MENU_SORT_REVERSE=false _MOLE_MENU_SELECT_ALL=true
    DETAILS_KIND=installed
    DETAILS_MAP=()
    DONE_LABEL=Remove
    pick "Select models to remove" "$@"
}

# The lists to browse (Ollama's library and Hugging Face's MLX models) are
# single-pick: Enter opens a model's screen, which downloads it. These hold
# each list's sort, search, filters and row, so it opens again as it was
# left.
LIB_SORT_MODE=name
LIB_SORT_REVERSE=false
LIB_SEARCH=""
LIB_FILTERS=""
LIB_ITEM=""
LIB_HEADINGS=""
LIB_SORT2=""
LIB_SORT2_REVERSE=false
HFL_SORT_MODE=name
HFL_SORT_REVERSE=false
HFL_SEARCH=""
HFL_FILTERS=""
HFL_ITEM=""
HFL_HEADINGS=""
HFL_SORT2=""
HFL_SORT2_REVERSE=false
# The versions list on a model's screen keeps its sort and filters from one
# model to the next, opening smallest first.
VER_SORT_MODE=size
VER_SORT_REVERSE=true
VER_FILTERS=""
VER_ITEM=""
VER_HEADINGS=""
VER_SORT2=""
VER_SORT2_REVERSE=false
# What a model's screen asked for: prev, next, download, add, or back.
SCREEN_ACTION=""
# Whether this run has started its operation-log session.
DOWNLOAD_SESSION=false

# Pick a model from Ollama's library. Search finds a model by its name,
# what it can do, or its description; on Apple silicon, Enter on the MLX
# heading shows only the models with MLX versions.
pick_library_model() {
    # The rows wait in an array: every function called with them still in
    # the arguments copies them all, which made a long list slow to build.
    local -a list_rows=("$@")
    set --
    local -a search=() sizes_kb=() pulls=() ranks=() mlx=()
    local i words
    for ((i = 0; i < ${#L_NAME[@]}; i++)); do
        words="${L_NAME[i]} ${L_CAPS[i]//,/ } ${L_DESC[i]}"
        if [[ "${L_MLX[i]:-}" =~ ^[1-9][0-9]*$ ]]; then
            words+=" mlx"
            mlx+=(1)
        else
            mlx+=(0)
        fi
        search+=("$words")
        sizes_kb+=("$((${L_BYTES[i]:-0} / 1024))")
        pulls_number "${L_PULLS[i]}"
        pulls+=("$TEXT")
        if [[ "${L_INSTALLED[i]}" == "1" ]]; then ranks+=(0); else ranks+=(1); fi
    done
    local MOLE_MENU_META_EPOCHS MOLE_MENU_META_SIZEKB MOLE_MENU_META_COUNTS MOLE_MENU_FILTER_NAMES MOLE_MENU_COUNT_LABEL=Pulls
    MOLE_MENU_META_EPOCHS=$(
        IFS=','
        printf '%s' "${L_UPDATED[*]}"
    )
    MOLE_MENU_META_SIZEKB=$(
        IFS=','
        printf '%s' "${sizes_kb[*]}"
    )
    MOLE_MENU_META_COUNTS=$(
        IFS=','
        printf '%s' "${pulls[*]}"
    )
    MOLE_MENU_FILTER_NAMES=$(printf '%s\n' "${search[@]}")
    # Each column's values to filter by, and the fields without a column:
    # what it can do, who makes it, and the country.
    local -a st=() sz=() params=() szs=() pl=() mo=() caps=() makers=() countries=() maker_pairs=() country_pairs=()
    local cap ids
    for ((i = 0; i < ${#L_NAME[@]}; i++)); do
        if [[ "${L_INSTALLED[i]}" == "1" ]]; then st+=(inst); else st+=(notinst); fi
        size_ids "${L_BYTES[i]:-0}"
        sz+=("$TEXT")
        sizes_ids "${L_SIZES[i]}"
        szs+=("$TEXT")
        if ((PARAMS_MIN > 0)); then params+=("$PARAMS_MIN"); else params+=(999999999); fi
        count_ids "${pulls[i]}"
        pl+=("$TEXT")
        month_id "${L_UPDATED[i]}"
        mo+=("$TEXT")
        ids=""
        for cap in ${L_CAPS[i]//,/ }; do
            ids+="${ids:+ }cap_$cap"
        done
        caps+=("$ids")
        maker_ids "${L_NAME[i]}"
        makers+=("$MAKER_ID")
        countries+=("$COUNTRY_ID")
        maker_pairs+=("$MAKER_ID"$'\t'"$MAKER_LABEL")
        country_pairs+=("$COUNTRY_ID"$'\t'"$COUNTRY_LABEL")
    done
    local -a MOLE_MENU_SORT_COLUMNS=() MOLE_MENU_SORT_KEYS=() MOLE_MENU_COL_VALUES=() MOLE_MENU_COL_CHOICES=()
    local keys vals
    sort_keys "${ranks[@]}"
    keys="$TEXT"
    sort_keys "${st[@]}"
    vals="$TEXT"
    present_choices $'inst\tinstalled\nnotinst\tnot installed' "${st[@]}"
    menu_column "Status|num||installed first|installed last" "$keys" "$vals" "$TEXT"
    if [[ "${MODELS_APPLE_SILICON:-0}" == "1" ]]; then
        sort_keys "${mlx[@]}"
        menu_column "MLX|filter" "$TEXT" "" ""
    fi
    menu_column "Name|name" "" "" ""
    sort_keys "${sz[@]}"
    vals="$TEXT"
    present_choices "$SIZE_CHOICES" "${sz[@]}"
    menu_column "Size|size" "" "$vals" "$TEXT"
    sort_keys "${params[@]}"
    keys="$TEXT"
    sort_keys "${szs[@]}"
    vals="$TEXT"
    present_choices "$SIZES_CHOICES" "${szs[@]}"
    menu_column "Sizes|num||smallest version first|largest first" "$keys" "$vals" "$TEXT"
    sort_keys "${pl[@]}"
    vals="$TEXT"
    present_choices "$PULLS_CHOICES" "${pl[@]}"
    menu_column "Pulls|count" "" "$vals" "$TEXT"
    sort_keys "${mo[@]}"
    vals="$TEXT"
    month_choices "${mo[@]}"
    menu_column "Updated|date:desc" "" "$vals" "$TEXT"
    sort_keys "${caps[@]}"
    vals="$TEXT"
    local cap_lines=""
    for cap in $(printf '%s\n' ${caps[@]+${caps[@]}} | LC_ALL=C sort -u); do
        caps_text "${cap#cap_}"
        cap_lines+="${cap_lines:+$'\n'}$cap"$'\t'"$TEXT"
    done
    menu_column "Can do|none|hidden" "" "$vals" "$cap_lines"
    sort_keys "${makers[@]}"
    vals="$TEXT"
    label_choices "Not on Glimwell's list" "${maker_pairs[@]}"
    menu_column "Maker|none|hidden" "" "$vals" "$TEXT"
    sort_keys "${countries[@]}"
    vals="$TEXT"
    label_choices "Not on Glimwell's list" "${country_pairs[@]}"
    menu_column "Country|none|hidden" "" "$vals" "$TEXT"
    local MOLE_MENU_SORT_MODE="$LIB_SORT_MODE" MOLE_MENU_SORT_REVERSE="$LIB_SORT_REVERSE"
    local MOLE_MENU_SORT2_MODE="$LIB_SORT2" MOLE_MENU_SORT2_REVERSE="$LIB_SORT2_REVERSE"
    local MOLE_MENU_SEARCH="$LIB_SEARCH" MOLE_MENU_COLUMN_FILTERS="$LIB_FILTERS" MOLE_MENU_START_ITEM="$LIB_ITEM" MOLE_MENU_VIEW_ORDER="" MOLE_MENU_HEADINGS_USED="$LIB_HEADINGS"
    local MOLE_MENU_SINGLE=true MOLE_MENU_ENTER_LABEL="Versions" MOLE_MENU_CANCEL_LABEL="Done"
    local title="Ollama's library"
    [[ "${MODELS_APPLE_SILICON:-0}" != "1" ]] || title+="; MLX: has versions for Apple silicon"
    DETAILS_KIND=""
    local rc=0
    pick "$title" "${list_rows[@]}" || rc=$?
    LIB_SORT_MODE="$MOLE_MENU_SORT_MODE" LIB_SORT_REVERSE="$MOLE_MENU_SORT_REVERSE"
    LIB_SORT2="$MOLE_MENU_SORT2_MODE" LIB_SORT2_REVERSE="$MOLE_MENU_SORT2_REVERSE"
    LIB_SEARCH="$MOLE_MENU_SEARCH" LIB_FILTERS="$MOLE_MENU_COLUMN_FILTERS"
    LIB_ITEM="$MOLE_MENU_START_ITEM" LIB_HEADINGS="$MOLE_MENU_HEADINGS_USED"
    return "$rc"
}

# A library model's name as family, generation and kind, as the helper's
# better.go splits it: qwen2.5-coder is "qwen", "2.5" and "-coder"; into
# GEN_PREFIX, GEN_VERSION and GEN_SUFFIX, false for a name without one.
model_gen() {
    [[ "$1" =~ ^([a-z][a-z-]*[a-z-])([0-9]+(\.[0-9]+)*)(-[a-z0-9.-]+)?$ || "$1" =~ ^([a-z])([0-9]+(\.[0-9]+)*)(-[a-z0-9.-]+)?$ ]] || return 1
    GEN_PREFIX="${BASH_REMATCH[1]}"
    GEN_VERSION="${BASH_REMATCH[2]}"
    GEN_SUFFIX="${BASH_REMATCH[4]}"
}

# Whether generation $1 is newer than $2, part by part: 3.10 is newer
# than 3.9, and 3.5 than 3.
gen_newer() {
    local -a a=() b=()
    local i x y
    IFS='.' read -r -a a <<< "$1"
    IFS='.' read -r -a b <<< "$2"
    for ((i = 0; i < ${#a[@]} || i < ${#b[@]}; i++)); do
        x="${a[i]:-}"
        y="${b[i]:-}"
        # Equal so far: the one with more parts is newer.
        [[ -n "$x" ]] || return 1
        [[ -n "$y" ]] || return 0
        ((10#$x == 10#$y)) && continue
        ((10#$x > 10#$y))
        return
    done
    return 1
}

# The newest generation of library model $1 in the library ("qwen3.8" for
# qwen3.5), into TEXT; empty when it is the newest.
newer_generation_name() {
    local prefix suffix version best="" best_version="" name
    TEXT=""
    model_gen "$1" || return 0
    prefix="$GEN_PREFIX" suffix="$GEN_SUFFIX" version="$GEN_VERSION"
    for name in "${L_NAME[@]}"; do
        model_gen "$name" || continue
        [[ "$GEN_PREFIX" == "$prefix" && "$GEN_SUFFIX" == "$suffix" ]] || continue
        gen_newer "$GEN_VERSION" "$version" || continue
        if [[ -z "$best" ]] || gen_newer "$GEN_VERSION" "$best_version"; then
            best="$name"
            best_version="$GEN_VERSION"
        fi
    done
    TEXT="$best"
}

# The lines above a model's versions: who makes it, its pulls and date, its
# description, what it can do and its page, each fitted to the window.
model_intro() {
    local i="$1" failed="$2" width line parts=""
    width=$(($(terminal_cols) - 2))
    ((width >= 20)) || width=20
    maker_text "${L_NAME[i]}"
    [[ -z "$TEXT" ]] || parts="$TEXT"
    [[ -z "${L_PULLS[i]}" ]] || parts+="${parts:+ · }${L_PULLS[i]} pulls"
    line=$(date_text "${L_UPDATED[i]}")
    [[ -z "$line" ]] || parts+="${parts:+ · }updated $line"
    [[ -z "$parts" ]] || printf '%s%s%s\n' "$GRAY" "$(truncate_by_display_width "$parts" "$width")" "$NC"
    if [[ -n "${L_DESC[i]}" ]]; then
        mole_terminal_safe_text "${L_DESC[i]}" | fold -s -w "$width"
        printf '\n'
    fi
    parts=""
    caps_text "${L_CAPS[i]}"
    [[ -z "$TEXT" ]] || parts="Can do: ${TEXT// /, }"
    parts+="${parts:+ · }$(model_page "${L_NAME[i]}")"
    printf '%s%s%s\n' "$GRAY" "$(truncate_by_display_width "$parts" "$width")" "$NC"
    printf '%s%s%s\n' "$GRAY" "$(truncate_by_display_width "latest: the version ollama pull ${L_NAME[i]} downloads" "$width")" "$NC"
    newer_generation_name "${L_NAME[i]}"
    if [[ -n "$TEXT" ]]; then
        printf '%s%s%s\n' "$YELLOW" "$(truncate_by_display_width "A newer generation is in the library: $TEXT" "$width")" "$NC"
    fi
    if [[ "$failed" == "true" ]]; then
        printf '%s%s%s\n' "$YELLOW" "$(truncate_by_display_width "Couldn't read its versions page, so its sizes are listed without details." "$width")" "$NC"
    fi
}

# A library model's screen: its details, then its versions to download.
# Enter downloads the version under the cursor, or the ones selected with
# Space.
versions_screen() {
    local i="$1"
    local name="${L_NAME[i]}" failed=false
    T_NAME=() T_BYTES=() T_SIZE=() T_CONTEXT=() T_INPUT=() T_MLX=() T_DEFAULT=() T_INSTALLED=() T_UPDATED=()
    TAGS_FAILED=()
    spin "Reading the versions of $(mole_terminal_safe_text "$name")..."
    load_tags < <(run_helper tags "$name")
    unspin
    if [[ ${#T_NAME[@]} -eq 0 ]]; then
        failed=true
        add_plain_versions "$i"
    fi
    local -a rows=() search=() sizes_kb=() ranks=() fits=() mlx=()
    local j width words
    NOW_EPOCH=$("$_DATE_CMD" +%s 2> /dev/null || echo 0)
    # Context and Input give way to the names in a narrow window; F still
    # filters by them.
    VER_SHOW_CI=1
    width=$(fit_name_width $((9 + 7 + 11 + 9 + 7 + 12 + 5 + 12)) 5 "${T_NAME[@]}")
    if ((width < 20 && width < $(name_width "${T_NAME[@]}"))); then
        VER_SHOW_CI=0
        width=$(fit_name_width $((9 + 7 + 11 + 9 + 5 + 8)) 5 "${T_NAME[@]}")
    fi
    tag_header "$width"
    for ((j = 0; j < ${#T_NAME[@]}; j++)); do
        tag_row_text "$j" "$width"
        rows+=("$ROW")
        words="${T_NAME[j]} ${T_INPUT[j]//,/}"
        [[ "${T_MLX[j]}" != "1" ]] || words+=" mlx"
        [[ "${T_DEFAULT[j]}" != "1" ]] || words+=" latest"
        [[ "${T_INSTALLED[j]}" != "1" ]] || words+=" installed"
        search+=("$words")
        sizes_kb+=("$((${T_BYTES[j]:-0} / 1024))")
        if [[ "${T_INSTALLED[j]}" == "1" ]]; then
            ranks+=(0)
        elif [[ "${T_DEFAULT[j]}" == "1" ]]; then
            ranks+=(1)
        else
            ranks+=(2)
        fi
        fit_rank "${T_BYTES[j]}"
        fits+=("$TEXT")
        mlx+=("${T_MLX[j]:-0}")
    done
    local MOLE_MENU_META_SIZEKB MOLE_MENU_META_EPOCHS MOLE_MENU_FILTER_NAMES MOLE_MENU_INTRO
    MOLE_MENU_META_SIZEKB=$(
        IFS=','
        printf '%s' "${sizes_kb[*]}"
    )
    MOLE_MENU_META_EPOCHS=$(
        IFS=','
        printf '%s' "${T_UPDATED[*]}"
    )
    MOLE_MENU_FILTER_NAMES=$(printf '%s\n' "${search[@]}")
    MOLE_MENU_INTRO="$(model_intro "$i" "$failed")"$'\n'
    local -a st=() mem=() sz=() cx=() inp=() pm=() pmid=() vr=() qt=() pm_pairs=() ag=()
    local ids v
    for ((j = 0; j < ${#T_NAME[@]}; j++)); do
        case "${ranks[j]}" in
            0) st+=(inst) ;;
            1) st+=(latest) ;;
            *) st+=(other) ;;
        esac
        case "${fits[j]}" in
            0) mem+=(fits) ;;
            1) mem+=(tight) ;;
            2) mem+=(toobig) ;;
            *) mem+=(memunknown) ;;
        esac
        size_ids "${T_BYTES[j]:-0}"
        sz+=("$TEXT")
        v="${T_CONTEXT[j]:-}"
        cx+=("cx_${v:-none}")
        ids=""
        [[ "${T_INPUT[j]}" != *Text* ]] || ids="in_text"
        [[ "${T_INPUT[j]}" != *Image* ]] || ids+="${ids:+ }in_image"
        inp+=("${ids:-in_none}")
        age_ids "${T_UPDATED[j]:-0}"
        ag+=("$TEXT")
        tag_parts "${T_NAME[j]}"
        pm+=("${TAG_PARAMS_M:-0}")
        v="${TAG_PARAMS:-unknown}"
        pmid+=("pm_${v//[^A-Za-z0-9]/_}")
        pm_pairs+=("$TAG_PARAMS_M"$'\t'"pm_${v//[^A-Za-z0-9]/_}"$'\t'"$v")
        v="${TAG_VARIANT:-standard}"
        vr+=("vr_${v//[^A-Za-z0-9]/_}"$'\t'"$v")
        v="${TAG_QUANT:-default}"
        qt+=("qt_${v//[^A-Za-z0-9]/_}"$'\t'"$v")
    done
    local -a MOLE_MENU_SORT_COLUMNS=() MOLE_MENU_SORT_KEYS=() MOLE_MENU_COL_VALUES=() MOLE_MENU_COL_CHOICES=()
    local keys vals cx_lines=""
    sort_keys "${ranks[@]}"
    keys="$TEXT"
    sort_keys "${st[@]}"
    vals="$TEXT"
    present_choices $'inst\tinstalled\nlatest\tlatest\nother\tthe others' "${st[@]}"
    menu_column "Status|num||installed, latest first|installed, latest last" "$keys" "$vals" "$TEXT"
    sort_keys "${fits[@]}"
    keys="$TEXT"
    sort_keys "${mem[@]}"
    vals="$TEXT"
    present_choices $'fits\tfits\ntight\ttight\ntoobig\ttoo big\nmemunknown\tunknown' "${mem[@]}"
    menu_column "Memory|num||fits first|too big first" "$keys" "$vals" "$TEXT"
    menu_column "Version|name" "" "" ""
    # From F: the parts of the versions' tags, each to sort or filter by.
    local pm_lines="" vr_lines="" qt_lines="" pair
    pm_lines=$(printf '%s\n' "${pm_pairs[@]+"${pm_pairs[@]}"}" | LC_ALL=C sort -t $'\t' -k1,1n -u | cut -f2- | awk -F '\t' '!seen[$1]++')
    sort_keys "${pm[@]}"
    keys="$TEXT"
    sort_keys "${pmid[@]}"
    menu_column "Parameters|num|hidden|smallest first|largest first" "$keys" "$TEXT" "$pm_lines"
    vals=""
    for pair in "${vr[@]+"${vr[@]}"}"; do
        vals+="${vals:+$'\x1f'}${pair%%$'\t'*}"
    done
    vr_lines=$(printf '%s\n' "${vr[@]+"${vr[@]}"}" | LC_ALL=C sort -t $'\t' -k2,2f -u | awk -F '\t' '!seen[$1]++')
    menu_column "Variant|none|hidden" "" "$vals" "$vr_lines"
    vals=""
    for pair in "${qt[@]+"${qt[@]}"}"; do
        vals+="${vals:+$'\x1f'}${pair%%$'\t'*}"
    done
    qt_lines=$(printf '%s\n' "${qt[@]+"${qt[@]}"}" | LC_ALL=C sort -t $'\t' -k2,2f -u | awk -F '\t' '!seen[$1]++')
    menu_column "Quantization|none|hidden" "" "$vals" "$qt_lines"
    sort_keys "${sz[@]}"
    vals="$TEXT"
    present_choices "$SIZE_CHOICES" "${sz[@]}"
    menu_column "Size|size" "" "$vals" "$TEXT"
    sort_keys "${ag[@]}"
    vals="$TEXT"
    present_choices "$AGE_CHOICES" "${ag[@]}"
    menu_column "Updated|date:desc" "" "$vals" "$TEXT"
    sort_keys "${cx[@]}"
    vals="$TEXT"
    for v in $(printf '%s\n' "${cx[@]}" | LC_ALL=C sort -u); do
        cx_lines+="${cx_lines:+$'\n'}$v"$'\t'"${v#cx_}"
    done
    cx_lines="${cx_lines//cx_none$'\t'none/cx_none$'\t'unknown}"
    menu_column "Context|none" "" "$vals" "$cx_lines"
    sort_keys "${inp[@]}"
    vals="$TEXT"
    present_choices $'in_text\ttext\nin_image\timages\nin_none\tunknown' "${inp[@]}"
    menu_column "Input|none" "" "$vals" "$TEXT"
    if [[ "${MODELS_APPLE_SILICON:-0}" == "1" ]]; then
        sort_keys "${mlx[@]}"
        menu_column "MLX|filter" "$TEXT" "" ""
    fi
    local MOLE_MENU_SORT_MODE="$VER_SORT_MODE" MOLE_MENU_SORT_REVERSE="$VER_SORT_REVERSE"
    local MOLE_MENU_SORT2_MODE="$VER_SORT2" MOLE_MENU_SORT2_REVERSE="$VER_SORT2_REVERSE"
    local MOLE_MENU_SEARCH="" MOLE_MENU_COLUMN_FILTERS="$VER_FILTERS" MOLE_MENU_START_ITEM="$VER_ITEM" MOLE_MENU_VIEW_ORDER="" MOLE_MENU_HEADINGS_USED="$VER_HEADINGS"
    local MOLE_MENU_ENTER_LABEL="Download" MOLE_MENU_CANCEL_LABEL="Back"
    local PICK_KEEP_EMPTY=false
    DETAILS_KIND=""
    MOLE_MENU_ACTION=""
    local rc=0
    pick "$name" "${rows[@]}" || rc=$?
    VER_SORT_MODE="$MOLE_MENU_SORT_MODE" VER_SORT_REVERSE="$MOLE_MENU_SORT_REVERSE"
    VER_SORT2="$MOLE_MENU_SORT2_MODE" VER_SORT2_REVERSE="$MOLE_MENU_SORT2_REVERSE"
    VER_FILTERS="$MOLE_MENU_COLUMN_FILTERS" VER_ITEM="$MOLE_MENU_START_ITEM" VER_HEADINGS="$MOLE_MENU_HEADINGS_USED"
    case "$MOLE_MENU_ACTION" in
        save) if [[ $rc -eq 0 ]]; then SCREEN_ACTION=download; else SCREEN_ACTION=back; fi ;;
        *) SCREEN_ACTION=back ;;
    esac
}

# Start this run's operation-log session at its first download.
start_download_session() {
    [[ "$DOWNLOAD_SESSION" == "true" ]] && return 0
    DOWNLOAD_SESSION=true
    log_operation_session_start "$MOLE_CURRENT_COMMAND"
}

# After a download that failed, wait for a key so its error can be read
# before the model's screen comes back.
pause_after_failure() {
    local failed_before="$1" key
    ((total_failed > failed_before)) || return 0
    printf '\n%sPress any key to go back.%s' "$GRAY" "$NC"
    IFS= read -r -s -n1 key || true
    printf '\n'
}

# Download the versions picked on a model's screen (indices into T_), after
# one confirm; true when any downloaded.
# The MLX version of version $1 at the same size (its plain -mlx one, else
# the smallest), as an index into T_; empty when there is none.
mlx_twin_index() {
    local j="$1" k params best="" best_plain=false plain
    tag_parts "${T_NAME[j]}"
    params="$TAG_PARAMS_M"
    ((params > 0)) || return 0
    for ((k = 0; k < ${#T_NAME[@]}; k++)); do
        [[ "${T_MLX[k]}" == "1" ]] || continue
        tag_parts "${T_NAME[k]}"
        [[ "$TAG_PARAMS_M" == "$params" ]] || continue
        plain=false
        [[ "${T_NAME[k]}" != *-mlx ]] || plain=true
        if [[ -z "$best" ]] || { [[ "$plain" == true && "$best_plain" != true ]]; } ||
            { [[ "$plain" == "$best_plain" ]] && ((${T_BYTES[k]:-0} < ${T_BYTES[best]:-0})); }; then
            best=$k
            best_plain=$plain
        fi
    done
    printf '%s' "$best"
}

# On Apple silicon, a picked version that isn't MLX, where the same size
# has an MLX version, asks which to download. PICKS holds the result;
# false when cancelled.
PICKS=()
offer_mlx_versions() {
    local j k key fit picked
    PICKS=()
    for j in "$@"; do
        k=""
        if [[ "${MODELS_APPLE_SILICON:-0}" == "1" && "${T_MLX[j]}" != "1" ]]; then
            k=$(mlx_twin_index "$j")
            # Already picked too: nothing to ask.
            for picked in "$@"; do
                [[ "$picked" != "$k" ]] || k=""
            done
        fi
        if [[ -z "$k" ]]; then
            PICKS+=("$j")
            continue
        fi
        fit=$(fit_text "${T_BYTES[k]}")
        echo -e "${YELLOW}${ICON_WARNING}${NC} $(mole_terminal_safe_text "${T_NAME[j]}") isn't built for Apple silicon; $(mole_terminal_safe_text "${T_NAME[k]}") is ($(human_size "${T_BYTES[k]}")${fit:+, $fit})."
        echo -ne "${PURPLE}${ICON_ARROW}${NC} ${GREEN}Enter${NC} download the MLX one instead, ${GRAY}N${NC} this one anyway, ${GRAY}ESC${NC} cancel: "
        if ! IFS= read -r -s -n1 key; then
            printf '\n'
            return 1
        fi
        printf '\n'
        case "$key" in
            "" | $'\n' | $'\r') PICKS+=("$k") ;;
            n | N) PICKS+=("$j") ;;
            *) return 1 ;;
        esac
    done
}

download_versions() {
    local j total=0 fit done_before=$total_done failed_before=$total_failed
    local -a names=()
    offer_mlx_versions "$@" || return 1
    set -- "${PICKS[@]}"
    echo -e "${PURPLE_BOLD}Download:${NC}"
    for j in "$@"; do
        names+=("${T_NAME[j]}")
        fit=$(fit_text "${T_BYTES[j]}")
        printf '  %s%s%s %s %s%s%s%s\n' "$GREEN" "$ICON_SUCCESS" "$NC" "$(mole_terminal_safe_text "${T_NAME[j]}")" \
            "$GRAY" "$(human_size "${T_BYTES[j]}")" "${fit:+ · $fit}" "$NC"
        [[ "${T_BYTES[j]}" =~ ^[0-9]+$ ]] && total=$((total + T_BYTES[j]))
    done
    local what="${#names[@]} versions"
    [[ ${#names[@]} -ne 1 ]] || what="1 version"
    ((total == 0)) || what+=", up to $(bytes_to_human "$total")"
    confirm "Download $what" || return 1
    start_download_session
    PROGRESS_N=0
    PROGRESS_TOTAL=${#names[@]}
    pull_models "downloaded" "${names[@]}"
    pause_after_failure "$failed_before"
    ((total_done > done_before))
}

# End a browsing run: the session and summary when anything was tried, else
# straight back to the menu.
finish_browsing() {
    local heading="$1" done_label="$2"
    if [[ "$DOWNLOAD_SESSION" != "true" ]]; then
        glimwell_note_cancel
        return 0
    fi
    log_operation_session_end "$MOLE_CURRENT_COMMAND" "$total_done" 0
    turn_off_if_started
    show_summary "$heading" "$done_label"
}

# Browse Ollama's library: the list, each model's screen and its downloads,
# until the list is left.
browse_library() {
    local i width
    local -a rows=()
    library_fit 2
    width=$LIB_NAME_W
    while true; do
        library_header "$width"
        rows=()
        for ((i = 0; i < ${#L_NAME[@]}; i++)); do
            library_row_text "$i" "$width"
            rows+=("$ROW")
        done
        pick_library_model "${rows[@]}" || break
        i="${PICKED[0]}"
        VER_ITEM=""
        # A library shown only with MLX opens a model's versions shown only
        # with MLX too; Enter on its MLX heading shows them all.
        if [[ ";$LIB_FILTERS;" == *";MLX=1;"* ]]; then
            VER_FILTERS=$(menu_filter_set "$VER_FILTERS" MLX 1)
        fi
        while true; do
            versions_screen "$i"
            case "$SCREEN_ACTION" in
                download)
                    if download_versions "${PICKED[@]}"; then
                        L_INSTALLED[i]=1
                    fi
                    ;;
                *) break ;;
            esac
        done
        LIB_ITEM="$i"
    done
    finish_browsing "Models downloaded" "Downloaded"
}

# Pick a model from Hugging Face's list. Search finds a model by its name,
# family, quantization, what it reads, vision, or added.
pick_hf_model() {
    # The rows wait in an array, as in pick_library_model.
    local -a list_rows=("$@")
    set --
    local -a search=() sizes_kb=() published=() ranks=() bits=()
    local i words
    for ((i = 0; i < ${#H_REPO[@]}; i++)); do
        family_text "${H_FAMILY[i]}"
        words="${H_REPO[i]} $TEXT ${H_FAMILY[i]} ${H_QUANT[i]} ${H_INPUT[i]//,/}"
        [[ "${H_INSTALLED[i]}" != "1" ]] || words+=" added"
        [[ "${H_INPUT[i]}" != *Image* ]] || words+=" vision"
        search+=("$words")
        sizes_kb+=("$((${H_BYTES[i]:-0} / 1024))")
        if [[ "${H_CREATED[i]:-0}" =~ ^[1-9][0-9]*$ ]]; then
            published+=("${H_CREATED[i]}")
        else
            published+=("${H_UPDATED[i]:-0}")
        fi
        # Status: added, then by fit; Bits: fewest first, unquantized by its
        # width (bf16 is 16), unknown last.
        if [[ "${H_INSTALLED[i]}" == "1" ]]; then
            ranks+=(0)
        else
            fit_rank "${H_BYTES[i]}"
            ranks+=($((TEXT + 1)))
        fi
        case "${H_QUANT[i]}" in
            [0-9]-bit | [0-9][0-9]-bit) bits+=("${H_QUANT[i]%-bit}") ;;
            bf16 | fp16) bits+=(16) ;;
            fp32) bits+=(32) ;;
            *) bits+=(99) ;;
        esac
    done
    local MOLE_MENU_META_SIZEKB MOLE_MENU_META_EPOCHS MOLE_MENU_META_COUNTS MOLE_MENU_FILTER_NAMES MOLE_MENU_COUNT_LABEL=Downloads
    MOLE_MENU_META_SIZEKB=$(
        IFS=','
        printf '%s' "${sizes_kb[*]}"
    )
    MOLE_MENU_META_EPOCHS=$(
        IFS=','
        printf '%s' "${published[*]}"
    )
    MOLE_MENU_META_COUNTS=$(
        IFS=','
        printf '%s' "${H_DOWNLOADS[*]}"
    )
    MOLE_MENU_FILTER_NAMES=$(printf '%s\n' "${search[@]}")
    local -a st=() bt=() sz=() vis=() dl=() mo=() fam=() makers=() countries=() maker_pairs=() country_pairs=() fam_pairs=()
    for ((i = 0; i < ${#H_REPO[@]}; i++)); do
        case "${ranks[i]}" in
            0) st+=(added) ;;
            1) st+=(fits) ;;
            2) st+=(tight) ;;
            3) st+=(toobig) ;;
            *) st+=(fitunknown) ;;
        esac
        bt+=("bits_${bits[i]}")
        size_ids "${H_BYTES[i]:-0}"
        sz+=("$TEXT")
        if [[ "${H_INPUT[i]}" == *Image* ]]; then vis+=(vision); else vis+=(textonly); fi
        count_ids "${H_DOWNLOADS[i]}" month
        dl+=("$TEXT")
        month_id "${published[i]}"
        mo+=("$TEXT")
        fam+=("fam_${H_FAMILY[i]:-none}")
        family_text "${H_FAMILY[i]}"
        fam_pairs+=("fam_${H_FAMILY[i]:-none}"$'\t'"${TEXT:-unknown}")
        maker_ids "${H_FAMILY[i]}"
        [[ "$MAKER_ID" != "mk_none" ]] || maker_ids "${H_REPO[i]}"
        makers+=("$MAKER_ID")
        countries+=("$COUNTRY_ID")
        maker_pairs+=("$MAKER_ID"$'\t'"$MAKER_LABEL")
        country_pairs+=("$COUNTRY_ID"$'\t'"$COUNTRY_LABEL")
    done
    local -a MOLE_MENU_SORT_COLUMNS=() MOLE_MENU_SORT_KEYS=() MOLE_MENU_COL_VALUES=() MOLE_MENU_COL_CHOICES=()
    local keys vals b bit_lines=""
    sort_keys "${ranks[@]}"
    keys="$TEXT"
    sort_keys "${st[@]}"
    vals="$TEXT"
    present_choices $'added\tadded\nfits\tfits\ntight\ttight\ntoobig\ttoo big\nfitunknown\tsize unknown' "${st[@]}"
    menu_column "Status|num||added, then what fits|too big first" "$keys" "$vals" "$TEXT"
    menu_column "Name|name" "" "" ""
    sort_keys "${bits[@]}"
    keys="$TEXT"
    sort_keys "${bt[@]}"
    vals="$TEXT"
    for b in $(printf '%s\n' "${bits[@]}" | LC_ALL=C sort -nu); do
        case "$b" in
            16) bit_lines+="${bit_lines:+$'\n'}bits_16"$'\t'"16-bit (bf16, fp16)" ;;
            32) bit_lines+="${bit_lines:+$'\n'}bits_32"$'\t'"32-bit (fp32)" ;;
            99) bit_lines+="${bit_lines:+$'\n'}bits_99"$'\t'"unknown" ;;
            *) bit_lines+="${bit_lines:+$'\n'}bits_$b"$'\t'"$b-bit" ;;
        esac
    done
    menu_column "Bits|num||fewest first|most first" "$keys" "$vals" "$bit_lines"
    sort_keys "${sz[@]}"
    vals="$TEXT"
    present_choices "$SIZE_CHOICES" "${sz[@]}"
    menu_column "Size|size" "" "$vals" "$TEXT"
    sort_keys "${vis[@]}"
    vals="$TEXT"
    present_choices $'vision\treads images (vision)\ntextonly\ttext only' "${vis[@]}"
    menu_column "Can do|none" "" "$vals" "$TEXT"
    sort_keys "${dl[@]}"
    vals="$TEXT"
    present_choices "$DOWNLOADS_CHOICES" "${dl[@]}"
    menu_column "Downloads|count" "" "$vals" "$TEXT"
    sort_keys "${mo[@]}"
    vals="$TEXT"
    month_choices "${mo[@]}"
    menu_column "Published|date:desc" "" "$vals" "$TEXT"
    sort_keys "${fam[@]}"
    vals="$TEXT"
    label_choices "unknown" "${fam_pairs[@]}"
    menu_column "Family|none|hidden" "" "$vals" "$TEXT"
    sort_keys "${makers[@]}"
    vals="$TEXT"
    label_choices "Not on Glimwell's list" "${maker_pairs[@]}"
    menu_column "Maker|none|hidden" "" "$vals" "$TEXT"
    sort_keys "${countries[@]}"
    vals="$TEXT"
    label_choices "Not on Glimwell's list" "${country_pairs[@]}"
    menu_column "Country|none|hidden" "" "$vals" "$TEXT"
    local MOLE_MENU_SORT_MODE="$HFL_SORT_MODE" MOLE_MENU_SORT_REVERSE="$HFL_SORT_REVERSE"
    local MOLE_MENU_SORT2_MODE="$HFL_SORT2" MOLE_MENU_SORT2_REVERSE="$HFL_SORT2_REVERSE"
    local MOLE_MENU_SEARCH="$HFL_SEARCH" MOLE_MENU_COLUMN_FILTERS="$HFL_FILTERS" MOLE_MENU_START_ITEM="$HFL_ITEM" MOLE_MENU_VIEW_ORDER="" MOLE_MENU_HEADINGS_USED="$HFL_HEADINGS"
    local MOLE_MENU_SINGLE=true MOLE_MENU_ENTER_LABEL="Details" MOLE_MENU_CANCEL_LABEL="Done"
    DETAILS_KIND=""
    local rc=0
    pick "MLX models on Hugging Face" "${list_rows[@]}" || rc=$?
    HFL_SORT_MODE="$MOLE_MENU_SORT_MODE" HFL_SORT_REVERSE="$MOLE_MENU_SORT_REVERSE"
    HFL_SORT2="$MOLE_MENU_SORT2_MODE" HFL_SORT2_REVERSE="$MOLE_MENU_SORT2_REVERSE"
    HFL_SEARCH="$MOLE_MENU_SEARCH" HFL_FILTERS="$MOLE_MENU_COLUMN_FILTERS"
    HFL_ITEM="$MOLE_MENU_START_ITEM" HFL_HEADINGS="$MOLE_MENU_HEADINGS_USED"
    return "$rc"
}

# A Hugging Face model's screen: its details, with Enter to add it to
# Ollama.
hf_screen() {
    local i="$1" name row bytes cols
    spin "Getting $(mole_terminal_safe_text "${H_REPO[i]}")'s files from Hugging Face..."
    hf_exact_size "$i"
    unspin
    cols=$(terminal_cols)
    name="hf.co/$(printf '%s' "${H_REPO[i]}" | LC_ALL=C tr '[:upper:]' '[:lower:]')"
    bytes="${H_BYTES[i]}"
    [[ "${H_EXACT[i]}" == "-" ]] || bytes="${H_EXACT[i]%% *}"
    if [[ "${H_INSTALLED[i]}" == "1" ]]; then
        row="Add again as $name, with Hugging Face's newest files"
    else
        row="Add to Ollama as $name"
    fi
    [[ ! "$bytes" =~ ^[1-9][0-9]*$ ]] || row+=" · $(bytes_to_human "$bytes")"
    local MOLE_MENU_INTRO
    MOLE_MENU_INTRO="$(MOLE_MENU_DETAILS_WIDTH="$cols" hf_details "$i" | sed '1,2d')"$'\n'
    local -a MOLE_MENU_SORT_COLUMNS=() MOLE_MENU_SORT_KEYS=() MOLE_MENU_COL_VALUES=() MOLE_MENU_COL_CHOICES=()
    local MOLE_MENU_SINGLE=true MOLE_MENU_ENTER_LABEL="Add" MOLE_MENU_CANCEL_LABEL="Back"
    local MOLE_MENU_SEARCH="" MOLE_MENU_COLUMN_FILTERS="" MOLE_MENU_START_ITEM="" MOLE_MENU_VIEW_ORDER="" MOLE_MENU_SORT_MODE=name MOLE_MENU_SORT_REVERSE=false
    COLUMNS_HEADER=""
    DETAILS_KIND=""
    MOLE_MENU_ACTION=""
    local rc=0
    pick "${H_REPO[i]}" "$row" || rc=$?
    case "$MOLE_MENU_ACTION" in
        open) if [[ $rc -eq 0 ]]; then SCREEN_ACTION=add; else SCREEN_ACTION=back; fi ;;
        *) SCREEN_ACTION=back ;;
    esac
}

# Add Hugging Face model $1 to Ollama, after one confirm; true when added.
add_hf_model() {
    local i="$1" fit done_before=$total_done failed_before=$total_failed
    spin "Getting $(mole_terminal_safe_text "${H_REPO[i]}")'s newest files from Hugging Face..."
    load_hf_files < <(run_helper hf-files "${H_REPO[i]}")
    unspin
    if [[ ${#F_REPO[@]} -eq 0 ]]; then
        pause_after_failure -1
        return 1
    fi
    fit=$(fit_text "${F_BYTES[0]}")
    echo -e "${PURPLE_BOLD}Add from Hugging Face:${NC}"
    printf '  %s%s%s %s %s%s%s · as %s%s\n' "$GREEN" "$ICON_SUCCESS" "$NC" "$(mole_terminal_safe_text "${F_REPO[0]}")" \
        "$GRAY" "$(human_size "${F_BYTES[0]}")" "${fit:+ · $fit}" "$(mole_terminal_safe_text "${F_NAME[0]}")" "$NC"
    printf "\n%sEach file is checked against Hugging Face. While it's added it needs twice its size free: the download, then Ollama's copy; the download is deleted once Ollama has it. It's started once to check that it works, and removed again if it doesn't.%s\n" "$GRAY" "$NC"
    confirm "Add it" || return 1
    start_download_session
    GLIMWELL_RUN_ERRORS=$(create_temp_file)
    PROGRESS_N=0
    PROGRESS_TOTAL=1
    hf_install "${F_REPO[0]}" "${F_SHA[0]}" "${F_NAME[0]}" "added"
    pause_after_failure "$failed_before"
    ((total_done > done_before))
}

# Browse Hugging Face's MLX models: the list, each model's screen and the
# models added, until the list is left.
browse_hf() {
    local i width dir
    local -a rows=()
    width=$(hf_name_width)
    while true; do
        hf_header "$width"
        rows=()
        for ((i = 0; i < ${#H_REPO[@]}; i++)); do
            hf_row_text "$i" "$width"
            rows+=("$ROW")
        done
        pick_hf_model "${rows[@]}" || break
        i="${PICKED[0]}"
        while true; do
            hf_screen "$i"
            case "$SCREEN_ACTION" in
                add) if add_hf_model "$i"; then H_INSTALLED[i]=1; fi ;;
                *) break ;;
            esac
        done
        HFL_ITEM="$i"
    done
    for dir in "${HF_KEPT[@]+"${HF_KEPT[@]}"}"; do
        SUMMARY_NOTES+=("The downloaded part is kept in $(mole_terminal_safe_text "$dir"), so trying again continues; delete that folder to free the space instead")
    done
    finish_browsing "Models added" "Added"
}

# Remove: pick installed models and remove them with `ollama rm`.
run_remove() {
    # The registry check tells which models can be downloaded again.
    spin "Checking models with Ollama's registry..."
    load_models < <(run_helper list --check)
    unspin
    print_notices
    if has_notice service-failed; then
        return 1
    fi
    if [[ ${#M_NAME[@]} -eq 0 ]]; then
        echo -e "${GREEN}${ICON_SUCCESS}${NC} No models installed"
        return 0
    fi
    if [[ "${MOLE_DRY_RUN:-0}" == "1" ]] || ! interactive; then
        print_model_list
        [[ "${MOLE_DRY_RUN:-0}" == "1" ]] || printf 'Run glimwell models --remove in a terminal to choose models.\n'
        return 0
    fi

    local -a rows=()
    local i width
    width=$(name_width "${M_NAME[@]}")
    model_header "$width"
    for ((i = 0; i < ${#M_NAME[@]}; i++)); do
        model_row_text "$i" "$width"
        rows+=("$ROW")
    done
    if ! pick_to_remove "${rows[@]}"; then
        glimwell_note_cancel
        return 0
    fi

    local total=0 loaded=false
    local -a no_copy=()
    echo -e "${PURPLE_BOLD}Models to remove:${NC}"
    for i in "${PICKED[@]}"; do
        [[ "${M_SIZE[i]}" =~ ^[0-9]+$ ]] && total=$((total + M_SIZE[i]))
        [[ "${M_LOADED[i]}" == "1" ]] && loaded=true
        case "${M_STATUS[i]}" in
            current | update) ;;
            *) no_copy+=("$(mole_terminal_safe_text "${M_NAME[i]}")") ;;
        esac
        printf '  %s%s%s %s %s%s%s\n' "$RED" "$ICON_ERROR" "$NC" "$(mole_terminal_safe_text "${M_NAME[i]}")" \
            "$GRAY" "$(human_size "${M_SIZE[i]}")" "$NC"
    done
    printf '\n%sFrees up to %s; models share some files, which stay while another model uses them.%s\n' "$GRAY" "$(bytes_to_human "$total")" "$NC"
    if [[ ${#no_copy[@]} -eq 0 ]]; then
        printf '%sOllama deletes them; they do not go to the Trash. You can download them again.%s\n' "$GRAY" "$NC"
    else
        printf '%sOllama deletes them; they do not go to the Trash.%s\n' "$GRAY" "$NC"
        local listed
        listed=$(printf '%s, ' "${no_copy[@]}")
        echo -e "${YELLOW}${ICON_WARNING}${NC} Made on this Mac or not found in Ollama's registry, so they may not download again: ${listed%, }"
    fi
    [[ "$loaded" != "true" ]] || printf '%sA model in use is unloaded first.%s\n' "$GRAY" "$NC"
    if ! confirm "Remove ${#PICKED[@]} models"; then
        glimwell_note_cancel
        return 0
    fi

    log_operation_session_start "$MOLE_CURRENT_COMMAND"
    GLIMWELL_RUN_ERRORS=$(create_temp_file)
    local freed=0
    for i in "${PICKED[@]}"; do
        if [[ "${M_LOADED[i]}" == "1" ]]; then
            "$OLLAMA_CLI" stop "${M_NAME[i]}" > /dev/null 2>&1 || true
        fi
        if glimwell_run_shown "$OLLAMA_CLI" rm "${M_NAME[i]}"; then
            [[ -z "${M_REPO[i]:-}" ]] || hf_record_remove "${M_NAME[i]}"
            record_result "${M_NAME[i]}" true "REMOVED" "removed with ollama rm"
            [[ "${M_SIZE[i]}" =~ ^[0-9]+$ ]] && freed=$((freed + M_SIZE[i]))
        else
            record_result "${M_NAME[i]}" false "" ""
        fi
    done
    log_operation_session_end "$MOLE_CURRENT_COMMAND" "$total_done" 0
    printf '\n'
    [[ $freed -eq 0 ]] || SUMMARY_NOTES+=("Freed up to $(bytes_to_human "$freed")")
    turn_off_if_started
    show_summary "Models removed" "Removed"
}

# Download: pick models from ollama.com/library, or type a name when the
# page can't be read.
run_download() {
    spin "Reading Ollama's model list..."
    load_library < <(run_helper library)
    unspin
    print_notices

    local -a chosen=()
    if [[ ${#L_NAME[@]} -eq 0 ]]; then
        if [[ "${MOLE_DRY_RUN:-0}" == "1" ]]; then
            echo "Nothing to list without Ollama's model list; nothing was downloaded."
            return 0
        fi
        interactive || return 1
        local typed
        echo "Type a model's name as ollama.com/library shows it, such as gemma3:4b."
        IFS= read -r -p "Model to download (empty to cancel): " typed || typed=""
        typed="${typed//[[:space:]]/}"
        if [[ -z "$typed" ]]; then
            glimwell_note_cancel
            return 0
        fi
        chosen=("$typed")
    elif [[ "${MOLE_DRY_RUN:-0}" == "1" ]] || ! interactive; then
        local i width
        library_fit 2
        width=$LIB_NAME_W
        library_header "$width"
        echo -e "${PURPLE_BOLD}${#L_NAME[@]} models in Ollama's library${NC}"
        printf '  %s%s%s\n' "$GRAY" "$COLUMNS_HEADER" "$NC"
        for ((i = 0; i < ${#L_NAME[@]}; i++)); do
            library_row_text "$i" "$width"
            printf '  %s\n' "$ROW"
        done
        return 0
    else
        browse_library
        return 0
    fi

    # Sizes come from the registry, which also says whether a typed name exists.
    spin "Getting download sizes..."
    local -a sizes=() found=()
    local kind name size
    while IFS="$MODELS_FIELD_SEP" read -r kind name size || [[ -n "${kind:-}" ]]; do
        case "$kind" in
            size)
                found+=("$name")
                sizes+=("${size:-0}")
                ;;
            notice) echo -e "${YELLOW}${ICON_WARNING}${NC} $(mole_terminal_safe_text "$size") isn't in Ollama's registry; check the name on ollama.com/library." ;;
        esac
    done < <(run_helper size "${chosen[@]}")
    unspin
    if [[ ${#found[@]} -eq 0 ]]; then
        return 1
    fi

    echo -e "${PURPLE_BOLD}Models to download:${NC}"
    local j total=0 fit
    for ((j = 0; j < ${#found[@]}; j++)); do
        fit=$(fit_text "${sizes[j]}")
        printf '  %s%s%s %s %s%s%s%s\n' "$GREEN" "$ICON_SUCCESS" "$NC" "$(mole_terminal_safe_text "${found[j]}")" \
            "$GRAY" "$(human_size "${sizes[j]}")" "${fit:+ · $fit}" "$NC"
        [[ "${sizes[j]}" =~ ^[0-9]+$ ]] && total=$((total + sizes[j]))
    done
    printf '\n%sDownloads up to %s.%s\n' "$GRAY" "$(bytes_to_human "$total")" "$NC"
    if ! confirm "Download ${#found[@]} models"; then
        glimwell_note_cancel
        return 0
    fi
    log_operation_session_start "$MOLE_CURRENT_COMMAND"
    PROGRESS_TOTAL=${#found[@]}
    pull_models "downloaded" "${found[@]}"
    log_operation_session_end "$MOLE_CURRENT_COMMAND" "$total_done" 0
    turn_off_if_started
    show_summary "Models downloaded" "Downloaded"
}

# Hugging Face: pick MLX models that Ollama runs, then add them, each
# checked by starting it once.
run_huggingface() {
    if [[ "${MODELS_APPLE_SILICON:-0}" != "1" ]]; then
        echo -e "${YELLOW}${ICON_WARNING}${NC} MLX models need a Mac with Apple silicon; this Mac has an Intel chip."
        echo "Choose Add Ollama models for models that run here."
        return 0
    fi
    spin "Reading the MLX models on Hugging Face that Ollama runs..."
    load_hf < <(run_helper hf-list)
    unspin
    print_notices
    if [[ ${#H_REPO[@]} -eq 0 ]]; then
        has_notice hf-failed && return 1
        echo "No MLX models on Hugging Face are in a family Ollama's MLX engine runs."
        return 0
    fi
    local i width
    width=$(hf_name_width)
    hf_header "$width"
    if [[ "${MOLE_DRY_RUN:-0}" == "1" ]] || ! interactive; then
        echo -e "${PURPLE_BOLD}${#H_REPO[@]} MLX models on Hugging Face that Ollama runs${NC}"
        printf '  %s%s%s\n' "$GRAY" "$COLUMNS_HEADER" "$NC"
        for ((i = 0; i < ${#H_REPO[@]}; i++)); do
            hf_row_text "$i" "$width"
            printf '  %s\n' "$ROW"
        done
        printf '\n%sSizes are estimates until you pick a model.%s\n' "$GRAY" "$NC"
        [[ "${MOLE_DRY_RUN:-0}" == "1" ]] || printf 'Run glimwell models --huggingface in a terminal to choose models.\n'
        return 0
    fi

    browse_hf
}

main() {
    local arg
    local -a install_names=()
    while [[ $# -gt 0 ]]; do
        arg="$1"
        shift
        case "$arg" in
            "--help" | "-h")
                show_models_help
                return 0
                ;;
            "--debug") export MO_DEBUG=1 ;;
            "--dry-run" | "-n") export MOLE_DRY_RUN=1 ;;
            "--remove") MODE="remove" ;;
            "--download") MODE="download" ;;
            "--huggingface") MODE="huggingface" ;;
            # Software updates' own: the models it listed and the user confirmed.
            "--install-updates")
                MODE="install-updates"
                install_names=("$@")
                break
                ;;
            *)
                echo "Unknown option: $arg" >&2
                echo "Use 'glimwell models --help' for supported options." >&2
                return 1
                ;;
        esac
    done

    if [[ ! -x "$MODELS_HELPER" ]]; then
        echo -e "${RED}${ICON_ERROR}${NC} Ollama models needs building first. In your glimwell folder, run: make build" >&2
        return 1
    fi
    if [[ "${MOLE_DRY_RUN:-0}" == "1" ]]; then
        echo -e "${YELLOW}${ICON_DRY_RUN} DRY RUN MODE${NC}, nothing will be downloaded or removed"
        printf '\n'
    fi

    local rc=0
    if [[ "$MODE" == "install-updates" ]]; then
        [[ ${#install_names[@]} -gt 0 && "${MOLE_DRY_RUN:-0}" != "1" ]] || return 0
        if ensure_ollama; then
            run_install_updates "${install_names[@]}"
        else
            for arg in "${install_names[@]}"; do
                FAILURES+=("$arg: Ollama didn't start")
                log_operation "$MOLE_CURRENT_COMMAND" "FAILED" "$arg" "Ollama didn't start"
                install_result failed "$arg" "Ollama didn't start"
            done
            total_failed=${#install_names[@]}
        fi
        write_install_results
        [[ $total_failed -eq 0 ]] && return 0
        return 1
    fi
    ensure_ollama || rc=$?
    case "$rc" in
        0) ;;
        2) return 0 ;;
        *) return 1 ;;
    esac
    case "$MODE" in
        update) run_update || rc=$? ;;
        remove) run_remove || rc=$? ;;
        download) run_download || rc=$? ;;
        huggingface) run_huggingface || rc=$? ;;
    esac
    # Lists and previews end without a summary; say so here.
    if [[ "$SUMMARY_SHOWN" != "true" ]]; then
        turn_off_if_started
        if [[ ${#SUMMARY_NOTES[@]} -gt 0 ]]; then
            printf '\n%s%s.%s\n' "$GRAY" "${SUMMARY_NOTES[*]}" "$NC"
        fi
    fi
    [[ $rc -eq 0 && $total_failed -eq 0 ]]
}

if [[ "${MOLE_TEST_MODE:-0}" != "1" ]]; then
    main "$@"
fi
