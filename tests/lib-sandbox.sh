#!/usr/bin/env bash
# tests/lib-sandbox.sh — workbench-ssh
# Shared by check-create-key.sh and check-audit-keys.sh (not a suite itself:
# CI runs tests/check-*.sh). Builds a sandbox in which nothing of the real
# machine is reachable: a scratch HOME, a PATH holding only the basic tools
# (so no real op, bw or gh), no agent, and workbench-core's functions as
# stubs. Code under test runs in a child bash or zsh.
#
# SC2034: variables here are used by the suites that source this file.
# shellcheck disable=SC2034

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

FAILED=0
check_no=0
ok()   { check_no=$((check_no + 1)); echo "OK:   [$check_no] $*"; }
fail() { check_no=$((check_no + 1)); echo "FAIL: [$check_no] $*"; FAILED=$((FAILED + 1)); }
finish() {
    echo
    echo "==============================="
    echo "Total OK/FAIL checks: ${check_no}, failed: ${FAILED}"
    echo "==============================="
    [[ "${FAILED}" -eq 0 ]]
}

unset SSH_AUTH_SOCK SSH_AGENT_PID SSH_ASKPASS SSH_ASKPASS_REQUIRE DISPLAY WAYLAND_DISPLAY BW_SESSION
unset WORKBENCH_SSH_KEY_STORE WORKBENCH_SSH_KEY_TYPE WORKBENCH_SSH_AGENT WORKBENCH_WSL SSH_CONNECTION
unset XDG_CONFIG_HOME WORKBENCH_OVERRIDES_DIR

# Under /tmp, not $TMPDIR: agent socket paths have a short length limit, and
# macOS's $TMPDIR is long.
WORK="$(mktemp -d /tmp/wbssh.XXXXXX)"
AGENT_PIDS=""
cleanup() {
    local pid
    for pid in ${AGENT_PIDS}; do kill "${pid}" 2>/dev/null; done
    rm -rf "${WORK}"
}
trap cleanup EXIT

export HOME="${WORK}/h"
export XDG_RUNTIME_DIR="${WORK}/run"
export TMPDIR="${WORK}/tmp"
mkdir -p "${HOME}" "${XDG_RUNTIME_DIR}" "${TMPDIR}" "${WORK}/bin" "${WORK}/state"
chmod 700 "${HOME}" "${XDG_RUNTIME_DIR}"

# The only tools the code under test can see.
for tool in awk base64 basename cat chmod column cp cut date dirname env find grep head id ls mkdir \
    mktemp mv rm sed sh sleep sort ssh ssh-add ssh-agent ssh-keygen stat stty tail touch tr uname uniq wc; do
    real="$(type -P "${tool}")" && ln -s "${real}" "${WORK}/bin/${tool}"
done
# A wrapper, not a link: python3 may find its own files by its path.
if real="$(type -P python3)"; then
    printf '#!/bin/sh\nexec "%s" "$@"\n' "${real}" > "${WORK}/bin/python3"
    chmod +x "${WORK}/bin/python3"
fi
BASH_BIN="${BASH}"
ZSH_BIN="$(command -v zsh 2>/dev/null)"
SHELLS="bash"
if [[ -n "${ZSH_BIN}" ]]; then SHELLS="bash zsh"; else echo "SKIP: zsh not installed — zsh checks skipped"; fi

# start_agent <socket> — our own ssh-agent, stopped by pid on exit.
start_agent() {
    local out
    mkdir -p "$(dirname "$1")"
    out="$(ssh-agent -s -a "$1")" || return 1
    out="${out#*SSH_AGENT_PID=}"
    AGENT_PIDS="${AGENT_PIDS} ${out%%;*}"
}

# workbench-core's functions, as the loader provides them. workbench_pick
# and workbench_table are defined only on request (WITH_PICK, WITH_TABLE).
cat > "${WORK}/prelude.sh" <<'PRELUDE'
export PATH="${TEST_PATH}"
log_info()  { printf '[INFO] %s\n' "$*" >&2; }
log_warn()  { printf '[WARN] %s\n' "$*" >&2; }
log_error() { printf '[ERROR] %s\n' "$*" >&2; }
_wb_declare_availability() { :; }
_wb_have_tty() { [ "${FAKE_TTY:-0}" = "1" ]; }
# Answers come from $WORK/answers, one per line; each prompt is recorded.
_read_prompt() {
    local _rp_value=""
    printf '%s\n' "$1" >> "${WORK}/prompts"
    if [ -s "${WORK}/answers" ]; then
        _rp_value="$(head -n 1 "${WORK}/answers")"
        tail -n +2 "${WORK}/answers" >| "${WORK}/answers.rest"
        command mv -f "${WORK}/answers.rest" "${WORK}/answers"
    fi
    eval "$2=\${_rp_value}"
}
if [ "${WITH_PICK:-0}" = "1" ]; then
    # FAKE_PICK: a data row number, "default", or "q".
    workbench_pick() {
        local _col=1 _default="" _row=""
        printf '%s\n' "$*" >> "${WORK}/pick.args"
        while [ $# -gt 0 ]; do
            case "$1" in
                --value-column) _col="$2"; shift 2 ;;
                --default)      _default="$2"; shift 2 ;;
                --prompt)       shift 2 ;;
                *)              shift ;;
            esac
        done
        cat >| "${WORK}/pick.rows"
        case "${FAKE_PICK:-}" in
            '')      return 3 ;;
            q)       return 1 ;;
            default) _row="${_default}" ;;
            *)       _row="${FAKE_PICK}" ;;
        esac
        awk -F '\t' -v row="$((_row + 1))" -v col="${_col}" 'NR == row { print $col }' "${WORK}/pick.rows"
    }
fi
if [ "${WITH_TABLE:-0}" = "1" ]; then
    workbench_table() { cat; }
fi
[ "${WITH_NOCLOBBER:-0}" = "1" ] && set -C
. "${REPO_ROOT}/shell/agent.sh"
. "${REPO_ROOT}/shell/ssh.sh"
. "${REPO_ROOT}/shell/use-agent.sh"
. "${REPO_ROOT}/shell/keys.sh"
. "${REPO_ROOT}/shell/audit.sh"
PRELUDE

export WORK REPO_ROOT
TEST_PATH="${WORK}/bin"
export TEST_PATH

# in_shell <bash|zsh> <commands> — runs them with the module loaded. Set
# FAKE_TTY, WITH_PICK, TEST_PATH and so on in front of the call.
in_shell() {
    if [[ "$1" == "zsh" ]]; then
        "${ZSH_BIN}" -f -c ". \"\${WORK}/prelude.sh\"; $2"
    else
        "${BASH_BIN}" --norc --noprofile -c ". \"\${WORK}/prelude.sh\"; $2"
    fi
}
