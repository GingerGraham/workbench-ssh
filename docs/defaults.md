# Defaults

This page explains each setting workbench-ssh applies, why it is the default, and how to change it for one host or for all of them.

## How the defaults apply

The defaults load last, after your own config. ssh uses the first value it finds, so a default only applies where you have not set that keyword yourself. [How it works](how-it-works.md) explains the ordering.

Don't edit the defaults file. It belongs to the module and is replaced on every update. Put your overrides in `~/.ssh/config.d/20-personal.conf` (any `2x-` name works) or in `~/.ssh/config` outside the workbench blocks.

To see what applies to a host:

```sh
ssh -G <host>
```

## Keepalive

```
ServerAliveInterval 60
ServerAliveCountMax 3
```

ssh sends a small message to the server every 60 seconds. If three in a row get no answer, ssh disconnects, after about three minutes.

Why: routers, firewalls and VPNs drop connections that look idle. A session you have left alone for a while then freezes instead of ending. A keepalive keeps the connection active, and a dead one is noticed and closed in minutes rather than hanging.

## Algorithms

```
HostKeyAlgorithms ssh-ed25519,ecdsa-sha2-nistp256,ecdsa-sha2-nistp384,ecdsa-sha2-nistp521,
                  rsa-sha2-512,rsa-sha2-256
PubkeyAcceptedAlgorithms sk-ssh-ed25519@openssh.com,sk-ecdsa-sha2-nistp256@openssh.com,
                         ssh-ed25519,ecdsa-sha2-nistp256,ecdsa-sha2-nistp384,
                         ecdsa-sha2-nistp521,rsa-sha2-512,rsa-sha2-256
```

`HostKeyAlgorithms` lists the key types ssh accepts from a server to prove who it is, in order of preference. `PubkeyAcceptedAlgorithms` lists the signature types ssh will use to log in with your key.

Both lists keep modern types and leave out the old SHA-1 `ssh-rsa` signature. A very old server that offers nothing newer will fail to connect, and the error names the algorithm. Add a per-host override for such a server (see below).

The post-quantum type `mldsa44-ed25519` (OpenSSH 10.6 or later) is not in either list, because an older ssh rejects a list that names a type it doesn't know. To log in with such a key, add this for the host:

```
Host server.acme.example
    PubkeyAcceptedAlgorithms +ssh-mldsa44-ed25519
```

As explained under [Overriding any default](#overriding-any-default), the `+` adds to OpenSSH's own list, not to the module's.

The `sk-` entries are keys held on a FIDO2 hardware token (`ssh-keygen -t ed25519-sk`). Without them in this list, ssh would silently refuse to use a hardware key.

`PubkeyAcceptedAlgorithms` is a newer keyword (OpenSSH 8.5). Older versions, such as the one on RHEL 8, would reject the whole defaults file for not knowing it. The file lists it in `IgnoreUnknown` first, so older versions skip that one line and still apply the rest.

## No forwarding

```
ForwardAgent no
ForwardX11 no
```

**Agent forwarding** lets a remote host use your local agent's keys. That is convenient for hopping between servers, and it also lets anyone with control of that host, such as its administrator or an attacker who has compromised it, sign in as you to other machines while you are connected. The default is off. Turn it on for a host you trust:

```
Host bastion.acme.example
    ForwardAgent yes
```

**X11 forwarding** lets remote graphical programs draw on your screen, and gives the remote host a route to your display. It is off unless you ask for it with a `Host` block or `ssh -X`.

## Known hosts

```
UserKnownHostsFile ~/.ssh/known_hosts ~/.local/share/workbench/modules/ssh/files/known_hosts.forges
UpdateHostKeys yes
HashKnownHosts yes
```

ssh looks for a server's key in both files. It writes keys you accept only to the first, your own `~/.ssh/known_hosts`. The second holds the pinned keys for GitHub, GitLab and Bitbucket. [Host keys](host-keys.md) explains why.

`UpdateHostKeys yes` lets a server hand over its new keys when it rotates, and ssh records them. It is set explicitly because changing `UserKnownHostsFile` turns the built-in default off.

`HashKnownHosts yes` stores new entries in your `known_hosts` as hashes. Someone who copies the file cannot read a list of the servers you use. You can still look up and remove an entry by name with `ssh-keygen -F <host>` and `ssh-keygen -R <host>`. Entries already in the file are not changed.

If you set your own `UserKnownHostsFile` earlier in your config, that value wins, and ssh does not read the pinned file for that host.

## Logging

```
LogLevel ERROR
```

Hides the banner and informational messages. Errors still appear. Use `ssh -v` when you need more detail. It overrides this for one run.

## TCP keepalive

```
TCPKeepAlive yes
```

Keeps the underlying TCP connection alive as well. This is OpenSSH's own default, set explicitly so the setting is the same on every machine.

## Connection multiplexing, for forges only

```
Host github.com gitlab.com bitbucket.org
    ControlMaster auto
    ControlPath ~/.ssh/cm-%C
    ControlPersist 10m
```

**What it does.** The first connection to the host opens a master connection and a socket file under `~/.ssh/`. Later connections within ten minutes of the last use share that master. They skip the network handshake and authentication, so repeated `git fetch` and `git push` run quickly.

**What it costs.** While the master is open, any process running as your user can open new sessions to that host over the socket without authenticating again. That bypasses a FIDO2 touch, an `ssh-add -c` confirmation prompt and a bastion's MFA. The window is the time the master stays open, ten minutes after the last use.

**Why only the forges.** For GitHub, GitLab and Bitbucket, the speed matters most, because git opens many short connections. For any other host, the protections above matter more than the speed, so multiplexing is not turned on.

**Deploy-key aliases never multiplex.** The aliases workbench-core creates for private modules, `workbench-<module>`, are set to no multiplexing:

```
Host workbench-*
    ControlMaster no
    ControlPersist no
    ControlPath none
```

### Turning it on for another host

Add a block to a file in `~/.ssh/config.d/`:

```
Host myhost
    ControlMaster auto
    ControlPath ~/.ssh/cm-%C
    ControlPersist 10m
```

The trade-off is faster repeated connections against that ten-minute window.

### Turning it off for a forge

```
Host github.com
    ControlMaster no
    ControlPath none
```

To close a master that is already open:

```sh
ssh -O exit github.com
```

## Overriding any default

Set the keyword earlier. A `Host` block in a `config.d` file loads first, so it wins:

```
Host legacy.acme.example
    HostKeyAlgorithms +ssh-rsa
    PubkeyAcceptedAlgorithms +ssh-rsa
```

A leading `+` adds to OpenSSH's own list. It does not extend the module's list, because the module's value is ignored for that host once yours is set.

To change one setting for every host, use `Host *` in your own file:

```
Host *
    ServerAliveInterval 30
```

## Files and undoing it

The defaults live in the module's own copy of `00-defaults.conf`, which `~/.ssh/config` includes. To stop using them, run `wb files policy ssh ssh_config skip`. See [How it works](how-it-works.md#files-and-undoing-it).

## Related

- [How it works](how-it-works.md)
- [Host keys](host-keys.md)
- [SSH agents](agents.md): `ForwardAgent` and agent routing are different things, and this page covers the second.
