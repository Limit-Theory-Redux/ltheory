local CombatPower = require("Shared.Combat.CombatPower")

---What an admiral decides for their fleet, from what they know: plain data in, plain data out, so it can be
---tested alone. They weigh their fleet against what they know of the enemy at each place and
--- - **withdraw** when the fight they are in is clearly lost and there is a way home, or none is left here;
--- - **defend** a station of their own that is threatened, or one of a faction sworn to theirs;
--- - **attack** the most valuable place whose defenders they can probably beat;
--- - **hold** otherwise, by their most valuable station or where they came in.
---
---With no enemy known of, one who has their base here (`AdmiralBase`) lies at **anchor** there, and from time to time
---has a group **patrol** their realm's stations and its gate, one after another; the bolder, the sooner.
---
---Whenever they lack the strength for what they want they also call for help, if there is any.
---
---What odds they take is a matter of character (`boldness`), and of patience: the longer they hold, the
---less they ask for. One sent to take the system asks for less, one sent to hold it for more (`goal`).
---
---Design: doc/script/factions.md ("Admirals")
---@class AdmiralPlan
local AdmiralPlan = {}

---@class AdmiralPlace A place to fight for: an enemy's station or fleet, or a station of their own
---@field id integer
---@field value number What it is worth to them (1: a plain station)
---@field own number Their fleet's strength there (`CombatPower.strength`)
---@field enemy number The enemy's, as far as they know
---@field distance number From the fleet, in metres
---@field sworn boolean|nil A station of a faction sworn to theirs

---@class AdmiralBase A naval base here
---@field id integer
---@field stops integer[] What a patrol from it calls at, in order: stations and gates
---@field there boolean Whether the group on patrol is where it was sent
---@field sinceS number How long the plan has stood, or since when the patrol is there, in seconds

---@class AdmiralSituation
---@field base AdmiralBase|nil
---@field fight { own: number, enemy: number }|nil The enemies within reach of the fleet now
---@field posts AdmiralPlace[] Their faction's stations, and those of the factions sworn to it
---@field targets AdmiralPlace[]
---@field help boolean Whether ships next door could come now
---@field home boolean Whether there is a system to withdraw to
---@field boldness number -1 (careful) to 1 (bold)
---@field heldS number How long they have held, in seconds
---@field plan string|nil What they are at
---@field targetId integer|nil
---@field goal string|nil "take" or "hold": what their leader wants of the system

---@class AdmiralDecision
---@field plan string "attack", "defend", "hold", "withdraw", "anchor" or "patrol"
---@field targetId integer|nil
---@field call boolean Whether they call for help
---@field odds number 0 to 1, as they reckon them (1 with nothing to fight)

---The first place of the most worth, the lowest id among equals.
---@param places AdmiralPlace[]
---@param worthOf fun(place: AdmiralPlace): number|nil nil: not to be thought of
---@return AdmiralPlace|nil
local function best(places, worthOf)
    local first, most = nil, nil
    for _, place in ipairs(places) do
        local worth = worthOf(place)
        if worth and (not most or worth > most or (worth == most and place.id < first.id)) then
            first, most = place, worth
        end
    end
    return first
end

---@param place AdmiralPlace
---@return number
local function oddsAt(place) return CombatPower.balance(place.own, place.enemy) end

---Where a patrol goes from where it is: on to the next stop when it has had a look round, home after the last.
---@param base AdmiralBase
---@param targetId integer|nil Where it was sent
---@param cfg table `Config.game.admirals`
---@return integer|nil stop nil after the last, or for one that was sent to none of them
function AdmiralPlan.nextStop(base, targetId, cfg)
    local seen = base.there and base.sinceS >= cfg.lookS
    for i, id in ipairs(base.stops) do
        if id == targetId then return base.stops[seen and i + 1 or i] end
    end
    return nil
end

---What an admiral does with nobody to fight, from their base.
---@param s AdmiralSituation
---@param base AdmiralBase
---@param cfg table
---@return AdmiralDecision
local function atPeace(s, base, cfg)
    local next = nil
    if s.plan == "patrol" then
        next = AdmiralPlan.nextStop(base, s.targetId, cfg)
    elseif s.plan == "anchor" and base.sinceS >= cfg.anchorS * (1 - s.boldness * cfg.anchorShift) then
        next = base.stops[1]
    end
    if next then return { plan = "patrol", targetId = next, call = false, odds = 1 } end
    return { plan = "anchor", targetId = base.id, call = false, odds = 1 }
end

---@param s AdmiralSituation
---@param cfg table `Config.game.admirals`
---@return AdmiralDecision
function AdmiralPlan.decide(s, cfg)
    local accept = cfg.acceptOdds - s.boldness * cfg.boldShift
        - math.min(1, s.heldS / cfg.patienceS) * cfg.patienceShift
    if s.goal then accept = accept + (s.goal == "take" and -cfg.goalShift or cfg.goalShift) end
    local quit = cfg.quitOdds - s.boldness * cfg.boldShift
    -- With stations of their own here to lose they stay longer.
    local own = 0
    for _, post in ipairs(s.posts) do own = own + (post.sworn and 0 or 1) end
    if own > 0 then quit = quit * cfg.homeStand end

    -- One with their base here has nowhere else to go.
    local home = s.home and not s.base
    if s.fight and home then
        local odds = CombatPower.balance(s.fight.own, s.fight.enemy)
        if odds < quit then return { plan = "withdraw", call = false, odds = odds } end
    end

    -- Nobody left to fight, and nothing of their own to watch over: home.
    if #s.targets == 0 and own == 0 and home then return { plan = "withdraw", call = false, odds = 1 } end

    local threatened = best(s.posts, function(place) return place.enemy > 0 and place.value or nil end)
    if threatened then
        local odds = oddsAt(threatened)
        return { plan = "defend", targetId = threatened.id, call = s.help and odds < accept, odds = odds }
    end

    local target = best(s.targets, function(place)
        local odds, at = oddsAt(place), s.plan == "attack" and s.targetId == place.id
        -- What they are at they don't drop for a little less, or for a little more elsewhere.
        if odds < accept - (at and cfg.resolve or 0) then return nil end
        return place.value * odds / (1 + place.distance / cfg.farM) * (at and 1 + cfg.resolve * 2 or 1)
    end)
    if target then return { plan = "attack", targetId = target.id, call = false, odds = oddsAt(target) } end

    if s.base and #s.targets == 0 and not s.fight then return atPeace(s, s.base, cfg) end
    local post = best(s.posts, function(place) return place.value end)
    return { plan = "hold", targetId = post and post.id or nil, call = s.help and #s.targets > 0, odds = 1 }
end

return AdmiralPlan
