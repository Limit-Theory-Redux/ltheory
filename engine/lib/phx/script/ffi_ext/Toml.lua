local libphx = require('libphx').lib
local PayloadConverter = require('Core.Util.PayloadConverter')

-- Lua values in and out of TOML text, through payloads (see `Toml.Parse` and
-- `Toml.Format` for what reads and how it's written):
--
--   local value, problem = Toml.Decode(text) -- nil and why on a mistake
--   local text = Toml.Encode(value, { order = { "name", "items" }, inline = { "items" } })

function onDef_Toml(t, mt)
    --- The value in TOML `text`, a Lua table, or nil and why (starting with its line).
    ---@param text string
    ---@return table|nil value
    ---@return string|nil problem
    t.Decode = function(text)
        local parsed = t.Parse(text)
        local err = parsed:error()
        if err ~= nil then
            return nil, ffi.string(err)
        end
        return PayloadConverter:payloadToValue(parsed:payload()), nil
    end

    --- `value`, a Lua table, as TOML text ending with a newline, or nil when it
    --- can't be written (logged). The layout (optional): `order`, key names
    --- written first in every table, in this order; `inline`, key names whose
    --- arrays of tables are written one table to a line.
    ---@param value table
    ---@param layout { order: string[]|nil, inline: string[]|nil }|nil
    ---@return string|nil
    t.Encode = function(value, layout)
        local payload = PayloadConverter:valueToPayload(value, true)
        if payload == nil then
            return nil
        end
        local order = layout and layout.order or {}
        local inline = layout and layout.inline or {}
        local text = libphx.Toml_Format(payload,
            ffi.new("cstr[?]", #order, order), #order,
            ffi.new("cstr[?]", #inline, inline), #inline)
        return text ~= nil and ffi.string(text) or nil
    end
end
