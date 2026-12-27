-- A map mode (doc/script/map.md): how the map colours what it shows. The map writes each galaxy
-- system's, link's and body's style from the mode's functions; the renderer never knows the mode.
-- Every function is optional, and gets a style table reset to the defaults below, to change in place:
--
--   system(data, id, out)    a galaxy system (`MapData`, its id): r, g, b, a (intensity), size, haze,
--                            rr, rg, rb, ra (a ring), marker (MapMode.Marker), pulse
--   link(data, index, out)   a galaxy link (index into `graph.links`): r, g, b, a, width (px), flow
--                            (px a second along it, negative backwards), dash (px), pulse, gradient
--                            (0..1, how much it takes the colours of its ends)
--   body(data, entry, out)   a body or ship of the player's system (`MapView` entry: kind, entity,
--                            faction colour and id, stance): r, g, b, a
--   territory(data, id, out) whether the system claims the space round it (claims) and in what colour
--                            (tr, tg, tb; black: no one's, which still keeps its space): the territory
--                            floor and volumes
--   legend(data)             what the colours mean: { { r, g, b, label, key = k, count = n }, ... };
--                            an entry with a key filters the map by it (`matches`)
--   matches(data, id, key)   whether a system belongs to a legend entry's key
--   bodyMatches(data, entry, key, view)  the same for a body or ship of the player's system
--   regions(data)            named areas drawn across their systems: { { key, label, ids }, ... }
--   keyInfo(data, key)       the panel for a filtered key: { title, note, lines, realm }, `realm` a living realm of
--                            the history the player can talk to
--   info(data, id)           lines for a selected system's panel: { { label, value }, ... }
--   exploration              (a flag) every known system's exploration ring at full strength; else
--                            only the visited and charted systems', faint
--
-- In the player's system (the map's `MapView`: its `entries`, the bodies and ships the player knows):
--   zones(view, add)         rings on the system's plane, once a body scan: add({ at = an entry or a
--                            Position, radius (game units; minPx: a radius never smaller on screen
--                            than that many pixels) or px (a radius in pixels), color =
--                            { r, g, b, a }, width (px), dash (px), flow (px a second round it),
--                            pulse, key })
--   lanes(view, add)         straight lines, once a body scan: add({ from = an entry or a Position, to = the
--                            same, color, width, dash, flow (px a second from `from` to `to`), pulse,
--                            key }); a mark with a key steps back while the filter holds another, and one with
--                            `farOnly` gives way to the close look's own (`MapClose`)
--                            and one with `roundGlyph` goes with its ship's glyph there, once the hull can be made out;
--                            one with `reach` shows there round the ships picked and the lead only
--   legs                     (a flag) its lanes show the ships' jobs in every look: the close one adds none
--   areas(view, add)         see-through zones that fill a volume, once a body scan: add({ field = a belt or
--                            ring (they go along with it), else at = a Position; reach (game units: how
--                            far it goes from there), strength (1: full), shape ("band" or "body"), zones =
--                            { { color, key, fill = { at its start, at its end } (0..1), edge (its
--                            outline's strength), soft (0: a hard outline .. 1: none), ends = { a line at its
--                            start, at its end }, round (0..1: its fill gathers towards the outline),
--                            and for a stretch of a band: from, to (radians round `at`),
--                            radius, halfWidth, halfHeight, tilt (radians about +x); for a body: x, y, z
--                            (from `at`), rx, ry, rz (half sizes) }, ... } }); a zone whose key isn't the
--                            filter's steps back. The same zones table while nothing changed: they are
--                            uploaded only when another one comes
--   systemLegend(view)       the legend while the view is in the system: entries as `legend`'s, whose
--                            keys `bodyMatches` (and marks' keys) answer
--   systemKeyInfo(view, key) `keyInfo` for a key of the system's legend; a line with a `go(view)` is
--                            clicked to run it
--   bodyInfo(view, entry)    more lines for a selected body's panel: { { label, value, color = c }, ... }

---@class MapModeDef
---@field name string
---@field hint string|nil A line on what the mode shows
---@field system fun(data: MapData, id: integer, out: table)|nil
---@field link fun(data: MapData, index: integer, out: table)|nil
---@field body fun(data: MapData, entry: table, out: table)|nil
---@field legend fun(data: MapData): table[]|nil
---@field info fun(data: MapData, id: integer): table[]|nil
---@field territory fun(data: MapData, id: integer, out: table)|nil
---@field matches fun(data: MapData, id: integer, key: any): boolean|nil
---@field bodyMatches fun(data: MapData, entry: table, key: any, view: MapView): boolean|nil
---@field regions fun(data: MapData): table[]|nil
---@field keyInfo fun(data: MapData, key: any): table|nil
---@field exploration boolean|nil Every known system's exploration ring at full strength (`MapBuffer`)
---@field zones fun(view: MapView, add: fun(mark: table))|nil
---@field lanes fun(view: MapView, add: fun(mark: table))|nil
---@field legs boolean|nil Its lanes show the ships' jobs in the close look too (`MapClose`)
---@field areas fun(view: MapView, add: fun(area: table))|nil
---@field systemKeyInfo fun(view: MapView, key: any): table|nil
---@field systemLegend fun(view: MapView): table[]|nil
---@field bodyInfo fun(view: MapView, entry: table): table[]|nil

---@class MapMode: MapModeDef
local MapMode = Class("MapMode", function(self, def)
    assert(def.name, "MapMode: a mode needs a name")
    for k, v in pairs(def) do self[k] = v end
end)

-- Markers a system's point can carry.
MapMode.Marker = { None = 0, Capital = 1, Binary = 2, Trinary = 3, Ruins = 4 }

---Linear blend of two colours.
function MapMode.mix(a, b, t)
    return a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, a[3] + (b[3] - a[3]) * t
end

---A colour from a ramp of stops ({ t, r, g, b }, t rising) at t.
function MapMode.ramp(stops, t)
    if t <= stops[1][1] then return stops[1][2], stops[1][3], stops[1][4] end
    for i = 2, #stops do
        local s = stops[i]
        if t <= s[1] then
            local p = stops[i - 1]
            local k = (t - p[1]) / (s[1] - p[1])
            return p[2] + (s[2] - p[2]) * k, p[3] + (s[3] - p[3]) * k, p[4] + (s[4] - p[4]) * k
        end
    end
    local s = stops[#stops]
    return s[2], s[3], s[4]
end

return MapMode
