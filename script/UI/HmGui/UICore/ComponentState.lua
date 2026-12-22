local ComponentFactory = require("UI.HmGui.UICore.ComponentFactory")

---@class UIComponentStateFactory
---@overload fun(args: UIComponentStateConstructor): UIComponentState
local ComponentState = setmetatable({}, ComponentFactory.meta)
ComponentState.__index = ComponentState

--- Where a widget sits in its parent: `{ AlignHorizontal.X, AlignVertical.Y }`
---@alias UIAlign { [1]: AlignHorizontal, [2]: AlignVertical }

--- A widget size: anything with `x` and `y` in pixels
---@alias UISize ResponsiveSize|Vec2f

---@class UIComponentColor
---@field background Color
---@field highlight Color
---@field text Color
---@field clickArea { border: Color, checked: Color, notChecked: Color }
---@field thumb Color
---@field selected Color
---@field [string] Color

---@alias UIComponentCallbackArg UIComponentState|UIComponent|number|boolean|string|nil
---@alias UIComponentStateValue boolean|number|string|Color|Vec2f|ResponsiveSize|TextData|UIComponent|UIComponentColor|UIComponentFont|SFXObject|GuiLayoutType|table<string|integer, UIComponentStateValue>|fun(...: UIComponentCallbackArg): UIComponentStateValue|nil

--- Every constructor argument, wrapped as a getter: a value is returned as is,
--- a function is called (so a component can take live values).
---@class UIComponentState
---@field visible fun(): boolean
---@field align fun(): UIAlign
---@field textAlign fun(): UIAlign
---@field childrenAlign fun(): UIAlign
---@field cellAlign fun(): UIAlign
---@field margin fun(): number[]
---@field padding fun(): number[]
---@field color fun(): UIComponentColor
---@field font fun(): UIComponentFont
---@field size fun(): UISize
---@field width fun(): number
---@field height fun(): number
---@field fixedWidth fun(): number
---@field fixedHeight fun(): number
---@field title fun(): string
---@field text fun(): string
---@field textData fun(): TextData
---@field currentValue fun(): number|boolean
---@field borderWidth fun(): number
---@field borderColor fun(): Color
---@field backgroundColor fun(): Color
---@field outlineColor fun(): Color
---@field haloColor fun(): Color
---@field showContainerColor fun(): Color
---@field showGridColor fun(): Color
---@field scrollbarBackgroundColor fun(): Color
---@field scrollbarKnobColor fun(): Color
---@field layoutType fun(): GuiLayoutType
---@field callback fun(...: UIComponentCallbackArg)
---@field sound fun(): SFXObject
---@field thickness fun(): number
---@field selections fun(): string[]
---@field toolTip fun(): UIComponent
---@field listSelector fun(): UIComponentListSelector
---@field dropdownComponent fun(): UIComponentScrollArea
---@field scale fun(): number
---@field showContainer fun(): boolean
---@field showGrid fun(): boolean
---@field contents fun(): (UIComponent|(fun(): UIComponent))[]
---@field clickArea fun(): { size: { [1]: number, [2]: number }, borderWidth: number }
---@field minValue fun(): number
---@field maxValue fun(): number
---@field increment fun(): number
---@field start fun(): number
---@field sweep fun(): number
---@field from fun(): Vec2f
---@field to fun(): Vec2f
---@field bend fun(): number
---@field length fun(): number
---@field spacing fun(): number
---@field editable fun(): boolean
---@field focused fun(): boolean
---@field showValueAsPercentage fun(): boolean
---@field glow fun(): boolean
---@field fade fun(): { centre: number, visible: number, gone: number }
---@field outline fun(): boolean
---@field wrap fun(): number
---@field roundCaps fun(): boolean
---@field look fun(): string
---@field lookParams fun(): table<string, number>
---@field dash fun(): number[]
---@field cornerRadius fun(): number
---@field strokeFade fun(): { centre: number, visible: number, gone: number }
---@field points fun(): Vec2f[]
---@field at fun(): Vec2f
---@field direction fun(): Vec2f
---@field scrollbarFading fun(): boolean
---@field scrollbarVisibilityStableTimeMs fun(): number
---@field scrollbarVisibilityFadeTimeMs fun(): number
---@field scrollScale fun(): number
---@field scrollbarSize fun(): number
---@field renderItem fun(self: UIComponentListSelector, selectedIndex: number)
---@field [string] fun(...: UIComponentCallbackArg): UIComponentStateValue|nil

---@class UIComponentStateConstructor
---@field visible? boolean|(fun(): boolean)
---@field color? Color|(fun(): Color)|table<string, Color|{ border: Color, checked: Color, notChecked: Color }|nil>
---@field [string] UIComponentStateValue|nil

---returns a text object
---@param args UIComponentStateConstructor
---@return UIComponentState
function ComponentState:new(args)
    assert(args, "ComponentState needs its arguments")

    -- visible is available on everywhere
    if args.visible == nil then
        args.visible = true
    end

    ---@class UIComponentState
    local newState = {}
    for index, arg in pairs(args) do
        newState[index] = function(...)
            if type(arg) == "function" then
                return arg(...)
            else
                return arg
            end
        end
    end

    return newState
end

-- Add to global UIComponent table
UICore.ComponentState = ComponentState

return ComponentState
