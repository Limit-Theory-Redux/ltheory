local CargoList = require("Shared.Helpers.CargoList")

-- Design: doc/script/economy.md ("Shortages")

---When a station is short of an input, and what is known of why, in plain numbers. No entities and no globals.
---@class Shortages
local Shortages = {}

---What is known of a station's store of an input.
---@class ShortageWatch
---@field usual number How full it is as a rule: a mean that follows it (`usualS`), while it isn't low
---@field seen number Seconds it was watched
---@field at number When it was looked at last (economy seconds)
---@field since number|nil When it was found low; nil while it isn't
---@field short boolean|nil Whether that is a shortage
---@field cause { kind: string, name: string|nil }|nil Why, if it is known (as a `ShortageCause`'s)
---@field passed boolean|nil Whether it was low for long enough and is none: it is so as a rule

---Something that kept goods from the stations of a system.
---@class ShortageCause
---@field kind "raid"|"convoy"|"ship"|"station" Taken from the station itself; lost with a convoy that was bringing it;
---with a ship on its way there; or its maker is gone
---@field at number
---@field cargo CargoLine[] What was lost, or what the lost station made
---@field station integer|nil Whom it kept them from; nil for any station in the system
---@field name string|nil What the ship or station that was lost is called
---@field from string|nil Where the ship came from
---@field killer integer|nil The history's faction that destroyed it or the convoy
---@field raiders boolean|nil Whether that was marauders

---A look at one input's store.
---@param watch table<integer, ShortageWatch> A station's, by item; changed in place
---@param item integer
---@param fill number What it holds of it over what it keeps
---@param now number
---@param cfg table `ShortageConfig`
---@param causeOf fun(since: number): ShortageCause|nil Why it may have run low at a time
---@return "began"|"ended"|nil change
---@return ShortageCause|number|nil detail The cause of one that began, if any is known; the seconds one that ended lasted
function Shortages.look(watch, item, fill, now, cfg, causeOf)
    fill = math.min(1, fill)
    local w = watch[item]
    if not w then
        w = { usual = fill, seen = 0, at = now }
        watch[item] = w
    end
    local dt = math.max(0, now - w.at)
    w.at, w.seen = now, w.seen + dt
    if w.short then
        if fill < cfg.enoughAt then return nil end
        local lasted = now - w.since
        w.since, w.short, w.cause = nil, nil, nil
        return "ended", lasted
    end
    if fill >= cfg.shortAt then
        w.since, w.passed = nil, nil
        w.usual = w.usual + (fill - w.usual) * math.min(1, dt / math.max(1, math.min(cfg.usualS, w.seen)))
        return nil
    end
    w.since = w.since or now
    if w.passed or now - w.since < cfg.afterS then return nil end
    local cause = causeOf(w.since)
    if cause or (w.seen >= cfg.usualS and w.usual >= cfg.usual) then
        w.short, w.cause = true, cause and { kind = cause.kind, name = cause.name } or nil
        return "began", cause
    end
    w.passed = true
    return nil
end

---Remembers a cause, and forgets the ones too old to be one.
---@param causes ShortageCause[] Oldest first
---@param cause ShortageCause
---@param cfg table `ShortageConfig`
function Shortages.remember(causes, cause, cfg)
    while causes[1] and cause.at - causes[1].at > cfg.causeS + cfg.afterS do table.remove(causes, 1) end
    causes[#causes + 1] = cause
end

---Why a station is short of an item: the last thing that kept it from there, no longer than `causeS` before it ran
---low. Nil when nothing is known.
---@param causes ShortageCause[]
---@param station integer
---@param item integer
---@param since number When it was found low
---@param cfg table `ShortageConfig`
---@return ShortageCause|nil
function Shortages.causeOf(causes, station, item, since, cfg)
    for i = #causes, 1, -1 do
        local c = causes[i]
        if c.at <= since + cfg.everyS and since - c.at <= cfg.causeS and (c.station == nil or c.station == station)
            and CargoList.has(c.cargo, item) then
            return c
        end
    end
    return nil
end

return Shortages
