local Accords = require("Shared.Diplomacy.Accords")
local Standing = require("Shared.Diplomacy.Standing")
local Weigh = require("Shared.Diplomacy.Weigh")

-- Design: doc/script/diplomacy.md ("Agreements")

---The civilization model's agreements (`Shared/Diplomacy/Accords`), step by step: those that run out go on when both
---sides want them to, or end; a truce that runs out becomes peace when both would rather have it, else the war goes on.
---What a realm wants is weighed as any deal is (`Weigh`); what the player wants they said (`DiploAccord.renew`).
---While the game is played, leaders also ask each other and the player for truces and trade rights, when their own
---reasons say so.
---@class CivAccordProcess
local CivAccordProcess = Class("CivAccordProcess", function(self)
    self.name = "accord"
    -- The pairs of realms looked at in a step, and how much a leader must like a deal to ask for it.
    self.pairsAStep, self.eager = 6, 0.03
    -- The part of its treasury a realm pays for one at most.
    self.spend = 0.05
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
    local peace = true
    for _, id in ipairs({ accord.a, accord.b }) do
        if id == Standing.playerId(model) then
            peace = peace and accord.renew ~= nil and accord.renew[id] == true
        else
            peace = peace and Weigh.wantsPeace(model, accord, id)
        end
    end
    Accords.finish(model, accord, peace and "peace" or "ran out")
    if peace then Accords.makePeace(model, accord.a, accord.b) end
end

---Sees which agreements have run out by now.
---@param model CivModel
function CivAccordProcess:expire(model)
    local state = model.accords
    if not state then return end
    self:lapse(model)
    if #state.list == 0 then return end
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

-- Leaders asking each other and the player -------------------------------------------------------------

---What a leader would offer another for an agreement: it plainly, or with the money the other wants on top, as long as
---the leader still likes it. Nil when there is nothing to offer that both would sign.
---@param model CivModel
---@param from integer
---@param to integer
---@param kind DiploKind
---@return DiploDeal|nil
function CivAccordProcess:proposal(model, from, to, kind)
    local deal = Weigh.plain(from, to, kind)
    local likes, score = Weigh.signs(model, deal, from)
    if not likes or score < self.eager then return nil end
    local party = Standing.party(model, to)
    -- (What the player says is theirs to say.)
    if party.player then return deal end
    local answer = Weigh.answer(model, deal, to)
    if answer.answer == "yes" then return deal end
    for _, way in ipairs(answer.missing) do
        local credits = way.give and way.give.credits
        if credits and credits <= model.factions[from].treasury * self.spend then
            local paid = Weigh.copy(deal)
            paid.give.credits = credits
            if Weigh.signs(model, paid, from) then return paid end
        end
    end
    return nil
end

---A leader asks another for an agreement. Returns whether they signed.
---@param model CivModel
---@param from integer
---@param to integer
---@param kind DiploKind
---@return boolean
function CivAccordProcess:ask(model, from, to, kind)
    if not Accords.mayAsk(model, from, to, kind) or Accords.find(model, from, to, kind) then return false end
    local deal = self:proposal(model, from, to, kind)
    if not deal then return false end
    Accords.sign(model, deal, Weigh.cause(model, deal))
    return true
end

---The pairs of realms that could agree on something: those at war (a truce) and neighbours at peace (trade rights),
---in order.
---@param model CivModel
---@return { [1]: integer, [2]: integer, [3]: DiploKind }[]
local function couples(model)
    local keys, out = {}, {}
    for key in pairs(model.activeWars) do keys[#keys + 1] = { key, "truce" } end
    for key in pairs(Standing.borders(model)) do
        if not model.activeWars[key] then keys[#keys + 1] = { key, "trade" } end
    end
    table.sort(keys, function(x, y) return x[1] < y[1] end)
    for _, entry in ipairs(keys) do
        local a, b = model.pairOf(entry[1])
        local fa, fb = model.factions[a], model.factions[b]
        if fa.alive and fb.alive and not fa.player and not fb.player then out[#out + 1] = { a, b, entry[2] } end
    end
    return out
end

---The leaders deal with each other: a few pairs each step, in turn, and at most one agreement of it.
---@param model CivModel
function CivAccordProcess:deals(model)
    local state, pairsNow = Accords.of(model), couples(model)
    if #pairsNow == 0 then return end
    for _ = 1, math.min(self.pairsAStep, #pairsNow) do
        state.turn = (state.turn or 0) % #pairsNow + 1
        local a, b, kind = table.unpack(pairsNow[state.turn])
        if self:ask(model, a, b, kind) or self:ask(model, b, a, kind) then return end
    end
end

---A leader comes to the player with an offer: a truce from one who fights them and has had enough, trade rights from
---one with somebody in the system the player is in. One offer at a time; one that lapses is not made again soon.
---@param model CivModel
function CivAccordProcess:offerPlayer(model)
    local state = Accords.of(model)
    if not model.player or #state.offers > 0 then return end
    local you, live = Standing.playerId(model), model:process("strategy").live
    for _, faction in ipairs(model.factions) do
        if faction.alive and not faction.player then
            local id, kind = faction.id, nil
            local tie = Standing.tie(model, id, you)
            local holding = live and model:holding(model.systems[live], id)
            if tie == "war" then
                kind = "truce"
            elseif holding and holding.stations > 0 and not Accords.find(model, id, you, "trade") then
                kind = "trade"
            end
            local deal = kind and tie ~= "truce" and Accords.mayAsk(model, id, you, kind)
                and self:proposal(model, id, you, kind)
            if deal then
                state.offers[1] = { from = id, deal = deal,
                    till = Accords.now(model) + Accords.OPEN * Accords.span(model) }
                return
            end
        end
    end
end

---Offers nobody took lapse, and so do those of one who has changed their mind or is gone.
---@param model CivModel
function CivAccordProcess:lapse(model)
    local state = model.accords
    for i = #(state and state.offers or {}), 1, -1 do
        local offer = state.offers[i]
        if not model.factions[offer.from].alive or offer.till <= Accords.now(model)
            or not Weigh.signs(model, offer.deal, offer.from) then
            Accords.closeOffer(model, offer, "lapsed")
        end
    end
end

---@param model CivModel
---@param years number
function CivAccordProcess:step(model, years)
    self:expire(model)
    -- Before the game is played, leaders keep to wars and treaties.
    if not (model.accords and model.accords.playing) or years <= 0 then return end
    self:deals(model)
    self:offerPlayer(model)
end

return CivAccordProcess
