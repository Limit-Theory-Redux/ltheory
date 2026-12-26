-- The battles a history remembers, as the player finds them (doc/script/discovery.md, Battle sites of the
-- past). In a Galaxy new game:
-- - the live system has a named signal for each battle its history remembers there and no other, at home
--   and in the nearest system with one;
-- - no battlefield, named or not, pays more than the ruleset's `battlefieldCredits`, less than any trail's end;
-- - the signal is called what its legend is; its log tells the war, the battle, both sides' losses and
--   admirals, and its strength fades with the years;
-- - its site has wrecks of both sides, in their hull styles and in the share the history says each lost,
--   each with its captain's last entry; flying up to one reads it, on a card;
-- - the same after a save and a load.
--
--   LTHEORY_BATTLESITE_SHOTS   a folder: screenshots of the site, its log's card and a captain's
--
--   ./target/release/ltr Discovery/BattleSiteTest
local Registry       = require('Core.ECS.Registry')
local WorldEvents    = require('Shared.Helpers.WorldEvents')
local ScaleConfig    = require('Config.Gen.UniverseScaleConfig')
local History        = require('Shared.History')
local Sites          = require('Modules.Sites')
local Discovery      = require('Modules.Discovery.Components')
local Salvage        = require('Modules.Salvage.Components')
local WreckSystem    = require('Modules.Salvage.Systems.WreckSystem')
local SalvageSystem  = require('Modules.Player.Systems.PlayerSalvageSystem')
local Cards          = require('Modules.UI.Systems.DiscoveryRenderSystem')
local LegendSignals  = require('Modules.Discovery.Managers.LegendSignals')
local LegendGame     = require('States.App.Tests.Support.LegendGame')

local Legends, Narrator = History.Legends, History.Narrator

---@class BattleSiteTest: LegendGame
local BattleSiteTest = LegendGame.define("BattleSiteTest", { shots = 'LTHEORY_BATTLESITE_SHOTS' })

local NEAR_M = 3000
local MAKE_FRAMES = 60 * 30

local function remembered(legend) return legend.kind == Legends.Kind.Battle and legend.notable end

---The live system's named battles are its history's.
function BattleSiteTest:checkSystem(where)
    local signals, expected, found = self:legendSignals(), 0, 0
    for _, legend in ipairs(Legends.at(self:model(), self.galaxySystem)) do
        if remembered(legend) then
            expected = expected + 1
            if self:check(signals[legend.id] ~= nil, "%s: %s has a signal", where, legend.name) then
                self:check(signals[legend.id].signal.kind == "battlefield", "%s: %s is a battlefield", where,
                    legend.name)
            end
        end
    end
    for id, s in pairs(signals) do
        if s.signal.kind == "battlefield" then
            found = found + 1
            local legend = self:model().legends[id]
            self:check(legend and remembered(legend) and legend.system == self.galaxySystem,
                "%s: a battlefield's legend %d is one remembered here", where, id)
        end
    end
    self:check(found == expected, "%s: %d named battlefields of %d", where, found, expected)
    local most, fields = Legends.setting("battlefieldCredits"), 0
    for _, signal in Registry:view(Discovery.Signal) do
        if signal.kind == "battlefield" then
            fields = fields + 1
            local pays = signal.holds.credits
            self:check(pays > 0 and pays <= most, "%s: a battlefield pays %d cr, at most %d", where, pays, most)
        end
    end
    Log.Info("BattleSiteTest: %s: %d battlefields", where, fields)
end

local function has(text, part) return text:find(part, 1, true) ~= nil end

---The signal tells its battle.
function BattleSiteTest:checkTelling(when, battle, s)
    local model, log = self:model(), s.signal.holds.log
    local title = s.entity:get(require("Modules.Core.Components.NameComponent")):getName()
    self:check(title == Legends.title(battle), "%s: it is called %s (%s)", when, Legends.title(battle), title)
    self:check(has(log, tostring(math.floor(battle.year))), "%s: its log has the year", when)
    self:check(has(log, Narrator.systemName(model, battle.system)), "%s: and the system", when)
    self:check(has(log, Narrator.factionName(model, battle.sides[2])), "%s: and the winners", when)
    for _, id in ipairs({ battle.defender or false, battle.victor or false }) do
        if id then
            local name = Narrator.figureName(model, id)
            self:check(has(log, name), "%s: and %s", when, name)
        end
    end
    local _, breaks = log:gsub("\n", "")
    self:check(breaks >= 2, "%s: it is told in several lines (%d)", when, breaks + 1)
    self:check(s.signal.strength <= 1 and s.signal.strength >= Legends.setting("leastStrength"),
        "%s: it is still heard (%.2f)", when, s.signal.strength)
    if when == "placed" then Log.Info("BattleSiteTest: %s\n%s", title, log) end
end

