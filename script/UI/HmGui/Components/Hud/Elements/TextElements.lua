-- HUD elements that are lines of text: the autopilot's line at the top centre,
-- the zone line at the top left, the camera label at the top, a star's heat
-- warning under the autopilot's line, the fleet's groups on the left, and the
-- radio's calls under the zone line (see
-- HudElement for what an element is).
--
-- Each is a screen-filling container (a UIComponent.Container fills its parent
-- by default) that places its text with alignment and padding. The padding puts
-- the text's top (the zone line's top left) at its home point, where its
-- default place falls on this window (`homeIn`), and the element is shifted
-- from there to its place, so the text keeps its place on any window size and
-- at any UI Scale and grows from its home. Each is
-- sized by its text size alone (`sizedBy` "text"). Every text is
-- outlined (a halo, plus a 1 px outline from 24 px), so it stays readable in
-- front of a sun or a bright nebula. A text's alpha fades its halo and outline
-- too, so an element fades by its colours' alpha (`view.alpha`).

local HudElement = require("UI.HmGui.Components.Hud.HudElement")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")
local HudFeeds = require("Modules.UI.HudFeeds")
local SensorHudStyle = require("UI.HmGui.Components.Hud.Sensor.SensorHudStyle")

--- The UI scale of HUD text on a screen of `s` window pixels per reference
--- pixel (the declarations' `drawScale`): its sizes are for a 1080p window and
--- grow and shrink with the window height, within 0.7 and 1.3, times the
--- player's UI Scale setting (Settings > Interface, 100 % by default).
---@param s number
---@return number
local function textScaleAt(s)
    local ui = GameState.ui.hudScale
    return math.max(0.7, math.min(1.3, s / ui)) * ui
end

--- `textScaleAt` on this window: each container's `scale`.
local function textScale()
    return textScaleAt(Window:height() / 1080 * GameState.ui.hudScale)
end

--- An element's home point in the units of a container drawn at `scale`: where
--- its default place resolves on this window (see `HudElement.view`).
---@param view HudView
---@param scale number the container's scale
---@return number x, number y
local function homeIn(view, scale)
    return (view.x - view.dx) / scale, (view.y - view.dy) / scale
end

--- `c` with its alpha times `alpha`.
local function faded(c, alpha) return (Color(c.r, c.g, c.b, c.a * alpha)) end

------------------------------------------------------------------------------
-- The autopilot's line, top centre, while it flies: its target, how far, the
-- time to go and the route's next corner. Its id is "travel-info": hud.toml
-- keeps an element's place by its id, so a new id would move players' layouts.

--- "PlanetEntity(41)" -> "Planet", "SpaceStationEntity(3)" -> "Space station".
local function targetName(name)
    if name == "Position" then return "Selected point" end
    local base = name:match("^(%a-)Entity")
    if not base then return name end
    local words = base:gsub("(%l)(%u)", "%1 %2")
    return (words:sub(1, 1) .. words:sub(2):lower())
end

-- The readouts change every frame, so they are taken a few times a second: digits that flicker can't
-- be read. Each readout has a column of its own with a fixed width (`AUTOPILOT_COLUMNS`), so a value
-- that changes its length moves nothing else.
local READOUT_PERIOD_S = 0.25

local NO_AUTOPILOT = { title = "", distance = "", eta = "", next = "", hint = "" }
local AUTOPILOT_COLOR = Color(0.51, 0.92, 1.00, 1.0)

-- The autopilot line: one column per readout, each as wide as its longest text (HUD pixels, at size 24).
local AUTOPILOT_COLUMNS = {
    { field = "title", width = 330 },
    { field = "distance", width = 150 },
    { field = "eta", width = 190 },
    { field = "next", width = 330 },
    { field = "hint", width = 130 },
}
local AUTOPILOT_LINE_HEIGHT = 34

HudElement.define {
    id = "travel-info", name = "Autopilot", kind = "autopilot",
    about = "The autopilot's target, distance and time to go, top centre while it flies.",
    reads = { "navigation" },
    anchor = "tc", home = { 960, 262 },
    box = { -565, 2, 565, 36 }, sizedBy = "text", drawScale = textScaleAt,
    text = true,
    news = { "drive" },
    new = function()
        local view
        local hud = { autopilot = NO_AUTOPILOT }
        local readoutLeft, readoutActive = 0, false

        ---@param nav HudNavigationFeed
        local function updateAutopilot(nav, dt)
            if not nav.autopilot then
                hud.autopilot, readoutActive = NO_AUTOPILOT, false
                return
            end
            readoutLeft = readoutLeft - dt
            if readoutActive and readoutLeft > 0 then return end
            readoutActive, readoutLeft = true, READOUT_PERIOD_S

            local reading = {
                title = "AUTOPILOT  ›  " .. targetName(nav.autopilotTarget),
                distance = "", eta = "", next = "", hint = "N to cancel",
            }
            if nav.autopilotPlanning then
                reading.eta = "planning…"
            elseif nav.autopilotEta > 0 then
                reading.eta = "·  ETA " .. UniverseScaleConfig:formatDuration(nav.autopilotEta)
            end
            -- To the target's centre (or the target point), not to the stop short of it.
            if nav.autopilotDistance then
                reading.distance = "·  " .. UniverseScaleConfig:formatDistance(nav.autopilotDistance)
            end
            -- The next waypoint, when the plan has corners left: how far it is and how many are to go.
            if nav.autopilotNext then
                reading.next = string.format("·  next %s  ·  %d to go",
                    UniverseScaleConfig:formatDistance(nav.autopilotNext), nav.autopilotToGo)
            end
            hud.autopilot = reading
        end

        local function scale() return textScale() * view.textSize end

        local autopilotColumns = {}
        for i, column in ipairs(AUTOPILOT_COLUMNS) do
            autopilotColumns[i] = UIComponent.Text {
                text = function() return hud.autopilot[column.field] end,
                font = "Unageo-Medium",
                size = 24,
                width = column.width,
                height = AUTOPILOT_LINE_HEIGHT,
                align = { AlignHorizontal.Left, AlignVertical.Default },
                color = function() return faded(AUTOPILOT_COLOR, view.alpha) end,
                outline = true,
            }
        end

        -- Centre, slightly above: one column per readout, so nothing moves while they change.
        local autopilotLine = UIComponent.Container {
            align = { AlignHorizontal.Stretch, AlignVertical.Stretch },
            layoutType = GuiLayoutType.Vertical,
            childrenAlign = { AlignHorizontal.Center, AlignVertical.Top },
            scale = scale,
            -- the autopilot line's top at the home point (padding is in the container's units)
            padding = function()
                local _, y = homeIn(view, scale())
                return { 0, y }
            end,
            contents = {
                UIComponent.Container {
                    width = "fit",
                    height = AUTOPILOT_LINE_HEIGHT,
                    layoutType = GuiLayoutType.Horizontal,
                    contents = autopilotColumns,
                },
            },
        }

        local element = {}
        function element:update(feeds, dt)
            if not feeds.navigation then return end
            updateAutopilot(feeds.navigation, dt)
        end
        local function drawn() autopilotLine:render() end
        function element:draw(v)
            view = v
            HudElement.shifted(v.dx, v.dy, drawn)
        end
        return element
    end,
}

