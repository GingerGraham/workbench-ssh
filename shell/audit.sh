#!/usr/bin/env bash
# shell/audit.sh — workbench-ssh
# ssh-audit-keys: a read-only report of the SSH keys this machine uses or
# trusts, with a verdict for each. Registered at tier: tools (workbench.yml).
# Uses the helpers in shell/keys.sh and shell/agent.sh.
#
# Nothing here changes, removes or uploads anything, and only --vaults can
# ask for a password. Sourced into the user's own bash or zsh: the same rules
# as shell/keys.sh apply.
#
# Rows are collected as TAB-separated lines:
#     fingerprint  bits  type  comment  where
# with "-" for anything unknown (a tab-separated `read` would swallow an
# empty field).

_wb_declare_availability ssh-keygen ssh-audit-keys

# ── Verdicts ──────────────────────────────────────────────────────────────────
# _wb_ssh_key_verdict <type> <bits> — prints "verdict<TAB>note". The one place
# the rules live: policy as of December 2026 (NSA advisory, 1 Dec 2026).
# workbench-gpg's gpg-audit-keys gives the same verdicts for GPG keys.
_wb_ssh_key_verdict() {
    local verdict="-" note=""
    case "$1" in
        RSA)
            if [[ "$2" -ge 3072 ]]; then verdict="ok"
            elif [[ "$2" -ge 2048 ]]; then verdict="rotate"
            else verdict="weak"
            fi ;;
        DSA) verdict="weak" ;;
        ECDSA)
            case "$2" in
                384|521) verdict="ok" ;;
                *)       verdict="rotate" ;;
            esac ;;
        MLDSA44-ED25519) verdict="ok" ;;
        ED25519) verdict="rotate" ;;
        ED25519-SK|ECDSA-SK) verdict="rotate"; note="no larger hardware key type yet" ;;
        *) note="unknown key type" ;;
    esac
    printf '%s\t%s\n' "${verdict}" "${note}"
}

# ── Collecting ────────────────────────────────────────────────────────────────

# _wb_ssh_audit_parse <where> <ssh-keygen -l listing> — the listing as rows.
# A line is "<bits> <fingerprint> <comment> (<TYPE>)".
_wb_ssh_audit_parse() {
    [[ -n "$2" ]] || return 1
    _WBK_WHERE="$1" awk '
        NF >= 3 {
            ktype = $NF
            gsub(/[()]/, "", ktype)
            sub(/-CERT$/, "", ktype)
            comment = $0
            sub(/^[^ ]+ +[^ ]+ +/, "", comment)
            sub(/ *\([^()]*\)$/, "", comment)
            gsub(/\t/, " ", comment)
            if (comment == "" || comment == "no comment") comment = "-"
            printf "%s\t%s\t%s\t%s\t%s\n", $2, $1, ktype, comment, ENVIRON["_WBK_WHERE"]
        }' <<< "$2"
}

# _wb_ssh_audit_rows <where> — public key lines on stdin (plain, .pub or
# authorized_keys) become rows. 1 when none of them is a key.
_wb_ssh_audit_rows() {
    _wb_ssh_audit_parse "$1" "$(ssh-keygen -lf - 2>/dev/null)"
}

# _wb_ssh_audit_unread <where> <why>
_wb_ssh_audit_unread() {
    printf -- '-\t-\t-\t%s\t%s\n' "$2" "$1"
}

# _wb_ssh_audit_agent <socket> <where>
_wb_ssh_audit_agent() {
    local keys rc
    keys="$(SSH_AUTH_SOCK="$1" ssh-add -L </dev/null 2>/dev/null)"
    rc=$?
    case "${rc}" in
        0) _wb_ssh_audit_rows "$2" <<< "${keys}" ;;
        1) ;;  # no identities
        *) log_warn "ssh: couldn't reach the agent at $1" >&2 ;;
    esac
    return 0
}

