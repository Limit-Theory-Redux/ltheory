local ComponentFactory = require("UI.HmGui.UICore.ComponentFactory")

---@class UIRawInputFactory
---@overload fun(args: UIRawInputConstructor): UIRawInput
local RawInput = setmetatable({}, ComponentFactory.meta)
RawInput.__index = RawInput

---@class UIRawInput: UIComponent
---@field widthInLayout number
---@field heightInLayout number
---@field render fun(self: UIRawInput) draws the raw content

---@class UIRawInputConstructor
---@field widthInLayout? number|(fun(): number)
---@field heightInLayout? number|(fun(): number)
---@field fn fun() draws the raw HmGui content

---returns a raw-input component: it runs `fn` to draw
---@param args UIRawInputConstructor
---@return UIRawInput
function RawInput.new(_, args)
    assert(args, "RawInput needs its arguments")

    ---@class UIRawInput
    local newRawInput = {}
    newRawInput.state = UICore.ComponentState {
        widthInLayout = args.widthInLayout,
        heightInLayout = args.heightInLayout
    }

    newRawInput.render = function(_self)
        args.fn()
    end

    return newRawInput
end

-- Add to global UIComponent table
UIComponent.RawInput = RawInput

return RawInput
