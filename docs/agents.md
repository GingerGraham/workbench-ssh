# SSH agents

This page explains what an SSH agent is, why you might run more than one, how to send each host to the right agent, and how to copy a key from your agent to a server.

## What an SSH agent is

An SSH agent is a background program that holds your private keys and signs login requests for ssh. When ssh connects to a server, it asks the agent to prove you own a key. The private key never goes to ssh or to the server.

This is why you can type a passphrase once and then connect many times. The agent keeps the key unlocked.

ssh finds the agent through a socket, a special file whose path is in the environment variable `SSH_AUTH_SOCK`. Two commands show what the agent holds:

```sh
ssh-add -l     # one line per key: size, fingerprint and comment
ssh-add -L     # the public keys, in full
```

`ssh-add <file>` loads a key into the agent.

## Why you might run more than one

Several programs can act as an agent, and many machines end up with two or more:

- **The desktop session's own agent.** On GNOME this is gnome-keyring, on KDE it is KDE Wallet, or you may start a plain `ssh-agent` yourself. It holds keys you load with `ssh-add`, such as the deploy keys for private workbench modules.
- **A password manager's agent.** The Bitwarden and 1Password desktop apps can serve your SSH keys from your vault. The key never sits in a file on disk, and the app asks you to approve each use. [Password managers](https://github.com/GingerGraham/workbench-security/blob/main/docs/password-managers.md) covers installing them.

Only one agent is found through `SSH_AUTH_SOCK`. On a desktop that is usually the session's own agent, so `ssh-add -L` doesn't show the keys in your password manager until you choose its agent.

There are two ways to choose. `ssh-use-agent` picks one agent for all your shells. `IdentityAgent` picks an agent per host, for when you keep personal and work keys in different places.

## Use your password manager's agent in every shell

Turn on the SSH agent in the app first:

