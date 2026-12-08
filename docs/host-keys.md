# Host keys

This page explains how ssh decides whether it is talking to the real GitHub, GitLab or Bitbucket, why workbench-ssh ships their keys, and how to audit and fix your `known_hosts`.

## The problem

Every SSH server has a **host key**. When you connect, the server proves it holds that key, and ssh checks the key against what it has recorded for that name. That check is what stops someone else answering as `github.com`.

But the first time you connect, ssh has nothing recorded. It prints something like this:

```
The authenticity of host 'github.com (203.0.113.10)' can't be established.
ED25519 key fingerprint is SHA256:...
Are you sure you want to continue connecting (yes/no)?
```

This is **trust on first use**, often shortened to TOFU. If you answer yes, ssh records the key and trusts it from then on. Nearly everyone types yes without comparing the fingerprint. If someone is intercepting your connection at that moment, you have just recorded their key and will trust them every time after.

## Why `ssh-keyscan` doesn't fix it

`ssh-keyscan github.com` connects and prints whatever key the server at that address presents. It checks nothing. An interceptor answers it exactly as they would answer you. A script that runs it and appends the result to `known_hosts` automates the "yes" and nothing more.

Releases of workbench-ssh before 0.2.1 did this. Today the module fetches nothing from the network.

## How the pinned keys work

workbench-ssh ships a file of host keys for GitHub, GitLab and Bitbucket. It is deployed to:

```
~/.local/share/workbench/modules/ssh/files/known_hosts.forges
```

The defaults list it as a second `UserKnownHostsFile`, after your own:

```
UserKnownHostsFile ~/.ssh/known_hosts ~/.local/share/workbench/modules/ssh/files/known_hosts.forges
```

ssh looks for a server's key in both files. It writes newly accepted keys only to the first. So:

- On a machine that has never connected to GitHub, `ssh -T git@github.com` does not ask whether to trust the host. The key is already known.
- Your `~/.ssh/known_hosts` is never written by the module.
- Updating the module replaces the pinned file. It does not touch yours.

If you set your own `UserKnownHostsFile` earlier in your config, that value wins, and ssh does not read the pinned file for that host.

## Where the keys came from

| Forge | Source |
|---|---|
| github.com | GitHub's published documentation of its SSH keys. The fingerprints computed from the keys in the file match the ones GitHub publishes. |
| gitlab.com | GitLab's published documentation ("SSH known_hosts entries"). The computed fingerprints match its published table. |
| bitbucket.org | The key lines from `bitbucket.org/site/ssh`. The fingerprints were checked by the maintainer against Atlassian's announcement of its host keys. |

The file's header repeats this. To check it yourself, print the fingerprints and compare them with each forge's own page:

```sh
ssh-keygen -lf ~/.local/share/workbench/modules/ssh/files/known_hosts.forges
```

## When a forge changes its key

A forge occasionally rotates a host key. A rotation arrives as a new module release, so run `wb update ssh`.

If you connect before updating, ssh refuses and prints `WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!` or a similar message. Don't bypass it. First check the fingerprint it shows against the forge's own published page. A real rotation matches. Then update the module.

## Auditing your own `known_hosts`

Releases before 0.2.1 appended `ssh-keyscan` output to `~/.ssh/known_hosts`. A key recorded that way is either stale (the forge has rotated since) or was intercepted when it was scanned. Keys you accepted at a prompt yourself can be stale too.

```sh
ssh-audit-known-hosts
```

For `github.com`, `gitlab.com` and `bitbucket.org`, it reads the keys your `known_hosts` holds, including hashed entries, and compares each with the pinned file. It reports every key that is not in the pinned set, with its fingerprint, and says what to do:

```
ssh: /home/you/.ssh/known_hosts trusts a ssh-ed25519 key for github.com (SHA256:...) that is not in the pinned set. Check it against the vendor's published fingerprints; to rely on the pinned keys only, run: ssh-keygen -R github.com
```

When everything matches, it says so:

```
ssh: every forge key in /home/you/.ssh/known_hosts is in the pinned set
```

It needs `ssh-keygen`, which comes with `openssh-client`. Run `command -v ssh-keygen` to check it is installed before you rely on a clean result.

The function only reads. It fetches nothing, writes nothing and never deletes a key. With no `~/.ssh/known_hosts`, it says there is nothing to audit. If the pinned file is missing, it asks you to run `wb update ssh`.

## Removing a stale key

Check the fingerprint it printed against the forge's published page first. If it does not match, remove the host's entries:

```sh
ssh-keygen -R github.com
```

This removes every entry for that name from `~/.ssh/known_hosts` and keeps a copy of the old file as `~/.ssh/known_hosts.old`. ssh then falls back to the pinned keys. Run `ssh-audit-known-hosts` again to confirm.

## Related

- [Defaults](defaults.md): the `UserKnownHostsFile`, `UpdateHostKeys` and `HashKnownHosts` settings.
- [How it works](how-it-works.md): why your own `UserKnownHostsFile` wins.
- [Reference](reference.md#functions)
