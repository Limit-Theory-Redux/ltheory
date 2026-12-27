local Accords = require("Shared.Diplomacy.Accords")
local Standing = require("Shared.Diplomacy.Standing")
local Weigh = require("Shared.Diplomacy.Weigh")

-- Design: doc/script/diplomacy.md ("Agreements")

---The civilization model's agreements (`Shared/Diplomacy/Accords`), step by step: those that run out go on when both
---sides want them to, or end; a truce that runs out becomes peace when both would rather have it, else the war goes on.
---What a realm wants is weighed as any deal is (`Weigh`); what the player wants they said (`DiploAccord.renew`).
---@class CivAccordProcess
local CivAccordProcess = Class("CivAccordProcess", function(self)
    self.name = "accord"
end)

---An agreement as the deal it would be if it were made again.
---@param accord DiploAccord
---@return DiploDeal
local function again(accord)
    return Weigh.plain(accord.a, accord.b, { kind = accord.kind, against = accord.against, by = accord.by,
        share = accord.share })
end

---Whether a side would have an agreement (again).
---@param model CivModel
---@param accord DiploAccord
---@param id integer
---@param default boolean What the player's silence means
---@return boolean
local function wants(model, accord, id, default)
    if id == Standing.playerId(model) then
        local said = accord.renew and accord.renew[id]
        if said == nil then return default end
        return said
    end
    return (Weigh.signs(model, again(accord), id))
end

---A truce has run out: peace, or the war goes on.
---@param model CivModel
---@param accord DiploAccord
function CivAccordProcess:truceOver(model, accord)
    Accords.finish(model, accord, "ran out")
    if not wants(model, accord, accord.a, false) or not wants(model, accord, accord.b, false) then return end
    Accords.makePeace(model, accord.a, accord.b)
end

---Sees which agreements have run out by now.
---@param model CivModel
function CivAccordProcess:expire(model)
    local state = model.accords
    if not state or #state.list == 0 then return end
    local now, due = Accords.now(model), {}
    for _, accord in ipairs(state.list) do
        local a, b = Standing.party(model, accord.a), Standing.party(model, accord.b)
        local gone = not a or not b or not a.alive or not b.alive
        if gone or accord.till <= now + 1e-12 then due[#due + 1] = { accord, gone } end
    end
    for _, entry in ipairs(due) do
        local accord, gone = entry[1], entry[2]
        if gone then
            Accords.finish(model, accord, "gone")
        elseif accord.kind == "truce" then
            self:truceOver(model, accord)
        elseif accord.notice then
            Accords.finish(model, accord, "notice")
        elseif not Accords.canEnd(model, accord)
            or wants(model, accord, accord.a, true) and wants(model, accord, accord.b, true) then
            accord.till = now + Accords.RUNS * Accords.span(model)
        else
            Accords.finish(model, accord, "ran out")
        end
    end
end

---@param model CivModel
---@param years number
function CivAccordProcess:step(model, years)
    self:expire(model)
end

return CivAccordProcess
