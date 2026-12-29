--[[
HudPopupTest: checks when HUD elements pop up, without drawing or a game: the
HUD feeds' events (HudFeeds) from feeds and sensor pictures made up here, and
how much an element shows (HudElement.presence) for each show and news age.

- Events: a first refresh is no event; the speed moving a step, a hit, the
  travel drive or autopilot at work (and stopping), a new zone, a camera switch;
  the sensor hearing something new, knowing it better, a new target, a scan, a
  pulse. Each at the time it happened, on the feeds' clock.
- Presence: always 1, hidden 0; a popup fades in over HudElement.FADE_IN while
  its news is at most the popup time old, holds, and fades out over FADE_OUT;
  new news brings it back; an element's own news (a focused radar) counts.

Logs "HudPopupTest: N checks passed, M failed"; a failure ends with an error
(exit code 1, `Core.Call`).
]]

local Application = require('States.Application')
local HudFeeds = require('Modules.UI.HudFeeds')
local HudElement = require('UI.HmGui.Components.Hud.HudElement')
require('UI.HmGui.Components.Hud.HudProfile') -- defines the HUD's elements

---@class HudPopupTest: Application
local HudPopupTest = Subclass("HudPopupTest", Application)

local function near(a, b) return math.abs(a - b) < 1e-6 end

