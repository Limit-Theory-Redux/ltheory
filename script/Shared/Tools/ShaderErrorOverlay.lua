--[[
    ShaderErrorOverlay - Error display for shader compilation failures

    Displays shader compilation errors in a top banner. Automatically shows
    when new errors occur and can be dismissed with ESC or a click.

    Usage:
        local ShaderErrorOverlay = require('Shared.Tools.ShaderErrorOverlay')

        -- Once per frame, inside an immediate-UI callback (backbuffer must
        -- already be open - see Application:immediateUI):
        ShaderErrorOverlay:draw()

        -- Once per frame, in input handling:
        ShaderErrorOverlay:handleInput()
]]

local ErrorBanner = require('Shared.Tools.ErrorBanner')

---@class ShaderErrorOverlay
local ShaderErrorOverlay = {}

local visible = false
local autoShow = true

function ShaderErrorOverlay:show()
    visible = true
end

function ShaderErrorOverlay:hide()
    visible = false
    if ShaderError then
        ShaderError.AcknowledgeErrors()
    end
end

function ShaderErrorOverlay:toggle()
    if visible then
        self:hide()
    else
        self:show()
    end
end

function ShaderErrorOverlay:isVisible()
    return visible
end

function ShaderErrorOverlay:setAutoShow(enabled)
    autoShow = enabled
end

-- Safely convert a (possibly-null) cstr FFI pointer to a Lua string.
local function safeString(ptr, default)
    if ptr == nil then return default end
    local ok, result = pcall(ffi.string, ptr)
    return ok and result or default
end

--- Draw the error banner. Caller must already have the backbuffer open
--- (e.g. inside Application:immediateUI) - this does not open/close it
--- itself.
function ShaderErrorOverlay:draw()
    if autoShow and ShaderError and ShaderError.HasNewErrors() then
        self:show()
    end

    if not visible then return end

    local errorCount = ShaderError and ShaderError.GetCount() or 0
    if errorCount == 0 then
        self:hide()
        return
    end

    local shaderKey = safeString(ShaderError.GetShaderKey(errorCount - 1), "unknown")
    local errorType = safeString(ShaderError.GetErrorType(errorCount - 1), "error")
    local message = safeString(ShaderError.GetMessage(errorCount - 1), "Unknown error")

    local header = string.format("SHADER ERROR: %s (%s)", shaderKey, errorType)
    if errorCount > 1 then
        header = header .. string.format(" [+%d more]", errorCount - 1)
    end
    ErrorBanner.draw(header, message, "Press ESC or click to dismiss | Fix shader to auto-clear")
end

--- Handle dismiss input (ESC or click). Returns true if it consumed input.
function ShaderErrorOverlay:handleInput()
    if not visible then return false end

    if Input:keyboard():isPressed(Button.KeyboardEscape) then
        self:hide()
        return true
    end

    if Input:mouse():isPressed(Button.MouseLeft) then
        self:hide()
        return true
    end

    return false
end

return ShaderErrorOverlay
