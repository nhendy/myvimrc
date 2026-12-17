-- Bazel support for QuickRun: find the package/workspace that owns a file and
-- build the shell command that runs or tests the target(s) using it.
--
-- Everything here is pure: filesystem access comes in through a context
-- (`ctx.exists(paths) -> set`, `ctx.read(path) -> string|nil`) so the same
-- logic works on the local disk (nvim) and through VS Code's fs API (Cursor /
-- VS Code, including Remote-SSH). Target lookup happens in the shell via
-- `bazel query`, i.e. on the machine that has the code.
local M = {}

M.ROOT_MARKERS = { "MODULE.bazel", "WORKSPACE.bazel", "WORKSPACE" }
M.BUILD_FILES = { "BUILD.bazel", "BUILD" }
M.CONFIG_FILE = ".quickrun.json"

-- Per-workspace overrides come from <bazel root>/.quickrun.json, e.g.
--   {
--     "bazel": "bazelisk",
--     "flags": ["--config=dev"],            // every bazel command
--     "run_flags": ["-c", "opt"],           // bazel run only
--     "test_flags": ["--test_output=all"],  // bazel test only
--     "args": ["--verbose"],                // default program args for run
--     "test_args": ["-k", "smoke"]          // default --test_arg values for test
--   }
-- Args typed at the ,R / ,rt prompt replace these defaults.
M.defaults = {
  bazel = "bazel",
  flags = {},
  run_flags = {},
  test_flags = { "--test_output=errors" },
  args = {},
  test_args = {},
}

local function join(dir, name)
  if dir == "/" then
    return "/" .. name
  end
  return dir .. "/" .. name
end

-- Directories from the file's own directory up to "/".
function M.ancestors(file)
  local dirs = {}
  local dir = vim.fs.dirname(file)
  while dir and dir ~= "" do
    table.insert(dirs, dir)
    local parent = vim.fs.dirname(dir)
    if parent == dir then
      break
    end
    dir = parent
  end
  return dirs
end

local function first_dir_with(dirs, found, names)
  for _, dir in ipairs(dirs) do
    for _, name in ipairs(names) do
      if found[join(dir, name)] then
        return dir
      end
    end
  end
  return nil
end

