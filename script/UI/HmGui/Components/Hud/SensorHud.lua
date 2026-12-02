-- Sensor HUD: what a ship's sensor shows, with words only where nothing else
-- can say it (a target's name, its distance, what a full scan reads).
--
-- Colours: a contact is yellow while it's only heard (T1: unknown, possibly a
-- threat), and from T2 on, when it's classed, its standing: green owned, cyan
-- friendly, grey neutral (and wrecks), red hostile. White is yours: your scan
-- and pulse, the ring on your target, the arrow toward it. The HUD itself is
-- blue. Contacts show as the game map icons (fighter, corvette, capital
-- ship, station, asteroid, planet, star; res/tex2d/map-icon).
--
-- The radar, at the bottom centre: a small disc tilted well away from the
-- viewer with the ship in the middle, nose up, distance on a log scale (50 m
-- at the centre, 100 km at the rim), a faint wedge for what's in view. A
-- contact's foot sits on the disc at its bearing, on a stick up to it above
-- the ship's plane or a dashed one down below it; it shows as a dot (a ship's
-- as big as its class; a station a ring with a dot, a planet a ring), a
-- yellow blob at T1. Dashed rings show where the target would turn T2, T3 and
-- T4 in open space; a ring round the disc bulges where signals come from. How
-- far the ship is heard is a dashed ring (a white one further out while it
-- scans or pulses); its heat an arc round it; ripples over a contact mean it
-- heard the last pulse. What the sensor knew of a contact stays: while it
-- senses less, the dot fades and an arc round it closes as the knowledge
-- ages; lost, a dashed ring stays where it was last seen.
--
-- Focused (`hud:setFocused`, `hud:toggleFocus`), the radar grows and tilts
-- toward top-down, and its contacts show as their map icons; given a
-- `focusKey`, a small button beside the rim shows that key, lit while it's
-- focused. It moves between the two over a fraction of a second.
--
-- In the view: each contact's icon where it is on the screen, the target in
-- brackets with its distance (and its name once it's identified). Off screen:
-- the screen's edge glows toward unknown and hostile contacts, a chevron with
-- its icon points to each classed contact, and a white arrow with its
-- distance to the target.
--
-- The target panel, at the bottom right: a hologram circle that fills in as
-- the sensor learns more, like the HUD vision's target panel. Static without a
-- contact, a yellow blob at T1, its icon at T2, its hologram (Render/Hologram)
-- with its shields (the ring's lit arc), power and activity at T3: a ship
-- side on, nose up, a station from the front right. Brighter at T4 with what
-- the full scan read beside it, a ship turned to show how it lies relative to
-- you. Anything without a hologram (not a ship or a station, or no mesh yet)
-- shows a wireframe of its kind. A scan's progress runs round the rim; the
-- echo fills a meter under it with a notch for T3 and one for T4; chevrons ask
-- to get closer when it's too weak to read more; ripples show the target hears
-- the scan.
--
--   local hud = UIComponent.SensorHud { visible = function() return shown end }
--   -- every frame, before rendering:
--   hud:update(HudFeeds.sensor, dt)
--   -- on the focus key:
--   hud:toggleFocus()
--
-- Places and sizes are pixels on a 1920 x 1080 screen and scale with the
-- window height. The radar keeps its place relative to the bottom centre of
-- the screen, the target panel relative to the bottom right corner.
--
-- The parts live in `Hud/Sensor/`: the radar (SensorRadar), the target panel
-- (SensorTargetPanel, with its TargetHologram), the markers in the view
-- (SensorViewMarkers), the colours and icons they share (SensorHudStyle) and
-- the drawing they share (HudPainter).

local Style = require("UI.HmGui.Components.Hud.Sensor.SensorHudStyle")
local HudPainter = require("UI.HmGui.Components.Hud.Sensor.HudPainter")
local SensorRadar = require("UI.HmGui.Components.Hud.Sensor.SensorRadar")
local SensorTargetPanel = require("UI.HmGui.Components.Hud.Sensor.SensorTargetPanel")
local SensorViewMarkers = require("UI.HmGui.Components.Hud.Sensor.SensorViewMarkers")

---@class UIComponentSensorHud: UIComponent
---@field state UIComponentState
---@field update fun(self: UIComponentSensorHud, picture: SensorPictureData|nil, dt: number|nil) takes this frame's picture; nil hides the HUD
---@field render fun(self: UIComponentSensorHud) renders the markers, the radar and the target panel
---@field setFocused fun(self: UIComponentSensorHud, focused: boolean) the radar focused (big, near top-down, icons) or compact
---@field toggleFocus fun(self: UIComponentSensorHud) focuses the radar, or puts it back
---@field isFocused fun(self: UIComponentSensorHud): boolean whether the radar is focused (or on its way)

---@class UIComponentSensorHudConstructor
---@field visible boolean|(fun(): boolean)|nil
---@field scale number|(fun(): number)|nil sizes relative to 1080p; default window height / 1080
---@field focusKey string|nil the focus key's name, shown on the button beside the radar; nil: no button

local clamp = Style.clamp

---@param _ table
---@param args UIComponentSensorHudConstructor
---@return UIComponentSensorHud|nil
local function new(_, args)
    if not args then return end

    local hud = {}
    hud.state = UICore.ComponentState {
        visible = args.visible,
        scale = args.scale or function() return Window:height() / 1080 end,
    }


    local painter = HudPainter.new()

    ---@type SensorPictureData|nil
    local picture
    local clock = 0
    -- the radar's focus: `at` runs from 0 (compact) to 1 (focused) toward `on`
    local focus = { on = false, at = 0, key = args.focusKey }

    function hud:update(newPicture, dt)
        picture = newPicture
        clock = clock + (dt or 0)
        focus.at = clamp(focus.at + (focus.on and 1 or -1) * (dt or 0) / SensorRadar.FOCUS_TIME, 0, 1)
    end

    function hud:setFocused(on) focus.on = on == true end

    function hud:toggleFocus() focus.on = not focus.on end

    function hud:isFocused() return focus.on end

    -- This frame's picture, painter, sizes, clock and focus, as each part reads them.
    local ctx = { hud = hud, painter = painter, focus = focus }

    function hud:render()
        if not picture or not self.state.visible() then return end

        local s = self.state.scale()
        painter.begin(s)
        ctx.style, ctx.s, ctx.W, ctx.H = UIComponent.SensorHud.style, s, Window:width(), Window:height()
        ctx.picture, ctx.clock = picture, clock
        -- The radar's focus, eased (fe: 0 compact, 1 focused); marks round
        -- its contacts grow with it, your ship and heat shrink in radii.
        ctx.fe, ctx.grow, ctx.shrink = SensorRadar.focus(focus.at)
        ctx.target = picture.target
        ctx.targetObject = ctx.target and ctx.target.contact.object

        -- A full-window layer; everything in it is placed in window pixels.
        Gui:beginStackContainer()
        Gui:setClipping(false)
        SensorViewMarkers.render(ctx)
        SensorRadar.render(ctx)
        SensorTargetPanel.render(ctx)
        Gui:endContainer()
        Gui:setPosition(0, 0)
        Gui:setPercentSize(100, 100)
    end

    return hud
end

UIComponent.SensorHud = setmetatable({ style = Style.STYLE }, { __call = new })

return UIComponent.SensorHud
