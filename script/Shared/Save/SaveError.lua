--- Structured save and load error codes and player-facing message mapping.
---
--- Low-level modules (`SaveFile`, `SaveWorker`, `SaveGame`) return both a raw
--- diagnostic string for logs and one of `SaveError.Code`. UI surfaces and
--- notifications format only the code (plus optional safe context such as
--- pilot name or game version) through `SaveError.format`, keeping raw Lua
--- errors, file paths, schema integers, and internal keys out of player copy.
---@class (exact) SaveError
---@field Code { NotFound: "not_found", UnreadableHeader: "unreadable_header", NewerFormat: "newer_format", CorruptPayload: "corrupt_payload", DecompressFailed: "decompress_failed", IncompatibleSchema: "incompatible_schema", MissingSection: "missing_section", CaptureFailed: "capture_failed", EncodeFailed: "encode_failed", WriteFailed: "write_failed", AsyncTimeout: "async_timeout", WorkerFailed: "worker_failed", Unknown: "unknown" }
---@field isKnown fun(code: string|nil): boolean
---@field format fun(code: SaveErrorCode|string|nil, context?: SaveErrorContext|nil): string
local SaveError = {}

---@enum SaveErrorCode
SaveError.Code = {
    NotFound = "not_found",
    UnreadableHeader = "unreadable_header",
    NewerFormat = "newer_format",
    CorruptPayload = "corrupt_payload",
    DecompressFailed = "decompress_failed",
    IncompatibleSchema = "incompatible_schema",
    MissingSection = "missing_section",
    CaptureFailed = "capture_failed",
    EncodeFailed = "encode_failed",
    WriteFailed = "write_failed",
    AsyncTimeout = "async_timeout",
    WorkerFailed = "worker_failed",
    Unknown = "unknown",
}

---@type table<string, boolean>
local KNOWN_CODES = {}
for _, value in pairs(SaveError.Code) do
    KNOWN_CODES[value] = true
end

---@class (exact) SaveErrorContext
---@field action? "save"|"load"|"slot"
---@field pilot? string
---@field gameVersion? string

---@type table<SaveErrorCode, string>
local SLOT_MESSAGES = {
    not_found = "Empty slot",
    unreadable_header = "Unreadable save file",
    newer_format = "Saved by a newer game version",
    corrupt_payload = "Save file is damaged",
    decompress_failed = "Save file is damaged",
    incompatible_schema = "Incompatible with game version",
    missing_section = "Save file is incomplete",
}

---@type table<SaveErrorCode, string>
local LOAD_REASONS = {
    not_found = "the save file could not be found.",
    unreadable_header = "the save file is unreadable.",
    newer_format = "it was saved by a newer game version.",
    corrupt_payload = "the save file is damaged.",
    decompress_failed = "the save file is damaged.",
    incompatible_schema = "it was saved by an incompatible game version.",
    missing_section = "the save file is incomplete or damaged.",
}

---@type table<SaveErrorCode, string>
local SAVE_MESSAGES = {
    capture_failed = "Could not save your game. Please try again.",
    encode_failed = "Could not save your game. Please try again.",
    write_failed = "Could not save your game. Check disk space and folder permissions.",
    async_timeout = "Could not save your game in time. Please try again.",
    worker_failed = "Could not save your game. Check disk space and folder permissions.",
}

local FALLBACK_SLOT = "Unreadable save file"
local FALLBACK_LOAD_REASON = "an unexpected error occurred."
local FALLBACK_SAVE = "Could not save your game. Please try again."

--- Whether `code` is a recognized structured `SaveErrorCode`.
---@param code string|nil
---@return boolean
function SaveError.isKnown(code)
    return type(code) == "string" and KNOWN_CODES[code] == true
end

--- Sanitize a pilot label for player-facing load errors, avoiding internal
--- slot identifiers or placeholder slot titles.
---@param pilot string|nil
---@return string
local function formatPilotSubject(pilot)
    if type(pilot) ~= "string" then return "pilot" end
    local trimmed = pilot:match("^%s*(.-)%s*$")
    if not trimmed or trimmed == "" then return "pilot" end
    if trimmed == "Unreadable pilot" or trimmed == "Empty slot" then return "pilot" end
    if trimmed:match("^slot%d+$") then return "pilot" end
    return trimmed
end

--- Map a structured save error code and optional context to concise,
--- player-facing copy. Unknown or missing codes always fall back to a safe
--- generic message so raw diagnostics never reach the UI.
---@param code SaveErrorCode|string|nil
---@param context SaveErrorContext|nil
---@return string
function SaveError.format(code, context)
    local known = SaveError.isKnown(code) and (code --[[@as SaveErrorCode]]) or SaveError.Code.Unknown
    local action = context and context.action or nil
    local gameVersion = context and type(context.gameVersion) == "string" and context.gameVersion ~= ""
        and context.gameVersion or nil

    if action == "slot" then
        if known == SaveError.Code.IncompatibleSchema and gameVersion then
            return string.format("Incompatible with game version (saved in v%s)", gameVersion)
        end
        return SLOT_MESSAGES[known] or FALLBACK_SLOT
    end

    if action == "save" then
        return SAVE_MESSAGES[known] or FALLBACK_SAVE
    end

    if action == "load" then
        local subject = formatPilotSubject(context and context.pilot or nil)
        local reason = LOAD_REASONS[known] or FALLBACK_LOAD_REASON
        if known == SaveError.Code.IncompatibleSchema and gameVersion then
            reason = string.format("it was saved in an incompatible game version (v%s).", gameVersion)
        end
        return string.format("Could not load %s: %s", subject, reason)
    end

    -- Default when no action is specified: return a safe message for the code.
    if SAVE_MESSAGES[known] then return SAVE_MESSAGES[known] end
    if SLOT_MESSAGES[known] then return SLOT_MESSAGES[known] end
    return "A save error occurred. Please try again."
end

return SaveError
