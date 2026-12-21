-- Typst in the terminal: a live PDF pane (tdf in a tmux split) next to Neovim,
-- and tinymist main-file pinning.
-- Keymaps: ,tp ,tb ,tj ,tk ,tm in config/keymaps.lua (category "typst").
-- See docs/typst.md.
local M = {}

local state = { pane = nil, pdf = nil }

local function notify(msg, level)
  vim.notify(msg, level or vim.log.levels.INFO, { title = "Typst" })
end

-- The document being previewed: the pinned main file (,tm), else this buffer.
local function main_file()
  if vim.g.typst_main and vim.uv.fs_stat(vim.g.typst_main) then
    return vim.g.typst_main
  end
  local file = vim.api.nvim_buf_get_name(0)
  if file:match("%.typ$") then
    return file
  end
  return nil
end
local function tmux(args)
  local res = vim.system(vim.list_extend({ "tmux" }, args), { text = true }):wait()
  return res.code == 0, vim.trim(res.stdout or "")
end

local function applescript(lines)
  local args = { "osascript" }
  for _, line in ipairs(lines) do
    vim.list_extend(args, { "-e", line })
  end
  local res = vim.system(args, { text = true }):wait()
  return res.code == 0, vim.trim(res.stdout or ""), vim.trim(res.stderr or "")
end

local function apple_quote(s)
  return '"' .. s:gsub("\\", "\\\\"):gsub('"', '\\"') .. '"'
end

local function ghostty_front()
  if vim.fn.has("mac") == 0 then return false end
  local ok, out = applescript({ 'tell application "Ghostty" to get frontmost' })
  return ok and out == "true"
end

local function iterm_front()
  if vim.fn.has("mac") == 0 then return false end
  local ok, out = applescript({ 'tell application "iTerm" to get frontmost' })
  return ok and out == "true"
end

local function iterm_action(id, action)
  return applescript({
    'tell application "iTerm"',
    'repeat with w in windows',
    'repeat with t in tabs of w',
    'if exists session id ' .. apple_quote(id) .. ' of t then',
    'tell session id ' .. apple_quote(id) .. ' of t to ' .. action,
    'return "true"',
    'end if',
    'end repeat',
    'end repeat',
    'return "false"',
    'end tell',
  })
end

local function pane_alive()
  if not state.pane then return false end
  if state.backend == "ghostty" then
    local ok, out = applescript({ 'tell application "Ghostty"', 'return exists terminal id ' .. apple_quote(state.pane), 'end tell' })
    return ok and out == "true"
  elseif state.backend == "iterm" then
    local ok, out = iterm_action(state.pane, "get id")
    return ok and out == "true"
  end
  local ok, out = tmux({ "display-message", "-p", "-t", state.pane, "#{pane_id}" })
  return ok and out == state.pane
end

local function close_pane()
  if pane_alive() then
    if state.backend == "ghostty" then
      local ok, _, err = applescript({ 'tell application "Ghostty"', 'close terminal id ' .. apple_quote(state.pane), 'end tell' })
      if not ok then notify("Ghostty close failed: " .. err, vim.log.levels.ERROR) end
    elseif state.backend == "iterm" then
      local ok, _, err = iterm_action(state.pane, "close")
      if not ok then notify("iTerm close failed: " .. err, vim.log.levels.ERROR) end
    else
      tmux({ "kill-pane", "-t", state.pane })
    end
  end
  state.pane, state.pdf, state.backend = nil, nil, nil
end

-- tinymist only exports after the first change, so make sure a PDF exists
-- before tdf opens it. --root mirrors tinymist (project root = git root).
local function ensure_pdf(main, pdf)
  if vim.uv.fs_stat(pdf) then
    return true
  end
  local root = vim.fs.root(main, ".git") or vim.fs.dirname(main)
  local res = vim.system({ "typst", "compile", "--root", root, main, pdf }, { text = true }):wait()
  if res.code ~= 0 then
    notify("typst compile failed:\n" .. (res.stderr or ""), vim.log.levels.ERROR)
    return false
  end
  return true
end

