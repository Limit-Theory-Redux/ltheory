--[[
HudPlacesTest: checks the places the HUD marks in the view (HudPlaces, PlacesInView): the stars, planets, moons,
stations and gates the player knows; and which natural bodies are on the radar. Bare entities, without a game.

- The feed: each place with its kind, name, distance and size, where its body is; one that is gone
  leaves it; what the sensor marks itself is `sensed`, a star or a planet it hears isn't.
- The marks: only what is in view and not sensed; of two on top of each other the star before its planet and the
  planet before its moon, of two stations the nearer; one that fills the view has none.
- The words: the place looked at, and the three nearest others whose name is known; none at one the free cursor
  names itself.
- The radar: a star and a planet that are heard, without a ghost once they aren't; a rock only as the target.

Logs "HudPlacesTest: N checks passed, M failed"; a failure ends with an error (exit code 1, `Core.Call`).
]]

local Application = require('States.Application')
local Registry = require('Core.ECS.Registry')
local Entity = require('Core.ECS.Entity')
local CelestialComponents = require('Modules.CelestialObjects.Components')
local ConstructComponents = require('Modules.Constructs.Components')
local NameComponent = require('Modules.Core.Components.NameComponent')
local Knowledge = require('Modules.Discovery.Managers.Knowledge')
local PhysicsComponents = require('Modules.Physics.Components')
local HudPlaces = require('Modules.UI.HudPlaces')
local PlacesInView = require('UI.HmGui.Components.Hud.Sensor.PlacesInView')
local SensorRadar = require('UI.HmGui.Components.Hud.Sensor.SensorRadar')

---@class HudPlacesTest: Application
local HudPlacesTest = Subclass("HudPlacesTest", Application)

function HudPlacesTest:check(ok, what)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        Log.Warn("HudPlacesTest: FAILED: %s", what)
    end
end

---An entity of a kind (its marker component) at a point, `scale` large.
local function thing(name, marker, x, y, z, scale)
    local entity = Entity.Create(name, NameComponent(name))
    entity:add(marker)
    local transform = PhysicsComponents.Transform()
    transform:setPos(Position(x, y, z))
    transform:setScale(scale)
    entity:add(transform)
    return entity
end

-- A camera at the origin that looks along +z, on a 1920 x 1080 screen.
local VIEW = {
    pos = Position(0, 0, 0), fwd = Vec3f(0, 0, 1), rgt = Vec3f(1, 0, 0), upv = Vec3f(0, 1, 0),
    tanHalf = 1, cx = 960, cy = 540, s = 1,
}

local function names(marks)
    local list = {}
    for i, m in ipairs(marks) do list[i] = m.place.name end
    table.sort(list)
    return table.concat(list, ", ")
end

