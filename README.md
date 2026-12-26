# workbench-ssh

Safer SSH client settings that never override your own. workbench-ssh adds hardened defaults to `~/.ssh/config`, ships verified host keys for GitHub, GitLab and Bitbucket, gives per-host settings one folder to live in, helps you send different hosts to different SSH agents, and creates and audits SSH keys.

## Why use it

- You want sensible, safer SSH defaults (no agent forwarding, modern key types, keepalives) without hand-writing them on every machine.
- You never want a module to overwrite your own `~/.ssh/config`. Anything you set wins over the defaults.
- You want to trust GitHub, GitLab and Bitbucket from the first connection, not on a "yes" typed at a prompt.
- You want one folder, `~/.ssh/config.d/`, for per-host and per-employer settings.
- You want a new key in 1Password, Bitwarden or a file with one command, and to know which of your old keys to replace.
- You use a password-manager SSH agent for some hosts and another agent for others, and you want a clear place to say which is which.

## Install

Needs [workbench-core](https://github.com/GingerGraham/workbench-core) only. It is part of the `workstation` bundle.

```sh
wb add ssh
```

New to workbench? Start with [Getting started](https://github.com/GingerGraham/workbench-core/blob/main/docs/guide/getting-started.md).

## Quick start

```sh
wb files status ssh                      # see the two blocks added to ~/.ssh/config
ssh -G github.com | grep -i controlmaster  # check which settings ssh will use for a host
ssh-audit-known-hosts                    # report forge keys in known_hosts that are not pinned
ssh-use-agent                            # use Bitwarden's or 1Password's SSH agent in your shells
ssh-agent-scaffold                       # only if different hosts need different agents
list-ssh-hosts                           # every Host in your config and config.d files
ssh-create-key                           # make a new key, in a password manager or a file
ssh-audit-keys                           # which of your keys to replace
```

## What it does

### Your settings win

workbench-ssh adds two marked blocks to `~/.ssh/config`. One sits at the top and loads your `~/.ssh/config.d/*.conf` files. One sits at the end and loads the module's defaults. ssh takes the first value it finds for each setting, so anything you set in your own config or in a `config.d` file beats a default. Everything outside the two blocks stays yours. [How it works](docs/how-it-works.md) explains the ordering, starting from how ssh reads its config.

### Hardened defaults

Keepalives, a short list of modern key and host key algorithms (including hardware FIDO2 keys), no agent or X11 forwarding, and hashed `known_hosts` entries. Connection multiplexing is on for the three forges only, because it weakens a protection that matters on other hosts. [Defaults](docs/defaults.md) explains each setting and how to change it for one host.

### Host keys you can trust from the first connection

The first time you connect to a server, ssh asks you to accept its key. Most people type "yes". workbench-ssh ships the published keys for GitHub, GitLab and Bitbucket, so for those three there is nothing to accept. It never writes to your own `known_hosts`. [Host keys](docs/host-keys.md) explains the reasoning, and `ssh-audit-known-hosts` finds forge keys from older versions that should not be there.

### Using your password manager's SSH agent

`ssh-use-agent` points your shells at the Bitwarden or 1Password app's agent, now and in every new terminal. You don't need to know where its socket is: with Bitwarden it finds the native app, the Flatpak or the snap.

### Sending hosts to different agents

If a machine runs more than one SSH agent, for example the Bitwarden desktop app and your desktop's own agent, `ssh-agent-scaffold` creates a commented file where you say which host uses which. [SSH agents](docs/agents.md) explains agents from the start, with a worked example. It also covers `ssh-copy-bw`, which copies keys from your agent to a server.

### Creating and auditing keys

`ssh-create-key` makes a key in 1Password, Bitwarden or a file. The default is RSA 4096, which the common password managers and Git hosts all accept. It never overwrites anything.

`ssh-audit-keys` lists the keys in your agents, `~/.ssh` and `authorized_keys`, and marks each one `ok`, `rotate` or `weak`. It only reads. [SSH keys](docs/keys.md) explains both.

### What it does not do

It does not choose an agent for you, and it does not remove or replace keys for you. Those are your decisions. For a per-project key, see [Setting up a new employer or client](https://github.com/GingerGraham/workbench-git/blob/main/docs/new-identity.md).

## Guides

| Page | Read it when | In the shell |
|---|---|---|
| [How it works](docs/how-it-works.md) | You want to know how ssh reads its config, and where workbench's blocks sit. | `wb module docs ssh how-it-works` |
| [Defaults](docs/defaults.md) | You want to know what each default does, or change one. | `wb module docs ssh defaults` |
| [Host keys](docs/host-keys.md) | You want to know why the forge keys are pinned, or audit `known_hosts`. | `wb module docs ssh host-keys` |
| [SSH agents](docs/agents.md) | You run more than one agent, or want to copy a key to a server. | `wb module docs ssh agents` |
| [SSH keys](docs/keys.md) | You want to create a key, or check the ones you have. | `wb module docs ssh keys` |
| [Reference](docs/reference.md) | You want every function, file and what belongs to core. | `wb module docs ssh reference` |
| [Upgrading](docs/upgrading.md) | You are moving from version 0.2.x. | `wb module docs ssh upgrading` |

## Works with

- [workbench-git](https://github.com/GingerGraham/workbench-git): a project can name its own SSH key, and git over SSH in that folder uses only that key. [Projects](https://github.com/GingerGraham/workbench-git/blob/main/docs/projects.md#the-per-project-ssh-key). The [new employer or client walkthrough](https://github.com/GingerGraham/workbench-git/blob/main/docs/new-identity.md) shows where SSH fits.
- [workbench-security](https://github.com/GingerGraham/workbench-security): installs the Bitwarden and 1Password apps, which can act as SSH agents. [Password managers](https://github.com/GingerGraham/workbench-security/blob/main/docs/password-managers.md).
- [workbench-core](https://github.com/GingerGraham/workbench-core): creates the deploy keys for private modules and their `workbench-<module>` host aliases. [Getting started](https://github.com/GingerGraham/workbench-core/blob/main/docs/guide/getting-started.md#add-modules).

## Requirements

- workbench-core with Core API 1.17 or later.
- `ssh-keygen`, which comes with `openssh-client`, for `ssh-create-key`, `ssh-audit-keys` and `ssh-audit-known-hosts`.
- `ssh-add`, for `ssh-copy-bw`. Without it, `wb functions` lists `ssh-copy-bw` under "available once tooling is installed".
- Optional: `op` for 1Password keys, and `bw` with `python3` for Bitwarden keys.

## Working on this module

See [CONTRIBUTING.md](CONTRIBUTING.md), [CHANGELOG.md](CHANGELOG.md) and [SECURITY.md](SECURITY.md). Design notes are in [docs/dev/notes.md](docs/dev/notes.md).
