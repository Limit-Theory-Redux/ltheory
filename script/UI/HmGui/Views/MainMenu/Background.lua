---@type UIView
local BackgroundView = UICore.View {
    name = "Background",
    noDarken = true -- idle screensaver: keep the scene clean, no UI dim
}

---@type UIRouter
local UIRouter = require("UI.HmGui.UICore.UIRouter")
local Cache = require("Render.Cache")
local CursorManager = require("Input.CursorManager")
local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local MusicPlayer = require("Shared.Audio.MusicPlayer")

local lastMousePos = Vec2f(0, 0)
local lastMoved = TimeStamp.Now()
local menuVisible = true

---@param x1 number
---@param y1 number
---@param x2 number
---@param y2 number
---@return number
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
    MusicPlayer:setSilenced(GameState.ui.backgroundMuted == true)
end

function BackgroundView:onViewClose(_isPageClose)
    menuVisible = true
    CursorManager:free() -- reset
    MusicPlayer:setSilenced(false)
end

local function getMenuVisible()
    return menuVisible
end

local function isClockEnabled()
    return GameState.ui.backgroundClockEnabled == true
end

BackgroundView:addContent(UIComponent.MenuScreen {
    contents = {
        UIComponent.MenuGroup {
            visible = getMenuVisible, -- the sidebar hides when the mouse rests; the clock stays
            contents = {
                UIComponent.MenuSidebar {
                    contents = {
                        UIComponent.MenuLabel {
                            x = 0, y = 88, w = MenuStyle.SIDEBAR_WIDTH, h = 70,
                            size = 44, align = "center", text = "SCREENSAVER",
                            color = MenuStyle.color.text
                        },
                        UIComponent.MenuLabel {
                            x = 24, y = 260, w = 225, h = 40,
                            text = "Show Clock"
                        },
                        UIComponent.MenuCheckbox {
                            x = 269, y = 260,
                            toolTip = "Show or hide the clock on the screensaver.",
                            get = isClockEnabled,
                            set = function(v) GameState.ui.backgroundClockEnabled = v end
                        },
                        UIComponent.MenuLabel {
                            x = 24, y = 312, w = 225, h = 40,
                            text = "Mute"
                        },
                        UIComponent.MenuCheckbox {
                            x = 269, y = 312,
                            toolTip = "Silence the screensaver. The menu and the game keep their sound.",
                            get = function() return GameState.ui.backgroundMuted == true end,
                            set = function(v)
                                GameState.ui.backgroundMuted = v
                                MusicPlayer:setSilenced(v)
                            end
                        },
                        UIComponent.MenuButton {
                            x = 24, y = 384, w = 285, h = 52, size = 23,
                            title = "Back to Main Menu",
                            callback = switchToMainScreen
                        },
                        UIComponent.MenuVersion(),
                    }
                },
            }
        },
        UIComponent.MenuGroup {
            visible = isClockEnabled,
            contents = {
                UIComponent.MenuRaw {
                    x = 1200, y = 480, w = 720, h = 165,
                    fn = function(_ctx)
                        local currentDate = os.date("%B %d %Y")
                        ---@cast currentDate string
                        Gui:beginVerticalContainer()
                        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
                        Gui:setChildrenAlignment(AlignHorizontal.Right, AlignVertical.Center)
                        Gui:setSpacing(6)
                        Gui:text(tostring(os.date("%H:%M")), Cache.Font("FiraMonoMedium", 72), MenuStyle.color.text)
                        Gui:text(string.upper(currentDate), MenuStyle.fontOf("medium", 34), MenuStyle.color.label)
                        Gui:endContainer()
                    end
                },
            }
        },
    }
})

return BackgroundView
