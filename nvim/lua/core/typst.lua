-- Typst in the terminal: a live PDF pane (tdf in a tmux split) next to Neovim,
-- inline math rendering toggle (snacks.image), and tinymist main-file pinning.
-- Keymaps: ,tp ,tb ,tj ,tk ,tm ,ti in config/keymaps.lua (category "typst").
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

local function pane_alive()
  if not state.pane then
    return false
  end
  local ok, out = tmux({ "display-message", "-p", "-t", state.pane, "#{pane_id}" })
  return ok and out == state.pane
end

local function close_pane()
  if pane_alive() then
    tmux({ "kill-pane", "-t", state.pane })
  end
  state.pane, state.pdf = nil, nil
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
  if not vim.env.TMUX then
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
  tmux({ "send-keys", "-t", state.pane, dir > 0 and "l" or "h" })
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

-- snacks.image has no on/off switch for a buffer, so ,ti makes its document
-- scan return nothing for buffers flagged with b:typst_math_off. The inline
-- renderer then removes the images already shown (and keeps them off).
local patched = false
local function patch_snacks()
  if patched then
    return true
  end
  local ok, doc = pcall(function()
    return require("snacks").image.doc
  end)
  if not ok or not doc then
    return false
  end
  local find_visible = doc.find_visible
  doc.find_visible = function(buf, cb)
    if vim.b[buf].typst_math_off then
      return cb({})
    end
    return find_visible(buf, cb)
  end
  patched = true
  return true
end

local function refresh_images(buf)
  local group = "snacks.image.inline." .. buf
  if pcall(vim.api.nvim_get_autocmds, { group = group }) then
    vim.api.nvim_exec_autocmds("BufWritePost", { group = group, buffer = buf })
  end
end

-- ,ti: toggle rendered math for this buffer.
function M.toggle_math()
  if not patch_snacks() then
    notify("snacks.image is not available", vim.log.levels.WARN)
    return
  end
  local buf = vim.api.nvim_get_current_buf()
  vim.b[buf].typst_math_off = not vim.b[buf].typst_math_off or nil
  refresh_images(buf)
  notify(vim.b[buf].typst_math_off and "Math rendering off" or "Math rendering on")
end

-- Close the tdf pane with Neovim so it doesn't linger in the tmux window.
vim.api.nvim_create_autocmd("VimLeavePre", {
  group = vim.api.nvim_create_augroup("TypstPdfPane", { clear = true }),
  callback = close_pane,
})

return M
