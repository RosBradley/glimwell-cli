#!/bin/bash
# Glimwell: the machine interface the Glimwell Mac app uses for Slim.
#
#   glimwell slim --list --json          what can be slimmed, and what is left out
#   glimwell slim --json --only FILE     slim exactly the apps FILE lists
#
# Both print one JSON object per line on stdout and always end with a summary
# line. FILE holds "app:<path of the .app>" lines. An app is slimmed only when
# its exact path is listed and this run's own fresh scan offers it, so the
# file can never name an arbitrary bundle. Every check of a terminal run still
# applies: the copy must pass the code signing and Gatekeeper checks before it
# replaces the original, which moves to the Trash. Nothing is quit, nothing
# asks for a password and nothing uses sudo.
#
# To stop a run, create "FILE.cancel": the app in hand is finished, then the
# run ends as cancelled. A signal does the same, but one sent to the whole
# process group also ends the copy or check in progress, so that app is kept.
#
# Where this is enforced, each place marked "glimwell:":
#   bin/slim.sh main                 flags, refusals, routing to this file
#   bin/slim.sh cleanup              the summary line on every way out
#   collect_slim_candidates          a real run examines only the listed apps;
#     (bin/slim.sh)                  each app left out is reported with its reason
#   slim_one_app (bin/slim.sh)       stages, a cancel that waits for the app in
#                                    hand, and a swap no signal can interrupt
#   validate_path_for_deletion       refuses any path but the app in hand
#     (file_ops.sh)
#   _mole_move_to_trash              moves straight into ~/.Trash, never through
#     (file_ops.sh)                  Finder, whose fallback can ask for a password
#   _mole_complete_lsof_mode         never adopts a cached sudo session

GLIMWELL_SLIM_JSON=0
# "list" or "run".
_GLIMWELL_SJ_MODE=""
_GLIMWELL_SJ_SUMMARY_SENT=0
_GLIMWELL_SJ_CANCEL=0
_GLIMWELL_SJ_STOPPED=0
# Apps read from --only. Arrays never come from the environment, and they are
# reset here so nothing but that file can fill them.
_GLIMWELL_SJ_SEL=()
_GLIMWELL_SJ_ONLY_FILE=""
# Apps the scan left out, and why.
_GLIMWELL_SJ_SKIP_PATHS=()
_GLIMWELL_SJ_SKIP_REASONS=()
# The app being slimmed: the only path the deletion funnel lets through.
_GLIMWELL_SJ_APP=""
_GLIMWELL_SJ_N_SEEN=0
_GLIMWELL_SJ_N_KEPT=0
# Values inherited from the environment were reset above; none is passed on.
for _glimwell_sj_var in GLIMWELL_SLIM_JSON ${!_GLIMWELL_SJ_@}; do
    export -n "${_glimwell_sj_var?}" 2> /dev/null || true
done
unset _glimwell_sj_var

glimwell_slim_json_active() {
    [[ "$GLIMWELL_SLIM_JSON" == "1" ]]
}

glimwell_slim_json_emit() {
    glimwell_slim_json_active || return 0
    printf '%s\n' "$1" 2> /dev/null >&8 || true
}

_glimwell_sj_refuse() {
    printf 'glimwell slim: %s\n' "$1" >&2
    return 1
}

# The name shown for an app: its file name without ".app".
_glimwell_sj_name() {
    local __name="${2%/}"
    __name="${__name##*/}"
    printf -v "$1" '%s' "${__name%.[aA][pP][pP]}"
}

