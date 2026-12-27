---The splash where the intro's own can't show (`UI/Intro/IntroSequence`): in test apps and captures.
---@type UIView
local TitleView = UICore.View {
    name = "Title"
}

---@type UIRouter
local UIRouter = require("UI.HmGui.UICore.UIRouter")
local MusicPlayer = require('Shared.Audio.MusicPlayer')
local Bindings = require('States.ApplicationBindings')

local logo = require("UI.HmGui.Styles.MenuStyle").logo()

local logoOpacity = 0
local textOpacity = 0
local logoReachedMaxOpacity = false
local logoScale = 0
local logoStartScale = 0.5
local logoTargetScale = 1.0
local timeOpened = nil
local timeLogoReachedMaxOpacity = nil
local animationInMs = 2000
local animationTextInMs = 2000
local animationInverse = false
local skipTitle = GameState.skipTitleScreen

local function inOutCubic(t, b, c, d)
    t = t / d * 2
    if t < 1 then
        return c / 2 * t * t * t + b
    else
        t = t - 2
        return c / 2 * (t * t * t + 2) + b
    end
end

---The splash has been seen: from here on it goes straight to the main screen.
function TitleView:pass() skipTitle = true end

---@return boolean
function TitleView:isPassed() return skipTitle end

function TitleView:onInput()
    if Bindings.All:get() == 1 and timeOpened and timeOpened:getElapsed() > 1 then
        skipTitle = true
    end
end

function TitleView:onUpdate(dt)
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
        UIRouter:getCurrentPage():setView(require("UI.HmGui.Views.MainMenu.ScreenSetup").menuView())
    end
end

function TitleView:onViewOpen(isPageOpen)
    if isPageOpen then
        GameState:SetState(Enums.GameStates.Splashscreen)

        MusicPlayer:setGlobalVolume()
        MusicPlayer:queueTrack(GameState.audio.menuTheme, true)
        timeOpened = TimeStamp.Now()
    end
end

function TitleView:onViewClose(isPageClose)
    if isPageClose then
        MusicPlayer:clearQueue()
    end
end

local function calculateScaledSize(containerWidth, containerHeight, imageWidth, imageHeight)
    local containerRatio = containerWidth / containerHeight
    local imageRatio = imageWidth / imageHeight

    if containerRatio > imageRatio then
        local scaleFactor = containerHeight / imageHeight
        return imageWidth * scaleFactor, imageHeight * scaleFactor
    else
        local scaleFactor = containerWidth / imageWidth
        return imageWidth * scaleFactor, imageHeight * scaleFactor
    end
end

local function getScaledImageSize(containerWidth, containerHeight, imageWidth, imageHeight)
    local availableWidth = containerWidth
    local availableHeight = containerHeight

    local newImageWidth, newImageHeight = calculateScaledSize(availableWidth, availableHeight, imageWidth, imageHeight)
    return newImageWidth, newImageHeight
end

local titleContainer = UIComponent.Container {
    align = { AlignHorizontal.Stretch, AlignVertical.Stretch },
    childrenAlign = { AlignHorizontal.Center, AlignVertical.Center },
    padding = { 0, 0 },
    margin = { 0, 0 },
    layoutType = GuiLayoutType.Vertical,
    contents = {
        UIComponent.RawInput { fn = function()
            Gui:beginStackContainer()
            Gui:image(logo)
            Gui:setImageSmooth(true)
            -- The window as it is now, not the resolution setting: the two differ in a window
            -- smaller than the setting (or sized on another run), and the logo would overflow it.
            local margin = math.min(400, Window:width() * 0.2, Window:height() * 0.4)
            Gui:setFixedSize(getScaledImageSize(math.max(1, Window:width() - margin) * logoScale,
                math.max(1, Window:height() - margin) * logoScale, 1240, 240))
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
            Gui:text("PRESS ANY KEY TO CONTINUE", Cache.Font("Unageo-Medium", 20), Color(1, 1, 1, textOpacity))
        end }
    }
}

TitleView:addContent(titleContainer)
TitleView:addContent(textContainer)

return TitleView
