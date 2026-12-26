#!/usr/bin/env bash
# tests/check-agent-socket.sh — workbench-ssh
# shell/agent.sh, in bash and zsh: which socket each password manager's agent
# is found at (Bitwarden as a native app, Flathub Flatpak and snap), and
# WORKBENCH_SSH_AGENT pointing SSH_AUTH_SOCK at it, and ssh-use-agent saving
# that choice. Real ssh-agents.
#
# SC2015: '[[ cond ]] && ok || fail' is this suite's assertion idiom.
# SC2016: commands for in_shell are single-quoted on purpose.
# shellcheck disable=SC2015,SC2016
set -uo pipefail

# shellcheck source=tests/lib-sandbox.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib-sandbox.sh"

for tool in ssh-agent ssh-add ssh-keygen; do
    command -v "${tool}" >/dev/null 2>&1 || { echo "SKIP: ${tool} not installed — agent socket checks not run"; exit 0; }
done

NATIVE="${HOME}/.bitwarden-ssh-agent.sock"
FLATPAK="${HOME}/.var/app/com.bitwarden.desktop/data/.bitwarden-ssh-agent.sock"
SNAP="${HOME}/snap/bitwarden/current/.bitwarden-ssh-agent.sock"
DESKTOP="${WORK}/run/desktop.sock"

ssh-keygen -q -t ed25519 -N '' -C vault-key -f "${WORK}/vault-key"

start_agent "${DESKTOP}"

# dead_socket <socket> — what a closed app leaves behind: a socket file that
# nothing answers on, older than any live one.
dead_socket() {
    local out pid
    mkdir -p "$(dirname "$1")"
    out="$(ssh-agent -s -a "$1")"
    pid="${out#*SSH_AGENT_PID=}"
    pid="${pid%%;*}"
    kill -9 "${pid}"
    touch -t 202001010000 "$1"
}
clear_sockets() { rm -rf "${NATIVE}" "${HOME}/.var" "${HOME}/snap" "${HOME}/.1password"; }

SHOW='printf "%s\n" "${SSH_AUTH_SOCK:-unset}"'

