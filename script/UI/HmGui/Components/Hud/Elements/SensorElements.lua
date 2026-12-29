-- HUD elements for the sensor picture (the `sensor` feed) and the known places
-- (the `places` feed): the radar, the target panel, the places in your view, and
-- what marks contacts there: their icons, the target's
-- brackets, the screen's edge glowing toward unknown and hostile ones, and
-- chevrons toward the classed ones off screen (see HudElement for what an
-- element is; Hud/Sensor/ has what each draws).

local HudElement = require("UI.HmGui.Components.Hud.HudElement")
local HudPainter = require("UI.HmGui.Components.Hud.Sensor.HudPainter")
local SensorHudStyle = require("UI.HmGui.Components.Hud.Sensor.SensorHudStyle")
local SensorRadar = require("UI.HmGui.Components.Hud.Sensor.SensorRadar")
local SensorTargetPanel = require("UI.HmGui.Components.Hud.Sensor.SensorTargetPanel")
local SensorViewMarkers = require("UI.HmGui.Components.Hud.Sensor.SensorViewMarkers")
local PlacesInView = require("UI.HmGui.Components.Hud.Sensor.PlacesInView")

local NONE = {}

--- Defines a sensor element. `def` is its declaration with `draw(ctx, element)`,
--- and optionally `setup(element, options)`, `tick(element, dt)` and
--- `exists(picture)`, whether the picture has what it shows (default: it
--- does), `feed`, the feed it draws (default `sensor`), and for one with a place
--- `middle`, the 1080p point it draws round, which goes to its place.
---
--- Every element has a painter of its own and a clock, and draws the
--- picture its feed held at its last update, in a full-window layer:
--- its parts place themselves in window pixels.
local function defineSensorElement(def)
    local draw, setup, tick, exists, feed = def.draw, def.setup, def.tick, def.exists, def.feed or "sensor"
    local middle, inWorld = def.middle, def.anchor == "world"
    def.reads = { feed, "view", "aim" }
    def.draw, def.setup, def.tick, def.exists, def.feed, def.middle = nil, nil, nil, nil, nil, nil
    def.new = function(options)
        local element = { clock = 0 }
        local painter = HudPainter.new()
        local picture, isHidden
        -- this frame's picture, painter, sizes and clock, as the part reads them
        local ctx = { hud = element, painter = painter, ax = 0, ay = 0 }
        element.ctx = ctx

        function element:update(feeds, dt)
            picture = feeds[feed]
            -- What stands on places in the system goes while a wormhole's tunnel fills the view.
            isHidden = inWorld and feeds.view and feeds.view.inWormhole
            ctx.names = not feeds.view or feeds.view.names
            ctx.pointed = feeds.view and feeds.view.pointed or NONE
            ctx.free = feeds.aim and feeds.aim.free
            -- The reticle has the words and the arrow of the target it frames, while the mode shows it.
            local target = feeds.aim and feeds.aim.target
            local HudProfile = require("UI.HmGui.Components.Hud.HudProfile") -- it needs these elements itself
            ctx.framed = target and HudProfile.showing("aim-reticle") ~= "hidden" and target.id or nil
            self.clock = self.clock + (dt or 0)
            if tick then tick(self, dt or 0, picture) end
        end

        function element:draw(view)
            if not picture or isHidden or (exists and not exists(picture)) then return end
            local s = view.s * view.size
            painter.beginFrame(s, view.alpha)
            ctx.style, ctx.s, ctx.W, ctx.H, ctx.alpha = SensorHudStyle.STYLE, s, view.W, view.H, view.alpha
            ctx.picture, ctx.clock = picture, self.clock
            ctx.target = picture.target
            ctx.targetObject = ctx.target and ctx.target.contact.object
            if view.x then -- 1080p 0, 0 such that its middle lands on its place
                ctx.ax, ctx.ay = view.x - middle[1] * s, view.y - middle[2] * s
            end
            Gui:beginStackContainer()
            Gui:setClipping(false)
            draw(ctx, self)
            Gui:endContainer()
            Gui:setPosition(0, 0)
            Gui:setPercentSize(100, 100)
        end

        if setup then setup(element, options) end
        return element
    end
    HudElement.define(def)
end

