local Toml = require("Shared.Data.Toml")
local Fields = require("Shared.Data.Fields")
local FeedbackCue = require("Shared.Audio.FeedbackCue")

--- Profession Progression Tracks (res/data/professions.toml).
--- Awards XP automatically during play, computes rank (Novice -> Legend),
--- announces rank-ups, and exposes passive perk multipliers.
---@class (exact) ProfessionTracks
---@field xp table<string, number>
local ProfessionTracks = {
    xp = {}, -- trackId -> number
}

---@class (exact) ProfessionRank
---@field rank integer
---@field title string
---@field xp number the XP it takes

--- A profession (professions.toml [[tracks]])
---@class (exact) ProfessionTrack
---@field id string
---@field name string
---@field color number[]|nil { r, g, b }
---@field description string|nil
---@field perk_stat string|nil the stat affected by this profession's perk
---@field perk_step number|nil the bonus each rank adds (0.05: +5%)
---@field perk_label string|nil a format for the bonus, its percent the %d

---@class (exact) ProfessionConfig
---@field ranks ProfessionRank[] lowest first
---@field tracks ProfessionTrack[]
---@field byId table<string, ProfessionTrack>

---@class (exact) ProfessionRankDetail
---@field rank integer
---@field title string
---@field xp integer
---@field perk string

--- A track as the UI shows it (ProfessionTracks:all)
---@class (exact) ProfessionStatus
---@field id string
---@field name string
---@field color number[]
---@field description string
---@field rank integer
---@field maxRank integer
---@field title string
---@field xp integer
---@field nextXp number|nil
---@field unit string|nil what xp counts (default "XP")
---@field perk string
---@field ranks ProfessionRankDetail[]|nil full rank ladder with perks
---@field bountyPrice integer|nil active bounty on player's head (combat ladders)

---@type ProfessionConfig|nil
local cfgCache = nil

---@return ProfessionConfig
local function loadCfg()
    if cfgCache then return cfgCache end
    local raw = Fields.of(Toml.load("professions.toml"), "professions.toml")
    local rankSubs = raw:optSubList("ranks", "rank")
    ---@type ProfessionRank[]
    local ranks = {}
    if rankSubs then
        for _, rf in ipairs(rankSubs) do
            ranks[#ranks + 1] = {
                rank = rf:int("rank", 1),
                title = rf:str("title"),
                xp = rf:num("xp", 0),
            }
        end
    else
        ranks = {
            { rank = 1, title = "Novice", xp = 0 },
            { rank = 2, title = "Specialist", xp = 100 },
            { rank = 3, title = "Veteran", xp = 350 },
            { rank = 4, title = "Master", xp = 900 },
            { rank = 5, title = "Legend", xp = 2000 },
        }
    end
    table.sort(ranks, function(a, b) return (a.rank or 0) < (b.rank or 0) end)
    local trackSubs = raw:optSubList("tracks", "track")
    ---@type ProfessionTrack[]
    local tracks = {}
    if trackSubs then
        for _, tf in ipairs(trackSubs) do
            tracks[#tracks + 1] = {
                id = tf:str("id"),
                name = tf:str("name"),
                color = tf:optNumList("color"),
                description = tf:optStr("description"),
                perk_stat = tf:optStr("perk_stat"),
                perk_step = tf:optNum("perk_step"),
                perk_label = tf:optStr("perk_label"),
            }
        end
    end
    local byId = {} ---@type table<string, ProfessionTrack>
    for _, t in ipairs(tracks) do byId[t.id] = t end
    cfgCache = { ranks = ranks, tracks = tracks, byId = byId }
    return cfgCache
end

function ProfessionTracks:reset()
    self.xp = {}
end

---@param trackId string
---@return integer rank, string title, number curXp, number|nil nextXp
function ProfessionTracks:status(trackId)
    local c = loadCfg()
    local cur = self.xp[trackId] or 0
    local best = c.ranks[1]
    local nextRank = nil
    for i, r in ipairs(c.ranks) do
        if cur >= (r.xp or 0) then
            best = r
            nextRank = c.ranks[i + 1]
        end
    end
    return best.rank or 1, best.title or "Novice", cur, nextRank and nextRank.xp or nil
end

--- Award XP to a profession track; notifies the player on rank-up.
---@param trackId string
---@param amount number
---@param game Meridian|nil to tell the player
function ProfessionTracks:addXp(trackId, amount, game)
    if not amount or amount <= 0 then return end
    local c = loadCfg()
    local track = c.byId[trackId]
    if not track then return end
    local prevRank = self:status(trackId)
    self.xp[trackId] = (self.xp[trackId] or 0) + amount
    local newRank, newTitle = self:status(trackId)
    if newRank > prevRank and game and game.notify then
        FeedbackCue.emit("profession_rank_up")
        local bonusPct = math.floor((newRank - 1) * (track.perk_step or 0) * 100 + 0.5)
        local perkDesc = string.format(track.perk_label or "+%d%% bonus", bonusPct)
        game:alert("RANK UP", string.format("%s rank %d: %s (%s)",
            track.name, newRank, newTitle, perkDesc), track.color or { 1.0, 0.85, 0.35 })
    end
end

--- Passive multiplier (1.0 at Rank 1, scaling up with each rank).
---@param trackId string
---@return number
function ProfessionTracks:multiplier(trackId)
    local c = loadCfg()
    local track = c.byId[trackId]
    if not track then return 1.0 end
    local rank = self:status(trackId)
    return 1.0 + math.max(0, rank - 1) * (track.perk_step or 0)
end

--- Passive fee discount multiplier (1.0 at Rank 1, scaling down with each rank, clamped at 0.0).
---@param trackId string
---@return number
function ProfessionTracks:discountMultiplier(trackId)
    local c = loadCfg()
    local track = c.byId[trackId]
    if not track then return 1.0 end
    local rank = self:status(trackId)
    return math.max(0.0, 1.0 - math.max(0, rank - 1) * (track.perk_step or 0))
end

--- All tracks with current rank, title, XP, next XP, and perk string (for UI).
---@return ProfessionStatus[]
function ProfessionTracks:all()
    local c = loadCfg()
    local out = {} ---@type ProfessionStatus[]
    for _, t in ipairs(c.tracks) do
        local rank, title, cur, nextXp = self:status(t.id)
        local pct = math.floor(math.max(0, rank - 1) * (t.perk_step or 0) * 100 + 0.5)
        local rankDetails = {} ---@type ProfessionRankDetail[]
        for _, r in ipairs(c.ranks) do
            local rPct = math.floor(math.max(0, (r.rank or 1) - 1) * (t.perk_step or 0) * 100 + 0.5)
            rankDetails[#rankDetails + 1] = {
                rank = r.rank or 1,
                title = r.title or "Novice",
                xp = math.floor(r.xp or 0),
                perk = string.format(t.perk_label or "+%d%%", rPct),
            }
        end
        out[#out + 1] = {
            id = t.id,
            name = t.name,
            color = t.color or { 0.8, 0.85, 0.9 },
            description = t.description or "",
            rank = rank,
            maxRank = #c.ranks,
            title = title,
            xp = math.floor(cur),
            nextXp = nextXp,
            perk = string.format(t.perk_label or "+%d%%", pct),
            ranks = rankDetails,
        }
    end
    return out
end

---@return table<string, number>
function ProfessionTracks:save()
    ---@type table<string, number>
    local out = {}
    for k, v in pairs(self.xp) do out[k] = v end
    return out
end

---@param data table<string, number>
function ProfessionTracks:restore(data)
    self.xp = {}
    for k, v in pairs(data) do self.xp[k] = v end
end

return ProfessionTracks