# The agent at SSH_AUTH_SOCK, then each password manager's socket that
# exists, then the Windows agent on WSL.
_wb_ssh_audit_agents() {
    local own="${SSH_AUTH_SOCK:-}" manager="" label="" sockets="" sock="" asked="" keys="" rc=0 own_name=""

    if ! command -v ssh-add >/dev/null 2>&1; then
        log_warn "ssh: ssh-add isn't installed — no agent checked" >&2
    else
        # Is SSH_AUTH_SOCK itself a password manager's socket?
        if [[ -n "${own}" ]]; then
            for manager in 1password bitwarden; do
                sockets="$(_wb_ssh_agent_sockets "${manager}")"
                while IFS= read -r sock; do
                    [[ -S "${sock}" && "${sock}" -ef "${own}" ]] && own_name="${manager}"
                done <<< "${sockets}"
            done
            if [[ -n "${own_name}" ]]; then
                log_info "ssh: checking the $(_wb_ssh_store_label "${own_name}") agent…" >&2
                _wb_ssh_audit_agent "${own}" "agent:${own_name}"
            else
                _wb_ssh_audit_agent "${own}" "agent"
            fi
            asked="${own}"
        fi
        for manager in 1password bitwarden; do
            label="$(_wb_ssh_store_label "${manager}")"
            sockets="$(_wb_ssh_agent_sockets "${manager}")"
            while IFS= read -r sock; do
                [[ -S "${sock}" ]] || continue
                [[ -n "${own}" && "${sock}" -ef "${own}" ]] && continue
                # A second path to a socket already asked (a symlink).
                [[ -n "${asked}" && "${sock}" -ef "${asked}" ]] && continue
                log_info "ssh: checking the ${label} agent…" >&2
                _wb_ssh_audit_agent "${sock}" "agent:${manager}"
                asked="${sock}"
            done <<< "${sockets}"
        done
    fi

    if [[ "${WORKBENCH_WSL:-}" == "true" ]] && command -v ssh-add.exe >/dev/null 2>&1; then
        log_info "ssh: checking the Windows SSH agent…" >&2
        keys="$(ssh-add.exe -L </dev/null 2>/dev/null)"
        rc=$?
        if [[ "${rc}" -eq 0 ]]; then
            keys="$(printf '%s\n' "${keys}" | tr -d '\r')"
            _wb_ssh_audit_rows "agent:windows" <<< "${keys}"
        elif [[ "${rc}" -ne 1 ]]; then
            log_warn "ssh: couldn't reach the Windows SSH agent" >&2
        fi
    fi
    return 0
}

# _wb_ssh_audit_private <file> <where> — a private key with no .pub beside
# it. Never prompts: ssh-keygen -l reads only the public half, and -y is
# given an empty passphrase (older OpenSSH needs -y for a PEM key).
_wb_ssh_audit_private() {
    local file="$1" where="$2" listing="" pub="" top=""
    listing="$(ssh-keygen -lf "${file}" </dev/null 2>/dev/null)"
    _wb_ssh_audit_parse "${where}" "${listing}" && return 0
    pub="$(ssh-keygen -y -P '' -f "${file}" </dev/null 2>/dev/null)"
    if [[ -n "${pub}" ]] && _wb_ssh_audit_rows "${where}" <<< "${pub}"; then
        return 0
    fi
    top="$(command head -n 3 "${file}" 2>/dev/null)"
    case "${top}" in
        *ENCRYPTED*) _wb_ssh_audit_unread "${where}" "can't read without passphrase" ;;
        *)           _wb_ssh_audit_unread "${where}" "can't read" ;;
    esac
}

# ~/.ssh: every .pub file, private keys without one, and the authorized keys.
_wb_ssh_audit_files() {
    local files="" file="" name="" first="" shown=""
    [[ -d "${HOME}/.ssh" ]] || return 0
    # find, not a glob (zsh), with "/." so a symlinked ~/.ssh is followed.
    files="$(command find "${HOME}/.ssh/." -mindepth 1 -maxdepth 1 2>/dev/null | LC_ALL=C command sort)"
    while IFS= read -r file; do
        name="${file##*/}"
        file="${HOME}/.ssh/${name}"
        [[ -n "${name}" && -f "${file}" ]] || continue
        # shellcheck disable=SC2088  # the literal ~ is what's shown
        shown='~/.ssh/'"${name}"
        case "${name}" in
            *.pub)
                _wb_ssh_audit_rows "${shown}" < "${file}" \
                    || _wb_ssh_audit_unread "${shown}" "can't read" ;;
            authorized_keys|authorized_keys2|known_hosts*|config|environment) ;;
            *)
                [[ -f "${file}.pub" ]] && continue
                first=""
                { IFS= read -r first < "${file}"; } 2>/dev/null
                case "${first}" in
                    "-----BEGIN "*"PRIVATE KEY-----"*)
                        _wb_ssh_audit_private "${file}" "${shown}" ;;
                esac ;;
        esac
    done <<< "${files}"
    # Last, so each row lists this user's own copies of a key first.
    for name in authorized_keys authorized_keys2; do
        [[ -f "${HOME}/.ssh/${name}" ]] && _wb_ssh_audit_rows "${name}" < "${HOME}/.ssh/${name}"
    done
    return 0
}

# This machine's own host keys. _WB_SSH_HOST_KEY_DIR is for the tests.
_wb_ssh_audit_host_keys() {
    local dir="${_WB_SSH_HOST_KEY_DIR:-/etc/ssh}" files="" file=""
    files="$(command find "${dir}/." -mindepth 1 -maxdepth 1 -name 'ssh_host_*_key.pub' 2>/dev/null | LC_ALL=C command sort)"
    while IFS= read -r file; do
        [[ -n "${file}" && -r "${file}" ]] || continue
        _wb_ssh_audit_rows "${dir}/${file##*/}" < "${file}"
    done <<< "${files}"
    return 0
}