-- Returns { root, package, file_label, build_file } or nil when the file is
-- not inside a Bazel package. `package` is "" for the root package and
-- `file_label` is the file's path relative to its package (its label name).
function M.detect(ctx)
  local dirs = M.ancestors(ctx.file)
  local probe = {}
  for _, dir in ipairs(dirs) do
    for _, name in ipairs(M.BUILD_FILES) do
      table.insert(probe, join(dir, name))
    end
    for _, name in ipairs(M.ROOT_MARKERS) do
      table.insert(probe, join(dir, name))
    end
  end
  local found = ctx.exists(probe)

  local package_dir = first_dir_with(dirs, found, M.BUILD_FILES)
  local root = first_dir_with(dirs, found, M.ROOT_MARKERS)
  if not package_dir or not root then
    return nil
  end
  if package_dir ~= root and package_dir:sub(1, #root + 1) ~= join(root, "") then
    return nil
  end

  local package = package_dir == root and "" or package_dir:sub(#root + 2)
  local file_label = ctx.file:sub(#package_dir + 2)
  local basename = vim.fs.basename(ctx.file)
  return {
    root = root,
    package = package,
    file_label = file_label,
    build_file = vim.tbl_contains(M.BUILD_FILES, basename),
  }
end

function M.load_config(ctx, root)
  local cfg = vim.deepcopy(M.defaults)
  local text = ctx.read(join(root, M.CONFIG_FILE))
  if not text then
    return cfg
  end
  local ok, user = pcall(vim.json.decode, text)
  if not ok or type(user) ~= "table" then
    vim.notify("QuickRun: ignoring invalid " .. join(root, M.CONFIG_FILE), vim.log.levels.WARN)
    return cfg
  end
  for key, value in pairs(user) do
    cfg[key] = value
  end
  return cfg
end

-- "FLAGS -- ARGS" -> bazel flags, program args (mirrors `bazel run X -- args`).
-- Without a standalone "--", everything is program args.
function M.split_input(input)
  local words = vim.split(vim.trim(input or ""), "%s+", { trimempty = true })
  for i, word in ipairs(words) do
    if word == "--" then
      return vim.list_slice(words, 1, i - 1), vim.list_slice(words, i + 1)
    end
  end
  return {}, words
end

-- Quote only when needed so the echoed command stays readable.
local function sh(word)
  if word:match("^[%w%-%._/=:@,+%%]+$") then
    return word
  end
  return vim.fn.shellescape(word)
end

local function shell_join(words)
  return table.concat(vim.tbl_map(sh, words), " ")
end

local function flags(...)
  local out = {}
  for _, list in ipairs({ ... }) do
    vim.list_extend(out, list)
  end
  return out
end

-- //pkg:* universe; rdeps restricted to the package keeps queries fast.
function M.query(info, kind, depth)
  local pkg = "//" .. info.package
  local universe = pkg .. ":*"
  if info.build_file then
    return string.format("kind(\"%s\", %s)", kind, universe)
  end
  local file = pkg .. ":" .. info.file_label
  local depth_arg = depth and (", " .. depth) or ""
  return string.format("kind(\"%s\", rdeps(%s, %s%s))", kind, universe, file, depth_arg)
end

local function query_cmd(cfg, expr)
  return string.format("%s query --output=label %s 2>/dev/null", cfg.bazel, vim.fn.shellescape(expr))
end

local function owner_desc(info)
  if info.build_file then
    return "//" .. info.package
  end
  return "//" .. info.package .. ":" .. info.file_label
end

-- `mode` is "run" (binary that owns the file; falls back to its test) or
-- "test" (every *_test in the package that depends on the file).
function M.command(info, cfg, mode, input)
  local extra_flags, input_args = M.split_input(input)
  local default_args = mode == "test" and cfg.test_args or cfg.args
  local args = #input_args > 0 and input_args or (default_args or {})
  local bazel = cfg.bazel
  local run_flags = shell_join(flags(cfg.flags, cfg.run_flags, extra_flags))
  local test_flags = shell_join(flags(cfg.flags, cfg.test_flags, extra_flags))
  local test_args = shell_join(vim.tbl_map(function(a)
    return "--test_arg=" .. a
  end, args))
  local cd = "cd " .. sh(info.root)

  local function invoke(verb, flag_str, targets, tail)
    local parts = { bazel, verb }
    if flag_str ~= "" then
      table.insert(parts, flag_str)
    end
    table.insert(parts, targets)
    if tail and tail ~= "" then
      table.insert(parts, tail)
    end
    local line = table.concat(parts, " ")
    local shown = line:gsub("\"", "\\\"")
    return string.format("echo \"+ %s\"; %s", shown, line)
  end

  if mode == "test" then
    local q = query_cmd(cfg, M.query(info, ".*_test"))
    return table.concat({
      cd,
      " && t=$(" .. q .. " | tr '\\n' ' ')",
      "; if [ -n \"${t// /}\" ]; then " .. invoke("test", test_flags, "$t", test_args),
      "; else echo 'QuickRun: no *_test in //" .. info.package .. " depends on " .. owner_desc(info) .. "'; fi",
    })
  end

  local q_bin = query_cmd(cfg, M.query(info, ".*_binary", info.build_file and nil or 1)) .. " | head -n 1"
  local q_test = query_cmd(cfg, M.query(info, ".*_test", info.build_file and nil or 1)) .. " | head -n 1"
  local run_tail = #args > 0 and ("-- " .. shell_join(args)) or ""
  return table.concat({
    cd,
    " && t=$(" .. q_bin .. ")",
    "; if [ -n \"$t\" ]; then " .. invoke("run", run_flags, "\"$t\"", run_tail),
    "; elif t=$(" .. q_test .. ") && [ -n \"$t\" ]; then " .. invoke("test", test_flags, "\"$t\"", test_args),
    "; else echo 'QuickRun: no *_binary or *_test owns " .. owner_desc(info) .. "'; fi",
  })
end

return M
