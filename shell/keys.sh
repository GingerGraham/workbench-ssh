#!/usr/bin/env bash
# shell/keys.sh — workbench-ssh
# ssh-create-key, and the helpers it shares with ssh-audit-keys
# (shell/audit.sh). Registered at tier: tools (workbench.yml). Nothing here
# runs at shell start apart from the availability declaration.
#
# Sourced into the user's own bash or zsh: no arrays, no `local` inside a
# loop, no variables named `status` or `path`, and nothing that relies on
# word splitting.

_wb_declare_availability ssh-keygen ssh-create-key

# ── Shared helpers ────────────────────────────────────────────────────────────

# _wb_ssh_short_host — this machine's name up to the first dot. uname, not
# hostname: some distributions don't install hostname.
_wb_ssh_short_host() {
    local name
    name="$(uname -n 2>/dev/null)"
    printf '%s\n' "${name%%.*}"
}

# _wb_ssh_secret_tmpdir
# Prints a fresh 0700 directory for transient key material: $XDG_RUNTIME_DIR
# (per-user tmpfs), then /dev/shm, then $TMPDIR. A copy of workbench-gpg's
# _gpg_secret_tmpdir, so this module stands alone. First sweeps this user's
# leftovers older than 60 minutes from runs that were killed outright.
_wb_ssh_secret_tmpdir() {
    local base=""
    if [[ -n "${XDG_RUNTIME_DIR:-}" && -d "${XDG_RUNTIME_DIR}" && -w "${XDG_RUNTIME_DIR}" ]]; then
        base="${XDG_RUNTIME_DIR}"
    elif [[ -d /dev/shm && -w /dev/shm ]]; then
        base="/dev/shm"
    else
        base="${TMPDIR:-/tmp}"
    fi
    command find "${base%/}/" -mindepth 1 -maxdepth 1 -type d -name 'wb-ssh.*' -user "$(id -u)" -mmin +60 \
        -exec rm -rf {} + 2>/dev/null
    ( umask 077; command mktemp -d "${base%/}/wb-ssh.XXXXXX" )
}

# _wb_ssh_agent_sockets <1password|bitwarden> — candidate agent socket paths,
# most likely first. The same list as workbench-git's
# _git_ssh_agent_sockets: change them together.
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
            # Native app, then the Flathub Flatpak.
            printf '%s\n' "${HOME}/.bitwarden-ssh-agent.sock"
            printf '%s\n' "${HOME}/.var/app/com.bitwarden.desktop/data/.bitwarden-ssh-agent.sock" ;;
    esac
    return 0
}

# _wb_ssh_bw_unlocked — true when the Bitwarden CLI can read the vault now.
_wb_ssh_bw_unlocked() {
    local state
    state="$(bw --nointeraction status 2>/dev/null </dev/null | tr -d ' \r\n')"
    case "${state}" in
        *'"status":"unlocked"'*) return 0 ;;
        *) return 1 ;;
    esac
}

# _wb_ssh_bw_ready — unlocked already, or unlocked now with the user's
# agreement. bw-unlock is workbench-security's; it sets BW_SESSION in this
# shell, so never call this function inside $( ) or ( ).
_wb_ssh_bw_ready() {
    local answer=""
    _wb_ssh_bw_unlocked && return 0
    if command -v bw-unlock >/dev/null 2>&1 && _wb_have_tty; then
        _read_prompt "Unlock Bitwarden now? [Y/n] " answer
        case "${answer}" in
            ''|y|Y|yes|Yes|YES)
                bw-unlock || return 1
                return 0 ;;
        esac
    fi
    if command -v bw-unlock >/dev/null 2>&1; then
        log_error "ssh: Bitwarden isn't unlocked. Run: bw-unlock"
    else
        # shellcheck disable=SC2016  # the command is printed for the user to run
        log_error 'ssh: Bitwarden isn'"'"'t unlocked. Run: export BW_SESSION=$(bw unlock --raw)  (bw login first, if you never have)'
    fi
    return 1
}

# ── Key types ─────────────────────────────────────────────────────────────────