# _wb_ssh_audit_vaults <bitwarden is unlocked: 0|1> — keys held in a vault,
# loaded into an agent or not. Public keys only.
_wb_ssh_audit_vaults() {
    local listing="" items="" id="" title="" pub="" keys=""

    if ! command -v op >/dev/null 2>&1; then
        log_info "ssh: op isn't installed — no 1Password vault checked" >&2
    elif ! command -v python3 >/dev/null 2>&1; then
        log_warn "ssh: python3 isn't installed — 1Password vault not checked" >&2
    else
        log_info "ssh: asking 1Password for its SSH keys…" >&2
        if listing="$(op item list --categories "SSH Key" --format json </dev/null)" \
            && items="$(printf '%s' "${listing}" | python3 -c '
import json, sys
for item in json.load(sys.stdin):
    print("%s\t%s" % (item.get("id", ""), " ".join((item.get("title") or "").split())))
')"; then
            while IFS=$'\t' read -r id title; do
                [[ -n "${id}" ]] || continue
                pub="$(op item get "${id}" --fields "label=public key" </dev/null | tr -d '\r"' | awk 'NR == 1 { print $1, $2 }')"
                [[ -n "${pub}" ]] && _wb_ssh_audit_rows "vault:1password" <<< "${pub} ${title}"
            done <<< "${items}"
        else
            log_warn "ssh: couldn't read 1Password — vault not checked" >&2
        fi
    fi

    if ! command -v bw >/dev/null 2>&1; then
        log_info "ssh: bw isn't installed — no Bitwarden vault checked" >&2
    elif [[ "$1" -eq 1 ]]; then
        log_info "ssh: asking Bitwarden for its SSH keys…" >&2
        # `bw list` prints private keys: straight to python, public half out.
        if keys="$(bw --nointeraction list items </dev/null | python3 -c '
import json, sys
try:
    items = json.load(sys.stdin)
except ValueError:
    sys.exit(2)
for item in items:
    if item.get("type") == 5:
        public = ((item.get("sshKey") or {}).get("publicKey") or "").split()
        if len(public) >= 2:
            print("%s %s %s" % (public[0], public[1], " ".join((item.get("name") or "").split())))
')"; then
            [[ -n "${keys}" ]] && _wb_ssh_audit_rows "vault:bitwarden" <<< "${keys}"
        else
            log_warn "ssh: couldn't read Bitwarden — vault not checked" >&2
        fi
    fi
    return 0
}

# ── Reporting ─────────────────────────────────────────────────────────────────

# One row per fingerprint, listing every place it was found.
_wb_ssh_audit_merge() {
    awk -F '\t' '
        NF < 5 { next }
        {
            key = ($1 == "-") ? "-" NR : $1
            if (!(key in fp)) {
                order[++n] = key
                fp[key] = $1; bits[key] = $2; ktype[key] = $3; comment[key] = $4; where[key] = $5
                seen[key, $5] = 1
                next
            }
            if (comment[key] == "-") comment[key] = $4
            if (!((key, $5) in seen)) { seen[key, $5] = 1; where[key] = where[key] ", " $5 }
        }
        END {
            for (i = 1; i <= n; i++) {
                k = order[i]
                print fp[k] "\t" bits[k] "\t" ktype[k] "\t" comment[k] "\t" where[k]
            }
        }'
}

# TAB-separated rows on stdin, header first.
_wb_ssh_table() {
    if command -v workbench_table >/dev/null 2>&1; then
        workbench_table --title-columns 2
    elif command -v column >/dev/null 2>&1; then
        column -t -s "$(printf '\t')"
    else
        command cat
    fi
}

