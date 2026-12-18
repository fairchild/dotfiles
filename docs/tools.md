# Tools: tiers, sources, and the vetting record

Every command-line tool comes from mise unless mise has no way to install it
from a verifiable artifact. Homebrew holds the rest, from its core formulae and
casks only. This page records where each tool comes from and why it sits in its
tier, so installing something months from now takes no new research.

## Tiers

| Tier | Installed | Where | Examples |
|---|---|---|---|
| 1 | by bootstrap, every machine | `[tools]` in `home/.config/mise/conf.d/dotfiles.toml` | gh, jq, ripgrep, fzf, starship, uv |
| 2 | by bootstrap, macOS only | `home/Brewfile` | bash, coreutils, fonts |
| 3 | on first use | `lazy = true` entries in the toolset; `home/Brewfile.on-demand` | ffmpeg, node, tart, orbstack |
| Out | never | this page, with the reason | shadowenv, fastlane |

Run a tier 3 command such as `yazi` normally. The first call installs the
public version and any declared dependencies with `mise install --locked`.
A missing lock entry fails the command. Later calls reuse the installation.
For a trip offline, run `mise run install:tools -- --include-lazy` first.

A tier 3 Homebrew package is installed with `mise run ondemand:brew <name>`,
which refuses any name that is not listed in `home/Brewfile.on-demand`.

## Supply-chain settings

The toolset's `[settings]` apply to every global tool:

- `lockfile = true`: `home/.config/mise/mise.lock` records each tool's exact
  version, download URL, and SHA-256 for macOS and Linux on both arm64 and x64. `locked_require_checksum = true` refuses an install whose lockfile entry
  has no checksum.
