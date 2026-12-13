#!/usr/bin/env bash
#MISE description="Cross-check installed state against repo expectations"
set -u

DOTFILES_DIR="${DOTFILES_DIR:-$HOME/.config/dotfiles}"
MODE="${1:-all}"
worst=0   # 0=OK, 1=WARN, 2=FAIL

case "$MODE" in
    all|--core) ;;
    *) echo "usage: $0 [--core]" >&2; exit 2 ;;
esac

ok()   { printf '\033[32mOK\033[0m:   %s\n' "$*"; }
warn() { printf '\033[33mWARN\033[0m: %s\n' "$*"; worst=$(( worst > 1 ? worst : 1 )); }
fail() { printf '\033[31mFAIL\033[0m: %s\n' "$*"; worst=2; }

realpath_py() {
    python3 - "$1" <<'PY'
import os, sys
print(os.path.realpath(os.path.expanduser(sys.argv[1])))
PY
}

# --- ~/.zshrc symlink ---
expected_zshrc="$DOTFILES_DIR/home/.zshrc"
if [[ -L "$HOME/.zshrc" ]] \
	&& [[ "$(realpath_py "$HOME/.zshrc")" == "$(realpath_py "$expected_zshrc")" ]]; then
    ok "$HOME/.zshrc -> $expected_zshrc"
else
    warn "$HOME/.zshrc is not a symlink to the repo (run \`mise run install:zsh\`)"
fi

# Installers that append to ~/.zshrc write through the symlink into public source.
if git -C "$DOTFILES_DIR" diff --quiet -- home/.zshrc \
    && git -C "$DOTFILES_DIR" diff --cached --quiet -- home/.zshrc; then
    ok "public zsh composer has no local write-through changes"
else
    warn "home/.zshrc changed locally (installer append?); fold it into home/zsh/ or ~/.zshrc.local"
fi

# --- private ~/.gitconfig loader ---
expected_gitconfig="$DOTFILES_DIR/home/.gitconfig"
if [[ -f "$HOME/.gitconfig" && ! -L "$HOME/.gitconfig" ]]; then
    ok "$HOME/.gitconfig is a private mutable loader"
else
    fail "$HOME/.gitconfig is missing or linked into public source (run \`mise run install:git\`)"
fi

expected_gitconfig="$(realpath_py "$expected_gitconfig")"
public_include_count="$(git config --file "$HOME/.gitconfig" --get-all include.path 2>/dev/null \
	| while IFS= read -r include_path; do realpath_py "$include_path"; done \
	| grep -Fxc "$expected_gitconfig" || true)"
local_include_count="$(git config --file "$HOME/.gitconfig" --get-all include.path 2>/dev/null | grep -Fxc "$HOME/.gitconfig.local" || true)"
if [[ "$public_include_count" == "1" && "$local_include_count" == "1" ]]; then
    ok "private Git loader includes public base and local overlay exactly once"
else
    fail "private Git loader include topology is incomplete or duplicated"
fi

if git -C "$DOTFILES_DIR" diff --quiet -- home/.gitconfig \
    && git -C "$DOTFILES_DIR" diff --cached --quiet -- home/.gitconfig; then
    ok "public Git base has no local write-through changes"
else
    fail "public Git base changed locally; inspect before publishing"
fi

# --- generated agent runtime ---
expected_agents="$HOME/.agents"
if [[ -d "$expected_agents" && ! -L "$expected_agents" ]]; then
    ok "$HOME/.agents is a real generated runtime directory"
else
    warn "$HOME/.agents is not a real generated runtime directory (run \`mise run install:agents\`)"
fi

for public_asset in prompts scripts; do
    expected_source="$DOTFILES_DIR/agents/shared/$public_asset"
    runtime_asset="$expected_agents/$public_asset"
    if [[ -L "$runtime_asset" ]] && [[ "$(realpath_py "$runtime_asset")" == "$(realpath_py "$expected_source")" ]]; then
        ok "$HOME/.agents/$public_asset links to public source"
    else
        warn "$HOME/.agents/$public_asset is not linked to public source"
    fi
done

