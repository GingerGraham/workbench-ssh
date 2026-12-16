#!/usr/bin/env bash
# tests/check-audit-keys.sh — workbench-ssh
# ssh-audit-keys (shell/audit.sh), in bash and zsh, over real keys in a
# scratch HOME, our own ssh-agents, and stub op, bw and ssh-add.exe. Plain
# bash, numbered OK:/FAIL: checks.
#
# SC2015: '[[ cond ]] && ok || fail' is this suite's assertion idiom.
# SC2016: the commands for the child shell are single-quoted on purpose.
# SC2088: the literal ~ is what the audit prints.
# shellcheck disable=SC2015,SC2016,SC2088
set -uo pipefail

# shellcheck source=tests/lib-sandbox.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib-sandbox.sh"

if ! command -v ssh-keygen >/dev/null 2>&1; then
    echo "SKIP: ssh-keygen not installed"
    exit 0
fi

MLDSA=0
case $'\n'"$(ssh -Q key 2>/dev/null)"$'\n' in *$'\n'ssh-mldsa44-ed25519$'\n'*) MLDSA=1 ;; esac
export WITH_TABLE=1

# ── Fixtures ──────────────────────────────────────────────────────────────────
KEYS="${WORK}/keys"
mkdir -p "${KEYS}" "${WORK}/op" "${WORK}/bw" "${WORK}/winssh" "${WORK}/hostkeys" "${WORK}/empty"
gen() { # gen <file> <comment> <ssh-keygen options...>
    local file="$1" comment="$2"; shift 2
    ssh-keygen -q "$@" -C "${comment}" -f "${KEYS}/${file}" >/dev/null
}
gen rsa2048 "rsa two" -t rsa -b 2048 -N ''
gen rsa3072 "rsa three" -t rsa -b 3072 -N ''
gen ec256 "ec 256" -t ecdsa -b 256 -N ''
gen ec384 "ec 384" -t ecdsa -b 384 -N ''
gen ed "ed key" -t ed25519 -N ''
gen auth "auth only" -t ed25519 -N ''
gen locked "locked" -t ed25519 -N 'secret phrase'
gen legacy "legacy" -t rsa -b 2048 -m PEM -N 'secret phrase'
gen oldpem "old pem" -t rsa -b 3072 -m PEM -N ''
gen host "host" -t ed25519 -N ''
gen vault "" -t rsa -b 2048 -N ''
[[ "${MLDSA}" -eq 1 ]] && gen ml "ml key" -t mldsa44-ed25519 -N ''

fp_of() { ssh-keygen -lf "${KEYS}/$1.pub" | awk '{ print $2 }'; }
# Field <n> of the row for a key: 1 VERDICT 2 TYPE 3 BITS 4 FP 5 COMMENT 6 WHERE
cell() { awk -F '\t' -v fp="$(fp_of "$1")" -v n="$2" '$4 == fp { print $n }' <<< "${out}"; }
rows_for() { awk -F '\t' -v fp="$(fp_of "$1")" '$4 == fp' <<< "${out}" | wc -l | tr -d ' '; }

populate() {
    rm -rf "${HOME}/.ssh" "${HOME}/.1password" "${HOME}/.bitwarden-ssh-agent.sock"
    mkdir -p "${HOME}/.ssh"
    chmod 700 "${HOME}/.ssh"
    local k
    for k in rsa2048 rsa3072 ec256 ec384 ed; do cp "${KEYS}/${k}" "${KEYS}/${k}.pub" "${HOME}/.ssh/"; done
    [[ "${MLDSA}" -eq 1 ]] && cp "${KEYS}/ml" "${KEYS}/ml.pub" "${HOME}/.ssh/"
    # Private keys with no .pub beside them.
    cp "${KEYS}/locked" "${HOME}/.ssh/locked"
    cp "${KEYS}/legacy" "${HOME}/.ssh/legacy"
    cp "${KEYS}/oldpem" "${HOME}/.ssh/oldpem"
    chmod 600 "${HOME}/.ssh/locked" "${HOME}/.ssh/legacy" "${HOME}/.ssh/oldpem"
    printf 'Host x\n' > "${HOME}/.ssh/config"
    {
        echo "# a comment"
        echo
        printf 'command="echo a b",no-pty,from="10.0.0.1" %s\n' "$(cat "${KEYS}/auth.pub")"
        cat "${KEYS}/ed.pub"
        echo "not a key"
    } > "${HOME}/.ssh/authorized_keys"
    cp "${KEYS}/host.pub" "${WORK}/hostkeys/ssh_host_ed25519_key.pub"
}

