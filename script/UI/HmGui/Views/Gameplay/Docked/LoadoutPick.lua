-- What is picked on the Loadout screen: a slot, which the card shows, and what may change in it. A module of
-- the store on offer lights the slots it fits, and the slot picked is the one it would go into; or the
-- slot's own module is about to be taken out. A click on a slot the offer doesn't fit drops the offer, and
-- the store then lists what fits that slot.

local PlayerRefit = require("Modules.Player.Managers.PlayerRefit")

local LoadoutPick = {}

---@class LoadoutPick
---@field selected string|nil The selected row's id
---@field hot string|nil The id of the row under the mouse, as last drawn
---@field hotNext string|nil This frame's, filled in while drawing
---@field seen string|nil The row the slot list last scrolled into view
---@field middles table<string, number>|nil Where the slot list's rows were last frame (`LoadoutStage`)
---@field offer string|nil The design on offer (`PlayerRefit.keyOf`)
---@field lit table<string, boolean>|nil The slots the offer fits, by id; nil without one
---@field takeOut boolean|nil Whether the selected slot's module is about to be taken out
---@field plan LoadoutPlan|nil What that comes to, as last drawn
---@field fitsOf string|nil The slot the store lists what fits of; nil: it lists everything

---Drops the offer, or the module's taking out: the slot stays picked.
---@param state LoadoutPick
function LoadoutPick.clear(state)
    state.offer, state.lit, state.takeOut = nil, nil, nil
end

---Picks a slot, as a click on its row or pin does.
---@param state LoadoutPick
---@param id string
function LoadoutPick.slot(state, id)
    if not (state.lit and state.lit[id]) then
        LoadoutPick.clear(state)
        state.fitsOf = id
    end
    state.selected = id
end

---Puts a design of the store on offer for the ship: for the slot picked when it fits there, else for the
---best one it fits. When it fits none, the slot stays picked and none is lit.
---@param state LoadoutPick
---@param ship Entity
---@param design ModuleDesign
function LoadoutPick.offer(state, ship, design)
    LoadoutPick.clear(state)
    state.offer, state.lit = PlayerRefit.keyOf(design), {}
    for _, slot in ipairs(PlayerRefit.slotsFor(ship, design)) do state.lit[slot.id] = true end
    if state.lit[state.selected or ""] then return end
    local best = PlayerRefit.bestSlot(ship, design)
    if best then state.selected = best.id end
end

return LoadoutPick
