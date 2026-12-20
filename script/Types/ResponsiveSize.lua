local meta = {
    ---@param cls { new: fun(self: unknown, ...: unknown): ResponsiveSize }
    ---@param ... unknown
    ---@return ResponsiveSize
    __call = function(cls, ...)
        return cls:new(...)
    end
}

---@class ResponsiveSizeFactory
---@overload fun(baseX: number, baseY: number, ignoreUIScaling?: boolean): ResponsiveSize
local ResponsiveSize = setmetatable({}, meta)
ResponsiveSize.__index = ResponsiveSize

--- A size given for a 1600x900 window, scaled to the real one (`x`, `y` are
--- read through the metatable).
---@class ResponsiveSize
---@field x number
---@field y number
---@field baseX number
---@field baseY number
---@field useUIScale boolean false: does not scale with the UI Scale setting (GameState.ui.hudScale)

---returns a ResponsiveSize object
---@param baseX number
---@param baseY number
---@param ignoreUIScaling? boolean
---@return ResponsiveSize
function ResponsiveSize.new(_, baseX, baseY, ignoreUIScaling)
    assert(baseX and baseY, "ResponsiveSize needs a width and a height")

    --todo: remove hardcode to 16:9 aspect ratio
    ---@class ResponsiveSize
    local newResponsiveSize = {}
    newResponsiveSize.baseX = baseX
    newResponsiveSize.baseY = baseY
    newResponsiveSize.useUIScale = not ignoreUIScaling or false

    local mt = {
        __index = function(self, key)
            if key == "x" then
                if self.useUIScale then
                    return GameState.render.resX / 1600 * self.baseX * GameState.ui.hudScale
                else
                    return GameState.render.resX / 1600 * self.baseX
                end
            elseif key == "y" then
                if self.useUIScale then
                    return GameState.render.resY / 900 * self.baseY * GameState.ui.hudScale
                else
                    return GameState.render.resY / 900 * self.baseY
                end
            end
        end
    }

    setmetatable(newResponsiveSize, mt)

    return newResponsiveSize
end

return ResponsiveSize
