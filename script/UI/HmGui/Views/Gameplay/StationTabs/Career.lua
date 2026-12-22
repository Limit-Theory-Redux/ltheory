local S = require("UI.HmGui.Views.Gameplay.StationTabs.Shared")
local E = require("UI.HmGui.Styles.EdgeStyle")
local ProfessionTracks = require("Modules.Progression.ProfessionTracks")
local StationFrame = S.StationFrame
local C, F = StationFrame.C, StationFrame.F
local px, txt = StationFrame.px, StationFrame.txt

---@param _station Entity
---@param W number
---@param H number
local function careerTab(_station, W, H)
    local tracks = ProfessionTracks:all()
    -- The player's two names after the professions: renown and infamy
    for _, row in ipairs(require("Modules.NPC.Ladder").careerRows()) do tracks[#tracks + 1] = row end
    StationFrame.panel(W, H)
    StationFrame.titleBar("CAREER", "Bonuses from mining, salvaging, industry, combat and exploration")

    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setPadding(px(24), px(18))
    Gui:setSpacing(px(14))

    local barW = math.floor(W - 96)
    for _, t in ipairs(tracks) do
        local col = Color.from(t.color, 1.0)
        Gui:beginVerticalContainer()
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
        Gui:setPadding(px(16), px(12))
        Gui:setSpacing(px(6))

        -- Header row: Track name + Rank title | XP progress
        Gui:beginHorizontalContainer()
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Center)
        txt(string.format("%s  —  %s (Rank %d/%d)", t.name:upper(), t.title, t.rank, t.maxRank), F.HEAD, 16, col)
        Gui:beginHorizontalContainer()
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
        local unit = t.unit or "XP"
        local xpText = t.nextXp and string.format("%d / %d %s", t.xp, t.nextXp, unit)
            or string.format("%d %s (MAX)", t.xp, unit)
        txt(xpText, F.MONO, 14, C.DIM)
        Gui:endContainer()
        Gui:endContainer()

        -- XP progress bar
        local frac = t.nextXp and math.min(1, t.xp / math.max(1, t.nextXp)) or 1
        local fillW = math.max(2, math.floor(barW * frac + 0.5))
        Gui:beginStackContainer()
        Gui:setFixedSize(px(barW), px(8))
        Gui:setBackgroundColor(E.alpha(E.color.panel, 0.95))
        Gui:beginStackContainer()
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Stretch)
        Gui:setFixedSize(px(fillW), px(8))
        Gui:setBackgroundColor(col)
        Gui:endContainer()
        Gui:endContainer()

        -- Perk & description
        Gui:beginHorizontalContainer()
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Center)
        txt("Perk: " .. t.perk, F.BODY, 13, C.TEXT)
        Gui:beginHorizontalContainer()
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
        txt(t.description, F.BODY, 12, C.DIM)
        Gui:endContainer()
        Gui:endContainer()

        Gui:endContainer()
    end

    Gui:endContainer()
    StationFrame.endPanel()
end

return careerTab
