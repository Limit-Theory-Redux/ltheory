---@type UIView
local BackgroundView = UICore.View {
    name = "Background",
    noDarken = true -- idle screensaver: keep the scene clean, no UI dim
}

---@type UIRouter
local UIRouter = require("UI.HmGui.UICore.UIRouter")
local ResponsiveSize = require("Types.ResponsiveSize")
local CursorManager = require("Input.CursorManager")
local E = require("UI.HmGui.Styles.EdgeStyle")
local C = E.color

local lastMousePos = Vec2f(0, 0)
local lastMoved = TimeStamp.Now()
local menuVisible = true

local function distance(x1, y1, x2, y2)
    return math.sqrt((x2 - x1) ^ 2 + (y2 - y1) ^ 2)
end

local minDistance = 50 -- pixel

---@type KeyboardButton[]
local KEYBOARD_BUTTONS = {}
for _, value in pairs(KeyboardButton --[[@as table<string, KeyboardButton>]]) do
    if type(value) == "number" then
        KEYBOARD_BUTTONS[#KEYBOARD_BUTTONS + 1] = value
    end
end

local function switchToMainScreen()
    UIRouter:getCurrentPage():setView("Main")
end

function BackgroundView:onBack()
    switchToMainScreen()
end

function BackgroundView:onInput()
    local kb = Input:keyboard()
    for _, key in ipairs(KEYBOARD_BUTTONS) do
        if kb:isPressed(key) then
            switchToMainScreen()
            return
        end
    end

    local mousePos = Input:mouse():position()

    if distance(mousePos.x, mousePos.y, lastMousePos.x, lastMousePos.y) > minDistance then
        lastMoved = TimeStamp.Now()
        lastMousePos = mousePos
        if not menuVisible then CursorManager:free() end
        menuVisible = true
    end

    -- (through the cursor manager, which owns the cursor's visibility: set
    -- straight on Input, it put it back each frame and the cursor flickered)
    if menuVisible and lastMoved:getElapsed() >= 5 then
        menuVisible = false
        CursorManager:set(false, CursorGrabMode.None)
    end
end

function BackgroundView:onUpdate(_dt) end

function BackgroundView:onViewOpen(_isPageOpen)
    lastMoved = TimeStamp.Now()
end

function BackgroundView:onViewClose(_isPageClose)
    menuVisible = true
    CursorManager:free() -- reset
end

local function getLayoutContainerWidthPercentage() --todo: needs replacement with a more sophisticated layout system
    return GameState.render.resX / 1600 * 170 * 2 / GameState.render.resX
end

local function getRemainingWidthPercentage()
    return 1 - getLayoutContainerWidthPercentage()
end

local function getMenuVisible()
    return menuVisible
end

local function toggleClock()
    GameState.ui.backgroundClockEnabled = not GameState.ui.backgroundClockEnabled
end

local backgroundGrid = UILayout.Grid {
    align = { AlignHorizontal.Stretch, AlignVertical.Stretch },
    padding = { 125, 0 },
    margin = { 0, 0 },
    stackDirection = GuiLayoutType.Horizontal,
    contents = {
        UILayout.Grid {
            visible = getMenuVisible, -- the side panel hides when the mouse rests; the clock stays
            align = { AlignHorizontal.Stretch, AlignVertical.Stretch },
            padding = { 0, 0 },
            margin = { 0, 0 },
            widthInLayout = getLayoutContainerWidthPercentage,
            layoutType = GuiLayoutType.Vertical,
            color = {
                background = E.alpha(C.scrim, 0.30)
            },
            contents = {
                UIComponent.Container {
                    visible = getMenuVisible,
                    align = { AlignHorizontal.Stretch, AlignVertical.Stretch },
                    childrenAlign = { AlignHorizontal.Center, AlignVertical.Center },
                    padding = { 0, 10 },
                    margin = { 0, 0 },
                    layoutType = GuiLayoutType.Vertical,
                    heightInLayout = 2 / 10,

                    contents = {
                        UIComponent.Text {
                            text = "SCREENSAVER",
                            size = 40,
                            font = "RobotoMedium"
                        }
                    }
                },
                UIComponent.Container {
                    visible = getMenuVisible,
                    align = { AlignHorizontal.Stretch, AlignVertical.Top },
                    padding = { 0, 50 },
                    margin = { 0, 0 },
                    layoutType = GuiLayoutType.Vertical,
                    heightInLayout = 7 / 10,

                    contents = {
                        UIComponent.Button_MainMenu {
                            title = "Toggle Clock",
                            size = ResponsiveSize(300, 60, true),
                            font = { name = "RobotoMedium", size = 24 },
                            callback = toggleClock,
                            align = { AlignHorizontal.Center, AlignVertical.Center }
                        },
                        UIComponent.Button_MainMenu {
                            title = "Back to Main Menu",
                            size = ResponsiveSize(300, 60, true),
                            font = { name = "RobotoMedium", size = 24 },
                            callback = switchToMainScreen,
                            align = { AlignHorizontal.Center, AlignVertical.Center }
                        },
                    }
                },
                UIComponent.Container {
                    visible = getMenuVisible,
                    align = { AlignHorizontal.Stretch, AlignVertical.Stretch },
                    childrenAlign = { AlignHorizontal.Center, AlignVertical.Center },
                    padding = { 0, 0 },
                    margin = { 0, 0 },
                    heightInLayout = 1 / 10,
                    layoutType = GuiLayoutType.Vertical,

                    contents = {
                        UIComponent.Text {
                            text = "v" .. tostring(Config.gameVersion),
                            align = { AlignHorizontal.Center, AlignVertical.Center },
                            font = "FiraMono",
                            size = 12
                        }
                    }
                }
            }
        },
        UIComponent.Container {
            align = { AlignHorizontal.Stretch, AlignVertical.Stretch },
            childrenAlign = { AlignHorizontal.Center, AlignVertical.Center },
            padding = { 0, 10 },
            margin = { 0, 0 },
            widthInLayout = getRemainingWidthPercentage,
            layoutType = GuiLayoutType.Vertical,
            contents = {
                UIComponent.Text {
                    visible = function() return GameState.ui.backgroundClockEnabled end,
                    text = function() return tostring(os.date("%H:%M")) end,
                    size = 64,
                    font = "FiraMonoMedium",
                    align = { AlignHorizontal.Right, AlignVertical.Center },
                },
                UIComponent.Text {
                    visible = function() return GameState.ui.backgroundClockEnabled end,
                    text = function()
                        local currentDate = os.date("%B %d %Y")
                        ---@cast currentDate string
                        currentDate = string.upper(currentDate)
                        return currentDate
                    end,
                    size = 32,
                    font = "RobotoMedium",
                    align = { AlignHorizontal.Right, AlignVertical.Center },
                }
            }
        }
    }
}

BackgroundView:addContent(backgroundGrid)

return BackgroundView
