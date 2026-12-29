# Personal SSH keys on macOS

Use these tasks for interactive access to your own servers. Run them from the
dotfiles checkout. They use Python 3.9+ and the Homebrew OpenSSH binaries.
Bootstrap and sync never enroll keys.

## Check this Mac

```sh
mise run ssh:doctor
```

The doctor checks Homebrew OpenSSH 10.6 or newer, Ed25519 security key
support and both hybrid key exchanges used here. A missing installation
can be fixed with `mise run install:brew`, which runs the full Mac Brewfile.

It also fails when Homebrew lists `openssh` as outdated, so a security fix
doesn't wait for the next time you happen to upgrade. Run
`brew upgrade openssh`. The check reads Homebrew's last-fetched index and
doesn't refresh it, so run `brew update` first for the newest answer.

It checks ownership and permissions on `~/.ssh`, the main config and local
handles with matching public filenames. It flags a direct `UseKeychain`
without a preceding `IgnoreUnknown UseKeychain`. This is a text check.
Review includes and conditional blocks yourself. It never executes SSH
config directives, reads private key contents, contacts hosts or uses a token.
See [Homebrew SSH compatibility](tools.md) before changing config.

An absent homelab key is normal. A partial pair, duplicate public keys, an unfinished enrollment
or a permissions problem returns a nonzero status. For an owned directory
with mode 755, enrollment offers to change only the directory to 700.
You can also inspect the path and run `chmod 700 ~/.ssh` yourself.

## Enroll a new key

If you already have a resident credential for the destination, recover it
instead. Use the server project's recovery procedure for existing Studio keys.
Keep separate credentials for noninteractive deployments.

Insert only the daily YubiKey. Use a FIDO2 key with a PIN and Ed25519 support.

```sh
mise run ssh:enroll daily
```

Enter the YubiKey PIN and touch when asked. At the **local passphrase**
prompts, press Return twice to skip it, or enter a passphrase twice to
encrypt this Mac's copy of the handle. OpenSSH handles both prompts.
The hardware holds the signing secret. A resident handle can be downloaded
again from the device. Keep software-only private keys passphrase-protected.

Unplug the daily key and insert the separate spare before running the second
command. The task cannot distinguish two physical devices.

```sh
mise run ssh:enroll spare
mise run ssh:doctor
```

Omit the role to choose at the terminal. Each enrollment uses
`ed25519-sk`, `resident`, `verify-required`, default touch and 64 passphrase
derivation rounds. A random suffix gives the credential its own application
name. Record both public fingerprints privately. The doctor reads fingerprints
from the public files. Only a real login proves the corresponding device works.

| Role | Local handle | Public key to authorize |
| --- | --- | --- |
| Daily | `~/.ssh/homelab-daily` | `~/.ssh/homelab-daily.pub` |
| Spare | `~/.ssh/homelab-spare` | `~/.ssh/homelab-spare.pub` |

Only share the public files. Neither command edits SSH configuration, loads
keys into an agent or authorizes server access. On the server, require user
verification with the `verify-required` option on each security key entry in
`authorized_keys`. Keep an existing session open and test both
keys before retiring older access. For example, after verifying the host key
and authorizing the new public key, substitute your own destination below.

```sh
"$(brew --prefix openssh)/bin/ssh" -o IdentitiesOnly=yes -o IdentityAgent=none \
  -o KexAlgorithms=mlkem768x25519-sha256,sntrup761x25519-sha512 \
  -i ~/.ssh/homelab-daily user@host
```

The security key authenticates you. The hybrid exchange protects recorded
session traffic. This command requires a compatible server. Checking the
client's supported algorithms alone cannot confirm negotiation.

## Interrupted enrollment

If a previous version stopped with “A passphrase-protected OpenSSH handle
is required”, keep the staged files. The credential may already exist on
the YubiKey. Run only the commands for the affected roles.

```sh
mise run ssh:resume daily
mise run ssh:resume spare
mise run ssh:doctor
```

Resume checks the existing pair in `~/.ssh/.enroll-homelab-<role>` with
`ssh-keygen -y`. It may ask for an existing local passphrase. No hardware,
PIN or new credential is needed. Review the fingerprint and confirm to
install the files in `~/.ssh` unchanged. Declining leaves both files staged.
Treat handles as sensitive even when protected by a passphrase.

Enrollment and resume both refuse to replace either destination. If the
staging directory is incomplete or contains unexpected files, inspect it
and check the device before trying anything else. Avoid re-enrolling.

For a lost local handle, run the Homebrew `ssh-keygen -K` in a fresh,
private directory outside any checkout with only the relevant key inserted.
It can download multiple resident credentials. Compare the recovered public
fingerprint against your trusted record before installing the matching pair.
Keep all private material outside Git.

[OpenSSH security key options](https://man.openbsd.org/ssh-keygen.1#FIDO_AUTHENTICATOR)
and [hybrid key exchange](https://www.openssh.org/pq.html) describe these mechanisms.
