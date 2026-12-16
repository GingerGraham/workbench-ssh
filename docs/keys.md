# SSH keys: create and audit

This page covers two commands. `ssh-create-key` makes a new key and puts it where you want the private half kept. `ssh-audit-keys` lists the keys you already have and says which ones to replace.

## Create a key

```sh
ssh-create-key
```

With no arguments, it asks what type to make, and where to keep the key if there is a choice, then creates it. The key is named after this machine and today's date, such as `laptop-2026-12-16`.

```
ssh-create-key [name] [--store 1password|bitwarden|file] [--type <type>]
               [--bits <n>] [--comment <text>] [--vault <vault>]
               [--no-passphrase] [--no-pub]
```

| Option | What it does |
|---|---|
| `name` | The name of the vault item and of the file. |
| `--store` | Where the private key is kept: `1password`, `bitwarden` or `file`. |
| `--type` | The key type. See [Key types](#key-types). |
| `--bits` | The size. `rsa`: 4096 (default) or 3072. `ecdsa`: 384 (default) or 521. |
| `--comment` | The key's comment. The default is `you@host` and the date. |
| `--vault` | The 1Password vault. It also selects 1Password as the store. |
| `--no-passphrase` | File store only. Leave the private key unencrypted. |
| `--no-pub` | Vault stores only. Don't write the public key to `~/.ssh`. |

### Where the private key is kept

| Store | The private key | Needs |
|---|---|---|
| `1password` | Created inside your 1Password vault. It is never written to your disk. | `op`, signed in |
| `bitwarden` | Created on this machine, then saved to your Bitwarden vault. | `bw` and `python3` |
| `file` | A file in `~/.ssh`. | `ssh-keygen` |

If more than one store is ready to use, you choose from a list. If only `file` is, it is used, and the command says why the others were skipped. 1Password counts as ready when `op whoami` succeeds. If you use the desktop app to sign in and it is reported as not signed in, pass `--store 1password`.

Set `WORKBENCH_SSH_KEY_STORE` in your `settings.sh` to skip the question:

```sh
export WORKBENCH_SSH_KEY_STORE=bitwarden
```

### Key types

The default is **RSA with 4096 bits**, in every store. It is the one type that 1Password, Bitwarden, GitHub, GitLab, AWS EC2 and Azure DevOps all accept. It is also not an elliptic-curve key. Government guidance (the NSA advisory of 1 December 2026) treats the smaller elliptic curves, including Ed25519, as ones to move away from.

| Type | Stores | Notes |
|---|---|---|
| `rsa` | all | 4096 or 3072 bits. |
| `ecdsa` | `file` | P-384 or P-521. AWS EC2 and Azure DevOps don't accept it. |
| `mldsa44-ed25519` | `file` | A post-quantum type, for your own servers with OpenSSH 10.6 or later. GitHub doesn't accept it. Offered only if your OpenSSH has it. |
| `ed25519` | all | Only for a host that accepts nothing else. |
| `ed25519-sk`, `ecdsa-sk` | `file` | The key lives on a FIDO2 hardware token. Still a 256-bit curve. |

Without `--type`, you are asked, and Enter takes RSA 4096. Set `WORKBENCH_SSH_KEY_TYPE` to change the default and skip the question:

```sh
export WORKBENCH_SSH_KEY_TYPE=ecdsa
```

For `mldsa44-ed25519`, the module's [defaults](defaults.md#algorithms) don't offer the type. Add this line for each host that uses it:

```
Host server.acme.example
    PubkeyAcceptedAlgorithms +ssh-mldsa44-ed25519
```

### Names

The name you give is used as the vault item's title. The file name is a tidied copy: spaces become `-`, only letters, numbers, `.`, `_` and `-` are kept, and it can't start with a dot.

Nothing is ever overwritten. Before creating anything, the command checks for an item with that title in the vault, and for `~/.ssh/<name>` and `~/.ssh/<name>.pub`. If the name is taken, it offers `<name>-2`, `-3` and so on, or you can type another. With no terminal, it stops instead.

### 1Password

1Password generates the key itself, and the item is tagged `workbench`.

1Password's SSH agent offers keys from your Personal, Private or Employee vault by default. For a key in any other vault, add that vault to `~/.config/1Password/ssh/agent.toml`. On WSL, that is the `agent.toml` on the Windows side.

### Bitwarden

If the vault is locked, the command offers to run `bw-unlock`, which comes with [workbench-security](https://github.com/GingerGraham/workbench-security). Without it, unlock first:

```sh
export BW_SESSION=$(bw unlock --raw)
```

The key is generated on this machine without a passphrase, because the vault encrypts it. It is written to a temporary folder that only you can read, saved to the vault, and the folder is removed, also if you press Ctrl-C. The folder is held in memory where possible (`$XDG_RUNTIME_DIR`, then `/dev/shm`). Otherwise it is in `$TMPDIR`, which is on disk, as on macOS.

The item goes to your personal vault. Bitwarden's SSH agent can't use keys that belong to an organisation.

### File

`ssh-keygen` asks you for a passphrase. The command never sees it. With `--no-passphrase`, anyone who can read the file can use the key, and the command warns you.

It then offers to add the key to your SSH agent. On macOS the passphrase is also saved to your keychain.

### After the key is created

The command prints the type, fingerprint and public key, and suggests what to do next, such as `ssh-copy-bw <host>` to put it on a server.

For a vault key, it also writes the public key to `~/.ssh/<name>.pub`. A public key is safe to keep. It lets you pin a host to that one vault key, which helps when a server rejects you for offering too many keys:

```
Host server.acme.example
    IdentityFile ~/.ssh/<name>.pub
    IdentitiesOnly yes
```

## Audit your keys

```sh
ssh-audit-keys [--host-keys] [--vaults]
```

It lists your SSH keys, each with a verdict. It is read-only: it changes, removes and uploads nothing.

### What it reads

- The SSH agent in `SSH_AUTH_SOCK`.
- The 1Password and Bitwarden SSH agents, if their sockets exist. It says so before it asks each one.
- On WSL, the Windows SSH agent, through `ssh-add.exe`.
- The `.pub` files in `~/.ssh`, and private keys there with no `.pub` beside them.
- `~/.ssh/authorized_keys` and `authorized_keys2`: the keys that can log in to this machine.

It never asks for a passphrase. A private key in the old PEM format that is encrypted is listed as "can't read without passphrase", with no verdict.

Two options add more:

- `--host-keys` adds this machine's own host keys, from `/etc/ssh`. These identify the machine to people who connect to it. To replace one, run `ssh-keygen` as root, and expect clients to warn that the host key changed.
- `--vaults` adds the SSH keys held in 1Password and Bitwarden, including ones no agent has loaded. Either may ask you to unlock it. Only public keys are shown.

### The verdicts

| Verdict | Keys | What to do |
|---|---|---|
| `ok` | RSA of 3072 bits or more, ECDSA P-384 and P-521, `mldsa44-ed25519` | Nothing. |
| `rotate` | Ed25519, ECDSA P-256, `ed25519-sk`, `ecdsa-sk`, RSA of 2048 to 3071 bits | Replace it when you can. |
| `weak` | RSA below 2048 bits, DSA | Replace it now. |

These are the rules as of December 2026. A hardware key is marked `rotate` although there is no larger hardware key type yet.

### The report

```
VERDICT  TYPE     BITS  FINGERPRINT  COMMENT   WHERE
-------  -------  ----  -----------  --------  -------------------------------------------
rotate   ED25519  256   SHA256:...   work key  agent:bitwarden, ~/.ssh/work.pub, authorized_keys
ok       RSA      4096  SHA256:...   laptop    agent, ~/.ssh/laptop.pub

1 ok, 1 rotate, 0 weak
```

A key found in several places is one row, and `WHERE` lists them all. On a narrow terminal, each key is printed as a block.

The exit status is 0 when nothing is flagged, 1 when anything is `rotate` or `weak`, and 2 for a wrong option. You can use that in a script.

### Replacing a flagged key

1. Make the new key with `ssh-create-key`.
2. Add it wherever the old one is used: `ssh-copy-bw <host>` for a server, or your forge's SSH key settings.
3. Remove the old one from `authorized_keys`, your forges and your vault.

## Related

- [SSH agents](agents.md)
- [Defaults](defaults.md)
- [Host keys](host-keys.md)
- [Reference](reference.md)
