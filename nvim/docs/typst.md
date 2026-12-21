# Typst in the terminal

Write Typst in Neovim with the rendered PDF beside it, without leaving the terminal.
This needs `tdf` on `PATH`. The PDF opens in a split of whichever is found first:

1. **Ghostty**, if it is the frontmost app (native split, via AppleScript on macOS)
2. **iTerm**, if it is the frontmost app (native split, via AppleScript on macOS)
3. **tmux**, if Neovim is running inside it

Ghostty and iTerm take priority even when Neovim is inside tmux. The Ghostty and tmux
configs live in `~/dotfiles/ghostty/config` and `~/dotfiles/tmux/tmux.conf`.

```
┌─────────── Ghostty / iTerm / tmux ────────────┐
│ Neovim: notes.typ           │ tdf: notes.pdf  │
│  $ integral_0^1 f(x) dd x $ │  (live PDF)     │
│                             │                 │
└───────────────────────────────────────────────┘
```

## How it works

- **tinymist** (`lua/config/lsp.lua`) exports `file.pdf` next to `file.typ` on every
  change (`exportPdf = "onType"`); no saving needed.
- **tdf** shows that PDF in a split and reloads it when the file changes.
- Helpers: [`lua/core/typst.lua`](../lua/core/typst.lua).

## Keymaps (leader is `,`)

| Key | Action |
|-----|--------|
| `,tp` | Toggle the live PDF pane (tdf, split to the right). Focus stays in Neovim |
| `,tj` / `,tk` | Next / previous page in the PDF pane |
| `,tm` | Pin / unpin this file as the project's main file (multi-file documents) |
| `,tb` | Browser preview (typst-preview.nvim), which has click-to-jump between source and PDF |
| `<M-t>` | Toggle typstar snippets |
| `:TypstNew [name]` | New note from `templates/skeleton.typ` |

Inside the tdf pane (in tmux, focus it with your prefix `C-s` + arrow): `l`/`h` page,
`j`/`k` screen of pages, `g<num>` go to page, `/` search, `?` help, `q` quit.

## Troubleshooting

- **tmux pane stuck on "Loading...":** tdf asks the terminal how to draw images when it
  starts, so the tmux session must be attached to a terminal with graphics support.
  Close the pane and reopen it with `,tp`.
- **Ghostty or iTerm split fails:** check that macOS allows the app to be automated
  (System Settings > Privacy & Security > Automation).
- **Laggy on a big document:** change `exportPdf` back to `"onSave"` in `lua/config/lsp.lua`.
- **Multi-file project shows the wrong PDF:** pin the main file with `,tm`.
- **None of the three available:** `,tp` falls back to the browser preview.
- The PDF is rewritten constantly, so consider adding `*.pdf` to the project's `.gitignore`.
