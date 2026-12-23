local ComponentFactory = require("UI.HmGui.UICore.ComponentFactory")

---@class (exact) UIRawInputFactory: metatable
---@field new fun(self: UIRawInputFactory, args: UIRawInputConstructor): UIRawInput
---@overload fun(args: UIRawInputConstructor): UIRawInput
local RawInput = setmetatable({}, ComponentFactory.meta)
RawInput.__index = RawInput

---@class (exact) UIRawInput: UIComponent
---@field render fun(self: UIRawInput) draws the raw content

---@class (exact) UIRawInputConstructor
---@field widthInLayout? number|(fun(): number)
---@field heightInLayout? number|(fun(): number)
---@field fn fun() draws the raw HmGui content

---returns a raw-input component: it runs `fn` to draw
---@param args UIRawInputConstructor
---@return UIRawInput
function RawInput.new(_, args)
    assert(args, "RawInput needs its arguments")

    ---@type UIRawInput
    local newRawInput = {
        state = UICore.ComponentState {
            widthInLayout = args.widthInLayout,
            heightInLayout = args.heightInLayout
        },
        render = function(_self)
            args.fn()
        end,
    }

    return newRawInput
end

-- Add to global UIComponent table
UIComponent.RawInput = RawInput

return RawInput
