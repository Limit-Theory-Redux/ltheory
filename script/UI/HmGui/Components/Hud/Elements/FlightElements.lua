-- HUD elements for flying: the speed tape round the reticle, your ship's
-- panel at the bottom left, and the travel drive's bar under your ship (see
-- HudElement for what an element is).

local HudElement = require("UI.HmGui.Components.Hud.HudElement")
local HudPainter = require("UI.HmGui.Components.Hud.Sensor.HudPainter")
local UniverseScaleConfig = require("Config.Gen.UniverseScaleConfig")
local ControlsHelp = require("Input.ControlsHelp")
local ShipActions = require("Input.ActionBindings.ShipActions")

HudElement.define {
    id = "speed-tape", name = "Speed tape", kind = "speed",
    about = "Your speed, and the speed you have set, on a tape round the reticle.",
    reads = { "flight" },
    anchor = "ret", home = { 960, 540 },
    box = { -490, -214, -344, 206 },
    text = true,
    news = { "speed", "drive" },
    new = function()
        local view
        local tape = UIComponent.SpeedTape {
            scale = function() return view.s * view.size end,
            centre = function() return view.x, view.y end,
            opacity = function() return view.alpha end,
        }
        local element = {}
        function element:update(feeds, dt)
            if feeds.flight then tape:update(feeds.flight, dt) end
        end
        function element:draw(v)
            view = v
            tape:render()
        end
        return element
    end,
}

-- The ship panel's middle, as the panel draws itself from the window's bottom left corner: it goes to the
-- element's place, and the panel grows round it.
local SHIP_MIDDLE = { 200, 858 }

HudElement.define {
    id = "ship-panel", name = "Your ship", kind = "ship",
    about = "Your ship's hologram, shields and hull, bottom left.",
    reads = { "ship" },
    anchor = "bl", home = { 200, 858 },
    box = { -138, -136, 140, 187 },
    text = true,
    news = { "hit" },
    new = function()
        local view
        local function scale() return view.s * view.size end
        local panel = UIComponent.ShipPanel {
            scale = scale,
            opacity = function() return view.alpha end,
            offset = function()
                return view.x - SHIP_MIDDLE[1] * scale(), view.y - view.H + (1080 - SHIP_MIDDLE[2]) * scale()
            end,
        }
        local element = {}
        function element:update(feeds, dt)
            if feeds.ship then
                panel:update(feeds.ship, dt)
            else
                panel:update(nil) -- no time passes for the panel while it has nothing to show
            end
        end
        function element:draw(v)
            view = v
            panel:render()
        end
        return element
    end,
}

-- The travel drive's bar under your ship, round its home (1080p pixels): the bar's half width and half
-- height, its label's size and baseline, and the throttle line's size and baseline under it. The bar
-- fills with the charge and brightens as it fills; nothing about the drive blinks, as blinking is kept
-- for what's vital (a lock on you, a failing hull).
local DRIVE_BAR = { half = 170, halfHeight = 13, label = 14, labelBaseline = 5, throttle = 12, throttleBaseline = 31 }
local DRIVE_BLUE, DRIVE_PALE, THROTTLE_BLUE = { 0.1, 0.6, 1 }, { 0.75, 0.88, 1 }, { 0.62, 0.9, 1 }
local DRIVE_FADE_TIME = 0.5 -- seconds the bar takes to fade when the drive stops
-- After the player changes the throttle its line shows bright this long, then dims.
local THROTTLE_BRIGHT_S = 2.0
-- Asked for too near a station or among rocks, the drive stays off, and the empty bar says so this long, then fades.
local REFUSED_S = 2.0
-- A piece of charge a hit knocks out: it lights up in its own colour and falls away from the bar, over `PIECE_S`
-- seconds and `PIECE_FALL` pixels. Hits within `PIECE_JOIN_S` of each other break off one piece, and only a loss
-- of at least `PIECE_LEAST` counts as one.
local PIECE_COLOR, PIECE_S, PIECE_FALL, PIECE_JOIN_S, PIECE_LEAST = { 1, 0.82, 0.55 }, 0.7, 18, 0.12, 0.002

--- Draws the drive's bar round the painter's anchor: filled to `fill` (0 to 1), brighter the fuller,
--- with `label` on it.
---@param painter table a HudPainter
---@param label string
---@param fill number
---@param pieces { from: number, to: number, age: number }[] What hits have just broken off it
local function drawDriveBar(painter, label, fill, pieces)
    local b = DRIVE_BAR
    local x0, y0, x1, y1 = -b.half, -b.halfHeight, b.half, b.halfHeight
    painter.rect(DRIVE_BLUE, 0.08, x0, y0, x1 - x0, y1 - y0)
    if fill > 0 then painter.rect(DRIVE_BLUE, 0.22 + 0.5 * fill ^ 1.6, x0, y0, (x1 - x0) * fill, y1 - y0) end
    for _, piece in ipairs(pieces) do
        local gone = piece.age / PIECE_S
        painter.rect(PIECE_COLOR, 0.9 * (1 - gone) ^ 1.5, x0 + (x1 - x0) * piece.from, y0 + PIECE_FALL * gone * gone,
            (x1 - x0) * (piece.to - piece.from), y1 - y0)
    end
    painter.polyline(DRIVE_BLUE, 0.55, 1, { { x0, y0 }, { x1, y0 }, { x1, y1 }, { x0, y1 }, { x0, y0 } })
    painter.text(label, 0, b.labelBaseline, b.label, DRIVE_PALE, 1, "center")