defineSensorElement {
    id = "radar", name = "Tilted radar", kind = "radar",
    about = "What your sensor hears around you, on a tilted disc, bottom centre.",
    anchor = "bc", home = { 960, 978 }, middle = SensorRadar.MIDDLE,
    box = { -117, -48, 132, 72 },
    text = true,
    -- and while it's focused, as you asked for it, or your cloak runs: it shows how close others find you
    news = { "contact", "tier", "scan", "pulse" },
    -- its option (`HudElement.create`'s `options`): `focusKey`, the focus key's name, shown on a
    -- button beside the rim; none: no button
    setup = function(element, options)
        -- the focus: `at` runs from 0 (compact) to 1 (focused) toward `on`
        local focus = { on = false, at = 0, key = options.focusKey }
        element.focus = focus
        --- The radar focused (big, near top-down, icons) or compact.
        function element:setFocused(on) focus.on = on == true end
        --- Focuses the radar, or puts it back.
        function element:toggleFocus() focus.on = not focus.on end
        --- Whether the radar is focused (or on its way).
        function element:isFocused() return focus.on end
        --- The focus key's name, for the button beside the rim; nil: no button.
        function element:setFocusKey(key) focus.key = key end
        --- A focused radar has news, and one that shows a running cloak: as a popup it shows meanwhile.
        function element:hasNews() return focus.on or element.cloaked == true end
    end,
    tick = function(element, dt, picture)
        element.cloaked = picture ~= nil and picture.foundWithin ~= nil
        local focus = element.focus
        focus.at = SensorHudStyle.clamp(focus.at + (focus.on and 1 or -1) * dt / SensorRadar.FOCUS_TIME, 0, 1)
    end,
    draw = function(ctx, element)
        -- The radar's focus, eased (fe: 0 compact, 1 focused); marks round
        -- its contacts grow with it, your ship and heat shrink in radii.
        ctx.focus = element.focus
        ctx.fe, ctx.grow, ctx.shrink = SensorRadar.focus(element.focus.at)
        SensorRadar.render(ctx)
    end,
}

defineSensorElement {
    id = "target-panel", name = "Target panel", kind = "target",
    about = "What your sensor knows of your target, bottom right.",
    anchor = "br", home = { 1720, 858 }, middle = SensorTargetPanel.MIDDLE,
    box = { -140, -212, 140, 187 }, -- from its name over the panel to the shield and hull numbers under it
    text = true,
    news = { "target", "tier", "scan" },
    exists = function(picture) return picture.targeted end, -- nothing to show without a target
    draw = function(ctx) SensorTargetPanel.render(ctx) end,
}

defineSensorElement {
    id = "places-in-view", name = "Places in view", kind = "places", feed = "places",
    about = "The stars, planets, moons, stations and gates you know, where they are in your view, however far.",
    anchor = "world",
    text = true,
    news = { "zone", "drive" },
    marks = true,
    draw = function(ctx)
        local HudProfile = require("UI.HmGui.Components.Hud.HudProfile") -- it needs these elements itself
        ctx.shown = { contacts = HudProfile.showing("contacts-in-view", ctx.free) == "always",
            target = HudProfile.showing("target-brackets", ctx.free) == "always" }
        PlacesInView.render(ctx)
    end,
}

--- A layer of the markers in your view: they follow what they mark.
local function defineViewLayer(id, name, kind, about, layer, text, news)
    local layers = { [layer] = true }
    defineSensorElement {
        id = id, name = name, kind = kind, about = about,
        anchor = "world",
        text = text,
        news = news,
        marks = layer == "markers" or layer == "brackets",
        draw = function(ctx)
            ctx.layers = layers
            SensorViewMarkers.render(ctx)
        end,
    }
end

defineViewLayer("edge-glow", "Edge glow", "cues",
    "The screen's edge glowing toward unknown and hostile contacts off screen.",
    "glow", false, { "contact" })
defineViewLayer("contacts-in-view", "Contacts in view", "markers",
    "Each contact's icon where it is in your view, and what the nearest ones are.",
    "markers", true, { "contact", "tier", "scan" })
defineViewLayer("target-brackets", "Target brackets", "brackets",
    "Brackets round your target with its distance, or an arrow toward it off screen.",
    "brackets", true, { "target", "tier" })
defineViewLayer("edge-markers", "Edge markers", "edges",
    "Chevrons toward classed contacts off screen.",
    "edges", true, { "contact", "tier" })
