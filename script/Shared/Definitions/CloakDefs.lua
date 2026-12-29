---What a running cloak comes to besides its design's own figures (`ModuleDesignDefs`): the parts of the spectrum
---there are to hide, by where they begin on the axis, and how AI ships find a cloaked ship. Every figure here is a
---starting value, to tune.
---Design: doc/script/fitting.md

---@class CloakPartDefinition
---@field id string
---@field name string What a design whose stretch has its middle here hides, on its card
---@field from number Where the part begins, a power of ten on the frequency axis

---@class CloakDefinition
---@field parts CloakPartDefinition[] From the top of the axis down
---@field findShare number AI ships find a cloaked ship within this share of how far off it is still heard
---@field leastM number And always this close to it, however little it gives off, metres
---@field pauseS number Seconds a ship can't cloak again after its cloaks stopped, whatever stopped them
---@field holdS number Seconds an AI ship holds on to one that it can't find any more
---@field lookS number Seconds between two looks at what a cloaked ship still gives off

---@type CloakDefinition
return {
    -- Light begins where sight does, the hulls' glow lies below that, and all else is what machinery gives off.
    parts = {
        { id = "light", name = "Reflected light", from = 14 },
        { id = "heat", name = "Hull glow", from = 12 },
        { id = "hum", name = "Power hum", from = 0 },
    },

    findShare = 0.2,
    leastM = 500,
    -- Far longer than a capacitor takes to fill up again: that alone would leave a ship in sight for a moment only.
    pauseS = 12,
    holdS = 4,
    lookS = 0.5,
}