end

HudElement.define {
    id = "travel-drive", name = "Travel drive", kind = "drive",
    about = "The travel drive under your ship: a bar that fills as it charges and loses a piece to each hit, its speed while it runs, how far it goes before a station stops it, whether a slower wingmate sets that speed, and why it stays off near one.",
    reads = { "navigation", "flight" },
    anchor = "ret", home = { 960, 742 },
    box = { -180, -16, 180, 36 },
    text = true,
    news = { "drive" },
    new = function()
        local painter = HudPainter.new()
        local label, fill, alpha, fadeLeft = "", 0, 0, 0
        local throttleText, throttleAlpha = "", 0
        ---@type { from: number, to: number, age: number }[]
        local pieces, lastState = {}, nil

        ---Breaks off the bar what it has lost since the last look, and moves the pieces on.
        ---@param nav HudNavigationFeed
        ---@param last number how full the bar was
        local function updatePieces(nav, last, dt)
            for i = #pieces, 1, -1 do
                pieces[i].age = pieces[i].age + dt
                if pieces[i].age >= PIECE_S then table.remove(pieces, i) end
            end
            local state = nav.driveState
            if state == lastState and (state == "charging" or state == "active") and nav.driveCharge < last - PIECE_LEAST then
                local newest = pieces[#pieces]
                if newest and newest.age < PIECE_JOIN_S and newest.from <= last then
                    newest.from = nav.driveCharge
                else
                    pieces[#pieces + 1] = { from = nav.driveCharge, to = last, age = 0 }
                end
            end
            lastState = state
        end

        ---@param nav HudNavigationFeed
        local function updateBar(nav, dt)
            local state = nav.driveState
            if state == "charging" then
                label, fill, alpha, fadeLeft = "TRAVEL DRIVE CHARGING", nav.driveCharge, 1, 0
            elseif state == "active" then
                label, fill, alpha, fadeLeft = "TRAVEL DRIVE ACTIVE", nav.driveCharge, 1, DRIVE_FADE_TIME
                if nav.driveOffIn then
                    label = (nav.driveOffByRocks and "ROCKS" or "STATION") .. " AHEAD   ·   DRIVE OFF IN "
                        .. UniverseScaleConfig:formatDistance(nav.driveOffIn)
                elseif nav.drivePaced then
                    label = "A WINGMATE SETS THE DRIVE SPEED"
                end
            elseif Engine:getTime() - nav.driveRefusedAt < REFUSED_S then
                label = nav.amongRocks and "NO DRIVE AMONG ROCKS" or "TOO CLOSE TO A STATION"
                fill, alpha, fadeLeft = 0, 1, DRIVE_FADE_TIME
            elseif fadeLeft > 0 then -- just left travel mode
                fadeLeft = math.max(0, fadeLeft - dt)
                alpha = fadeLeft / DRIVE_FADE_TIME
            else
                label, alpha = "", 0
            end
        end

        ---The throttle's line: its share, the speed it gives here and the key that sets it; bright for a
        ---moment after a change. Not while the autopilot flies: its flight sets the drive's speed itself.
        ---@param nav HudNavigationFeed
        ---@param flight HudFlightFeed|nil
        local function updateThrottle(nav, flight)
            local state = nav.driveState
            if not flight or not (state == "charging" or state == "active") or nav.autopilot then
                throttleText, throttleAlpha = "", 0
                return
            end
            throttleText = string.format("DRIVE SPEED %d%%   ·   UP TO %s/s   ·   %s",
                math.floor(nav.driveThrottle * 100 + 0.5), UniverseScaleConfig:formatDistance(flight.travelSpeed),
                ControlsHelp.keysOf(ShipActions.DriveSpeed):upper())
            local since = Engine:getTime() - nav.throttleChangedAt
            throttleAlpha = since < THROTTLE_BRIGHT_S and 1 or 0.75
        end

        local element = {}
        function element:update(feeds, dt)
            if not feeds.navigation then return end
            local last = fill
            updateBar(feeds.navigation, dt or 0)
            updatePieces(feeds.navigation, last, dt or 0)
            updateThrottle(feeds.navigation, feeds.flight)
        end
        function element:draw(view)
            if label == "" then return end
            painter.beginFrame(view.s * view.size, view.alpha * alpha)
            painter.anchor(view.x, view.y)
            Gui:beginStackContainer()
            Gui:setClipping(false)
            drawDriveBar(painter, label, fill, pieces)
            if throttleText ~= "" then
                painter.text(throttleText, 0, DRIVE_BAR.throttleBaseline, DRIVE_BAR.throttle, THROTTLE_BLUE,
                    throttleAlpha, "center")
            end
            Gui:endContainer()
            Gui:setPosition(0, 0)
            Gui:setPercentSize(100, 100)
        end
        return element
    end,
}
