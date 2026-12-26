# Reference

Every function, file and setting in workbench-ssh. The concept pages explain each in full.

## Functions

| Function | What it does | Explained in |
|---|---|---|
| `list-ssh-hosts` | Lists the `Host` entries in `~/.ssh/config` and in each file in `~/.ssh/config.d/`. | [Below](#list-ssh-hosts) |
| `ssh-create-key [name] [options]` | Creates an SSH key in 1Password, Bitwarden or a file. | [SSH keys](keys.md#create-a-key) |
| `ssh-audit-keys [--host-keys] [--vaults]` | Lists your SSH keys with a verdict for each. Read-only. | [SSH keys](keys.md#audit-your-keys) |
| `ssh-use-agent [<agent>]` | Chooses the SSH agent your shells use: `bitwarden`, `1password`, a socket path or `off`. With no argument, you pick one from a list. `--show` reports the choice. | [SSH agents](agents.md#use-your-password-managers-agent-in-every-shell) |
| `ssh-copy-bw [--all] <destination> [key_pattern]` | Copies public keys from your SSH agent to a server's `authorized_keys`. With no pattern, you pick one from a list. | [SSH agents](agents.md#ssh-copy-bw-put-a-key-on-a-server) |
| `ssh-agent-scaffold` | Creates `~/.ssh/config.d/01-agent.conf` from the template, if you have none. | [SSH agents](agents.md#setting-it-up) |
| `ssh-audit-known-hosts` | Reports forge keys in `~/.ssh/known_hosts` that are not in the pinned set. Read-only. | [Host keys](host-keys.md#auditing-your-own-known_hosts) |
| `get-ssh-functions` | Lists the module's functions. | `wb functions` shows the same |

### `list-ssh-hosts`

```sh
list-ssh-hosts
```

Prints a heading and the `Host` lines for `~/.ssh/config`, then a heading and the `Host` lines for each file in `~/.ssh/config.d/`, in filename order.

- It lists lines that start with `Host` at the beginning of the line. An indented `Host`, or a `Match` block, is not listed.
- A line with several patterns, such as `Host github.com gitlab.com`, is shown whole.
- Files whose names start with a dot are skipped. A symlink to a file counts.
- It does not follow `Include` lines. The module's own defaults file is not listed, because it is not in your config folder.
- With no `~/.ssh/config` and no `config.d` folder, it prints nothing.

### `ssh-create-key`

```sh
ssh-create-key [name] [--store 1password|bitwarden|file] [--type <type>]
               [--bits <n>] [--comment <text>] [--vault <vault>]
               [--no-passphrase] [--no-pub]
```

- The default type is RSA 4096. The default name is the machine's name and the date.
- `--store 1password` takes `rsa` and `ed25519`. So does `--store bitwarden`. `--store file` also takes `ecdsa`, `mldsa44-ed25519`, `ed25519-sk` and `ecdsa-sk`.
- RSA below 3072 bits and ECDSA P-256 are refused.
- It never overwrites a file or reuses a vault item's title.
- Exit status: 0 created, 1 failed or cancelled, 2 bad usage or a type the store can't make.

[SSH keys](keys.md#create-a-key) explains each option.

### `ssh-audit-keys`

```sh
ssh-audit-keys [--host-keys] [--vaults]
```

- Reads the SSH agents, the key files in `~/.ssh` and `authorized_keys`. `--host-keys` adds `/etc/ssh`. `--vaults` adds 1Password and Bitwarden, and may ask you to unlock them.
- Changes nothing.
- Exit status: 0 nothing flagged, 1 something is `rotate` or `weak`, 2 bad usage.

[SSH keys](keys.md#audit-your-keys) explains the verdicts.

## Aliases

None.

## Installers

None. workbench-ssh installs no programs. `ssh`, `ssh-add` and `ssh-keygen` come with `openssh-client`.

## Settings

| Variable | What it does | Default |
|---|---|---|
| `WORKBENCH_SSH_AGENT` | The agent your shell uses: `bitwarden`, `1password`, a full socket path, or `off`. `ssh-use-agent` sets it. See [SSH agents](agents.md#use-your-password-managers-agent-in-every-shell). | `off`: `SSH_AUTH_SOCK` is left as it is |
| `WORKBENCH_SSH_KEY_STORE` | Where `ssh-create-key` keeps a new key: `1password`, `bitwarden` or `file`. | Asks, if more than one store is ready |
| `WORKBENCH_SSH_KEY_TYPE` | The key type `ssh-create-key` makes: `rsa`, `ed25519`, `ecdsa`, `mldsa44-ed25519`, `ed25519-sk` or `ecdsa-sk`. | `rsa` |

The SSH client settings come from the files below. Their values are on the [Defaults](defaults.md) page.

## Files

| File | Owner | What happens on update |
|---|---|---|
| `~/.ssh/config` | You | Never changed outside the two workbench blocks. |
| `~/.ssh/config.d/*.conf` | You | Never changed. |
| `~/.ssh/config.d/01-agent.conf` | You. Created by `ssh-agent-scaffold` only. | Never changed, and never overwritten. |
| `~/.ssh/config.d/10-workbench.conf` | workbench-core | Not touched by this module. See below. |
| `~/.ssh/known_hosts` | You, and ssh | Never written by the module. `ssh-audit-known-hosts` reads it. |
| `~/.local/share/workbench/modules/ssh/files/known_hosts.forges` | The module | Replaced on update. This is where forge key rotations arrive. |
| `~/.local/share/workbench/modules/ssh/files/01-agent.conf` | The module | Replaced on update. The template `ssh-agent-scaffold` copies from. |
| The module's `00-defaults.conf` and `ssh_config-confd` | The module | Read from the module's current copy. An update changes them with nothing copied. |
| `~/.ssh/<name>`, `~/.ssh/<name>.pub` | You. Created by `ssh-create-key`. | Never changed, and never overwritten. |
| `~/.ssh/cm-<hash>` | ssh | A socket that exists while a forge connection is open, then goes. |

`wb files status ssh` shows every file the module manages. To change how the two blocks in `~/.ssh/config` are handled, see [How it works](how-it-works.md#files-and-undoing-it).

## What belongs to workbench-core

workbench-core owns `~/.ssh/config.d/10-workbench.conf` and the deploy keys behind it. When you add a private module with `wb add <name> <url> --private`, core creates a deploy key, `~/.ssh/workbench-<name>`, with the public half in `~/.ssh/workbench-<name>.pub`. It adds a host alias, `workbench-<name>`, to `10-workbench.conf` so that updates use that key.

workbench-ssh does not create or change any of that. Its defaults turn multiplexing off for the `workbench-*` aliases. See [Adding modules](https://github.com/GingerGraham/workbench-core/blob/main/docs/guide/getting-started.md#add-modules) and [A private module won't update](https://github.com/GingerGraham/workbench-core/blob/main/docs/guide/troubleshooting.md#a-private-module-wont-update).

## What the module does not do

- Create deploy keys. Core creates those for private modules.
- Remove, change or upload a key. `ssh-audit-keys` only reports.
- Choose an SSH agent for you. Until you run `ssh-use-agent`, `SSH_AUTH_SOCK` is left as it is.
- Start `ssh-agent` or run `ssh-add` for you.
