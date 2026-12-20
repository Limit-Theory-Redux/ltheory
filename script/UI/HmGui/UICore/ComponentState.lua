local ComponentFactory = require("UI.HmGui.UICore.ComponentFactory")

---@class UIComponentStateFactory
---@overload fun(args: UIComponentStateConstructor): UIComponentState
local ComponentState = setmetatable({}, ComponentFactory.meta)
ComponentState.__index = ComponentState

--- Where a widget sits in its parent: `{ AlignHorizontal.X, AlignVertical.Y }`
---@alias UIAlign { [1]: AlignHorizontal, [2]: AlignVertical }

--- A widget size: anything with `x` and `y` in pixels
---@alias UISize ResponsiveSize|Vec2f

--- Every constructor argument, wrapped as a getter: a value is returned as is,
--- a function is called (so a component can take live values).
---@class UIComponentState
---@field visible fun(): boolean
---@field [string] fun(...): any

---@class UIComponentStateConstructor
---@field visible? boolean|(fun(): boolean)
---@field [string] any

---returns a text object
---@param args UIComponentStateConstructor
---@return UIComponentState
function ComponentState:new(args)
    assert(args, "ComponentState needs its arguments")

    -- visible is available on everywhere
    if args.visible == nil then
        args.visible = true
    end

    ---@type table<string, fun(...): any>
    local newState = {}
    ---@type table<string, any>
    local argMap = args
    for index, arg in pairs(argMap) do
        newState[index] = function(...)
            if type(arg) == "function" then
                return arg(...)
            else
                return arg
            end
        end
    end

    return newState --[[@as UIComponentState]]
end

-- Add to global UIComponent table
UICore.ComponentState = ComponentState

return ComponentState