------------------------------------------------------------------------------
-- Zone and travel-drive cap, top left (below where System / Location will go
-- once systems and bodies have names).

local ZONE_COLOR = Color(0.35, 0.70, 1.00, 1.0)

--- 2005 -> "2,005"
local function thousands(n)
    local s = tostring(math.floor(n + 0.5))
    local grouped = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
    return (grouped:gsub("^,", ""))
end

HudElement.define {
    id = "zone-line", name = "Zone", kind = "location",
    about = "The gravity zone you're in and the travel drive's cap there, top left.",
    reads = { "navigation", "view" },
    anchor = "tl", home = { 40, 30 },
    box = { -6, -2, 282, 24 }, sizedBy = "text", drawScale = textScaleAt,
    text = true,
    news = { "zone" },
    new = function()
        local view
        local zoneText, zoneShown, capShown = "", nil, nil -- the line, and the zone and the cap it tells
        local zoneLine = UIComponent.Container {
            align = { AlignHorizontal.Stretch, AlignVertical.Stretch },
            layoutType = GuiLayoutType.Vertical,
            childrenAlign = { AlignHorizontal.Left, AlignVertical.Top },
            scale = function() return textScale() * view.textSize end,
            padding = function()
                local x, y = homeIn(view, textScale() * view.textSize)
                return { x, y }
            end,
            contents = {
                UIComponent.Text {
                    text = function() return zoneText end,
                    font = "UbuntuBold",
                    size = 18,
                    color = function() return faded(ZONE_COLOR, view.alpha) end,
                    outline = true,
                },
            },
        }

        local element = {}
        function element:update(feeds)
            local nav = feeds.navigation
            if not nav then return end
            if feeds.view and feeds.view.inWormhole then
                zoneText = ""
                return
            end
            local cap = math.floor(nav.travelCap + 0.5)
            if zoneText ~= "" and nav.zoneType == zoneShown and cap == capShown then return end
            zoneShown, capShown = nav.zoneType, cap
            zoneText = string.format("Zone: %s  ·  Travel cap ×%s",
                Enums.GravityWellZoneNames[nav.zoneType], thousands(cap))
        end
        local function drawn() zoneLine:render() end
        function element:draw(v)
            view = v
            HudElement.shifted(v.dx, v.dy, drawn)
        end
        return element
    end,
}

