local Careers = require("Shared.History.Careers")
local Character = require("Shared.History.Character")
local Needs = require("Shared.History.Needs")
local Ways = require("Shared.History.Ways")

-- Design: doc/script/careers.md ("Strategy"), doc/script/history.md

---A goal a faction's leader set: a system to take or to hold, the officer in charge, and what they were given.
---@class CivGoal
---@field kind string "take" or "hold"
---@field system integer
---@field against integer The faction it is about
---@field officer integer|nil The figure in charge
---@field share number Of the faction's war fleet
---@field score number What it was worth when it was set last
---@field since number The year it was set
---@field fleet number The faction's fleet then
---@field good integer|nil What the faction is short of and hopes to get there (`CivMarketProcess.Goods`)

---What a faction's leader decided (`CivFaction.plan`).
---@class CivPlan
---@field goals CivGoal[]
---@field thinkAt number The year they think again
---@field wars integer The wars they had when they thought last
---@field news number|nil What happened to the faction since, in ships lost (`news`)

---The civilization model's strategic AI (`CivModel`): what the leaders and officers of its factions decide. It
---is a process like the others: plain data, on the same steps, saved with the model.
---
--- - **A leader thinks** once in `thinkYears`, and at once when a war begins or ends, a goal does or enough news
---   comes in from the live game (`think`, `news`). At
---   war they set at most `targets` goals, among the systems their faction holds or borders alone: those of
---   theirs an enemy fleet came into (hold) and those of the enemy's worth taking for the odds (take), as their
---   character bends it. The deployment process sends the fleet by the goals.
--- - **An officer has each goal** (`appoint`): the one that fits best of those the faction has
---   (`Careers`), a new one when none is worth more than a beginner. Their experience is an edge in the battles there
---   (`CivHolding.edge`). A goal that ends moves the trust in them (`review`); one who lost it is relieved. They can
---   fall in battle.
--- - **Whether to go to war** is the leader's word too (`willing`): tension gives the reason, but the odds, the
---   wars they are already in and their character decide.
--- - **The leader is protected**: they live in the safest place their faction holds (`seat`), which gets more of the
---   garrison. Taken by force, they flee, or are killed (`strike`).
---
---Cost: a pass over the factions a step; a leader's thought is a pass over the systems they hold and their links.
---@class CivStrategyProcess
local CivStrategyProcess = Class("CivStrategyProcess", function(self)
    self.name = "strategy"
    self.thinkYears = 1
    self.targets = 2
    -- The share of the fleet that goes to the goals, for the odds of taking a place.
    self.warShare = 0.6
    -- A station's part in the defence of its system, in ships.
    self.stationDefence = 0.5
    -- The odds a leader of even character takes a system at.
    self.takeOdds = 0.12
    -- A goal set stays worth this much more than another.
    self.steady = 1.3
    -- A goal not reached after this many years is given up.
    self.patience = 10
    -- A goal has failed when the faction lost this share of the fleet it had when it was set.
    self.ruin = 0.5
    -- Experience of war a year in charge of a goal, and for one reached.
    self.experience, self.triumph = 1.5, 5
    -- What the best admiral adds to the strength of the ships they lead.
    self.edge = 0.25
    -- An admiral's chance a year to fall in battle, where the sides are even.
    self.fall = 0.04
    -- The officers a faction keeps.
    self.officers = 5
    -- The odds a leader of even character goes to war at; more for each war they are in already.
    self.warOdds, self.warsWeigh = 0.2, 0.1
    -- How much worse odds a leader takes for what they covet most, and how much more a place is worth that has it.
    self.wantOdds, self.wantWorth = 0.3, 2
    -- A year until a leader who declined is asked again.
    self.askYears = 1
    -- The chance a leader gets away when their seat is taken.
    self.escape = 0.8
    -- What has to have happened to a faction for its leader to think again at once (`news`), in ships lost; what a
    -- station lost counts as.
    self.newsAt, self.newsPerStation = 3, 5
    -- Experience of war an officer earns for a ship destroyed in the system they have charge of.
    self.experiencePerKill = 0.2
    ---@type integer|nil The system the live game runs (`LiveHistorySystem`)
    self.live = nil
end)

---@param model CivModel
---@param faction CivFaction
---@return CivPlan
local function planOf(model, faction)
    local plan = faction.plan
    if not plan then
        plan = { goals = {}, thinkAt = model.year, wars = 0 }
        faction.plan = plan
    end
    return plan
