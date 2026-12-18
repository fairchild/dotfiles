# dotfiles

Public source for Michael's shell, Git, Homebrew, and shared agent configuration, plus the conventions used by [dotclaude](https://github.com/fairchild/dotclaude) and two private configuration repositories, for Pi and for Cursor.

The repository is deliberately public so useful configuration and agent patterns can be copied, forked, and reused in open-source-only environments. Machine-local identity, secrets, generated runtime, logs, and caches do not belong in the tracked source.

The canonical checkout lives at `~/.config/dotfiles/`. A symlink at `~/code/dotfiles` is optional local convenience.

## Install

> [!WARNING]
> This command installs Michael's opinionated shell, Git, agent, and package
> configuration. It is intended for his machines and for reviewed forks, not
> as a generic dotfiles installer. Review `home/.config/mise/conf.d/dotfiles.toml`,
> `home/Brewfile`, `.mise.toml`, and the install scripts before running it on another machine.

```sh
curl -fsSL https://raw.githubusercontent.com/fairchild/dotfiles/master/install.sh | sh
```

The installer detects the operating system and architecture, clones this repository, reads the mise version and SHA-256 checksums pinned in that checkout's [`install/pins.toml`](install/pins.toml), installs the verified mise binary, and runs `mise run bootstrap`.

Bootstrap and first use both install managed command-line tools from the committed mise lock. Project and private tools keep their own versions and lockfiles. Homebrew holds only a short macOS remainder, and no third-party taps are used. On a fresh Mac, bootstrap installs Homebrew from its pinned, signed and notarized package, asking for your password once. [`docs/tools.md`](docs/tools.md) explains the tiers.

Bootstrap supports macOS and Linux on x86-64 and arm64. A Mac keeps `~/.claude` as a git clone of dotclaude. Codespaces and cloud VMs install Claude Code and layer dotclaude's [cloud bundle](https://github.com/fairchild/dotclaude/blob/main/scripts/cloud-bootstrap.sh) onto `~/.claude`. The bundle needs `jq`, merges `settings.json`, keeps other files, and replaces `CLAUDE.md` and `mods/`.

The cloud installer uses the latest Claude Code and dotclaude releases. If the default bundle download fails, it tries once to build the same archive layout from the current `fairchild/dotclaude` main branch using a temporary shallow clone. The installer records the source revision in `~/.claude/cloud-bootstrap.status`. This revision can be newer than the published release. The temporary clone is removed on exit.

Forks can set `DOTFILES_CLAUDE_INSTALLER_URL`, `DOTFILES_DOTCLAUDE_BOOTSTRAP_URL` or `DOTCLAUDE_BUNDLE_URL`. A custom dotclaude script or bundle disables the Git fallback. Other failures, including unpack or settings errors, keep the existing warning and doctor checks. Forking and adapting the personal package lists is expected.

## Shipped commands

The current interface is mise plus small scripts. Setting up a new Mac, in order, is [docs/new-mac.md](docs/new-mac.md). See [personal SSH setup](docs/ssh.md) for hardware keys.

```sh
mise run bootstrap         # install shell, Git, agent, and package configuration
mise run doctor            # inspect the current installation without repairing it
mise run sync              # fast-forward source, rematerialize runtime, run doctor
mise run install:zsh
mise run install:git
mise run install:tools       # install tier 1 and activate locked on-demand commands
mise run install:agents
mise run install:skills
mise run install:brew        # Homebrew from its pinned signed .pkg, then the tier 2 remainder
mise run ssh:doctor          # inspect local SSH readiness without changing files
mise run ssh:enroll          # interactively enroll a daily or spare homelab key
mise run ssh:resume          # finish a staged enrollment without creating a new credential
mise run macos:check        # always-on desktop Mac: report power, firewall, AirPlay, update settings
mise run macos:apply        # set the ones that differ (asks for your password once)
mise run brew:pin            # move the Homebrew .pkg pin to the newest release at least 7 days old
mise run ondemand:brew       # list vetted on-demand Homebrew packages; add a name to install one
mise run tools:lock          # refresh the global toolset lockfile
mise run tools:check         # fail when the lockfile is behind the toolset (offline)
mise run install:claude     # codespace and cloud-vm: Claude Code and the dotclaude bundle
mise run check:public      # verify public entrypoints and a fixture bootstrap
mise run check:safety      # reject secrets, private runtime, and unsafe vendoring
mise run check:completeness # reject omitted entrypoints and broken local references
mise run test:safety       # exercise positive and negative safety fixtures
mise run check:ci          # reproduce deterministic pull-request checks
```

