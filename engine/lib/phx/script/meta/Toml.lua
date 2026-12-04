-- AUTO GENERATED. DO NOT MODIFY!
---@meta

---@class Toml
Toml = {}

-- Reads TOML `text` into a payload table. Check `error` before `payload`.
---@param text string
---@return Toml
function Toml.Parse(text) end

-- The payload table read, or `None`/`nil` when the text isn't TOML.
---@return Payload?
function Toml:payload() end

-- Why the text isn't TOML, starting with its line and column, or
-- `None`/`nil` when it is.
---@return string?
function Toml:error() end

-- `value`, a payload table, as TOML text ending with a newline, or
-- `None`/`nil` (with an error logged) when it isn't a table or holds a
-- `Lua` payload.
--
-- Keys named in `key_order` come first in every table, in that order; the
-- rest follow, sorted. A table's tables are written as `[name]` sections
-- and its arrays of tables as `[[name]]` ones, except under a key named in
-- `inline_keys`, whose tables are written one inline table to a line.
-- Whole numbers (below 2^53) are written as integers, others with up to 14
-- significant digits. An empty table is written as an empty array (`[]`):
-- Lua can't tell the two apart.
---@param value Payload
---@param keyOrder string[]
---@param keyOrder_size integer
---@param inlineKeys string[]
---@param inlineKeys_size integer
---@return string?
function Toml.Format(value, keyOrder, keyOrder_size, inlineKeys, inlineKeys_size) end
