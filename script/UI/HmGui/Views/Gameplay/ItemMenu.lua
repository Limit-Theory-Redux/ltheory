--- A right-click menu on an item row (the drawer's inventory, the station's
--- storage): its name, then what can be done with it. Opened with
--- `ItemMenu.open`, drawn over everything by `ItemMenu.render` (once a frame,
--- after the views that open it), closed by a click outside it or Escape.
local UIMouse = require("Input.UIMouse")
local E = require("UI.HmGui.Styles.EdgeStyle")
local C = E.color

---@class ItemMenuAction
---@field label string
---@field enabled boolean
---@field run fun()

---@class ItemMenu
local ItemMenu = {}

local WIDTH = 220
-- Near opaque: it opens over buttons and rows
local MENU_BG = Color(0.03, 0.05, 0.09, 0.96)

---@type { title: string, x: number, y: number, actions: ItemMenuAction[], fresh: boolean|nil }|nil
local menu = nil

---@return number
local function hudScale()
    return math.max(0.7, math.min(1.3, Window:height() / 1080)) * GameState.ui.hudScale
end

---@param size number
---@return Font
local function font(size)
    return Cache.Font("Unageo-Medium", size)
end

--- Open the menu at the cursor.
---@param title string
---@param actions ItemMenuAction[]
function ItemMenu.open(title, actions)
    local mp = Input:mouse():position()
    menu = { title = title, x = mp.x + 4, y = mp.y + 4, actions = actions, fresh = true }
end

--- Close it. Returns whether one was open.
---@return boolean
function ItemMenu.close()
    local open = menu ~= nil
    menu = nil
    return open
end

---@return boolean
function ItemMenu.isOpen()
    return menu ~= nil
end

--- Draw the open menu, and run what is clicked in it.
function ItemMenu.render()
    if not menu then return end
    local s = hudScale()
    -- Kept on the screen
    local h = (32 + #menu.actions * 26) * s
    local x = math.min(menu.x, Window:width() - WIDTH * s - 8)
    local y = math.min(menu.y, Window:height() - h - 8)

    Gui:beginLayerAtPos(Vec2f(x, y))
    Gui:beginVerticalContainer()
    Gui:setScale(s)
    local over = Gui:isMouseOver(FocusType.Scroll)
    Gui:setBackgroundColor(MENU_BG)
    E.frost()
    Gui:setBorderWidth(1)
    Gui:setBorderColor(C.hair)
    Gui:setPadding(4, 6)
    Gui:setSpacing(1)

    Gui:beginStackContainer()
    Gui:setFixedSize(WIDTH, 24)
    Gui:setPadding(8, 0)
    Gui:text(menu.title, font(13), C.teal)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:endContainer()

    local clicked = nil
    for _, action in ipairs(menu.actions) do
        Gui:beginStackContainer()
        Gui:setFixedSize(WIDTH, 24)
        Gui:setPadding(8, 0)
        local hover = Gui:isMouseOver(FocusType.Mouse)
        Gui:setBackgroundColor(hover and action.enabled and C.hover or C.none)
        Gui:text(action.label, font(14), action.enabled and C.text or C.dim)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:endContainer()
        if hover and action.enabled and Input:mouse():isPressed(MouseControl.Left) then
            clicked = action
        end
    end
    Gui:endContainer()
    Gui:endLayer()

    if over then UIMouse.claim() end
    local mouse = Input:mouse()
    if clicked then
        menu = nil
        clicked.run()
    elseif menu.fresh then
        menu.fresh = nil
    elseif not over and (mouse:isPressed(MouseControl.Left) or mouse:isPressed(MouseControl.Right)) then
        menu = nil
    end
end

return ItemMenu