| App | Where | The app's own guide |
|---|---|---|
| Bitwarden | Settings → App settings → Enable SSH agent | [Bitwarden SSH agent](https://bitwarden.com/help/ssh-agent/) |
| 1Password | Settings → Developer → Use the SSH Agent | [Get started with 1Password for SSH](https://www.1password.dev/ssh/get-started) |

Then choose it:

```sh
ssh-use-agent              # pick from a list
ssh-use-agent bitwarden    # or name it
ssh-add -L                 # your vault's keys are listed
```

You don't need to know where the socket is. The choice applies to the shell you are in and to every new terminal.

| Argument | What your shells use |
|---|---|
| `bitwarden` | The Bitwarden app's agent, whether it is the native app, the Flatpak or the snap. |
| `1password` | The 1Password app's agent. 1Password's own Flatpak and snap have no SSH agent. |
| A full path, such as `/run/user/1000/gcr/ssh` | The agent on that socket. |
| `off` | The desktop session's agent, as before. It takes effect in new terminals. |
| `--show` | Changes nothing. Shows your choice, and which agents are running. |

The choice is saved as `WORKBENCH_SSH_AGENT` in `~/.config/workbench/local/overrides/ssh.sh`. You can set the same variable yourself with `wb settings edit`; a value there wins, and `ssh-use-agent` then tells you so instead of changing it.

Good to know:

- **It replaces the desktop session's agent in your shells.** Keys you loaded there with `ssh-add` are no longer offered. If some hosts need them, route those hosts with `IdentityAgent`, below.
- **Bitwarden's agent only serves keys from your vault.** `ssh-add <file>` can't add a key to it.
- **An agent forwarded over ssh is kept.** On a machine you have logged in to with agent forwarding, the forwarded agent stays in use.
- **It covers terminals only.** A program started from the desktop, such as an IDE, doesn't read this setting. For those, use `IdentityAgent`, which ssh reads itself.
- **Your own `export SSH_AUTH_SOCK=…` in `settings.sh` wins.** Remove it when you use this command.

## `IdentityAgent`: one agent per host

`IdentityAgent <socket>` is an ssh setting that names the agent socket for a host, instead of `SSH_AUTH_SOCK`. You set it in a `Host` block like any other setting.

Because ssh takes the first value it finds, put the most specific pattern first and a catch-all last.

## Setting it up

If one agent holds all your keys, you don't need any of this. ssh uses `SSH_AUTH_SOCK`.

Otherwise:

```sh
ssh-agent-scaffold
```

This creates `~/.ssh/config.d/01-agent.conf` from the module's template, as mode 600, in a `config.d` folder of mode 700. The file is all comments. It assumes no agent, so nothing changes until you fill it in.

It never overwrites an existing file. If you already have one, it says so and leaves it. If the template is missing, it asks you to run `wb update ssh`.

The file is named `01-` so it loads first in `config.d/`. Agent routing is settled before any other per-host setting. [How it works](how-it-works.md#the-configd-load-order) shows the order.

## Finding your agent's socket

| Agent | Socket |
|---|---|
| Bitwarden desktop, Linux | `~/.bitwarden-ssh-agent.sock` |
| Bitwarden desktop, Linux, Flathub Flatpak | `~/.var/app/com.bitwarden.desktop/data/.bitwarden-ssh-agent.sock` |
| Bitwarden desktop, Linux, snap | `~/snap/bitwarden/current/.bitwarden-ssh-agent.sock` |
| Bitwarden desktop, macOS, from the App Store | `~/Library/Containers/com.bitwarden.desktop/Data/.bitwarden-ssh-agent.sock` |
| Bitwarden desktop, macOS, from the `.dmg` | `~/.bitwarden-ssh-agent.sock` |
| 1Password, Linux | `~/.1password/agent.sock` |
| 1Password, macOS | `~/Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock`. Many people link `~/.1password/agent.sock` to it, so one path works on both systems. |
| gnome-keyring | `$XDG_RUNTIME_DIR/gcr/ssh`, usually `/run/user/<uid>/gcr/ssh` |
| A plain `ssh-agent` | the value of `SSH_AUTH_SOCK` in the shell that started it |

The paths for the password managers vary by app and version. If one doesn't match, check the app's own settings. A path with a space in it, like 1Password's on macOS, goes in double quotes after `IdentityAgent`.

The Bitwarden Flatpak has a second socket, `cache/com.bitwarden.desktop/s.bw`. It is the app's channel to its browser extension, not an SSH agent.

Bitwarden leaves its socket file behind when it closes. If you move from one kind of install to another, the old file stays, and nothing answers on it. workbench uses the newest of the files it finds, so the old one does no harm. An `IdentityAgent` line that names the old path does need changing.

These routes are for SSH connections. Signing commits with an SSH key doesn't read `IdentityAgent`; workbench-git finds the agent for that itself. See [SSH signing](https://github.com/GingerGraham/workbench-git/blob/main/docs/signing.md#ssh-signing).

To confirm a socket is live and see which keys it holds:

```sh
SSH_AUTH_SOCK=/path/to/socket ssh-add -l
```

## A worked example

You keep your personal and Acme logins in Bitwarden. The deploy keys for your private workbench modules are loaded into gnome-keyring with `ssh-add`. Edit `~/.ssh/config.d/01-agent.conf`:

```
# Deploy keys for private workbench modules: the desktop agent
Host workbench-*
    IdentityAgent /run/user/1000/gcr/ssh

# Everything else: the Bitwarden agent
Host *
    IdentityAgent ~/.bitwarden-ssh-agent.sock
```

`workbench-*` is first, so those aliases use gnome-keyring. Every other host falls through to `Host *` and uses Bitwarden. Replace `1000` with your user ID (`id -u`), and use the Bitwarden path from the table above that matches your install.

Check where a host will go:

```sh
ssh -G github.com | grep -i identityagent
ssh -G workbench-awsconfd | grep -i identityagent
```

If you add a more specific block later, such as `Host *.acme.example` pointing at a different socket, put it above `Host *`.

## Agent routing and a per-project key

workbench-git can also pin a key to a project folder. The two solve different problems.

**Agent routing** chooses which agent a host name goes to. It applies to every use of ssh on that host name: `ssh`, `scp`, `git` and anything else. It is about where your keys live.

**A per-project key** (`git-add-project … --ssh-key`) chooses which key git offers, inside one project folder. It writes `core.sshCommand = ssh -i <key> -o IdentitiesOnly=yes` into that project's git profile. `IdentitiesOnly=yes` tells ssh to offer only that key. It affects git only.

The reason this matters: your agent may hold several keys, and ssh offers them one after another. GitHub accepts any key registered to any account. If your personal key is offered first for an Acme repository, GitHub signs you in as your personal account, and the push goes to the wrong place or is refused. A server also limits login attempts, so many keys can end in "Too many authentication failures".

Use which?

| Situation | Use |
|---|---|
| All your keys live in one place, and different servers need different places. | Agent routing. |
| Two accounts on the same host name, such as a personal and an Acme GitHub account. A host name can't tell them apart. | A per-project key, in git. |
| A key held in a password manager, and a project that must use only that key. | Both. Route the host to the manager, and pass the key's `.pub` file to `--ssh-key`. ssh then offers only the matching key from the agent. |

Both approaches are covered end to end in [Setting up a new employer or client](https://github.com/GingerGraham/workbench-git/blob/main/docs/new-identity.md). The git side is in [Projects](https://github.com/GingerGraham/workbench-git/blob/main/docs/projects.md#the-per-project-ssh-key).

## `ssh-copy-bw`: put a key on a server

`ssh-copy-bw` copies public keys from your agent to a server's `~/.ssh/authorized_keys`, so that you can log in with the key. The name comes from Bitwarden, where keys often live. It works with any agent.

```sh
ssh-copy-bw [--all] <destination> [key_pattern]
```

- `<destination>` is `user@host` or a `Host` alias from your ssh config.
- `key_pattern` is plain text, matched against each key in the agent. It is matched against the whole line from `ssh-add -L`, which includes the key's comment, so a key's name works. It is not a regular expression.
- `--all` copies every key in the agent, and then `key_pattern` is not needed.
- With no `key_pattern` and no `--all`, you pick one key from a numbered list. You can type part of its name to narrow the list, or `q` to stop. With no terminal, the pattern is required.

```sh
ssh-copy-bw you@bastion.acme.example "Acme laptop"
ssh-copy-bw you@bastion.acme.example          # pick from a list
ssh-copy-bw --all you@bastion.acme.example
```

What it does:

1. Reads the keys from `ssh-add -L`. If the agent has none, or no key matches, it says so and lists the keys it does have.
2. Connects to the destination with `ssh`. You log in the normal way, such as with a password, because the key isn't on the server yet.
3. On the server, creates `~/.ssh` and `authorized_keys` if needed, and adds each key that isn't already in the file. A second run adds nothing again.
4. Sets `~/.ssh` to mode 700 and `authorized_keys` to mode 600.

It copies public keys only. If any step on the server fails, the command reports failure.

`ssh-add` reads the agent named by `SSH_AUTH_SOCK`. It does not follow `IdentityAgent` settings in your config. If the key you want is in an agent you route only through `IdentityAgent`, run `ssh-use-agent`, or point `SSH_AUTH_SOCK` at the agent's socket for that one command:

```sh
SSH_AUTH_SOCK="$HOME/.bitwarden-ssh-agent.sock" ssh-copy-bw you@bastion.acme.example "Acme laptop"
```

Without `ssh-add` on your `PATH`, `wb functions` lists `ssh-copy-bw` under "available once tooling is installed".

## Related

- [Setting up a new employer or client](https://github.com/GingerGraham/workbench-git/blob/main/docs/new-identity.md): the end-to-end walkthrough. It says where an SSH key or agent fits among git, gpg and your password manager.
- [Password managers](https://github.com/GingerGraham/workbench-security/blob/main/docs/password-managers.md): installing Bitwarden and 1Password.
- [SSH keys](keys.md): creating a key in a password manager or a file, and auditing the keys you have.
- [Defaults](defaults.md): `ForwardAgent`, which is a different thing from choosing an agent.
- [Reference](reference.md)
