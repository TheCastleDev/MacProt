local millennium = require("millennium")
local fs = require("fs")
local utils = require("utils")

local PLUGIN_NAME = "MacProt Compatibility"
local WINDOWS_PLATFORM_LINE = "@sSteamCmdForcePlatformType windows"
local COMPAT_GATE = '(0,h.CI)()&&Rr.push({title:(0,d.we)("#AppProperties_CompatibilityPage")'
local ENABLED_COMPAT_GATE = 'true&&Rr.push({title:(0,d.we)("#AppProperties_CompatibilityPage")'

local function home() return os.getenv("HOME") or "" end
local function steam_path() return millennium.steam_path() or "" end
local function steam_ui_path() return steam_path() .. "/steamui/sp.js" end
local function config_path() return steam_path() .. "/steam_dev.cfg" end
local function backups_root() return home() .. "/Library/Application Support/MacProt/Backups/Steam" end
local function config_backup() return backups_root() .. "/steam_dev.cfg.original" end
local function config_added_marker() return backups_root() .. "/steam_dev.cfg.macprot-line-added" end
local function config_created_marker() return backups_root() .. "/.macprot-created-steam-dev-cfg" end
local function ui_backup() return backups_root() .. "/sp.js.original" end
local function ui_patch_marker() return backups_root() .. "/sp.js.macprot-patched" end
local function ui_patched_snapshot() return backups_root() .. "/sp.js.macprot-patched.snapshot" end

local function read_file(path)
    local ok, value = pcall(utils.read_file, path)
    if ok and type(value) == "string" then return value end
    return nil
end

local function write_file(path, content)
    local temporary = path .. ".macprot-tmp"
    local ok, result = pcall(utils.write_file, temporary, content)
    if not ok or result == false or result == nil then
        error("No se pudo escribir " .. path .. ": " .. tostring(result))
    end
    local moved, move_error = pcall(fs.rename, temporary, path, true)
    if not moved or move_error == false or move_error == nil then
        pcall(fs.remove, temporary)
        error("No se pudo reemplazar " .. path .. ": " .. tostring(move_error))
    end
end

local function prepare_backup_dir()
    local ok, err = fs.create_directories(backups_root())
    if not ok and err then error("No se pudo preparar el backup: " .. tostring(err)) end
end

local function occurrences(text, needle)
    local n, at = 0, 1
    while true do
        local found = text:find(needle, at, true)
        if not found then return n end
        n, at = n + 1, found + #needle
    end
end

local function replace_all_plain(text, needle, replacement)
    local out, at = {}, 1
    while true do
        local found = text:find(needle, at, true)
        if not found then
            table.insert(out, text:sub(at))
            return table.concat(out)
        end
        table.insert(out, text:sub(at, found - 1))
        table.insert(out, replacement)
        at = found + #needle
    end
end

local function apply_native_properties_patch()
    local path = steam_ui_path()
    local source = read_file(path)
    if not source then error("No se pudo leer la UI de Steam: " .. path) end
    local enabled_count = occurrences(source, ENABLED_COMPAT_GATE)
    if enabled_count == 2 then
        -- Rebuild a matching backup from the current Steam file. Steam may
        -- update sp.js while preserving the two patched expressions; never
        -- leave an older backup that could roll Steam back on plugin removal.
        local current_original = replace_all_plain(source, ENABLED_COMPAT_GATE, COMPAT_GATE)
        if occurrences(current_original, COMPAT_GATE) ~= 2 then
            error("No pude reconstruir el backup actual de sp.js con seguridad.")
        end
        prepare_backup_dir()
        write_file(ui_backup(), current_original)
        write_file(ui_patched_snapshot(), source)
        write_file(ui_patch_marker(), "Steam native Compatibility tab enabled\n")
        return false
    end
    local count = occurrences(source, COMPAT_GATE)
    if count ~= 2 then
        error("La UI de Steam cambió: esperaba dos pestañas nativas de compatibilidad y encontré " .. count .. ". No se modificó sp.js.")
    end

    prepare_backup_dir()
    -- Refresh the restore point whenever Steam has replaced sp.js with a new
    -- unpatched build. This avoids restoring an obsolete Steam UI after updates.
    local patched = replace_all_plain(source, COMPAT_GATE, ENABLED_COMPAT_GATE)
    if occurrences(patched, ENABLED_COMPAT_GATE) ~= 2 then error("No se pudo validar el parche de Propiedades.") end
    -- Persist the rollback state first. If Steam's file cannot be replaced,
    -- on_load can safely remove these markers without losing the source.
    write_file(ui_backup(), source)
    write_file(ui_patched_snapshot(), patched)
    write_file(ui_patch_marker(), "Steam native Compatibility tab enabled\n")
    write_file(path, patched)
    return true
