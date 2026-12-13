#!/usr/bin/env bash
# shellcheck disable=SC2088,SC2015
set -e

CHEZMOI_SOURCE="${CHEZMOI_SOURCE:-$PWD}"
ERRORS=0
POST_APPLY=false
[[ "${1:-}" == "--post-apply" ]] && POST_APPLY=true

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

pass() { echo -e "${GREEN}✓${NC} $1"; }
fail() { echo -e "${RED}✗${NC} $1"; ERRORS=$((ERRORS+1)); }
warn() { echo -e "${YELLOW}⚠${NC}  $1"; }

echo "Testing Chezmoi Configuration"
echo "=============================="

# 1. Chezmoi health check
echo ""
echo "1) chezmoi doctor"
if chezmoi doctor --source "$CHEZMOI_SOURCE" >/dev/null 2>&1; then
    pass "health check passed"
else
    fail "health check failed"
fi

# 2. Template syntax (all .tmpl files, all depths)
echo ""
echo "2) template syntax"
TEMPLATE_ERRORS=0
while IFS= read -r -d '' tmpl; do
    if chezmoi execute-template --source "$CHEZMOI_SOURCE" < "$tmpl" >/dev/null 2>&1; then
        pass "$(basename "$tmpl")"
    else
        fail "$(basename "$tmpl") - template error"
        TEMPLATE_ERRORS=$((TEMPLATE_ERRORS+1))
    fi
done < <(find "$CHEZMOI_SOURCE" -name "*.tmpl" \
    -not -path "*/dot_claude/*" \
    -not -path "*/claude/*" \
    -not -path "*/skills/*" \
    -not -path "*/.agents/*" \
    -not -path "*/.git/*" \
    -not -name ".chezmoi.toml.tmpl" \
    -not -path "*/.chezmoiscripts/*" \
    -print0)
[ $TEMPLATE_ERRORS -gt 0 ] && ERRORS=$((ERRORS+1)) || true

# 3. Shell script syntax
echo ""
echo "3) shell script syntax"
SYNTAX_ERRORS=0
while IFS= read -r -d '' script; do
    if bash -n "$script" 2>/dev/null; then
        pass "$(basename "$script")"
    else
        fail "$(basename "$script") - syntax error"
        bash -n "$script" 2>&1 || true
        SYNTAX_ERRORS=$((SYNTAX_ERRORS+1))
    fi
done < <(find "$CHEZMOI_SOURCE" \( -name "*.sh" -o -name "*.sh.tmpl" \) \
    -not -path "*/.git/*" \
    -not -path "*/.github/*" \
    -not -path "*/.agents/*" \
    -not -path "*/dot_claude/*" \
    -not -path "*/.chezmoiscripts/*" \
    -print0)
[ $SYNTAX_ERRORS -gt 0 ] && ERRORS=$((ERRORS+1)) || true

# 4. Lua syntax (neovim config)
echo ""
echo "4) lua syntax"
LUA_ERRORS=0
if command -v luajit >/dev/null 2>&1; then
    while IFS= read -r -d '' luafile; do
        relative="${luafile#"$CHEZMOI_SOURCE"/}"
        if luajit -bl "$luafile" /dev/null 2>/dev/null; then
            pass "$relative"
        else
            fail "$relative - syntax error"
            LUA_ERRORS=$((LUA_ERRORS+1))
        fi
    done < <(find "$CHEZMOI_SOURCE/dot_config/nvim" -name "*.lua" -print0)
    [ $LUA_ERRORS -gt 0 ] && ERRORS=$((ERRORS+1)) || true
else
    warn "luajit not found, skipping lua syntax checks"
fi

# 5. Required files exist
echo ""
echo "5) required files"
REQUIRED_FILES=(
    "dot_gitconfig"
    "dot_zshrc"
    "dot_aliases"
    "dot_exports"
    "dot_tmux.conf"
    "dot_tool-versions"
    "dot_gitignore_global"
    "dot_gitattributes"
    "dot_gittemplates/commit"
    "dot_config/ghostty/config"
    "dot_p10k.zsh"
    "dot_config/nvim/init.lua"
    "Brewfile"
    ".chezmoiignore"
    ".chezmoi.toml.tmpl"
)
for file in "${REQUIRED_FILES[@]}"; do
    if [ -e "$CHEZMOI_SOURCE/$file" ]; then
        pass "$file"
    else
        fail "$file missing"
    fi
