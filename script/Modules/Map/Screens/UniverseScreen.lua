local DrawEx = require("UI.DrawEx")
local MapStyle = require("Modules.Map.MapStyle")
local ScreenKit = require("Modules.Map.Screens.ScreenKit")

-- The game menu's Universe screen (`GameMenu`): what goes on in the galaxy and what the player found in it, a page
-- each: News (`NewsPage`), Your story (`StoryPage`), Finds (`CodexScreen`) and Realms (`RealmsPage`). It
-- opens on the news while something is
-- unread, else on the page used last.

local UniverseScreen = {}

local C, F = MapStyle.Color, MapStyle.Font

---@class UniversePage
---@field key string
---@field name string
---@field screen string The module that draws it, with the same functions as a tab's (`GameMenu`)

---The pages, left to right.
---@type UniversePage[]
UniverseScreen.PAGES = {
    { key = "news", name = "News", screen = "Modules.Map.Screens.NewsPage" },
    { key = "story", name = "Your story", screen = "Modules.Map.Screens.StoryPage" },
    { key = "finds", name = "Finds", screen = "Modules.Map.Screens.CodexScreen" },
    { key = "realms", name = "Realms", screen = "Modules.Map.Screens.RealmsPage" },
}

---The page shown.
UniverseScreen.page = "news"

-- The row of page names, in design pixels; the page begins under it.
local ROW, SPACE = 25, 26

local function screenOf(key)
    for _, page in ipairs(UniverseScreen.PAGES) do
        if page.key == key then return require(page.screen) end
    end
end

---How much is unread, on all pages.
---@return integer
function UniverseScreen.unread()
    local n = 0
    for _, page in ipairs(UniverseScreen.PAGES) do
        local screen = require(page.screen)
        n = n + (screen.unread and screen.unread() or 0)
    end
    return n
end

---The tab is shown.
function UniverseScreen.enter()
    if require("Modules.Map.Screens.NewsPage").unread() > 0 then UniverseScreen.page = "news" end
    local screen = screenOf(UniverseScreen.page)
    if screen.enter then screen.enter() end
end

---Another tab is shown.
function UniverseScreen.leave()
    local screen = screenOf(UniverseScreen.page)
    if screen.leave then screen.leave() end
end

---Shows the page `key`.
---@param key string
function UniverseScreen.show(key)
    if key == UniverseScreen.page or not screenOf(key) then return end
    UniverseScreen.leave()
    UniverseScreen.page = key
    local screen = screenOf(key)
    if screen.enter then screen.enter() end
end

---Where the page is, under the row of names.
local function under(x, y, w, h)
    local row = math.floor(ROW * MapStyle.scale)
    return x, y + row, w, h - row
end

---Where the map stays bright on the page shown.
---@param overlay MapOverlay
function UniverseScreen.window(overlay, x, y, w, h)
    local screen = screenOf(UniverseScreen.page)
    if screen.window then return screen.window(overlay, under(x, y, w, h)) end
end

---@param overlay MapOverlay
function UniverseScreen.draw(overlay, x, y, w, h)
    local k = MapStyle.scale
    local px, top, rh = x, y - 13 * k, 28 * k
    for _, page in ipairs(UniverseScreen.PAGES) do
        local active, name, screen = page.key == UniverseScreen.page, page.name:upper(), require(page.screen)
        local tw = MapStyle.font(F.Semibold, 14):getSize2(name).x
        local unread = screen.unread and screen.unread() or 0
        local pw = tw + (unread > 0 and 8 * k + ScreenKit.badgeWidth(unread) or 0)
        local bright = active or ScreenKit.over(px, top, pw, rh)
        MapStyle.text(name, 14, px, top, tw + 4, rh, active and C.Cyan or bright and C.Ink or C.Ink2, 1, F.Semibold)
        if unread > 0 then ScreenKit.badge(px + tw + 8 * k, top + rh * 0.5, unread) end
        if active then DrawEx.SimpleRect(px, top + rh, pw, 2 * k, MapStyle.color(C.Cyan)) end
        ScreenKit.hotspot(overlay, px, top, pw, rh, function() UniverseScreen.show(page.key) end)
        px = px + pw + SPACE * k
    end
    screenOf(UniverseScreen.page).draw(overlay, under(x, y, w, h))
end

return UniverseScreen
