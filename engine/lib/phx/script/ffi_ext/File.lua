-- TODO : Ensure mt exists in genffi
local libphx = require('libphx').lib

---@param t File
---@param _mt FfiMetatable<File>
function onDef_File(t, _mt)
    ---@param path string
    ---@return string?
    t.Read = function(path)
        ---@type ffi.cdata*?
        local s = libphx.File_ReadCstr(path)
        if s ~= nil then
            return ffi.string(s)
        else
            return nil
        end
    end
end
