local env = require("config.env")
local vscode = require("core.vscode")
local bazel = require("core.bazel")
local uv = vim.uv or vim.loop

local M = {}

M.config_file_name = ".quickrun"
M.last_command = nil

M.default_commands = {
  c = function(file, args)
    local out = vim.fn.fnamemodify(file, ":r") .. ".out"
    return string.format("g++ -g %s -o %s && %s %s", vim.fn.shellescape(file), vim.fn.shellescape(out), vim.fn.shellescape(out), args or "")
  end,
  cpp = function(file, args)
    local out = vim.fn.fnamemodify(file, ":r") .. ".out"
    return string.format("g++ -g %s -o %s && %s %s", vim.fn.shellescape(file), vim.fn.shellescape(out), vim.fn.shellescape(out), args or "")
  end,
  go = function(file, args)
    return string.format("go run %s %s", vim.fn.shellescape(file), args or "")
  end,
  py = function(file, args)
    local module = M.path_to_python_module(file)
    local cmd_prefix = M.python_prefix(file)
    return string.format("%s %s %s", cmd_prefix, module, args or "")
  end,
  mojo = function(file, args)
    return string.format("mojo %s %s", vim.fn.shellescape(file), args or "")
  end,
  sh = function(file, args)
    return string.format("bash %s %s", vim.fn.shellescape(file), args or "")
  end,
  rs = function(file, args)
    local out = vim.fn.fnamemodify(file, ":r") .. ".rust_bin"
    return string.format("rustc %s -o %s && %s %s", vim.fn.shellescape(file), vim.fn.shellescape(out), vim.fn.shellescape(out), args or "")
  end,
}

local function trim(s)
  return (s or ""):gsub("^%s+", ""):gsub("%s+$", "")
end

local function file_exists(path)
  return uv.fs_stat(path) ~= nil
end

