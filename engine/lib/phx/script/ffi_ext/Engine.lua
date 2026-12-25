local libphx = require('libphx').lib

function onDef_Engine(t, mt)
    t.GetVersion = function()
        return (ffi.string(libphx.Engine_GetVersion()))
    end
end

-- An exit goes past the host that runs several apps in one process (`Core/Reload/DevHost.lua`), when there is one:
-- it ends the app and keeps the process.
function onDef_Engine_t(t, mt)
    local exit, exitWithCode = mt.__index.exit, mt.__index.exitWithCode

    mt.__index.exit = function(self)
        if Core.RunHost and Core.RunHost:onExit(0) then return end
        exit(self)
    end

    mt.__index.exitWithCode = function(self, code)
        if Core.RunHost and Core.RunHost:onExit(code) then return end
        exitWithCode(self, code)
    end
end