The broader `dotfiles`/`dotty` CLI described in earlier plans has not shipped. A smaller future orchestration surface is tracked in [#2](https://github.com/fairchild/dotfiles/issues/2); it is not required for the current release.

## Architecture

Git source is reviewed, mise tasks materialize runtime, and `doctor` checks the
result without repairing it:

| Layer | Public source | Runtime | Authority |
|---|---|---|---|
| Shell and Git base | `home/` | selected files under `$HOME` | Git for the base; `*.local` files for private overrides |
| Global tools | `home/.config/mise/` toolset and lockfile | `~/.config/mise/conf.d/` link to the managed fallback | Git; `mise use -g` writes private `config.toml` |
| Skills I author | [dotclaude](https://github.com/fairchild/dotclaude) `skills/`, a clone at `~/.claude` on a Mac and its cloud release bundle on a codespace or cloud VM | links under `~/.agents/skills/` | dotclaude Git |
| Shared agent assets | `agents/shared/prompts` and `scripts` | links under `~/.agents/` | Git |
| Third-party skills | lock and patches under `agents/shared/` | managed directories under `~/.agents/skills/` | immutable provenance plus installer |
| Machine-local state | examples only | identity, secrets, logs, caches, generated state | local machine or owning application |

Generated runtime stays outside the public checkout. Unknown collisions are
backed up before replacement, and mutable tools never write through links into
tracked source.

| Question | Reference |
|---|---|
| What owns a path? | [`docs/source-runtime-contract.md`](docs/source-runtime-contract.md) |
| What may be published? | [`docs/public-safety.md`](docs/public-safety.md) |
| Why is a file omitted? | [`docs/repository-completeness.md`](docs/repository-completeness.md) |
| How does update and recovery work? | [`docs/sync.md`](docs/sync.md) |
| How are PR checks reproduced? | [`docs/ci.md`](docs/ci.md) |
| Where does a tool come from? | [`docs/tools.md`](docs/tools.md) |
| How do I set up a new Mac? | [`docs/new-mac.md`](docs/new-mac.md) |

## Participants

| Repository | Role | Runtime path |
|---|---|---|
| [dotclaude](https://github.com/fairchild/dotclaude) | Claude Code configuration | `~/.claude` |
| Pi configuration (private) | Pi agent configuration | `~/.pi/agent` |
| Cursor configuration (private) | Cursor configuration | `~/.cursor` |
| dotfiles | Shell, Git, Homebrew, and shared agent sources | selected paths under `$HOME` |

Cross-repository health aggregation remains future work. GitHub Issues records
the executable backlog; [`ROADMAP.md`](ROADMAP.md) explains the current order.

## Layout

```text
home/                 public base configuration, global mise toolset, Brewfiles
agents/shared/        third-party skill lock, patches, prompts, helper scripts
scripts/              deterministic install, restore, doctor, and check scripts
install.sh            POSIX bootstrap entrypoint
install/pins.toml     pinned mise version, signing key, and platform checksums
docs/policy.md        current invariants and conventions
legacy/               preserved pre-umbrella configuration
```

## Lineage

This repository started as a fork of [mathiasbynens/dotfiles](https://github.com/mathiasbynens/dotfiles). The original configuration remains under [`legacy/`](legacy/), with upstream credit in [`legacy/README.original.md`](legacy/README.original.md).
