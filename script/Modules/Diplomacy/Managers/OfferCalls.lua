local Diplomacy = require("Modules.Diplomacy.Managers.Diplomacy")
local PlayerCalls = require("Modules.Player.Managers.PlayerCalls")
local Accords = require("Shared.Diplomacy.Accords")
local Told = require("Shared.Diplomacy.Told")

-- Design: doc/script/diplomacy.md ("Offers to the player")

-- How long an offer is on the flight's action line, in spans (hours); after that it waits on the page Realms.
local LINE = 1 / 40

---What a leader offers the player, for a short while after it came: the key agrees, and held it opens the talk.
---@return PlayerCall|nil
local function takeOffer()
    local model = Diplomacy.model()
    local offer = model and Accords.offered(model)
    if not offer or not offer.heard or Accords.now(model) - offer.heard > LINE * Accords.span(model) then return nil end
    local term = offer.deal.terms[1]
    return {
        id = "takeOffer", verb = "agree",
        text = string.format("%s: %s", Told.cap(Told.bare(model.factions[offer.from].name)),
            Accords.KINDS[term.kind].name:lower()),
        value = string.format("%d h", term.kind == "truce" and Accords.TRUCE or Accords.RUNS),
        run = function()
            Diplomacy.agree(offer.from)
            return true
        end,
        heldVerb = "talk",
        held = function() require("Modules.Map.Screens.RealmsPage").open(offer.from, true) end,
    }
end

PlayerCalls:addSource(12, takeOffer)

return PlayerCalls