# _wb_ssh_has_mldsa — this OpenSSH knows mldsa44-ed25519 (10.6 or later). The
# whole name: earlier releases have an experimental type ending @openssh.com,
# which servers on the final name don't accept.
_wb_ssh_has_mldsa() {
    local known
    command -v ssh >/dev/null 2>&1 || return 1
    known="$(ssh -Q key 2>/dev/null)"
    case $'\n'"${known}"$'\n' in
        *$'\n'ssh-mldsa44-ed25519$'\n'*) return 0 ;;
        *) return 1 ;;
    esac
}

# _wb_ssh_store_label <store>
_wb_ssh_store_label() {
    case "${1:-}" in
        1password) echo "1Password" ;;
        bitwarden) echo "Bitwarden" ;;
        *)         echo "file" ;;
    esac
}

# _wb_ssh_store_has_type <store> <type>
_wb_ssh_store_has_type() {
    case "$2" in
        rsa|ed25519) return 0 ;;
        ecdsa|mldsa44-ed25519|ed25519-sk|ecdsa-sk) [[ "$1" == "file" ]] ;;
        *) return 1 ;;
    esac
}

# _wb_ssh_type_rows <store> — the types on offer, for workbench_pick. The
# last column is the value: "type:bits".
_wb_ssh_type_rows() {
    printf 'TYPE\tBITS\tNOTE\tID\n'
    printf 'rsa\t4096\tdefault; accepted everywhere\trsa:4096\n'
    printf 'rsa\t3072\taccepted everywhere\trsa:3072\n'
    if [[ "$1" == "file" ]]; then
        printf 'ecdsa\t384\tnot accepted by AWS EC2 or Azure DevOps\tecdsa:384\n'
        printf 'ecdsa\t521\tnot accepted by AWS EC2 or Azure DevOps\tecdsa:521\n'
        if _wb_ssh_has_mldsa; then
            printf "mldsa44-ed25519\t-\tyour own OpenSSH 10.6+ servers; GitHub doesn't accept it\tmldsa44-ed25519:\n"
        fi
    fi
    printf 'ed25519\t-\tonly for a host that accepts nothing else\ted25519:\n'
    if [[ "$1" == "file" ]]; then
        printf 'ed25519-sk\t-\thardware key; still a 256-bit curve\ted25519-sk:\n'
        printf 'ecdsa-sk\t-\thardware key; still a 256-bit curve\tecdsa-sk:\n'
    fi
}

# _wb_ssh_check_bits <type> <bits|""> — 0 when the size is one we offer.
_wb_ssh_check_bits() {
    [[ -z "$2" ]] && return 0
    case "$1:$2" in
        rsa:3072|rsa:4096|ecdsa:384|ecdsa:521) return 0 ;;
        rsa:*)   log_error "ssh: RSA keys are 3072 or 4096 bits (got $2)" ;;
        ecdsa:*) log_error "ssh: ECDSA keys are 384 or 521 bits (got $2)" ;;
        *)       log_error "ssh: --bits applies to rsa and ecdsa only, not $1" ;;
    esac
    return 1
}

# ── Choosing a store ──────────────────────────────────────────────────────────

# _wb_ssh_op_ready — signed in, or with an account set up. `op whoami` fails
# under desktop-app sign-in until another command has been authorised;
# `op account list` shows the accounts without asking for anything.
_wb_ssh_op_ready() {
    op whoami >/dev/null 2>&1 </dev/null && return 0
    [[ -n "$(op account list 2>/dev/null </dev/null)" ]]
}

