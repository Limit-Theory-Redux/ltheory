local Registry             = require("Core.ECS.Registry")
local Physics              = require("Modules.Physics.Components")
local Celestial            = require("Modules.CelestialObjects.Components")
local Constructs           = require("Modules.Constructs.Components")
local CoreComponents       = require("Modules.Core.Components")
local SpatialComponents    = require("Modules.Spatial.Components")
local SpatialEntities      = require("Modules.Spatial.Entities")
local NavigationComponents = require("Modules.Navigation.Components")
local ZoneSphere           = require("Shared.Helpers.ZoneSphere")
local StarHeat             = require("Modules.CelestialObjects.StarHeat")

---A star's heat on the ships near it (`Config.game.starHeat`, `StarHeat`): past the damage threshold
---the flux drains a ship's shield, then its hull, and holds the shield's recharge while it does. The
---ships are checked `checksPerSecond` times a second, each check dealing the damage of the time
---since the last; a ship without a body (a virtual ship) takes none.
---
---The player's ship is checked every step for the HUD: `HudFeeds.heat` holds its heat while the flux
---is at the warning's threshold or more (nil otherwise), and the HUD feeds' `heat` event happens at
---each step it does, so the warning is up before the damage starts.
---
---Each star gets a cost zone of the warning's radius (a zone child with a path cost), so navigation
---plans round the heat.
---Design: doc/script/stars.md
---@class StarHeatSystem
---@overload fun(self: StarHeatSystem): StarHeatSystem class internal
---@overload fun(): StarHeatSystem class external
local StarHeatSystem = Class("StarHeatSystem", function(self)
    self.subscribed = false
    self.enabled = false
    self.sinceCheck = 0
    ---@type { entity: Entity, luminosity: number, warn: number, damage: number }[]
    self.stars = {}
    self.starCount = -1
end)

---@class StarHeatStatus
---@field flux number solar constants
---@field warnFlux number the warning's threshold for the star
---@field damageFlux number the damage's threshold for the star
---@field perSecond number the damage a second the flux deals now
---@field star Entity the star

---Start checking the ships of the scene.
function StarHeatSystem:enable()
    self.enabled = true
    self.starCount = -1
    if not self.subscribed then
        EventBus:subscribe(Event.PreSim, self, self.onPreSim)
        self.subscribed = true
    end
end

---Stop: no more heat, and no warning on the HUD.
function StarHeatSystem:disable()
    self.enabled = false
    self.stars = {}
    self.starCount = -1
    require("Modules.UI.HudFeeds").heat = nil
end

---A star's heat zone: its zone child with a path cost, made the first time.
---@param star Entity
---@param radius number
local function ensureZone(star, radius)
    for zone in Registry:view(NavigationComponents.PathCost) do
        if zone:get(SpatialComponents.Zone) and ZoneSphere.carrier(zone) == star then
            zone:get(SpatialComponents.Shape):setRadius(radius)
            return
        end
    end
    local zone = SpatialEntities.Zone()
    if not zone then return end
    local shape = zone:get(SpatialComponents.Shape)
    shape:setShape(Enums.ZoneShape.Sphere)
    shape:setRadius(radius)
    zone:add(NavigationComponents.PathCost(Config.game.starHeat.pathCost))
    Registry:attachEntity(star, zone)
end

---The stars of the scene with their thresholds' radii, found again when their number changes.
function StarHeatSystem:refreshStars()
    local count = 0
    for _ in Registry:view(Celestial.Star) do count = count + 1 end
    if count == self.starCount then return end
    self.starCount = count
    local cfg = Config.game.starHeat
    self.stars = {}
    for star in Registry:view(Celestial.Star) do
        local lumCmp = star:get(Celestial.Luminosity)
        if lumCmp and star:get(Physics.Transform) then
            local luminosity = lumCmp:getLuminosity()
            local entry = {
                entity = star,
                luminosity = luminosity,
                warn = StarHeat.radius(cfg.warn, luminosity),
                damage = StarHeat.radius(cfg.damage, luminosity),
            }
            self.stars[#self.stars + 1] = entry
            ensureZone(star, entry.warn)
        end
    end
end

---The heat at `pos` from the stars of the scene: the hottest star's, or nil where no star is past its
---warning's threshold.
---@param pos Position
---@return StarHeatStatus|nil
function StarHeatSystem:heatAt(pos)
    local cfg = Config.game.starHeat
    local hottest
    for _, s in ipairs(self.stars) do
        if Registry:hasEntity(s.entity) then
            local d = s.entity:get(Physics.Transform):getPos():distance(pos)
            if d <= s.warn then
                local flux = StarHeat.flux(s.luminosity, d)
                if not hottest or flux > hottest.flux then
                    hottest = {
                        flux = flux,
                        warnFlux = StarHeat.threshold(cfg.warn, s.luminosity),
                        damageFlux = StarHeat.threshold(cfg.damage, s.luminosity),
                        perSecond = StarHeat.damagePerSecond(cfg, s.luminosity, flux),
                        star = s.entity,
                    }
                end
            end
        end
    end
    return hottest
end

---The heat on `ship` now (nil without a body or away from every star's warning radius).
---@param ship Entity
---@return StarHeatStatus|nil
function StarHeatSystem:statusOf(ship)
    local rbCmp = ship:get(Physics.RigidBody)
    local rb = rbCmp and rbCmp:getRigidBody()
    if not rb then return nil end
    self:refreshStars()
    return self:heatAt(rb:getPos())
end

---Deals `damage` to `ship`: its shield first, its recharge held, then its hull.
---@param ship Entity
---@param damage number
function StarHeatSystem:burn(ship, damage)
    local defense = ship:get(Constructs.Defense)
    local absorbed = 0
    if defense then
        absorbed = math.min(defense:getCurrentShield(), damage)
        if absorbed > 0 then defense:setCurrentShield(defense:getCurrentShield() - absorbed) end
        -- Its shield doesn't recharge in the heat, even once it is down.
        require("Modules.Constructs.Systems.ShieldSystem"):absorbed(ship.id)
    end
    local rest = damage - absorbed
    local health = ship:get(CoreComponents.Health)
    if health and rest > 0 and not health:isDestroyed() then
        health:setCurrentHealth(health:getCurrentHealth() - rest)
        require("Shared.Helpers.DamageEvents"):report(health:getEntityId(), nil, rest)
    end
end

---@param data EventData
function StarHeatSystem:onPreSim(data)
    if not self.enabled then return end
    local dt = data:deltaTime()
    if dt <= 0 then return end
    self:refreshStars()
    if #self.stars == 0 then return end

    -- The player's ship, for the HUD.
    local HudFeeds = require("Modules.UI.HudFeeds")
    local player = require("Modules.Player.Managers.PlayerManager"):getShip()
    local status = player and self:statusOf(player)
    HudFeeds.heat = status
    if status then HudFeeds:note("heat") end

    self.sinceCheck = self.sinceCheck + dt
    local cfg = Config.game.starHeat
    if self.sinceCheck < 1 / cfg.checksPerSecond then return end
    local elapsed = self.sinceCheck
    self.sinceCheck = 0
    for ship in Registry:iterEntities(Constructs.Defense) do
        local rbCmp = ship:get(Physics.RigidBody)
        local rb = rbCmp and rbCmp:getRigidBody()
        if rb then
            local heat = self:heatAt(rb:getPos())
            if heat and heat.perSecond > 0 then self:burn(ship, heat.perSecond * elapsed) end
        end
    end
end

return StarHeatSystem()