------------------------------------------------------------------------------
-- Camera mode: a label in the cameras that don't fly the ship (orbit, free),
-- and a short message on every camera switch.

local CAMERA_NAMES = { FirstPerson = "First person", Chase = "Chase", Orbit = "Orbit", Free = "Free", RTS = "RTS" }
local SWITCH_MESSAGE_TIME, SWITCH_FADE_TIME = 2.0, 0.5 -- seconds

HudElement.define {
    id = "camera-label", name = "Camera", kind = "camera",
    about = "The camera's name after a switch, and in a camera that doesn't fly the ship.",
    reads = { "view" },
    anchor = "tc", home = { 960, 30 },
    box = { -242, -2, 242, 28 }, sizedBy = "text", drawScale = textScaleAt,
    text = true,
    news = { "camera" },
    new = function()
        local view
        local cameraText, cameraAlpha = "", 0
        local lastCameraMode, switchMessageLeft = nil, 0

        local cameraLabel = UIComponent.Container {
            visible = function() return cameraText ~= "" end,
            align = { AlignHorizontal.Stretch, AlignVertical.Stretch },
            childrenAlign = { AlignHorizontal.Center, AlignVertical.Top },
            scale = function() return textScale() * view.textSize end,
            padding = function()
                local _, y = homeIn(view, textScale() * view.textSize)
                return { 0, y }
            end,
            contents = {
                UIComponent.Text {
                    text = function() return cameraText end,
                    font = "Unageo-Medium",
                    size = 20,
                    color = function() return (Color(0.80, 0.88, 0.97, cameraAlpha * view.alpha)) end,
                    outline = true,
                },
            },
        }

        local element = {}
        --- Forgets the camera it saw: no "camera switched" message for a new game.
        function element:reset()
            lastCameraMode, switchMessageLeft = nil, 0
        end
        function element:update(feeds, dt)
            local cam = feeds.view
            if not cam then return end
            local mode = cam.cameraMode
            if lastCameraMode ~= nil and mode ~= lastCameraMode then
                switchMessageLeft = SWITCH_MESSAGE_TIME
            end
            lastCameraMode = mode

            local name = CAMERA_NAMES[cam.cameraName] or cam.cameraName
            if not cam.piloting then
                cameraText = string.format("%s CAMERA  ·  ship not controlled  ·  C to switch", name:upper())
                cameraAlpha = 1
            elseif switchMessageLeft > 0 then
                switchMessageLeft = math.max(0, switchMessageLeft - dt)
                cameraText = name .. " camera"
                cameraAlpha = math.min(1, switchMessageLeft / SWITCH_FADE_TIME)
            else
                cameraText = ""
                cameraAlpha = 0
            end
        end
        local function drawn() cameraLabel:render() end
        function element:draw(v)
            view = v
            -- the view skips a component that isn't visible; this one draws only with a text
            if cameraLabel.state.visible() then
                HudElement.shifted(v.dx, v.dy, drawn)
            end
        end
        return element
    end,
}

------------------------------------------------------------------------------
-- Star heat: a warning under the autopilot's line while the ship is near
-- enough to a star for its heat to matter (the `heat` feed, StarHeatSystem):
-- amber with how near the heat is to the damage's threshold, then red and
-- blinking with what burns (the shield, then the hull).

local HEAT_WARN_COLOR = Color(1.00, 0.72, 0.25, 1.0)
local HEAT_BURN_COLOR = Color(1.00, 0.30, 0.18, 1.0)
local HEAT_BLINK_HZ = 2.5