done

# 6. Bootstrap scripts are executable
echo ""
echo "6) script permissions"
while IFS= read -r -d '' script; do
    if [ -x "$script" ]; then
        pass "$(basename "$script") is executable"
    else
        fail "$(basename "$script") not executable"
    fi
done < <(find "$CHEZMOI_SOURCE" -name "run_once_*.sh*" -print0)

# 7. No hardcoded secrets
echo ""
echo "7) secrets scan"
SECRET_PATTERNS="password|secret|token|api[_-]?key|private[_-]?key"
SECRETS=$(grep -r -i -E "$SECRET_PATTERNS" "$CHEZMOI_SOURCE" \
    --exclude-dir=dot_claude \
    --exclude-dir=.claude \
    --exclude-dir=claude \
    --exclude-dir=skills \
    --exclude-dir=.agents \
    --exclude-dir=.chezmoiscripts \
    --exclude-dir=.github \
    --exclude-dir=nvim \
    --exclude-dir=.git \
    --exclude="*.md" \
    --exclude=".chezmoiignore" \
    --exclude=".gitignore" \
    --exclude="test-chezmoi.sh" \
    --exclude="claude-settings.json" \
    | grep -v "keybind\|keyboard\|keyword\|1password" || true)
if [ -n "$SECRETS" ]; then
    fail "potential secrets found:"
    echo "$SECRETS"
else
    pass "no secrets detected"
fi

# 8. Aliases reference only Brewfile-managed tools
echo ""
echo "8) alias-brewfile consistency"
BREW_TOOLS=$(grep -E '^brew "' "$CHEZMOI_SOURCE/Brewfile" | sed 's/brew "//;s/"//' || true)
CASK_TOOLS=$(grep -E '^cask "' "$CHEZMOI_SOURCE/Brewfile" | sed 's/cask "//;s/"//' || true)
ALL_BREW="$BREW_TOOLS"$'\n'"$CASK_TOOLS"
for tool in lsd lazygit; do
    if echo "$ALL_BREW" | grep -q "^${tool}$"; then
        pass "$tool in Brewfile"
    else
        fail "$tool used in aliases but missing from Brewfile"
    fi
done

