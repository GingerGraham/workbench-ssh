# Upgrading

Notes for moving between versions of workbench-ssh. Run `wb update ssh` as usual. Nothing below needs doing before it. The sections say what you may want to do after.

## From 0.2.x

Versions up to 0.2.x used a post-deploy hook to change your config. The current version has no hook. `wb add ssh` no longer needs `--allow-hooks`.

### What changes on the first update

The old hook appended this to the end of `~/.ssh/config`:

```
# workbench-ssh defaults: keep last so your own settings above win.
Match all
Include ~/.ssh/workbench-defaults.conf
```

On the first update, workbench-core finds that block and replaces it with the current defaults block. See [How it works](how-it-works.md#where-workbenchs-two-blocks-sit).

The hook also added a bare `Include ~/.ssh/config.d/*.conf` as the first line of your config. That line stays, because workbench-core's deploy-key setup may rely on it too. The new top block includes the same files again. That is harmless: ssh keeps the first value it finds, so nothing is applied twice.

`wb files status ssh` shows both blocks afterwards.

### Files you can delete

These are no longer used. Nothing deletes them for you. Remove them when you are ready.

| File | Notes |
|---|---|
| `~/.ssh/workbench-defaults.conf` | The old copy of the defaults. |
| `~/.ssh/known_hosts.d/workbench-forges` | The old copy of the pinned forge keys. Remove `~/.ssh/known_hosts.d/` too if it is empty. |
| `~/.ssh/cm_sockets/` | The old multiplexing sockets. Close any open forge connection first, with `ssh -O exit github.com`, or wait for it to time out after ten minutes. |
| `~/.ssh/config.d/00-defaults.conf` | Only if a release before 0.2.2 left one there. |

### Other changes since 0.2.x

- **Pinned keys moved** to `~/.local/share/workbench/modules/ssh/files/known_hosts.forges`.
- **Multiplexing sockets** are now `~/.ssh/cm-<hash>`, with no folder to create first.
- **`config.d/01-agent.conf` is created on request**, by `ssh-agent-scaffold`, not on install. An existing file is never touched.
- **The known hosts audit is a command**, `ssh-audit-known-hosts`. It used to run on every update. It is still read-only. See [Host keys](host-keys.md#auditing-your-own-known_hosts).

## `ssh-copy-bw` arguments

The form `ssh-copy-bw <user> <host>` no longer works. The first argument is now the destination, either `user@host` or a `Host` alias from your ssh config. The second is the key pattern.

| Before | Now |
|---|---|
| `ssh-copy-bw you server.example.com` | `ssh-copy-bw you@server.example.com "My Key"` |

`ssh-copy-bw myhost "My Key"` copies to `myhost`. It does not copy to `myhost@My Key`.

The key pattern is plain text. It used to be a regular expression.

On OpenSSH before 8.5, such as on RHEL 8, the defaults now apply in full. They used to be rejected whole.