HudElement.define {
    id = "heat-warning", name = "Star heat", kind = "warning",
    about = "A warning near a star: how close its heat is to burning your shield and hull, and what burns.",
    reads = { "heat", "ship" },
    anchor = "tc", home = { 960, 372 },
    box = { -300, -2, 300, 28 }, sizedBy = "text", drawScale = textScaleAt,
    text = true,
    news = { "heat" },
    new = function()
        local view
        local heatText, burning, blink = "", false, 0

        local heatLine = UIComponent.Container {
            visible = function() return heatText ~= "" end,
            align = { AlignHorizontal.Stretch, AlignVertical.Stretch },
            childrenAlign = { AlignHorizontal.Center, AlignVertical.Top },
            scale = function() return textScale() * view.textSize end,
            padding = function()
                local _, y = homeIn(view, textScale() * view.textSize)
                return { 0, y }
            end,
            contents = {
                UIComponent.Text {
                    text = function() return heatText end,
                    font = "UbuntuBold",
                    size = 20,
                    color = function()
                        if not burning then return faded(HEAT_WARN_COLOR, view.alpha) end
                        return faded(HEAT_BURN_COLOR, view.alpha * (0.55 + 0.45 * math.cos(blink * 2 * math.pi)))
                    end,
                    outline = true,
                },
            },
        }

        local element = {}
        function element:update(feeds, dt)
            local heat = feeds.heat
            if not heat then
                heatText, burning = "", false
                return
            end
            burning = heat.perSecond > 0
            blink = (blink + (dt or 0) * HEAT_BLINK_HZ) % 1
            if burning then
                local ship = feeds.ship
                local what = ship and ship.shield > 0 and "SHIELDS" or "HULL"
                heatText = string.format("STAR HEAT  ·  %s BURNING  ·  TURN AWAY", what)
            else
                local share = math.floor(100 * heat.flux / heat.damageFlux)
                heatText = string.format("STAR HEAT  ·  %d%% OF THE SHIELDS' LIMIT", share)
            end
        end
        local function drawn() heatLine:render() end
        function element:draw(v)
            view = v
            -- the view skips a component that isn't visible; this one draws only with a text
            if heatLine.state.visible() then
                HudElement.shifted(v.dx, v.dy, drawn)
            end
        end
        return element
    end,
}

------------------------------------------------------------------------------
-- The fleet's groups: a strip on the left with each group of the player's ships, how many, and what
-- they do (the `fleet` feed, PlayerFleet:feed), under the fleet's latest line (an order taken, one
-- ended) while it is news. Shows nothing without ships of the player's in the system.

local FLEET_GROUPS = 10
local FLEET_ACK_COLOR = Color(0.51, 0.92, 1.00, 1.0)
local FLEET_ROW_COLOR = Color(0.80, 0.88, 0.97, 1.0)
local FLEET_ACK_FADE = 1.0 -- seconds the line fades over at the end of its time

HudElement.define {
    id = "fleet-strip", name = "Fleet groups", kind = "fleet",
    about = "Your fleet's groups, what each is doing, and the latest answer to an order, on the left.",
    reads = { "fleet" },
    anchor = "ml", home = { 40, 400 },
    box = { -6, -2, 420, 26 * (FLEET_GROUPS + 1) }, sizedBy = "text", drawScale = textScaleAt,
    text = true,
    news = { "fleet" },
    new = function()
        local view
        local ackText, ackAlpha = "", 0
        local rows, fleetShown = {}, nil -- the groups' lines, and the feed they tell
        for i = 1, FLEET_GROUPS do rows[i] = "" end

        local contents = {
            UIComponent.Text {
                visible = function() return ackText ~= "" end,
                text = function() return ackText end,
                font = "UbuntuBold",
                size = 18,
                color = function() return faded(FLEET_ACK_COLOR, ackAlpha * view.alpha) end,
                outline = true,
            },
        }
        for i = 1, FLEET_GROUPS do
            contents[#contents + 1] = UIComponent.Text {
                visible = function() return rows[i] ~= "" end,
                text = function() return rows[i] end,
                font = "UbuntuBold",
                size = 16,
                color = function() return faded(FLEET_ROW_COLOR, view.alpha) end,
                outline = true,
            }
        end
        local strip = UIComponent.Container {
            visible = function() return ackText ~= "" or rows[1] ~= "" end,
            align = { AlignHorizontal.Stretch, AlignVertical.Stretch },
            layoutType = GuiLayoutType.Vertical,
            childrenAlign = { AlignHorizontal.Left, AlignVertical.Top },
            spacing = 4,
            scale = function() return textScale() * view.textSize end,
            padding = function()
                local x, y = homeIn(view, textScale() * view.textSize)
                return { x, y }
            end,
            contents = contents,
        }

        local element = {}
        function element:update(feeds)
            local fleet = feeds.fleet
            if fleet ~= fleetShown then -- the feed is a new table each time it is refreshed
                fleetShown = fleet
                local groups = fleet and fleet.groups or {}
                for i = 1, FLEET_GROUPS do
                    local g = groups[i]
                    rows[i] = g and string.format("%d  ·  %s%d %s  ·  %s", g.n, g.name and g.name .. "  ·  " or "",
                        g.count, g.count == 1 and "ship" or "ships", g.doing) or ""
                end
            end
            ackText = fleet and fleet.ack or ""
            local left = fleet and (require("Modules.Player.Managers.PlayerFleet").ACK_S - fleet.ackAge) or 0
            ackAlpha = math.max(0, math.min(1, left / FLEET_ACK_FADE))
        end
        local function drawn() strip:render() end
        function element:draw(v)
            view = v
            if strip.state.visible() then
                HudElement.shifted(v.dx, v.dy, drawn)
            end
        end
        return element
    end,
}

