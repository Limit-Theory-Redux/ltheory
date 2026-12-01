---@type UIView
local NewgameView = UICore.View {
    name = "Newgame",
    noDarken = true -- the sidebar and the panel carry their own backgrounds
}

---@type UIRouter
local UIRouter = require("UI.HmGui.UICore.UIRouter")
local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local Scenarios = require("Config.Scenarios")
local GalaxySettings = require("Config.Gen.Rulesets.Galaxy.GalaxySettings")
---@type RandomNumberGenerator
local rng = RNG.FromTime()

-- Known seeds for testing, picked in the Test Seed dropdown (which then
-- overrides the Universe Seed field). TODO: replace with a proper list.
local testSeeds = {
    { "Test Seed 1",                                      11487961515238620437ULL },
    { "Test Seed 2",                                      6934033808124312024ULL },
    { "Test Seed 3",                                      8616071071418665380ULL },
    { "Test Seed 4",                                      17682038400513250095ULL },
    { "KEEP black",                                       5022463494542550306ULL },  -- good for testing dynamic lighting
    { "KEEP red",                                         5012768293123392491ULL },
    { "KEEP blue and milky white",                        4933876146649964811ULL },
    { "MAYBE orange-ish",                                 2008422628673393673ULL },
    { "KEEP gold-yellow",                                 5712598467986491931ULL },
    { "KEEP milky-white and light blue",                  8272263000674654607ULL },  -- really pretty
    { "KEEP bluish-green with a bright gold star",        14169804077813660835ULL },
    { "KEEP violet",                                      9806676695553338612ULL },
    { "KEEP blue",                                        14600758714913275339ULL },
    { "KEEP bright green",                                11589761683708427350ULL },
    { "KEEP blue-red-orange",                             3432712644463072838ULL },
    { "MAYBE 'Hubble palette'",                           10630444862697458122ULL },
    { "KEEP even bluish-white with a bright yellow star", 5199604093543988311ULL },
    { "KEEP completely dark with one small blue star",    9471911754066691691ULL },
    { "looks pretty cool",                                15887563511063255006ULL },
    { "looks pretty cool too",                            976665863517979971ULL },
}

local scenarioNames = {}
for i, scenario in ipairs(Scenarios) do scenarioNames[i] = scenario.name end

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
local scenarioIndex = 1 -- in Scenarios (Config/Scenarios); 1 = the default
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
                font = { size = 15, family = "Unageo" },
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
function NewgameView:onUpdate(dt) end
function NewgameView:onViewOpen(isPageOpen) rollSeed() end
function NewgameView:onViewClose(isPageClose) end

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
        GameState.startGame(seed, Scenarios[scenarioIndex])
    end
end

---Whether the scenario picked plays in a generated galaxy.
local function galaxyScenario()
    return Scenarios[scenarioIndex].galaxy ~= nil
end

---The names of a galaxy setting's choices, as `label` writes them.
local function settingNames(list, label)
    local names = {}
    for i, entry in ipairs(list) do names[i] = label(entry) end
    return names
end

---The index of the galaxy setting's current choice.
local function settingIndex(list, key)
    for i, entry in ipairs(list) do
        if entry.name == GameState.gen.galaxy[key] then return i end
    end
    return 1
end

