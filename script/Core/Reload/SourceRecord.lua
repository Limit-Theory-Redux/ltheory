-- The text of every script as it was loaded, for the reloader (`Core/Reload/LuaReload.lua`): what a saved
-- file is compared with. `install` puts a loader in front of `require`'s own one for Lua files and a
-- `dofile` in place of the plain one. Both do what the plain ones do, and keep the text and the file's
-- place in the loading order. Nothing is installed in a normal run.
--
-- It is loaded before anything else of the game (`Init.lua`), so it uses plain Lua only.

---@class ScriptSource
---@field path string As the chunk is named: "./script/Shared/Foo.lua"
---@field text string The text the live code was made from
---@field modules table<string, true> The names it was required by
---@field ran boolean|nil Whether `dofile` ran it (a config file, an enum)
---@field order integer Its place in the loading order

---@class SourceRecord
local SourceRecord = {
    ---@type table<string, ScriptSource>
    byPath = {},
    ---@type ScriptSource[]
    list = {},
    installed = false,
    ---@type integer When the first text was kept: an older file is as it was loaded
    since = 0,
}

---@param path string
---@return string|nil text Nil when the file can't be read
function SourceRecord.read(path)
    local file = io.open(path, "rb")
    if not file then return nil end
    local text = file:read("*a")
    file:close()
    return text
end

---Compiles a script's text the way `loadfile` does: a first line starting with '#' is left out.
---@param text string
---@param path string
---@return function|nil chunk
---@return string|nil err
function SourceRecord.compile(text, path)
    if text:sub(1, 1) == "#" then text = "--" .. text end
    return loadstring(text, "@" .. path)
end

---@param path string
---@param text string
---@return ScriptSource
local function note(path, text)
    local source = SourceRecord.byPath[path]
    if not source then
        source = { path = path, modules = {}, order = #SourceRecord.list + 1 }
        SourceRecord.byPath[path] = source
        SourceRecord.list[source.order] = source
    end
    source.text = text
    return source
end

---`require`'s loader for Lua files, keeping the text.
---@param name string
local function loader(name)
    local path, tried = package.searchpath(name, package.path)
    if not path then return tried end
    local text = SourceRecord.read(path)
    if not text then return "\n\tcannot read '" .. path .. "'" end
    local chunk, err = SourceRecord.compile(text, path)
    if not chunk then
        error(("error loading module '%s' from file '%s':\n\t%s"):format(name, path, err), 0)
    end
    note(path, text).modules[name] = true
    return chunk, path
end

---@param path string
local function recordedDofile(path)
    local text = assert(SourceRecord.read(path), "cannot open " .. tostring(path))
    local chunk, err = SourceRecord.compile(text, path)
    if not chunk then error(err, 0) end
    note(path, text).ran = true
    return chunk()
end

---Starts keeping the texts. Call before the first `require` whose file is to be reloadable.
function SourceRecord.install()
    if SourceRecord.installed then return end
    SourceRecord.installed = true
    SourceRecord.since = os.time()
    -- 1 is `package.preload`; `require`'s own loader for Lua files stays behind this one.
    table.insert(package.loaders, 2, loader)
    dofile = recordedDofile
end

---Notes a script the engine ran itself (a worker's), under the path it was given.
---@param path string
---@return ScriptSource|nil
function SourceRecord.noteRun(path)
    if SourceRecord.byPath[path] then return SourceRecord.byPath[path] end
    local text = SourceRecord.read(path)
    if not text then return nil end
    local source = note(path, text)
    source.ran = true
    return source
end

return SourceRecord