# _wb_ssh_choose_store <wanted type|""> — prints the store to use. 1password
# needs op ready (above), bitwarden needs bw and python3, file is always there.
_wb_ssh_choose_store() {
    local wanted="${1:-}" rows="" usable="" count=0 one="" why="" chosen="" rc=0

    if [[ -n "${wanted}" ]] && ! _wb_ssh_store_has_type 1password "${wanted}"; then
        why="1Password can't make ${wanted} keys"
    elif ! command -v op >/dev/null 2>&1; then
        why="1Password: op isn't installed"
    elif ! _wb_ssh_op_ready; then
        why="1Password: op has no account signed in or set up"
    else
        rows="${rows}"$'\n'"1password"$'\t'"in your 1Password vault"
        usable="1password"; one="1password"; count=$((count + 1))
    fi

    if [[ -n "${wanted}" ]] && ! _wb_ssh_store_has_type bitwarden "${wanted}"; then
        why="${why:+${why}; }Bitwarden can't make ${wanted} keys"
    elif ! command -v bw >/dev/null 2>&1; then
        why="${why:+${why}; }Bitwarden: bw isn't installed"
    elif ! command -v python3 >/dev/null 2>&1; then
        why="${why:+${why}; }Bitwarden: python3 isn't installed"
    elif ! command -v ssh-keygen >/dev/null 2>&1; then
        why="${why:+${why}; }Bitwarden: ssh-keygen isn't installed"
    else
        rows="${rows}"$'\n'"bitwarden"$'\t'"in your Bitwarden vault"
        usable="${usable:+${usable}, }bitwarden"; one="bitwarden"; count=$((count + 1))
    fi

    if command -v ssh-keygen >/dev/null 2>&1; then
        rows="${rows}"$'\n'"file"$'\t'"a file in ~/.ssh"
        usable="${usable:+${usable}, }file"; one="file"; count=$((count + 1))
    else
        why="${why:+${why}; }file: ssh-keygen isn't installed"
    fi

    case "${count}" in
        0)
            log_error "ssh: no key store is usable — ${why}" >&2
            return 1 ;;
        1)
            [[ "${one}" == "file" ]] && log_info "ssh: using the file store — ${why}" >&2
            printf '%s\n' "${one}"
            return 0 ;;
    esac

    rc=3
    if command -v workbench_pick >/dev/null 2>&1; then
        chosen="$(printf 'STORE\tPRIVATE KEY%s\n' "${rows}" \
            | workbench_pick --prompt "Where should the key be kept?")"
        rc=$?
    fi
    case "${rc}" in
        0) printf '%s\n' "${chosen}" ;;
        1) log_info "ssh: no key created" >&2; return 1 ;;
        *)
            log_error "ssh: more than one key store is usable (${usable}) — pass --store, or set WORKBENCH_SSH_KEY_STORE" >&2
            return 1 ;;
    esac
}

# ── Names and collisions ──────────────────────────────────────────────────────

# _wb_ssh_file_name <name> — the file name for a key: A-Z a-z 0-9 . _ - only,
# spaces become -, no leading dot.
_wb_ssh_file_name() {
    local file
    file="$(printf '%s' "$1" | tr ' ' '-' | LC_ALL=C tr -cd 'A-Za-z0-9._-')"
    while [[ "${file}" == .* ]]; do file="${file#.}"; done
    printf '%s\n' "${file}"
}

# _wb_ssh_valid_name <name>
_wb_ssh_valid_name() {
    case "$1" in
        ''|-*|*$'\n'*|*$'\t'*)
            log_error "ssh: a key name can't be empty, start with '-' or contain tabs"
            return 1 ;;
    esac
    if [[ -z "$(_wb_ssh_file_name "$1")" ]]; then
        log_error "ssh: '$1' has no characters that can be used in a file name (A-Z a-z 0-9 . _ -)"
        return 1
    fi
}

# _wb_ssh_bw_key_names — the names of the SSH keys in the vault. `bw list`
# prints secrets, so it goes straight to python and only names come back.
_wb_ssh_bw_key_names() {
    bw --nointeraction list items </dev/null | python3 -c '
import json, sys
try:
    items = json.load(sys.stdin)
except ValueError:
    sys.exit(2)
for item in items:
    if item.get("type") == 5:
        print((item.get("name") or "").replace("\n", " "))
'
}

# _wb_ssh_op_title_taken <title> <vault|""> — 0 an item has this title, 1 none
# does, 2 op couldn't say.
_wb_ssh_op_title_taken() {
    local errors rc
    errors="$(op item get "$1" ${2:+"--vault=$2"} </dev/null 2>&1 >/dev/null)"
    rc=$?
    [[ "${rc}" -eq 0 ]] && return 0
    case "${errors}" in
        *"More than one item matches"*) return 0 ;;
        *"isn't an item"*) return 1 ;;
    esac
    log_error "ssh: couldn't check 1Password for an item called '$1': ${errors}" >&2
    return 2
}