end

---@param model CivModel
---@param figureId integer|nil
---@return table<string, number>
local function characterOf(model, figureId)
    local figure = figureId and model.figures[figureId]
    if not figure then return Character.values(nil) end
    -- Their words never change: kept with the model's other indexes.
    local cache = model.cache.characters
    if not cache then
        cache = {}
        model.cache.characters = cache
    end
    local values = cache[figureId]
    if not values then
        values = Character.values(figure.traits)
        cache[figureId] = values
    end
    return values
end

---How bold a faction's leader is, -1 to 1.
---@param model CivModel
---@param faction CivFaction
---@return number
function CivStrategyProcess.boldness(model, faction)
    return Character.boldness(characterOf(model, faction.ruler))
end

---The part of a fight's balance that is `a`'s, by the squares of the strengths (as `CombatPower.balance`).
---@param a number
---@param b number
---@return number
local function odds(a, b)
    local a2, b2 = a * a, b * b
    return a2 + b2 > 0 and a2 / (a2 + b2) or 0.5
end

---@param model CivModel
---@param years number
function CivStrategyProcess:step(model, years)
    local alive = model:territory()
    local byFaction = nil
    for _, faction in ipairs(alive) do
        local plan = planOf(model, faction)
        local ended = #plan.goals > 0 and self:review(model, faction, plan, years)
        if ended or model.year >= plan.thinkAt or plan.wars ~= faction.wars or (plan.news or 0) >= self.newsAt then
            byFaction = byFaction or model:holdingsByFaction()
            self:think(model, faction, plan, byFaction[faction.id] or {})
        end
    end
end

---Tells the leaders what happened between two factions, as facts from outside the model's own steps (the live game's
---losses, `Mind`): once enough has, both think again at the next step, whatever the year. The officer who has
---charge there of the side that destroyed something learns by it.
---@param model CivModel
---@param victim integer A faction, 0 for one the model doesn't know
---@param killer integer A faction, 0 for one the model doesn't know (the player, pirates)
---@param systemId integer|nil
---@param ships number Destroyed
---@param stations number|nil Destroyed
function CivStrategyProcess:news(model, victim, killer, systemId, ships, stations)
    local weight = ships + (stations or 0) * self.newsPerStation
    for _, id in ipairs({ victim, killer }) do
        local faction = model.factions[id]
        if faction and faction.alive then
            local plan = planOf(model, faction)
            plan.news = (plan.news or 0) + weight
        end
    end
    local goal = systemId and killer ~= victim and CivStrategyProcess.goalIn(model.factions[killer], systemId)
    local officer = goal and goal.officer and model.figures[goal.officer]
    if officer and model:living(officer) then
        officer.experience = officer.experience or {}
        officer.experience.war = (officer.experience.war or 0) + self.experiencePerKill * weight
    end
end

-- Goals --------------------------------------------------------------------------------------------

---What an enemy has in a system against the faction: stations and ships.
---@param model CivModel
---@param s CivSystem
---@param factionId integer
---@return number stations, number ships, integer|nil strongest The enemy with the most there
local function enemyIn(model, s, factionId)
    local stations, ships, strongest, most = 0, 0, nil, -1
    for _, o in ipairs(s.holdings) do
        if o.faction ~= factionId and model:atWar(factionId, o.faction) then
            stations, ships = stations + o.stations, ships + o.fleet
            local weight = o.stations + o.fleet
            if weight > most then strongest, most = o.faction, weight end
        end
    end
    return stations, ships, strongest
end

---How a goal stands: nil while it goes on, else how it ended (`Careers.settle`).
---@param model CivModel
---@param faction CivFaction
---@param goal CivGoal
---@return string|nil
function CivStrategyProcess:outcome(model, faction, goal)
    local s = model.systems[goal.system]
    if goal.kind == "take" then
        if s.owner == faction.id then return "reached" end
        if select(3, enemyIn(model, s, faction.id)) == nil then return "ended" end
    else
        local own = model:holding(s, faction.id)
        if not own or own.stations <= 0 then return "failed" end
        local _, ships = enemyIn(model, s, faction.id)
        if ships <= 0 then return "held" end
    end
    if faction.fleet < goal.fleet * self.ruin then return "failed" end
    if model.year - goal.since >= self.patience then return goal.kind == "hold" and "held" or "failed" end
    return nil
