#!/usr/bin/env bash
# shell/agent.sh — workbench-ssh
# Where each password manager's SSH agent socket is, and WORKBENCH_SSH_AGENT,
# which points this shell's SSH_AUTH_SOCK at one. ssh-use-agent
# (shell/use-agent.sh) saves that setting. Registered at tier: env
# (workbench.yml), before the tools files that use these helpers.
#
# Sourced into the user's own bash or zsh: no arrays, no `local` inside a
# loop, no variables named `status` or `path`, and nothing that relies on
# word splitting.

# _wb_ssh_agent_sockets <1password|bitwarden> — candidate agent socket paths.
# The same list as workbench-git's _git_ssh_agent_sockets: change them
# together.
_wb_ssh_agent_sockets() {
    local os
    os="$(uname -s)"
    case "${1:-}" in
        1password)
            if [[ "${os}" == "Darwin" ]]; then
                printf '%s\n' "${HOME}/Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock"
            fi
            printf '%s\n' "${HOME}/.1password/agent.sock" ;;
        bitwarden)
            if [[ "${os}" == "Darwin" ]]; then
                printf '%s\n' "${HOME}/Library/Containers/com.bitwarden.desktop/Data/.bitwarden-ssh-agent.sock"
            fi
            # Native app, the Flathub Flatpak, then the snap.
            printf '%s\n' "${HOME}/.bitwarden-ssh-agent.sock"
            printf '%s\n' "${HOME}/.var/app/com.bitwarden.desktop/data/.bitwarden-ssh-agent.sock"
            printf '%s\n' "${HOME}/snap/bitwarden/current/.bitwarden-ssh-agent.sock" ;;
    esac
    return 0
}

# _wb_ssh_agent_socket <1password|bitwarden> — the socket to use: the newest
# candidate that exists. Fails when there is none. Checks files only; no
# agent is asked. Newest, not first: Bitwarden leaves its socket file behind
# when it exits and recreates it when it starts, so after a move from the
# native app to the Flatpak both files exist and only the newer one answers.
_wb_ssh_agent_socket() {
    local candidates="" sock="" newest=""
    candidates="$(_wb_ssh_agent_sockets "${1:-}")"
    while IFS= read -r sock; do
        [[ -S "${sock}" ]] || continue
        if [[ -z "${newest}" || "${sock}" -nt "${newest}" ]]; then
            newest="${sock}"
        fi
    done <<< "${candidates}"
    [[ -n "${newest}" ]] || return 1
    printf '%s\n' "${newest}"
}

# _wb_ssh_agent_apply — points SSH_AUTH_SOCK at the agent WORKBENCH_SSH_AGENT
# names: bitwarden, 1password, or the full path of a socket. Unset, or `off`,
# changes nothing. An agent forwarded over ssh is kept, and so is the current
# value when the chosen agent has no socket yet.
_wb_ssh_agent_apply() {
    local choice="${WORKBENCH_SSH_AGENT:-off}" sock=""
    [[ "${choice}" == "off" ]] && return 0
    [[ -n "${SSH_CONNECTION:-}" && -n "${SSH_AUTH_SOCK:-}" ]] && return 0
    case "${choice}" in
        1password|bitwarden) sock="$(_wb_ssh_agent_socket "${choice}")" ;;
        /*) sock="${choice}" ;;
        *)
            log_warn "WORKBENCH_SSH_AGENT='${choice}' isn't bitwarden, 1password, off or a full socket path; ignoring it."
            return 0 ;;
    esac
    [[ -S "${sock}" ]] || return 0
    export SSH_AUTH_SOCK="${sock}"
}

_wb_ssh_agent_apply