# _wb_ssh_audit_report <rows file> <work file> — the table, the counts and
# what to do. 1 when anything is rotate or weak.
_wb_ssh_audit_report() {
    local found="$1" sorted="$2" merged="" tab="" fp="" bits="" ktype="" comment="" where=""
    local result="" verdict="" note="" rank=0 n=0 ok=0 rotate=0 weak=0

    tab="$(printf '\t')"
    merged="$(_wb_ssh_audit_merge < "${found}")"
    : >| "${sorted}"
    while IFS="${tab}" read -r fp bits ktype comment where; do
        [[ -n "${fp}" ]] || continue
        n=$((n + 1))
        verdict="-"; note=""; rank=4
        if [[ "${fp}" != "-" ]]; then
            result="$(_wb_ssh_key_verdict "${ktype}" "${bits}")"
            verdict="${result%%"${tab}"*}"
            note="${result#*"${tab}"}"
        fi
        case "${verdict}" in
            weak)   rank=1; weak=$((weak + 1)) ;;
            rotate) rank=2; rotate=$((rotate + 1)) ;;
            ok)     rank=3; ok=$((ok + 1)) ;;
        esac
        if [[ -n "${note}" ]]; then
            if [[ "${comment}" == "-" ]]; then comment="(${note})"; else comment="${comment} (${note})"; fi
        fi
        printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
            "${rank}" "${n}" "${verdict}" "${ktype}" "${bits}" "${fp}" "${comment}" "${where}" >> "${sorted}"
    done <<< "${merged}"

    if [[ "${n}" -eq 0 ]]; then
        echo "No SSH keys found."
    else
        {
            printf 'VERDICT\tTYPE\tBITS\tFINGERPRINT\tCOMMENT\tWHERE\n'
            command sort -t "${tab}" -k1,1n -k2,2n "${sorted}" | command cut -f3-
        } | _wb_ssh_table
    fi
    printf '\n%s ok, %s rotate, %s weak\n' "${ok}" "${rotate}" "${weak}"
    if [[ $((rotate + weak)) -gt 0 ]]; then
        printf '\nNext steps:\n'
        printf '  1. ssh-create-key makes the replacement.\n'
        printf '  2. Add it where the old key is used: ssh-copy-bw <host>, or your forge'"'"'s SSH key settings.\n'
        printf '  3. Remove the old key from authorized_keys, your forges and your vault.\n'
    fi
    if command -v gpg-audit-keys >/dev/null 2>&1; then
        printf '\nGPG keys: run gpg-audit-keys\n'
    fi
    [[ $((rotate + weak)) -eq 0 ]]
}

# _wb_ssh_audit_run <host keys: 0|1> <vaults: 0|1> <bitwarden ok: 0|1>
# Only ever run in a subshell (see ssh-audit-keys): _wbk_tmp is deliberately
# not local, so the traps still see it once this function has returned.
_wb_ssh_audit_run() {
    local rows=""
    _wbk_tmp=""
    trap 'command rm -rf -- "${_wbk_tmp}"' EXIT
    trap 'command rm -rf -- "${_wbk_tmp}"; exit 130' INT
    trap 'command rm -rf -- "${_wbk_tmp}"; exit 143' TERM HUP
    _wbk_tmp="$(_wb_ssh_secret_tmpdir)" || {
        log_error "ssh: couldn't create a private temp directory"
        return 2
    }
    rows="${_wbk_tmp}/rows"
    : >| "${rows}"
    _wb_ssh_audit_agents >> "${rows}"
    _wb_ssh_audit_files >> "${rows}"
    [[ "$1" -eq 1 ]] && _wb_ssh_audit_host_keys >> "${rows}"
    [[ "$2" -eq 1 ]] && _wb_ssh_audit_vaults "$3" >> "${rows}"
    _wb_ssh_audit_report "${rows}" "${_wbk_tmp}/sorted"
}

# ── ssh-audit-keys ────────────────────────────────────────────────────────────
ssh-audit-keys() {
    local usage="Usage: ssh-audit-keys [--host-keys] [--vaults]

Lists the SSH keys on this machine with a verdict for each: ok, rotate or
weak. Reads the SSH agents, ~/.ssh and authorized_keys. Changes nothing.

  --host-keys   include this machine's own host keys (/etc/ssh)
  --vaults      include the SSH keys in 1Password and Bitwarden; either may
                ask you to unlock it

Exit status: 0 nothing flagged, 1 something to rotate or weak, 2 bad usage."
    local host_keys=0 vaults=0 bitwarden=0

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --host-keys) host_keys=1 ;;
            --vaults)    vaults=1 ;;
            -h|--help)   printf '%s\n' "${usage}"; return 0 ;;
            *)
                log_error "ssh: unknown argument '$1'"; printf '%s\n' "${usage}"; return 2 ;;
        esac
        shift
    done
    command -v ssh-keygen >/dev/null 2>&1 || { log_error "ssh: ssh-keygen isn't installed"; return 2; }

    # Unlock here, not in the subshell: bw-unlock sets BW_SESSION.
    if [[ "${vaults}" -eq 1 ]]; then
        log_info "ssh: --vaults reads your password managers' vaults. They may ask you to unlock them."
        if command -v bw >/dev/null 2>&1; then
            if ! command -v python3 >/dev/null 2>&1; then
                log_warn "ssh: python3 isn't installed — Bitwarden vault not checked"
            elif _wb_ssh_bw_ready; then
                bitwarden=1
            else
                log_warn "ssh: Bitwarden vault not checked"
            fi
        fi
    fi

    ( _wb_ssh_audit_run "${host_keys}" "${vaults}" "${bitwarden}" )
}