if [[ -d "$expected_agents/skills" && ! -L "$expected_agents/skills" ]]; then
    skills_real="$(realpath_py "$expected_agents/skills")"
    dotfiles_real="$(realpath_py "$DOTFILES_DIR")"
    case "$skills_real" in
        "$dotfiles_real"/*) fail "generated skill runtime is inside the public checkout: $skills_real" ;;
        *) ok "generated skill runtime is outside the public checkout" ;;
    esac
else
    warn "$HOME/.agents/skills is not a real generated runtime directory"
fi

for legacy_runtime in "$DOTFILES_DIR/agents/shared/skills" "$DOTFILES_DIR/agents/shared/runtime-backups" "$DOTFILES_DIR/agents/shared/first-party-skills"; do
    if [[ -e "$legacy_runtime" || -L "$legacy_runtime" ]]; then
        warn "retired runtime path remains inside checkout; move it out: $legacy_runtime"
    fi
done

for local_overlay in "$HOME/.zshrc.local" "$HOME/.gitconfig.local"; do
    if [[ -f "$local_overlay" && ! -L "$local_overlay" ]]; then
        ok "$local_overlay is private local state"
    else
        warn "$local_overlay is missing or linked; private overlays must be real local files"
    fi
done

# --- pi shared skills topology ---
expected_pi_skills="$HOME/.agents/skills"
if [[ -L "$HOME/.pi/agent/skills" ]] && [[ "$(readlink "$HOME/.pi/agent/skills")" == "$expected_pi_skills" ]]; then
    ok "$HOME/.pi/agent/skills -> $HOME/.agents/skills"
else
    warn "$HOME/.pi/agent/skills is not a symlink to $HOME/.agents/skills (run \`mise run install:agents\`)"
fi

# --- Claude Code and dotclaude on codespace and cloud-vm ---
if [[ "$(uname)" != "Darwin" ]]; then
	if PATH="$HOME/.local/bin:$PATH" command -v claude &>/dev/null; then
		ok "found Claude Code"
	else
		warn "Claude Code not installed (run \`mise run install:claude\`)"
	fi
	claude_status="$(cat "$HOME/.claude/cloud-bootstrap.status" 2>/dev/null || true)"
	read -r _ claude_result _ <<< "$claude_status"
	if [[ -e "$HOME/.claude/.git" ]]; then
		ok "$HOME/.claude is a dotclaude clone"
	elif [[ "$claude_result" == "ok" ]]; then
		ok "dotclaude cloud bundle installed: ${claude_status#* }"
	else
		warn "no dotclaude in $HOME/.claude (run \`mise run install:claude\`)${claude_status:+: ${claude_status#* }}"
	fi
fi

# --- materialized shared skill inventory ---
dotclaude_skills="${DOTFILES_DOTCLAUDE_SKILLS:-$HOME/.claude/skills}"
if [[ "$MODE" != "--core" && ! -d "$dotclaude_skills" ]]; then
    warn "no dotclaude skills at $dotclaude_skills; clone fairchild/dotclaude to ~/.claude"
fi
restore_check=--check
restore_description="dotclaude skills and third-party lock"
if [[ "${DOTFILES_SKIP_THIRD_PARTY_SKILLS:-0}" == "1" ]]; then
	restore_check=--check-first-party
	restore_description="dotclaude skills (third-party restore intentionally skipped)"
fi
if "$DOTFILES_DIR/scripts/restore-shared-skills.sh" "$restore_check" >/dev/null 2>&1; then
    ok "shared skill runtime matches $restore_description"
else
    warn "shared skill runtime is incomplete (run \`mise run install:skills\`)"
fi

# --- git identity present ---
# Plain `git config` follows the private loader's public and local includes.
git_email="$(git config user.email 2>/dev/null || true)"
git_name="$(git config user.name 2>/dev/null || true)"
local_example="$DOTFILES_DIR/home/.gitconfig.local.example"
example_email="$(git config --file "$local_example" user.email 2>/dev/null || true)"
example_name="$(git config --file "$local_example" user.name 2>/dev/null || true)"
if [[ -n "$git_email" && -n "$example_email" && ( "$git_email" == "$example_email" || "$git_name" == "$example_name" ) ]]; then
    fail "git identity is the example placeholder: $git_name <$git_email> (edit ~/.gitconfig.local)"
elif [[ -n "$git_email" && -n "$git_name" ]]; then
    ok "git identity: $git_name <$git_email>"
elif [[ -z "$git_email" ]]; then
    fail "git user.email is empty (edit ~/.gitconfig.local)"
else
    warn "git user.name is empty (edit ~/.gitconfig.local)"
fi

# --- repo working tree clean ---
if git -C "$DOTFILES_DIR" diff --quiet && git -C "$DOTFILES_DIR" diff --cached --quiet; then
    ok "$DOTFILES_DIR working tree clean"
else
    warn "$DOTFILES_DIR has uncommitted changes"
fi

# --- required public source is present and publishable ---
if "$DOTFILES_DIR/scripts/check-repository-completeness.sh" >/dev/null 2>&1; then
    ok "required public entrypoints and local references are tracked"
else
    fail "public repository is incomplete (run \`mise run check:completeness\`)"
fi

# --- repo on the expected source ref or default branch ---
branch="$(git -C "$DOTFILES_DIR" rev-parse --abbrev-ref HEAD 2>/dev/null || true)"
if [[ -n "${DOTFILES_EXPECTED_GIT_REF:-}" ]]; then
	expected_commit="$(git -C "$DOTFILES_DIR" rev-parse "$DOTFILES_EXPECTED_GIT_REF^{commit}" 2>/dev/null || true)"
	actual_commit="$(git -C "$DOTFILES_DIR" rev-parse HEAD 2>/dev/null || true)"
	if [[ -n "$expected_commit" && "$actual_commit" == "$expected_commit" ]]; then
		ok "$DOTFILES_DIR is at requested source ref $DOTFILES_EXPECTED_GIT_REF"
	else
		fail "$DOTFILES_DIR is not at requested source ref $DOTFILES_EXPECTED_GIT_REF"
	fi
else
	case "$branch" in
		master|main) ok "$DOTFILES_DIR on $branch" ;;
		"")          fail "$DOTFILES_DIR is not a git checkout" ;;
		*)           warn "$DOTFILES_DIR on '$branch' (not master/main)" ;;
	esac
fi

# --- mise version matches pin ---
pinned="$(awk -F'"' '/^version/ {print $2; exit}' "$DOTFILES_DIR/install/pins.toml" 2>/dev/null || true)"
running="v$(mise --version 2>/dev/null | awk '{print $1}' || true)"
if [[ -z "$pinned" ]]; then
    warn "could not read pinned mise version from install/pins.toml"
elif [[ "$running" == "$pinned" ]]; then
    ok "mise on pinned version $pinned"
elif [[ "$(printf '%s\n%s\n' "$pinned" "$running" | sort -V | tail -1)" == "$running" ]]; then
    warn "mise $running is ahead of pinned $pinned (local install is newer; bump install/pins.toml if this version is desired)"
else
    warn "mise $running is behind pinned $pinned (run \`./install.sh\` to install the pinned version)"
fi

# --- public global toolset is linked and its lockfile placed ---
mise_home="${MISE_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/mise}"
toolset_src="$DOTFILES_DIR/home/.config/mise/conf.d/dotfiles.toml"
if [[ -L "$mise_home/conf.d/dotfiles.toml" && "$(readlink "$mise_home/conf.d/dotfiles.toml")" == "$toolset_src" ]]; then
	ok "global mise toolset linked from the repo"
else
	warn "$mise_home/conf.d/dotfiles.toml is not linked to the repo (run \`mise run install:tools\`)"
fi
if [[ -f "$mise_home/mise.lock" ]]; then
	if cmp -s "$mise_home/mise.lock" "$DOTFILES_DIR/home/.config/mise/mise.lock"; then
		ok "global mise lockfile matches the repo"
	else
		warn "global mise lockfile differs from the repo (machine-local tools, or run \`mise run install:tools\`)"
	fi
else
	warn "$mise_home/mise.lock is missing (run \`mise run install:tools\`)"
fi

# --- shell can find tier 1 tools ---
if [[ "$MODE" != "--core" ]]; then
	for cmd in starship fzf rg fd jq gh; do
		if command -v "$cmd" &>/dev/null; then
			ok "found $cmd"
		else
			warn "$cmd not on PATH (\`mise run install:tools\`?)"
		fi
	done
fi

# --- a fresh login shell starts quietly with a unique PATH ---
if [[ "$MODE" != "--core" ]] && command -v zsh &>/dev/null; then
	startup_err="$(mktemp)"
	startup_path="$(env -i HOME="$HOME" USER="${USER:-}" LOGNAME="${USER:-}" TERM=xterm-256color \
		LANG="${LANG:-en_US.UTF-8}" PATH=/usr/bin:/bin:/usr/sbin:/sbin \
		zsh -lic 'print -r -- "DOCTOR_PATH=$PATH"' </dev/null 2>"$startup_err" \
		| sed -n 's/^DOCTOR_PATH=//p' | tail -1)"
	if [[ -s "$startup_err" ]]; then
		warn "fresh login shell wrote to stderr: $(head -1 "$startup_err")"
	else
		ok "fresh login shell starts without errors"
	fi
	rm -f "$startup_err"
	duplicate_paths="$(tr ':' '\n' <<< "$startup_path" | sed '/^$/d' | sort | uniq -d | paste -sd ' ' -)"
	if [[ -z "$startup_path" ]]; then
		warn "fresh login shell did not report a PATH"
	elif [[ -n "$duplicate_paths" ]]; then
		warn "fresh login shell PATH repeats: $duplicate_paths"
	else
		ok "fresh login shell PATH has no duplicates"
	fi
fi

case "$worst" in
    0) printf '\n\033[32mAll OK.\033[0m\n' ;;
    1) printf '\n\033[33mDoctor finished with warnings.\033[0m\n' ;;
    2) printf '\n\033[31mDoctor finished with failures.\033[0m\n' ;;
esac
exit "$worst"