# 9. Post-apply environment validation
if $POST_APPLY; then
    echo ""
    echo "9) post-apply validation"

    # Git configuration
    if git config --get user.name >/dev/null 2>&1; then
        pass "git user.name: $(git config --get user.name)"
    else
        fail "git user.name not set"
    fi
    if git config --get user.email >/dev/null 2>&1; then
        pass "git user.email: $(git config --get user.email)"
    else
        fail "git user.email not set"
    fi

    # Shell
    if [ "$SHELL" = "/bin/zsh" ]; then
        pass "zsh is default shell"
    else
        fail "default shell: $SHELL (expected /bin/zsh)"
    fi

    # Aliases file
    if [ -f "$HOME/.aliases" ]; then
        pass "~/.aliases present"
    else
        fail "~/.aliases not found"
    fi

    # Key tools (all referenced in configs)
    for tool in git nvim tmux fzf brew lsd lazygit asdf z.sh; do
        if [ "$tool" = "z.sh" ]; then
            if [ -f "/opt/homebrew/etc/profile.d/z.sh" ]; then
                pass "z.sh plugin present"
            else
                fail "z.sh plugin missing"
            fi
        elif command -v "$tool" >/dev/null 2>&1; then
            pass "$tool available"
        else
            fail "$tool not found"
        fi
    done

    if brew bundle check --no-upgrade --file "$CHEZMOI_SOURCE/Brewfile" >/dev/null 2>&1; then
        pass "Brewfile satisfied"
    else
        fail "Brewfile has missing packages (brew bundle check --verbose)"
    fi

    # Zsh plugin paths (referenced in dot_zshrc)
    ZSH_PLUGINS=(
        "/opt/homebrew/share/powerlevel10k/powerlevel10k.zsh-theme"
        "/opt/homebrew/share/zsh-autosuggestions/zsh-autosuggestions.zsh"
        "/opt/homebrew/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh"
        "/opt/homebrew/share/zsh-completions"
    )
    for plugin in "${ZSH_PLUGINS[@]}"; do
        if [ -e "$plugin" ]; then
            pass "$(basename "$plugin")"
        else
            fail "$(basename "$plugin") missing at $plugin"
        fi
    done

    # Git support files (referenced in dot_gitconfig)
    for file in ~/.gitignore_global ~/.gitattributes ~/.gittemplates/commit; do
        if [ -e "$file" ]; then
            pass "$(basename "$file") present"
        else
            fail "$file missing"
        fi
    done

    # TPM (tmux plugin manager)
    if [ -d "$HOME/.tmux/plugins/tpm" ]; then
        pass "TPM installed"
    else
        fail "TPM missing (~/.tmux/plugins/tpm)"
    fi

    while read -r plugin; do
        [ -d "$HOME/.tmux/plugins/${plugin##*/}" ] && pass "tmux plugin ${plugin##*/}" || fail "tmux plugin ${plugin##*/} missing"
    done < <(sed -n "s/^set -g @plugin '\(.*\)'/\1/p" "$HOME/.tmux.conf")

    # Workspace
    if [ -d "$HOME/workspace" ]; then
        pass "~/workspace exists"
    else
        fail "~/workspace missing"
    fi
    [ -d "$HOME/ai-desktop" ] && pass "~/ai-desktop exists" || fail "~/ai-desktop missing"
    hidutil property --get UserKeyMapping | grep -q 'HIDKeyboardModifierMappingDst = 30064771296' \
        && pass "capslock mapped to left ctrl" || fail "capslock not mapped (hidutil)"

    [ "$(jq -r '.statusLine.command' "$HOME/.claude/settings.json" 2>/dev/null)" = "~/.claude/statusline.sh" ] && pass "claude statusline configured" || fail "claude statusline not configured"
    claude mcp get chrome-devtools >/dev/null 2>&1 && pass "chrome-devtools mcp configured" || fail "chrome-devtools mcp missing"

    while read -r _ _ domain key type value; do
        expected="$value"
        [ "$type" = "-bool" ] && { [ "$value" = true ] && expected=1 || expected=0; }
        actual=$(defaults read "$domain" "$key" 2>/dev/null || echo unset)
        [ "$actual" = "$expected" ] && pass "$domain $key" || fail "$domain $key is $actual, expected $expected"
    done < <(grep '^defaults write' "$CHEZMOI_SOURCE/.chezmoiscripts/run_onchange_after_macos.sh" | sed 's/[[:space:]]*#.*//')
fi

# 10. Content asserts (regression guards for hardcoded values)
echo ""
echo "10) content asserts"

for key in server.pem server.key private_dot_ssh/private_id_rsa private_dot_ssh/private_id_ed25519; do
    if git -C "$CHEZMOI_SOURCE" check-ignore -q --no-index "$key"; then
        pass ".gitignore ignores $key"
    else
        fail ".gitignore does not ignore $key"
    fi
done

GITCONFIG="$CHEZMOI_SOURCE/dot_gitconfig"
if grep -q "name = Helder Burato Berto" "$GITCONFIG" && \
   grep -q "email = hello@helderberto.com" "$GITCONFIG"; then
    pass "dot_gitconfig has expected name/email"
else
    fail "dot_gitconfig missing expected name/email"
fi

if ! grep -q "{{" "$GITCONFIG"; then
    pass "dot_gitconfig has no template syntax"
else
    fail "dot_gitconfig has stray template syntax"
fi

if grep -q "pushInsteadOf = https://github.com/" "$GITCONFIG" && \
   ! grep -qE "^[[:space:]]*insteadOf" "$GITCONFIG"; then
    pass "dot_gitconfig rewrites only pushes to SSH"
else
    fail "dot_gitconfig rewrites clones to SSH, breaking installs before key setup"
fi

if [ "$(git config -f "$GITCONFIG" core.pager)" = "delta" ] && \
   [ "$(git config -f "$GITCONFIG" interactive.diffFilter)" = "delta --color-only" ]; then
    pass "dot_gitconfig pages diffs through delta"
