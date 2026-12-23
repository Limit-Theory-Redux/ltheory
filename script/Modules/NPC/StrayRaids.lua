local Factions = require("Modules.NPC.Factions")
local Navigators = require("Modules.Navigation.Managers.Navigators")
local NpcLifecycle = require("Modules.NPC.NpcLifecycle")
local ResourceZones = require("Modules.Exploration.Managers.ResourceZones")
local ShipVoice = require("Shared.Audio.ShipVoice")

--- Raids off the lanes (Config.game.strayRaids). A pirate clan with a stray
--- needs no gate: now and then a warship and its raiders cross in beside a
--- hauler, tearing a rift as they come, and cross out again after a while,
--- or once the warship is badly hurt. If the player destroys it first, the
--- stray gets away in a lifeboat and asks to come aboard.
---@class (exact) StrayRaid
---@field record NpcRecord
---@field guards NpcRecord[]
---@field leavesAt number
---@field grade integer which kind of stray is aboard (Config.game.navigators.strays)
---@field name string the stray's
---@field leaving boolean|nil badly hurt, and spooling up

---@class (exact) StrayRaids
---@field timer number|nil
---@field raid StrayRaid|nil
---@field reset fun()
---@field strike fun(game: Meridian, r: RNG): StrayRaid|nil
---@field update fun(game: Meridian, dt: number)
local StrayRaids = { timer = nil, raid = nil }

local WARN, CALM = { 1.0, 0.45, 0.35 }, { 0.80, 0.66, 1.00 }

---@type RNG|nil
local rng = nil

local function cfg() return Config.game.strayRaids end

function StrayRaids.reset()
    StrayRaids.timer, StrayRaids.raid = nil, nil
    rng = nil
end

--- A warship crosses in beside one of the system's haulers.
---@param game Meridian
---@param r RNG
---@return StrayRaid|nil raid nil: nobody here to rob, or no warship for a system like this
function StrayRaids.strike(game, r)
    local c = cfg()
    local _, hostility = game:currentHostility()
    local role = c.ships[math.floor(hostility or 0) + 1]
    if not game.npcs or not role or role == "" then return nil end
    ---@type NpcRecord[]
    local prey = {}
    for _, record in ipairs(game.npcs.records) do
        if record.faction == Factions.Trader and NpcLifecycle:isActive(record) and record.body then prey[#prey + 1] = record end
    end
    if #prey == 0 then return nil end
    local mark = prey[r:getInt(1, #prey)]
    local at, dir = mark.body:getPos(), r:getDir3()
    local spot = { x = at.x + dir.x * c.distance, y = at.y + dir.y * c.distance * 0.3, z = at.z + dir.z * c.distance }
    local record = game.npcs:spawn(role, spot, r:get64())
    if not record then return nil end
    ---@type NpcRecord[]
    local guards = {}
    for _ = 1, r:getInt(c.guards[1], c.guards[2]) do
        local guard = game.npcs:spawn("pirateRaider", game.npcs:near(spot, 0.8), r:get64())
        if guard then
            game.npcs:assignGuard(guard, record)
            guards[#guards + 1] = guard
        end
    end
    record.pilot:clearActions(record)
    record.pilot:pushAction(require("Modules.NPC.Actions").Attack(mark.entity))
    ResourceZones:tear(game, spot, Config.game.jumpDrive.tearLasts)
    local grade = r:getInt(1, #Config.game.navigators.strays)
    ---@type StrayRaid
    local raid = {
        record = record, guards = guards, leavesAt = (game.simTime or 0) + c.stay, grade = grade,
        name = Navigators.strayName(r:getInt(1, 1000)),
    }
    StrayRaids.raid = raid
    game:alert("RAID", string.format("%s has crossed in beside %s, nowhere near a gate. They have a stray.",
        record.label, mark.label), WARN)
    ShipVoice.play("scanner_activity")
    return raid
end

--- The raid is over: they cross out, or the warship is gone.
---@param game Meridian
---@param raid StrayRaid
local function finish(game, raid)
    StrayRaids.raid = nil
    if NpcLifecycle:isAlive(raid.record) then
        game:notify(raid.record.label .. " has crossed out, and left no wake to follow.", { 0.75, 0.8, 0.85 })
        for _, record in ipairs({ raid.record, unpack(raid.guards) }) do
            if NpcLifecycle:isAlive(record) then game.npcs:remove(record, "crossed out") end
        end
        return
    end
    if not raid.record.killedByPlayer then return end
    if Navigators.held then
        game:notify(string.format("A lifeboat leaves the wreck. %s drifts off without a word: you have a navigator.",
            raid.name), CALM)
        return
    end
    Navigators.rescue(game, raid.name, raid.grade)
end

--- Each step.
---@param game Meridian
---@param dt number
function StrayRaids.update(game, dt)
    if not game.npcs or not game:isTravelGame() or not game.galaxy then return end
    local c, raid = cfg(), StrayRaids.raid
    if raid then
        local alive = NpcLifecycle:isAlive(raid.record)
        local health = alive and raid.record.entity:get(require("Modules.Core.Components").Health)
        local hurt = health and health:getCurrentHealth() < health:getMaxHealth() * c.fleeAt
        if hurt and not raid.leaving then
            raid.leaving = true
            raid.leavesAt = math.min(raid.leavesAt, (game.simTime or 0) + c.spool)
            game:notify(string.format("%s is spooling up to cross out: %ds.", raid.record.label, c.spool), WARN)
        end
        if not alive or (game.simTime or 0) >= raid.leavesAt then finish(game, raid) end
        return
    end
    if game.playerDead then return end
    rng = rng or RNG.Create((game.seed or 1) + 409)
    local r = rng
    if not StrayRaids.timer then StrayRaids.timer = c.every[1] + (c.every[2] - c.every[1]) * r:getUniform() end
    StrayRaids.timer = StrayRaids.timer - dt
    if StrayRaids.timer > 0 then return end
    StrayRaids.timer = nil
    StrayRaids.strike(game, r)
end

return StrayRaids
