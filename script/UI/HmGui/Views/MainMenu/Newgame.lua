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
---@type RNG
local rng = RNG.FromTime()

-- Known seeds for testing, picked in the Test Seed dropdown (which then
-- overrides the Universe Seed field). TODO: replace with a proper list.
local testSeeds = {
    { "Preset 1",                                      11487961515238620437ULL },
    { "Preset 2",                                      6934033808124312024ULL },
    { "Preset 3",                                      8616071071418665380ULL },
    { "Preset 4",                                      17682038400513250095ULL },
    { "Black",                                       5022463494542550306ULL },  -- good for testing dynamic lighting
    { "Red",                                         5012768293123392491ULL },
    { "Blue and milky white",                        4933876146649964811ULL },
    { "Orange",                                 2008422628673393673ULL },
    { "Gold-yellow",                                 5712598467986491931ULL },
    { "Milky white and light blue",                  8272263000674654607ULL },  -- really pretty
    { "Bluish green, bright gold star",        14169804077813660835ULL },
    { "Violet",                                      9806676695553338612ULL },
    { "Blue",                                        14600758714913275339ULL },
    { "Bright green",                                11589761683708427350ULL },
    { "Blue, red and orange",                             3432712644463072838ULL },
    { "Hubble palette",                           10630444862697458122ULL },
    { "Bluish white, bright yellow star", 5199604093543988311ULL },
    { "Dark, one small blue star",    9471911754066691691ULL },
    { "Preset 5",                                15887563511063255006ULL },
    { "Preset 6",                            976665863517979971ULL },
}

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
    local names = {}
    for i, option in ipairs(options) do
        names[i] = marked(type(option) == "string" and option or option.name, i == default)
    end
    return names
end

---Hostility levels 0..n as dropdown entries 1..n+1.
---@return string[]
local function levelNames()
    local names = {}
    local levels = Config.game.hostility.levels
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

local testSeedNames = { "None" }
for _, entry in ipairs(testSeeds) do testSeedNames[#testSeedNames + 1] = entry[1] end

-- 2^64 - 1, the largest seed
local MAX_SEED = 18446744073709551615ULL

---The seed as the player sees it: digits, without LuaJIT's `ULL` suffix.
---@param seed integer
---@return string
local function seedToText(seed)
    return (tostring(seed):gsub("U?LL$", ""))
end

---The seed a text stands for. A whole number from 0 to 2^64 - 1 is used as it is;
---any other text (a word, a longer number) is hashed, so it works as a seed too.
---Empty text gives nil: a random seed.
---@param text string
---@return integer|nil
local function textToSeed(text)
    text = text:match("^%s*(.-)%s*$")
    if text == "" then
        return nil
    end
    if text:match("^%d+$") then
        local seed = 0ULL
        for i = 1, #text do
            local digit = text:byte(i) - 48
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
-- 1 = None: the player's own seed in the field. Otherwise a test seed, which
-- the field shows (dimmed, read-only) instead of the player's text.
local testSeedIndex = 1
local ownSeedText = ""

local FIELD_W, FIELD_H = 340, 40
local seedView -- rebuilt when the field's state changes
local seedViewKey

local function usingTestSeed()
    return testSeedIndex > 1
end

---The text in a TextView. `TextData:text()` gives a C string (`const char *`),
---not a Lua string, so it is copied into one.
---@return string
---@param textView table a text input component
local function textOf(textView)
    return ffi.string(textView.state.textData():text())
end

local function fieldText()
    if usingTestSeed() then
        return seedToText(testSeeds[testSeedIndex - 1][2])
    end
    return ownSeedText
end

---The TextView for the field, made again when needed.
local function getSeedView()
    -- a new TextView (new text data) for every choice: the engine copies new
    -- text data into the field, also into an editable one
    local key = usingTestSeed() and (":test" .. testSeedIndex) or ":own"
    if seedViewKey ~= key then
        if seedView and not usingTestSeed() and seedViewKey and seedViewKey:find(":own") then
            ownSeedText = textOf(seedView) -- keep what the player typed
        end
        seedView = UIComponent.TextView {
            text = fieldText(),
            editable = not usingTestSeed(),
            multiline = false,
            style = {
                font = { size = 24, family = "Unageo" },
                brush = usingTestSeed() and MenuStyle.color.disabled or MenuStyle.color.fieldText,
                selectionBrush = MenuStyle.color.selection,
                cursorBrush = MenuStyle.color.text,
            },
            width = FIELD_W - 20,
            align = { AlignHorizontal.Left, AlignVertical.Center },
            -- with a callback, the TextView copies what is typed into its text data
            callback = function() end,
        }
        seedViewKey = key
    end
    return seedView
end

---The player's own seed text (also while a test seed hides it).
local function getOwnSeedText()
    if seedView and not usingTestSeed() then
        return textOf(seedView)
    end
    return ownSeedText
end

local function setOwnSeedText(text)
    ownSeedText = text
    if seedView and not usingTestSeed() then
        seedView.state.textData():setText(text)
    end
end

local function rollSeed()
    setOwnSeedText(seedToText(rng:get64()))
end

local function setTestSeed(index)
    if not usingTestSeed() then
        ownSeedText = getOwnSeedText()
    end
    testSeedIndex = index
end

-- A new random seed each time the view opens, so the player can see (and note
-- down or share) the seed of the game they start.
function NewgameView:onInput() end
function NewgameView:onUpdate(_dt) end
function NewgameView:onViewOpen(_isPageOpen) rollSeed() end
function NewgameView:onViewClose(_isPageClose) end

local function switchToMainScreen()
    UIRouter:getCurrentPage():setView("Main")
end

local function startNewGame()
    local seed
    if usingTestSeed() then
        seed = testSeeds[testSeedIndex - 1][2]
    else
        seed = textToSeed(getOwnSeedText())
    end
    seed = seed or rng:get64()

    -- Route through the app state's scene builder (UniverseManager +
    -- Rulesets + SolarSystemVisualizer) via the seam the state exposes
    -- in onInit (GameState.startGame).
    if GameState.startGame then
        GameState.startGame(seed, isCustom() and Scenarios.find("Custom", custom) or Scenarios.default)
    end