end

---Sees how the faction's goals stand: who is in charge learns by it, and those that ended are settled. Returns
---whether the leader has to think again: a goal ended, or has nobody in charge.
---@param model CivModel
---@param faction CivFaction
---@param plan CivPlan
---@param years number
---@return boolean
function CivStrategyProcess:review(model, faction, plan, years)
    local ended = false
    for i = #plan.goals, 1, -1 do
        local goal = plan.goals[i]
        local officer = goal.officer and model.figures[goal.officer]
        if officer and model:living(officer) then
            officer.experience = officer.experience or {}
            officer.experience.war = (officer.experience.war or 0) + self.experience * years
            self:risk(model, faction, goal, officer, years)
        end
        -- One who fell or rose to lead leaves a goal to be given to another.
        if not officer or not model:living(officer) then ended = true end
        local outcome = self:outcome(model, faction, goal)
        if outcome then
            ended = true
            table.remove(plan.goals, i)
            if officer and not officer.died then self:settle(model, faction, officer, outcome) end
        end
    end
    return ended
end

---An admiral whose fleet is in a fight may fall in it, the likelier the worse it goes.
---@param model CivModel
---@param faction CivFaction
---@param goal CivGoal
---@param officer CivFigure
---@param years number
function CivStrategyProcess:risk(model, faction, goal, officer, years)
    -- In the live system the live game decides who dies, and the player's death is never the history's.
    if goal.system == self.live or officer.player then return end
    local s = model.systems[goal.system]
    local own = model:holding(s, faction.id)
    local _, ships, enemy = enemyIn(model, s, faction.id)
    if not own or own.fleet <= 0 or ships <= 0 then return end
    local rate = self.fall * 2 * ships / (ships + own.fleet)
    if model:happens(officer, "fall", rate, years) then self:fallen(model, faction, officer, s.id, enemy) end
end

---An officer is killed: told in the chronicle when their name was known.
---@param model CivModel
---@param faction CivFaction
---@param officer CivFigure
---@param place integer
---@param enemy integer|nil
function CivStrategyProcess:fallen(model, faction, officer, place, enemy)
    if officer.fame >= 5 then
        model:record(model.Kind.Fallen, { actors = { faction.id, enemy }, figures = { officer.id }, place = place,
            magnitude = 1 + officer.fame / 20, cause = faction.lastWar })
    end
    model:retire(officer, "fell in battle")
end

---What the end of a goal does to the one who had it: what they learned, the trust in them, and their post when it
---is gone.
---@param model CivModel
---@param faction CivFaction
---@param officer CivFigure
---@param outcome string
function CivStrategyProcess:settle(model, faction, officer, outcome)
    officer.trust = Careers.settle(officer.trust, outcome)
    if outcome == "reached" then officer.experience.war = officer.experience.war + self.triumph end
    if Careers.relieved(officer.trust, characterOf(model, faction.ruler)) then
        for i, id in ipairs(faction.officers or {}) do
            if id == officer.id then table.remove(faction.officers, i) break end
        end
        officer.relieved = model.year
    end
end

