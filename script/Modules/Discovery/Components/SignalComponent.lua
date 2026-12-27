local Component = require("Core.ECS.Component")

---A signal (doc/script/discovery.md): a place worth finding in the live system. Lasting ones come from
---the history (ruins, wreckage, battlefields, caches, a faction's cradle, what a war left: an old capital,
---a lost fleet); transient ones from the live
---game (a distress call, a fresh wreck, an ion storm) end at `endsAt`. It is not a body: its place is
---its own, and what it holds is plain data an examination gives (credits, items, a log, a place it
---points at). `SignalSystem` places and ends signals; the discovery system finds them.
---@class SignalComponent: Component
---@field kind string "ruins", "wreckage", "battlefield", "cache", "beacon", "cradle", "capital", "fleet",
---"distress", "wreck" or "storm"
---@field x number Its place in the system
---@field y number
---@field z number
---@field radius number How far round its place it spreads (game units)
---@field strength number 0..1: how far it can be heard (a strong one from farther)
---@field endsAt number|nil Simulated seconds it ends at; nil for a lasting one
---@field year number|nil The history's year it dates from
---@field faction string|nil The history faction it belonged to
---@field holds { credits: number, items: table, log: string, pointsAt: integer, laser: LaserDesign } What an
--- examination gives, each optional: items by id, the signal it points at by entity id
---@field examined boolean Whether the player examined it (what it holds was given)
---@field sourceId integer|nil What it came from in the live game (a wreck, a zone)
---@field legend integer|nil The history's legend it is the place of (`CivLegend.id`)
---@field key string|nil A lasting one's name in its system, the same on every visit: its key in the atlas
---@field place integer|nil A lasting one's placement index in its system
---@field lure boolean Whether it is a marauders' false call (`LureSystem`)
---@overload fun(self: SignalComponent, spec: table): SignalComponent subclass internal
---@overload fun(spec: table): SignalComponent subclass external
local SignalComponent = Subclass("SignalComponent", Component, function(self, spec)
    self:setComponentName("Signal")
    self.kind = spec.kind
    self.x, self.y, self.z = spec.x or 0, spec.y or 0, spec.z or 0
    self.radius = spec.radius or 0
    self.strength = spec.strength or 0.5
    self.endsAt = spec.endsAt
    self.year = spec.year
    self.faction = spec.faction
    self.holds = spec.holds or {}
    self.examined = spec.examined or false
    self.sourceId = spec.sourceId
    self.key = spec.key
    self.place = spec.place
    self.lure = spec.lure or false
    self.legend = spec.legend
    -- What is physically there (`SiteSystem`): its age, how much was lost and who lost it (`SiteSpec`'s
    -- `age`, `amount`, `sides`); nil for one whose kind says enough.
    self.site = spec.site
end)

---Where it is.
---@return Position
function SignalComponent:position()
    return Position(self.x, self.y, self.z)
end

---Whether it has ended by `now` (a transient signal past its end).
---@param now number
---@return boolean
function SignalComponent:ended(now)
    return self.endsAt ~= nil and now >= self.endsAt
end

return SignalComponent
