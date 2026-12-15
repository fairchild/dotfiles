# Setting up a new Mac

This is the whole run, in order, for a Mac I code on. Most of it is one
command. The rest needs a person at the keyboard: a password, a sign-in or a
choice. Those steps are marked **(you)**, and each says why it stays manual.

Done means `mise run doctor` is clean, `claude` starts with my settings and
skills, and `gh` is signed in. A Mac that stays on all day, such as a Mac
Studio that other machines reach, also passes `mise run macos:check`.

The order matters in two places. Git doesn't run until the Xcode license is
accepted. And the shared skills link from `~/.claude/skills`, so if dotclaude
arrives after dotfiles, step 5 reruns `mise run install:skills`.

## 0. macOS (you)

1. Update macOS. Sign in with an Apple ID if this Mac uses the App Store.
2. Turn on FileVault (System Settings → Privacy & Security). After a restart,
   someone has to unlock the disk at the Mac before anything else runs.
   Remember that for a Mac you plan to reach remotely.
3. Install the Command Line Tools, and accept the Xcode license if you
   installed full Xcode. Git refuses to run until you do.

   ```sh
   xcode-select --install
   sudo xcodebuild -license        # only with full Xcode
   ```

## 1. Apps installed by hand (you)

None of these is in the Brewfile. Each one asks for a sign-in or a system
permission, so install them yourself from the vendor or the App Store.

| App | Why it comes first |
|---|---|
| 1Password | Every later sign-in, and the SSH agent if you use it for signing. |
| Tailscale | Reaching my other machines. Sign in, then put its CLI on PATH (below). |
| Claude | The desktop app. Claude Code itself comes in step 4. |
| Xcode | Only for building Apple apps. The Command Line Tools are enough otherwise. |

The macOS Tailscale app keeps its CLI inside the app bundle. Link it once
`~/.local/bin` exists (after step 2):

```sh
ln -s /Applications/Tailscale.app/Contents/MacOS/Tailscale ~/.local/bin/tailscale
tailscale version
```

My own apps go on after that, when I want them: Chrome, ChatGPT, Zed,
VoiceInk, TestFlight and the rest. Nothing else in this setup depends on them.

## 2. dotfiles

```sh
curl -fsSL https://raw.githubusercontent.com/fairchild/dotfiles/master/install.sh | sh
```

This installs a verified mise, then the shell, Git, the global toolset and the
shared agent assets. On a Mac without Homebrew it installs Homebrew from its
pinned, signed package, asking for your password once, then the short
Brewfile. [tools.md](tools.md) lists what comes from where.

Open a new terminal so the shell picks up mise and `~/.local/bin`.

## 3. GitHub and Git identity (you)

```sh
gh auth login --hostname github.com --git-protocol https --web
mise run install:tools          # again, now with your token for GitHub downloads
```

Then replace the placeholder name and email in `~/.gitconfig.local`. That file
is private to the machine. Commit signing, if you want it, goes there too;
[`home/.gitconfig.local.example`](../home/.gitconfig.local.example) has a
commented 1Password block to fill in.

## 4. Claude Code and dotclaude

`~/.claude` is a git clone of dotclaude on `main`. A second clone at
`~/code/dotclaude` is where I change it.

```sh
git clone https://github.com/fairchild/dotclaude ~/code/dotclaude
git clone --branch main --single-branch https://github.com/fairchild/dotclaude ~/.claude
bash ~/code/dotclaude/setup.sh
~/.claude/skills/claude-as/scripts/claude-as --install
```

Claude Code itself is already installed: `install:tools` put the pinned
`claude` on `PATH` in step 2 ([tools.md](tools.md#claude-code)). Clone before
running it, because Claude Code writes into `~/.claude` on its first run. If
Claude Code has already run on this Mac, `~/.claude` exists and isn't a clone,
so the second `git clone` fails. Skip it:
`setup.sh` moves the old directory to a backup and puts a clone in its place.
The sessions, history and memory inside go with the backup. That's your call
(you), and it can't happen while a `claude` process is running.

Sign in to Claude Code (you): `claude auth login`.

## 5. Check

```sh
cd ~/.config/dotfiles
mise run install:skills         # links dotclaude's skills, now that ~/.claude exists
mise run doctor
```

Fix what doctor reports until it is clean.

## 6. SSH keys (you)

Hardware keys need the key in your hand and a PIN. Follow
[ssh.md](ssh.md): `mise run ssh:doctor`, then `mise run ssh:enroll daily` and
`spare` if this Mac reaches my servers.

## 7. An always-on desktop (optional)

A Mac that stays on for other machines to reach shouldn't sleep, should come
back after a power cut, should keep its firewall on, and should install
security fixes without waiting for you. Laptops keep Apple's defaults, and
the script refuses a Mac with a battery.

```sh
mise run macos:check            # reports each setting; changes nothing
mise run macos:apply            # sets what differs; asks for your password once
```

| Setting | Value | Why |
|---|---|---|
| sleep, disksleep | 0 | Stays reachable. |
| displaysleep | 15 | The screen still turns off. |
| womp, tcpkeepalive | 1 | Wakes for network access and keeps connections. |
| autorestart | 1 | Boots after a power cut. FileVault then waits for an unlock at the Mac. |
| powernap | 0 | Not needed on a Mac that never sleeps. |
| Firewall, stealth mode | on | Signed Apple services and signed apps still accept connections. |
| AirPlay Receiver | off | Frees ports 5000 and 7000 for development servers. |
| Updates | security fixes automatic, macOS upgrades manual | An upgrade restarts the Mac. You choose when. |

To undo one, set the old value `macos:check` printed before the change, for
example `sudo pmset -a sleep 1`.

Two settings stay out of the script. A name is one command, and it renames the
Mac on the local network:

```sh
sudo scutil --set ComputerName <name>
sudo scutil --set LocalHostName <name>
sudo scutil --set HostName <name>
```

Remote Login (SSH) is also left alone. Who may log in, from where and with
which key belongs to whatever manages the Mac's access, not to dotfiles.

## 8. Joining my servers

A Mac that deploys to or is managed by my servers continues in that private
repository's machine setup. Secrets (vault passwords, cloud credentials,
backup keys) never travel with dotfiles. Each one comes from the password
manager onto the machine that needs it.

## What stays manual, and why

| Step | Why it isn't scripted |
|---|---|
| Xcode license, FileVault | Apple requires a person and an admin password. |
| 1Password, Tailscale, Claude, other apps | Each needs a sign-in or a system permission prompt. |
| `gh`, Claude Code and Tailscale sign-ins | Interactive browser flows. Tokens stay on the machine. |
| Git identity and signing | Private. `~/.gitconfig.local` is never tracked. |
| Adopting an existing `~/.claude` | It holds this Mac's sessions and memory. |
| Hardware SSH keys | Need the physical key and its PIN. |
| Hostname, Remote Login | A choice about this Mac's role, not a default. |
