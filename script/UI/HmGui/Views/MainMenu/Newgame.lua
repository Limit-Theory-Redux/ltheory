---@type UIView
local NewgameView = UICore.View {
    name = "Newgame",
    noDarken = true -- the sidebar and the panel carry their own backgrounds
}

---@type UIRouter
local UIRouter = require("UI.HmGui.UICore.UIRouter")
local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local Scenarios = require("Config.Scenarios")
local Custom = require("Config.Scenarios.Custom")
local Hulls = require("Shared.Registries.Hulls")
local TextEntry = require("UI.HmGui.Components.TextEntry")
local MenuDropdown = require("UI.HmGui.Components.MainMenu.MenuWidgets.Dropdown")
local ShipNames = require("Shared.Generation.ShipNames")
---@type RNG
local rng = RNG.FromTime()

-- THE MODE: 1 Sandbox, 2 Custom. The Custom settings show only under Custom,
-- and stay as picked while the menu is open.
local SANDBOX, CUSTOM = 1, 2
local mode = SANDBOX
local custom = Custom.normalize(nil)

local function isCustom()
    return mode == CUSTOM
end

---A name, marked when it is the Sandbox's own choice.
---@param name string
---@param isDefault boolean
---@return string
local function marked(name, isDefault)
    return isDefault and (name .. " (Default)") or name
end

---The names of an option list, for a dropdown, the default marked.
---@param options { name: string }[]|string[]
---@param default integer the default's index
---@return string[]
local function namesOf(options, default)
    ---@type string[]
    local names = {}
    for i, option in ipairs(options) do
        names[i] = marked(type(option) == "string" and option or option.name, i == default)
    end
    return names
end

---Hostility levels 0..n as dropdown entries 1..n+1.
---@return string[]
local function levelNames()
    ---@type string[]
    local names = {}
    local levels = Config.game.hostility.levels --[[@as table<integer, { name: string, description?: string }>]]
    local level = 0
    while levels[level] do
        names[level + 1] = marked(levels[level].name, level == Custom.defaults.homeLevel)
        level = level + 1
    end
    return names
end

---The picked hull's class and description.
---@return string
local function shipDescription()
    local hull = Hulls:getByName(Custom.hulls[custom.hull])
    return hull and string.format("Class %s. %s", hull.class, hull.description) or ""
end

---A number with thousands separators (12,500).
---@param n number
---@return string
local function grouped(n)
    local text = tostring(math.floor(n + 0.5))
    local out = text:reverse():gsub("(%d%d%d)", "%1,"):reverse()
    return (out:gsub("^,", ""))
end

-- 2^64 - 1, the largest seed
local MAX_SEED = 18446744073709551615ULL

---The seed as the player sees it: digits, without LuaJIT's `ULL` suffix.
---@param seed GameSeed
---@return string
local function seedToText(seed)
    return (tostring(seed):gsub("U?LL$", ""))
end

---The seed a text stands for. A whole number from 0 to 2^64 - 1 is used as it is;
---any other text (a word, a longer number) is hashed, so it works as a seed too.
---Empty text gives nil: a random seed.
---@param text string
---@return GameSeed|nil
local function textToSeed(text)
    text = text:match("^%s*(.-)%s*$")
    if text == "" then
        return nil
    end
    if text:match("^%d+$") then
        local seed = 0ULL --[[@as integer]]
        for i = 1, #text do
            local digit = (text:byte(i) or 48) - 48
            if seed > (MAX_SEED - digit) / 10ULL then
                return Hash.FNVStr64(text) -- larger than 2^64 - 1
            end
            seed = seed * 10ULL + digit
        end
        return seed
    end
    return Hash.FNVStr64(text)
end

-- THE SEED FIELD
local FIELD_W, FIELD_H = 340, 40
-- The panel, and Back and Start along its foot
local PANEL_W, PANEL_H = 1508, 1018
local DESC_PAD = 48
local DESC_W = PANEL_W - 665 - DESC_PAD
local BUTTON_W, BUTTON_GAP = 200, 24

-- What the two fields hold (TextEntry keeps the boxes)
local seedText, pilotName = "", ""

---@type TextEntryOptions
local FIELD_STYLE = {
    width = FIELD_W - 20,
    size = 24,
    family = MenuStyle.font.regular,
    color = MenuStyle.color.fieldText,
    selection = MenuStyle.color.selection,
}

local function rollSeed()
    seedText = seedToText(rng:get64())
end

local function clearNewGameProblem()
    if Meridian then
        Meridian.newGameProblem = nil
    end
end

local function rollName()
    pilotName = ShipNames.pilot(rng)
    clearNewGameProblem()
end

-- A name to start with, unless the player gave one, and
-- a new random seed each time the view opens, so the player can see (and note
-- down or share) the seed of the game they start.
function NewgameView:onInput() end
function NewgameView:onUpdate(_dt) end
function NewgameView:onViewOpen(_isPageOpen)
    MenuDropdown.closeAll()
    clearNewGameProblem()
    if not pilotName:find("%S") then rollName() end
    rollSeed()
