---@param x integer
---@return integer
local function fg(x) return 30 + x end

---@param x integer
---@return integer
local function bg(x) return 40 + x end

--- The engine, once it is there (this file is loaded before it).
local function engine()
    return rawget(_G, "Core") and Core.FFI and Core.FFI.Engine or nil
end

---@param ... integer|string
---@return fun(s: string)
local function style(...)
    ---@type (integer|string)[]
    local args = { ... }
    for i = 1, #args do args[i] = tostring(args[i]) end
    local code = table.concat(args, ';')
    return function(s)
        -- Colour codes only where they show as colour (a terminal)
        local eng = engine()
        if eng and not eng.ConsoleColor() then
            Log.Info('| %s', s)
            return
        end
        Log.Info(
            '\x1B[41m \x1B[0m \x1B[%sm%s\x1B[0m',
            code,
            format('%-78s', s))
    end
end

local bright           = 1
local dim              = 2
local itallic          = 3
local underline        = 4

local black            = 0
local red              = 1
local white            = 7

local styleError       = style(fg(red), bright, bg(black))
local styleErrorHeader = style(fg(red), bright, underline)
local styleSource      = style(fg(white), itallic)
local styleLine        = style(fg(white), dim, bg(black))
local styleBadLine     = style(fg(white), bright, bg(black))

local linesBefore      = 1
local linesAfter       = 1

---@generic E
---@param e E
local function ErrorHandler(e)
    print()
    styleErrorHeader('ERROR:')
    styleError(format('  %s', tostring(e)))

    local bottomFrame = 2
    local topFrame = bottomFrame
    while debug.getinfo(topFrame + 1) do
        topFrame = topFrame + 1
    end

    local indent = ' '

    for i = bottomFrame, topFrame do
        local info = debug.getinfo(i)
        ---@type string[]|nil
        local lines = nil

        if info.source:beginsWith('@') then
            local path = info.source:sub(2)
            -- TODO : Does src/ need to be changed to script?
            if path:beginsWith('./script/Main') then goto continue end
            
            print()
            styleSource(format('%s:%d', path, info.currentline))

            if info.currentline and info.currentline >= 1 then
                local f = io.open(path, 'r')
                if f then
                    f:close()
                    lines = {}
                    for line in io.lines(path) do lines[#lines + 1] = line end
                end
            end
        elseif info.source ~= '=[C]' then
            print()
            styleSource(format('%s', 'String'))
            lines = info.source:split('\n')
        end

        if lines and info.currentline and info.currentline >= 1 and #lines >= info.currentline then
            local a = max(1, info.currentline - linesBefore)
            local b = min(#lines, info.currentline + linesAfter)
            for j = a, b do
                if j == info.currentline then
                    styleBadLine(format('%s-> %-4d| %s', indent:gsub('[ |]', '-'), j, lines[j]))
                else
                    styleLine(format('%s   %-4d| %s', indent, j, lines[j]))
                end
            end
        end

        ::continue::
    end
    print()

    -- The crash report: the error, this traceback, and what the engine knows
    local eng = engine()
    if eng then
        local path = require('ffi').string(eng.WriteCrashReport(tostring(e), debug.traceback("", 2)))
        if path ~= "" then
            -- (Log.Warn: Log.Error raises, and this is the error handler)
            Log.Warn("Crash report: %s", path)
        end
    end
end

return ErrorHandler
