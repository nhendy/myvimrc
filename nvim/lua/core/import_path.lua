-- Current file as an import path, so `import <paste>` / `require("<paste>")`
-- just works. Bound to <leader>ci (next to <leader>cr = copy relative path).
--
--   python      a/b/c.py           -> a.b.c   (relative to cwd, cwd itself excluded;
--                                              outside cwd: above the topmost
--                                              __init__.py package, else the
--                                              pyproject/setup dir, minus src/)
--   lua         .../lua/core/x.lua -> core.x  (init.lua -> its directory)
--   go          dir of the file    -> <go.mod module>/<dir>
--   rust        src/a/b.rs         -> crate::a::b (mod.rs/lib.rs/main.rs handled)
--   js/ts/etc.  path relative to cwd, extension and /index dropped
--   anything else: path relative to cwd
local M = {}

local function find_up(dir, names)
  local found = vim.fs.find(names, { path = dir, upward = true })[1]
  return found and vim.fs.dirname(found) or nil
end

local function rel(path, root)
  return path:sub(#root + 2)
end

local function strip_ext(p)
  return (p:gsub("%.[^./]+$", ""))
end

local function python(file)
  -- Files under Neovim's cwd import relative to it (cwd itself excluded):
  -- nvim opened in jaxlit/, jaxlit/common/array.py -> common.array.
  local cwd = vim.fs.normalize(vim.fn.getcwd())
  if file:find(cwd .. "/", 1, true) == 1 then
    return (strip_ext(rel(file, cwd)):gsub("/__init__$", ""):gsub("/", "."))
  end
  -- Outside cwd: guess the import root from the package layout.
  local dir = vim.fs.dirname(file)
  local root
  -- Climb while the directory is a regular package.
  local d = dir
  while vim.uv.fs_stat(d .. "/__init__.py") do
    root = vim.fs.dirname(d)
    d = root
  end
  if not root then
    root = find_up(dir, { "pyproject.toml", "setup.py", "setup.cfg", ".git" }) or vim.fn.getcwd()
    if vim.uv.fs_stat(root .. "/src") and file:find(root .. "/src/", 1, true) == 1 then
      root = root .. "/src"
    end
  end
  local mod = strip_ext(rel(file, root)):gsub("/__init__$", ""):gsub("/", ".")
  return mod
end

local function lua_mod(file)
  local after = file:match(".*/lua/(.+)%.lua$")
  if not after then
    return nil
  end
  return (after:gsub("/init$", ""):gsub("/", "."))
end

local function go(file)
  local root = find_up(vim.fs.dirname(file), { "go.mod" })
  if not root then
    return nil
  end
  local module
  for line in io.lines(root .. "/go.mod") do
    module = line:match("^module%s+(%S+)")
    if module then
      break
    end
  end
  if not module then
    return nil
  end
  local dir = vim.fs.dirname(file)
  return dir == root and module or module .. "/" .. rel(dir, root)
end

local function rust(file)
  local root = find_up(vim.fs.dirname(file), { "Cargo.toml" })
  if not root or file:find(root .. "/src/", 1, true) ~= 1 then
    return nil
  end
  local p = strip_ext(rel(file, root .. "/src")):gsub("/mod$", "")
  if p == "lib" or p == "main" then
    return "crate"
  end
  return "crate::" .. p:gsub("/", "::")
end

local function js(file)
  return (strip_ext(vim.fn.fnamemodify(file, ":.")):gsub("/index$", ""))
end

local by_ft = {
  python = python,
  lua = lua_mod,
  go = go,
  rust = rust,
  javascript = js,
  javascriptreact = js,
  typescript = js,
  typescriptreact = js,
}

function M.get()
  local file = vim.api.nvim_buf_get_name(0)
  if file == "" then
    return nil
  end
  file = vim.fs.normalize(file)
  local fn = by_ft[vim.bo.filetype]
  return (fn and fn(file)) or vim.fn.fnamemodify(file, ":.")
end

function M.copy()
  local s = M.get()
  if not s then
    vim.notify("Buffer has no file name", vim.log.levels.WARN)
    return
  end
  for _, reg in ipairs({ "*", "+", '"' }) do
    vim.fn.setreg(reg, s)
  end
  vim.notify(s)
end

return M
