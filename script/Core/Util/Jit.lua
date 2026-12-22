local Config = require('Config.JIT')

local jp     = require('jit.p') --[[@as { start: fun(mode: string, out: string), stop: fun() }]]
local jv     = require('jit.v') --[[@as { on: fun(out: string), off: fun() }]]
local jd     = require('jit.dump') --[[@as { on: fun(mode: string, out: string), off: fun() }]]
---@type { targets: fun(fn: (fun(...))): table<integer, boolean>, line: fun(fn: (fun(...)), pc: integer, prefix: string|false|nil): string|nil }
local bc     = require('jit.bc')

---@class (exact) Jit
---@field GetBytecode fun(fn: fun(...)): string
---@field StartDump fun()
---@field StartProfile fun()
---@field StartVerbose fun()
---@field StopDump fun()
---@field StopProfile fun()
---@field StopVerbose fun()
local Jit    = {}

---@param fn fun(...)
---@return string
function Jit.GetBytecode(fn)
    ---@type string[]
    local lines = {}
    local target = bc.targets(fn)
    local bcLine = (bc --[[@as table<string, fun(fn: (fun(...)), pc: integer, prefix: string|false|nil): string|nil>]]).line
    for pc = 1, 1000000000 do
        local s = bcLine(fn, pc, target[pc] and '=>')
        if not s then break end
        lines[#lines + 1] = s
    end
    return table.concat(lines, '')
end

function Jit.StartDump()
    jd.on('timT', 'log/jd.txt')
end

function Jit.StartProfile()
    if Config.jit.profileVM then
        jp.start('fv2', 'log/jp.txt')
    else
        jp.start('vzF2i1', 'log/jp.txt')
        -- jp.start('Flvi1a', 'log/p.txt')
    end
end

function Jit.StartVerbose()
    jv.on('log/jv.txt')
end

function Jit.StopDump()
    jd.off()
end

function Jit.StopProfile()
    jp.stop()
end

function Jit.StopVerbose()
    jv.off()
end

return Jit
