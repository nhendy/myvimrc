-- Helpers for the in-editor Claude Code session (coder/claudecode.nvim, snacks
-- terminal provider). Keymaps live in config/keymaps.lua (category "ai", the
-- ,k family); the Claude-window-local keys are returned by M.term_keys() and
-- handed to snacks via claudecode's terminal.snacks_win_opts.
local M = {}

local function claude_bufnr()
  local ok, term = pcall(require, "claudecode.terminal")
  if not ok then
    return nil
  end
  local buf = term.get_active_terminal_bufnr()
  if buf and vim.api.nvim_buf_is_valid(buf) then
    return buf
  end
  return nil
end

local function is_editor_win(win)
  if not (win and win ~= 0 and vim.api.nvim_win_is_valid(win)) then
    return false
  end
  if vim.api.nvim_win_get_config(win).relative ~= "" then
    return false -- floating
  end
  local buf = vim.api.nvim_win_get_buf(win)
  return vim.bo[buf].buftype == ""
end

-- Focus Claude, starting it if needed. ClaudeCodeOpen (unlike ClaudeCodeFocus)
-- never hides an already-focused terminal.
function M.focus()
  vim.cmd("ClaudeCodeOpen")
end

-- Hide/show the split. The Claude process keeps running while hidden.
function M.toggle()
  vim.cmd("ClaudeCode")
end

-- ,kk: hide Claude if its split is visible in this tab; otherwise open (or
-- start) it and focus it.
function M.toggle_focus()
  local buf = claude_bufnr()
  if buf then
    local tab_wins = vim.api.nvim_tabpage_list_wins(0)
    for _, win in ipairs(vim.fn.win_findbuf(buf)) do
      if vim.tbl_contains(tab_wins, win) then
        M.toggle()
        return
      end
    end
  end
  M.focus()
end

-- Why a send would fail right now, or nil if it can go ahead.
local function send_blocker()
  if vim.bo.buftype == "terminal" then
    return "You're in a terminal window. Go back to the code window (<C-q> from Claude) and send from there."
  end
  local ok, cc = pcall(require, "claudecode")
  -- With no Claude terminal yet, let the plugin queue the mention and start one.
  -- With one open but unconnected, it would queue, then drop it after 10s.
  if ok and claude_bufnr() and not cc.is_claude_connected() then
    return "Claude is open but not connected to this Neovim, so nothing was sent. If it is still "
      .. "starting, try again in a moment. If it is showing a background session (`claude attach`), "
      .. "run `claude stop <id>` in a shell, then resume it with ,kr."
  end
  return nil
end

-- Send the visual selection to Claude, or the current line with { line = true }.
-- { focus = true } then jumps to Claude. Warns instead of failing late/silently.
function M.send(opts)
  opts = opts or {}
  local blocker = send_blocker()
  if blocker then
    vim.notify(blocker, vim.log.levels.WARN, { title = "Claude Code" })
    return
  end
  vim.cmd(opts.line and ".ClaudeCodeSend" or "ClaudeCodeSend")
  if opts.focus then
    M.focus()
  end
end

-- Leave the Claude window for the previous (or first) normal file window.
function M.back_to_editor()
  vim.cmd("stopinsert")
  local prev = vim.fn.win_getid(vim.fn.winnr("#"))
  if is_editor_win(prev) then
    vim.api.nvim_set_current_win(prev)
    return
  end
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if is_editor_win(win) then
      vim.api.nvim_set_current_win(win)
      return
    end
  end
  vim.cmd("wincmd p")
end

local function kill_session()
  local buf = claude_bufnr()
  if not buf then
    return
  end
  -- Drop claudecode's TermClose handler first: it reports any non-zero exit
  -- (ours is -1 from jobstop) as "[ERROR] Claude exited with code -1".
  -- (It lives in a snacks augroup, so delete it by id.)
  for _, au in ipairs(vim.api.nvim_get_autocmds({ event = "TermClose", buffer = buf })) do
    pcall(vim.api.nvim_del_autocmd, au.id)
  end
  local job = vim.b[buf].terminal_job_id
  if job then
    pcall(vim.fn.jobstop, job)
  end
  -- BufWipeout resets claudecode's terminal handle so the next open is fresh.
  pcall(vim.api.nvim_buf_delete, buf, { force = true })
end

-- Quit Claude: end the session and close its window.
function M.quit()
  kill_session()
end

-- Restart Claude with `args` ("--resume", "--continue", or nil for a fresh
-- session). Running `ClaudeCode --resume` while a session is alive would only
-- re-show the old terminal, so the live one is ended first (after confirming).
function M.restart(args)
  local function start()
    kill_session()
    vim.schedule(function()
      local cmd = "ClaudeCodeOpen" .. (args and (" " .. args) or "")
      vim.cmd(cmd)
    end)
  end

  if not claude_bufnr() then
    start()
    return
  end
  local label = args and ("Restart Claude with " .. args) or "Start a new Claude session"
  vim.ui.select({ "Yes", "No" }, { prompt = label .. "? The current session will end." }, function(choice)
    if choice == "Yes" then
      start()
    end
  end)
end

-- Send raw bytes to the job of the current terminal buffer.
local function send_raw(bytes)
  local job = vim.b.terminal_job_id
  if job then
    vim.api.nvim_chan_send(job, bytes)
  end
end

-- Buffer-local keys for the Claude terminal window, in snacks.win `keys` form.
function M.term_keys()
  return {
    -- Snacks' double-<Esc> detector delays every single Esc by 200ms.
    term_normal = false,
    -- Pass Esc straight to Claude (its vim mode + interrupt), overriding the
    -- global t-mode <Esc> -> <C-\><C-n> mapping in config/autocmds.lua.
    claude_esc = { "<Esc>", function() send_raw("\27") end, mode = "t", desc = "Esc to Claude" },
    claude_jk = { "jk", function() send_raw("\27") end, mode = "t", desc = "Claude vim NORMAL mode" },
    claude_back = { "<C-q>", M.back_to_editor, mode = { "t", "n" }, desc = "Back to editor" },
    q = { "q", M.toggle, mode = "n", desc = "Hide Claude split" },
  }
end

return M
