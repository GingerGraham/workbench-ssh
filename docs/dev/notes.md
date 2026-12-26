# Design notes

Notes for people working on workbench-ssh. This page is not published as a user topic.

## Where the blocks come from

`~/.ssh/config` gets two marked blocks written by workbench-core, as the `ssh_config` layer (defaults, `under`) and the `ssh_config:over` layer (the `config.d` include). See workbench-core `docs/decisions-log.md` D82. ssh uses the first value it finds, so "under" means last in the file and "over" means first. `files/ssh_config-confd` is the whole of the top block's content. `files/legacy/ssh-defaults-include` is the text the old post-deploy hook appended, kept so core can recognise and replace it (`adopt:`).

## Why the defaults have `Match all` in front of the include

`Include` inside a `Host` block takes on that block's condition. A `Host` block at the end of a user's own config would otherwise limit the defaults to one host. `Match all` ends that.

## Multiplexing scope (security review M8)

A multiplexed master lets any local process open sessions without re-authenticating. It was enabled for every host, then limited to the three forges in 0.2.1. `Host workbench-*` turns it off again, since those are the deploy-key aliases core creates in `10-workbench.conf` (core `lib/ssh/bootstrap.sh`, D1).

## Pinned host keys (security review H2)

Earlier versions ran `ssh-keyscan` from the hook and appended the result to `~/.ssh/known_hosts`. That authenticates nothing. The keys are now committed in `files/known_hosts.forges` and listed as a second `UserKnownHostsFile`. The header of that file records the source of each forge's keys and the date they were retrieved. When a forge rotates a key, change the file and cut a release.

`UpdateHostKeys` is set explicitly. Overriding `UserKnownHostsFile` turns its built-in default off.

## `PubkeyAcceptedAlgorithms` and OpenSSH before 8.5

The keyword was `PubkeyAcceptedKeyTypes` before 8.5. Listing `PubkeyAcceptedAlgorithms` in `IgnoreUnknown` first lets older versions skip that one line, instead of rejecting the whole defaults file.

## Choosing the shell's agent (workbench-core `docs/decisions-log.md` D192)

`shell/agent.sh`, tier `env`, applies `WORKBENCH_SSH_AGENT`; `shell/use-agent.sh`, tier `tools`, is `ssh-use-agent`, which saves it. They are separate files because core's picker and completion functions may not exist yet at `env`. Nothing in workbench set `SSH_AUTH_SOCK` before, so on GNOME it named gcr's agent and `ssh-add -L` never showed a password manager's keys, whichever way the app was installed.

- **Opt-in, not automatic.** The desktop session always sets `SSH_AUTH_SOCK`, so an "only when unset" rule would do nothing where it is needed, and taking over would hide keys loaded with `ssh-add`.
- **Newest socket, not first.** Bitwarden removes a stale socket when it starts, never when it exits (`remove_stale_socket` in bitwarden/clients `desktop_native/ssh_agent`). `-nt` picks the live one without running `ssh-add` at shell start.
- **Silent at shell start when there is no socket.** A message would repeat in every new shell. `ssh-use-agent` is where a person is told. A wrong value does warn at start, because it never fixes itself.
- **Saved in `overrides/ssh.sh`,** like workbench-devtools' `mise-pin`, never in `settings.sh`, which is the user's own.

## Key creation (workbench-core `docs/decisions-log.md` D171)

`shell/keys.sh`. The default type is RSA 4096 because it is the one type every store and common target accepts, and the curve concern does not touch it. `WORKBENCH_SSH_KEY_TYPE` moves the default without a code change.

- The Bitwarden route runs in a subshell, so its `EXIT`/`INT`/`TERM`/`HUP` traps don't touch the user's. The private key only ever sits in the 0700 temp directory and on pipes: never in a variable or an argument (security review M5). `bw list items` output, which holds secrets, is piped straight to python.
- `_wb_ssh_secret_tmpdir` is a copy of workbench-gpg's `_gpg_secret_tmpdir`, and `_wb_ssh_agent_sockets` of workbench-git's `_git_ssh_agent_sockets`, so this module stands alone. Change them together.
- `mldsa44-ed25519` is left out of `00-defaults.conf`: an older OpenSSH rejects a list with an unknown name.

## Key audit (D172)

`shell/audit.sh`. The verdict rules are in `_wb_ssh_key_verdict` only; `gpg-audit-keys` in workbench-gpg has its own copy of the policy and the same report layout. Rows are collected with `-` for empty fields, because a tab-separated `read` swallows empty ones. `_WB_SSH_HOST_KEY_DIR` overrides `/etc/ssh` for the tests.

## Pickers (D169)

`ssh-create-key` and `ssh-copy-bw` use workbench-core's `workbench_pick` (Core API 1.17). Both still check for it, for a host whose core is older than the module.

## zsh notes

`list-ssh-hosts` uses `find`, because an empty `config.d` is a "no matches" error for a glob in zsh. `ssh-audit-known-hosts` loops over a literal list of forges, because zsh doesn't word-split an unquoted variable, which once made it report a false all-clear.

## Availability

`ssh-copy-bw` is declared available only with `ssh-add` on the `PATH` (`_wb_declare_availability ssh-add ssh-copy-bw`). It is defined either way. The listings differ.