end
function NewgameView:onViewClose(_isPageClose)
    TextEntry.blur()
    MenuDropdown.closeAll()
    clearNewGameProblem()
end

local function switchToMainScreen()
    UIRouter:getCurrentPage():setView("Main")
end

function NewgameView:onBack()
    switchToMainScreen()
end

local function startNewGame()
    local seed = textToSeed(seedText) or rng:get64()

    -- Route through the app state's scene builder (UniverseManager +
    -- Rulesets + SolarSystemVisualizer) via the seam the state exposes
    -- in onInit (GameState.startGame).
    if GameState.startGame then
        GameState.startGame(seed, isCustom() and Scenarios.find("Custom", custom) or Scenarios.default,
            pilotName)
    end
end

---A text field at a row of the panel.
---@param y number
---@param id string
---@param getText fun(): string
---@param setText fun(t: string)
---@param placeholder string|nil
---@return MenuWidget
local function field(y, id, getText, setText, placeholder)
    local focused = false
    local hoverText = false
    return UIComponent.MenuRaw {
        x = 305, y = y, w = FIELD_W, h = FIELD_H,
        fn = function(_ctx)
            local C = MenuStyle.color
            local hover = Gui:isMouseOver(FocusType.Mouse) or hoverText
            Gui:setBackgroundColor(hover and C.fieldHover or C.field)
            Gui:setBorderWidth(2)
            Gui:setBorderColor(focused and C.fieldFocus or C.fieldBorder)
            Gui:beginStackContainer()
            Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
            Gui:setMarginEx(10, 0, 0, 0)
            TextEntry.text(id, getText(), FIELD_STYLE, setText):render()
            focused = Gui:hasFocus()
            hoverText = Gui:isMouseOver(FocusType.Mouse)
            Gui:endContainer()
            -- Draw placeholder after TextEntry (always a widget) so sibling order stays stable
            if placeholder then
                Gui:text(getText() == "" and placeholder or "", MenuStyle.fontOf("regular", FIELD_STYLE.size or 24), C.dim)
                Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
                Gui:setMarginEx(11, 0, 0, 0)
            end
        end
    }
end