# _wb_ssh_name_clash <store> <name> <vault> <nopub> <bitwarden names>
# Prints what already uses the name. 0 taken, 1 free, 2 couldn't check.
# shellcheck disable=SC2088  # the literal ~ is what's shown
_wb_ssh_name_clash() {
    local store="$1" name="$2" vault="$3" nopub="$4" names="$5" file rc
    file="$(_wb_ssh_file_name "${name}")"
    if [[ "${store}" == "file" || "${nopub}" != "true" ]]; then
        case "${file}" in
            config|authorized_keys|authorized_keys2|known_hosts|known_hosts2|environment|rc)
                echo "~/.ssh/${file} is one of ssh's own files"
                return 0 ;;
        esac
        if [[ -e "${HOME}/.ssh/${file}" || -L "${HOME}/.ssh/${file}" ]]; then
            echo "~/.ssh/${file} exists"
            return 0
        fi
        if [[ -e "${HOME}/.ssh/${file}.pub" || -L "${HOME}/.ssh/${file}.pub" ]]; then
            echo "~/.ssh/${file}.pub exists"
            return 0
        fi
    fi
    case "${store}" in
        1password)
            _wb_ssh_op_title_taken "${name}" "${vault}"
            rc=$?
            [[ "${rc}" -eq 0 ]] && echo "1Password already has an item with that title"
            return "${rc}" ;;
        bitwarden)
            case $'\n'"${names}"$'\n' in
                *$'\n'"${name}"$'\n'*)
                    echo "Bitwarden already has an SSH key with that name"
                    return 0 ;;
            esac ;;
    esac
    return 1
}

# _wb_ssh_free_name <store> <name> <vault> <nopub> <bitwarden names> — the
# first of <name>-2, -3 ... that nothing uses.
_wb_ssh_free_name() {
    local n=2 rc=0
    while [[ "${n}" -le 50 ]]; do
        _wb_ssh_name_clash "$1" "$2-${n}" "$3" "$4" "$5" >/dev/null
        rc=$?
        if [[ "${rc}" -eq 1 ]]; then
            printf '%s\n' "$2-${n}"
            return 0
        fi
        [[ "${rc}" -eq 2 ]] && return 1
        n=$((n + 1))
    done
    log_error "ssh: '$2' and '$2-2' to '$2-50' are all taken — pass another name" >&2
    return 1
}

# ── Creating the key ──────────────────────────────────────────────────────────

# _wb_ssh_show_key <type> <fingerprint> <public key line>
_wb_ssh_show_key() {
    printf '\nType:        %s\nFingerprint: %s\nPublic key:  %s\n' "$1" "$2" "$3"
}

# _wb_ssh_write_pub <file name> <public key line> — never overwrites.
_wb_ssh_write_pub() {
    local target="${HOME}/.ssh/$1.pub"
    if [[ ! -d "${HOME}/.ssh" ]]; then
        ( umask 077; command mkdir -p "${HOME}/.ssh" ) || return 1
    fi
    if ( umask 022; set -C; printf '%s\n' "$2" > "${target}" ); then
        log_info "ssh: public key written to ${target}"
    else
        log_error "ssh: couldn't write ${target}"
        return 1
    fi
}

