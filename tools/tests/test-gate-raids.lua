--[[----------------------------------------------------------------------------
  test-gate-raids: fighting over gatefire (Modules.Navigation.Managers.GateRaids):
  gates drained and put out at war, what a dark gate stops, lighting it again,
  the border war through low gates, convoys robbed, contracts for fuel, saves.
----------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    return thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-gate%-raids%.lua$") or "."
end)()

package.path = table.concat({
    repoRoot .. "/tools/?.lua",
    repoRoot .. "/script/?.lua",
    repoRoot .. "/script/?/__init__.lua",
    package.path,
}, ";")

local HeadlessCombat = require("lib.headless-combat")
HeadlessCombat.setup({ repoRoot = repoRoot, quietWarn = true })
require("Shared.Definitions.ProductionDefs")

local BountyBoard = require("Modules.Economy.Managers.BountyBoard")
local ContractBoard = require("Modules.Economy.Managers.ContractBoard")
local GalaxyEconomy = require("Modules.Economy.Managers.GalaxyEconomy")
local GalaxyGenerator = require("Modules.Navigation.Managers.GalaxyGenerator")
local Gatefire = require("Modules.Navigation.Managers.Gatefire")
local GateRaids = require("Modules.Navigation.Managers.GateRaids")
local PlayerCargo = require("Modules.Economy.Managers.PlayerCargo")
local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
local Polities = require("Modules.NPC.Polities")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")

local passed, failed = 0, 0
---@param cond boolean
---@param msg string
local function check(cond, msg)
    if cond then
        passed = passed + 1
        print("  PASS  " .. msg)
    else
        failed = failed + 1
        io.stderr:write("  FAIL  " .. msg .. "\n")
    end
end

local cfg = Config.game.gatefire
local galaxy = GalaxyGenerator:generate(707, { position = Position(0, 0, 0), name = "RaidHome" },
    ScaleConfig.universe, Config.game.galaxy)
for i, system in ipairs(galaxy.systems) do system.hostility = i % 4 + 1 end
Polities:generate(galaxy, 707, 1, 1)
GalaxyEconomy:reset()

---@type string[]
local said = {}
---@class (exact) GateRaidTestGame
---@field galaxy Galaxy
---@field currentSystemId integer
---@field simTime number
---@field stations StationEntity[]|nil
---@field notify fun(self: GateRaidTestGame, text: string)
---@field logMessage fun(self: GateRaidTestGame, text: string)

---@type GateRaidTestGame
local stub = {
    galaxy = galaxy, currentSystemId = 1, simTime = 100,
    notify = function(_, text) said[#said + 1] = tostring(text) end,
    logMessage = function(_, text) said[#said + 1] = tostring(text) end,
}
local game = stub --[[@as Meridian]]
local r = RNG.Create(5)

print("1. Raids")
GateRaids.reset()
local targets = GateRaids.targets(galaxy)
local allAtWar = #targets > 0
for _, t in ipairs(targets) do
    local owner = Polities:ownerOf(t.at)
    allAtWar = allAtWar and owner ~= nil and Polities:isAtWar(owner.id, t.by)
end
check(allAtWar, string.format("only gates across a war are struck (%d)", #targets))
local drained, dark, alwaysAWay = 0, 0, true
for _ = 1, 60 do
    Gatefire.dark = {}
    local raid = GateRaids.strike(game, r)
    assert(raid)
    if raid.kind == "dark" then
        dark = dark + 1
        local round = GalaxyGenerator:route(galaxy, raid.at, raid.to, function(a, b)
            return Gatefire.state(a, b) ~= "dark"
        end)
        alwaysAWay = alwaysAWay and round ~= nil and #round > 1
    elseif Gatefire.state(raid.at, raid.to) == "guttering" or Gatefire.fuel(raid.at, raid.to) <= 0 then
        drained = drained + 1
    end
end
check(drained + dark == 60 and drained > dark and dark > 0, string.format("most are drained (%d), some go dark (%d)", drained, dark))
check(alwaysAWay, "one that goes dark always leaves another way round")
check(#said > 0, "and the player hears of it")

print("2. A dark gate")
---@type GalaxyLink|nil
local link
for _, l in ipairs(galaxy.links) do
    Gatefire.dark = {}
    if not link and GateRaids.canGoDark(galaxy, l.a, l.b) then link = l end
end
assert(link)
local a, b = link.a, link.b
Gatefire.set(a, b, 100)
Gatefire.putOut(a, b, 700)
check(Gatefire.state(a, b) == "dark" and Gatefire.state(b, a) == "dark" and Gatefire.linkState(link) == "dark",
    "it is out on both sides")
check(Gatefire.toll(a, b, "S") == nil and Gatefire.toll(b, a, "C") == nil, "nobody passes, however small")
check(not GateRaids.canGoDark(galaxy, a, b) and not GateRaids.canGoDark(galaxy, galaxy.links[1].a, galaxy.links[1].b),
    "and no other goes out meanwhile")
local round = Gatefire.route(galaxy, a, b, "S")
assert(round)
check(#round > 1, "routes go round it")
Gatefire.step(galaxy, a, 1, 0, function(units) return units end)
check(Gatefire.fuel(a, b) == 0, "nothing is put in its tank")
check(Gatefire.warWeight(a, b) == 0, "no army presses through it")
stub.simTime = 699
GateRaids.update(game, 0.1)
check(Gatefire.state(a, b) == "dark", "it stays out for its time")
stub.simTime = 701
GateRaids.update(game, 0.1)
check(Gatefire.state(a, b) == "ember", "then the Vesperate lights it, down to its embers")

print("3. Lighting it by hand")
stub.currentSystemId = a
Gatefire.putOut(a, b, 5000)
---@type { destination: GalaxySystem }
local placed = { destination = galaxy.systems[b] }
local gate = placed --[[@as JumpGatePlacement]]
local fire = Gatefire.itemId()
PlayerCargo:reset()
PlayerWallet:reset()
local before = PlayerWallet:get()
check(not GateRaids.relightWith(game, gate) and Gatefire.state(a, b) == "dark", "without gatefire aboard it stays out")
PlayerCargo:get():add(fire, cfg.raids.relight.units + 5)
check(GateRaids.relightWith(game, gate) and Gatefire.state(a, b) == "guttering", "with enough of it, it burns again")
check(PlayerCargo:get():count(fire) == 5 and PlayerWallet:get() == before + cfg.raids.relight.pay,
    "that much is used, and the Vesperate pays")

print("4. The border war")
---@type GateRaidTarget|nil
local front = GateRaids.targets(galaxy)[1]
assert(front)
for _, id in ipairs(Gatefire.gatesOf(galaxy, front.at)) do Gatefire.set(id, front.at, 100) end
local _, open = Polities:pressureOn(front.at, "hostile")
for _, id in ipairs(Gatefire.gatesOf(galaxy, front.at)) do Gatefire.set(id, front.at, 1) end
local _, low = Polities:pressureOn(front.at, "hostile")
check(open > 0 and math.abs(low - open * cfg.war.guttering) < 1e-6, "an enemy presses less through gates that gutter")

print("5. Contracts")
GalaxyEconomy:reset()
GateRaids.reset()
local gates = Gatefire.gatesOf(galaxy, a)
for _, id in ipairs(gates) do Gatefire.set(a, id, 100) end
check(Gatefire.needy(galaxy, a) == nil, "no gate asks for fuel while they are bright")
Gatefire.set(a, b, 5)
local needy, short = Gatefire.needy(galaxy, a)
check(needy == b and short == cfg.tank - 5, "a low one does")
---@type { key: string, label: string, faction: string, position: Position, radius: number }
local place = { key = "1:1", label = "Test", faction = "none", position = Position(0, 0, 0), radius = 1 }
local dock = place --[[@as StationDock]]
local offer = ContractBoard:draw(game, dock, "procure", 1)
assert(offer)
check(offer.gateTo == b and offer.itemId == fire and (offer.units or 0) > 0, "and a station's contract is for it: " .. offer.title)
check(offer.reward >= (offer.units or 0) * 320 * cfg.contract.premium[1] - 50, "paid over the price")

local shelf = 200
---@class (exact) GateRaidTestStock
---@field count fun(): integer
---@field getRecipes fun(): ProductionDefinition[]
---@field list fun(): ItemStack[]

---@type { isValid: (fun(): boolean), get: (fun(): GateRaidTestStock) }
local hub = { isValid = function() return true end, get = function() return {
    count = function() return shelf end, getRecipes = function() return {} end, list = function() return {} end,
} end }
stub.stations = { hub --[[@as StationEntity]] }
offer = ContractBoard:draw(game, dock, "procure", 1)
check(not (offer and offer.gateTo), "none is posted for fuel the shelves here can give")
shelf = 100
offer = ContractBoard:draw(game, dock, "procure", 1)
check(offer ~= nil and offer.gateTo == b and offer.units == 15, "only for the rest")
stub.stations = {}

print("6. Saves")
Gatefire.putOut(a, b, 9000)
Gatefire.set(a, b, 3)
local saved = GateRaids.snapshot()
GateRaids.reset()
check(Gatefire.state(a, b) ~= "dark", "a new game has no gate out")
GateRaids.restore(saved)
check(Gatefire.state(a, b) == "dark" and Gatefire.fuel(a, b) == 3, "a loaded one has those that were")
GateRaids.reset()
check(BountyBoard.jumpsBetween(galaxy, a, b) == 1, "the map itself never changes")

print(string.format("%d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
