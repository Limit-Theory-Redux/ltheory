local Actions = require("Modules.NPC.Actions")
local CoreComponents = require("Modules.Core.Components")
local Factions = require("Modules.NPC.Factions")
local Navigators = require("Modules.Navigation.Managers.Navigators")
local NpcLifecycle = require("Modules.NPC.NpcLifecycle")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local Reputation = require("Modules.NPC.Reputation")
local ShipVoice = require("Shared.Audio.ShipVoice")

--- The Vesperate's hunters (Config.game.proctors). Once a stray has been
--- noticed aboard the player's ship they come for them, every so often: a
--- Proctor and a warden or two, who say what they want and wait `grace`
--- seconds. The player may
---   * hand the stray over (F), and is paid for it;
---   * leave, by gate, dock or drive;
---   * keep them, or fire: then the Proctors attack.
--- They want the stray, not the player: with no stray aboard they go.
---@class (exact) Proctors
---@field phase "asking"|"hunting"|"leaving"|nil
---@field deadline number sim time at which they stop asking
---@field timer number|nil seconds until the next ones come
---@field records NpcRecord[]
---@field name string|nil the Proctor's
---@field reset fun()
---@field hostile fun(faction: string): boolean
---@field asking fun(game: Meridian): number|nil
---@field reward fun(stray: NavigatorHeld): integer
---@field handOver fun(game: Meridian)
---@field job fun(): NpcAction
---@field update fun(game: Meridian, dt: number)
local Proctors = { phase = nil, deadline = 0, timer = nil, records = {}, name = nil }

local WARN, CALM = { 1.0, 0.45, 0.35 }, { 0.80, 0.66, 1.00 }
local NAMES = { "Aldous Crane", "Sabine Thrall", "Merrick Vole", "Agnes Hallow", "Tiberon Sleet", "Odile Marsh" }

---@type RNG|nil
local rng = nil

local function cfg() return Config.game.proctors end

function Proctors.reset()
    Proctors.phase, Proctors.deadline, Proctors.timer = nil, 0, nil
    Proctors.records, Proctors.name = {}, nil
    rng = nil
end

--- Whether they fight the player now (Factions.isHostile).
---@param faction string
---@return boolean
function Proctors.hostile(faction)
    return faction == Factions.Vesperate and Proctors.phase == "hunting"
end

--- Seconds the Proctor still waits for the stray; nil when nobody asks.
---@param game Meridian
---@return number|nil
function Proctors.asking(game)
    if Proctors.phase ~= "asking" or not Navigators.stray() then return nil end
    return math.max(0, Proctors.deadline - (game.simTime or 0))
end

--- Move to a phase: their ships get new orders, and who shoots whom follows.
---@param game Meridian
---@param phase "asking"|"hunting"|"leaving"
local function turn(game, phase)
    Proctors.phase = phase
    for _, record in ipairs(Proctors.records) do
        if NpcLifecycle:isAlive(record) then record.pilot:clearActions(record) end
    end
    game:refreshHostilities()
end

--- What the Vesperate pays for a stray.
---@param stray NavigatorHeld
---@return integer
function Proctors.reward(stray)
    return math.floor(Config.game.navigators.strays[stray.grade].fee * cfg().payShare)
end

--- The stray goes with the Proctors, who pay for them.
---@param game Meridian
function Proctors.handOver(game)
    local stray = Navigators.stray()
    if not stray then return end
    local pay = Proctors.reward(stray)
    Navigators.held = nil
    PlayerWallet:add(pay, "Stray handed over")
    Reputation:modify(Factions.Vesperate, cfg().standing)
    game:notify(string.format("%s goes with the Proctor, and doesn't look back. The Vesperate pays %s.", stray.name,
        PlayerWallet.format(pay)), CALM)
    if Proctors.phase then turn(game, "leaving") end
end