# Our own agent, holding two of the keys.
AGENT="${WORK}/own.sock"
start_agent "${AGENT}"
SSH_AUTH_SOCK="${AGENT}" ssh-add "${KEYS}/ed" "${KEYS}/rsa3072" >/dev/null 2>&1

export _WB_SSH_HOST_KEY_DIR="${WORK}/hostkeys"

for SH in ${SHELLS}; do
    populate
    out="$(SSH_AUTH_SOCK="${AGENT}" in_shell "${SH}" 'ssh-audit-keys' 2>"${WORK}/err")"; rc=$?
    err="$(cat "${WORK}/err")"

    bad=""
    for spec in "rsa2048 rotate RSA 2048" "rsa3072 ok RSA 3072" "ec256 rotate ECDSA 256" "ec384 ok ECDSA 384" \
        "ed rotate ED25519 256" "auth rotate ED25519 256" "locked rotate ED25519 256" "oldpem ok RSA 3072"; do
        read -r k verdict ktype bits <<< "${spec}"
        got="$(cell "${k}" 1) $(cell "${k}" 2) $(cell "${k}" 3)"
        [[ "${got}" == "${verdict} ${ktype} ${bits}" ]] || bad="${bad} [${k}: '${got}']"
    done
    [[ -z "${bad}" ]] \
        && ok "${SH}: verdict, type and size for each key" \
        || fail "${SH} verdicts:${bad} ${out} ${err}"
    if [[ "${MLDSA}" -eq 1 ]]; then
        [[ "$(cell ml 1)" == "ok" && "$(cell ml 2)" == "MLDSA44-ED25519" ]] \
            && ok "${SH}: mldsa44-ed25519 is ok" \
            || fail "${SH} mldsa: ${out}"
    else
        echo "SKIP: this OpenSSH has no mldsa44-ed25519"
    fi

    [[ "$(rows_for ed)" == "1" && "$(cell ed 6)" == "agent, ~/.ssh/ed.pub, authorized_keys" && "$(cell ed 5)" == "ed key" ]] \
        && ok "${SH}: one key in the agent and two files is one row listing all three" \
        || fail "${SH} merge: $(cell ed 6) / ${out}"
    [[ "$(cell auth 6)" == "authorized_keys" && "$(cell auth 5)" == "auth only" ]] \
        && ok "${SH}: authorized_keys lines with options are read; comments and junk are not" \
        || fail "${SH} authorized_keys: ${out}"
    [[ "$(cell locked 6)" == "~/.ssh/locked" && "$(cell oldpem 6)" == "~/.ssh/oldpem" ]] \
        && ok "${SH}: private keys with no .pub are listed" \
        || fail "${SH} private only: ${out}"
    legacy="$(awk -F '\t' '$6 == "~/.ssh/legacy"' <<< "${out}")"
    [[ "${legacy}" == "-"$'\t'* && "${legacy}" == *"can't read without passphrase"* ]] \
        && ok "${SH}: an encrypted legacy PEM key is reported, with no verdict" \
        || fail "${SH} legacy: '${legacy}' ${out}"

    want_ok=3; [[ "${MLDSA}" -eq 1 ]] && want_ok=4
    [[ "${rc}" -eq 1 && "${out}" == *$'\n'"${want_ok} ok, 5 rotate, 0 weak"$'\n'* && "${out}" == *"Next steps:"*"ssh-create-key"* \
        && "${out}" != *"gpg-audit-keys"* && "${out}" != *"ssh_host"* ]] \
        && ok "${SH}: summary counts, next steps, exit 1; no host keys or GPG line unasked" \
        || fail "${SH} summary: rc ${rc}, ${out}"
    order="$(awk -F '\t' 'NF == 6 && $1 != "VERDICT" { print $1 }' <<< "${out}" | uniq | tr '\n' ' ')"
    [[ "${order}" == "rotate ok - " ]] \
        && ok "${SH}: rows sorted by verdict" \
        || fail "${SH} order: '${order}'"
    [[ -z "$(find "${XDG_RUNTIME_DIR}" -mindepth 1 -name 'wb-ssh.*')" ]] \
        && ok "${SH}: the temp directory is removed" \
        || fail "${SH} temp left behind"

    out="$(WITH_TABLE=0 in_shell "${SH}" 'ssh-audit-keys' 2>/dev/null)"
    [[ "${out}" == "VERDICT"*"TYPE"*"FINGERPRINT"*"WHERE"* && "${out}" == *"$(fp_of rsa3072)"* ]] \
        && ok "${SH}: without workbench_table, column lays the table out" \
        || fail "${SH} column fallback: ${out}"

    out="$(in_shell "${SH}" 'gpg-audit-keys() { :; }; ssh-audit-keys' 2>/dev/null)"
    [[ "$(tail -n 1 <<< "${out}")" == "GPG keys: run gpg-audit-keys" ]] \
        && ok "${SH}: names gpg-audit-keys last, when it exists" \
        || fail "${SH} gpg line: ${out}"

    out="$(in_shell "${SH}" 'ssh-audit-keys --host-keys' 2>/dev/null)"
    [[ "$(cell host 6)" == "${WORK}/hostkeys/ssh_host_ed25519_key.pub" && "$(cell host 1)" == "rotate" ]] \
        && ok "${SH}: --host-keys adds the host keys" \
        || fail "${SH} host keys: ${out}"

    # ── Exit status ───────────────────────────────────────────────────────────
    rm -rf "${HOME}/.ssh"; mkdir -p "${HOME}/.ssh"
    cp "${KEYS}/rsa3072.pub" "${KEYS}/ec384.pub" "${HOME}/.ssh/"
    cp "${KEYS}/legacy" "${HOME}/.ssh/legacy"; chmod 600 "${HOME}/.ssh/legacy"
    out="$(in_shell "${SH}" 'ssh-audit-keys' 2>/dev/null)"; rc=$?
    [[ "${rc}" -eq 0 && "${out}" == *"2 ok, 0 rotate, 0 weak"* && "${out}" != *"Next steps"* ]] \
        && ok "${SH}: only RSA-3072, P-384 and an unreadable key: exit 0, no next steps" \
        || fail "${SH} clean: rc ${rc}, ${out}"
    rm -rf "${HOME}/.ssh"
    out="$(in_shell "${SH}" 'ssh-audit-keys' 2>&1)"; rc=$?
    [[ "${rc}" -eq 0 && "${out}" == *"No SSH keys found."* && "${out}" == *"0 ok, 0 rotate, 0 weak"* ]] \
        && ok "${SH}: nothing to read: exit 0" \
        || fail "${SH} empty: rc ${rc}, ${out}"
    in_shell "${SH}" 'ssh-audit-keys --bogus' >/dev/null 2>&1; rc=$?
    [[ "${rc}" -eq 2 ]] \
        && ok "${SH}: an unknown argument is status 2" \
        || fail "${SH} bogus: rc ${rc}"

    out="$(in_shell "${SH}" 'for t in "RSA 1024" "RSA 2047" "RSA 2048" "RSA 3071" "RSA 3072" "RSA 4096" "DSA 1024" \
        "ECDSA 256" "ECDSA 384" "ECDSA 521" "ED25519 256" "ED25519-SK 256" "ECDSA-SK 256" "MLDSA44-ED25519 512"; do
            printf "%s=%s\n" "$t" "$(_wb_ssh_key_verdict "${t% *}" "${t#* }" | cut -f1)"; done' 2>&1 | tr '\n' ';')"
    [[ "${out}" == "RSA 1024=weak;RSA 2047=weak;RSA 2048=rotate;RSA 3071=rotate;RSA 3072=ok;RSA 4096=ok;DSA 1024=weak;ECDSA 256=rotate;ECDSA 384=ok;ECDSA 521=ok;ED25519 256=rotate;ED25519-SK 256=rotate;ECDSA-SK 256=rotate;MLDSA44-ED25519 512=ok;" ]] \
        && ok "${SH}: the verdict table" \
        || fail "${SH} table: ${out}"
    out="$(in_shell "${SH}" '_wb_ssh_key_verdict ED25519-SK 256' 2>&1)"
    [[ "${out}" == "rotate"$'\t'"no larger hardware key type yet" ]] \
        && ok "${SH}: hardware keys carry their note" \
        || fail "${SH} sk note: ${out}"

    # ── Password-manager agents ───────────────────────────────────────────────
    rm -rf "${HOME}/.ssh" "${HOME}/.1password"
    pm="${HOME}/.1password/agent.sock"
    start_agent "${pm}"
    SSH_AUTH_SOCK="${pm}" ssh-add "${KEYS}/ec384" >/dev/null 2>&1
    out="$(SSH_AUTH_SOCK="${AGENT}" in_shell "${SH}" 'ssh-audit-keys' 2>"${WORK}/err")"
    err="$(cat "${WORK}/err")"
    [[ "$(cell ec384 6)" == "agent:1password" && "$(cell ed 6)" == "agent" && "${err}" == *"checking the 1Password agent"* ]] \
        && ok "${SH}: asks the 1Password agent too, naming it first" \
        || fail "${SH} 1password agent: ${out} ${err}"
    out="$(SSH_AUTH_SOCK="${pm}" in_shell "${SH}" 'ssh-audit-keys' 2>"${WORK}/err")"
    err="$(cat "${WORK}/err")"
    [[ "$(cell ec384 6)" == "agent:1password" && "$(grep -c 'checking the 1Password agent' <<< "${err}")" == "1" ]] \
        && ok "${SH}: SSH_AUTH_SOCK on the 1Password socket is asked once, under that name" \
        || fail "${SH} same socket: ${out} ${err}"
    rm -rf "${HOME}/.1password"

    out="$(SSH_AUTH_SOCK="${WORK}/nothing.sock" in_shell "${SH}" 'ssh-audit-keys' 2>&1)"; rc=$?
    [[ "${rc}" -eq 0 && "${out}" == *"couldn't reach the agent"* ]] \
        && ok "${SH}: a dead SSH_AUTH_SOCK is a warning, not a failure" \
        || fail "${SH} dead socket: rc ${rc}, ${out}"

    # ── WSL ───────────────────────────────────────────────────────────────────
    cat > "${WORK}/winssh/ssh-add.exe" <<'FAKE'
#!/bin/sh
printf '%s\r\n' "$(cat "${WORK}/keys/ec256.pub")"
FAKE
    chmod +x "${WORK}/winssh/ssh-add.exe"
    out="$(WORKBENCH_WSL=true TEST_PATH="${WORK}/winssh:${WORK}/bin" in_shell "${SH}" 'ssh-audit-keys' 2>"${WORK}/err")"
    [[ "$(cell ec256 6)" == "agent:windows" && "$(cell ec256 5)" == "ec 256" && "${out}" != *$'\r'* ]] \
        && ok "${SH}: on WSL the Windows agent is read, CRs stripped" \
        || fail "${SH} wsl: ${out} $(cat "${WORK}/err")"
    out="$(TEST_PATH="${WORK}/winssh:${WORK}/bin" in_shell "${SH}" 'ssh-audit-keys' 2>/dev/null)"
    [[ "${out}" != *"agent:windows"* ]] \
        && ok "${SH}: not WSL: ssh-add.exe is left alone" \
        || fail "${SH} not wsl: ${out}"

    # ── Vaults ────────────────────────────────────────────────────────────────
    cat > "${WORK}/op/op" <<'FAKE'
#!/bin/sh
printf '%s\n' "$*" >> "${WORK}/state/op.argv"
case "$1 $2" in
    "item list") printf '[{"id":"one","title":"Deploy key","vault":{"id":"v","name":"Private"}}]\n' ;;
    "item get") printf '"%s"\r\n' "$(cut -d' ' -f1,2 "${WORK}/keys/vault.pub")" ;;
    *) exit 1 ;;
