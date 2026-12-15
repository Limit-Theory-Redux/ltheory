local Toml = require("Shared.Data.Toml")
local Sfx = require("Shared.Audio.Sfx")

--- Profession Progression Tracks (res/data/professions.toml).
--- Awards XP automatically during play, computes rank (Novice -> Legend),
--- announces rank-ups, and exposes passive perk multipliers.
---@class ProfessionTracks
local ProfessionTracks = {
    xp = {}, -- trackId -> number
}

local cfgCache = nil

local function loadCfg()
    if cfgCache then return cfgCache end
    local raw = Toml.load("professions.toml")
    local ranks = raw.ranks or {
        { rank = 1, title = "Novice", xp = 0 },
        { rank = 2, title = "Specialist", xp = 100 },
        { rank = 3, title = "Veteran", xp = 350 },
        { rank = 4, title = "Master", xp = 900 },
        { rank = 5, title = "Legend", xp = 2000 },
    }
    table.sort(ranks, function(a, b) return (a.rank or 0) < (b.rank or 0) end)
    local tracks = raw.tracks or {}
    local byId = {}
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
---@param game table|nil
function ProfessionTracks:addXp(trackId, amount, game)
    if not amount or amount <= 0 then return end
    local c = loadCfg()
    local track = c.byId[trackId]
    if not track then return end
    local prevRank = self:status(trackId)
    self.xp[trackId] = (self.xp[trackId] or 0) + amount
    local newRank, newTitle = self:status(trackId)
    if newRank > prevRank and game and game.notify then
        if Sfx and Sfx.play then Sfx.play("ui_confirm", 0.75) end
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

--- All tracks with current rank, title, XP, next XP, and perk string (for UI).
---@return table[]
function ProfessionTracks:all()
    local c = loadCfg()
    local out = {}
    for _, t in ipairs(c.tracks) do
        local rank, title, cur, nextXp = self:status(t.id)
        local pct = math.floor(math.max(0, rank - 1) * (t.perk_step or 0) * 100 + 0.5)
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
        }
    end
    return out
end

function ProfessionTracks:save()
    local out = {}
    for k, v in pairs(self.xp) do out[k] = v end
    return out
end

function ProfessionTracks:restore(data)
    self.xp = {}
    for k, v in pairs(data) do self.xp[k] = v end
end

return ProfessionTracks