for SH in ${SHELLS}; do
    # ── Finding the socket ────────────────────────────────────────────────────
    clear_sockets
    out="$(in_shell "${SH}" '_wb_ssh_agent_socket bitwarden; echo "rc=$?"' 2>&1)"
    [[ "${out}" == "rc=1" ]] && ok "${SH}: no Bitwarden socket → fails, prints nothing" || fail "${SH} none: ${out}"

    start_agent "${NATIVE}"
    out="$(in_shell "${SH}" '_wb_ssh_agent_socket bitwarden' 2>&1)"
    [[ "${out}" == "${NATIVE}" ]] && ok "${SH}: native app" || fail "${SH} native: ${out}"

    clear_sockets
    start_agent "${FLATPAK}"
    out="$(in_shell "${SH}" '_wb_ssh_agent_socket bitwarden' 2>&1)"
    [[ "${out}" == "${FLATPAK}" ]] && ok "${SH}: Flathub Flatpak" || fail "${SH} flatpak: ${out}"

    dead_socket "${NATIVE}"
    out="$(in_shell "${SH}" '_wb_ssh_agent_socket bitwarden' 2>&1)"
    [[ -S "${NATIVE}" && "${out}" == "${FLATPAK}" ]] \
        && ok "${SH}: a dead native socket doesn't hide the running Flatpak" || fail "${SH} dead native: ${out}"

    # snapd's layout: `current` is a link to the installed revision.
    clear_sockets
    mkdir -p "${HOME}/snap/bitwarden/150"
    ln -s 150 "${HOME}/snap/bitwarden/current"
    start_agent "${SNAP}"
    out="$(in_shell "${SH}" '_wb_ssh_agent_socket bitwarden' 2>&1)"
    [[ "${out}" == "${SNAP}" ]] && ok "${SH}: snap" || fail "${SH} snap: ${out}"

    # ── WORKBENCH_SSH_AGENT ───────────────────────────────────────────────────
    clear_sockets
    start_agent "${FLATPAK}"
    SSH_AUTH_SOCK="${FLATPAK}" ssh-add -q "${WORK}/vault-key" 2>/dev/null

    out="$(SSH_AUTH_SOCK="${DESKTOP}" in_shell "${SH}" "${SHOW}" 2>&1)"
    [[ "${out}" == "${DESKTOP}" ]] && ok "${SH}: unset → SSH_AUTH_SOCK unchanged" || fail "${SH} unset: ${out}"

    out="$(WORKBENCH_SSH_AGENT=off SSH_AUTH_SOCK="${DESKTOP}" in_shell "${SH}" "${SHOW}" 2>&1)"
    [[ "${out}" == "${DESKTOP}" ]] && ok "${SH}: off → SSH_AUTH_SOCK unchanged" || fail "${SH} off: ${out}"

    out="$(WORKBENCH_SSH_AGENT=bitwarden SSH_AUTH_SOCK="${DESKTOP}" in_shell "${SH}" 'ssh-add -L' 2>&1)"
    [[ "${out}" == *" vault-key" ]] \
        && ok "${SH}: bitwarden → ssh-add -L lists the Flatpak's keys" || fail "${SH} bitwarden: ${out}"

    out="$(WORKBENCH_SSH_AGENT=bitwarden SSH_CONNECTION="192.0.2.1 5 192.0.2.2 22" SSH_AUTH_SOCK="${DESKTOP}" in_shell "${SH}" "${SHOW}" 2>&1)"
    [[ "${out}" == "${DESKTOP}" ]] && ok "${SH}: an agent forwarded over ssh is kept" || fail "${SH} forwarded: ${out}"

    out="$(WORKBENCH_SSH_AGENT=1password SSH_AUTH_SOCK="${DESKTOP}" in_shell "${SH}" "${SHOW}" 2>&1)"
    [[ "${out}" == "${DESKTOP}" ]] \
        && ok "${SH}: the chosen agent has no socket → unchanged, no message" || fail "${SH} no socket: ${out}"

    out="$(WORKBENCH_SSH_AGENT="${DESKTOP}" in_shell "${SH}" "${SHOW}" 2>&1)"
    [[ "${out}" == "${DESKTOP}" ]] && ok "${SH}: a full socket path is used as given" || fail "${SH} path: ${out}"

    out="$(WORKBENCH_SSH_AGENT=bitwardn SSH_AUTH_SOCK="${DESKTOP}" in_shell "${SH}" "${SHOW}" 2>&1)"
    [[ "${out}" == *"[WARN] WORKBENCH_SSH_AGENT='bitwardn'"*"${DESKTOP}" ]] \
        && ok "${SH}: an unknown value warns and changes nothing" || fail "${SH} unknown: ${out}"

    # ── ssh-use-agent ─────────────────────────────────────────────────────────
    local_dir="${HOME}/.config/workbench/local"
    saved="${local_dir}/overrides/ssh.sh"
    rm -rf "${HOME}/.config"
    mkdir -p "${local_dir}/overrides"
    printf '# mine\nexport WORKBENCH_SSH_KEY_STORE="file"\n' > "${saved}"

    out="$(SSH_AUTH_SOCK="${DESKTOP}" in_shell "${SH}" 'ssh-use-agent bitwarden && ssh-add -L' 2>&1)"
    [[ "${out}" == *"${FLATPAK} (1 key)"* && "${out}" == *" vault-key" ]] \
        && ok "${SH}: ssh-use-agent bitwarden changes this shell at once" || fail "${SH} use bitwarden: ${out}"
    [[ "$(cat "${saved}")" == '# mine'$'\n''export WORKBENCH_SSH_KEY_STORE="file"'$'\n''export WORKBENCH_SSH_AGENT="bitwarden"' ]] \
        && ok "${SH}: ... and saves it, keeping the rest of the file" || fail "${SH} saved: $(cat "${saved}")"

    in_shell "${SH}" "ssh-use-agent '${DESKTOP}'" >/dev/null 2>&1
    [[ "$(grep -c WORKBENCH_SSH_AGENT "${saved}")" -eq 1 ]] && grep -qxF "export WORKBENCH_SSH_AGENT=\"${DESKTOP}\"" "${saved}" \
        && ok "${SH}: a second choice, by socket path, replaces the first" || fail "${SH} replace: $(cat "${saved}")"

    in_shell "${SH}" 'ssh-use-agent off' >/dev/null 2>&1
    [[ "$(cat "${saved}")" == '# mine'$'\n''export WORKBENCH_SSH_KEY_STORE="file"' ]] \
        && ok "${SH}: off removes the line and nothing else" || fail "${SH} off: $(cat "${saved}")"

    out="$(SSH_AUTH_SOCK="${DESKTOP}" in_shell "${SH}" "ssh-use-agent 1password; ${SHOW}" 2>&1)"
    [[ "${out}" == *"no 1password agent found yet"*"https://www.1password.dev/ssh/get-started"*"${DESKTOP}" ]] \
        && ok "${SH}: an agent that isn't on: says how to turn it on, shell unchanged" || fail "${SH} 1password off: ${out}"

    dead_socket "${NATIVE}"
    mv "${FLATPAK}" "${FLATPAK}.away"
    out="$(in_shell "${SH}" 'ssh-use-agent bitwarden' 2>&1)"
    mv "${FLATPAK}.away" "${FLATPAK}"
    [[ "${out}" == *"nothing answers there"*"https://bitwarden.com/help/ssh-agent/"* ]] \
        && ok "${SH}: a closed app is reported, with its help page" || fail "${SH} closed app: ${out}"

    cp "${saved}" "${WORK}/before"
    out="$(in_shell "${SH}" 'ssh-use-agent bogus; echo "rc=$?"; ssh-use-agent "/a\$(id)"; echo "rc=$?"; ssh-use-agent; echo "rc=$?"' 2>&1)"
    [[ "$(grep -c '^rc=2$' <<< "${out}")" -eq 3 ]] && cmp -s "${saved}" "${WORK}/before" \
        && ok "${SH}: a bad value, an unsafe path and no terminal are refused, nothing saved" || fail "${SH} refused: ${out}"

    out="$(WITH_PICK=1 FAKE_PICK=1 in_shell "${SH}" 'ssh-use-agent; ssh-use-agent --show' 2>&1)"
    [[ "${out}" == *"bitwarden saved"*"Chosen:      bitwarden"*"bitwarden:   ${FLATPAK} (1 key)"*"1password:   no agent found"* ]] \
        && ok "${SH}: picks from a list; --show reports the choice and the agents" || fail "${SH} pick: ${out}"

    printf 'export WORKBENCH_SSH_AGENT=off\n' > "${local_dir}/settings.sh"
    out="$(in_shell "${SH}" 'ssh-use-agent bitwarden; echo "rc=$?"' 2>&1)"
    [[ "${out}" == *"settings.sh line 1 sets WORKBENCH_SSH_AGENT"*"rc=1" ]] \
        && ok "${SH}: refuses when settings.sh would win, and names the line" || fail "${SH} settings wins: ${out}"
    printf '# x\nexport SSH_AUTH_SOCK=/old.sock\n' > "${local_dir}/settings.sh"
    out="$(in_shell "${SH}" 'ssh-use-agent bitwarden' 2>&1)"
    [[ "${out}" == *"settings.sh line 2 sets SSH_AUTH_SOCK"* ]] \
        && ok "${SH}: warns about an old SSH_AUTH_SOCK line in settings.sh" || fail "${SH} old export: ${out}"
    rm -rf "${HOME}/.config"
done

finish
