# AI plugins

This Neovim config runs a few AI tools with distinct, non-overlapping jobs. The
golden rule: **only one inline "ghost text" engine at a time** — two engines
drawing into the same virtual-text namespace flicker and cancel each other out.

| Plugin | Role | Inline ghost text? |
|--------|------|--------------------|
| **supermaven-nvim** | As-you-type inline completion | ✅ **the** ghost-text engine |
| **claudecode.nvim** | Bridge to the Claude Code CLI (diffs, send selection, add context) | — |
| **avante.nvim** | In-editor AI chat / agent | — |
| **copilot.lua** | Kept **only** as Avante's `auto_suggestions_provider` | ❌ disabled |

All specs live in [`lua/plugins/init.lua`](../lua/plugins/init.lua) (pinned to exact
commits, `cond = not env.is_vscode`). Keymaps live in
[`lua/config/keymaps.lua`](../lua/config/keymaps.lua) under `category = "ai"` and are
mirrored into [`keymaps.txt`](./keymaps.txt) via `:KeymapsExport`.

---

## Supermaven — inline completion

Fast AI autocomplete rendered as grayed-out "ghost text" you accept as you type
(replaces copilot.lua's inline suggestions). Its `sm-agent` binary is downloaded
automatically on first use into `~/.supermaven/`.

**Accept keys** (deliberately mirror the old copilot bindings — no muscle-memory change):

| Key | Action |
|-----|--------|
| `<M-l>` | Accept full suggestion |
| `<M-w>` | Accept one word |
| `<C-]>` | Dismiss / clear suggestion |

**Commands:** `:SupermavenStatus`, `:SupermavenToggle`, `:SupermavenStart`,
`:SupermavenStop`, `:SupermavenRestart`.

**Tier:** runs on the **free tier** by default — run `:SupermavenUseFree` if prompted,
or `:SupermavenUsePro` to sign in to Pro.

### Switching back to copilot inline suggestions

Only one engine at a time. To revert to copilot ghost text:

1. In `lua/plugins/init.lua`, set copilot's `suggestion.enabled = true`.
2. Remove (or disable via `cond = false`) the `supermaven-inc/supermaven-nvim` spec.

Copilot's own accept keys are already `<M-l>` / `<M-w>` / `<M-j>` (accept line), so
the switch is seamless.

---

## claudecode.nvim — Claude Code ↔ editor (Cursor-style side panel)

Runs a WebSocket/MCP server inside Neovim (same protocol as the VS Code / JetBrains
extensions). It writes a lock file to `~/.claude/ide/[port].lock`; the `claude` CLI
auto-discovers it and connects, then drives MCP tools for selection context, adding
files, and applying diffs directly in the editor.

- **Requires:** the `claude` CLI on `PATH` (currently `~/.local/bin/claude`).
- **Loads at startup** (`event = "VeryLazy"`): the server and selection tracking are
  always live, so a `claude` started in another tmux pane can also attach with `/ide`.
- **Terminal:** `snacks` provider, right split at 30% width, started at the **git
  root** (`git_repo_cwd = true`).
- **Helpers:** [`lua/core/claude.lua`](../lua/core/claude.lua) (focus / toggle / restart /
  back-to-editor, and the Claude-window keys).

### Keymaps (leader is `,`)

| Key | Mode | Action |
|-----|------|--------|
| `,kk` | n | Toggle Claude: open + focus (starting it if needed), or hide it if it is showing |
| `,kk` | x | Send selection **and** jump to Claude (Cursor's Cmd+L) |
| `,ks` | x | Send selection and jump to Claude |
| `,ks` | n | Send current line and jump to Claude |
| `,kb` | n | Add current buffer as context |
| `,kh` | n | Hide / reopen the split — the session keeps running while hidden |
| `,kr` | n | Resume a past session (picker) |
| `,kc` | n | Continue the most recent session |
| `,kn` | n | New session |
| `,kx` | n | Quit Claude (ends the session) |
| `,km` | n | Select model |
| `,ka` / `,kd` | n | Accept / deny proposed diff (or `:w` / `:q` in the diff) |
| `,kD` | n | Close all leftover Claude diffs |
| `,k?` | n | Connection status |

`,kr` / `,kc` / `,kn` end the running session first (after a confirm prompt) — a live
session would otherwise just be re-shown instead of resumed.

**Sending** (`,ks`, visual `,kk`, `,as`) warns and sends nothing if you are in a terminal
window, or if Claude is open but not connected to this Neovim. The second case happens
when the pane shows a background session (`claude attach`): that process was started
elsewhere and doesn't know this Neovim's port. Run `claude stop <id>` in a shell (the
conversation is kept), then resume it with `,kr`.

The older `,ac ,af ,ar ,aC ,am ,ab ,as ,aa ,ad` maps still work as aliases.

**Inside the Claude window:**

| Key | Mode | Action |
|-----|------|--------|
| `<C-q>` | terminal / normal | Back to the editor window |
| `<Esc>` | terminal | Sent to Claude (vim mode NORMAL, or interrupt a running turn) |
| `jk` | terminal | Sent to Claude as `<Esc>` (same muscle memory as insert mode) |
| `<C-\><C-n>` | terminal | Drop into Neovim normal mode (yank output, etc.) |
| `q` | normal | Hide the split |
| `<S-CR>` | terminal | Newline in the prompt |

### Vim mode

Turn it on once inside Claude: `/config` → **Editor mode → vim** (persists in
`~/.claude/settings.json` as `editorMode`). Two layers of modes stack:

1. **Neovim terminal mode** — your keys go to Claude. `<C-q>` leaves the window,
   `<C-\><C-n>` drops to Neovim normal mode.
2. **Claude's own vim mode** — `-- INSERT --` / NORMAL in Claude's prompt. `<Esc>` or
   `jk` goes to NORMAL, `i`/`a` back to insert.

This works because the global terminal-mode `<Esc>` → `<C-\><C-n>` mapping
(`config/autocmds.lua`) is overridden buffer-locally for the Claude window, and snacks'
double-Esc detector (`term_normal`, which delays every Esc by 200 ms) is disabled.

With `"tui": "fullscreen"` in `~/.claude/settings.json`, scroll history inside Claude
(mouse wheel or `Ctrl-o` transcript), not with Neovim scrollback.

### Diffs and file reloads

When Claude proposes an edit, a `(proposed)` diff opens in a vertical split beside the
code — accept with `,ka`/`:w`, reject with `,kd`/`:q`. When Claude writes files
directly (auto-accept mode), open buffers reload on their own: an `AutoReload`
autocmd runs `:checktime` on `FocusGained`/`BufEnter`/`CursorHold`/`TermLeave`.
If you ever add an auto-save plugin, exclude buffers named `*(proposed)*` so it can't
auto-accept diffs. To review everything Claude changed, use `,gd` (Diffview; see
[git.md](./git.md)).

**File-tree "add file":** `:ClaudeCodeTreeAdd` doesn't support NERDTree, so use `,kb`
or `:ClaudeCodeAdd <path>`.

---

## Maintenance

- **Update** a plugin: bump its `commit` in `lua/plugins/init.lua` (or `:Lazy update`,
  then copy the resolved SHA back into the spec to keep the pin authoritative).
- **Regenerate** `docs/keymaps.txt` after changing any `M.specs` entry: `:KeymapsExport`.
- **Health check:** `:checkhealth claudecode snacks gitsigns` (verifies CLI, server,
  connection) and `:SupermavenStatus`.

## Pinned versions

| Plugin | Commit |
|--------|--------|
| coder/claudecode.nvim | `2390c6e45c4789072c293ac69de051d169668b29` |
| folke/snacks.nvim | `882c996cf28183f4d63640de0b4c02ec886d01f2` |
| lewis6991/gitsigns.nvim | `af9d944f1975414b5642cc189fb80af65f04d547` |
| sindrets/diffview.nvim | `4516612fe98ff56ae0415a259ff6361a89419b0a` |
| supermaven-inc/supermaven-nvim | `07d20fce48a5629686aefb0a7cd4b25e33947d50` |

(Authoritative pins live in the specs + `lazy-lock.json`; this table is a snapshot.)
