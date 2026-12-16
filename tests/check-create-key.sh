#!/usr/bin/env bash
# tests/check-create-key.sh — workbench-ssh
# ssh-create-key (shell/keys.sh), in bash and zsh. The file store uses the
# real ssh-keygen in a scratch HOME; 1Password and Bitwarden are stubs that
# record what they are given. Plain bash, numbered OK:/FAIL: checks.
#
# SC2015: '[[ cond ]] && ok || fail' is this suite's assertion idiom.
# SC2016: the commands for the child shell are single-quoted on purpose.
# shellcheck disable=SC2015,SC2016
set -uo pipefail

# shellcheck source=tests/lib-sandbox.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib-sandbox.sh"

if ! command -v ssh-keygen >/dev/null 2>&1; then
    echo "SKIP: ssh-keygen not installed"
    exit 0
fi

SHORT="$(uname -n)"; SHORT="${SHORT%%.*}"
TODAY="$(date +%Y-%m-%d)"
export USER="${USER:-tester}"

# ── Stubs ─────────────────────────────────────────────────────────────────────
mkdir -p "${WORK}/op" "${WORK}/bw" "${WORK}/gh" "${WORK}/spy"

# op: records each call, one argument per line, and really generates a key so
# the public half and fingerprint are genuine.
cat > "${WORK}/op/op" <<'FAKE'
#!/bin/sh
S="${WORK}/state"
{ printf '%s\n' "$@"; echo ---; } >> "${S}/op.argv"
case "$1 $2" in
    "whoami "*) exit "${FAKE_OP_WHOAMI:-0}" ;;
    "account list") [ -z "${FAKE_OP_ACCOUNTS:-}" ] || printf '%s\n' "URL EMAIL USER ID" "${FAKE_OP_ACCOUNTS}" ;;
    "item create")
        gen=""
        while [ $# -gt 0 ]; do [ "$1" = "--ssh-generate-key" ] && gen="$2"; shift; done
        rm -f "${S}/opkey" "${S}/opkey.pub"
        case "${gen}" in
            RSA,*) ssh-keygen -q -t rsa -b "${gen#RSA,}" -N '' -C '' -f "${S}/opkey" ;;
            *)     ssh-keygen -q -t "${gen}" -N '' -C '' -f "${S}/opkey" ;;
        esac
        printf '{\n  "id": "newid123",\n  "title": "x",\n  "vault": {\n    "id": "vaultid"\n  },\n  "fields": [{"id": "private_key", "value": "FAKE PRIVATE"}]\n}\n' ;;
    "item get")
        case "$3 ${5:-}" in
            "newid123 label=public key") printf '"%s"\r\n' "$(cut -d' ' -f1,2 "${S}/opkey.pub")" ;;
            "newid123 label=fingerprint") ssh-keygen -lf "${S}/opkey.pub" | awk '{ printf "%s\r\n", $2 }' ;;
            *)
                if [ -n "${FAKE_OP_ERROR:-}" ]; then echo "[ERROR] ${FAKE_OP_ERROR}" >&2; exit 1; fi
                if grep -qxF -- "$3" "${S}/op.titles" 2>/dev/null; then echo "ID: abc"; exit 0; fi
                printf '[ERROR] "%s" isn'\''t an item. Specify the item with its UUID, name, or domain.\n' "$3" >&2
                exit 1 ;;
        esac ;;
    *) exit 1 ;;
esac
FAKE

# bw: status from a file; "create item" keeps what arrives on stdin.
cat > "${WORK}/bw/bw" <<'FAKE'
#!/bin/sh
S="${WORK}/state"
printf '%s\n' "$*" >> "${S}/bw.argv"
[ "$1" = "--nointeraction" ] && shift
case "$1 ${2:-}" in
    "status ") printf '{"serverUrl":null,"userEmail":"a@example.com","status":"%s"}\n' "$(cat "${S}/bw.state")" ;;
    "list items") cat "${S}/bw.items" ;;
    "get template") printf '{"organizationId":null,"type":1,"name":"Item name","notes":"n","login":null,"reprompt":0}\n' ;;
    "encode ") cat ;;
    "create item")
        cat > "${S}/bw.created"
        ls "${XDG_RUNTIME_DIR}" > "${S}/bw.tmpdirs"
        ls -ld "${XDG_RUNTIME_DIR}"/wb-ssh.* > "${S}/bw.tmpmode"
        if [ "${FAKE_BW_INT:-0}" = "1" ]; then kill -INT "$PPID"; sleep 1; fi
        [ "${FAKE_BW_FAIL:-0}" = "1" ] && exit 1
        echo '{"id":"made"}' ;;
    "sync ") : ;;
    *) exit 1 ;;
