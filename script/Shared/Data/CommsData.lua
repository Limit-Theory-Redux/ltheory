local Toml = require("Shared.Data.Toml")

--- Loads `res/data/comms.toml` once on first use, validating that every
--- template bucket is a list of strings. Callers pass safe fallback strings
--- so an empty or missing bucket never breaks runtime comms.
---@class CommsData
local CommsData = {}

---@type table<string, table<string, TableVal>>|nil
local cached = nil

---@param list TableVal
---@param path string
---@return string[]
local function validateBucket(list, path)
    if type(list) ~= "table" then
        error(string.format("comms.toml: '%s' must be an array of strings", path), 0)
    end
    ---@type string[]
    local out = {}
    for i, entry in ipairs(list --[[@as TableVal[] ]]) do
        if type(entry) ~= "string" then
            error(string.format("comms.toml: '%s[%d]' must be a string", path, i), 0)
        end
        out[#out + 1] = entry
    end
    return out
end

---@param tbl TableVal
---@param prefix string
---@return table<string, TableVal>
local function validateSection(tbl, prefix)
    if type(tbl) ~= "table" then return {} end
    ---@type table<string, string[]|table<string, TableVal>>
    local out = {}
    for key, val in pairs(tbl --[[@as table<string, TableVal>]]) do
        local path = prefix .. "." .. tostring(key)
        if type(val) == "table" and (val --[[@as TableVal[] ]])[1] ~= nil then
            out[key] = validateBucket(val, path)
        elseif type(val) == "table" then
            -- Either an empty array or a nested sub-table (e.g. salvage.discover)
            local hasStringKeys = false
            for k in pairs(val --[[@as table<TableKey, TableVal>]]) do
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
---@return table<string, table<string, TableVal>>
function CommsData.load()
    if cached then return cached end
    local raw = Toml.load("comms.toml")
    ---@type table<string, table<string, TableVal>>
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
    local subNode = node[key]
    if subkey ~= nil then
        if type(subNode) ~= "table" then return {} end
        local sub = (subNode --[[@as table<string, TableVal>]])[subkey]
        return type(sub) == "table" and (sub --[[@as string[] ]]) or {}
    end
    return type(subNode) == "table" and (subNode --[[@as string[] ]]) or {}
end

--- Look up a voice-tagged template overlay before falling back to the base
--- bucket (`CommsData.bucket(section, key, subkey)`).
--- Checks `voice.<voiceTag>.<key>` first, then `voice.<voiceTag>.<voiceCategory>`
--- (when `voiceCategory` is provided, e.g. "station", "ship", "distress",
--- "bounty", "contract"), and falls back cleanly to the base bucket if missing.
---@param voiceTag string|nil
---@param section string
---@param key string
---@param subkey string|nil
---@param voiceCategory string|nil
---@return string[]
function CommsData.voicedBucket(voiceTag, section, key, subkey, voiceCategory)
    if type(voiceTag) == "string" and voiceTag ~= "" then
        local ok, data = pcall(CommsData.load)
        if ok and type(data) == "table" and type(data.voice) == "table" then
            local vNode = data.voice[voiceTag] --[[@as table<string, string[]|table<string, string[]>>|nil]]
            if type(vNode) == "table" then
                local exact = vNode[key]
                if type(exact) == "table" and subkey ~= nil then
                    local nested = (exact --[[@as table<string, string[]>]])[subkey]
                    if type(nested) == "table" then
                        exact = nested
                    end
                end
                if type(exact) == "table" and #exact > 0 then
                    return exact --[[@as string[] ]]
                end
                if type(voiceCategory) == "string" and voiceCategory ~= "" then
                    local cat = vNode[voiceCategory]
                    if type(cat) == "table" and #cat > 0 then
                        return cat --[[@as string[] ]]
                    end
                end
            end
        end
    end
    return CommsData.bucket(section, key, subkey)
end

return CommsData