else
    fail "dot_gitconfig does not use delta"
fi

IDENTITY_HOME="$(mktemp -d)"
cp "$GITCONFIG" "$IDENTITY_HOME/.gitconfig"
cp "$CHEZMOI_SOURCE/dot_gitconfig-personal" "$IDENTITY_HOME/.gitconfig-personal" 2>/dev/null || true
mkdir -p "$IDENTITY_HOME/workspace/work" "$IDENTITY_HOME/workspace/labs/side" "$IDENTITY_HOME/other"
for repo in workspace/work workspace/labs/side other; do
    git init -q "$IDENTITY_HOME/$repo"
done
identity() { HOME="$IDENTITY_HOME" GIT_CONFIG_NOSYSTEM=1 git -C "$IDENTITY_HOME/$1" config user.email; }
if [ "$(identity workspace/work)" = "hello@helderberto.com" ] && \
   [ "$(identity workspace/labs/side)" = "hello@helderberto.com" ]; then
    pass "gitconfig falls back to personal email without ~/.work-gitconfig"
else
    fail "gitconfig breaks without ~/.work-gitconfig"
fi
printf '[user]\n  email = me@work.example\n' > "$IDENTITY_HOME/.work-gitconfig"
if [ "$(identity workspace/work)" = "me@work.example" ] && \
   [ "$(identity workspace/labs/side)" = "hello@helderberto.com" ] && \
   [ "$(identity other)" = "hello@helderberto.com" ]; then
    pass "gitconfig uses work email in ~/workspace, personal in labs"
else
    fail "gitconfig does not scope email by directory"
fi
rm -rf "$IDENTITY_HOME"

if ! grep -q "^\[data\]" "$CHEZMOI_SOURCE/.chezmoi.toml.tmpl"; then
    pass ".chezmoi.toml.tmpl has no dead [data] section"
else
    fail ".chezmoi.toml.tmpl still has [data] section"
fi

if ! grep -q "extra" "$CHEZMOI_SOURCE/dot_zshrc"; then
    pass "dot_zshrc sources only ~/.private for local config"
else
    fail "dot_zshrc still sources ~/.extra"
fi

ZSH_TMP=$(mktemp -d)
cp "$CHEZMOI_SOURCE/dot_zshrc" "$ZSH_TMP/.zshrc"
opt_backspace=$(ZDOTDIR="$ZSH_TMP" EDITOR=nvim zsh -ic "bindkey '^[^?'" 2>/dev/null | tail -1)
rm -rf "$ZSH_TMP"
[[ "$opt_backspace" == *backward-kill-word ]] && pass "opt+backspace deletes word with EDITOR=nvim" || fail "opt+backspace bound to '$opt_backspace' with EDITOR=nvim"

pnpm_env=$(env -i HOME=/tmp/fresh PATH=/usr/bin:/bin bash -c "$(sed -n '/^# pnpm$/,/^# pnpm end$/p' "$CHEZMOI_SOURCE/dot_zshrc")"$'\n'"echo \"\$PNPM_HOME \$PATH\"")
[ "$pnpm_env" = "/tmp/fresh/Library/pnpm /tmp/fresh/Library/pnpm/bin:/usr/bin:/bin" ] && pass "zshrc puts pnpm on PATH for any home" || fail "zshrc pnpm env: '$pnpm_env'"

CAPSLOCK_PLIST="$CHEZMOI_SOURCE/private_Library/LaunchAgents/local.capslock-ctrl.plist"
plutil -lint "$CAPSLOCK_PLIST" >/dev/null 2>&1 && grep -q '"HIDKeyboardModifierMappingSrc":0x700000039,"HIDKeyboardModifierMappingDst":0x7000000E0' "$CAPSLOCK_PLIST" \
    && pass "capslock maps to left ctrl" || fail "capslock launch agent missing or invalid"
grep -q 'launchctl bootstrap.*local.capslock-ctrl.plist' "$CHEZMOI_SOURCE/.chezmoiscripts/run_onchange_after_macos.sh" \
    && pass "macos script loads capslock agent" || fail "macos script doesn't load capslock agent"

