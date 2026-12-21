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
    local buf = ffi.new("uint8_t[?]", n)
    local bufArr = buf --[[@as table<integer, integer>]]
    for i = 1, n do
        bufArr[i - 1] = data[i]
    end
    return ffi.string(buf, n)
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