local seedField = UIComponent.MenuRaw {
    x = 305, y = 236, w = FIELD_W, h = FIELD_H,
    fn = function(ctx)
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
                UIComponent.MenuMainNav { selected = 1 },
                UIComponent.MenuButton { x = 17, y = 996, w = 140, h = 44, title = "Back", callback = switchToMainScreen },
                UIComponent.MenuButton {
                    x = 178, y = 996, w = 140, h = 44, title = "Start", style = "go",
                    toolTip = "Starts the scenario with the universe seed (or the test seed).",
                    callback = startNewGame
                },
            }
        },
        UIComponent.MenuPanel {
            x = 432, y = 52, w = 1508, h = 1018,
            contents = {
                UIComponent.MenuLabel { x = 100, y = 130, h = 40, text = "Scenario" },
                UIComponent.MenuDropdown {
                    x = 305, y = 130, w = 510,
                    toolTip = "How the game starts: the star system, and test setups.",
                    selections = scenarioNames,
                    getIndex = function() return scenarioIndex end,
                    setIndex = function(index) scenarioIndex = index end
                },
                UIComponent.MenuLabel {
                    x = 305, y = 174, h = 30, size = 19, font = "regular", color = MenuStyle.color.dim,
                    text = function() return Scenarios[scenarioIndex].description or "" end
                },
                UIComponent.MenuLabel { x = 100, y = 236, h = 40, text = "Universe Seed" },
                seedField,
                UIComponent.MenuButton {
                    x = 665, y = 235, w = 150, h = 42, size = 26, uppercase = false, title = "New Seed",
                    enabled = function() return not usingTestSeed() end,
                    toolTip = "Picks a new random seed.\nYou can also type a number, or any text.",
                    callback = rollSeed
                },
                UIComponent.MenuLabel { x = 100, y = 298, h = 40, text = "Test Seed" },
                UIComponent.MenuDropdown {
                    x = 305, y = 298, w = FIELD_W,
                    toolTip = "Known seeds for testing. A test seed replaces the Universe Seed.",
                    selections = testSeedNames,
                    getIndex = function() return testSeedIndex end,
                    setIndex = setTestSeed
                },
                UIComponent.MenuLabel {
                    x = 305, y = 342, h = 30, size = 19, font = "regular", color = MenuStyle.color.dim,
                    text = "Starts with this test seed. Pick None to use your own.",
                    visible = usingTestSeed
                },
                UIComponent.MenuLabel { x = 100, y = 400, h = 40, text = "Economy" },
                UIComponent.MenuDropdown {
                    x = 305, y = 400, w = FIELD_W,
                    toolTip = "How much of the star system's economy spawns: its factions' stations,\ntraders, miners, security and pirates. Off spawns none.",
                    selections = (function()
                        local names = {}
                        for i, density in ipairs(Config.gen.economyDensities) do names[i] = density.name end
                        return names
                    end)(),
                    getIndex = function()
                        for i, density in ipairs(Config.gen.economyDensities) do
                            if density.value == GameState.gen.economyDensity then return i end
                        end
                        return 1
                    end,
                    setIndex = function(index) GameState.gen.economyDensity = Config.gen.economyDensities[index].value end
                },
                -- The deep simulation of crews (Config.game.people), each part on its own.
                UIComponent.MenuLabel { x = 100, y = 520, h = 40, text = "Crew Needs" },
                UIComponent.MenuCheckbox {
                    x = 305, y = 520,
                    toolTip = "Crews eat rations, and stations keep a larder of them for visiting crews.",
                    get = function() return Config.game.people.provisions end,
                    set = function(on) Config.game.people.provisions = on end
                },
                UIComponent.MenuLabel { x = 360, y = 520, h = 40, size = 22, font = "regular", text = "Provisions" },
                UIComponent.MenuCheckbox {
                    x = 540, y = 520,
                    toolTip = "What happens to people moves their morale and opinions of others, and they remember it.",
                    get = function() return Config.game.people.morale end,
                    set = function(on) Config.game.people.morale = on end
                },
                UIComponent.MenuLabel { x = 595, y = 520, h = 40, size = 22, font = "regular", text = "Morale" },
                UIComponent.MenuCheckbox {
                    x = 740, y = 520,
                    toolTip = "Crews are paid a share of what their ship earns, and spend it at settlements.",
                    get = function() return Config.game.people.wages end,
                    set = function(on) Config.game.people.wages = on end
                },
                UIComponent.MenuLabel { x = 795, y = 520, h = 40, size = 22, font = "regular", text = "Wages" },
                UIComponent.MenuLabel {
                    x = 305, y = 566, h = 30, size = 19, font = "regular", color = MenuStyle.color.dim,
                    text = "Deep crew simulation, each part on its own (all off by default)."
                },
                -- The galaxy of a galaxy scenario (`GalaxySettings`).
                UIComponent.MenuLabel { x = 100, y = 630, h = 40, text = "Galaxy" },
                UIComponent.MenuDropdown {
                    x = 305, y = 630, w = FIELD_W,
                    toolTip = "How many star systems the galaxy has (galaxy scenarios).",
                    enabled = galaxyScenario,
                    selections = settingNames(GalaxySettings.sizes, function(e)
                        return e.min == e.max and e.name or string.format("%s (%d-%d)", e.name, e.min, e.max)
                    end),
                    getIndex = function() return settingIndex(GalaxySettings.sizes, "size") end,
                    setIndex = function(index) GameState.gen.galaxy.size = GalaxySettings.sizes[index].name end
                },
                UIComponent.MenuDropdown {
                    x = 665, y = 630, w = 150,
                    toolTip = "Flat (2D), or with height: systems above and below the plane, linked in 3D.",
                    enabled = galaxyScenario,
                    selections = { "2D", "3D" },
                    getIndex = function() return GameState.gen.galaxy.dimensions == 3 and 2 or 1 end,
                    setIndex = function(index) GameState.gen.galaxy.dimensions = index == 2 and 3 or 2 end
                },
                UIComponent.MenuDropdown {
                    x = 305, y = 686, w = FIELD_W,
                    toolTip = "How many jump links the star systems have, and how many dead ends.",
                    enabled = galaxyScenario,
                    selections = settingNames(GalaxySettings.connections, function(e) return e.name .. " links" end),
                    getIndex = function() return settingIndex(GalaxySettings.connections, "connection") end,
                    setIndex = function(index) GameState.gen.galaxy.connection = GalaxySettings.connections[index].name end
                },
                UIComponent.MenuCheckbox {
                    x = 665, y = 686,
                    toolTip = "Rare long links between distant parts of the galaxy.",
                    get = function() return GameState.gen.galaxy.wildLinks end,
                    set = function(on) GameState.gen.galaxy.wildLinks = on end
                },
                UIComponent.MenuLabel { x = 720, y = 686, h = 40, size = 22, font = "regular", text = "Wild links" },
                UIComponent.MenuDropdown {
                    x = 305, y = 742, w = FIELD_W,
                    toolTip = "How the galaxy groups into clusters: Low makes few large ones, High many small ones.",
                    enabled = galaxyScenario,
                    selections = settingNames(GalaxySettings.clusterings, function(e) return e.name .. " clustering" end),
                    getIndex = function() return settingIndex(GalaxySettings.clusterings, "clustering") end,
                    setIndex = function(index) GameState.gen.galaxy.clustering = GalaxySettings.clusterings[index].name end
                },
                UIComponent.MenuLabel {
                    x = 305, y = 788, h = 30, size = 19, font = "regular", color = MenuStyle.color.dim,
                    text = "For the Galaxy scenario.",
                    visible = function() return not galaxyScenario() end
                },
                -- The slider draws its own label above its bar: the row's label sits in the label column
                -- instead, and the bar in the control column.
                UIComponent.MenuLabel { x = 100, y = 460, h = 40, text = "Nebula" },
                UIComponent.MenuSlider {
                    x = 305, y = 424, label = "",
                    toolTip = "How bright the background nebula is: 1 low, 10 high.",
                    min = 1, max = 10, increment = 1,
                    format = function(v) return string.format("%d", math.floor(v + 0.5)) end,
                    get = function() return GameState.gen.nebulaBrightnessScale end,
                    set = function(v) GameState.gen.nebulaBrightnessScale = v end
                },
            }
        },
    }
})

return NewgameView