NVIM_PLUGINS="$CHEZMOI_SOURCE/dot_config/nvim/lua/plugins"
NVIM_FORMATTERS=$(sed -n "s/^ *[a-z]* = { '\([^',]*\)' },$/\1/p" "$NVIM_PLUGINS/formatting.lua" | sort -u)
for tool in lua-language-server js-debug-adapter $NVIM_FORMATTERS; do
    if grep -qE "ensure_installed = \{.*'$tool'" "$NVIM_PLUGINS/lsp.lua" || echo "$BREW_TOOLS" | grep -qx "$tool"; then
        pass "nvim tool $tool installed by Mason or Brewfile"
    else
        fail "nvim tool $tool not installed on new machines"
    fi
done

! grep -rq '/usr/local/bin/brew' "$CHEZMOI_SOURCE/.chezmoiscripts" && pass "scripts target Apple Silicon only" || fail "scripts still branch for Intel brew"

[ "$(env -i bash -c "source '$CHEZMOI_SOURCE/dot_exports'; echo \$LANG")" = "en_US.UTF-8" ] && pass "LANG is UTF-8" || fail "LANG is not en_US.UTF-8"

! grep -qE 'branches: \[main, ' "$CHEZMOI_SOURCE/.github/workflows/ci.yml" && pass "ci pushes run on main only" || fail "ci runs twice on feature branches"

STATUSLINE="$CHEZMOI_SOURCE/dot_claude/executable_statusline.sh"
strip_ansi() { sed -E $'s/\e\\[[0-9;]*m//g; s/\e\\]8;;[^\e]*\e\\\\//g'; }
status_full=$(echo '{"model":{"display_name":"Opus"},"context_window":{"used_percentage":50,"context_window_size":200000},"cost":{"total_cost_usd":1.5},"cwd":"/"}' | bash "$STATUSLINE" | strip_ansi)
status_empty=$(echo '{"cwd":"/"}' | bash "$STATUSLINE" | strip_ansi)
[ "$status_full" = "Opus | 100K 50%" ] && pass "statusline renders full input without session cost or tips" || fail "statusline full input: '$status_full'"
[ "$status_empty" = 'Claude | 0 —' ] && pass "statusline renders empty input" || fail "statusline empty input: '$status_empty'"
status_limits=$(echo '{"cwd":"/","rate_limits":{"five_hour":{"used_percentage":42},"seven_day":{"used_percentage":18}}}' | bash "$STATUSLINE" | strip_ansi)
[ "$status_limits" = 'Claude | 0 —' ] && pass "statusline ignores rate limits" || fail "statusline renders rate limits: '$status_limits'"
status_effort=$(echo '{"cwd":"/","model":{"display_name":"Opus"},"effort":{"level":"medium"}}' | bash "$STATUSLINE" | strip_ansi)
[ "$status_effort" = 'Opus medium | 0 —' ] && pass "statusline renders effort level" || fail "statusline effort: '$status_effort'"
[ "$(grep -c 'jq ' "$STATUSLINE")" -eq 1 ] && pass "statusline calls jq once" || fail "statusline calls jq more than once"

# 11. Template matrix (env-conditional rendering)
echo ""
echo "11) template matrix"

SSH_TMPL="$CHEZMOI_SOURCE/.chezmoiscripts/run_once_after_ssh.sh.tmpl"
MATRIX_TMP=$(mktemp -d)
trap 'rm -rf "$MATRIX_TMP"' EXIT
cp "$SSH_TMPL" "$MATRIX_TMP/ssh.tmpl"
ssh_with_ci=$(CI=1 chezmoi execute-template --source "$MATRIX_TMP" < "$MATRIX_TMP/ssh.tmpl" 2>/dev/null || true)
ssh_no_ci=$(env -u CI chezmoi execute-template --source "$MATRIX_TMP" < "$MATRIX_TMP/ssh.tmpl" 2>/dev/null || true)

if ! echo "$ssh_with_ci" | grep -q "ssh-keygen"; then
    pass "ssh script skips keygen when CI=1"
else
    fail "ssh script still renders keygen with CI=1"
fi

if echo "$ssh_no_ci" | grep -q "ssh-keygen"; then
    pass "ssh script includes keygen when CI unset"
else
    fail "ssh script missing keygen when CI unset"