function HudPlacesTest:feed()
    local Celestial, Constructs = CelestialComponents, ConstructComponents
    self.planet = thing("Brosi I", Celestial.Planet(), 0, 0, 1000, 5)
    self.moon = thing("Brosi I a", Celestial.Moon(), 10, 0, 1000, 1)
    self.far = thing("Brosi II", Celestial.Planet(), 6000, 0, 10000, 5)
    self.behind = thing("Brosi III", Celestial.Planet(), 0, 0, -1000, 5)
    self.station = thing("Refinery 1", Constructs.SpaceStation(), -500, 0, 1000, 1)
    self.star = thing("Brosi", Celestial.Star(), 0, 4000, 10000, 50)
    HudPlaces:clear()
    local places = HudPlaces:refresh(Position(0, 0, 0), nil, 0)
    self:check(#places == 6, "every known place is in the feed: " .. #places)
    local byName = {}
    for _, place in ipairs(places) do byName[place.name] = place end
    local planet = byName["Brosi I"]
    self:check(planet and planet.kind == "planet" and planet.named and math.abs(planet.distance - 1000) < 1e-3
        and planet.radius == 5, "a planet has its kind, name, distance and size")
    self:check(byName["Refinery 1"] and byName["Refinery 1"].kind == "station", "and a station")
    self:check(byName["Brosi"] and byName["Brosi"].kind == "star" and byName["Brosi"].named, "and a star")

    -- A station is where its body is, whatever its transform says
    local rb = RigidBody.CreateSphere()
    rb:setPos(Position(0, 0, 3000))
    local docks = thing("Docks", Constructs.SpaceStation(), 0, 0, 0, 1)
    docks:add(PhysicsComponents.RigidBody(rb))
    local at
    for _, place in ipairs(HudPlaces:refresh(Position(0, 0, 0), nil, HudPlaces.PERIOD)) do
        if place.name == "Docks" then at = place end
    end
    self:check(at and math.abs(at.distance - 3000) < 1e-3 and math.abs(at.position.z - 3000) < 1e-3,
        "a station is marked where its body is")
    Registry:destroyEntity(docks)
    for _, place in ipairs(HudPlaces:refresh(Position(0, 0, 0), nil, HudPlaces.PERIOD)) do
        byName[place.name] = place
    end
    planet = byName["Brosi I"]

    -- The sensor hears the station, a planet and the star
    local function contact(entity, kind)
        return { object = { entity = entity, kind = kind }, reading = { tier = 2 } }
    end
    local picture = { objects = { contact(self.station, "station"), contact(self.planet, "planet"),
        contact(self.star, "star") } }
    HudPlaces:refresh(Position(0, 0, 0), picture, 0)
    self:check(byName["Refinery 1"].sensed, "the sensor marks the station it hears")
    self:check(not planet.sensed and not byName["Brosi"].sensed, "but no planet and no star")
    picture.target = { contact = picture.objects[2] }
    HudPlaces:refresh(Position(0, 0, 0), picture, 0)
    self:check(planet.sensed, "unless it is the target")
    self:check(planet.targeted and not byName["Refinery 1"].targeted, "which it is marked as")

    -- What the sensor hears keeps its place's mark while the sensor's own marks don't show
    local function marked(contacts, target)
        local shown = { contacts = contacts, target = target }
        return names(PlacesInView.marksOf(VIEW, HudPlaces:refresh(Position(0, 0, 0), picture, 0), shown))
    end
    self:check(marked(true, true) == "Brosi, Brosi I a, Brosi II", "with the sensor's marks: only what they leave")
    self:check(marked(false, true) == "Brosi, Brosi I a, Brosi II, Refinery 1",
        "without its contacts' marks the station it hears too")
    self:check(marked(false, false) == "Brosi, Brosi I, Brosi II, Refinery 1",
        "without its target's mark the target too")
end

function HudPlacesTest:marks()
    local places = HudPlaces:refresh(Position(0, 0, 0), nil, 0)
    local marks = PlacesInView.marksOf(VIEW, places)
    self:check(names(marks) == "Brosi, Brosi I, Brosi II, Refinery 1",
        "in view: the star, the planets ahead and the station, no moon before its planet: " .. names(marks))
    self:check(marks[1].place.name == "Brosi", "the star comes first")
    self:check(marks[2].place.name == "Brosi I" and math.abs(marks[2].px - 960) < 1e-3, "a place ahead is mid-screen")
    local words = PlacesInView.wordsOf(marks)
    self:check(words[1].place.name == "Brosi I" and words[1].looked == 1, "the one looked at has the first words")
    self:check(#words == 4, "and the nearest others have words too: " .. #words)
    words = PlacesInView.wordsOf(marks, { [self.planet.id] = true })
    self:check(#words == 3 and words[1].place.name ~= "Brosi I", "the one the free cursor names has none")
    words = PlacesInView.wordsOf(marks, nil, self.planet.id)
    self:check(#words == 3 and words[1].place.name ~= "Brosi I", "nor has the one the reticle frames")

    self.moon:get(PhysicsComponents.Transform):setPos(Position(100, 0, 1000))
    marks = PlacesInView.marksOf(VIEW, HudPlaces:refresh(Position(0, 0, 0), nil, 0))
    self:check(names(marks):find("Brosi I a", 1, true), "a moon clear of its planet shows")

    local star = self.star:get(PhysicsComponents.Transform)
    local at = star:getPos()
    star:setPos(Position(0, 0, 10000))
    marks = PlacesInView.marksOf(VIEW, HudPlaces:refresh(Position(0, 0, 0), nil, 0))
    self:check(names(marks):find("Brosi,", 1, true) and not names(marks):find("Brosi I,", 1, true),
        "no planet before its star: " .. names(marks))
    star:setPos(at)

    -- Up close a planet needs no mark
    self.planet:get(PhysicsComponents.Transform):setPos(Position(0, 0, 8))
    marks = PlacesInView.marksOf(VIEW, HudPlaces:refresh(Position(0, 0, 0), nil, 0))
    self:check(not names(marks):find("Brosi I,", 1, true), "a planet that fills the view has no mark")

    -- Many stations: three faint names, the nearest of two in one place
    for i = 1, 6 do thing("Depot " .. i, ConstructComponents.SpaceStation(), -900, -900 + 200 * i, 1000 + i, 1) end
    thing("Hidden depot", ConstructComponents.SpaceStation(), -900 * 2, -700 * 2, 1001 * 2, 1)
    marks = PlacesInView.marksOf(VIEW, HudPlaces:refresh(Position(0, 0, 0), nil, HudPlaces.PERIOD))
    self:check(names(marks):find("Depot 6", 1, true), "new stations come into the feed: " .. names(marks))
    self:check(not names(marks):find("Hidden", 1, true), "of two in one place the nearer shows")
    local faint = 0
    for _, m in ipairs(PlacesInView.wordsOf(marks)) do if m.looked == 0 then faint = faint + 1 end end
    self:check(faint == 3, "three names away from the middle: " .. faint)
end

function HudPlacesTest:radar()
    local function shows(kind, tier, ghost, isTarget)
        return SensorRadar.shows({ object = { kind = kind }, reading = { tier = tier }, ghost = ghost }, isTarget)
    end
    self:check(shows("star", 1, false, false) and shows("planet", 2, false, false),
        "a star and a planet that are heard are on the radar")
    self:check(not shows("star", 0, true, false) and not shows("planet", 0, true, false), "they leave no ghost")
    self:check(shows("ship", 1, false, false) and shows("ship", 0, true, false), "a ship is, and leaves one")
    self:check(not shows("asteroid", 3, false, false) and not shows("asteroid", 0, true, false), "a rock isn't")
    self:check(shows("asteroid", 1, false, true) and shows("asteroid", 0, true, true), "unless it is the target")
    self:check(not shows("ship", 0, false, true), "a target never heard isn't")
end

function HudPlacesTest:gone()
    Registry:destroyEntity(self.station)
    for _, place in ipairs(HudPlaces:refresh(Position(0, 0, 0), nil, 0)) do
        self:check(place.entity ~= self.station, "a station that is gone leaves the feed")
    end
end

function HudPlacesTest:onInit()
    Application.onInit(self)
    self.passed, self.failed = 0, 0
    Registry:clear()
    Knowledge:begin("everything")
    self:feed()
    self:marks()
    self:radar()
    self:gone()
    HudPlaces:clear()
    Log.Info("HudPlacesTest: %d checks passed, %d failed", self.passed, self.failed)
    if self.failed > 0 then error("HudPlacesTest failed") end
    self:quit()
end

return HudPlacesTest