function HudPopupTest:onInit()
    local passed, failures = 0, {}
    local function check(ok, what)
        if ok then passed = passed + 1 else failures[#failures + 1] = what end
    end

    -- events from the flight, ship, navigation and view feeds
    HudFeeds:clear()
    local startTime = HudFeeds.time
    local function feeds(flight, ship, nav, view)
        HudFeeds.flight, HudFeeds.ship, HudFeeds.navigation, HudFeeds.view = flight, ship, nav, view
    end
    --- A refresh `dt` seconds on, with the feeds given (nil: as before).
    local function refresh(dt, f)
        local before = { flight = HudFeeds.flight, ship = HudFeeds.ship, navigation = HudFeeds.navigation,
            view = HudFeeds.view }
        HudFeeds.time = HudFeeds.time + dt
        feeds(f.flight or before.flight, f.ship or before.ship, f.navigation or before.navigation,
            f.view or before.view)
        HudFeeds:noteEvents(before)
    end
    local function at(name) return HudFeeds.events[name] == HudFeeds.time end
    local idle = { driveState = "idle", autopilot = false, zoneType = 1 }

    feeds({ speed = 0, maxSpeed = 100 }, { shield = 1, armor = 1, hull = 1 }, idle, { cameraMode = 1 })
    HudFeeds:noteEvents({})
    check(next(HudFeeds.events) == nil, "a first refresh is no event")
    check(HudFeeds:since("hit") == math.huge, "an event that hasn't happened: math.huge ago")

    refresh(0.5, { flight = { speed = 1.5, maxSpeed = 100 } })
    check(HudFeeds.events.speed == nil, "the speed within a step: no event")
    refresh(0.5, { flight = { speed = 2.5, maxSpeed = 100 } })
    check(at("speed") and HudFeeds:since("speed") == 0, "the speed moved a step: a speed event, 0 s ago")
    refresh(0.5, { flight = { speed = 3, maxSpeed = 100 } })
    check(near(HudFeeds:since("speed"), 0.5), "within a step of the last speed event: none")

    refresh(0.5, { ship = { shield = 0.9, armor = 1, hull = 1 } })
    check(at("hit"), "the shield dropped: a hit")
    refresh(0.5, { ship = { shield = 0.95, armor = 1, hull = 1 } })
    check(not at("hit"), "the shield rising: no hit")
    refresh(0.5, { ship = { shield = 0.95, armor = 0.7, hull = 1 } })
    check(at("hit"), "the armor dropped: a hit")
    refresh(0.5, { ship = { shield = 0.95, armor = 0.7, hull = 0.8 } })
    check(at("hit"), "the hull dropped: a hit")

    refresh(0.5, { navigation = { driveState = "charging", autopilot = false, zoneType = 1 } })
    check(at("drive"), "the travel drive charging: drive")
    refresh(0.5, {})
    check(at("drive"), "still charging: drive again")
    refresh(0.5, { navigation = idle })
    check(at("drive"), "the drive stopped: drive once more")
    refresh(0.5, {})
    check(not at("drive"), "idle: no drive")
    refresh(0.5, { navigation = { driveState = "idle", autopilot = true, zoneType = 1 } })
    check(at("drive"), "the autopilot flying: drive")

    refresh(0.5, { navigation = { driveState = "idle", autopilot = false, zoneType = 2 } })
    check(at("zone"), "another gravity zone: zone")
    refresh(0.5, { view = { cameraMode = 2 } })
    check(at("camera"), "another camera mode: camera")
    check(near(HudFeeds:since("zone"), 0.5), "since: seconds on the feeds' clock")

    -- events from the sensor
    local o1, o2 = { name = "o1", kind = "ship" }, { name = "o2", kind = "station" }
    local function picture(c1, target, scanning, pulseAge, targetId)
        return {
            objects = {
                { object = o1, reading = { tier = c1[1] }, known = c1[2] },
                { object = o2, reading = { tier = 0 }, known = 0 },
            },
            targeted = target ~= nil or targetId ~= nil,
            targetId = targetId,
            target = target and { contact = { object = target } } or nil,
            scanning = scanning,
            pulseAge = pulseAge,
        }
    end
    local function sensorRefresh(p)
        HudFeeds.time = HudFeeds.time + 0.5
        HudFeeds:noteSensorEvents(p)
    end
    sensorRefresh(picture({ 0, 0 }, nil, false, 10))
    check(not (at("contact") or at("tier") or at("target") or at("scan") or at("pulse")),
        "nothing heard, no target, no scan: no sensor event (a first pulse age neither)")
    sensorRefresh(picture({ 1, 1 }, nil, false, 10.5))
    check(at("contact") and not at("tier"), "something heard: contact")
    sensorRefresh(picture({ 2, 2 }, nil, false, 11))
    check(at("tier") and not at("contact"), "known better: tier, and no new contact")
    sensorRefresh(picture({ 2, 2 }, o1, true, 0.2))
    check(at("target") and at("scan") and at("pulse"), "a new target, a scan, a pulse")
    sensorRefresh(picture({ 0, 2 }, o1, false, 0.7))
    check(not (at("target") or at("scan") or at("pulse") or at("contact") or at("tier")),
        "the same target, no scan, lost from hearing: no sensor event")
    sensorRefresh(picture({ 1, 2 }, o1, false, 1.2))
    check(at("contact"), "heard again: contact")
    sensorRefresh(picture({ 1, 2 }, nil, false, 1.7, 7))
    check(at("target"), "a new target the sensor hasn't heard: target")
    sensorRefresh(picture({ 1, 2 }, o2, false, 2.2, 7))
    check(not at("target"), "the same target, now one of the sensor's objects: no target event")
    local star = picture({ 1, 2 }, nil, false, 2.7)
    star.objects[2] = { object = { name = "star", kind = "star" }, reading = { tier = 3 }, known = 3 }
    sensorRefresh(star)
    check(not (at("contact") or at("tier")), "a star heard and known: no news")
    HudFeeds:clear()
    check(next(HudFeeds.events) == nil and HudFeeds.time >= startTime, "clear forgets the events")

    -- presence
    local ages = {}
    local fake = { since = function(_, name) return ages[name] or math.huge end }
    local panel = HudElement.create("ship-panel")
    local POPUP = 5
    check(panel.shown == 0, "a new element doesn't show")
    check(HudElement.presence(panel, "always", fake, POPUP, 0) == 1, "always: 1")
    check(HudElement.presence(panel, "hidden", fake, POPUP, 0) == 0, "hidden: 0")
    check(HudElement.presence(panel, "popup", fake, POPUP, 0.1) == 0, "a popup without news: 0")
    ages.hit = 0
    check(near(HudElement.presence(panel, "popup", fake, POPUP, HudElement.FADE_IN / 2), 0.5), "fading in")
    check(near(HudElement.presence(panel, "popup", fake, POPUP, HudElement.FADE_IN / 2), 1), "faded in")
    ages.hit = POPUP
    check(HudElement.presence(panel, "popup", fake, POPUP, 0.1) == 1, "holds for the popup time")
    ages.hit = POPUP + HudElement.FADE_OUT / 2
    check(near(HudElement.presence(panel, "popup", fake, POPUP, 0.1), 0.5), "fading out after the popup time")
    ages.hit = 0
    check(near(HudElement.presence(panel, "popup", fake, POPUP, HudElement.FADE_IN / 4), 0.75),
        "new news brings it back from where it was")
    ages.hit = POPUP + HudElement.FADE_OUT
    check(HudElement.presence(panel, "popup", fake, POPUP, 0.1) == 0, "gone after the fade")

    local radar = HudElement.create("radar")
    ages = { pulse = 1, contact = 3 }
    check(HudElement.newsAge(radar, fake) == 1, "news age: its latest news event")
    ages = {}
    radar:setFocused(true)
    check(HudElement.newsAge(radar, fake) == 0, "a focused radar has news of its own")
    check(HudElement.presence(radar, "popup", fake, POPUP, HudElement.FADE_IN) == 1, "so it pops up")
    radar:setFocused(false)
    check(HudElement.newsAge(radar, fake) == math.huge, "and none once it's put back")

    local view = HudElement.view(HudElement.declarationOf(panel), nil, 1, 0.4)
    check(view.alpha == 0.4 and HudElement.view(HudElement.declarationOf(panel), nil, 1).alpha == 1,
        "a view's alpha, 1 by default")

    Log.Info('HudPopupTest: %d checks passed, %d failed', passed, #failures)
    if #failures > 0 then
        error("HudPopupTest: " .. #failures .. " failed\n" .. table.concat(failures, "\n"))
    end
    self:quit()
end

return HudPopupTest