esac
FAKE
    cat > "${WORK}/bw/bw" <<'FAKE'
#!/bin/sh
[ "$1" = "--nointeraction" ] && shift
case "$1 ${2:-}" in
    "status ") printf '{"status":"%s"}\n' "$(cat "${WORK}/state/bw.state")" ;;
    "list items")
        pub="$(cut -d' ' -f1,2 "${WORK}/keys/ec256.pub")"
        printf '[{"type":1,"name":"web","login":{"password":"hunter2"}},{"type":5,"name":"BW key","sshKey":{"publicKey":"%s","privateKey":"TOPSECRET"}}]\n' "${pub}" ;;
    *) exit 1 ;;
esac
FAKE
    chmod +x "${WORK}/op/op" "${WORK}/bw/bw"
    VPATH="${WORK}/op:${WORK}/bw:${WORK}/bin"
    rm -f "${WORK}/state/op.argv"
    out="$(TEST_PATH="${VPATH}" in_shell "${SH}" 'ssh-audit-keys' 2>&1)"; rc=$?
    [[ "${rc}" -eq 0 && ! -e "${WORK}/state/op.argv" && "${out}" != *"vault:"* ]] \
        && ok "${SH}: without --vaults, no password manager is run" \
        || fail "${SH} no vaults: rc ${rc}, ${out}"
    echo unlocked > "${WORK}/state/bw.state"
    out="$(TEST_PATH="${VPATH}" in_shell "${SH}" 'ssh-audit-keys --vaults' 2>"${WORK}/err")"; rc=$?
    err="$(cat "${WORK}/err")"
    [[ "${rc}" -eq 1 && "$(cell vault 6)" == "vault:1password" && "$(cell vault 5)" == "Deploy key" \
        && "$(cell ec256 6)" == "vault:bitwarden" && "$(cell ec256 5)" == "BW key" \
        && "${err}" == *"may ask you to unlock"* && "${out}${err}" != *"TOPSECRET"* && "${out}${err}" != *"hunter2"* \
        && "$(cat "${WORK}/state/op.argv")" == *"item list --categories SSH Key"* ]] \
        && ok "${SH}: --vaults lists both vaults' keys, public halves only, and says so first" \
        || fail "${SH} vaults: rc ${rc}, ${out} ${err}"
    echo locked > "${WORK}/state/bw.state"
    out="$(TEST_PATH="${VPATH}" in_shell "${SH}" 'ssh-audit-keys --vaults' 2>&1)"
    [[ "${out}" == *"Bitwarden vault not checked"* && "${out}" == *"vault:1password"* && "${out}" != *"vault:bitwarden"* ]] \
        && ok "${SH}: a locked Bitwarden that isn't unlocked is skipped, the rest still runs" \
        || fail "${SH} locked: ${out}"
    out="$(FAKE_TTY=1 TEST_PATH="${VPATH}" in_shell "${SH}" 'bw-unlock() { echo unlocked > "${WORK}/state/bw.state"; export BW_SESSION=fake; }; ssh-audit-keys --vaults >/dev/null; echo "session=${BW_SESSION}"' 2>/dev/null)"
    [[ "${out}" == *"session=fake"* ]] \
        && ok "${SH}: --vaults offers bw-unlock, in this shell" \
        || fail "${SH} vault unlock: ${out}"
    rm -f "${WORK}/answers" "${WORK}/prompts"

    # ── noclobber ─────────────────────────────────────────────────────────────
    populate
    out="$(WITH_NOCLOBBER=1 in_shell "${SH}" 'ssh-audit-keys' 2>&1)"; rc=$?
    [[ "${rc}" -eq 1 && "${out}" == *"rotate"* && "${out}" != *"cannot overwrite"* && "${out}" != *"file exists"* ]] \
        && ok "${SH}: works with noclobber set" \
        || fail "${SH} noclobber: rc ${rc}, ${out}"
