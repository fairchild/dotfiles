# 50-tools.zsh — vendor tool integration, PATH writes, env setup.
# Everything that touches PATH or sources tool-specific completions lives here.
# Nothing after this fragment (60-prompt, 99-local) should write to PATH —
# starship init in 60-prompt.zsh is the last consumer of the assembled PATH.

# --- editor ---
# Smart editor when local; vim over SSH (smart-editor often opens a GUI).
if [[ -n $SSH_CONNECTION ]]; then
    export EDITOR='vim'
else
    export EDITOR="$HOME/.local/bin/smart-editor"
    export VISUAL="$HOME/.local/bin/smart-editor"
fi

# --- Homebrew (tier 2) ---
# Its .pkg installer adds nothing to PATH. Set it up before ~/.local/bin and
# mise, so mise's tools take precedence over any formula of the same name.
for _brew in /opt/homebrew/bin/brew /usr/local/bin/brew /home/linuxbrew/.linuxbrew/bin/brew; do
    if [[ -x $_brew ]]; then
        eval "$("$_brew" shellenv zsh)"
        break
    fi
done
unset _brew

# --- $HOME/.local/bin (user-local installs) ---
export PATH="$HOME/.local/bin:$PATH"

# --- mise (runtime + task manager) ---
if command -v mise &>/dev/null; then
    # Add the fix to mise's "missing: <tool>" warning. Runs inside $(...), where
    # stdout is code to eval, so only stderr may reach sed; no_multios stops zsh
    # from copying stdout into the pipe too.
    _mise_hook_env() {
        setopt local_options no_multios
        local -a color
        [[ -t 2 && -z "${NO_COLOR:-}" ]] && color=(CLICOLOR_FORCE=1)
        { env $color mise hook-env "$@" 2>&1 >&3 | sed '/ missing: /s/$/ (fix: mise install)/' >&2 } 3>&1
    }
    # If a mise release changes this text, nothing matches and its own hook runs.
    _mise_activate="$(mise activate zsh)"
    eval "${_mise_activate//$(whence -p mise) hook-env /_mise_hook_env }"
    unset _mise_activate
    [[ -f "$HOME/code/claude-code/mise-hooks.zsh" ]] && source "$HOME/code/claude-code/mise-hooks.zsh"
fi

# --- pnpm ---
export PNPM_HOME="$HOME/Library/pnpm"
case ":$PATH:" in
    *":$PNPM_HOME:"*) ;;
    *) export PATH="$PNPM_HOME:$PATH" ;;
esac

# --- bun ---
export BUN_INSTALL="$HOME/.bun"
export PATH="$BUN_INSTALL/bin:$PATH"
[ -s "$BUN_INSTALL/_bun" ] && source "$BUN_INSTALL/_bun"

# --- LM Studio CLI ---
[[ -d "$HOME/.lmstudio/bin" ]] && export PATH="$PATH:$HOME/.lmstudio/bin"

# --- Antigravity ---
[[ -d "$HOME/.antigravity/antigravity/bin" ]] && export PATH="$HOME/.antigravity/antigravity/bin:$PATH"
[[ -d "$HOME/.antigravity-ide/antigravity-ide/bin" ]] && export PATH="$HOME/.antigravity-ide/antigravity-ide/bin:$PATH"

# --- grok ---
[[ -d "$HOME/.grok/bin" ]] && export PATH="$HOME/.grok/bin:$PATH"

# --- turso ---
[ -f "$HOME/.turso/env" ] && . "$HOME/.turso/env"

# --- fzf ---
[ -f ~/.fzf.zsh ] && source ~/.fzf.zsh

# --- fzf-tab styles ---
zstyle ':completion:*' menu no
zstyle ':completion:*' list-colors ${(s.:.)LS_COLORS}
zstyle ':completion:*:descriptions' format '[%d]'

# --- kiro shell integration (when running inside kiro) ---
[[ "$TERM_PROGRAM" == "kiro" ]] && . "$(kiro --locate-shell-integration-path zsh)"

# --- Claude Code skills: git worktree CLI (wt) ---
[ -f "$HOME/.claude/skills/git-worktree/scripts/wt.zsh" ] && \
    source "$HOME/.claude/skills/git-worktree/scripts/wt.zsh"

# --- dedupe PATH ---
# ~/.zprofile and nested shells repeat some entries. -U dedupes on assignment to
# the path array (not to PATH strings), so reassign once after the writes above.
typeset -U path
path=($path)
