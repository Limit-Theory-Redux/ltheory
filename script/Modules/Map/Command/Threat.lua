local MapMode = require("Modules.Map.MapMode")
local SystemMarks = require("Modules.Map.Modes.SystemMarks")
local CommandMarks = require("Modules.Map.Command.CommandMarks")
local Security = require("Modules.Map.Modes.Security")
local MapBattles = require("Modules.Map.MapBattles")

-- What threatens the player's assets: every hostile ship and its weapons' reach, a line from each to
-- the asset it is fighting, the danger hotspots where ships were attacked lately (`ThreatSystem`), the
-- gates a war front comes through (`WarFrontSystem`), and each asset inside danger ringed red. The
-- legend counts hostiles, danger zones, fronts and assets at risk. Out at the galaxy, how safe each
-- system is, as the Map's Security mode draws it.

local A, OTHER = CommandMarks.ACCENT, CommandMarks.OTHER
local HOSTILE = { 1.0, 0.51, 0.533 }
local WAR = { 0.878, 0.282, 0.31 }
-- Danger (`ThreatSystem:dangerAt`) above which an asset is at risk.
local AT_RISK = 0.2

-- What threatens the system, made once a scan: hostiles, their targets, assets at risk, fronts.
local picture = CommandMarks.perScan(function(view)
    local ThreatSystem = require("Modules.Factions.Systems.ThreatSystem")
    local Constructs = require("Modules.Constructs.Components")
    local assets, byId = CommandMarks.assets(view), {}
    for _, e in ipairs(view.entries or {}) do
        if e.entity then byId[e.entity.id] = e end
    end
    local hostiles, risk = {}, {}
    for _, e in ipairs(view.entries or {}) do
        if e.kind == "ship" and e.stance == "hostile" and SystemMarks.alive(e.entity) then
            local weapons = e.entity:get(Constructs.WeaponControl)
            local target = weapons and weapons:getFocusTarget()
            hostiles[#hostiles + 1] = { entry = e, reach = SystemMarks.weaponRange(e.entity), target = target and byId[target] }
        end
    end
    for _, e in ipairs(assets) do
        local p = SystemMarks.where(e.entity)
        local danger = p and ThreatSystem:dangerAt(p) or 0
        if danger >= AT_RISK then risk[e] = danger end
    end
    for _, h in ipairs(hostiles) do
        if h.target and CommandMarks.isAsset(h.target) then risk[h.target] = math.max(risk[h.target] or 0, 1) end
    end
    local fronts = {}
    for _, front in ipairs(require("Modules.Factions.Systems.WarFrontSystem"):getFronts() or {}) do
        if front.gate and byId[front.gate.id] then fronts[#fronts + 1] = { entry = byId[front.gate.id], front = front } end
    end
    return { hostiles = hostiles, risk = risk, fronts = fronts, spots = ThreatSystem:getHotspots() or {} }
end)

return MapMode {
    name = "Threat",
    hint = "Hostiles, their reach and targets, danger zones and war fronts round your assets",
    system = Security.system,
    link = Security.link,
    legend = Security.legend,
    matches = Security.matches,
    info = Security.info,
    body = function(_, entry, out)
        if CommandMarks.isAsset(entry) then
            out.r, out.g, out.b, out.a = A[1], A[2], A[3], 1.1
        elseif entry.stance == "hostile" then
            out.r, out.g, out.b, out.a = HOSTILE[1], HOSTILE[2], HOSTILE[3], 1.1
        elseif entry.kind == "ship" or entry.kind == "station" then
            out.r, out.g, out.b, out.a = OTHER[1], OTHER[2], OTHER[3], out.a * 0.4
        else
            out.a = out.a * 0.55
        end
    end,
    bodyMatches = function(_, entry, key, view)
        if key == "hostile" then return entry.stance == "hostile" end
        if key == "risk" then return view ~= nil and picture(view).risk[entry] ~= nil end
        if key == "front" then return entry.kind == "gate" end
        if key == "battle" then return entry.kind == "battle" end
        return false
    end,
    zones = function(view, add)
        local pic = picture(view)
        for _, h in ipairs(pic.hostiles) do
            if h.reach > 0 then
                add({ at = h.entry, radius = h.reach, minPx = 8, color = { HOSTILE[1], HOSTILE[2], HOSTILE[3], 0.7 },
                    width = 1.5, dash = 10, flow = -8, key = "hostile" })
            end
        end
        local ThreatSystem = require("Modules.Factions.Systems.ThreatSystem")
        for _, spot in ipairs(pic.spots) do
            local d = math.min(spot.danger or 0, 3) / 3
            add({ at = Position(spot.x, spot.y, spot.z), radius = ThreatSystem.hotspotRadius, minPx = 14,
                color = { WAR[1], WAR[2], WAR[3], 0.35 + 0.55 * d }, width = 2 + 2 * d, pulse = 0.4 + 0.8 * d, key = "danger" })
        end
        for _, f in ipairs(pic.fronts) do
            add({ at = f.entry, px = 24, color = { WAR[1], WAR[2], WAR[3], 0.95 }, width = 2.4, dash = 12, flow = -20, pulse = 0.7, key = "front" })
        end
        for e in pairs(pic.risk) do
            add({ at = e, px = 17, color = { WAR[1], WAR[2], WAR[3], 0.95 }, width = 2, pulse = 1, key = "risk" })
        end
    end,
    lanes = function(view, add)
        for _, h in ipairs(picture(view).hostiles) do
            if h.target then
                local mine = CommandMarks.isAsset(h.target)
                local c = mine and WAR or HOSTILE
                add({ from = h.entry, to = h.target, color = { c[1], c[2], c[3], mine and 0.9 or 0.4 }, width = mine and 1.8 or 1,
                    dash = 10, flow = 40, key = "hostile" })
            end
        end
    end,
    systemLegend = function(view)
        local pic = picture(view)
        local list = {}
        local function row(c, name, key, count)
            if count > 0 then list[#list + 1] = { c[1], c[2], c[3], name, key = key, count = count } end
        end
        local risk = 0
        for _ in pairs(pic.risk) do risk = risk + 1 end
        row(WAR, "Your assets at risk", "risk", risk)
        row(HOSTILE, "Hostile ships", "hostile", #pic.hostiles)
        row(WAR, "Danger zones", "danger", #pic.spots)
        row(WAR, "War fronts", "front", #pic.fronts)
        row(WAR, "Battles", "battle", SystemMarks.count(view, function(e) return e.kind end).battle or 0)
        if #list == 0 then list[1] = { A[1], A[2], A[3], "No threat in the system" } end
        return list
    end,
    bodyInfo = function(view, entry)
        if entry.kind == "battle" then return MapBattles.moreLines(entry) end
        local pic = picture(view)
        if CommandMarks.isAsset(entry) then
            local danger = pic.risk[entry]
            local aimed = 0
            for _, h in ipairs(pic.hostiles) do
                if h.target == entry then aimed = aimed + 1 end
            end
            return {
                { "Danger", danger and string.format("%d %%", math.floor(math.min(danger, 1) * 100 + 0.5)) or "none", color = danger and WAR or A },
                aimed > 0 and { "Under attack by", string.format("%d %s", aimed, aimed == 1 and "ship" or "ships"), color = WAR } or nil,
            }
        end
        for _, h in ipairs(pic.hostiles) do
            if h.entry == entry then
                local ScaleConfig = require("Config.Gen.UniverseScaleConfig")
                return {
                    { "Weapon reach", h.reach > 0 and ScaleConfig:formatDistance(h.reach) or "unarmed", color = HOSTILE },
                    h.target and { "Fighting", h.target.label or "?", color = CommandMarks.isAsset(h.target) and WAR or nil } or nil,
                }
            end
        end
        for _, f in ipairs(pic.fronts) do
            if f.entry == entry then
                return { { "War front", string.format("%d waves so far", f.front.waves or 0), color = WAR } }
            end
        end
        return nil
    end,
}
