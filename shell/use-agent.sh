#!/usr/bin/env bash
# shell/use-agent.sh — workbench-ssh
# ssh-use-agent: choose the SSH agent your shells use, without looking up its
# socket. Registered at tier: tools (workbench.yml). shell/agent.sh, at tier
# env, holds the socket list and applies the saved choice at shell start.
#
# The choice is the line  export WORKBENCH_SSH_AGENT="bitwarden"  in this
# module's overrides file (~/.config/workbench/local/overrides/ssh.sh).
#
# Sourced into the user's own bash or zsh: no arrays, no `local` inside a
# loop, no variables named `status` or `path`, and nothing that relies on
# word splitting.

# ── The saved choice ──────────────────────────────────────────────────────────

_wb_ssh_overrides_file() {
    printf '%s\n' "${WORKBENCH_OVERRIDES_DIR:-${XDG_CONFIG_HOME:-${HOME}/.config}/workbench/local/overrides}/ssh.sh"
}

# _wb_ssh_agent_save <value> — replaces the saved line, or removes it when
# <value> is empty. Everything else in the file is kept.
_wb_ssh_agent_save() {
    local value="$1" file="" kept=""
    file="$(_wb_ssh_overrides_file)"
    if [[ -f "${file}" ]]; then
        kept="$(awk 'index($0, "export WORKBENCH_SSH_AGENT=") != 1' "${file}")" || return 1
    elif [[ -z "${value}" ]]; then
        return 0
    fi
    mkdir -p "$(dirname "${file}")" || return 1
    {
        if [[ -n "${kept}" ]]; then printf '%s\n' "${kept}"; fi
        if [[ -n "${value}" ]]; then printf 'export WORKBENCH_SSH_AGENT="%s"\n' "${value}"; fi
    } >| "${file}"
}

# _wb_ssh_settings_line <VARIABLE> — the number of the line in settings.sh
# that sets it, or nothing. settings.sh wins over the overrides file.
_wb_ssh_settings_line() {
    local file="${XDG_CONFIG_HOME:-${HOME}/.config}/workbench/local/settings.sh"
    [[ -f "${file}" ]] || return 0
    awk -v name="$1" '
        { text = $0; sub(/^[ \t]*(export[ \t]+)?/, "", text) }
        index(text, name "=") == 1 { print NR; exit }' "${file}"
}

# ── What is running ───────────────────────────────────────────────────────────

# _wb_ssh_agent_state <socket> — "2 keys", "running, no keys listed" or "not
# running".
_wb_ssh_agent_state() {
    local keys="" rc=0 count=0
    [[ -S "$1" ]] || { echo "not running"; return 0; }
    keys="$(SSH_AUTH_SOCK="$1" ssh-add -l </dev/null 2>/dev/null)"
    rc=$?
    case "${rc}" in
        0)
            count="$(grep -c . <<< "${keys}")"
            if [[ "${count}" -eq 1 ]]; then echo "1 key"; else echo "${count} keys"; fi ;;
        1) echo "running, no keys listed" ;;
        *) echo "not running" ;;
    esac
}

# _wb_ssh_agent_help <1password|bitwarden> — how to turn its agent on.
_wb_ssh_agent_help() {
    case "$1" in
        bitwarden)
            log_info "Turn it on in the Bitwarden desktop app: Settings → App settings → Enable SSH agent. https://bitwarden.com/help/ssh-agent/" ;;
        1password)
            log_info "Turn it on in the 1Password desktop app: Settings → Developer → Use the SSH Agent. https://www.1password.dev/ssh/get-started"
            [[ "$(uname -s)" == "Darwin" ]] \
                || log_info "1Password's Flatpak and snap have no SSH agent; use its .deb or .rpm." ;;
    esac
    return 0
}

_wb_ssh_agent_show() {
    local manager="" sock=""
    printf 'Chosen:      %s\n' "${WORKBENCH_SSH_AGENT:-off}"
    printf 'This shell:  %s\n' "${SSH_AUTH_SOCK:-no agent}"
    for manager in bitwarden 1password; do
        if sock="$(_wb_ssh_agent_socket "${manager}")"; then
            printf '%-12s %s (%s)\n' "${manager}:" "${sock}" "$(_wb_ssh_agent_state "${sock}")"
        else
            printf '%-12s no agent found\n' "${manager}:"
        fi
    done
}

# _wb_ssh_agent_pick — asks which agent; prints the value. Returns
# workbench_pick's status (1 gave up, 3 no terminal).
_wb_ssh_agent_pick() {
    local manager="" label="" sock="" rows=""
    rows="AGENT"$'\t'"NOW"$'\t'"VALUE"
    for manager in bitwarden 1password; do
        case "${manager}" in
            bitwarden) label="Bitwarden" ;;
            *)         label="1Password" ;;
        esac
        sock="$(_wb_ssh_agent_socket "${manager}")"
        rows="${rows}"$'\n'"${label}"$'\t'"$(_wb_ssh_agent_state "${sock}")"$'\t'"${manager}"
    done
    rows="${rows}"$'\n'"Leave as the desktop sets it"$'\t'"-"$'\t'"off"
    workbench_pick --prompt "SSH agent for your shells" --value-column 3 --hide-value <<< "${rows}"
}