end

local seedField = UIComponent.MenuRaw {
    x = 305, y = 236, w = FIELD_W, h = FIELD_H,
    fn = function(_ctx)
        local C = MenuStyle.color
        Gui:setBackgroundColor(usingTestSeed() and C.box or C.field)
        Gui:setBorderWidth(2)
        Gui:setBorderColor(C.fieldBorder)
        Gui:beginStackContainer()
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:setMarginEx(10, 0, 0, 0)
        getSeedView():render()
        Gui:endContainer()
    end
}

NewgameView:addContent(UIComponent.MenuScreen {
    contents = {
        UIComponent.MenuSidebar {
            contents = {
                UIComponent.MenuLabel { x = 0, y = 88, w = MenuStyle.SIDEBAR_WIDTH, h = 70, size = 54, align = "center", text = "NEW GAME", color = MenuStyle.color.text },
                UIComponent.MenuMainNav { selected = 2 },
                -- All five pilots taken: Start says so (Meridian:requestNewGame)
                UIComponent.MenuLabel { x = 17, y = 948, w = 300, h = 40, size = 15, font = "regular",
                    text = function() return Meridian and Meridian.newGameProblem or "" end,
                    color = MenuStyle.color.dim },
                UIComponent.MenuButton { x = 17, y = 996, w = 140, h = 44, title = "Back", callback = switchToMainScreen },
                UIComponent.MenuButton {
                    x = 178, y = 996, w = 140, h = 44, title = "Start", style = "go",
                    toolTip = "Starts the game with the universe seed (or the preset).",
                    callback = startNewGame
                },
            }
        },
        UIComponent.MenuPanel {
            x = 432, y = 52, w = 1508, h = 1018,
            contents = {
                UIComponent.MenuLabel { x = 100, y = 130, h = 40, text = "Mode" },
                UIComponent.MenuSegmented {
                    x = 305, y = 128, w = 510,
                    choices = { "Sandbox", "Custom" },
                    toolTip = "Sandbox: the standard start.\nCustom: pick your home system, the galaxy, its danger and your start.",
                    getIndex = function() return mode end,
                    setIndex = function(index) mode = index end
                },
                UIComponent.MenuLabel {
                    x = 305, y = 180, h = 30, size = 19, font = "regular", color = MenuStyle.color.dim,
                    text = function()
                        return isCustom() and "Pick your home system, the galaxy, its danger and your start below."
                            or Scenarios.default.description or ""
                    end
                },
                UIComponent.MenuLabel { x = 100, y = 236, h = 40, text = "Universe Seed" },
                seedField,
                UIComponent.MenuButton {
                    x = 665, y = 235, w = 150, h = 42, size = 26, uppercase = false, title = "New Seed",
                    enabled = function() return not usingTestSeed() end,
                    toolTip = "Picks a new random seed.\nYou can also type a number, or any text.",
                    callback = rollSeed
                },
                UIComponent.MenuLabel { x = 100, y = 298, h = 40, text = "Preset" },
                UIComponent.MenuDropdown {
                    x = 305, y = 298, w = FIELD_W,
                    toolTip = "Seeds picked for how their sky looks (the nebula's colours).\nA preset replaces the Universe Seed.",
                    selections = testSeedNames,
                    getIndex = function() return testSeedIndex end,
                    setIndex = setTestSeed
                },
                UIComponent.MenuLabel {
                    x = 305, y = 342, h = 30, size = 19, font = "regular", color = MenuStyle.color.dim,
                    text = "Starts with this preset. Pick None to use your own seed.",
                    visible = usingTestSeed
                },
                UIComponent.MenuSlider {
                    x = 100, y = 396, label = "Nebula Brightness",
                    toolTip = "How bright the nebulae in the sky are: 1 dim, 10 bright.\nThe look only: it changes nothing in play.",
                    min = 1, max = 10, increment = 1,
                    format = function(v) return string.format("%d", math.floor(v + 0.5)) end,
                    get = function() return GameState.gen.nebulaBrightnessScale end,
                    set = function(v) GameState.gen.nebulaBrightnessScale = v end
                },
                UIComponent.MenuGroup {
                    visible = isCustom,
                    contents = {
                        UIComponent.MenuLabel { x = 100, y = 496, h = 30, size = 22, color = MenuStyle.color.dim, text = "UNIVERSE" },
                        UIComponent.MenuLabel { x = 100, y = 540, h = 40, text = "Home System" },
                        UIComponent.MenuDropdown {
                            x = 305, y = 540, w = FIELD_W,
                            toolTip = "The star system you start in. The others are picked from the seed.",
                            selections = namesOf(Custom.systems, Custom.defaults.system),
                            getIndex = function() return custom.system end,
                            setIndex = function(index) custom.system = index end
                        },
                        UIComponent.MenuLabel {
                            x = 665, y = 538, h = 30, size = 19, font = "regular", color = MenuStyle.color.dim,
                            text = function() return Custom.systems[custom.system].description end
                        },
                        UIComponent.MenuLabel { x = 100, y = 600, h = 40, text = "Galaxy Size" },
                        UIComponent.MenuDropdown {
                            x = 305, y = 600, w = FIELD_W,
                            toolTip = "How many star systems the gates link.",
                            selections = namesOf(Custom.galaxySizes, Custom.defaults.galaxy),
                            getIndex = function() return custom.galaxy end,
                            setIndex = function(index) custom.galaxy = index end
                        },
                        UIComponent.MenuLabel {
                            x = 665, y = 606, h = 30, size = 19, font = "regular", color = MenuStyle.color.dim,
                            text = function() return Custom.galaxySizes[custom.galaxy].description end
                        },
                        UIComponent.MenuLabel { x = 100, y = 660, h = 40, text = "Pirates" },
                        UIComponent.MenuDropdown {
                            x = 305, y = 660, w = FIELD_W,
                            toolTip = "How many pirate ships every system has.",
                            selections = namesOf(Custom.pirateActivity, Custom.defaults.pirates),
                            getIndex = function() return custom.pirates end,
                            setIndex = function(index) custom.pirates = index end
                        },
                        UIComponent.MenuLabel {
                            x = 665, y = 666, h = 30, size = 19, font = "regular", color = MenuStyle.color.dim,
                            text = function() return Custom.pirateActivity[custom.pirates].description end
                        },
                        UIComponent.MenuLabel { x = 100, y = 720, h = 40, text = "Home Danger" },
                        UIComponent.MenuDropdown {
                            x = 305, y = 720, w = FIELD_W,
                            toolTip = "How dangerous your home system is. The rest of the galaxy\nfollows who holds each system.",
                            selections = levelNames,
                            getIndex = function() return custom.homeLevel + 1 end,
                            setIndex = function(index) custom.homeLevel = index - 1 end
                        },
                        UIComponent.MenuLabel {
                            x = 665, y = 726, h = 30, size = 19, font = "regular", color = MenuStyle.color.dim,
                            text = function()
                                local level = Config.game.hostility.levels[custom.homeLevel]
                                return level and level.description or ""
                            end
                        },
                        UIComponent.MenuLabel { x = 100, y = 796, h = 30, size = 22, color = MenuStyle.color.dim, text = "START" },
                        UIComponent.MenuLabel { x = 100, y = 840, h = 40, text = "Ship" },
                        UIComponent.MenuDropdown {
                            x = 305, y = 840, w = FIELD_W,
                            toolTip = "The hull you start in, with one gun and a mining laser.",
                            selections = namesOf(Custom.hulls, Custom.defaults.hull),
                            getIndex = function() return custom.hull end,
                            setIndex = function(index) custom.hull = index end
                        },
                        UIComponent.MenuLabel {
                            x = 665, y = 846, h = 30, size = 19, font = "regular", color = MenuStyle.color.dim,
                            text = shipDescription
                        },
                        UIComponent.MenuSlider {
                            x = 100, y = 904, label = "Credits",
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
