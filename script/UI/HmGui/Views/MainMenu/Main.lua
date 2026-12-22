---@type UIView
local MainView = UICore.View {
    name = "Main",
    noDarken = true -- the sidebar carries its own background
}

local Cache = require("Render.Cache")
---@type UIRouter
local UIRouter = require("UI.HmGui.UICore.UIRouter")

---@param x1 number
---@param y1 number
---@param x2 number
---@param y2 number
---@return number
local function distance(x1, y1, x2, y2)
    return math.sqrt((x2 - x1) ^ 2 + (y2 - y1) ^ 2)
end

local lastMousePos = Vec2f(0, 0)
local lastMoved = TimeStamp.Now()
local minDistance = 50 -- pixel
local timeTillBackground = 20

function MainView:onInput()
    local mousePos = Input:mouse():position()

    if distance(mousePos.x, mousePos.y, lastMousePos.x, lastMousePos.y) > minDistance then
        lastMoved = TimeStamp.Now()
        lastMousePos = mousePos
    end

    if lastMoved:getElapsed() >= timeTillBackground then
        UIRouter:getCurrentPage():setView("Background")
    end
end

function MainView:onUpdate(_dt) end

function MainView:onViewOpen(_isPageOpen)
    lastMoved = TimeStamp.Now()
end

function MainView:onViewClose(_isPageClose) end

-- The idle screensaver view, on demand (it also opens after `timeTillBackground`
-- seconds without mouse movement).
local function switchToBackgroundView()
    UIRouter:getCurrentPage():setView("Background")
end

MainView:addContent(UIComponent.MenuScreen {
    contents = {
        UIComponent.MenuSidebar {
            contents = {
                UIComponent.MenuRaw {
                    x = 32, y = 84, w = 268, h = 68,
                    fn = function()
                        -- The wordmark (Title.lua), the sidebar's width
                        Gui:image(Cache.Texture("ui/meridian_wordmark", true) --[[@as Tex2D]])
                        Gui:setFixedSize(268, math.floor(268 * 674 / 4096))
                    end
                },
                UIComponent.MenuMainNav {},
                UIComponent.MenuNav {
                    y = 980, size = 26, itemHeight = 60,
                    items = { { title = "Screensaver", callback = switchToBackgroundView } }
                },
                UIComponent.MenuVersion(),
            }
        },
    }
})

return MainView