esac
FAKE

cat > "${WORK}/gh/gh" <<'FAKE'
#!/bin/sh
exit 0
FAKE

# ssh-keygen spy: records its arguments. Where the module leaves -N off (so a
# person would be asked), answers with an empty passphrase instead.
REAL_KEYGEN="$(type -P ssh-keygen)"
cat > "${WORK}/spy/ssh-keygen" <<FAKE
#!/bin/sh
printf '%s\n' "\$*" >> "\${WORK}/state/keygen.argv"
for a in "\$@"; do
    case "\$a" in -N|-l*) exec "${REAL_KEYGEN}" "\$@" ;; esac
done
exec "${REAL_KEYGEN}" "\$@" -N ''
FAKE
chmod +x "${WORK}/op/op" "${WORK}/bw/bw" "${WORK}/gh/gh" "${WORK}/spy/ssh-keygen"

# What the item handed to `bw create item` has to look like. A file, not a
# heredoc inside $( ), which bash 3.2 parses badly.
cat > "${WORK}/check-item.py" <<'PY'
import json, sys
item = json.load(open(sys.argv[1]))
key = item["sshKey"]
assert item["type"] == 5 and item["name"] == "My Key" and item["organizationId"] is None
assert sys.argv[2] in item["notes"]
assert key["privateKey"].startswith("-----BEGIN OPENSSH PRIVATE KEY-----")
assert key["publicKey"].startswith("ssh-rsa ") and key["keyFingerprint"].startswith("SHA256:")
print("good")
PY

reset_state() {
    rm -rf "${HOME}/.ssh" "${WORK}/state" "${WORK}/prompts" "${WORK}/answers" "${WORK}/pick.args" "${WORK}/pick.rows"
    mkdir -p "${WORK}/state"
    echo unlocked > "${WORK}/state/bw.state"
    echo '[]' > "${WORK}/state/bw.items"
}
bits_of() { ssh-keygen -lf "$1" 2>/dev/null | awk '{ print $1 }'; }
type_of() { awk '{ print $1 }' "$1" 2>/dev/null; }
leftovers() { find "${XDG_RUNTIME_DIR}" -mindepth 1 -name 'wb-ssh.*' | wc -l | tr -d ' '; }

MLDSA=0
case $'\n'"$(ssh -Q key 2>/dev/null)"$'\n' in *$'\n'ssh-mldsa44-ed25519$'\n'*) MLDSA=1 ;; esac