local function shell_single_quote(text)
  return "'" .. tostring(text):gsub("'", [['"'"']]) .. "'"
end

function M.find_project_root(file)
  local markers = { "uv.lock", "pyproject.toml", ".python-version", ".git" }
  local dir = vim.fn.fnamemodify(file, ":p:h")

  while dir and dir ~= "/" and dir ~= "." do
    for _, marker in ipairs(markers) do
      local candidate = dir .. "/" .. marker
      if file_exists(candidate) then
        return dir
      end
    end

    local parent = vim.fn.fnamemodify(dir, ":h")
    if parent == dir then
      break
    end
    dir = parent
  end

  return vim.fn.getcwd()
end

function M.python_prefix(file)
  local root = M.find_project_root(file)
  local has_uv_lock = file_exists(root .. "/uv.lock")
  local has_python_version = file_exists(root .. "/.python-version")
  local has_pyproject = file_exists(root .. "/pyproject.toml")

  if (has_uv_lock or has_python_version or has_pyproject) and vim.fn.executable("uv") == 1 then
    return "uv run python -m"
  end

  return "python3 -m"
end

function M.path_to_python_module(file)
  local root = M.find_project_root(file)
  local rel = vim.fn.fnamemodify(file, ":.")

  if root and root ~= "" then
    local prefix = root .. "/"
    if file:sub(1, #prefix) == prefix then
      rel = file:sub(#prefix + 1)
    end
  end

  rel = rel:gsub("\\", "/")
  rel = rel:gsub("%.py$", "")
  rel = rel:gsub("/", ".")
  rel = rel:gsub("^%.*", "")

  if rel == "" then
    rel = vim.fn.fnamemodify(file, ":t:r")
  end

  return rel
end

function M.find_config_command()
  local path = vim.fn.getcwd() .. "/" .. M.config_file_name
  if not file_exists(path) then
    return nil
  end

  local lines = vim.fn.readfile(path)
  return trim(table.concat(lines, " "))
end

function M.build_default_command(opts)
  opts = opts or {}
  local file = opts.file or vim.api.nvim_buf_get_name(0)
  local args = trim(opts.args or "")
  local ext = opts.filetype or vim.fn.fnamemodify(file, ":e")

  if ext == "python" then
    ext = "py"
  end

  local builder = M.default_commands[ext]
  if not builder then
    return nil, string.format("No QuickRun command configured for file type '%s'", ext)
  end

  return builder(file, args)
end

function M.run_in_vsplit_terminal(command)
  M.last_command = command
  local wrapped = string.format(
    "printf 'QuickRun command: %%s\\n\\n' %s; %s",
    shell_single_quote(command),
    command
  )

  vim.cmd("vsplit")
  vim.cmd("enew")
  vim.bo.bufhidden = "wipe"
  vim.bo.buflisted = false
  vim.fn.termopen(wrapped)
  vim.cmd("startinsert")
end

-- VS Code / Cursor: same command, run in a terminal split to the right.
function M.run_in_vscode_terminal(command)
  M.last_command = command
  vscode.run_in_side_terminal(command)
end

function M.show_last_command()
  if not M.last_command then
    vim.notify("No QuickRun command has been run yet", vim.log.levels.INFO)
    return
  end
  vim.notify("Last QuickRun command: " .. M.last_command, vim.log.levels.INFO)
end

-- Where the current file lives and how to look at its filesystem: the local
-- disk in nvim, VS Code's fs API in Cursor/VS Code (correct over Remote-SSH).
local function local_context()
  local file = vim.api.nvim_buf_get_name(0)
  if file == "" then
    return nil
  end
  return {
    file = vim.fn.fnamemodify(file, ":p"),
    cwd = vim.fn.getcwd(),
    exists = function(paths)
      local found = {}
      for _, path in ipairs(paths) do
        if file_exists(path) then
          found[path] = true
        end
      end
      return found
    end,
    read = function(path)
      if not file_exists(path) then
        return nil
      end
      return table.concat(vim.fn.readfile(path), "\n")
    end,
  }
end

function M.context()
  if env.is_vscode then
    return vscode.file_context()
  end
  return local_context()
end

local PYTHON_ROOT_MARKERS = { "uv.lock", "pyproject.toml", ".python-version", ".git" }
local UV_MARKERS = { "uv.lock", "pyproject.toml", ".python-version" }

-- Nearest project root above the file (same markers as find_project_root) and
-- whether it is a uv project, in one filesystem round trip.
local function python_project(ctx)
  local dirs = bazel.ancestors(ctx.file)
  local probe = {}
  for _, dir in ipairs(dirs) do
    for _, name in ipairs(PYTHON_ROOT_MARKERS) do
      table.insert(probe, dir .. "/" .. name)
    end
  end
  local found = ctx.exists(probe)
  for _, dir in ipairs(dirs) do
    for _, name in ipairs(PYTHON_ROOT_MARKERS) do
      if found[dir .. "/" .. name] then
        local is_uv = false
        for _, marker in ipairs(UV_MARKERS) do
          is_uv = is_uv or found[dir .. "/" .. marker] or false
        end
        -- Locally we can also check uv is installed; remotely, trust the markers.
        if is_uv and not env.is_vscode then
          is_uv = vim.fn.executable("uv") == 1
        end
        return dir, is_uv
      end
    end
  end
  return ctx.cwd or vim.fs.dirname(ctx.file), false
end

local function relative_to(path, root)
  if path:sub(1, #root + 1) == root .. "/" then
    return path:sub(#root + 2)
  end
  return path
end

local function python_command(ctx, mode, args)
  local root, is_uv = python_project(ctx)
  local rel = relative_to(ctx.file, root)
  local cd = "cd " .. vim.fn.shellescape(root) .. " && "
  if mode == "test" then
    local runner = is_uv and "uv run pytest" or "pytest"
    return cd .. string.format("%s %s %s", runner, vim.fn.shellescape(rel), args)
  end
  local module = rel:gsub("%.py$", ""):gsub("/", ".")
  local prefix = is_uv and "uv run python -m" or "python3 -m"
  return cd .. string.format("%s %s %s", prefix, module, args)
end

local function test_command(ctx, ext, args)
  local dir = vim.fn.shellescape(vim.fs.dirname(ctx.file))
  if ext == "go" then
    return string.format("cd %s && go test . %s", dir, args)
  end
  if ext == "rs" then
    return string.format("cd %s && cargo test %s", dir, args)
  end
  return nil, string.format("No QuickTest command for file type '%s'", ext)
end

-- Build the shell command for the current file.
--   mode = "run"  (,r / ,R): .quickrun override > Bazel target > per-language
--   mode = "test" (,T):      Bazel *_test targets > pytest / go test / cargo test
-- For Bazel, args typed at the prompt may be "BAZEL_FLAGS -- PROGRAM_ARGS".
function M.build_command(opts, mode)
  opts = opts or {}
  mode = mode or "run"
  local ctx = M.context()
  if not ctx then
    return nil, "QuickRun: current buffer has no file"
  end
  local args = trim(opts.args or "")

  if mode == "run" and ctx.cwd then
    local override = ctx.read(ctx.cwd .. "/" .. M.config_file_name)
    if override and trim(override) ~= "" then
      local cmd = trim((override:gsub("\n", " ")))
      return args ~= "" and (cmd .. " " .. args) or cmd
    end
  end

  if not opts.filetype then
    local info = bazel.detect(ctx)
    if info then
      return bazel.command(info, bazel.load_config(ctx, info.root), mode, args)
    end
  end

  local ext = opts.filetype or vim.fn.fnamemodify(ctx.file, ":e")
  if ext == "python" then
    ext = "py"
  end
  if ext == "py" then
    return python_command(ctx, mode, args)
  end
  if mode == "test" then
    return test_command(ctx, ext, args)
  end
  return M.build_default_command({ file = ctx.file, args = args, filetype = ext })
end

local function execute(opts, mode)
  local command, err = M.build_command(opts, mode)
  if not command then
    vim.notify(err, vim.log.levels.ERROR)
    return
  end
  if env.is_vscode then
    M.run_in_vscode_terminal(command)
  else
    M.run_in_vsplit_terminal(command)
  end
end

function M.run(opts)
  execute(opts, "run")
end

function M.test(opts)
  execute(opts, "test")
end

return M
