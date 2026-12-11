local logger = require("logger")
local fs = require("fs")
local json = require("json")

local M = {}

local function home()
  return os.getenv("HOME") or ""
end

local function macprot_runtimes_root()
  return home() .. "/Library/Application Support/MacProt/Runtimes"
end

local function macprot_compat_root()
  return home() .. "/Library/Application Support/Steam/compatibilitytools.d"
end

local function exists(path)
  local ok, stat = pcall(fs.stat, path)
  return ok and stat ~= nil
end

local function read_json(path)
  local ok, content = pcall(fs.read, path)
  if not ok or not content then return nil end
  local ok2, data = pcall(json.decode, content)
  if not ok2 then return nil end
  return data
end

local function list_dirs(path)
  local out = {}
  local ok, entries = pcall(fs.readDir, path)
  if not ok or type(entries) ~= "table" then return out end
  for _, e in ipairs(entries) do
    local p = path .. "/" .. e
    local ok2, stat = pcall(fs.stat, p)
    if ok2 and stat and stat.isDirectory then
      table.insert(out, e)
    end
  end
  table.sort(out)
  return out
end

function M.GetStatus()
  local runtimes = {}
  for _, name in ipairs(list_dirs(macprot_runtimes_root())) do
    local meta = read_json(macprot_runtimes_root() .. "/" .. name .. "/MacProtInfo.json")
    table.insert(runtimes, {
      tag = name,
      path = macprot_runtimes_root() .. "/" .. name,
      installedAt = meta and meta.installedAt or nil,
      icd = meta and meta.icd or nil,
    })
  end

  local tools = {}
  local root = macprot_compat_root()
  for _, name in ipairs(list_dirs(root)) do
    if string.sub(name, 1, 11) == "MacProton -" then
      local meta = read_json(root .. "/" .. name .. "/MacProtTool.json")
      table.insert(tools, {
        name = name,
        path = root .. "/" .. name,
        baseName = meta and meta.baseName or name,
        runtimePath = meta and meta.runtimePath or nil,
        wine = meta and meta.wine or nil,
      })
    end
  end

  local steamCompat = exists(root)
  return {
    ok = true,
    platform = "macos",
    steamCompatRoot = root,
    steamCompatExists = steamCompat,
    runtimes = runtimes,
    tools = tools,
    note = "MacProt no modifica EFI/NVRAM/SIP. Solo registra tools en compatibilitytools.d y usa el ICD NVK de NullMoth."
  }
end

function M.Log(msg)
  logger.info("[MacProtCompat] " .. tostring(msg))
  return true
end

return M