for SH in ${SHELLS}; do
    # ── File store ────────────────────────────────────────────────────────────
    reset_state
    out="$(in_shell "${SH}" 'ssh-create-key --store file --no-passphrase' 2>&1)"; rc=$?
    key="${HOME}/.ssh/${SHORT}-${TODAY}"
    [[ "${rc}" -eq 0 && "$(bits_of "${key}.pub")" == "4096" && "$(type_of "${key}.pub")" == "ssh-rsa" ]] \
        && ok "${SH} file: no --type and no setting gives RSA-4096, named <host>-<date>" \
        || fail "${SH} file default: rc ${rc}, ${out}"
    [[ "$(cut -d' ' -f3- "${key}.pub" 2>/dev/null)" == "${USER}@${SHORT} ${TODAY}" ]] \
        && ok "${SH} file: default comment is <user>@<host> <date>" \
        || fail "${SH} comment: $(cat "${key}.pub" 2>/dev/null)"
    [[ "${out}" == *"Fingerprint: SHA256:"* && "${out}" == *"Public key:  ssh-rsa "* && "${out}" == *"ssh-copy-bw <host> \"${USER}@${SHORT} ${TODAY}\""* \
        && "${out}" == *"no passphrase"* && "${out}" != *"gh ssh-key add"* && "${out}" != *"git-push-signing-key"* ]] \
        && ok "${SH} file: shows the key, warns about no passphrase, and offers only commands that exist" \
        || fail "${SH} output: ${out}"

    for spec in "rsa 3072 ssh-rsa" "ecdsa 384 ecdsa-sha2-nistp384" "ecdsa 521 ecdsa-sha2-nistp521" "ed25519 - ssh-ed25519" "mldsa44-ed25519 - ssh-mldsa44-ed25519"; do
        read -r ktype bits pubtype <<< "${spec}"
        [[ "${ktype}" == "mldsa44-ed25519" && "${MLDSA}" -eq 0 ]] && { echo "SKIP: this OpenSSH has no mldsa44-ed25519"; continue; }
        opts="--type ${ktype}"
        [[ "${bits}" != "-" ]] && opts="${opts} --bits ${bits}"
        out="$(in_shell "${SH}" "ssh-create-key k-${ktype}-${bits} --store file --no-passphrase ${opts}" 2>&1)"; rc=$?
        pub="${HOME}/.ssh/k-${ktype}-${bits}.pub"
        [[ "${rc}" -eq 0 && "$(type_of "${pub}")" == "${pubtype}" && ( "${bits}" == "-" || "$(bits_of "${pub}")" == "${bits}" ) ]] \
            && ok "${SH} file: --type ${ktype} ${bits}" \
            || fail "${SH} ${ktype} ${bits}: rc ${rc}, ${out}"
    done

    reset_state
    out="$(WORKBENCH_SSH_KEY_TYPE=ecdsa WORKBENCH_SSH_KEY_STORE=file in_shell "${SH}" 'ssh-create-key envkey --bits 384 --no-passphrase' 2>&1)"; rc=$?
    [[ "${rc}" -eq 0 && "$(type_of "${HOME}/.ssh/envkey.pub")" == "ecdsa-sha2-nistp384" ]] \
        && ok "${SH}: WORKBENCH_SSH_KEY_TYPE, WORKBENCH_SSH_KEY_STORE and --bits are used" \
        || fail "${SH} env: rc ${rc}, ${out}"

    out="$(in_shell "${SH}" 'ssh-create-key ".my laptop/key!" --store file --no-passphrase --type ed25519 --comment "a comment"' 2>&1)"; rc=$?
    [[ "${rc}" -eq 0 && -f "${HOME}/.ssh/my-laptopkey" && "$(cut -d' ' -f3- "${HOME}/.ssh/my-laptopkey.pub")" == "a comment" ]] \
        && ok "${SH}: the file name is a cleaned copy of the name; --comment is used" \
        || fail "${SH} cleaned name: rc ${rc}, ${out}, $(ls "${HOME}/.ssh")"

    # Passphrase: ssh-keygen asks for it itself, so the module passes no -N.
    reset_state
    out="$(FAKE_TTY=1 TEST_PATH="${WORK}/spy:${WORK}/bin" in_shell "${SH}" 'ssh-create-key asked --store file --type ed25519' 2>&1)"; rc=$?
    gen="$(grep -- '-f .*/asked' "${WORK}/state/keygen.argv")"
    [[ "${rc}" -eq 0 && -n "${gen}" && " ${gen} " != *" -N "* && " ${gen} " == *" -a 100 "* ]] \
        && ok "${SH}: without --no-passphrase, ssh-keygen gets no -N and asks itself" \
        || fail "${SH} passphrase argv: rc ${rc}, ${gen}, ${out}"

    reset_state
    out="$(in_shell "${SH}" 'ssh-create-key nobody --store file --type ed25519' 2>&1)"; rc=$?
    [[ "${rc}" -ne 0 && ! -e "${HOME}/.ssh/nobody" && "${out}" == *"--no-passphrase"* ]] \
        && ok "${SH}: no terminal and no --no-passphrase: refused, nothing written" \
        || fail "${SH} no tty: rc ${rc}, ${out}"

    reset_state
    out="$(in_shell "${SH}" 'ssh-create-key publess --store file --type ed25519 --no-passphrase' 2>&1)"
    out="$(TEST_PATH="${WORK}/gh:${WORK}/bin" in_shell "${SH}" 'git-push-signing-key() { :; }; ssh-create-key two --store file --type ed25519 --no-passphrase' 2>&1)"
    [[ "${out}" == *"gh ssh-key add ~/.ssh/two.pub"* && "${out}" == *"git-push-signing-key"* ]] \
        && ok "${SH}: gh and git-push-signing-key are suggested when they exist" \
        || fail "${SH} next steps: ${out}"

    # Offer to add to our own agent.
    reset_state
    sock="${WORK}/add-${SH}.sock"
    start_agent "${sock}"
    out="$(FAKE_TTY=1 SSH_AUTH_SOCK="${sock}" TEST_PATH="${WORK}/spy:${WORK}/bin" in_shell "${SH}" 'ssh-create-key added --store file --type ed25519 --comment added-key' 2>&1)"; rc=$?
    listed="$(SSH_AUTH_SOCK="${sock}" ssh-add -l 2>/dev/null)"
    [[ "${rc}" -eq 0 && "${listed}" == *"added-key"* && "$(cat "${WORK}/prompts")" == *"Add it to your SSH agent"* ]] \
        && ok "${SH}: offers ssh-add, and adds the key on Enter" \
        || fail "${SH} ssh-add: rc ${rc}, ${listed}, ${out}"

    # ── Collisions ────────────────────────────────────────────────────────────
    reset_state
    mkdir -p "${HOME}/.ssh"; echo original > "${HOME}/.ssh/taken"
    out="$(in_shell "${SH}" 'ssh-create-key taken --store file --type ed25519 --no-passphrase' 2>&1)"; rc=$?
    [[ "${rc}" -ne 0 && "${out}" == *"'taken-2'"* && "$(cat "${HOME}/.ssh/taken")" == "original" && ! -e "${HOME}/.ssh/taken-2" ]] \
        && ok "${SH}: existing file, no terminal: fails and names taken-2" \
        || fail "${SH} collision no tty: rc ${rc}, ${out}"
    out="$(FAKE_TTY=1 in_shell "${SH}" 'ssh-create-key taken --store file --type ed25519 --no-passphrase' 2>&1)"; rc=$?
    [[ "${rc}" -eq 0 && -f "${HOME}/.ssh/taken-2" && "$(cat "${HOME}/.ssh/taken")" == "original" \
        && "$(cat "${WORK}/prompts")" == *"[taken-2]"* ]] \
        && ok "${SH}: existing file, Enter takes the offered taken-2" \
        || fail "${SH} collision tty: rc ${rc}, ${out}"
    rm -f "${HOME}/.ssh/taken-2" "${HOME}/.ssh/taken-2.pub"
    echo "stray" > "${HOME}/.ssh/onlypub.pub"
    out="$(in_shell "${SH}" 'ssh-create-key onlypub --store file --type ed25519 --no-passphrase' 2>&1)"; rc=$?
    [[ "${rc}" -ne 0 && "${out}" == *"'onlypub-2'"* && "$(cat "${HOME}/.ssh/onlypub.pub")" == "stray" && ! -e "${HOME}/.ssh/onlypub" ]] \
        && ok "${SH}: an existing .pub alone is a clash" \
        || fail "${SH} pub collision: rc ${rc}, ${out}"
    printf 'onlypub\nother-name\n' > "${WORK}/answers"
    out="$(FAKE_TTY=1 in_shell "${SH}" 'ssh-create-key onlypub --store file --type ed25519 --no-passphrase' 2>&1)"; rc=$?
    [[ "${rc}" -eq 0 && -f "${HOME}/.ssh/other-name" ]] \
        && ok "${SH}: a typed name that is also taken is asked again; a free one is used" \
        || fail "${SH} typed name: rc ${rc}, ${out}"
    out="$(in_shell "${SH}" 'ssh-create-key config --store file --type ed25519 --no-passphrase' 2>&1)"; rc=$?
    [[ "${rc}" -ne 0 && ! -e "${HOME}/.ssh/config" ]] \
        && ok "${SH}: ssh's own file names are not used for keys" \
        || fail "${SH} reserved: rc ${rc}, ${out}"

    # ── Bad input ─────────────────────────────────────────────────────────────
    reset_state
    bad=""
    for args in "--store 1password --type ecdsa" "--store bitwarden --type mldsa44-ed25519" \
        "--store file --type rsa --bits 2048" "--store file --bits 2048" "--store file --type ecdsa --bits 256" \
        "--store file --type ed25519 --bits 256" "--store file --type dsa" "--store nowhere" \
        "--store file --vault Work" "--frobnicate" "--store" "one two"; do
        out="$(TEST_PATH="${WORK}/op:${WORK}/bw:${WORK}/bin" in_shell "${SH}" "ssh-create-key ${args}" 2>&1)"; rc=$?
        [[ "${rc}" -eq 2 ]] || bad="${bad} [${args}: rc ${rc}: ${out}]"
    done
    [[ -z "${bad}" && ! -e "${HOME}/.ssh" && ! -e "${WORK}/state/bw.created" ]] \
        && ok "${SH}: unsupported types, RSA 2048, ECDSA 256 and bad options are refused (status 2)" \
        || fail "${SH} bad input: ${bad}"

    # ── Choosing the store ────────────────────────────────────────────────────
    reset_state
    out="$(in_shell "${SH}" 'ssh-create-key only --type ed25519 --no-passphrase' 2>&1)"; rc=$?
    [[ "${rc}" -eq 0 && -f "${HOME}/.ssh/only" && "${out}" == *"using the file store"* && "${out}" == *"op isn't installed"* && "${out}" == *"bw isn't installed"* ]] \
        && ok "${SH}: only the file store is usable: used, and says why" \
        || fail "${SH} file only: rc ${rc}, ${out}"

    reset_state
    out="$(FAKE_OP_WHOAMI=1 TEST_PATH="${WORK}/op:${WORK}/bin" in_shell "${SH}" 'ssh-create-key signedout --type ed25519 --no-passphrase' 2>&1)"; rc=$?
    [[ "${rc}" -eq 0 && -f "${HOME}/.ssh/signedout" && "${out}" == *"no account signed in or set up"* ]] \
        && ok "${SH}: op with no account is skipped, with the reason" \
        || fail "${SH} signed out: rc ${rc}, ${out}"

    reset_state
    out="$(FAKE_OP_WHOAMI=1 FAKE_OP_ACCOUNTS="example.1password.com" TEST_PATH="${WORK}/op:${WORK}/bin" in_shell "${SH}" 'ssh-create-key appauth --type ed25519 --no-passphrase' 2>&1)"; rc=$?
    [[ "${rc}" -ne 0 && "${out}" == *"--store"* && "${out}" == *"1password"* && ! -e "${HOME}/.ssh/appauth" ]] \
        && ok "${SH}: an account set up but not yet authorised still offers 1Password" \
        || fail "${SH} app sign-in: rc ${rc}, ${out}"

    reset_state
    out="$(TEST_PATH="${WORK}/op:${WORK}/bw:${WORK}/bin" in_shell "${SH}" 'ssh-create-key two --type ed25519 --no-passphrase' 2>&1)"; rc=$?
    [[ "${rc}" -ne 0 && "${out}" == *"--store"* && ! -e "${HOME}/.ssh/two" ]] \
        && ok "${SH}: several stores and no picker: asks for --store" \
        || fail "${SH} several, no picker: rc ${rc}, ${out}"
    out="$(WITH_PICK=1 FAKE_PICK=3 TEST_PATH="${WORK}/op:${WORK}/bw:${WORK}/bin" in_shell "${SH}" 'ssh-create-key two --type ed25519 --no-passphrase' 2>&1)"; rc=$?
    stores="$(awk -F '\t' 'NR > 1 { printf "%s ", $1 }' "${WORK}/pick.rows")"
    [[ "${rc}" -eq 0 && -f "${HOME}/.ssh/two" && "${stores}" == "1password bitwarden file " ]] \
        && ok "${SH}: several stores: the picker lists them and its answer is used" \
        || fail "${SH} picker: rc ${rc}, stores '${stores}', ${out}"
    out="$(WITH_PICK=1 FAKE_PICK=q TEST_PATH="${WORK}/op:${WORK}/bw:${WORK}/bin" in_shell "${SH}" 'ssh-create-key three' 2>&1)"; rc=$?
    [[ "${rc}" -eq 1 && ! -e "${HOME}/.ssh/three" && ! -e "${WORK}/state/bw.created" ]] \
        && ok "${SH}: q at the store picker creates nothing" \
        || fail "${SH} picker q: rc ${rc}, ${out}"
    rm -f "${WORK}/pick.rows"
    out="$(TEST_PATH="${WORK}/op:${WORK}/bw:${WORK}/bin" in_shell "${SH}" 'ssh-create-key four --type ecdsa --no-passphrase' 2>&1)"; rc=$?
    [[ "${rc}" -eq 0 && "$(type_of "${HOME}/.ssh/four.pub")" == "ecdsa-sha2-nistp384" ]] \
        && ok "${SH}: --type ecdsa leaves only the file store, at 384 bits" \
        || fail "${SH} type filter: rc ${rc}, ${out}"

    # ── The type picker ───────────────────────────────────────────────────────
    reset_state
    out="$(WITH_PICK=1 FAKE_PICK=default in_shell "${SH}" 'ssh-create-key pdef --store file --no-passphrase' 2>&1)"; rc=$?
    types="$(awk -F '\t' 'NR > 1 { printf "%s:%s ", $1, $2 }' "${WORK}/pick.rows")"
    want="rsa:4096 rsa:3072 ecdsa:384 ecdsa:521 "
    [[ "${MLDSA}" -eq 1 ]] && want="${want}mldsa44-ed25519:- "
    want="${want}ed25519:- ed25519-sk:- ecdsa-sk:- "
    [[ "${rc}" -eq 0 && "$(bits_of "${HOME}/.ssh/pdef.pub")" == "4096" && "${types}" == "${want}" ]] \
        && ok "${SH}: the file store's types; Enter takes RSA-4096" \
        || fail "${SH} type picker: rc ${rc}, '${types}', ${out}"
    out="$(WITH_PICK=1 FAKE_PICK=3 in_shell "${SH}" 'ssh-create-key pec --store file --no-passphrase' 2>&1)"; rc=$?
    [[ "${rc}" -eq 0 && "$(type_of "${HOME}/.ssh/pec.pub")" == "ecdsa-sha2-nistp384" ]] \
        && ok "${SH}: the type picker's answer is used" \
        || fail "${SH} type picked: rc ${rc}, ${out}"

    # ── 1Password ─────────────────────────────────────────────────────────────
    OPPATH="${WORK}/op:${WORK}/bin"
    reset_state
    out="$(TEST_PATH="${OPPATH}" in_shell "${SH}" 'ssh-create-key "Work laptop" --store 1password' 2>&1)"; rc=$?
    create="$(awk '/^---$/ { if (buf ~ /^item\ncreate\n/) print buf; buf = ""; next } { buf = buf $0 "\n" }' "${WORK}/state/op.argv" | tr '\n' '|')"
    [[ "${rc}" -eq 0 && "${create}" == "item|create|--category|ssh|--title|Work laptop|--ssh-generate-key|RSA,4096|--tags|workbench|--format|json||" ]] \
        && ok "${SH} 1password: RSA-4096 by default, with the expected op item create" \
        || fail "${SH} op create: rc ${rc}, '${create}', ${out}"
    pubfile="${HOME}/.ssh/Work-laptop.pub"
    [[ "$(cat "${pubfile}" 2>/dev/null)" == "$(cut -d' ' -f1,2 "${WORK}/state/opkey.pub") ${USER}@${SHORT} ${TODAY}" \
        && ! -e "${HOME}/.ssh/Work-laptop" && "${out}" == *"Fingerprint: SHA256:"* && "${out}" != *$'\r'* && "${out}" != *'"ssh-rsa'* \
        && "${out}" == *'ssh-copy-bw <host> "Work laptop"'* && "${out}" != *"agent.toml"* && "${out}" != *"FAKE PRIVATE"* ]] \
        && ok "${SH} 1password: writes the .pub only, strips quotes and CR, suggests the item title" \
        || fail "${SH} op result: ${out} / $(cat "${pubfile}" 2>/dev/null)"

    reset_state
    out="$(TEST_PATH="${OPPATH}" in_shell "${SH}" 'ssh-create-key ed --type ed25519 --vault "Acme Corp" --no-pub' 2>&1)"; rc=$?
    argv="$(cat "${WORK}/state/op.argv")"
    [[ "${rc}" -eq 0 && "${argv}" == *$'\n--vault=Acme Corp\n'* && "${argv}" == *$'--ssh-generate-key\ned25519\n'* \
        && "${out}" == *"Acme Corp"*"agent.toml"* ]] \
        && [[ ! -e "${HOME}/.ssh/ed.pub" ]] \
        && ok "${SH} 1password: --vault (which selects 1Password) and ed25519; warns about agent.toml; --no-pub writes nothing" \
        || fail "${SH} op vault: rc ${rc}, ${out}"
    out="$(TEST_PATH="${OPPATH}" in_shell "${SH}" 'ssh-create-key priv --type ed25519 --vault Private' 2>&1)"
    [[ "${out}" != *"agent.toml"* ]] \
        && ok "${SH} 1password: no agent.toml warning for the Private vault" \
        || fail "${SH} op private vault: ${out}"

    reset_state
    echo "dup" > "${WORK}/state/op.titles"
    out="$(TEST_PATH="${OPPATH}" in_shell "${SH}" 'ssh-create-key dup --store 1password --type ed25519' 2>&1)"; rc=$?
    [[ "${rc}" -ne 0 && "${out}" == *"'dup-2'"* && "$(cat "${WORK}/state/op.argv")" != *$'item\ncreate'* ]] \
        && ok "${SH} 1password: an item with that title: no terminal, fails and names dup-2" \
        || fail "${SH} op title: rc ${rc}, ${out}"
    out="$(FAKE_TTY=1 TEST_PATH="${OPPATH}" in_shell "${SH}" 'ssh-create-key dup --store 1password --type ed25519' 2>&1)"; rc=$?
    [[ "${rc}" -eq 0 && "$(cat "${WORK}/state/op.argv")" == *$'--title\ndup-2\n'* && -f "${HOME}/.ssh/dup-2.pub" ]] \
        && ok "${SH} 1password: Enter creates dup-2" \
        || fail "${SH} op title tty: rc ${rc}, ${out}"
    reset_state
    out="$(FAKE_OP_ERROR="you are not signed in" TEST_PATH="${OPPATH}" in_shell "${SH}" 'ssh-create-key x --store 1password' 2>&1)"; rc=$?
    [[ "${rc}" -ne 0 && "${out}" == *"not signed in"* && "$(cat "${WORK}/state/op.argv")" != *$'item\ncreate'* ]] \
        && ok "${SH} 1password: if the title can't be checked, nothing is created" \
        || fail "${SH} op check error: rc ${rc}, ${out}"

    # ── Bitwarden ─────────────────────────────────────────────────────────────
    BWPATH="${WORK}/bw:${WORK}/bin"
    reset_state
    out="$(TEST_PATH="${BWPATH}" in_shell "${SH}" 'ssh-create-key "My Key" --store bitwarden' 2>&1)"; rc=$?
    checked="$(python3 "${WORK}/check-item.py" "${WORK}/state/bw.created" "${SHORT}" 2>&1)"
    [[ "${rc}" -eq 0 && "${checked}" == "good" ]] \
        && ok "${SH} bitwarden: a type 5 item with the key pair arrives on bw create's stdin" \
        || fail "${SH} bw item: rc ${rc}, ${checked}, ${out}"
    [[ "$(bits_of "${HOME}/.ssh/My-Key.pub")" == "4096" && ! -e "${HOME}/.ssh/My-Key" ]] \
        && ok "${SH} bitwarden: RSA-4096 by default; only the .pub is written" \
        || fail "${SH} bw pub: $(ls "${HOME}/.ssh" 2>/dev/null)"
    argv="$(cat "${WORK}/state/bw.argv")"
    [[ "${argv}" != *"PRIVATE KEY"* && "${argv}" != *"sshKey"* && "${argv}" == *"create item"* && "${argv}" == *"sync"* && "${out}" != *"PRIVATE KEY"* ]] \
        && ok "${SH} bitwarden: no key material in bw's arguments or the output; synced afterwards" \
        || fail "${SH} bw argv: ${argv}"
    [[ "$(wc -l < "${WORK}/state/bw.tmpdirs" | tr -d ' ')" == "1" && "$(cat "${WORK}/state/bw.tmpmode")" == drwx------* && "$(leftovers)" == "0" ]] \
        && ok "${SH} bitwarden: a 0700 temp directory under XDG_RUNTIME_DIR, removed afterwards" \
        || fail "${SH} bw tmp: $(cat "${WORK}/state/bw.tmpmode" 2>/dev/null), left $(leftovers)"

    reset_state
    out="$(FAKE_BW_FAIL=1 TEST_PATH="${BWPATH}" in_shell "${SH}" 'ssh-create-key f --store bitwarden --type ed25519' 2>&1)"; rc=$?
    [[ "${rc}" -ne 0 && "$(leftovers)" == "0" && ! -e "${HOME}/.ssh/f.pub" ]] \
        && ok "${SH} bitwarden: bw create fails: non-zero, temp directory gone, no .pub" \
        || fail "${SH} bw fail: rc ${rc}, left $(leftovers), ${out}"
    # A shell started with SIGINT ignored (a background job) can't trap it.
    if [[ "$(trap -p INT)" == *"''"* ]]; then
        echo "SKIP: SIGINT is ignored here — interrupt check skipped"
    else
        reset_state
        out="$(FAKE_BW_INT=1 TEST_PATH="${BWPATH}" in_shell "${SH}" 'ssh-create-key i --store bitwarden --type ed25519' 2>&1)"; rc=$?
        [[ -s "${WORK}/state/bw.created" && "$(leftovers)" == "0" && "${rc}" -ne 0 && ! -e "${HOME}/.ssh/i.pub" ]] \
            && ok "${SH} bitwarden: interrupted during bw create: temp directory gone" \
            || fail "${SH} bw INT: rc ${rc}, left $(leftovers), ${out}"
    fi

    reset_state
    printf '[{"type":5,"name":"laptop","sshKey":{}},{"type":1,"name":"laptop-2","login":{"password":"hunter2"}}]\n' > "${WORK}/state/bw.items"
    out="$(TEST_PATH="${BWPATH}" in_shell "${SH}" 'ssh-create-key laptop --store bitwarden --type ed25519' 2>&1)"; rc=$?
    [[ "${rc}" -ne 0 && "${out}" == *"'laptop-2'"* && ! -e "${WORK}/state/bw.created" && "${out}" != *"hunter2"* ]] \
        && ok "${SH} bitwarden: an SSH key of that name is a clash; a login of another isn't" \
        || fail "${SH} bw title: rc ${rc}, ${out}"
    out="$(FAKE_TTY=1 TEST_PATH="${BWPATH}" in_shell "${SH}" 'ssh-create-key laptop --store bitwarden --type ed25519' 2>&1)"; rc=$?
    [[ "${rc}" -eq 0 && -f "${HOME}/.ssh/laptop-2.pub" ]] \
        && ok "${SH} bitwarden: Enter creates laptop-2" \
        || fail "${SH} bw title tty: rc ${rc}, ${out}"

    # ── Unlocking ─────────────────────────────────────────────────────────────
    unlock='bw-unlock() { echo called >> "${WORK}/state/unlock"; echo unlocked > "${WORK}/state/bw.state"; export BW_SESSION=fake; }'
    make='ssh-create-key u --store bitwarden --type ed25519'
    reset_state; echo locked > "${WORK}/state/bw.state"
    out="$(FAKE_TTY=1 TEST_PATH="${BWPATH}" in_shell "${SH}" "${unlock}; ${make} && echo session=\$BW_SESSION" 2>&1)"; rc=$?
    [[ "${rc}" -eq 0 && -f "${WORK}/state/unlock" && "${out}" == *"session=fake"* && "$(cat "${WORK}/prompts")" == *"Unlock Bitwarden now? [Y/n]"* ]] \
        && ok "${SH}: locked: offers bw-unlock, which sets BW_SESSION in this shell" \
        || fail "${SH} unlock: rc ${rc}, ${out}"
    reset_state; echo locked > "${WORK}/state/bw.state"; echo n > "${WORK}/answers"
    out="$(FAKE_TTY=1 TEST_PATH="${BWPATH}" in_shell "${SH}" "${unlock}; ${make}" 2>&1)"; rc=$?
    [[ "${rc}" -ne 0 && ! -f "${WORK}/state/unlock" && "${out}" == *"Run: bw-unlock"* && ! -e "${WORK}/state/bw.created" ]] \
        && ok "${SH}: locked, answered no: says to run bw-unlock, creates nothing" \
        || fail "${SH} unlock no: rc ${rc}, ${out}"
    reset_state; echo locked > "${WORK}/state/bw.state"
    out="$(TEST_PATH="${BWPATH}" in_shell "${SH}" "${unlock}; ${make}" 2>&1)"; rc=$?
    [[ "${rc}" -ne 0 && ! -f "${WORK}/state/unlock" && "${out}" == *"Run: bw-unlock"* ]] \
        && ok "${SH}: locked, no terminal: doesn't call bw-unlock" \
        || fail "${SH} unlock no tty: rc ${rc}, ${out}"
    reset_state; echo locked > "${WORK}/state/bw.state"
    out="$(FAKE_TTY=1 TEST_PATH="${BWPATH}" in_shell "${SH}" "${make}" 2>&1)"; rc=$?
    [[ "${rc}" -ne 0 && "${out}" == *'export BW_SESSION=$(bw unlock --raw)'* && ! -e "${WORK}/prompts" ]] \
        && ok "${SH}: locked, no workbench-security: prints the export line" \
        || fail "${SH} unlock no helper: rc ${rc}, ${out}"

    # ── noclobber in the user's shell ─────────────────────────────────────────
    reset_state
    out="$(WITH_NOCLOBBER=1 TEST_PATH="${BWPATH}" in_shell "${SH}" 'ssh-create-key nc --store bitwarden --type ed25519' 2>&1)"; rc=$?
    [[ "${rc}" -eq 0 && -f "${HOME}/.ssh/nc.pub" ]] \
        && ok "${SH}: works with noclobber set" \
        || fail "${SH} noclobber: rc ${rc}, ${out}"
done

finish
