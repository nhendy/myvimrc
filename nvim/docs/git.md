# Git in Neovim (GitLens + LazyGit equivalents)

| Plugin | Role |
|--------|------|
| **gitsigns.nvim** | Change signs, GitLens-style inline blame on the current line, hunk preview/stage/reset |
| **diffview.nvim** | VS Code-style changes panel, file and repo history |
| **snacks.nvim** `lazygit` | LazyGit in a floating window, themed to match; `e` opens files in this Neovim |
| **snacks.nvim** `gitbrowse` | Open the file or line on GitHub |
| **vim-fugitive** | `:Git …` for everything else |

gitsigns replaced vim-gitgutter and git-blame.vim. Signs and inline blame are **on by
default**.

## Keymaps (leader is `,`)

| Key | Action |
|-----|--------|
| `,gg` | LazyGit (repo root) |
| `,gl` / `,gL` | LazyGit log / log for the current file |
| `,gd` / `,gc` | Diffview: working changes / close |
| `,gf` / `,gH` | Diffview: current file history / repo history |
| `,gb` | Toggle inline current-line blame |
| `,ga` | Full-file blame panel |
| `,go` | Open file/line (or selection) on GitHub |
| `,d` | Toggle git signs |
| `]h` / `[h` | Next / previous hunk (falls back to `]c`/`[c` in diff mode) |
| `,hp` | Preview hunk |
| `,hs` / `,hr` | Stage / reset hunk (in visual mode: the selected lines) |
| `,hS` / `,hR` | Stage / reset the whole buffer |
| `,hb` | Blame popup for the line (full commit) |
| `ih` | Hunk text object (`dih`, `vih`, …) |

The hunk maps are buffer-local (gitsigns `on_attach`), so they exist only in tracked
files inside a repo. Untracked files get no signs and no hunk maps.

## Daily flow with Claude

1. Work with Claude (`,kk`). Edits land as diffs or straight on disk.
2. Use `,gd` to review everything that changed in one panel, and `]h`/`,hp`/`,hr` to
   inspect or revert single hunks.
3. Use `,gg` to stage, commit and push in LazyGit. Inside the float, `<Esc>` and `q`
   behave as normal LazyGit keys.
