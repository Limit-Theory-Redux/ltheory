local Toml = require("Shared.Data.Toml")

--- Loads `res/data/comms.toml` once on first use, validating that every
--- template bucket is a list of strings. Callers pass safe fallback strings
--- so an empty or missing bucket never breaks runtime comms.
---@class CommsData
local CommsData = {}

---@type table<string, table<string, any>>|nil
local cached = nil

---@param list any
---@param path string
---@return string[]
local function validateBucket(list, path)
    if type(list) ~= "table" then
        error(string.format("comms.toml: '%s' must be an array of strings", path), 0)
    end
    local out = {}
    for i, entry in ipairs(list) do
        if type(entry) ~= "string" then
            error(string.format("comms.toml: '%s[%d]' must be a string", path, i), 0)
        end
        out[#out + 1] = entry
    end
    return out
end

---@param tbl any
---@param prefix string
---@return table<string, any>
local function validateSection(tbl, prefix)
    if type(tbl) ~= "table" then return {} end
    local out = {}
    for key, val in pairs(tbl) do
        local path = prefix .. "." .. tostring(key)
        if type(val) == "table" and val[1] ~= nil then
            out[key] = validateBucket(val, path)
        elseif type(val) == "table" then
            -- Either an empty array or a nested sub-table (e.g. salvage.discover)
            local hasStringKeys = false
            for k in pairs(val) do
                if type(k) == "string" then
                    hasStringKeys = true
                    break
                end
            end
            if hasStringKeys then
                out[key] = validateSection(val, path)
            else
                out[key] = {}
            end
        else
            error(string.format("comms.toml: '%s' must be a table or array of strings", path), 0)
        end
    end
    return out
end

--- Load and cache `res/data/comms.toml`.
---@return table<string, table<string, any>>
function CommsData.load()
    if cached then return cached end
    local raw = Toml.load("comms.toml")
    local data = {}
    for section, tbl in pairs(raw) do
        if type(tbl) == "table" then
            data[section] = validateSection(tbl, tostring(section))
        end
    end
    cached = data
    return cached
end

--- Drop the cached TOML table (used by hot-reload or tests).
function CommsData.reload()
    cached = nil
    return CommsData.load()
end

--- Look up a template list by section, key, and optional subkey.
--- Returns an empty table when missing so callers always fall back cleanly.
---@param section string
---@param key string
---@param subkey string|nil
---@return string[]
function CommsData.bucket(section, key, subkey)
    local ok, data = pcall(CommsData.load)
    if not ok or type(data) ~= "table" then return {} end
    local node = data[section]
    if type(node) ~= "table" then return {} end
    node = node[key]
    if subkey ~= nil then
        if type(node) ~= "table" then return {} end
        node = node[subkey]
    end
    return type(node) == "table" and node or {}
end

return CommsData
