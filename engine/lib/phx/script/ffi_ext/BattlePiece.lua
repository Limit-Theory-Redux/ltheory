local libphx = require('libphx').lib

---@class BattlePiece
---@field free fun(self) Frees its sounds now, some eighty megabytes (`Core.FreeObject`). What plays plays on.

function onDef_BattlePiece_t(t, mt)
    ---@private
    mt.__index.free = function(self) Core.FreeObject(self, libphx.BattlePiece_Free) end
end