# _wb_ssh_json_id — the first "id" in op's item JSON, which is the item's.
# Reads all of its input. The JSON holds the private key, so it goes from op
# to awk and into no variable.
_wb_ssh_json_id() {
    awk '!found && match($0, /"id"[ \t]*:[ \t]*"[^"]*"/) {
             found = 1
             id = substr($0, RSTART, RLENGTH)
             sub(/^"id"[ \t]*:[ \t]*"/, "", id)
             sub(/"$/, "", id)
             print id
         }'
}

# _wb_ssh_create_1password <name> <type> <bits> <vault> <comment> <nopub>
_wb_ssh_create_1password() {
    local name="$1" ktype="$2" bits="$3" vault="$4" comment="$5" nopub="$6"
    local generate="ed25519" id="" pub="" fp="" toml=""
    [[ "${ktype}" == "rsa" ]] && generate="RSA,${bits}"

    id="$(op item create --category ssh --title "${name}" ${vault:+"--vault=${vault}"} \
        --ssh-generate-key "${generate}" --tags workbench --format json </dev/null | _wb_ssh_json_id)"
    if [[ -z "${id}" ]]; then
        log_error "ssh: 1Password didn't create the item"
        return 1
    fi
    # On WSL op is op.exe: strip CRs as well as the quotes --fields may add.
    pub="$(op item get "${id}" --fields "label=public key" </dev/null | tr -d '\r"' | awk 'NR == 1 { print $1, $2 }')"
    case "${pub}" in
        ssh-*) ;;
        *)
            log_error "ssh: created the 1Password item '${name}', but couldn't read its public key"
            return 1 ;;
    esac
    fp="$(op item get "${id}" --fields "label=fingerprint" </dev/null | tr -d '\r"')"

    log_info "ssh: created '${name}' in 1Password"
    case "${vault}" in
        ''|[Pp]ersonal|[Pp]rivate|[Ee]mployee) ;;
        *)
            # shellcheck disable=SC2088  # printed for the user, not expanded
            toml='~/.config/1Password/ssh/agent.toml'
            [[ "${WORKBENCH_WSL:-}" == "true" ]] && toml='%LOCALAPPDATA%\1Password\config\ssh\agent.toml, on the Windows side'
            log_warn "ssh: 1Password's SSH agent offers this key only when agent.toml lists the vault '${vault}' (${toml})" ;;
    esac

    _wb_ssh_show_key "${ktype}${bits:+ ${bits}}" "${fp}" "${pub} ${comment}"
    [[ "${nopub}" == "true" ]] || _wb_ssh_write_pub "$(_wb_ssh_file_name "${name}")" "${pub} ${comment}"
}

# _wb_ssh_create_bitwarden <name> <type> <bits> <comment> <nopub>
# A subshell, so its traps don't touch the user's own.
_wb_ssh_create_bitwarden() {
    ( _wb_ssh_create_bitwarden_run "$@" )
}

# Only ever run in the subshell above: _wbk_tmp is deliberately not local, so
# the traps still see it once this function has returned.
_wb_ssh_create_bitwarden_run() {
    local name="$1" ktype="$2" bits="$3" comment="$4" nopub="$5"
    local pub="" fp="" rc=0
    _wbk_tmp=""
    trap 'command rm -rf -- "${_wbk_tmp}"' EXIT
    trap 'command rm -rf -- "${_wbk_tmp}"; exit 130' INT
    trap 'command rm -rf -- "${_wbk_tmp}"; exit 143' TERM HUP
    _wbk_tmp="$(_wb_ssh_secret_tmpdir)" || {
        log_error "ssh: couldn't create a private temp directory"
        return 1
    }

    # No passphrase: the vault encrypts the key.
    ssh-keygen -q -t "${ktype}" ${bits:+-b} ${bits:+"${bits}"} -N '' -C "${comment}" \
        -f "${_wbk_tmp}/key" </dev/null || {
        log_error "ssh: ssh-keygen failed"
        return 1
    }
    pub="$(awk 'NR == 1 { print $1, $2 }' "${_wbk_tmp}/key.pub")"
    fp="$(ssh-keygen -lf "${_wbk_tmp}/key.pub" | awk '{ print $2 }')"

    # The private key stays in the 0700 directory and on pipes: never in a
    # variable or an argument (security review M5).
    bw --nointeraction get template item </dev/null | python3 -c '
import json, sys
name, host, keyfile, public, fingerprint = sys.argv[1:6]
item = json.load(sys.stdin)
with open(keyfile) as handle:
    private = handle.read()
item.update({
    "organizationId": None, "collectionIds": None, "folderId": None,
    "type": 5, "name": name, "favorite": False, "fields": [], "reprompt": 0,
    "notes": "Created by workbench (ssh-create-key) on %s." % host,
    "login": None, "secureNote": None, "card": None, "identity": None,
    "sshKey": {"privateKey": private, "publicKey": public, "keyFingerprint": fingerprint},
})
print(json.dumps(item))
' "${name}" "$(_wb_ssh_short_host)" "${_wbk_tmp}/key" "${pub}" "${fp}" > "${_wbk_tmp}/item.json" || {
        log_error "ssh: couldn't build the Bitwarden item"
        return 1
    }

    bw encode < "${_wbk_tmp}/item.json" | bw --nointeraction create item >/dev/null
    rc=$?
    command rm -rf -- "${_wbk_tmp}"
    if [[ "${rc}" -ne 0 ]]; then
        log_error "ssh: Bitwarden didn't create the item"
        return 1
    fi
    bw --nointeraction sync >/dev/null 2>&1 </dev/null || log_warn "ssh: bw sync failed — run: bw sync"
    log_info "ssh: created '${name}' in Bitwarden"

    _wb_ssh_show_key "${ktype}${bits:+ ${bits}}" "${fp}" "${pub} ${comment}"
    [[ "${nopub}" == "true" ]] || _wb_ssh_write_pub "$(_wb_ssh_file_name "${name}")" "${pub} ${comment}"
}