end

local function restore_native_properties_patch()
    local path = steam_ui_path()
    local current = read_file(path)
    local original = read_file(ui_backup())
    local patched_snapshot = read_file(ui_patched_snapshot())
    if not fs.exists(ui_patch_marker()) then return true end
    if current and original and patched_snapshot and current == patched_snapshot
        and occurrences(current, ENABLED_COMPAT_GATE) == 2
        and occurrences(original, COMPAT_GATE) == 2 then
        write_file(path, original)
        fs.remove(ui_patch_marker())
        fs.remove(ui_patched_snapshot())
        fs.remove(ui_backup())
        return true
    elseif current and occurrences(current, ENABLED_COMPAT_GATE) == 0 then
        -- Steam updated the UI itself; do not overwrite its newer files.
        fs.remove(ui_patch_marker())
        fs.remove(ui_patched_snapshot())
        fs.remove(ui_backup())
        return true
    end
    return false
end

local function enable_windows_install()
    local path = config_path()
    local content = read_file(path) or ""
    if content:find(WINDOWS_PLATFORM_LINE, 1, true) then return false end
    prepare_backup_dir()
    if fs.exists(path) then
        if not fs.exists(config_backup()) then
            local copied, err = fs.copy(path, config_backup(), true)
            if not copied then error("No se pudo guardar steam_dev.cfg: " .. tostring(err)) end
        end
    else
        write_file(config_created_marker(), "created\n")
    end
    if content ~= "" and content:sub(-1) ~= "\n" then content = content .. "\n" end
    write_file(config_added_marker(), "added\n")
    write_file(path, content .. WINDOWS_PLATFORM_LINE .. "\n")
    return true
end

local function disable_windows_install()
    local path = config_path()
    local content = read_file(path)
    if not content or not fs.exists(config_added_marker()) then return end
    local cleaned = content:gsub("@sSteamCmdForcePlatformType windows\r?\n?", "")
    if fs.exists(config_created_marker()) and cleaned:match("^%s*$") then
        fs.remove(path)
        fs.remove(config_created_marker())
    else
        write_file(path, cleaned)
    end
    fs.remove(config_added_marker())
end

function GetStatus()
    return string.format(
        '{"ok":true,"nativeLibrary":true,"nativeProperties":%s,"windowsInstallEnabled":%s,"steamPath":"%s"}',
        tostring(occurrences(read_file(steam_ui_path()) or "", ENABLED_COMPAT_GATE) == 2),
        tostring((read_file(config_path()) or ""):find(WINDOWS_PLATFORM_LINE, 1, true) ~= nil),
        steam_path():gsub('"', '\\"'))
end

function ApplyNativeSteamUI()
    local changed = apply_native_properties_patch()
    local windows = enable_windows_install()
    return string.format('{"ok":true,"changed":%s,"windowsInstallEnabled":%s,"restartRequired":true}', tostring(changed), tostring(windows))
end

function RestoreNativeSteamUI()
    restore_native_properties_patch()
    disable_windows_install()
    return '{"ok":true,"restored":true,"restartRequired":true}'
end

local function on_load()
    print("[" .. PLUGIN_NAME .. "] activando pestaña Compatibilidad nativa de Steam en " .. steam_path())
    local ok, err = pcall(function()
        apply_native_properties_patch()
        enable_windows_install()
    end)
    if ok then
        print("[" .. PLUGIN_NAME .. "] UI nativa parcheada; reinicia Steam para ver los cambios")
    else
        -- Roll back only our own exact UI snapshot/config line if one of the
        -- writes failed midway. Never replace a Steam file that has changed.
        pcall(restore_native_properties_patch)
        pcall(disable_windows_install)
        print("[" .. PLUGIN_NAME .. "] no se aplicó el parche: " .. tostring(err))
    end
    millennium.ready()
end

local function on_unload()
    local ok, native_ui_restored = pcall(function()
        local restored = restore_native_properties_patch()
        disable_windows_install()
        return restored
    end)
    if ok and native_ui_restored then
        print("[" .. PLUGIN_NAME .. "] backend descargado; se retiraron los cambios reversibles")
    elseif ok then
        print("[" .. PLUGIN_NAME .. "] Steam cambió sp.js; conservé su versión actual y dejé el backup para restauración manual")
    else
        print("[" .. PLUGIN_NAME .. "] no se pudieron retirar todos los cambios: " .. tostring(native_ui_restored))
    end
end

return { on_load = on_load, on_unload = on_unload }