# ── The command ───────────────────────────────────────────────────────────────

ssh-use-agent() {
    local usage="Usage: ssh-use-agent [bitwarden | 1password | <socket path> | off | --show]

Chooses the SSH agent your shells use, now and in every new terminal.

  (no argument)   pick from a list
  bitwarden       the Bitwarden app's agent (native, Flatpak or snap)
  1password       the 1Password app's agent
  <socket path>   any other agent, by the full path of its socket
  off             forget the choice; the desktop session's agent is used
  --show          show the choice and which agents are running"
    local choice="${1:-}" line="" sock="" rc=0

    if [[ $# -gt 1 ]]; then
        log_error "ssh-use-agent: expected one argument, got $#"; echo "${usage}"; return 2
    fi
    case "${choice}" in
        -h|--help) echo "${usage}"; return 0 ;;
        --show)    _wb_ssh_agent_show; return 0 ;;
    esac

    if [[ -z "${choice}" ]]; then
        if command -v workbench_pick >/dev/null 2>&1; then
            choice="$(_wb_ssh_agent_pick)"
            rc=$?
            [[ "${rc}" -eq 1 ]] && return 1
        fi
        if [[ -z "${choice}" ]]; then
            log_error "ssh-use-agent: name an agent"; echo "${usage}"; return 2
        fi
    fi

    case "${choice}" in
        bitwarden|1password|off) ;;
        *[\"\$\`\\]*|*$'\n'*)
            log_error "ssh-use-agent: a socket path can't contain quotes, \$, backslashes or line breaks"; return 2 ;;
        /*) [[ -S "${choice}" ]] || { log_error "ssh-use-agent: ${choice} isn't a socket"; return 1; } ;;
        *) log_error "ssh-use-agent: unknown agent '${choice}'"; echo "${usage}"; return 2 ;;
    esac

    line="$(_wb_ssh_settings_line WORKBENCH_SSH_AGENT)"
    if [[ -n "${line}" ]]; then
        log_error "ssh-use-agent: settings.sh line ${line} sets WORKBENCH_SSH_AGENT, which wins over this command. Change or remove it there: wb settings edit"
        return 1
    fi

    if [[ "${choice}" == "off" ]]; then
        _wb_ssh_agent_save "" || { log_error "ssh-use-agent: couldn't write $(_wb_ssh_overrides_file)"; return 1; }
        unset WORKBENCH_SSH_AGENT
        log_info "ssh: new terminals use the desktop session's agent. This one keeps ${SSH_AUTH_SOCK:-no agent}."
        return 0
    fi

    _wb_ssh_agent_save "${choice}" || { log_error "ssh-use-agent: couldn't write $(_wb_ssh_overrides_file)"; return 1; }
    export WORKBENCH_SSH_AGENT="${choice}"
    log_info "ssh: ${choice} saved for new terminals"

    line="$(_wb_ssh_settings_line SSH_AUTH_SOCK)"
    [[ -z "${line}" ]] \
        || log_warn "ssh: settings.sh line ${line} sets SSH_AUTH_SOCK, which wins in new terminals. Remove it: wb settings edit"

    if [[ -n "${SSH_CONNECTION:-}" && -n "${SSH_AUTH_SOCK:-}" ]]; then
        log_info "ssh: this shell keeps the agent forwarded over ssh"
        return 0
    fi

    case "${choice}" in
        /*) sock="${choice}" ;;
        *)  sock="$(_wb_ssh_agent_socket "${choice}")" ;;
    esac
    if [[ -z "${sock}" ]]; then
        log_warn "ssh: no ${choice} agent found yet, so this shell is unchanged. Once it is on, open a new terminal."
        _wb_ssh_agent_help "${choice}"
        return 0
    fi
    _wb_ssh_agent_apply
    case "$(_wb_ssh_agent_state "${sock}")" in
        "not running")
            log_warn "ssh: this shell now uses ${sock}, but nothing answers there. Start the app, and check that its SSH agent is on."
            _wb_ssh_agent_help "${choice}" ;;
        "running, no keys listed")
            log_warn "ssh: this shell now uses ${sock}, but it lists no keys. Unlock the app, and check that it holds an SSH key." ;;
        *)
            log_info "ssh: this shell now uses ${sock} ($(_wb_ssh_agent_state "${sock}")). See them with: ssh-add -L" ;;
    esac
    return 0
}

# _wb_ssh_use_agent_complete <index> <words...> — tab completion.
_wb_ssh_use_agent_complete() {
    [[ "$1" -eq 1 ]] || return 0
    printf '%s\n' bitwarden 1password off --show --help
}
if command -v workbench_complete >/dev/null 2>&1; then
    workbench_complete _wb_ssh_use_agent_complete ssh-use-agent
fi