---The officer for a goal: the best of the faction's that has none, or a new one who rose from its captains when
---that is worth more. Never the player, who leads the fleet they are with.
---@param model CivModel
---@param faction CivFaction
---@param busy table<integer, boolean>
---@return CivFigure
function CivStrategyProcess:appoint(model, faction, busy)
    local officers = faction.officers or {}
    faction.officers = officers
    for i = #officers, 1, -1 do
        local figure = model.figures[officers[i]]
        if not figure or not model:living(figure) or figure.id == faction.ruler then table.remove(officers, i) end
    end
    local character = characterOf(model, faction.ruler)
    local best, score = Careers.pick(officers, "Admiral", character, function(id)
        return not busy[id] and not model.figures[id].player and model.figures[id] or nil
    end)
    if best and score >= Careers.score({}, "Admiral", character) then return model.figures[best] end
    if #officers >= self.officers then
        -- The least of them goes back to their ship.
        local least, lowest = nil, math.huge
        for i, id in ipairs(officers) do
            local figure = model.figures[id]
            local worth = not busy[id] and not figure.player and Careers.score(figure, "Admiral", character)
            if worth and worth < lowest then least, lowest = i, worth end
        end
        if least then table.remove(officers, least) end
    end
    local figure = model:newFigure(faction, "admiral")
    officers[#officers + 1] = figure.id
    return figure
end

---A leader's thought: where they live, and at war the goals of their fleet.
---@param model CivModel
---@param faction CivFaction
---@param plan CivPlan
---@param held { [1]: CivSystem, [2]: CivHolding }[]
function CivStrategyProcess:think(model, faction, plan, held)
    plan.wars, plan.thinkAt, plan.news = faction.wars, model.year + self.thinkYears, 0
    self:settleIn(model, faction, held)
    if faction.wars <= 0 then
        plan.goals = {}
        return
    end
    local boldness = CivStrategyProcess.boldness(model, faction)
    local standing = {}
    for _, goal in ipairs(plan.goals) do standing[goal.system] = goal end
    local force = faction.fleet * self.warShare / self.targets
    local options, seen = {}, {}
    local function consider(s)
        if seen[s.id] then return end
        seen[s.id] = true
        local stations, ships, enemy = enemyIn(model, s, faction.id)
        if not enemy then return end
        local own = model:holding(s, faction.id)
        local mine = own and own.stations or 0
        local before = standing[s.id]
        local kind, score, good
        if mine > 0 and ships > 0 and mine >= stations then
            -- Theirs, with an enemy fleet in it: before any other.
            kind, score = "hold", 100 + mine
        elseif stations > 0 then
            local chance = odds(force + mine * self.stationDefence, ships + stations * self.stationDefence)
            if chance >= (self.takeOdds - 0.2 * boldness) * (before and 0.7 or 1) then
                kind = "take"
                local worth
                worth, good = Needs.worth(model, faction, s.id)
                score = (1 + stations + (s.capital and 4 or 0)) ^ 0.5 * chance * (1 + self.wantWorth * worth)
            end
        end
        if not kind then return end
        if before and before.kind == kind then score = score * self.steady end
        options[#options + 1] = { kind = kind, system = s.id, against = enemy, score = score, good = good }
    end
    for _, entry in ipairs(held) do
        consider(entry[1])
        if entry[2].stations > 0 then
            for _, id in ipairs(Ways.from(entry[1])) do consider(model.systems[id]) end
        end
    end
    table.sort(options, function(a, b)
        if a.score ~= b.score then return a.score > b.score end
        return a.system < b.system
    end)
    local goals, busy = {}, {}
    for i = 1, math.min(self.targets, #options) do
        local option = options[i]
        local goal = standing[option.system]
        if goal and goal.kind == option.kind then
            goal.score, goal.against, goal.good = option.score, option.against, option.good
        else
            option.since, option.fleet = model.year, faction.fleet
            goal = option
        end
        local officer = goal.officer and model.figures[goal.officer]
        if officer and model:living(officer) then busy[officer.id] = true else goal.officer = nil end
        goals[i] = goal
    end
    for _, goal in ipairs(goals) do
        goal.share = 1 / #goals
        if not goal.officer then
            goal.officer = self:appoint(model, faction, busy).id
            busy[goal.officer] = true
        end
    end
    plan.goals = goals
end

---The faction's goal in a system, or nil.
---@param faction CivFaction|nil
---@param systemId integer
---@return CivGoal|nil
function CivStrategyProcess.goalIn(faction, systemId)
    for _, goal in ipairs(faction and faction.plan and faction.plan.goals or {}) do
        if goal.system == systemId then return goal end
    end
    return nil
end

---What the one in charge there adds to the strength of the faction's ships in a system.
---@param model CivModel
---@param goal CivGoal
---@return number
function CivStrategyProcess:edgeOf(model, goal)
    local officer = goal.officer and model.figures[goal.officer]
    return officer and not officer.died and Careers.edge(officer.experience, self.edge) or 1
end

-- War and peace ------------------------------------------------------------------------------------

---Whether a faction's leader goes to war with another they have reason to: by the odds, their character, what they
---covet of the other's (`Needs.covets`), and the wars they are in. One who won't is asked again after `askYears`.
---@param model CivModel
---@param faction CivFaction
---@param enemy CivFaction
---@param grudge boolean Whether the two leaders are rivals
---@param want number|nil 0..1
---@return boolean
function CivStrategyProcess:willing(model, faction, enemy, grudge, want)
    if faction.player then return false end
    local byFaction = model:holdingsByFaction()
    local function strength(f)
        local sum = f.fleet
        for _, entry in ipairs(byFaction[f.id] or {}) do sum = sum + entry[2].stations * self.stationDefence end
        return sum
    end
    -- An enemy who fights others already has less to meet them with.
    local chance = odds(strength(faction), strength(enemy) / (1 + 0.5 * enemy.wars))
    local least = self.warOdds - 0.25 * CivStrategyProcess.boldness(model, faction) + self.warsWeigh * faction.wars
        - (grudge and 0.1 or 0) - self.wantOdds * ((want or 0) - 0.15)
    return chance >= least
end

-- The leader's safety ------------------------------------------------------------------------------

---The leader lives in the safest place their faction holds: its capital, unless that is on a front and another is
---much safer.
---@param model CivModel
---@param faction CivFaction
---@param held { [1]: CivSystem, [2]: CivHolding }[]
function CivStrategyProcess:settleIn(model, faction, held)
    local best, safest = nil, -math.huge
    for _, entry in ipairs(held) do
        local s, h = entry[1], entry[2]
        if h.stations > 0 then
            local _, ships = enemyIn(model, s, faction.id)
            local safety = h.stations * self.stationDefence + h.fleet - 2 * ships
            if s.owner == faction.id then safety = safety * 1.5 end
            if s.capital and s.owner == faction.id then safety = safety * 2 end
            if s.id == faction.seat then safety = safety * 1.5 end
            if safety > safest then best, safest = s.id, safety end
        end
    end
    faction.seat = best
end

---How well a faction's leader is guarded where they live, 0 to 1.
---@param model CivModel
---@param faction CivFaction
---@return number
function CivStrategyProcess.guarded(model, faction)
    local s = faction.seat and model.systems[faction.seat]
    local h = s and model:holding(s, faction.id)
    if not h then return 0 end
    local guard = h.fleet + h.stations * 0.5
    return guard / (guard + 10)
end

---A system was taken from the faction by force: a leader who lived there gets away, or is killed. Returns whether
---they were.
---@param model CivModel
---@param faction CivFaction
---@param systemId integer
---@param by integer The faction that took it
---@param cause integer|nil
---@return boolean killed
function CivStrategyProcess:strike(model, faction, systemId, by, cause)
    if faction.seat ~= systemId or not faction.alive then return false end
    faction.seat = nil
    planOf(model, faction).thinkAt = model.year
    local ruler = model.figures[faction.ruler]
    if not ruler or ruler.died then return false end
    -- The bold stay too long.
    if model:draw(faction) < self.escape - 0.2 * CivStrategyProcess.boldness(model, faction) then return false end
    self:leaderKilled(model, faction, systemId, by, cause)
    return true
end

---A faction's leader is killed by an enemy, and another follows.
---@param model CivModel
---@param faction CivFaction
---@param systemId integer|nil Where
---@param by integer|nil The faction that did it
---@param cause integer|nil
function CivStrategyProcess:leaderKilled(model, faction, systemId, by, cause)
    local ruler = model.figures[faction.ruler]
    local place = systemId and model.systems[systemId]
    local event = model:record(model.Kind.Fallen, { actors = { faction.id, by }, figures = { ruler.id },
        place = systemId, magnitude = 3 + ruler.fame / 10, outcome = "leader", cause = cause })
    model:retire(ruler, "killed at " .. (place and place.name or "their seat"))
    planOf(model, faction).thinkAt = model.year
    local people = model:process("people")
    if people then people:succeed(model, faction, ruler, event) end
end

---The officers of a faction who have a post: a goal, or a home fleet (`CivHolding.admiral`).
---@param model CivModel
---@param faction CivFaction
---@param systemId integer A system whose posts don't count
---@return table<integer, boolean> By their id
local function posted(model, faction, systemId)
    local busy = {}
    for _, goal in ipairs(planOf(model, faction).goals) do
        if goal.officer and goal.system ~= systemId then busy[goal.officer] = true end
    end
    for _, held in ipairs(model:holdingsByFaction()[faction.id] or {}) do
        local holding = held[2]
        if holding.home and holding.admiral and held[1].id ~= systemId then busy[holding.admiral] = true end
    end
    return busy
end

---The officer who leads a faction's home fleet in a system: the one who has that post, else the best of those with
---none, who gets it. Nil without a home fleet there, or with nobody free. Only the systems the player comes to have
---one by name.
---@param model CivModel
---@param faction CivFaction
---@param systemId integer
---@return CivFigure|nil
function CivStrategyProcess:homeOfficer(model, faction, systemId)
    local holding = model:holding(model.systems[systemId], faction.id)
    if not holding or not holding.home then return nil end
    local busy = posted(model, faction, systemId)
    local function free(id)
        local figure = model.figures[id]
        return figure and not busy[id] and not figure.relieved and id ~= faction.ruler
            and figure.faction == faction.id and model:living(figure) and figure or nil
    end
    if not (holding.admiral and free(holding.admiral)) then
        holding.admiral = Careers.pick(faction.officers or {}, "Admiral", characterOf(model, faction.ruler),
            function(id)
                local figure = free(id)
                return figure and not figure.player and figure or nil
            end)
    end
    return model.figures[holding.admiral]
end

---Puts one who leads the faction's ships in a system in charge of its goal there, as one of its officers, and of its
---home fleet there. With officers enough, one without a post makes room.
---@param model CivModel
---@param faction CivFaction
---@param figure CivFigure
---@param systemId integer
function CivStrategyProcess:enlist(model, faction, figure, systemId)
    local officers = faction.officers or {}
    faction.officers = officers
    local goal = CivStrategyProcess.goalIn(faction, systemId)
    local holding = model:holding(model.systems[systemId], faction.id)
    for _, other in ipairs(planOf(model, faction).goals) do
        if other.officer == figure.id and other ~= goal then other.officer = nil end
    end
    if goal then goal.officer = figure.id end
    if holding and holding.home then holding.admiral = figure.id end
    local busy = posted(model, faction, systemId)
    figure.relieved = nil
    for _, id in ipairs(officers) do if id == figure.id then return end end
    if #officers >= self.officers then
        for i, id in ipairs(officers) do
            if not busy[id] and not (model.figures[id] or {}).player then table.remove(officers, i) break end
        end
    end
    officers[#officers + 1] = figure.id
end

---One who led ships of the faction leaves its service: another gets each post they had.
---@param model CivModel
---@param faction CivFaction
---@param figure CivFigure
function CivStrategyProcess:discharge(model, faction, figure)
    for i, id in ipairs(faction.officers or {}) do
        if id == figure.id then table.remove(faction.officers, i) break end
    end
    for _, goal in ipairs(planOf(model, faction).goals) do
        if goal.officer == figure.id then goal.officer = nil end
    end
    for _, held in ipairs(model:holdingsByFaction()[faction.id] or {}) do
        if held[2].admiral == figure.id then held[2].admiral = nil end
    end
    figure.relieved = model.year
end

---Who governs the faction's stations in a system, nil where it has none. Only the systems the player comes to
---have one by name.
---@param model CivModel
---@param faction CivFaction
---@param systemId integer
---@return CivFigure|nil
function CivStrategyProcess:governorOf(model, faction, systemId)
    local holding = model:holding(model.systems[systemId], faction.id)
    if not holding or holding.stations <= 0 then return nil end
    local figure = holding.governor and model.figures[holding.governor]
    if not figure or not model:living(figure) or figure.faction ~= faction.id then
        figure = model:newFigure(faction, "governor")
        holding.governor = figure.id
    end
    return figure
end

---The officer to follow a leader who leaves no heir: the best of the faction's, by the character of the one who is
---gone; nil when it has none.
---@param model CivModel
---@param faction CivFaction
---@param ruler CivFigure
---@return CivFigure|nil
function CivStrategyProcess.successor(model, faction, ruler)
    local id = Careers.pick(faction.officers or {}, "Leader", characterOf(model, ruler.id), function(officerId)
        local figure = model.figures[officerId]
        return figure and figure.id ~= ruler.id and not figure.player and model:living(figure) and figure or nil
    end)
    if not id then return nil end
    for i, officerId in ipairs(faction.officers) do
        if officerId == id then table.remove(faction.officers, i) break end
    end
    for _, goal in ipairs(planOf(model, faction).goals) do
        if goal.officer == id then goal.officer = nil end
    end
    planOf(model, faction).thinkAt = model.year
    local figure = model.figures[id]
    if figure.role == "admiral" then figure.rose = model.year end
    figure.role, figure.diesAt = "ruler", nil
    return figure
end

return CivStrategyProcess