fi

# 12. Render determinism (proxy for idempotency without full apply)
echo ""
echo "12) render determinism"

render_all() {
    find "$CHEZMOI_SOURCE" -name "*.tmpl" \
        -not -path "*/dot_claude/*" \
        -not -path "*/claude/*" \
        -not -path "*/skills/*" \
        -not -path "*/.agents/*" \
        -not -path "*/.git/*" \
        -not -name ".chezmoi.toml.tmpl" \
        -not -path "*/.chezmoiscripts/*" \
        -print0 | sort -z | while IFS= read -r -d '' tmpl; do
            chezmoi execute-template --source "$CHEZMOI_SOURCE" < "$tmpl" 2>/dev/null || true
        done
}

hash1=$(render_all | shasum | awk '{print $1}')
hash2=$(render_all | shasum | awk '{print $1}')
if [ "$hash1" = "$hash2" ] && [ -n "$hash1" ]; then
    pass "template rendering is deterministic"
else
    fail "template rendering differs between runs ($hash1 vs $hash2)"
fi

# 13. Brewfile covers apps and configs on a fresh machine
echo ""
echo "13) brewfile coverage"

BREWFILE="$CHEZMOI_SOURCE/Brewfile"
for entry in 'cask "font-jetbrains-mono-nerd-font"' 'cask "shottr"' 'cask "deepl"' \
    'brew "gh"' 'brew "pnpm"' 'brew "jq"' 'brew "shellcheck"' 'brew "tree"' 'brew "hyperfine"' 'brew "tig"' 'brew "pandoc"' 'brew "ast-grep"' 'brew "git-delta"' \
    'brew "atlassian/acli/acli", trusted: true' 'mas "The Unarchiver", id: 425424353' 'mas "Presentify", id: 1507246666'; do
    if grep -qF "$entry" "$BREWFILE"; then
        pass "$entry"
    else
        fail "Brewfile missing $entry"
    fi
done

if ! grep -rqi "cursor" "$BREWFILE" "$CHEZMOI_SOURCE/.chezmoiscripts"; then
    pass "no cursor references"
else
    fail "cursor still referenced"
fi

PACKAGES_TMPL="$CHEZMOI_SOURCE/.chezmoiscripts/run_onchange_before_packages.sh.tmpl"
if grep -qF '{{ include "Brewfile" | sha256sum }}' "$PACKAGES_TMPL" 2>/dev/null; then
    pass "packages script reruns on Brewfile change"
else
    fail "packages script not keyed on Brewfile hash"
fi

if grep -qE '^brew bundle --no-upgrade ' "$PACKAGES_TMPL" 2>/dev/null; then
    pass "packages script installs without upgrading"
else
    fail "packages script upgrades on apply"
fi

ASDF_TMPL="$CHEZMOI_SOURCE/.chezmoiscripts/run_onchange_after_asdf.sh.tmpl"
if grep -qF '{{ include "dot_tool-versions" | sha256sum }}' "$ASDF_TMPL" 2>/dev/null && \
   grep -qF "done < \"\$HOME/.tool-versions\"" "$ASDF_TMPL"; then
    pass "asdf script adds plugins from .tool-versions"
else
    fail "asdf script not driven by .tool-versions"
fi

TMUX_TMPL="$CHEZMOI_SOURCE/.chezmoiscripts/run_onchange_after_tmux.sh.tmpl"
if grep -qF '{{ include "dot_tmux.conf" | sha256sum }}' "$TMUX_TMPL" 2>/dev/null && \
   grep -qF 'tpm/bin/install_plugins' "$TMUX_TMPL"; then
    pass "tmux plugins install on dot_tmux.conf change"
else
    fail "tmux plugins not installed on apply"
fi

grep -qx 'cask "claude"' "$BREWFILE" && pass "claude desktop via brew" || fail "claude desktop cask missing"
! grep -q '^cask "claude-code' "$BREWFILE" && pass "claude code installed natively, not via brew" || fail "claude-code cask in Brewfile"

