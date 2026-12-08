# Reference

Every function, file and setting in workbench-ssh. The concept pages explain each in full.

## Functions

| Function | What it does | Explained in |
|---|---|---|
| `list-ssh-hosts` | Lists the `Host` entries in `~/.ssh/config` and in each file in `~/.ssh/config.d/`. | [Below](#list-ssh-hosts) |
| `ssh-copy-bw [--all] <destination> [key_pattern]` | Copies public keys from your SSH agent to a server's `authorized_keys`. | [SSH agents](agents.md#ssh-copy-bw-put-a-key-on-a-server) |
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

## Aliases

None.

## Installers

None. workbench-ssh installs no programs. `ssh`, `ssh-add` and `ssh-keygen` come with `openssh-client`.

## Settings

None. workbench-ssh reads no environment variables. Its behaviour is set by the files below. The values of the defaults are on the [Defaults](defaults.md) page.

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
| `~/.ssh/cm-<hash>` | ssh | A socket that exists while a forge connection is open, then goes. |

`wb files status ssh` shows every file the module manages. To change how the two blocks in `~/.ssh/config` are handled, see [How it works](how-it-works.md#files-and-undoing-it).

## What belongs to workbench-core

workbench-core owns `~/.ssh/config.d/10-workbench.conf` and the deploy keys behind it. When you add a private module with `wb add <name> <url> --private`, core creates a deploy key, `~/.ssh/workbench-<name>`, with the public half in `~/.ssh/workbench-<name>.pub`. It adds a host alias, `workbench-<name>`, to `10-workbench.conf` so that updates use that key.

workbench-ssh does not create or change any of that. Its defaults turn multiplexing off for the `workbench-*` aliases. See [Adding modules](https://github.com/GingerGraham/workbench-core/blob/main/docs/guide/getting-started.md#add-modules) and [A private module won't update](https://github.com/GingerGraham/workbench-core/blob/main/docs/guide/troubleshooting.md#a-private-module-wont-update).

## What the module does not do

- Generate SSH keys, for you or as deploy keys. Core creates deploy keys for private modules.
- Choose or configure your SSH agent.
- Start `ssh-agent` or run `ssh-add` for you.
