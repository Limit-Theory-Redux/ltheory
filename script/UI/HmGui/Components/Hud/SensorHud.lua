-- Sensor HUD: what a ship's sensor shows, with words only where nothing else
-- can say it (a target's name, its distance, what a full scan reads).
--
-- Colours: a contact is yellow while it's only heard (L1: unknown, possibly a
-- threat), and from L2 on, when it's classed, its standing: green owned, cyan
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
-- yellow blob at L1. Dashed rings show where the target would turn L2, L3 and
-- L4 in open space; a ring round the disc bulges where signals come from. How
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
-- contact, a yellow blob at L1, its icon at L2, its hologram (Render/Hologram)
-- with its shields (the ring's lit arc), power and activity at L3: a ship
-- side on, nose up, a station from the front right. Brighter at L4 with what
-- the full scan read beside it, a ship turned to show how it lies relative to
-- you. Anything without a hologram (not a ship or a station, or no mesh yet)
-- shows a wireframe of its kind. A scan's progress runs round the rim; the
-- echo fills a meter under it with a notch for L3 and one for L4; chevrons ask
-- to get closer when it's too weak to read more; ripples show the target hears
-- the scan.
--
--   local hud = UIComponent.SensorHud { visible = function() return shown end }
--   -- every frame, before rendering:
--   hud:update(HudFeeds.sensor, dt)
--   -- on the focus key:
--   hud:toggleFocus()
--
-- The sensor HUD is the sensor's HUD elements together (Hud/Elements/
-- SensorElements): the edge glow, the contacts in the view, the target's
-- brackets, the edge markers, the radar and the target panel, drawn in that
-- order. The HUD profile's mode sets when each shows (always, as a popup or
-- hidden), its place and its opacity (HudProfile.keep); a popup's news are
-- the HUD feeds' events (HudFeeds), and the radar has news while it's focused.
-- Places and sizes are pixels on a 1920 x 1080 screen and scale with the window
-- height: by default the radar keeps its place relative to the bottom centre of
-- the screen, the target panel relative to the bottom right corner. What each
-- part draws is in `Hud/Sensor/`.

local HudFeeds = require("Modules.UI.HudFeeds")
local HudElement = require("UI.HmGui.Components.Hud.HudElement")
local HudProfile = require("UI.HmGui.Components.Hud.HudProfile")
local SensorHudStyle = require("UI.HmGui.Components.Hud.Sensor.SensorHudStyle")
require("UI.HmGui.Components.Hud.Elements.SensorElements") -- defines the sensor elements

---@class UIComponentSensorHud: UIComponent
---@field state UIComponentState
---@field update fun(self: UIComponentSensorHud, picture: SensorPictureData|nil, dt: number|nil) a nil picture hides it
---@field render fun(self: UIComponentSensorHud) renders the markers, the radar and the target panel
---@field setFocused fun(self: UIComponentSensorHud, focused: boolean) radar focused (big, top-down, icons) or compact
---@field toggleFocus fun(self: UIComponentSensorHud) focuses the radar, or puts it back
---@field isFocused fun(self: UIComponentSensorHud): boolean whether the radar is focused (or on its way)
---@field setFocusKey fun(self: UIComponentSensorHud, key: string|nil) the focus key's name on its button; nil: none

---@class UIComponentSensorHudConstructor
---@field visible boolean|(fun(): boolean)|nil
---@field scale number|(fun(): number)|nil sizes relative to 1080p; default window height / 1080
---@field focusKey string|nil the focus key's name, shown on the button beside the radar; nil: no button

-- The sensor elements, in the order they draw
local ELEMENTS = { "edge-glow", "contacts-in-view", "target-brackets", "edge-markers", "radar", "target-panel" }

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

    local elements, radar = {}, nil
    local function scale() return hud.state.scale() end
    for i, id in ipairs(ELEMENTS) do
        elements[i] = HudElement.create(id, {
            scale = scale,
            options = id == "radar" and { focusKey = args.focusKey } or nil,
        })
        if id == "radar" then radar = elements[i] end
    end
    local feeds = {} -- the sensor, view and aim feeds as the elements read them
    local lastFeedTime -- popups follow the feeds' clock (`HudFeeds.time`), which their news is on

    function hud:update(newPicture, dt)
        feeds.sensor, feeds.view, feeds.aim = newPicture, HudFeeds.view, HudFeeds.aim
        local feedDt = lastFeedTime and math.max(0, math.min(0.1, HudFeeds.time - lastFeedTime)) or 0
        lastFeedTime = HudFeeds.time
        HudProfile.keep(elements)
        local free = feeds.aim and feeds.aim.free
        local popupTime = GameState.ui.hudPopupTime
        for i, element in ipairs(elements) do
            element:update(feeds, dt)
            HudElement.presence(element, HudProfile.showing(ELEMENTS[i], free), HudFeeds, popupTime, feedDt)
        end
    end

    function hud:setFocused(on) radar:setFocused(on) end

    function hud:toggleFocus() radar:toggleFocus() end

    function hud:isFocused() return radar:isFocused() end

    function hud:setFocusKey(key) radar:setFocusKey(key) end

    function hud:render()
        if not feeds.sensor or not self.state.visible() then return end
        for _, element in ipairs(elements) do
            if element.state.visible() then element:render() end
        end
    end

    return hud
end

UIComponent.SensorHud = setmetatable({ style = SensorHudStyle.STYLE }, { __call = new })

return UIComponent.SensorHud
