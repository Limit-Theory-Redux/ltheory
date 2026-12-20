package.path = './engine/lib/phx/script/?.lua;./script/?.lua;' .. package.path

require('Init')

local WorkerFunction = require("Core.Util.WorkerFunction")

Run = WorkerFunction.Create(function(payload)
    return tostring(payload) .. "_OUT"
end)