# _wb_ssh_create_file <file name> <type> <bits> <comment> <no passphrase>
_wb_ssh_create_file() {
    local file="$1" ktype="$2" bits="$3" comment="$4" nopass="$5"
    local target="${HOME}/.ssh/$1" quiet="-q" answer="" fp="" pub=""
    # A hardware key's "touch your authenticator" message goes with -q.
    case "${ktype}" in *-sk) quiet="" ;; esac
    if [[ ! -d "${HOME}/.ssh" ]]; then
        ( umask 077; command mkdir -p "${HOME}/.ssh" ) || return 1
    fi

    # Without -N, ssh-keygen asks for the passphrase itself: it is never in a
    # shell variable or an argument.
    if [[ "${nopass}" == "true" ]]; then
        log_warn "ssh: no passphrase — anyone who can read ${target} can use the key"
        ssh-keygen ${quiet:+"${quiet}"} -t "${ktype}" ${bits:+-b} ${bits:+"${bits}"} -a 100 \
            -C "${comment}" -N '' -f "${target}" || { log_error "ssh: ssh-keygen failed"; return 1; }
    else
        ssh-keygen ${quiet:+"${quiet}"} -t "${ktype}" ${bits:+-b} ${bits:+"${bits}"} -a 100 \
            -C "${comment}" -f "${target}" || { log_error "ssh: ssh-keygen failed"; return 1; }
    fi

    log_info "ssh: created ${target}"
    pub="$(command cat "${target}.pub")"
    fp="$(ssh-keygen -lf "${target}.pub" | awk '{ print $2 }')"
    _wb_ssh_show_key "${ktype}${bits:+ ${bits}}" "${fp}" "${pub}"

    if [[ -n "${SSH_AUTH_SOCK:-}" ]] && command -v ssh-add >/dev/null 2>&1 && _wb_have_tty; then
        _read_prompt "Add it to your SSH agent now? [Y/n] " answer
        case "${answer}" in
            ''|y|Y|yes|Yes|YES)
                if [[ "$(uname -s)" == "Darwin" ]]; then
                    ssh-add --apple-use-keychain "${target}" || ssh-add "${target}" \
                        || log_warn "ssh: the key wasn't added to your agent"
                else
                    ssh-add "${target}" || log_warn "ssh: the key wasn't added to your agent"
                fi ;;
        esac
    fi
    return 0
}

# _wb_ssh_next_steps <type> <ssh-copy-bw pattern> <file name> <has .pub file>
_wb_ssh_next_steps() {
    local ktype="$1" pattern="$2" file="$3" has_pub="$4"
    if [[ "${ktype}" == "mldsa44-ed25519" ]]; then
        log_info "ssh: the module's defaults don't offer this type. For each host that uses it, add: PubkeyAcceptedAlgorithms +ssh-mldsa44-ed25519"
    fi
    printf '\nNext steps:\n'
    if command -v ssh-copy-bw >/dev/null 2>&1; then
        printf '  ssh-copy-bw <host> "%s"   # put it on a server, once your agent holds it\n' "${pattern}"
    fi
    if command -v git-push-signing-key >/dev/null 2>&1; then
        printf '  git-push-signing-key   # register it for signing commits\n'
    fi
    if [[ "${has_pub}" == "true" && "${ktype}" != "mldsa44-ed25519" ]] && command -v gh >/dev/null 2>&1; then
        printf '  gh ssh-key add ~/.ssh/%s.pub   # add it to GitHub\n' "${file}"
    fi
}