grep -q 'add_app_to_dock "Claude"' "$CHEZMOI_SOURCE/.chezmoiscripts/run_once_after_dock.sh" && pass "Claude in Dock" || fail "Claude missing from Dock"
grep -q 'add_app_to_dock "Reminders"' "$CHEZMOI_SOURCE/.chezmoiscripts/run_once_after_dock.sh" && pass "Reminders in Dock" || fail "Reminders missing from Dock"
! grep -rqi "todoist" "$BREWFILE" "$CHEZMOI_SOURCE/.chezmoiscripts" "$CHEZMOI_SOURCE/README.md" && pass "no todoist references" || fail "todoist still referenced"

grep -q '^defaults write' "$CHEZMOI_SOURCE/.chezmoiscripts/run_onchange_after_macos.sh" 2>/dev/null && pass "macos defaults script present" || fail "macos defaults script missing"

[ ! -e "$CHEZMOI_SOURCE/.chezmoiscripts/run_once_after_mas.sh" ] && pass "mas script merged into Brewfile" || fail "mas script still present"

CLAUDE_SCRIPT="$CHEZMOI_SOURCE/.chezmoiscripts/run_once_after_claude-code.sh.tmpl"
if grep -q "claude.ai/install.sh" "$CLAUDE_SCRIPT" 2>/dev/null; then
    pass "claude code installer script present"
else
    fail "claude code installer script missing"
fi
grep -qF '~/.claude/statusline.sh' "$CLAUDE_SCRIPT" 2>/dev/null && pass "claude script wires statusline" || fail "claude script doesn't wire statusline"
grep -qF 'chrome-devtools-mcp' "$CLAUDE_SCRIPT" 2>/dev/null && pass "claude script adds chrome-devtools mcp" || fail "claude script doesn't add chrome-devtools mcp"
grep -qF 'claude plugin install hb@helderberto-skills' "$CLAUDE_SCRIPT" 2>/dev/null && pass "claude script installs hb plugin" || fail "claude script doesn't install hb plugin"
CLAUDE_SEED="$CHEZMOI_SOURCE/claude-settings.json"
jq -e '.attribution.commit == "" and .idleCompaction == false and .editorMode == "vim"' "$CLAUDE_SEED" >/dev/null 2>&1 && pass "claude settings seed valid" || fail "claude settings seed missing or invalid"
jq -e '.env.CLAUDE_CODE_SUBAGENT_MODEL == "sonnet" and .modelSettings["claude-opus-5-5"].effortLevel == "medium" and (has("skillOverrides") | not) and (has("pluginConfigs") | not) and (.env | has("ENABLE_CLAUDEAI_MCP_SERVERS") | not) and (has("skipDangerousModePermissionPrompt") | not) and (tostring | test("ponytail") | not)' "$CLAUDE_SEED" >/dev/null 2>&1 && pass "claude settings seed has shared prefs" || fail "claude settings seed missing shared prefs"
grep -qF '{{ include "claude-settings.json" }}' "$CLAUDE_SCRIPT" && pass "claude script merges settings seed" || fail "claude script doesn't merge settings seed"
grep -qx 'claude-settings.json' "$CHEZMOI_SOURCE/.chezmoiignore" && pass "claude settings seed is repo-only" || fail "claude settings seed deployed as a file"
! grep -qiE 'autoMode|runlayer|pagerduty|pd-internal' "$CLAUDE_SEED" 2>/dev/null && pass "claude settings seed has no work config" || fail "claude settings seed leaks work config"

for script in run_onchange_before_packages.sh.tmpl run_onchange_after_asdf.sh.tmpl run_onchange_after_tmux.sh.tmpl; do
    rendered=$(chezmoi execute-template --source "$CHEZMOI_SOURCE" < "$CHEZMOI_SOURCE/.chezmoiscripts/$script")
    if env -i HOME="$HOME" PATH=/usr/bin:/bin bash -c "$(echo "$rendered" | sed -n '/brew shellenv/p'); command -v brew" >/dev/null 2>&1; then
        pass "$script finds brew on a fresh PATH"
    else
        fail "$script can't find brew on a fresh PATH"
    fi
done

# Summary
echo ""
echo "=============================="
if [ $ERRORS -eq 0 ]; then
    echo -e "${GREEN}All tests passed${NC}"
    exit 0
else
    echo -e "${RED}$ERRORS test(s) failed${NC}"
    exit 1
fi
