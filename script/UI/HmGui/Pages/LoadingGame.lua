---@type UIPage
local LoadingGame = UICore.Page {
    name = "Loading_Game"
}

---@type ResponsiveSize
local ResponsiveSize = require("Types.ResponsiveSize")
local SaveGame = require("Core.Save.SaveGame")
local GalaxyMap = require("UI.GalaxyMap")
local GalaxyGraph = require("Shared.Galaxy.GalaxyGraph")
local DrawEx = require("UI.DrawEx")

-- The screen while a save loads (`LimitTheoryRedux:loadGame`). Behind it, the save's own galaxy
-- turns slowly, each system in the colour of the faction its history left holding it (as the
-- history's timelapse colours them), the player's system ringed; over it, the save's name, where
-- and how long it was played, and how far the load is. The load builds the world over frames, so
-- this screen keeps drawing, and the galaxy keeps turning, the whole time.

local SPACE = Color(0.018, 0.024, 0.042, 1.0)
local UNHELD = { 0.42, 0.46, 0.56 }
-- Radians a second the galaxy turns.
local TURN = 0.05

---The load under way, or nil.
---@return SaveJob|nil
local function job()
    return SaveGame.loading
end

---What the backdrop draws, from a save that was read: its galaxy, the player's system, and who
---holds each system at the end of its history. Nil without a galaxy.
---@param save LoadedSave
---@return table|nil
function LoadingGame.backdropOf(save)
    local galaxy = save.sections.galaxy
    if not galaxy or rawtype(galaxy.data) ~= "table" then return nil end
    local ok, graph = pcall(GalaxyGraph.fromData, galaxy.data)
    if not ok then return nil end
    local game = save.sections.game and save.sections.game.data or {}
    local history = save.sections.history and save.sections.history.data
    local owners = {}
    local systems = history and history.model and history.model.systems
    for i, s in ipairs(rawtype(systems) == "table" and systems or {}) do owners[s.id or i] = s.owner end
    return { map = GalaxyMap(graph), system = game.galaxySystem or graph.start, owners = owners, started = os.clock() }
end

---Draws the backdrop of the load under way (immediate mode, under the page's own widgets).
---@param w number
---@param h number
function LoadingGame.drawBackdrop(w, h)
    DrawEx.SimpleRect(0, 0, w, h, SPACE)
    local j = job()
    local backdrop = j and j.backdrop
    if not backdrop then return end
    local factionColor = require("UI.HistoryTimelapse").factionColor
    local t = os.clock() - backdrop.started
    local owners = backdrop.owners
    backdrop.map:draw(w * 0.08, h * 0.02, w * 0.84, h * 0.78, {
        yaw = t * TURN,
        tilt = math.rad(58),
        tiltFlat = true,
        fixedFit = true,
        highlight = backdrop.system,
        color = function(s)
            local owner = owners[s.id]
            if owner and owner ~= 0 then return factionColor(owner) end
            return UNHELD[1], UNHELD[2], UNHELD[3]
        end,
        linkColor = function() return 0.35, 0.45, 0.65, 0.18 end,
    })
end

function LoadingGame:onInput() end
function LoadingGame:onUpdate(dt) end
function LoadingGame:onPageOpen()
    GameState:SetState(Enums.GameStates.LoadingScreen)
end
function LoadingGame:onPageClose() end

local function percent()
    local j = job()
    return j and math.floor(j.fraction * 100 + 0.5) or 0
end

local function playTime(seconds)
    seconds = math.floor(seconds or 0)
    return format("%d:%02d played", math.floor(seconds / 3600), math.floor(seconds / 60) % 60)
end

LoadingGame:addContent(UIComponent.Container {
    align = { AlignHorizontal.Stretch, AlignVertical.Stretch },
    childrenAlign = { AlignHorizontal.Center, AlignVertical.Bottom },
    layoutType = GuiLayoutType.Vertical,
    padding = { 0, 70 },
    contents = {
        UIComponent.Text {
            text = "LOADING",
            font = "Unageo-Medium",
            size = 15,
            color = Color(0.51, 0.92, 1.0, 0.9),
        },
        UIComponent.Text {
            text = function()
                local j = job()
                return j and j.name or ""
            end,
            font = "Unageo-Semibold",
            size = 40,
            color = Color(0.94, 0.96, 1.0, 1.0),
            outline = true,
        },
        UIComponent.Text {
            text = function()
                local j = job()
                local info = j and j.info
                if not info then return "" end
                local parts = {}
                if info.system then parts[#parts + 1] = info.system end
                if info.playTime then parts[#parts + 1] = playTime(info.playTime) end
                if info.credits then parts[#parts + 1] = format("%d credits", math.floor(info.credits)) end
                return table.concat(parts, "   ·   ")
            end,
            font = "Unageo-Regular",
            size = 18,
            color = Color(0.72, 0.78, 0.88, 1.0),
        },
        UIComponent.ProgressBar {
            size = ResponsiveSize(640, 6, true),
            margin = { 0, 22 },
            padding = { 0, 0 },
            align = { AlignHorizontal.Center, AlignVertical.Center },
            minValue = 0,
            maxValue = 100,
            currentValue = percent,
            borderWidth = 0,
            borderColor = Color(0, 0, 0, 0),
            -- No figure inside so thin a bar: the line under it says how far the load is.
            color = {
                text = Color(0, 0, 0, 0),
                background = Color(0.51, 0.92, 1.0, 1.0),
                highlight = Color(0.51, 0.92, 1.0, 1.0),
            },
        },
        UIComponent.Text {
            text = function()
                local j = job()
                return j and format("%s   %d%%", j.label, percent()) or ""
            end,
            font = "Unageo-Regular",
            size = 16,
            color = Color(0.82, 0.86, 0.94, 1.0),
        },
    },
})

return LoadingGame