done

# ── Nothing prompts ───────────────────────────────────────────────────────────
# ssh-keygen reads passphrases from /dev/tty, so only a real terminal shows
# whether it would ask: run under script(1), GNU or BSD.
under_tty() { # under_tty <script file> <log> <seconds> — 0 finished in time
    local pid n=0
    rm -f "${WORK}/done"
    if script --version >/dev/null 2>&1; then
        script -qec "${BASH_BIN} $1" /dev/null </dev/null >"$2" 2>&1 &
    else
        script -q /dev/null "${BASH_BIN}" "$1" </dev/null >"$2" 2>&1 &
    fi
    pid=$!
    while [[ ! -e "${WORK}/done" && "${n}" -lt $(($3 * 10)) ]]; do sleep 0.1; n=$((n + 1)); done
    if [[ -e "${WORK}/done" ]]; then wait "${pid}" 2>/dev/null; return 0; fi
    kill "${pid}" 2>/dev/null
    wait "${pid}" 2>/dev/null
    return 1
}

populate
# The control: something that does prompt must be seen to prompt, or a clean
# log from the audit would prove nothing.
printf 'ssh-keygen -y -f "%s/.ssh/locked"\ntouch "%s/done"\n' "${HOME}" "${WORK}" > "${WORK}/probe.sh"
command -v script >/dev/null 2>&1 && under_tty "${WORK}/probe.sh" "${WORK}/probe.log" 5
if ! grep -q "Enter passphrase" "${WORK}/probe.log" 2>/dev/null; then
    echo "SKIP: script(1) can't show a passphrase prompt here — prompt check skipped"
else
    for SH in ${SHELLS}; do
        {
            printf 'export FAKE_TTY=1\n'
            if [[ "${SH}" == "zsh" ]]; then
                printf '"%s" -f -c '\''. "%s/prelude.sh"; ssh-audit-keys'\''\n' "${ZSH_BIN}" "${WORK}"
            else
                printf '. "%s/prelude.sh"\nssh-audit-keys\n' "${WORK}"
            fi
            printf 'echo "rc=$?"\ntouch "%s/done"\n' "${WORK}"
        } > "${WORK}/audit-tty.sh"
        if under_tty "${WORK}/audit-tty.sh" "${WORK}/tty.log" 60; then finished=1; else finished=0; fi
        log="$(cat "${WORK}/tty.log")"
        [[ "${finished}" -eq 1 && "${log}" == *"rc=1"* && "${log}" == *"can't read without passphrase"* && "${log}" != *"Enter passphrase"* ]] \
            && ok "${SH}: on a terminal, encrypted keys never prompt" \
            || fail "${SH} tty: finished ${finished}, ${log}"
    done
fi

finish