# Read and check the --only file.
glimwell_slim_selection_load() {
    local file="$1"
    _GLIMWELL_SJ_SEL=()
    if [[ -z "$file" || (! -e "$file" && ! -L "$file") ]]; then
        _glimwell_sj_refuse "--only: the selection file was not found: $file"
        return 1
    fi
    if [[ -L "$file" || ! -f "$file" || ! -r "$file" ]]; then
        _glimwell_sj_refuse "--only: the selection must be a readable regular file, not a link or folder: $file"
        return 1
    fi
    if glimwell_selection_file_has_nul "$file"; then
        _glimwell_sj_refuse "--only: the selection file holds a NUL byte."
        return 1
    fi
    local line="" number=0 value=""
    while IFS= read -r line || [[ -n "$line" ]]; do
        number=$((number + 1))
        [[ -n "$line" ]] || continue
        if (
            LC_ALL=C
            [[ "$line" =~ [[:cntrl:]] ]]
        ); then
            _glimwell_sj_refuse "--only: line $number holds a control character."
            return 1
        fi
        if [[ "$line" != app:* ]]; then
            _glimwell_sj_refuse "--only: line $number is not \"app:/...\". Use the paths from glimwell slim --list --json."
            return 1
        fi
        _glimwell_uj_norm value "${line#app:}"
        if ! _glimwell_uj_plain_path "$value" || [[ "$value" != *.[aA][pP][pP] ]]; then
            _glimwell_sj_refuse "--only: line $number is not the absolute path of an .app bundle."
            return 1
        fi
        _glimwell_uj_in_list "$value" "${_GLIMWELL_SJ_SEL[@]+"${_GLIMWELL_SJ_SEL[@]}"}" ||
            _GLIMWELL_SJ_SEL+=("$value")
    done < "$file"
    if [[ ${#_GLIMWELL_SJ_SEL[@]} -eq 0 ]]; then
        _glimwell_sj_refuse "--only: the selection file lists no app."
        return 1
    fi
    return 0
}

# The deletion funnel asks this for every path of a JSON run. Returns 0
# (refuse) unless the path is the app being slimmed or lies inside it.
glimwell_slim_refuses_path() {
    [[ -n "$_GLIMWELL_SJ_APP" ]] || return 0
    local p=""
    _glimwell_uj_norm p "$1"
    [[ "$p" == "$_GLIMWELL_SJ_APP" || "$p" == "$_GLIMWELL_SJ_APP"/* ]] && return 1
    return 0
}

# ---------------------------------------------------------------------------
# Hooks called from bin/slim.sh
# ---------------------------------------------------------------------------

# collect_slim_candidates calls this with its app list in scope: a real run
# examines only the listed apps.
glimwell_slim_json_filter() {
    [[ "$GLIMWELL_SLIM_JSON" == "1" && "$_GLIMWELL_SJ_MODE" == "run" ]] || return 0
    local -a wanted=()
    local candidate
    for candidate in "${apps[@]+"${apps[@]}"}"; do
        if _glimwell_uj_in_list "${candidate%/}" "${_GLIMWELL_SJ_SEL[@]+"${_GLIMWELL_SJ_SEL[@]}"}"; then
            wanted+=("$candidate")
        fi
    done
    apps=("${wanted[@]+"${wanted[@]}"}")
    return 0
}

# One app is about to be examined; TOTAL is how many there are.
glimwell_slim_json_progress() {
    glimwell_slim_json_active || return 0
    _GLIMWELL_SJ_N_SEEN=$((_GLIMWELL_SJ_N_SEEN + 1))
    local name="" q_name="" total=""
    _glimwell_sj_name name "$1"
    glimwell_json_quote q_name "$name"
    _glimwell_uj_num total "${2-}"
    glimwell_slim_json_emit "{\"type\":\"progress\",\"index\":$_GLIMWELL_SJ_N_SEEN,\"total\":$total,\"name\":$q_name}"
}

# The scan left an app out.
glimwell_slim_json_skip() {
    glimwell_slim_json_active || return 0
    _GLIMWELL_SJ_SKIP_PATHS+=("${1%/}")
    _GLIMWELL_SJ_SKIP_REASONS+=("$2")
    [[ "$_GLIMWELL_SJ_MODE" == "list" ]] || return 0
    local name="" q_app="" q_name="" q_reason=""
    _glimwell_sj_name name "$1"
    glimwell_json_quote q_app "${1%/}"
    glimwell_json_quote q_name "$name"
    glimwell_json_quote q_reason "$2"
    glimwell_slim_json_emit "{\"type\":\"skipped\",\"app\":$q_app,\"name\":$q_name,\"reason\":$q_reason}"
}

# slim_one_app reached a step: copy, thin, verify or swap.
glimwell_slim_json_stage() {
    glimwell_slim_json_active || return 0
    [[ -n "$_GLIMWELL_SJ_APP" ]] || return 0
    local q_app=""
    glimwell_json_quote q_app "$_GLIMWELL_SJ_APP"
    glimwell_slim_json_emit "{\"type\":\"stage\",\"app\":$q_app,\"stage\":\"$1\"}"
}

# A real run cancels between apps: the app in hand is finished or put back
# first, so an interrupt can never leave a half-made swap.
glimwell_slim_json_traps() {
    trap '_GLIMWELL_SJ_CANCEL=130' INT
    trap '_GLIMWELL_SJ_CANCEL=143' TERM
}

# Over the swap itself the signals are ignored, which the mv that moves each
# bundle inherits: a signal sent to the whole process group cannot end it
# between the original leaving and the copy arriving.
glimwell_slim_json_hold_signals() {
    glimwell_slim_json_active || return 0
    trap '' INT TERM
}

# The app asks a run to stop by creating "<selection file>.cancel".
_glimwell_sj_cancel_requested() {
    [[ $_GLIMWELL_SJ_CANCEL -ne 0 ]] && return 0
    [[ -n "$_GLIMWELL_SJ_ONLY_FILE" ]] || return 1
    [[ -e "$_GLIMWELL_SJ_ONLY_FILE.cancel" || -L "$_GLIMWELL_SJ_ONLY_FILE.cancel" ]] || return 1
    _GLIMWELL_SJ_CANCEL=130
    return 0
}

# ---------------------------------------------------------------------------
# Events
# ---------------------------------------------------------------------------

_glimwell_sj_summary() {
    local status="$1" code="$2"
    [[ $_GLIMWELL_SJ_SUMMARY_SENT -eq 0 ]] || return 0
    _GLIMWELL_SJ_SUMMARY_SENT=1
    if [[ "$_GLIMWELL_SJ_MODE" == "run" ]]; then
        glimwell_slim_json_emit "{\"type\":\"summary\",\"mode\":\"run\",\"status\":\"$status\",\"exit\":$code,\"slimmed\":${total_slimmed:-0},\"kept\":$_GLIMWELL_SJ_N_KEPT,\"bytes\":${total_freed_bytes:-0}}"
        return 0
    fi
    local i total=0
    for ((i = 0; i < ${#SLIM_APP_BYTES[@]}; i++)); do
        total=$((total + SLIM_APP_BYTES[i]))
    done
    glimwell_slim_json_emit "{\"type\":\"summary\",\"mode\":\"list\",\"status\":\"$status\",\"exit\":$code,\"apps\":${#SLIM_APP_PATHS[@]},\"skipped\":${#_GLIMWELL_SJ_SKIP_PATHS[@]},\"bytes\":$total}"
}

# bin/slim.sh's exit trap calls this, so a run that stops early for any
# reason still ends with a summary line.
glimwell_slim_json_on_exit() {
    glimwell_slim_json_active || return 0
    local code="${1:-0}"
    [[ "$code" =~ ^[0-9]+$ ]] || code=1
    if [[ $code -eq 130 || $code -eq 143 ]]; then
        _glimwell_sj_summary cancelled "$code"
    elif [[ $code -eq 0 ]]; then
        _glimwell_sj_summary complete 0
    else
        _glimwell_sj_summary failed "$code"
    fi
    return 0
}

_glimwell_sj_error() {
    local q_message=""
    glimwell_json_quote q_message "$2"
    glimwell_slim_json_emit "{\"type\":\"error\",\"code\":\"$1\",\"message\":$q_message}"
}

_glimwell_sj_emit_app() {
    local i="$1"
    local app="${SLIM_APP_PATHS[i]%/}"
    local bundle="" running="false" files="" q_app="" q_name="" q_bundle="" q_team=""
    bundle=$(slim_plist_value "$app/Contents/Info.plist" CFBundleIdentifier || echo "")
    if slim_app_is_running "$app"; then running="true"; fi
    files=$(grep -c '' "${SLIM_APP_PLANS[i]}" 2> /dev/null || echo "")
    _glimwell_uj_num files "$files"
    glimwell_json_quote q_app "$app"
    glimwell_json_quote q_name "${SLIM_APP_NAMES[i]}"
    _glimwell_uj_q q_bundle "$bundle"
    _glimwell_uj_q q_team "${SLIM_APP_TEAMS[i]}"
    glimwell_slim_json_emit "{\"type\":\"app\",\"app\":$q_app,\"name\":$q_name,\"bundle_id\":$q_bundle,\"bytes\":${SLIM_APP_BYTES[i]},\"files\":$files,\"team\":$q_team,\"running\":$running}"
}

_glimwell_sj_emit_done() {
    local app="$1" status="$2" bytes="$3" reason="${4:-}" q_app="" q_reason=""
    glimwell_json_quote q_app "$app"
    _glimwell_uj_q q_reason "$reason"
    glimwell_slim_json_emit "{\"type\":\"app_done\",\"app\":$q_app,\"status\":\"$status\",\"bytes\":$bytes,\"reason\":$q_reason}"
}

# Why the scan left APP out, into the variable named by $1; empty when the
# scan never met it.
_glimwell_sj_skip_reason() {
    local __i
    printf -v "$1" '%s' ""
    for ((__i = 0; __i < ${#_GLIMWELL_SJ_SKIP_PATHS[@]}; __i++)); do
        if [[ "${_GLIMWELL_SJ_SKIP_PATHS[__i]}" == "$2" ]]; then
            printf -v "$1" '%s' "${_GLIMWELL_SJ_SKIP_REASONS[__i]}"
            return 0
        fi
    done
    return 0
}

# ---------------------------------------------------------------------------
# The two calls
# ---------------------------------------------------------------------------

glimwell_slim_json_list() {
    # Listing changes nothing, so it stops at once.
    trap 'exit 130' INT
    trap 'exit 143' TERM
    collect_slim_candidates || true
    local i
    for ((i = 0; i < ${#SLIM_APP_PATHS[@]}; i++)); do
        _glimwell_sj_emit_app "$i"
    done
    return 0
}

glimwell_slim_json_run() {
    glimwell_slim_json_traps
    log_operation_session_start "$MOLE_CURRENT_COMMAND"
    collect_slim_candidates || true

    local app i idx name reason rc=0 before failed_before q_app q_name
    for app in "${_GLIMWELL_SJ_SEL[@]}"; do
        if _glimwell_sj_cancel_requested; then
            _GLIMWELL_SJ_STOPPED=1
            break
        fi
        idx=-1
        for ((i = 0; i < ${#SLIM_APP_PATHS[@]}; i++)); do
            if [[ "${SLIM_APP_PATHS[i]%/}" == "$app" ]]; then
                idx=$i
                break
            fi
        done
        _glimwell_sj_name name "$app"
        glimwell_json_quote q_app "$app"
        glimwell_json_quote q_name "$name"
        glimwell_slim_json_emit "{\"type\":\"app_start\",\"app\":$q_app,\"name\":$q_name}"

        if [[ $idx -lt 0 ]]; then
            _glimwell_sj_skip_reason reason "$app"
            [[ -n "$reason" ]] || reason="not an app in the Applications folders"
            record_slim_failure "$app" "$reason"
            _GLIMWELL_SJ_N_KEPT=$((_GLIMWELL_SJ_N_KEPT + 1))
            _glimwell_sj_emit_done "$app" kept 0 "$reason"
            continue
        fi

        before=$total_slimmed
        failed_before=${#SLIM_FAILED_REASONS[@]}
        _GLIMWELL_SJ_APP="$app"
        slim_one_app "$idx" || rc=$?
        _GLIMWELL_SJ_APP=""
        if [[ $total_slimmed -gt $before ]]; then
            _glimwell_sj_emit_done "$app" slimmed "${SLIM_APP_BYTES[idx]}" ""
        else
            reason="failed"
            [[ ${#SLIM_FAILED_REASONS[@]} -le $failed_before ]] || reason="${SLIM_FAILED_REASONS[failed_before]}"
            _GLIMWELL_SJ_N_KEPT=$((_GLIMWELL_SJ_N_KEPT + 1))
            # The one failure that leaves no app in place: the original went
            # to the Trash and the copy could not take its place.
            if [[ -e "$app" || -L "$app" ]]; then
                _glimwell_sj_emit_done "$app" kept 0 "$reason"
            else
                _glimwell_sj_emit_done "$app" missing 0 "$reason"
            fi
        fi
        [[ $rc -eq 0 ]] || break
    done
    log_operation_session_end "$MOLE_CURRENT_COMMAND" "$total_slimmed" "$((total_freed_bytes / 1024))"
    return "$rc"
}

glimwell_slim_json_main() {
    local json="$1" list="$2" only_set="$3" only_file="$4"
    if [[ "$json" != "1" ]]; then
        _glimwell_sj_refuse "--list and --only work only with --json; in a terminal, use --dry-run to list."
        return 1
    fi
    if [[ "${MOLE_DRY_RUN:-0}" == "1" ]]; then
        _glimwell_sj_refuse "--json takes --list to preview; --dry-run is for the terminal."
        return 1
    fi
    if [[ "$list" == "1" && "$only_set" == "1" ]]; then
        _glimwell_sj_refuse "--list takes no --only file."
        return 1
    fi
    if [[ "$list" != "1" && "$only_set" != "1" ]]; then
        _glimwell_sj_refuse "--json needs --list or --only FILE; a call that lost its list never slims every app."
        return 1
    fi
    if [[ "$list" != "1" ]]; then
        glimwell_slim_selection_load "$only_file" || return 1
        _GLIMWELL_SJ_ONLY_FILE="$only_file"
    fi

    # A reader that went away must not end the run in the middle of an app.
    trap '' PIPE
    exec 8>&1
    if [[ "${MO_DEBUG:-0}" == "1" ]]; then
        exec 1>&2
    else
        exec 1> /dev/null
    fi
    GLIMWELL_SLIM_JSON=1
    _GLIMWELL_SJ_MODE="run"
    [[ "$list" != "1" ]] || _GLIMWELL_SJ_MODE="list"
    glimwell_slim_json_emit "{\"type\":\"start\",\"version\":1,\"mode\":\"$_GLIMWELL_SJ_MODE\"}"

    local rc=0
    slim_preflight || rc=$?
    if [[ $rc -ne 0 ]]; then
        if [[ $rc -eq ${SLIM_EXIT_UNSUPPORTED:-4} ]]; then
            _glimwell_sj_error unsupported "Slim needs a Mac with Apple silicon. On an Intel Mac the Intel code is the code that runs."
        else
            rc=1
            _glimwell_sj_error setup "Slim could not read the protected list or make its work folder."
        fi
        _glimwell_sj_summary failed "$rc"
        return "$rc"
    fi

    if [[ "$_GLIMWELL_SJ_MODE" == "list" ]]; then
        glimwell_slim_json_list
        _glimwell_sj_summary complete 0
        return 0
    fi

    glimwell_slim_json_run || rc=$?
    [[ $_GLIMWELL_SJ_STOPPED -eq 0 ]] || rc=$_GLIMWELL_SJ_CANCEL
    if [[ $rc -eq 130 || $rc -eq 143 ]]; then
        _glimwell_sj_summary cancelled "$rc"
        return "$rc"
    elif [[ $rc -ne 0 ]]; then
        _glimwell_sj_summary failed 1
        return 1
    fi
    local exit_code=0
    [[ $_GLIMWELL_SJ_N_KEPT -eq 0 ]] || exit_code=1
    _glimwell_sj_summary complete "$exit_code"
    return "$exit_code"
}