--- What a Proctor's ship does next (Think).
---@return NpcAction
function Proctors.job()
    local game = Meridian
    local ship = game and game.playerShip
    if Proctors.phase == "hunting" and ship then return Actions.Attack(ship) end
    if Proctors.phase == "asking" and ship then return Actions.Orbit(ship, 2.2, 50, 8, "Waiting for an answer") end
    local gates = game and game.jumpGates or {}
    if #gates > 0 then return Actions.LeaveSystem(gates[1]) end
    return Actions.Wait(20)
end

---@param game Meridian
---@param stray NavigatorHeld
local function arrive(game, stray)
    local here = game:shipPosition()
    if not here or not game.npcs then return end
    rng = rng or RNG.Create((game.seed or 1) + 307)
    local c = cfg()
    local dir = rng:getDir3()
    local spot = { x = here.x + dir.x * c.distance, y = here.y + dir.y * c.distance * 0.3, z = here.z + dir.z * c.distance }
    Proctors.records = {}
    Proctors.name = "Proctor " .. NAMES[rng:getInt(1, #NAMES)]
    for i = 1, rng:getInt(c.ships[1], c.ships[2]) do
        local record = game.npcs:spawn(i == 1 and "proctor" or "proctorWarden", game.npcs:near(spot, 1.0), rng:get64())
        if record then
            if i == 1 then
                record.label = Proctors.name
                record.labelEntry.label = Proctors.name
            end
            Proctors.records[#Proctors.records + 1] = record
        end
    end
    if #Proctors.records == 0 then return end
    Proctors.deadline = (game.simTime or 0) + c.grace
    turn(game, "asking")
    game:alert("PROCTORS", string.format("%s: \"%s is ours. Hand them over, and go in peace.\" You have %d seconds.",
        Proctors.name, stray.name, c.grace), WARN)
    ShipVoice.play("security_inbound")
end

--- Whether anyone has fired on them.
---@return boolean
local function hurt()
    for _, record in ipairs(Proctors.records) do
        local health = record.entity:isValid() and record.entity:get(CoreComponents.Health)
        local defense = record.entity:isValid() and record.entity:get(require("Modules.Constructs.Components").Defense)
        if health and health:getCurrentHealth() < health:getMaxHealth() - 0.5 then return true end
        if defense and defense:getCurrentShield() < defense:getMaxShield() * 0.9 then return true end
    end
    return false
end

--- Each step.
---@param game Meridian
---@param dt number
function Proctors.update(game, dt)
    local c = cfg()
    for i = #Proctors.records, 1, -1 do
        if not NpcLifecycle:isAlive(Proctors.records[i]) then table.remove(Proctors.records, i) end
    end
    local stray = Navigators.stray()
    if Proctors.phase then
        if #Proctors.records == 0 then
            Proctors.phase, Proctors.timer = nil, nil
            game:refreshHostilities()
        elseif Proctors.phase == "leaving" then
            return
        elseif not stray or game.docked or game.playerDead then
            turn(game, "leaving")
        elseif Proctors.phase == "asking" and ((game.simTime or 0) >= Proctors.deadline or hurt()) then
            turn(game, "hunting")
            game:alert("PROCTORS", Proctors.name .. ": \"Then we'll take them from the wreck.\"", WARN)
        end
        return
    end
    if not stray or not stray.seen or game.docked or game.playerDead or not game.npcs or not game:isTravelGame() then
        return
    end
    rng = rng or RNG.Create((game.seed or 1) + 307)
    if not Proctors.timer then
        local pursuit = Config.game.navigators.strays[stray.grade].pursuit
        Proctors.timer = (c.every[1] + (c.every[2] - c.every[1]) * rng:getUniform()) / pursuit
    end
    Proctors.timer = Proctors.timer - dt
    if Proctors.timer > 0 or require("Modules.Constructs.Systems.Deception").masked(game) then return end
    Proctors.timer = nil
    arrive(game, stray)
end

return Proctors