-- ,tp: open/close the tdf pane on the right of this tmux window. Focus stays
-- in Neovim; tinymist rewrites the PDF as you type and tdf reloads it.
function M.toggle_pdf()
  if pane_alive() then
    close_pane()
    return
  end
  local use_ghostty = ghostty_front()
  local use_iterm = not use_ghostty and iterm_front()
  if not vim.env.TMUX and not use_ghostty and not use_iterm then
    notify("Not inside tmux; opening the browser preview instead")
    vim.cmd("TypstPreviewToggle")
    return
  end
  local main = main_file()
  if not main then
    notify("Not a Typst file (and no main file pinned with ,tm)", vim.log.levels.WARN)
    return
  end
  local pdf = main:gsub("%.typ$", ".pdf")
  if not ensure_pdf(main, pdf) then
    return
  end
  if use_ghostty then
    local tdf = vim.fn.exepath("tdf")
    if tdf == "" then
      notify("tdf not found", vim.log.levels.ERROR)
      return
    end
    local command = vim.fn.shellescape(tdf) .. " -f " .. vim.fn.shellescape(pdf)
    local ok, out, err = applescript({
      'tell application "Ghostty"',
      'set t to focused terminal of selected tab of front window',
      'set cfg to new surface configuration',
      'set command of cfg to ' .. apple_quote(command),
      'set p to split t direction right with configuration cfg',
      'focus t',
      'return id of p',
      'end tell',
    })
    if not ok or out == "" then
      notify("Ghostty split failed: " .. err, vim.log.levels.ERROR)
      return
    end
    state.pane, state.pdf, state.backend = out, pdf, "ghostty"
    return
  end

  if use_iterm then
    local tdf = vim.fn.exepath("tdf")
    if tdf == "" then
      notify("tdf not found", vim.log.levels.ERROR)
      return
    end
    local command = "exec " .. vim.fn.shellescape(tdf) .. " -f " .. vim.fn.shellescape(pdf)
    local ok, out, err = applescript({
      'tell application "iTerm"',
      'set sourceSession to current session of current window',
      'tell sourceSession to set previewSession to (split vertically with default profile)',
      'tell previewSession to write text ' .. apple_quote(command),
      'tell sourceSession to select',
      'return id of previewSession',
      'end tell',
    })
    if not ok or out == "" then
      notify("iTerm split failed: " .. err, vim.log.levels.ERROR)
      return
    end
    state.pane, state.pdf, state.backend = out, pdf, "iterm"
    return
  end


  local ok, out = tmux({
    "split-window", "-h", "-d", "-l", "45%", "-P", "-F", "#{pane_id}",
    "-t", vim.env.TMUX_PANE or "",
    "tdf -f " .. vim.fn.shellescape(pdf),
  })
  if not ok then
    notify("tmux split-window failed: " .. out, vim.log.levels.ERROR)
    return
  end
  state.pane, state.pdf = out, pdf
end

-- ,tj / ,tk: flip pages in the tdf pane without leaving Neovim.
function M.page(dir)
  if not pane_alive() then
    notify("PDF pane is not open (,tp)", vim.log.levels.WARN)
    return
  end
  if state.backend == "ghostty" then
    local key = dir > 0 and "l" or "h"
    local ok, _, err = applescript({
      'tell application "Ghostty"',
      'send key ' .. apple_quote(key) .. ' to terminal id ' .. apple_quote(state.pane),
      'end tell',
    })
    if not ok then notify("Ghostty page failed: " .. err, vim.log.levels.ERROR) end
  elseif state.backend == "iterm" then
    local key = dir > 0 and "l" or "h"
    local ok, _, err = iterm_action(state.pane, "write text " .. apple_quote(key) .. " newline NO")
    if not ok then notify("iTerm page failed: " .. err, vim.log.levels.ERROR) end
  else
    tmux({ "send-keys", "-t", state.pane, dir > 0 and "l" or "h" })
  end
end

-- ,tm: pin this file as the project's main document. tinymist then compiles
-- (and exports the PDF of) this file while you edit any included file, and
-- ,tp previews it.
function M.pin_main()
  local file = vim.api.nvim_buf_get_name(0)
  if not file:match("%.typ$") then
    notify("Not a Typst file", vim.log.levels.WARN)
    return
  end
  local unpin = vim.g.typst_main == file
  vim.g.typst_main = (not unpin) and file or nil
  for _, client in ipairs(vim.lsp.get_clients({ name = "tinymist" })) do
    client:exec_cmd({ title = "pin", command = "tinymist.pinMain", arguments = { vim.g.typst_main or vim.NIL } })
  end
  if pane_alive() then
    close_pane()
    M.toggle_pdf()
  end
  notify(unpin and "Unpinned main file" or ("Main file: " .. vim.fn.fnamemodify(file, ":~:.")))
end

-- Close the tdf pane with Neovim so it doesn't linger in the tmux window.
vim.api.nvim_create_autocmd("VimLeavePre", {
  group = vim.api.nvim_create_augroup("TypstPdfPane", { clear = true }),
  callback = close_pane,
})

return M
