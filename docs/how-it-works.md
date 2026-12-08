# How it works

This page explains how ssh reads its config, where workbench-ssh puts its two blocks, and why that order means your settings win.

## The problem

You want safer defaults on every machine, and you also have your own `~/.ssh/config` with hosts, keys and options you set deliberately. A tool that rewrites your file is a risk. A tool that adds settings which quietly override yours is worse.

workbench-ssh adds its settings in a way that lets you override each one, and it leaves every line you wrote alone.

## A short primer on ssh config

You do not need this to use the module, but the rest of the page depends on it.

**Where ssh looks.** For each connection, ssh reads command-line options first, then `~/.ssh/config`, then `/etc/ssh/ssh_config`.

**First value wins.** For each setting, ssh uses the first value it finds and ignores later ones. This is the opposite of most config files, where the last value wins. If line 3 says `ForwardAgent yes` and line 90 says `ForwardAgent no`, ssh forwards the agent.

**`Host` blocks.** A line `Host github.com` starts a block. Settings under it apply only when the host name you typed matches. A pattern such as `Host *.acme.example` matches many names. `Host *` matches everything.

**`Match` blocks.** `Match` is a more general condition. `Match all` always matches.

**`Include`.** `Include <path>` reads another file at that position, as if its lines were pasted there. The path can use a wildcard, so `Include ~/.ssh/config.d/*.conf` reads every `.conf` file in that folder, in alphabetical order.

**Why `config.d/` helps.** One big file mixes everything: your personal hosts, a client's bastion, deploy keys. One small file per concern is easier to read, easier to share between machines, and easier to delete. The folder `~/.ssh/config.d/` is a convention for that.

To see what ssh will actually use for a host, after all of this is resolved:

```sh
ssh -G github.com
```

`ssh -G` prints every setting for that host and connects to nothing.

## Where workbench's two blocks sit

`wb add ssh` writes two marked blocks into `~/.ssh/config`. Everything between and around them is yours.

```
# >>> workbench ssh/ssh_config over >>>       top: your config.d/*.conf files
Include ".../ssh_config-confd"
# <<< workbench ssh/ssh_config over <<<

...                                           your own ~/.ssh/config

# >>> workbench ssh/ssh_config under >>>      end: hardened defaults
Match all
Include ".../00-defaults.conf"
# <<< workbench ssh/ssh_config under <<<
```

The top block loads your `~/.ssh/config.d/*.conf` files. The end block loads the module's defaults. The paths point into the module's current copy, so an update changes the defaults without copying anything.

Because ssh reads top to bottom and the first value wins, the order is:

1. Your `config.d` files, in alphabetical order.
2. Your own `~/.ssh/config`.
3. The module's defaults.

The defaults come last, so they only fill in settings that nothing above has set. A `ForwardAgent yes` for one host in any of your files takes effect, and the default `ForwardAgent no` applies to every other host.

The `Match all` line before the defaults stops a `Host` block at the end of your own config from limiting the defaults to that one host.

If `~/.ssh/config` does not exist, it is created, and `~/.ssh` is created with mode 700 if needed.

## The `config.d` load order

`config.d` files load in filename order. Name files with a number prefix so the order is clear.

| File | Owner | Purpose |
|---|---|---|
| `01-agent.conf` | You. `ssh-agent-scaffold` creates it. | Which SSH agent each host uses. See [SSH agents](agents.md). |
| `10-workbench.conf` | workbench-core | Host aliases for the deploy keys of private modules. See [Reference](reference.md#files). |
| `20-*.conf` and later | You | Per-host or per-employer settings. |

`01-agent.conf` loads first, so agent routing is settled before any other per-host setting is considered.

With no `~/.ssh/config.d/` folder, the top block matches nothing and ssh carries on.

## Walkthrough

Check that the blocks are there, and see what a host resolves to.

```sh
wb files status ssh
ssh -G github.com | grep -iE 'controlmaster|forwardagent|serveralive'
```

For `github.com` you should see `controlmaster auto`, `forwardagent no` and `serveraliveinterval 60`. Now change one for a single host. Create `~/.ssh/config.d/20-personal.conf`:

```
Host bastion.acme.example
    ForwardAgent yes
```

Check it:

```sh
ssh -G bastion.acme.example | grep -i forwardagent   # forwardagent yes
ssh -G github.com | grep -i forwardagent             # forwardagent no
```

Your file loaded first, so its value won for that host. Every other host still gets the default.

## Files and undoing it

- The two blocks in `~/.ssh/config`. They are named `ssh_config` (the defaults, at the end) and `ssh_config:over` (the `config.d` include, at the top).
  - `wb files policy ssh ssh_config skip` removes the defaults block and stops it coming back.
  - `wb add ssh --skip-layer ssh_config` never adds it in the first place.
  - Deleting a block's two marker lines also stops workbench adding it back.
  - The same commands work for `ssh_config:over`.

  See [Workbench blocks in your own files](https://github.com/GingerGraham/workbench-core/blob/main/docs/guide/config-files.md#workbench-blocks-in-your-own-files).
- Your `~/.ssh/config.d/` files. workbench-ssh never creates, changes or deletes them. `ssh-agent-scaffold` creates `01-agent.conf` only when you run it.
- `wb files status ssh` shows every file the module manages.

There is no hook, so `wb add ssh` needs no `--allow-hooks`.

## Related

- [Defaults](defaults.md): what each default does.
- [SSH agents](agents.md): `01-agent.conf`.
- [Reference](reference.md): functions and files.
