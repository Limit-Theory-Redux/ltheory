---@type UIView
local TitleView = UICore.View {
    name = "Title"
}

local Cache = require("Render.Cache")
---@type UIRouter
local UIRouter = require("UI.HmGui.UICore.UIRouter")
local MusicPlayer = require('Shared.Audio.MusicPlayer')
local E = require("UI.HmGui.Styles.EdgeStyle")
local C = E.color

local logoOpacity = 0
local textOpacity = 0
local logoReachedMaxOpacity = false
local logoScale = 0
local logoStartScale = 0.5
local logoTargetScale = 1.0
---@type TimeStamp|nil
local timeOpened = nil
---@type TimeStamp|nil
local timeLogoReachedMaxOpacity = nil
local animationInMs = 2000
local animationTextInMs = 2000
local animationInverse = false
local skipTitle = GameState.skipTitleScreen

---@param t number
---@param b number
---@param c number
---@param d number
---@return number
local function inOutCubic(t, b, c, d)
    t = t / d * 2
    if t < 1 then
        return c / 2 * t * t * t + b
    else
        t = t - 2
        return c / 2 * (t * t * t + 2) + b
    end
end

---@type KeyboardButton[]
local KEYBOARD_BUTTONS = {}
for _, value in pairs(KeyboardButton --[[@as table<string, KeyboardButton>]]) do
    if type(value) == "number" then
        KEYBOARD_BUTTONS[#KEYBOARD_BUTTONS + 1] = value
    end
end

---@type MouseControl[]
local MOUSE_BUTTONS = {
    MouseControl.Left,
    MouseControl.Middle,
    MouseControl.Right,
    MouseControl.X1,
    MouseControl.X2,
}

---@type GamepadButton[]
local GAMEPAD_BUTTONS = {}
for _, value in pairs(GamepadButton --[[@as table<string, GamepadButton>]]) do
    if type(value) == "number" then
        GAMEPAD_BUTTONS[#GAMEPAD_BUTTONS + 1] = value
    end
end

---@return boolean
local function anyButtonPressed()
    local kb = Input:keyboard()
    for _, key in ipairs(KEYBOARD_BUTTONS) do
        if kb:isPressed(key) then return true end
    end

    local mouse = Input:mouse()
    for _, control in ipairs(MOUSE_BUTTONS) do
        if mouse:isPressed(control) then return true end
    end

    local gamepad = Input:gamepad()
    for _, button in ipairs(GAMEPAD_BUTTONS) do
        if gamepad:isPressed(button) then return true end
    end

    return false
end

function TitleView:onInput()
    if timeOpened and timeOpened:getElapsed() > 1 and anyButtonPressed() then
        skipTitle = true
    end
end

function TitleView:onUpdate(_dt)
    if not timeOpened then
        return
    end

    local elapsedTimeSinceOpen = timeOpened:getElapsedMs()

    if logoOpacity < 1 and not logoReachedMaxOpacity then
        logoOpacity = math.max(0, math.min(inOutCubic(elapsedTimeSinceOpen, 0, 1, 2000), 1))
        textOpacity = logoOpacity
    else
        if not timeLogoReachedMaxOpacity then
            logoReachedMaxOpacity = true
            timeLogoReachedMaxOpacity = TimeStamp.Now()
        end

        if timeLogoReachedMaxOpacity:getElapsedMs() < animationTextInMs then
            if not animationInverse then
                textOpacity = math.max(0,
                    math.min(inOutCubic(timeLogoReachedMaxOpacity:getElapsedMs(), 1, 0 - 1, animationTextInMs), 1))
            else
                textOpacity = math.max(0,
                    math.min(inOutCubic(timeLogoReachedMaxOpacity:getElapsedMs(), 0, 1 - 0, animationTextInMs), 1))
            end
        elseif timeLogoReachedMaxOpacity:getElapsedMs() > animationTextInMs then
            timeLogoReachedMaxOpacity = TimeStamp.Now()
            animationInverse = not animationInverse
        end
    end

    if elapsedTimeSinceOpen < animationInMs then
        logoScale = inOutCubic(elapsedTimeSinceOpen, logoStartScale, logoTargetScale - logoStartScale, animationInMs)
    else
        logoScale = logoTargetScale
    end

    if skipTitle then
        UIRouter:getCurrentPage():setView("Main")
    end
end

---@param isPageOpen? boolean
function TitleView:onViewOpen(isPageOpen)
    if isPageOpen then
        GameState:SetState(Enums.GameStates.Splashscreen)

        MusicPlayer:setGlobalVolume()
        if Meridian then
            require("Shared.Audio.MusicDirector"):stop(Meridian)
        end
        MusicPlayer:queueTrack(GameState.audio.menuTheme, true)
        timeOpened = TimeStamp.Now()
    end
end

---@param isPageClose? boolean
function TitleView:onViewClose(isPageClose)
    if isPageClose then
        MusicPlayer:clearQueue()
    end
end

-- The wordmark (res/images/meridian_wordmark.svg, rendered to 4096 px):
-- loaded with its mip chain, so the UI draws it smoothly at any size
local LOGO_ASPECT = 674 / 4096
-- and a soft dark shadow of it, drawn under it so it reads over a bright
-- planet in the background
---@type Tex2D|nil
local logoTexture = nil
---@type Tex2D|nil
local shadowTexture = nil
---@return Tex2D
local function logo()
    logoTexture = logoTexture or (Cache.Texture("ui/meridian_wordmark", true) --[[@as Tex2D]])
    return logoTexture
end
---@return Tex2D
local function logoShadow()
    shadowTexture = shadowTexture or (Cache.Texture("ui/meridian_wordmark_shadow", true) --[[@as Tex2D]])
    return shadowTexture
end

local titleContainer = UIComponent.Container {
    align = { AlignHorizontal.Stretch, AlignVertical.Stretch },
    childrenAlign = { AlignHorizontal.Center, AlignVertical.Center },
    padding = { 0, 0 },
    margin = { 0, 0 },
    layoutType = GuiLayoutType.Vertical,
    contents = {
        UIComponent.RawInput { fn = function()
            -- About 62% of the window wide (no more than 1400 px), scaling in
            local width = math.floor(math.min(Window:width() * 0.62, 1400) * logoScale)
            local height = math.floor(width * LOGO_ASPECT)
            Gui:beginStackContainer()
            Gui:setChildrenAlignment(AlignHorizontal.Center, AlignVertical.Center)
            Gui:image(logoShadow())
            Gui:setFixedSize(width, height)
            Gui:setOpacity(0.8 * logoOpacity)
            Gui:image(logo())
            Gui:setFixedSize(width, height)
            Gui:setOpacity(logoOpacity)
            Gui:endContainer()
        end
        }
    }
}

local textContainer = UIComponent.Container {
    align = { AlignHorizontal.Stretch, AlignVertical.Stretch },
    childrenAlign = { AlignHorizontal.Center, AlignVertical.Bottom },
    padding = { 0, 100 },
    margin = { 0, 0 },
    layoutType = GuiLayoutType.Vertical,
    contents = {
        UIComponent.RawInput { fn = function()
            -- A teal dot and the line, in the Edge look
            local sc = math.max(0.7, Window:height() / 1080)
            Gui:beginHorizontalContainer()
            Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
            Gui:setSpacing(math.floor(14 * sc))
            Gui:beginStackContainer()
            Gui:setFixedSize(8 * sc, 8 * sc)
            Gui:circle(E.alpha(C.teal, textOpacity), false)
            Gui:endContainer()
            local promptSize = math.max(E.MIN_EFFECTIVE_PX, math.floor(13 * sc + 0.5))
            Gui:text("P R E S S   A N Y   K E Y   T O   C O N T I N U E", Cache.Font("RobotoMedium", promptSize),
                E.alpha(C.text, textOpacity))
            Gui:endContainer()
        end }
    }
}

local versionContainer = UIComponent.Container {
    align = { AlignHorizontal.Stretch, AlignVertical.Stretch },
    childrenAlign = { AlignHorizontal.Right, AlignVertical.Bottom },
    padding = { 28, 22 },
    margin = { 0, 0 },
    layoutType = GuiLayoutType.Vertical,
    contents = {
        UIComponent.RawInput { fn = function()
            Gui:text("v" .. tostring(Config.gameVersion), Cache.Font("FiraMono", 13), C.dim)
        end }
    }
}

TitleView:addContent(titleContainer)
TitleView:addContent(textContainer)
TitleView:addContent(versionContainer)

return TitleView