---Its site's wrecks, once made: by side, with what their captains wrote.
---@return Entity|nil wreck One of the losers'
function BattleSiteTest:checkSite(when, battle, s)
    self:putShip(s.signal.x, s.signal.y, s.signal.z, NEAR_M)
    self:waitUntil("the site is made", MAKE_FRAMES, function() return Sites.System:isMade(s.entity) end)
    local model = self:model()
    local names = { History.NameCulture.shortName(model.factions[battle.sides[1]].name),
        History.NameCulture.shortName(model.factions[battle.sides[2]].name) }
    local ships, first, unwritten = { 0, 0 }, nil, 0
    local said, repeated = {}, 0
    local year = tostring(math.floor(battle.year))
    for _, piece in pairs(Sites.System:piecesOf(s.entity) or {}) do
        local log = piece:get(Salvage.WreckLog)
        local side = log and (has(log.name, names[1]) and 1 or has(log.name, names[2]) and 2)
        if side and log.history and log.history.legend == battle.id and has(log.history.line, year) then
            ships[side] = ships[side] + 1
            if side == 1 and not first then first = piece end
            if said[log.history.line] then repeated = repeated + 1 end
            said[log.history.line] = true
        else
            unwritten = unwritten + 1
        end
    end
    local total = ships[1] + ships[2]
    self:check(total > 0 and unwritten == 0, "%s: each of its %d wrecks has its side's last entry (%d without)", when,
        total + unwritten, unwritten)
    local share, told = ships[1] / math.max(1, total), battle.lost[1] / (battle.lost[1] + battle.lost[2])
    self:check(math.abs(share - told) <= 1.5 / math.max(1, total) + 0.01,
        "%s: the losers' share of the wrecks is the history's (%.2f, %.2f)", when, share, told)
    Log.Info("BattleSiteTest: %s: %d wrecks of the losers, %d of the winners, %d entries said twice", when, ships[1],
        ships[2], repeated)
    return first
end

---Flies up to a wreck: its captain's entry is read.
function BattleSiteTest:readEntry(wreck)
    local examined
    local off = WorldEvents:subscribe("Examined", function(e) if e.entity == wreck then examined = true end end)
    self:waitUntil("the wreck's hulk is there", 600, function() return WreckSystem.hulks[wreck.id] ~= nil end)
    local hulk = WreckSystem.hulks[wreck.id]
    if hulk then
        local body = LegendGame.bodyOf(hulk.root)
        local p = body:getPos()
        local radii = ScaleConfig:toRealMeters(body:getBoundingRadius()
            + LegendGame.bodyOf(self.playerShip):getBoundingRadius(), "starSystem")
        self:putShip(p.x, p.y, p.z, radii + SalvageSystem.reachM * 0.4)
        self:waitUntil("the wreck is examined", 300, function() return examined end)
    end
    off()
    local line = wreck:get(Salvage.WreckLog).history.line
    local card = Cards.card
    for _, c in ipairs(Cards.cards) do if c.text == line then card = c end end
    self:check(card and card.text == line, "a card shows the captain's last entry")
    Log.Info("BattleSiteTest: %s", line)
    if self.shots then
        Cards.cards, Cards.card = { card }, nil
        self:wait(40)
        self:shoot("battlesite-captain")
    end
end

function BattleSiteTest:playScript()
    local model = self:model()
    self:check(#(model.legends or {}) > 0, "the new game's history has legends")
    for kind, rules in pairs(Legends.rules().ends) do
        self:check(kind == Legends.Kind.Battle or rules.credits.min > Legends.setting("battlefieldCredits"),
            "a trail's %s pays more than a battlefield", kind)
    end
    self:checkSystem("home")
    local battle = self:nearestLegend(remembered)
    if not self:check(battle ~= nil, "a battle is remembered somewhere") then return end
    if not self:jumpTo(battle.system) then return end
    self:checkSystem("the battle's system")
    local s = self:legendSignals()[battle.id]
    if not s then return end
    self:checkTelling("placed", battle, s)
    local wreck = self:checkSite("placed", battle, s)
    self:shoot("battlesite")
    if wreck then self:readEntry(wreck) end
    -- Examined, its log is a card of several lines.
    Cards.cards, Cards.card = {}, nil
    self:examine(s.entity)
    self:check(s.signal.examined, "the battlefield is examined")
    self:waitUntil("its log's card", 300, function() return Cards.card and Cards.card.eyebrow == "SIGNAL EXAMINED" end)
    self:check(Cards.card and #Cards.card.lines >= 3, "its card has its log's lines")
    if self.shots then
        self:wait(40)
        self:shoot("battlesite-log")
    end
    -- Saved and loaded, it is the same.
    local log, year = s.signal.holds.log, s.signal.year
    if not self:saveAndLoad() then return end
    self:checkSystem("after the load")
    s = self:legendSignals()[battle.id]
    if not s then return end
    battle = self:model().legends[battle.id]
    self:check(s.signal.holds.log == log and s.signal.year == year and s.signal.examined,
        "after the load, its log is the same")
    self:checkTelling("after the load", battle, s)
    wreck = self:checkSite("after the load", battle, s)
    if wreck then
        local again = LegendSignals.captainOf(battle.id, 1, 1)
        self:check(again and has(again.line, tostring(math.floor(battle.year))),
            "after the load, its captains are read again")
        self:check(Registry:hasEntity(wreck), "after the load, its wrecks are there")
    end
end

return BattleSiteTest
