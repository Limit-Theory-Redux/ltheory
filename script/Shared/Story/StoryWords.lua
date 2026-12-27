local Words = require("Shared.News.Words")
local ShipKinds = require("Shared.Definitions.ShipKindDefs")

-- Design: doc/script/story.md ("The words")

---The words of the player's story: what an entry (`StoryEntry`) reads as in the list, and its short name on the map.
---It says what happened and never what the player thought of it.
local StoryWords = {}

local JOBS = {
    haul = { "delivery", "deliveries" }, guard = { "guard duty", "guard duties" }, bounty = { "bounty", "bounties" },
    scout = { "scouting job", "scouting jobs" }, recover = { "recovery", "recoveries" }, rescue = { "rescue", "rescues" },
    photo = { "photo job", "photo jobs" }, order = { "order of your realm", "orders of your realm" },
}

local ENDS = { star = "Too close to the star", debris = "Struck by debris" }

---@class StoryText
---@field head string
---@field meta string Where, and what else there is to say
---@field label string What the map calls it

---@param parts (string|nil|false)[]
---@param n integer
---@return string
local function joined(parts, n)
    local out = {}
    for i = 1, n do if parts[i] then out[#out + 1] = parts[i] end end
    return Words.cap(table.concat(out, ", "))
end

---Sentences by kind: the headline, and what stands under it before the place.
---@type table<string, fun(e: StoryEntry, at: string, realm: string|nil): string, string|nil|false>
local Of = {}

function Of.start() return "You started here" end
function Of.since() return "Your story is written down from here on", "this save kept nothing of the time before" end
function Of.died(e, at) return e.name .. " died" .. at, ENDS[e.what] or e.by and "shot down by " .. e.by end

function Of.wentOn(e)
    if e.what == "free" then return "You go on as " .. e.name .. ", a free captain" end
    if e.what == "newcomer" or not e.who then return "You go on as " .. e.name end
    return "You take over the ships of " .. e.who
end

function Of.ship(e)
    local kind = ShipKinds[e.what]
    return "Your first " .. (kind and kind.name or e.what):lower(), e.name
end

function Of.shipLost(e)
    local by = e.by and "shot down by " .. e.by
    if e.died and e.who then return string.format("Captain %s went down with your %s", e.who, e.name), by end
    return "You lost your " .. e.name, by or e.who and "captain " .. e.who
end

function Of.captured(e, _, realm) return "You took the " .. e.name, realm and "a ship of " .. realm end
function Of.built(e) return "You founded " .. e.name end

function Of.grown(e)
    return "You enlarged " .. e.name .. (e.n > 1 and " " .. Words.times(e.n) or "")
end

function Of.stationLost(e) return "You lost " .. e.name, e.by and "destroyed by " .. e.by end
function Of.stationKill(e, _, realm) return "You destroyed " .. e.name, realm and "a station of " .. realm end

function Of.kills(e, at, realm)
    local count = e.n == 1 and "a" or Words.num(e.n)
    if e.what == "raiders" then return string.format("You shot down %s %s%s", count, Words.plural(e.n, "raider"), at) end
    local ships = Words.plural(e.n, "ship")
    if realm then return string.format("You shot down %s %s of %s%s", count, ships, realm, at) end
    return string.format("You shot down %s free %s%s", count, ships, at)
end

function Of.fight(e, at)
    local lost = e.lost and e.lost > 0
        and string.format("%s %s lost on both sides", Words.num(e.lost), Words.plural(e.lost, "ship"))
    if e.n > 1 then return string.format("You fought %s%s", Words.times(e.n), at), lost end
    local foe = e.by and " against " .. e.by or ""
    if e.won == nil then return "You fought" .. foe .. at, lost end
    return string.format("You %s a fight%s%s", e.won and "won" or "lost", foe, at), lost
end

function Of.job(e, at)
    local words = JOBS[e.what] or JOBS.haul
    if e.first then return "You finished your first " .. words[1] end
    if e.n == 1 then return "You finished " .. Words.a(words[1]) .. at end
    return string.format("You finished %s %s%s", Words.num(e.n), words[2], at)
end

function Of.rank(e, _, realm)
    realm = realm or e.name or "a realm"
    if e.what == "left" then return "You left the service of " .. realm end
    if e.what == "Pilot" and not e.down then return "You entered the service of " .. realm end
    if e.what == "Pilot" then return "You fly as a pilot again", "in the service of " .. realm end
    if e.what == "WingLeader" then
        return e.down and "You lead a wing again, not the fleet" or "You lead a wing now", "in the service of " .. realm
    end
    return "You command the fleet of " .. realm
end

function Of.faction(e, _, realm)
    if e.what == "founded" then return "You founded " .. (e.name or "a faction of your own") end
    if e.what == "sworn" then return "You swore loyalty to " .. (realm or e.name or "a realm") end
    return "You broke with " .. (realm or e.name or "your realm")
end

function Of.find(e)
    if e.what == "laser" then return "You found an old mining laser", e.name end
    if e.what == "legend" then return "You found " .. e.name:gsub("^The ", "the "), "a place people tell of" end
    -- "Hidden cache" is a kind of thing, "Cradle of the Varn" the name of one.
    local name = e.name or "Signal"
    if not name:find("%s%u") then name = Words.a(name:lower()) else name = "the " .. Words.bare(name) end
    return "You were the first to find " .. name
end

function Of.mapped(e, at)
    if e.n == 1 then return "You were the first to map " .. (e.name or "a world") .. at end
    return string.format("You were the first to map %s places%s", Words.num(e.n), at)
end

local LABELS = {
    built = function(e) return e.name .. ", founded by you" end,
    shipLost = function(e) return "Your " .. e.name .. " lost" end,
    stationLost = function(e) return e.name .. " lost" end,
    died = function(e) return e.name .. " died" end,
    captured = function(e) return e.name .. " taken" end,
}

-- The headline names the place already.
local NAMES_PLACE = { died = true, kills = true, fight = true, mapped = true }

---What an entry reads as.
---@param e StoryEntry
---@param model CivModel
---@return StoryText
function StoryWords.of(e, model)
    local system, faction = e.place and model.systems[e.place], e.realm and model.factions[e.realm]
    local place = system and system.name
    local head, more = Of[e.kind](e, place and " at " .. place or "", faction and faction.name)
    local named = NAMES_PLACE[e.kind] or e.kind == "job" and not e.first
    local first = e.kind == "built" and e.first and "your first station"
    return {
        head = head, meta = joined({ more or nil, not named and place or nil, first or nil }, 3),
        label = LABELS[e.kind] and LABELS[e.kind](e) or head,
    }
end

---A time of play as the story counts it: "25 min", "14 h".
---@param seconds number
---@return string
function StoryWords.hours(seconds)
    if seconds < 3600 then return string.format("%d min", math.floor(seconds / 60)) end
    return string.format("%d h", math.floor(seconds / 3600))
end

---When a life was lived: "SINCE 11 H, NOW", "0 TO 11 H".
---@param life StoryLife
---@return string
function StoryWords.span(life)
    local from = StoryWords.hours(life.from)
    return (life.till and from .. " to " .. StoryWords.hours(life.till) or "since " .. from .. ", now"):upper()
end

return StoryWords