------------------------------------------------------------------------------
-- The radio: what ships and stations near said lately (the `comms` feed), a line for each call, the
-- newest at the bottom: who speaks, in the colour of how they stand to you, a distress call's distance,
-- and the words. Each line fades out at the end of its time.

local COMMS_LINES = HudFeeds.COMMS_MAX
local COMMS_TEXT_COLOR = Color(0.80, 0.86, 0.94, 1.0)
local COMMS_QUIET = 0.65 -- how strong everyday calls are; a distress call is full
local COMMS_FADE_IN, COMMS_FADE_OUT = 0.25, 1.5 -- seconds
-- A speaker's colour by their stance: the sensor's for that standing.
local COMMS_COLORS = {}
for stance, standing in pairs({ own = "owned", friendly = "friendly", neutral = "neutral", hostile = "hostile" }) do
    local c = SensorHudStyle.STYLE.standing[standing]
    COMMS_COLORS[stance] = Color(c[1], c[2], c[3], 1.0)
end
local NO_CALL = { name = "", text = "", age = 0, stance = "neutral" }

HudElement.define {
    id = "comms-log", name = "Radio", kind = "comms",
    about = "What ships and stations near you say over the radio, under the zone line.",
    reads = { "comms" },
    anchor = "tl", home = { 40, 128 },
    box = { -6, -2, 700, 22 * COMMS_LINES }, sizedBy = "text", drawScale = textScaleAt,
    text = true,
    news = { "radio" },
    new = function()
        local view
        local calls = {}

        local function shown(i)
            return function() return calls[i] ~= nil end
        end
        local function speaker(call)
            if not call.distance then return call.name end
            return call.name .. "  ·  " .. UniverseScaleConfig:formatDistance(call.distance)
        end
        local function alphaOf(call)
            local left = HudFeeds.COMMS_S - call.age
            local strength = call.distance and 1 or COMMS_QUIET -- only a distress call has a distance
            return math.max(0, math.min(1, call.age / COMMS_FADE_IN, left / COMMS_FADE_OUT)) * strength * view.alpha
        end

        local contents = {}
        for i = 1, COMMS_LINES do
            contents[i] = UIComponent.Container {
                visible = shown(i),
                width = "fit",
                height = "fit",
                layoutType = GuiLayoutType.Horizontal,
                childrenAlign = { AlignHorizontal.Left, AlignVertical.Center },
                spacing = 10,
                contents = {
                    UIComponent.Text {
                        text = function() return speaker(calls[i] or NO_CALL) end,
                        font = "UbuntuMedium",
                        size = 13,
                        color = function()
                            local call = calls[i] or NO_CALL
                            return faded(COMMS_COLORS[call.stance], alphaOf(call))
                        end,
                        outline = true,
                    },
                    UIComponent.Text {
                        text = function() return (calls[i] or NO_CALL).text end,
                        font = "UbuntuMedium",
                        size = 13,
                        color = function() return faded(COMMS_TEXT_COLOR, alphaOf(calls[i] or NO_CALL)) end,
                        outline = true,
                    },
                },
            }
        end
        local log = UIComponent.Container {
            visible = shown(1),
            align = { AlignHorizontal.Stretch, AlignVertical.Stretch },
            layoutType = GuiLayoutType.Vertical,
            childrenAlign = { AlignHorizontal.Left, AlignVertical.Top },
            spacing = 4,
            scale = function() return textScale() * view.textSize end,
            padding = function()
                local x, y = homeIn(view, textScale() * view.textSize)
                return { x, y }
            end,
            contents = contents,
        }

        local element = {}
        function element:update(feeds) calls = feeds.comms or {} end
        local function drawn() log:render() end
        function element:draw(v)
            view = v
            if log.state.visible() then
                HudElement.shifted(v.dx, v.dy, drawn)
            end
        end
        return element
    end,
}

return { textScale = textScale }
