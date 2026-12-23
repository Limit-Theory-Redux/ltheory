local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")
local Factions            = require("Modules.NPC.Factions")
local PlayerWallet        = require("Modules.Economy.Managers.PlayerWallet")

--- What gives a pirate hideout away (Config.game.hideouts,
--- Config.game.sensors.trails).
---
--- Ion trails: pirates flying plunder home (Jobs/Pillage) and pirate
--- merchants leave a trail, a crumb every few seconds that fades over
--- minutes. Following one leads to the hideout.
---
--- Leads: a rough place for the hideout, a sphere round an estimate (like a
--- signal's, SignalTracker): read from a pirate's home vector (analysing
--- it), a nav log from a pirate the player killed, a tip bought at a lawful
--- station. The stations inside are the suspects; analysing one (scan it)
--- tells.
---
--- Both are the current system's: a jump forgets them.
---@class (exact) PirateIntel
---@field crumbs IonCrumb[]
---@field dropTimer number
---@field noticedAt number sim time the last trail was announced
---@field leads table<string, HideoutLead> by the hideout's dock key
---@field hiddenHideout fun(game: Meridian): StationDock|nil
local PirateIntel = {
    crumbs = {},
    dropTimer = 0,
    noticedAt = -math.huge,
    leads = {},
}

---@class (exact) IonCrumb
---@field x number
---@field y number
---@field z number
---@field t number sim time it was left

---@class (exact) HideoutLead
---@field dockKey string
---@field sigma number how far off the estimate may be, game units
---@field dir NpcPoint the estimate's direction from the hideout (fixed)
---@field source string where it came from

---@param a NpcPoint|Position
---@param b NpcPoint|Position
---@return number
local function distance(a, b)
    local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

--- Forget the system's trails and leads.
function PirateIntel:reset()
    self.crumbs = {}
    self.dropTimer = 0
    self.noticedAt = -math.huge
    self.leads = {}
end

--- This system's hideout, while it is still hidden.
---@param game Meridian
---@return StationDock|nil
function PirateIntel.hiddenHideout(game)
    for _, dock in ipairs(game.npcs and game.npcs.places and game.npcs.places.docks or {}) do
        if dock.hideout and not dock.revealed and dock.entity:isValid() then return dock end
    end
    return nil
end

--- Each step: pirates heading home leave crumbs; old ones fade out.
---@param game Meridian
---@param dt number
function PirateIntel:update(game, dt)
    local tc = Config.game.sensors.trails
    local now = game.simTime or 0
    ---@type IonCrumb[]
    local keep = {}
    for _, c in ipairs(self.crumbs) do
        if now - c.t < tc.life then keep[#keep + 1] = c end
    end
    self.crumbs = keep

    self.dropTimer = self.dropTimer - dt
    if self.dropTimer <= 0 then
        self.dropTimer = tc.drop
        for _, record in ipairs(game.npcs and game.npcs.records or {}) do
            if not record.dead and record.body and Factions.isPirate(record.faction) and not record.pilot.docked then
                local activity = record.pilot:getActivity() or ""
                if activity == "Hauling plunder" or record.role == "pirateMerchant" then
                    local p = record.body:getPos()
                    self.crumbs[#self.crumbs + 1] = { x = p.x, y = p.y, z = p.z, t = now }
                end
            end
        end
    end

    -- Coming across one: said once in a while
    local here = game:shipPosition()
    if here and #self.crumbs > 0 and now - self.noticedAt >= tc.renotify and not game.docked then
        local nearest, age = math.huge, 0
        for _, c in ipairs(self.crumbs) do
            local d = distance(c, here)
            if d < nearest then nearest, age = d, now - c.t end
        end
        if nearest <= tc.noticeRange * game:fitStat("scanRange", 1) then
            self.noticedAt = now
            game:notify(string.format("Ion trail: pirate traffic passed here %d min ago. Pirates take their plunder home.",
                math.floor(age / 60)), { 1.0, 0.55, 0.35 })
        end
    end
end

--- The crumbs the ship's sensors pick up.
---@param game Meridian
---@param here Position
---@return IonCrumb[]
function PirateIntel:visibleCrumbs(game, here)
    local reach = Config.game.sensors.trails.detectRange * game:fitStat("scanRange", 1)
    ---@type IonCrumb[]
    local out = {}
    for _, c in ipairs(self.crumbs) do
        if distance(c, here) <= reach then out[#out + 1] = c end
    end
    return out
end

--- A lead on the hidden hideout: a sphere `sigma` across round an
--- estimate. A better lead narrows the one there is.
---@param game Meridian
---@param dock StationDock
---@param sigma number
---@param source string
function PirateIntel:addLead(game, dock, sigma, source)
    local lead = self.leads[dock.key]
    if lead and lead.sigma <= sigma then return end
    if not lead then
        local seed = 0
        for i = 1, #dock.key do seed = seed + dock.key:byte(i) * i end
        ---@param ch number
        ---@return number
        local function h(ch)
            local v = math.sin(seed * 12.9898 + ch * 37.719) * 43758.5453
            return (v - math.floor(v)) * 2 - 1
        end
        local x, y, z = h(1), h(2) * 0.3, h(3)
        local l = math.max(1e-6, math.sqrt(x * x + y * y + z * z))
        lead = { dockKey = dock.key, sigma = sigma, dir = { x = x / l, y = y / l, z = z / l }, source = source }
        self.leads[dock.key] = lead
    end
    lead.sigma = sigma
    lead.source = source
    game:notify(string.format("Lead from %s: a pirate hideout is within %s of the marked place. Scan the stations there.",
        source, UniverseScaleConfig:formatDistance(sigma)), { 1.0, 0.55, 0.35 })
end

--- The hideout was found out: its lead is done with.
---@param dockKey string
function PirateIntel:clearLead(dockKey)
    self.leads[dockKey] = nil
end

--- A pirate analysed: its home vector, a lead on the hideout.
---@param game Meridian
---@param record NpcRecord
---@return string|nil line for the readout
function PirateIntel:homeVector(game, record)
    local dock = PirateIntel.hiddenHideout(game)
    if not dock then
        for _, d in ipairs(game.npcs and game.npcs.places and game.npcs.places.docks or {}) do
            if d.hideout then return "home: " .. (d.label or "the hideout") end
        end
        return "home: not in this system"
    end
    local d = distance(record.body:getPos(), dock.position)
    self:addLead(game, dock, math.max(500, d * Config.game.hideouts.vectorShare), "a pirate's home vector")
    return "home vector: logged, hideout marked"
end

--- A pirate the player killed may leave its nav log.
---@param game Meridian
---@param record NpcRecord
---@param rng RNG|nil RNG
function PirateIntel:onPirateKilled(game, record, rng)
    if not Factions.isPirate(record.faction) or not record.body then return end
    local dock = PirateIntel.hiddenHideout(game)
    if not dock then return end
    local roll = rng and rng:getUniform() or math.random()
    if roll >= Config.game.hideouts.navLogChance then return end
    local d = distance(record.body:getPos(), dock.position)
    self:addLead(game, dock, math.max(500, d * Config.game.hideouts.navLogShare), "a pirate's nav log")
end

--- A tip bought at a lawful station's bounty board.
---@param game Meridian
---@param from StationDock|nil the station selling it
---@return boolean bought, string message
function PirateIntel:buyTip(game, from)
    local cfg = Config.game.hideouts
    local _, hostility = game:currentHostility()
    if (hostility or 0) < cfg.minHostility then
        return false, "No pirates keep a base in space this safe."
    end
    if from and from.hideout then return false, "Nobody here will sell you that." end
    if not PlayerWallet:has(cfg.tipPrice) then return false, "Not enough credits." end
    local dock = PirateIntel.hiddenHideout(game)
    PlayerWallet:remove(cfg.tipPrice, "hideout tip")
    if not dock then
        for _, d in ipairs(game.npcs and game.npcs.places and game.npcs.places.docks or {}) do
            if d.hideout then return true, "Word is the hideout here is " .. (d.label or "known") .. "." end
        end
        return true, "Word is there is no hideout in this system."
    end
    local origin = from and from.position or game:shipPosition() or dock.position
    self:addLead(game, dock, math.max(500, distance(origin, dock.position) * cfg.tipShare), "a bought tip")
    return true, "Tip bought: the hideout's rough place is marked."
end

--- The leads, as contacts for the HUD's markers and the overview.
---@param game Meridian
---@return { entity: Entity, label: string, source: string, color: number[], offset: { x: number, y: number, z: number }, uncertainty: number, lead: boolean, hideoutLead: boolean, signature: boolean }[]
function PirateIntel:contacts(game)
    ---@type { entity: Entity, label: string, source: string, color: number[], offset: { x: number, y: number, z: number }, uncertainty: number, lead: boolean, hideoutLead: boolean, signature: boolean }[]
    local out = {}
    for _, dock in ipairs(game.npcs and game.npcs.places and game.npcs.places.docks or {}) do
        local lead = self.leads[dock.key]
        if lead and dock.hideout and not dock.revealed and dock.entity:isValid() then
            local s = lead.sigma * 0.6
            out[#out + 1] = {
                entity = dock.entity,
                label = "Hideout lead",
                source = lead.source,
                color = { 1.0, 0.45, 0.3 },
                offset = { x = lead.dir.x * s, y = lead.dir.y * s, z = lead.dir.z * s },
                uncertainty = lead.sigma,
                lead = true,
                hideoutLead = true,
                signature = true,
            }
        end
    end
    return out
end

return PirateIntel
