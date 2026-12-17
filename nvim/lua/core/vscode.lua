-- Thin bridge to VS Code / Cursor when running under the vscode-neovim
-- extension. Outside VS Code the `vscode` module does not exist, so `api` is nil
-- and every helper here is a no-op; keymap specs that use these helpers are
-- gated on `env.is_vscode` anyway.
local env = require("config.env")

local api = env.is_vscode and require("vscode") or nil

local M = {}

-- Fire a VS Code command asynchronously.
function M.run(name, args)
  if not api then
    return
  end
  local opts = {}
  if args ~= nil then
    opts.args = args
  end
  api.action(name, opts)
end

-- Fire a VS Code command and wait for it to finish (use when a later command
-- depends on the first one's effect, e.g. creating a terminal then typing in it).
function M.run_sync(name, args)
  if not api then
    return
  end
  local opts = {}
  if args ~= nil then
    opts.args = args
  end
  return api.call(name, opts)
end

-- Run a JS snippet in the VS Code extension host and return its result. The
-- snippet sees a `vscode` global and may use `await`.
-- `code` is a JS string, or { js, args } to expose `args` to the snippet.
function M.eval_sync(code, timeout)
  if not api then
    return nil
  end
  local opts = {}
  if type(code) == "table" then
    opts.args = code[2]
    code = code[1]
  end
  return api.eval(code, opts, timeout or 5000)
end

-- Filesystem view of the active editor's file, through VS Code's fs API. This is
-- what makes QuickRun correct over Remote-SSH: nvim only sees remote files as
-- `vscode-remote://...` buffer names, and its own fs calls hit the local disk.
-- Paths below are plain POSIX paths on whatever machine holds the file.
local CONTEXT_JS = [[
const ed = vscode.window.activeTextEditor;
if (!ed) { return null; }
const uri = ed.document.uri;
const wf = vscode.workspace.getWorkspaceFolder(uri);
return { file: uri.path, cwd: wf ? wf.uri.path : null };
]]

local EXISTS_JS = [[
const base = vscode.window.activeTextEditor.document.uri;
return await Promise.all(args.map(async (p) => {
  try { await vscode.workspace.fs.stat(base.with({ path: p })); return true; } catch (e) { return false; }
}));
]]

local READ_JS = [[
const base = vscode.window.activeTextEditor.document.uri;
try {
  return new TextDecoder().decode(await vscode.workspace.fs.readFile(base.with({ path: args })));
} catch (e) { return null; }
]]

-- { file = <abs path>, cwd = <workspace folder or nil>, exists = fn, read = fn }
-- `exists(paths)` takes a list and returns a set of the ones that exist, in a
-- single round trip.
function M.file_context()
  local info = M.eval_sync(CONTEXT_JS)
  if not info or not info.file then
    return nil
  end
  return {
    file = info.file,
    cwd = info.cwd ~= vim.NIL and info.cwd or nil,
    exists = function(paths)
      local found = {}
      if #paths == 0 then
        return found
      end
      local results = M.eval_sync({ EXISTS_JS, paths })
      for i, path in ipairs(paths) do
        if results and results[i] then
          found[path] = true
        end
      end
      return found
    end,
    read = function(path)
      local text = M.eval_sync({ READ_JS, path })
      if text == nil or text == vim.NIL then
        return nil
      end
      return text
    end,
  }
end

-- Return a closure suitable as a keymap rhs.
function M.action(name, args)
  return function()
    M.run(name, args)
  end
end

-- Like `action`, but args are computed at key-press time (e.g. word under cursor).
function M.action_with(name, make_args)
  return function()
    M.run(name, make_args())
  end
end

-- Open a fresh terminal in an editor split to the right (the VS Code analogue of
-- `:vsplit | terminal`) and type `command` into it. When `submit` is false the
-- command is left on the prompt so extra args can be typed before <Enter>.
function M.run_in_side_terminal(command, submit)
  M.run_sync("workbench.action.createTerminalEditorSide")
  local text = command
  if submit ~= false then
    text = text .. "\n"
  end
  M.run("workbench.action.terminal.sendSequence", { text = text })
end

return M