- `minimum_release_age = "7d"`: a release has to be a week old before
  resolution can choose it (mise's default is 24 hours). The pinned mise binary
  in `install/pins.toml` follows the same rule, and so does the bumper workflow.
- `disable_backends = ["asdf", "vfox"]`: no plugin backends, which run
  arbitrary plugin code at install time.
- `paranoid = ["plugins", "provenance"]`: mise refuses plugin-based installs and
  verifies the provenance a release publishes (for example GitHub artifact
  attestations) when locking and installing.

Package-registry backends (`npm:`, `pypi:`) lock the version and resolve the
dependency graph into `home/.config/mise/locks/`, but the registry tarball has
no per-platform checksum in the lockfile. Prefer an `aqua:` or `github:` source
when one exists.

## Changing the toolset

1. Edit `home/.config/mise/conf.d/dotfiles.toml`. Ask for a major version for
   stable tools (`"16"`) and a minor version for 0.x tools (`"0.75"`).
2. `mise run tools:lock` resolves and writes the lockfile. It needs network, and
   a signed-in gh avoids GitHub's anonymous rate limit of 60 requests an hour.
   A full relock also moves the conda dependencies of tools like ffmpeg to
   newer builds, so after adding one tool, lock only that tool:
   `./scripts/lock-tools.sh --add <tool>`. To move one tool to the newest
   release its request allows: `./scripts/lock-tools.sh --bump <tool>`.
3. `mise run tools:check` (also part of `mise run check:ci`) fails when the
   lockfile no longer matches the toolset.
4. Run `mise run sync` or `mise run install:tools` on each machine to install
   tier 1 and refresh command links. Reopen the shell after migrating.

## What runs when I type a command?

Project tools come first, followed by private choices in
`~/.config/mise/config.toml` (written by `mise use -g`). The managed commands
are the fallback. For example, a project can select Node 24 and a private
configuration can select Node 22. A machine with neither uses the public
Node 26 lock. Use `mise which node` to see which command won.

`install:tools` links `~/.config/mise/conf.d/dotfiles.toml` to a generated
fragment. It preserves the public settings and registers one local `path:`
tool named `go:github.com/fairchild/dotfiles`. The `go:` backend records a local
path without resolving a remote release during a private relock. No Go compiler
is needed. The [launcher](../scripts/managed-tool.sh) checks for a missing private or
project selection before running a daily tool or installing a lazy tool.
This keeps normal mise activation, shims and `mise x` available. The public
tools appear as one entry in `mise ls`. To inspect their individual versions
from the dotfiles checkout, run

```sh
MISE_CONFIG_DIR="$PWD/home/.config/mise" \
MISE_DATA_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/dotfiles/mise/data" \
  mise ls --global
```

Each managed install reads the checkout's config and lock from a neutral
directory and uses its own data and shims under
`$XDG_DATA_HOME/dotfiles/mise` (default `~/.local/share/dotfiles/mise`).
The launcher restores the caller's environment and working directory
before running the command. Leave `MISE_LOCKED` unset in the shell so
projects and private tools retain their own policy.

Upgrades replace the old dotfiles link and leave any global `mise.lock`,
`locks/` and existing private installs in place. The first upgrade can
download tools again. A hand-written file where the link goes is backed up
in the migration backup directory.

## Vetting record

### Replaced third-party Homebrew taps

None of the former taps are needed. Each tool now comes from the upstream
GitHub release through mise, or from a core formula or cask.

| Tool | Former tap | Now | Source and verification | Notes |
|---|---|---|---|---|
| perplexity-mcp | alcova-ai/tap | `github:Alcova-AI/perplexity-mcp`, lazy | GitHub release with `checksums.txt` | Last release v0.2.6, March 2025: stale. Prefer a hosted MCP if one is needed again. |
| summarize | alcova-ai/tap (now in core) | `npm:@steipete/summarize`, lazy | npm; version locked, dependency graph in `locks/` | Needs ffmpeg and node, both lazy tier 3 tools |
| ant (Anthropic CLI) | anthropics/tap | `github:anthropics/anthropic-cli`, lazy | GitHub release with `checksums.txt` | The registry short name `ant` is Apache Ant through vfox, which is disabled; use the full `github:` id. |
| axe | cameroncooke/axe | `github:cameroncooke/AXe`, lazy, macOS | Universal macOS archive; no checksum sidecar, so the lockfile checksum is the only pin | iOS Simulator accessibility automation |
| tart | cirruslabs/cli | `tart` (registry, `aqua:openai/tart`), lazy, macOS | GitHub release | Repository moved from cirruslabs to openai |
| lazydocker | jesseduffield/lazydocker | `lazydocker` (registry), lazy | GitHub release | |
| turso | tursodatabase/tap, libsql/sqld | `turso` (registry), lazy | GitHub release | The sqld tap is obsolete |
| osxphotos | rhettbull/osxphotos | `pypi:osxphotos`, lazy, macOS | PyPI; version locked | |
| sag | steipete/tap | `github:steipete/sag`, lazy | GitHub release with `SHA256SUMS` | |
| codexbar | steipete/tap | `cask "codexbar"`, on demand | Homebrew core cask | |
| graphite | withgraphite/tap | `graphite` (registry), lazy | GitHub release | |

### Command-line tools moved from Homebrew to mise

Tier 1: gh, jq, ripgrep, fd, fzf, zoxide, starship, uv, gitleaks, tmux,
watchexec.

Tier 3, lazy: node, trufflehog, git-filter-repo, ffmpeg, imagemagick, poppler,
resvg, exiftool, 7zip, yazi, caddy, cloudflared, duckdb, swiftformat,
xcbeautify, xcodegen, tart, lazydocker, graphite, mask, zig,
markdownlint-cli, rich-cli, osxphotos.

Gotchas found while vetting:

- mask and resvg publish no Linux arm64 build; they install on macOS and Linux
  x64 only.
- mise's `coreutils` is uutils, not GNU coreutils, so GNU coreutils stays in the
  Brewfile.
- mise itself is not installed by Homebrew. `install.sh` places the pinned,
  checksum-verified binary in `~/.local/bin`, and a second copy would shadow it.
- mise runs `github.credential_command` with its shims off `PATH`, so a bare
  `gh auth token` fails with `gh: command not found` and mise silently falls
  back to anonymous requests. The command resolves gh with `mise which gh`.
  `mise token github` shows which token source mise uses.

### Homebrew only

| Package | Tier | Why not mise |
|---|---|---|
| bash, coreutils, entr, tree, wget, terminal-notifier | 2 | No verifiable release artifact in the mise registry, or macOS-specific |
| openssh | 2 | No mise backend. Homebrew's build is newer than Apple's and links libfido2 for FIDO2 security keys |
| font-hack-nerd-font, font-symbols-only-nerd-font | 2 | Fonts |
| iperf3, mtr, nmap, graphviz, cliclick, pwgen | 3 | No mise backend; used occasionally |
| orbstack, swiftbar, codexbar, ngrok | 3 | GUI apps |

Homebrew's `ssh` comes before `/usr/bin/ssh` on `PATH`. It doesn't know Apple's
`UseKeychain` option or `ssh-add --apple-use-keychain`, and an unknown option in
`~/.ssh/config` is a hard error. Put `IgnoreUnknown UseKeychain` above any
`UseKeychain` line, or keep keys in the 1Password SSH agent instead of the
Keychain. `/usr/bin/ssh` is still there when only Apple's build will do.

### Out

| Tool | Reason |
|---|---|
| shadowenv | Replaced by mise `[env]` |
| git-secrets | Replaced by gitleaks (tier 1) |
| openssl@3, libyaml, pkgconf, zlib | Build libraries; Homebrew pulls them in as dependencies when needed |
| swift-format | Ships with Xcode |
| fastlane | Install per project, with that project's Ruby and Gemfile.lock |
| mise (formula) | See above |
| container-use | Dropped; was from the dagger/tap tap |
| gemini-cli | Dropped |

## Homebrew itself

On macOS, `install:brew` installs Homebrew when it is missing, from the
`Homebrew.pkg` on Homebrew's GitHub releases rather than the piped install
script. The `[homebrew]` table in `install/pins.toml` pins the version and
SHA-256, plus the team ID of the Developer ID Installer certificate that signs
it. Before anything runs as root, the package must match the pinned SHA-256,
be signed by a Developer ID certificate from that team, be notarized, and pass
Gatekeeper. Only then does `sudo installer` run, asking for your password once.
mise and its tools are already installed by then.

The package is signed by Patrick Linnane, a Homebrew maintainer (`p-linnane`
on GitHub), under team `927JGANW46`. It adds nothing to `PATH`, so
`home/zsh/50-tools.zsh` runs `brew shellenv` ahead of `~/.local/bin` and mise,
and mise's tools take precedence over formulae of the same name.

`mise run brew:pin` moves the pin to the newest release at least 7 days old.
It requires the download to match GitHub's asset digest, to be notarized, and to
be signed by the pinned team. A new signing team is a hard stop: confirm it out
of band, then change `team_id` in a reviewed commit. The pin only sets the
version a fresh machine starts from. After that, Homebrew updates itself.

When the run has no terminal and no cached sudo, `install:brew` skips the
install and says how to finish it. On Linux it prints a pointer to Homebrew's
own instructions. Either way bootstrap continues, unless
`DOTFILES_REQUIRE_BREW=1` makes a missing Homebrew fail it.

When gh is signed in, `install:brew` and `ondemand:brew` set
`HOMEBREW_VERIFY_ATTESTATIONS=1`, so Homebrew checks each bottle's build
attestation before installing it.
