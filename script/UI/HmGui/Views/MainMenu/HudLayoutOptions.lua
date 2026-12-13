-- The options in the HUD layout editor's inspector (HudLayoutPanels): a row
-- for each of the picked element's own options (HudOptions), with the control
-- for its type: a checkbox for on or off, a slider within its range and step
-- for a number, a button for each choice, swatches for a colour (its default
-- first, then the HUD's colours, and the colour it has when that's none of
-- them). A value outside them can't be set here. Each change goes through the
-- editor (`ed.setOption`), one undo step each, one per drag for a slider.

local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local HudElement = require("UI.HmGui.Components.Hud.HudElement")
local HudOptions = require("UI.HmGui.Components.Hud.HudOptions")
local HudProfileItems = require("UI.HmGui.Components.Hud.HudProfileItems")
local HudPanelKit = require("UI.HmGui.Views.MainMenu.HudPanelKit")
local C = MenuStyle.color

local HudLayoutOptions = {}

HudLayoutOptions.ROW = 34 -- an option's row, high

local K = HudPanelKit
local PAD, WHITE = K.PAD, K.color.white
local CONTROL_X = PAD + K.SLIDE.label + 8 -- where a choice's buttons and a colour's swatches start
local SWATCHES = { "#4aa3ff", "#33d1ff", "#5ce08a", "#ffd84a", "#ff8a3d", "#ff5c5c", "#ffffff" }
local SWATCH, SWATCH_GAP, MAX_SWATCHES = 24, 10, 7

--- How many decimals a number with steps of `step` shows (at most 3).
local function decimals(step)
    local d = 0
    while d < 3 and math.abs(step * 10 ^ d - math.floor(step * 10 ^ d + 0.5)) > 1e-6 do d = d + 1 end
    return d
end

--- `v` on number option `field`'s nearest step.
local function stepped(field, v)
    local n = math.floor((v - field.min) / field.step + 0.5)
    return math.max(field.min, math.min(field.max, field.min + n * field.step))
end

local function choiceValue(choice)
    if type(choice) == "table" then return choice.value end
    return choice
end

local function choiceName(choice)
    if type(choice) == "table" then return tostring(choice.name or choice.value) end
    return tostring(choice)
end

local function boolean(ctx, ed, y, field, value, w)
    if K.check(ctx, PAD, y + 4, value, true, nil) then ed.setOption(field.key, not value) end
    K.label(ctx, PAD + 32, y, w - 2 * PAD - 32, 30, field.name, "regular", 17, C.text)
end

local function number(ctx, ed, y, field, value)
    local text = string.format("%." .. decimals(field.step) .. "f", value)
    K.slider(ctx, y + 4, {
        id = "option:" .. field.key, name = field.name, value = value, lo = field.min, hi = field.max,
        enabled = true, text = text,
        set = function(v, key)
            v = stepped(field, v)
            if v ~= value then ed.setOption(field.key, v, key) end
        end,
    })
end

local function choice(ctx, ed, y, field, value, w)
    K.label(ctx, PAD, y, K.SLIDE.label, 30, field.name, "regular", 16, C.text)
    local cell = (w - PAD - CONTROL_X) / #field.choices
    for i, c in ipairs(field.choices) do
        local v, on = choiceValue(c), choiceValue(c) == value
        local function draw()
            Gui:text(choiceName(c), MenuStyle.fontOf("regular", 15), K.F(on and WHITE or C.text))
            Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
        end
        if K.box(ctx, CONTROL_X + (i - 1) * cell, y + 1, cell - 1, 30, on and C.fill or C.button,
                on and C.fillHover or C.buttonHover, on and C.fill or C.buttonBorder, true, draw, nil) and not on then
            ed.setOption(field.key, v)
        end
    end
end

--- The swatches for colour option `field` that has `current` ("#rrggbb"): its
--- default, the HUD's colours, and `current` in the last one's stead when
--- it's none of them.
local function swatches(field, current)
    local list, seen = {}, {}
    local function put(hex)
        if not seen[hex] and #list < MAX_SWATCHES then
            list[#list + 1], seen[hex] = hex, true
        end
    end
    put(HudOptions.hex(field.default))
    for _, hex in ipairs(SWATCHES) do put(hex) end
    if not seen[current] then list[#list] = current end
    return list
end

local function color(ctx, ed, y, field, value)
    K.label(ctx, PAD, y, K.SLIDE.label, 30, field.name, "regular", 16, C.text)
    local current = HudOptions.hex(value)
    for i, hex in ipairs(swatches(field, current)) do
        local on = hex == current
        local x = CONTROL_X + (i - 1) * (SWATCH + SWATCH_GAP)
        local c = HudOptions.color(hex)
        if K.box(ctx, x, y + 3, SWATCH, SWATCH, c, c, on and WHITE or K.color.border, true, nil, nil) and not on then
            ed.setOption(field.key, hex)
        end
        if on then K.fill(ctx, x + SWATCH / 2 - 3, y + SWATCH + 6, 6, 2, WHITE) end
    end
end

local CONTROLS = { boolean = boolean, number = number, choice = choice, color = color }

--- How high element `id`'s options draw: a row for each, 0 for none.
---@param id string
---@return number
function HudLayoutOptions.height(id)
    local def = HudElement.declaration(id)
    return def and #def.options * HudLayoutOptions.ROW or 0
end

--- Draws element `id`'s options in mode `modeId` from y down, in a panel `w`
--- wide. `ed` is the editor (HudLayoutEditor): its `setOption`.
---@param ctx MenuContext
---@param ed table
---@param id string
---@param modeId string
---@param y number
---@param w number
function HudLayoutOptions.render(ctx, ed, id, modeId, y, w)
    for i, field in ipairs(HudElement.declaration(id).options) do
        local value = HudProfileItems.option(id, field.key, modeId)
        CONTROLS[field.type](ctx, ed, y + (i - 1) * HudLayoutOptions.ROW, field, value, w)
    end
end

return HudLayoutOptions
