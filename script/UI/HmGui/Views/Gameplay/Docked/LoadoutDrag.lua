-- A module of the store dragged onto the ship, on the Loadout screen: held from the press on its row, it hangs
-- beside the mouse once that has moved, with what fitting it would cost or why it can't be done. Over a slot
-- it fits, that slot becomes the one picked for it, so the screen shows what it would do there; let go there,
-- it is bought and fitted.

local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local LoadoutLook = require("UI.HmGui.Views.Gameplay.Docked.LoadoutLook")

local C = Style.Color
local F = Style.Font

local LoadoutDrag = {}

-- How far the mouse moves, in screen pixels, before a module held is dragged.
local DRAG_START = 6
local BADGE = 26

---@type { offer: RefitOffer, x: number, y: number, moving: boolean }|nil
local held = nil

---Holds a module of the store, to drag.
---@param offer RefitOffer
function LoadoutDrag.press(offer)
    local at = Input:mouse():position()
    held = { offer = offer, x = at.x, y = at.y, moving = false }
end

---Follows the module held, before the screen draws: over a slot it fits, that is the one picked. A button that
---came up while another screen showed lets go of it.
---@param state LoadoutPick
function LoadoutDrag.follow(state)
    if not held then return end
    local mouse = Input:mouse()
    if not mouse:isDown(MouseControl.Left) and not mouse:isReleased(MouseControl.Left) then
        held = nil
        return
    end
    local at = mouse:position()
    if math.abs(at.x - held.x) + math.abs(at.y - held.y) >= DRAG_START then held.moving = true end
    if held.moving and state.lit and state.lit[state.hot or ""] then state.selected = state.hot end
end

---What letting go of it here would do, in words.
---@param over boolean Whether it is over a slot it fits
---@param plan LoadoutPlan|nil
---@return string text, Color color
local function verdict(over, plan)
    if not over then return "Drop it on a lit slot", C.Ink3 end
    if not plan or plan.why or not plan.quote then return plan and plan.why or "", C.DownInk end
    local net, act = plan.quote.net, plan.yours and "Fit it" or "Buy and fit"
    if net == 0 then return act, C.UpInk end
    return string.format(net < 0 and "%s · you get %s cr" or "%s · %s cr", act, Style.thousands(math.abs(net))),
        C.UpInk
end

---Draws the module dragged beside the mouse. Call in the screen's outermost container.
---@param state LoadoutPick
---@param plan LoadoutPlan|nil
function LoadoutDrag.draw(state, plan)
    if not held or not held.moving then return end
    local design = held.offer.design
    local group, icon = LoadoutLook.ofType(design.type)
    local at, pos, scale = Input:mouse():position(), Gui:containerPos(), Gui:containerScale()
    Gui:beginHorizontalContainer()
    Gui:setPosition((at.x - pos.x) / scale + 14, (at.y - pos.y) / scale + 10)
    Gui:setPadding(10, 6)
    Gui:setSpacing(9)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Gui:setBackgroundColor(C.PanelHi)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(LoadoutLook.GroupColor[group])
    LoadoutLook.beginDiamond(BADGE, LoadoutLook.GroupColor[group], icon, false, false)
    Gui:endContainer()
    Gui:beginVerticalContainer()
    Gui:setSpacing(3)
    Style.text(design.archetype, 13, C.Ink, F.Medium)
    local text, color = verdict(state.lit ~= nil and state.lit[state.hot or ""] == true, plan)
    Style.text(text, 12, color, F.Regular)
    Gui:endContainer()
    Gui:endContainer()
end

---Lets go of the module held when the button comes up, after the screen is drawn.
---@param state LoadoutPick
---@return boolean dropped Whether it was dropped on a slot it fits, which is the one picked
function LoadoutDrag.drop(state)
    if not held or not Input:mouse():isReleased(MouseControl.Left) then return false end
    local moved = held.moving
    held = nil
    return moved and state.lit ~= nil and state.lit[state.hot or ""] == true and state.selected == state.hot
end

return LoadoutDrag
