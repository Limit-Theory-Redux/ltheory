package.path = './engine/lib/phx/script/?.lua;./script/?.lua;' .. package.path

require('Init')

local WorkerFunction = require("Core.Util.WorkerFunction")
local SaveFile = require("Shared.Save.SaveFile")
local SaveError = require("Shared.Save.SaveError")

--- Convert a U8Array payload (decoded by PayloadConverter into a 1-based byte
--- table) or raw Lua string into a binary Lua string without NUL truncation.
---@param data integer[]|string
---@return string
local function toBytes(data)
    if type(data) == "string" then return data end
    local n = #data
    if n == 0 then return "" end
    local CHUNK = 4096
    if n <= CHUNK then
        return string.char(unpack(data, 1, n))
    end
    ---@type string[]
    local parts = {}
    local p = 0
    for i = 1, n, CHUNK do
        local j = i + CHUNK - 1
        if j > n then j = n end
        p = p + 1
        parts[p] = string.char(unpack(data, i, j))
    end
    return table.concat(parts)
end

---@param task { path: string, metaBytes: integer[]|string, raw: integer[]|string }
---@return { ok: boolean, problem: string|nil, code: SaveErrorCode|nil, path: string|nil }
local function processSave(task)
    if type(task) ~= "table" or type(task.path) ~= "string"
        or (type(task.metaBytes) ~= "string" and type(task.metaBytes) ~= "table")
        or (type(task.raw) ~= "string" and type(task.raw) ~= "table") then
        return { ok = false, problem = "invalid save task payload", code = SaveError.Code.WorkerFailed }
    end
    local metaBytes = toBytes(task.metaBytes)
    local raw = toBytes(task.raw)
    local ok, problem, code = SaveFile.writeEncoded(task.path, metaBytes, raw)
    return {
        ok = ok and true or false,
        problem = problem,
        code = not ok and (code or SaveError.Code.WriteFailed) or nil,
        path = task.path,
    }
end

Run = WorkerFunction.Create(processSave)