# ── ssh-create-key ────────────────────────────────────────────────────────────
ssh-create-key() {
    local usage="Usage: ssh-create-key [name] [--store 1password|bitwarden|file] [--type <type>]
                      [--bits <n>] [--comment <text>] [--vault <vault>]
                      [--no-passphrase] [--no-pub]

  name              item title and file name (default: <host>-<date>)
  --store           where the private key is kept (WORKBENCH_SSH_KEY_STORE)
  --type            rsa (default) or ed25519; a file key can also be ecdsa,
                    mldsa44-ed25519, ed25519-sk or ecdsa-sk (WORKBENCH_SSH_KEY_TYPE)
  --bits            rsa: 4096 (default) or 3072; ecdsa: 384 (default) or 521
  --comment         key comment (default: <user>@<host> <date>)
  --vault           1Password vault
  --no-passphrase   file store only: leave the private key unencrypted
  --no-pub          vault stores only: don't write ~/.ssh/<name>.pub"

    local name="" store="" store_from="--store" ktype="" type_from="--type" bits="" comment="" vault=""
    local nopass=false nopub=false today="" file="" names="" reason="" suggestion="" answer=""
    local picked="" rc=0 has_pub=false pattern=""

    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help) printf '%s\n' "${usage}"; return 0 ;;
            --store|--type|--bits|--comment|--vault)
                if [[ $# -lt 2 || -z "$2" ]]; then
                    log_error "ssh: $1 needs a value"; return 2
                fi
                case "$1" in
                    --store)   store="$2" ;;
                    --type)    ktype="$2" ;;
                    --bits)    bits="$2" ;;
                    --comment) comment="$2" ;;
                    --vault)   vault="$2" ;;
                esac
                shift 2 ;;
            --no-passphrase) nopass=true; shift ;;
            --no-pub)        nopub=true; shift ;;
            -*)
                log_error "ssh: unknown option '$1'"; printf '%s\n' "${usage}"; return 2 ;;
            *)
                if [[ -n "${name}" ]]; then
                    log_error "ssh: one name only"; printf '%s\n' "${usage}"; return 2
                fi
                name="$1"; shift ;;
        esac
    done

    if [[ -z "${store}" && -n "${WORKBENCH_SSH_KEY_STORE:-}" ]]; then
        store="${WORKBENCH_SSH_KEY_STORE}"; store_from="WORKBENCH_SSH_KEY_STORE"
    fi
    if [[ -z "${ktype}" && -n "${WORKBENCH_SSH_KEY_TYPE:-}" ]]; then
        ktype="${WORKBENCH_SSH_KEY_TYPE}"; type_from="WORKBENCH_SSH_KEY_TYPE"
    fi
    case "${store}" in
        ''|1password|bitwarden|file) ;;
        *) log_error "ssh: ${store_from} must be 1password, bitwarden or file (got '${store}')"; return 2 ;;
    esac
    case "${ktype}" in
        ''|rsa|ed25519|ecdsa|mldsa44-ed25519|ed25519-sk|ecdsa-sk) ;;
        *) log_error "ssh: ${type_from}: unknown key type '${ktype}'"; return 2 ;;
    esac
    if [[ -n "${vault}" ]]; then
        [[ -z "${store}" ]] && store="1password"
        if [[ "${store}" != "1password" ]]; then
            log_error "ssh: --vault is for the 1password store only"; return 2
        fi
    fi
    # --bits alone means the default type, at that size.
    [[ -z "${ktype}" && -n "${bits}" ]] && ktype="rsa"
    if [[ -n "${ktype}" ]]; then
        _wb_ssh_check_bits "${ktype}" "${bits}" || return 2
    fi
    if [[ -n "${name}" ]]; then
        _wb_ssh_valid_name "${name}" || return 2
    fi

    if [[ -z "${store}" ]]; then
        store="$(_wb_ssh_choose_store "${ktype}")" || return 1
    fi
    case "${store}" in
        1password)
            command -v op >/dev/null 2>&1 || { log_error "ssh: op isn't installed"; return 1; } ;;
        bitwarden)
            command -v bw >/dev/null 2>&1 || { log_error "ssh: bw isn't installed"; return 1; }
            command -v python3 >/dev/null 2>&1 || { log_error "ssh: python3 isn't installed"; return 1; }
            command -v ssh-keygen >/dev/null 2>&1 || { log_error "ssh: ssh-keygen isn't installed"; return 1; } ;;
        file)
            command -v ssh-keygen >/dev/null 2>&1 || { log_error "ssh: ssh-keygen isn't installed"; return 1; } ;;
    esac

    if [[ -z "${ktype}" ]]; then
        rc=3
        if command -v workbench_pick >/dev/null 2>&1; then
            picked="$(_wb_ssh_type_rows "${store}" \
                | workbench_pick --prompt "Key type" --default 1 --value-column 4 --hide-value)"
            rc=$?
        fi
        case "${rc}" in
            0) ktype="${picked%%:*}"; bits="${picked#*:}" ;;
            1) log_info "ssh: no key created"; return 1 ;;
            *) ktype="rsa" ;;
        esac
    fi
    if ! _wb_ssh_store_has_type "${store}" "${ktype}"; then
        log_error "ssh: the $(_wb_ssh_store_label "${store}") store can't make ${ktype} keys — it makes rsa and ed25519"
        return 2
    fi
    if [[ "${ktype}" == "mldsa44-ed25519" ]] && ! _wb_ssh_has_mldsa; then
        log_error "ssh: this OpenSSH can't make mldsa44-ed25519 keys (needs 10.6 or later)"
        return 2
    fi
    if [[ -z "${bits}" ]]; then
        case "${ktype}" in
            rsa)   bits=4096 ;;
            ecdsa) bits=384 ;;
        esac
    fi

    if [[ "${store}" == "file" ]]; then
        [[ "${nopub}" == "true" ]] && log_warn "ssh: --no-pub doesn't apply to a file key"
        if [[ "${nopass}" != "true" ]] && ! _wb_have_tty; then
            log_error "ssh: no terminal to ask for a passphrase on — run this in a terminal, or pass --no-passphrase"
            return 1
        fi
    elif [[ "${nopass}" == "true" ]]; then
        log_warn "ssh: --no-passphrase doesn't apply to a vault key"
    fi

    if [[ "${store}" == "bitwarden" ]]; then
        _wb_ssh_bw_ready || return 1
        names="$(_wb_ssh_bw_key_names)" || { log_error "ssh: couldn't read the Bitwarden vault"; return 1; }
    fi

    today="$(date +%Y-%m-%d)"
    [[ -n "${name}" ]] || name="$(_wb_ssh_short_host)-${today}"
    _wb_ssh_valid_name "${name}" || return 2
    [[ -n "${comment}" ]] || comment="${USER:-$(id -un)}@$(_wb_ssh_short_host) ${today}"

    # Check everything that would be written, before writing any of it.
    while true; do
        reason="$(_wb_ssh_name_clash "${store}" "${name}" "${vault}" "${nopub}" "${names}")"
        rc=$?
        [[ "${rc}" -eq 1 ]] && break
        [[ "${rc}" -eq 0 ]] || return 1
        suggestion="$(_wb_ssh_free_name "${store}" "${name}" "${vault}" "${nopub}" "${names}")" || return 1
        if ! _wb_have_tty; then
            log_error "ssh: '${name}' is taken (${reason}) — pass another name, such as '${suggestion}'"
            return 1
        fi
        answer=""
        _read_prompt "'${name}' is taken (${reason}). Name to use, or q to quit [${suggestion}]: " answer
        case "${answer}" in
            q|Q) log_info "ssh: no key created"; return 1 ;;
            '')  name="${suggestion}" ;;
            *)   _wb_ssh_valid_name "${answer}" && name="${answer}" ;;
        esac
    done

    file="$(_wb_ssh_file_name "${name}")"
    case "${store}" in
        1password)
            _wb_ssh_create_1password "${name}" "${ktype}" "${bits}" "${vault}" "${comment}" "${nopub}" || return 1 ;;
        bitwarden)
            _wb_ssh_create_bitwarden "${name}" "${ktype}" "${bits}" "${comment}" "${nopub}" || return 1 ;;
        file)
            _wb_ssh_create_file "${file}" "${ktype}" "${bits}" "${comment}" "${nopass}" || return 1 ;;
    esac

    # A password manager's agent names a key after its item; a file key keeps
    # its comment.
    pattern="${name}"
    [[ "${store}" == "file" ]] && pattern="${comment}"
    [[ "${store}" == "file" || "${nopub}" != "true" ]] && has_pub=true
    _wb_ssh_next_steps "${ktype}" "${pattern}" "${file}" "${has_pub}"
}