NewgameView:addContent(UIComponent.MenuScreen {
    contents = {
        UIComponent.MenuSidebar {
            contents = {
                UIComponent.MenuLabel { x = 0, y = 88, w = MenuStyle.SIDEBAR_WIDTH, h = 70, size = 54, align = "center", text = "NEW GAME", color = MenuStyle.color.text },
                UIComponent.MenuMainNav { selected = 2 },
                UIComponent.MenuVersion(),
            }
        },
        UIComponent.MenuPanel {
            x = 432, y = 52, w = PANEL_W, h = PANEL_H,
            contents = {
                UIComponent.MenuLabel { x = 100, y = 128, h = 40, text = "Pilot Name" },
                field(128, "newgame:name",
                    function() return pilotName end,
                    function(t)
                        pilotName = t
                        clearNewGameProblem()
                    end,
                    "Enter pilot name"),
                UIComponent.MenuButton {
                    x = 665, y = 127, w = 150, h = 42, size = 26, uppercase = false, title = "New Name",
                    toolTip = "Picks another name.\nYou can also type your own.",
                    callback = rollName
                },
                UIComponent.MenuLabel { x = 100, y = 202, h = 40, text = "Mode" },
                UIComponent.MenuSegmented {
                    x = 305, y = 200, w = 510,
                    choices = { "Sandbox", "Custom" },
                    toolTip = "Sandbox: the standard start.\nCustom: pick your home system, the galaxy, its danger and your start.",
                    getIndex = function() return mode end,
                    setIndex = function(index)
                        MenuDropdown.closeAll()
                        mode = index
                    end
                },
                UIComponent.MenuLabel {
                    x = 305, y = 248, w = PANEL_W - 305 - DESC_PAD, h = 48, size = 19, font = "regular", wrap = true,
                    color = MenuStyle.color.dim,
                    text = function()
                        return isCustom() and "Pick your home system, the galaxy, its danger and your start below."
                            or Scenarios.default.description or ""
                    end
                },
                UIComponent.MenuLabel { x = 100, y = 308, h = 40, text = "Universe Seed" },
                field(308, "newgame:seed",
                    function() return seedText end,
                    function(t) seedText = t end),
                UIComponent.MenuButton {
                    x = 665, y = 307, w = 150, h = 42, size = 26, uppercase = false, title = "New Seed",
                    toolTip = "Picks a new random seed.\nYou can also type a number, or any text.",
                    callback = rollSeed
                },
                -- Back and Start, centred along the panel's foot; above them,
                -- why Start cannot (all five pilots taken: Meridian:requestNewGame)
                UIComponent.MenuLabel { x = (PANEL_W - 600) / 2, y = PANEL_H - 140, w = 600, h = 40, size = 17,
                    font = "regular", align = "center",
                    text = function() return Meridian and Meridian.newGameProblem or "" end,
                    color = MenuStyle.color.error },
                UIComponent.MenuButton {
                    x = PANEL_W / 2 - BUTTON_W - BUTTON_GAP / 2, y = PANEL_H - 92, w = BUTTON_W, h = 52,
                    title = "Back", callback = switchToMainScreen,
                },
                UIComponent.MenuButton {
                    x = PANEL_W / 2 + BUTTON_GAP / 2, y = PANEL_H - 92, w = BUTTON_W, h = 52,
                    title = "Start", style = "go",
                    toolTip = "Starts the game with the universe seed.",
                    callback = startNewGame
                },
                UIComponent.MenuGroup {
                    visible = isCustom,
                    contents = {
                        UIComponent.MenuLabel { x = 100, y = 388, h = 30, size = 22, color = MenuStyle.color.dim, text = "UNIVERSE" },
                        UIComponent.MenuLabel { x = 100, y = 428, h = 40, text = "Home System" },
                        UIComponent.MenuDropdown {
                            x = 305, y = 428, w = FIELD_W,
                            toolTip = "The star system you start in. The others are picked from the seed.",
                            selections = namesOf(Custom.systems, Custom.defaults.system),
                            getIndex = function() return custom.system end,
                            setIndex = function(index) custom.system = index end
                        },
                        UIComponent.MenuLabel {
                            x = 665, y = 424, w = DESC_W, h = 48, size = 19, font = "regular", wrap = true,
                            color = MenuStyle.color.dim,
                            text = function() return Custom.systems[custom.system].description end
                        },
                        UIComponent.MenuLabel { x = 100, y = 484, h = 40, text = "Galaxy Size" },
                        UIComponent.MenuDropdown {
                            x = 305, y = 484, w = FIELD_W,
                            toolTip = "How many star systems the gates link.",
                            selections = namesOf(Custom.galaxySizes, Custom.defaults.galaxy),
                            getIndex = function() return custom.galaxy end,
                            setIndex = function(index) custom.galaxy = index end
                        },
                        UIComponent.MenuLabel {
                            x = 665, y = 480, w = DESC_W, h = 48, size = 19, font = "regular", wrap = true,
                            color = MenuStyle.color.dim,
                            text = function() return Custom.galaxySizes[custom.galaxy].description end
                        },
                        UIComponent.MenuLabel { x = 100, y = 540, h = 40, text = "Pirates" },
                        UIComponent.MenuDropdown {
                            x = 305, y = 540, w = FIELD_W,
                            toolTip = "How many pirate ships every system has.",
                            selections = namesOf(Custom.pirateActivity, Custom.defaults.pirates),
                            getIndex = function() return custom.pirates end,
                            setIndex = function(index) custom.pirates = index end
                        },
                        UIComponent.MenuLabel {
                            x = 665, y = 536, w = DESC_W, h = 48, size = 19, font = "regular", wrap = true,
                            color = MenuStyle.color.dim,
                            text = function() return Custom.pirateActivity[custom.pirates].description end
                        },
                        UIComponent.MenuLabel { x = 100, y = 596, h = 40, text = "Home Danger" },
                        UIComponent.MenuDropdown {
                            x = 305, y = 596, w = FIELD_W,
                            toolTip = "How dangerous your home system is. The rest of the galaxy\nfollows who holds each system.",
                            selections = levelNames,
                            getIndex = function() return custom.homeLevel + 1 end,
                            setIndex = function(index) custom.homeLevel = index - 1 end
                        },
                        UIComponent.MenuLabel {
                            x = 665, y = 592, w = DESC_W, h = 48, size = 19, font = "regular", wrap = true,
                            color = MenuStyle.color.dim,
                            text = function()
                                local levels = Config.game.hostility.levels --[[@as table<integer, { name: string, description?: string }>]]
                                local level = levels[custom.homeLevel]
                                return level and level.description or ""
                            end
                        },
                        UIComponent.MenuLabel { x = 100, y = 664, h = 30, size = 22, color = MenuStyle.color.dim, text = "START" },
                        UIComponent.MenuLabel { x = 100, y = 704, h = 40, text = "Ship" },
                        UIComponent.MenuDropdown {
                            x = 305, y = 704, w = FIELD_W,
                            toolTip = "The hull you start in, with one gun and a mining laser.",
                            selections = namesOf(Custom.hulls, Custom.defaults.hull),
                            getIndex = function() return custom.hull end,
                            setIndex = function(index) custom.hull = index end
                        },
                        UIComponent.MenuLabel {
                            x = 665, y = 700, w = DESC_W, h = 48, size = 19, font = "regular", wrap = true,
                            color = MenuStyle.color.dim,
                            text = shipDescription
                        },
                        UIComponent.MenuSlider {
                            x = 100, y = 768, label = "Credits",
                            toolTip = "The credits you start with (500 by default).",
                            min = Custom.credits.min, max = Custom.credits.max, increment = Custom.credits.step,
                            format = function(v) return grouped(v) .. " cr" end,
                            get = function() return custom.credits end,
                            set = function(v) custom.credits = v end
                        },
                    }
                },
            }
        },
    }
})

return NewgameView
