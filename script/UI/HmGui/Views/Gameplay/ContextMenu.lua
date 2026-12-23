--- The one right-click menu: for an item row (the drawer, the station's
--- storage, an [Item] link), an overview row, a marker in the view, a locked
--- target. A title, then what can be done, which the opener lists for its
--- context; with a quantity, a number to act on (all, or typed) above them.
---
--- One is open at a time: opening another replaces it, so a click that
--- reaches an [Item] link and the row under it shows only the row's, opened
--- last. Drawn over everything once a frame (`ContextMenu.render`, from the
--- in-game and station views), closed by a click outside it or Escape.
local UIMouse = require("Input.UIMouse")
local Motion = require("UI.HmGui.Components.Motion")
local E = require("UI.HmGui.Styles.EdgeStyle")
local TextEntry = require("UI.HmGui.Components.TextEntry")
local C = E.color

---@class (exact) ContextMenuAction
---@field label string
---@field enabled boolean|nil (default true)
---@field run fun(qty: integer)
---@field key string|nil the key that does it too: a key cap at the row's right

---@class (exact) ContextMenuOptions
---@field x number|nil screen pixels (default: the cursor)
---@field y number|nil
---@field qty integer|nil how many there are: the menu asks how many (all, by default)
---@field alive (fun(): boolean)|nil the menu closes once this is false
---@field info RichRef|nil what it is about: "Show info" is added for it (ShowInfo)

---@class (exact) ContextMenu
---@field over boolean
---@field open fun(title: string, actions: (fun(): ContextMenuAction[])|ContextMenuAction[], opts?: ContextMenuOptions|nil)
---@field close fun(): boolean
---@field isOpen fun(): boolean
---@field render fun()
local ContextMenu = {}

local WIDTH = 220
local ROW_H = 24
-- Near opaque: it opens over buttons and rows
local MENU_BG = C.bgSolid

---@class (exact) ContextMenuState
---@field title string
---@field build (fun(): ContextMenuAction[])|ContextMenuAction[]
---@field x number
---@field y number
---@field max integer|nil
---@field qty integer
---@field field UIComponentTextView|nil the quantity's text view
---@field alive (fun(): boolean)|nil
---@field info RichRef|nil
---@field fresh boolean|nil

---@type ContextMenuState|nil
local menu = nil

--- Whether the cursor was over the menu last frame.
ContextMenu.over = false

---@param size number
---@return Font
local function font(size)
    return E.font(size, "medium")
end

--- Open a menu: `actions` is the list, or a function giving it (called each
--- frame, so the menu follows what changes while it is open).
---@param title string
---@param actions (fun(): ContextMenuAction[])|ContextMenuAction[]
---@param opts ContextMenuOptions|nil
function ContextMenu.open(title, actions, opts)
    opts = opts or {}
    local x, y = opts.x, opts.y
    if not (x and y) then
        local mp = Input:mouse():position()
        x, y = mp.x, mp.y
    end
    local max = opts.qty and math.max(1, math.floor(opts.qty)) or nil
    menu = { title = title, build = actions, x = x + 4, y = y + 4, max = max, qty = max or 1,
        alive = opts.alive, info = opts.info, fresh = true }
end

--- Close it. Returns whether one was open.
---@return boolean
function ContextMenu.close()
    local open = menu ~= nil
    menu = nil
    ContextMenu.over = false
    return open
end

---@return boolean
function ContextMenu.isOpen()
    return menu ~= nil
end

--- The quantity row: "Quantity [ n ] of max", with 1 / ALL.
---@param m ContextMenuState
---@param menuW number
local function quantityRow(m, menuW)
    local field = TextEntry.number("contextMenu:qty", m.qty, {
        width = 72, size = 14, color = C.text, selection = C.tealWash,
        background = C.bgDeep,
        align = { AlignHorizontal.Right, AlignVertical.Center },
    }, function(n) m.qty = math.max(1, math.min(n, m.max or n)) end)

    Gui:beginHorizontalContainer()
    Gui:setFixedWidth(menuW)
    Gui:setPadding(8, 2)
    Gui:setSpacing(6)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:text("Qty", font(12), C.dim)
    Gui:beginStackContainer()
    Gui:setFixedSize(72, 22)
    field:render()
    Gui:endContainer()
    Gui:text("of " .. tostring(m.max), font(12), C.dim)
    ---@param label string
    ---@param value integer
    local function chip(label, value)
        Gui:beginStackContainer()
        Gui:setPadding(6, 2)
        local hover = Gui:isMouseOver(FocusType.Mouse)
        Gui:setBackgroundColor(hover and C.tealWash or C.none)
        Gui:text(label, font(E.type.caption), hover and C.text or C.sub)
        Gui:endContainer()
        if hover and Input:mouse():isPressed(MouseControl.Left) then
            m.qty = value -- the box shows it afresh
        end
    end
    chip("1", 1)
    chip("ALL", m.max or 1)
    Gui:endContainer()
end

--- Draw the open menu, and run what is clicked in it.
function ContextMenu.render()
    if not menu then
        ContextMenu.over = false
        return
    end
    if menu.alive and not menu.alive() then
        ContextMenu.close()
        return
    end
    local m = menu
    local build = m.build
    ---@type ContextMenuAction[]
    local actions
    if type(build) == "function" then
        actions = build()
    else
        actions = build
    end
    if m.info then
        local withInfo = { require("UI.HmGui.Views.Gameplay.ShowInfo").action(m.info) }
        for _, a in ipairs(actions) do withInfo[#withInfo + 1] = a end
        actions = withInfo
    end
    local s = E.hudScale()
    local hasQty = m.max ~= nil and m.max > 1
    local menuW = WIDTH
    if hasQty then
        local f12 = font(E.type.caption)
        local qtyW = 16 + 24
            + f12:getSize("Qty").z
            + 72
            + f12:getSize("of " .. tostring(m.max)).z
            + (12 + f12:getSize("1").z)
            + (12 + f12:getSize("ALL").z)
            + 8
        menuW = math.max(WIDTH, math.ceil(qtyW))
    end
    -- Kept on the screen
    local h = (ROW_H + 10 + #actions * (ROW_H + 1) + (hasQty and 30 or 0)) * s
    local x = math.max(8, math.min(m.x, Window:width() - menuW * s - 24))
    local y = math.max(8, math.min(m.y, Window:height() - h - 8))

    Gui:beginLayerAtPos(Vec2f(x, y))
    Gui:beginVerticalContainer()
    Gui:setScale(s)
    local over = Gui:isMouseOver(FocusType.Scroll)
    Gui:setBackgroundColor(MENU_BG)
    E.frost()
    Gui:setAlpha(Motion.appear("contextMenu", 0.09))
    Gui:setBorderWidth(1)
    Gui:setBorderColor(C.hair)
    Gui:setPadding(4, 6)
    Gui:setSpacing(1)

    local titleFont = font(13)
    Gui:beginStackContainer()
    Gui:setFixedSize(menuW, ROW_H)
    Gui:setPadding(8, 0)
    Gui:setClipping(true)
    Gui:text(E.truncate(m.title, titleFont, math.max(20, menuW - 16)), titleFont, C.teal)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:endContainer()

    if hasQty then quantityRow(m, menuW) end

    local actionFont = font(E.type.title)
    local keyFont = E.mono(E.type.mono)
    local clicked = nil
    for _, action in ipairs(actions) do
        local enabled = action.enabled ~= false
        local keyW = action.key and (keyFont:getSize(action.key).z + 22) or 0
        local labelMaxW = math.max(20, menuW - 16 - keyW)
        Gui:beginStackContainer()
        Gui:setFixedSize(menuW, ROW_H)
        Gui:setPadding(8, 0)
        Gui:setClipping(true)
        local hover = Gui:isMouseOver(FocusType.Mouse)
        Gui:setBackgroundColor(hover and enabled and C.tealWash or C.none)
        Gui:text(E.truncate(action.label, actionFont, labelMaxW), actionFont,
            enabled and (hover and C.text or C.sub) or C.disabled)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        if action.key then
            Gui:beginStackContainer()
            Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
            E.keycap(action.key)
            Gui:endContainer()
        end
        Gui:endContainer()
        if hover and enabled and Input:mouse():isPressed(MouseControl.Left) then
            clicked = action
        end
    end
    Gui:endContainer()
    Gui:endLayer()

    ContextMenu.over = over
    if over then UIMouse.claim() end
    local mouse = Input:mouse()
    if clicked then
        local qty = m.qty
        ContextMenu.close()
        clicked.run(qty)
    elseif m.fresh then
        m.fresh = nil
    elseif not over and (mouse:isPressed(MouseControl.Left) or mouse:isPressed(MouseControl.Right)) then
        -- A click anywhere else closes it (a right click elsewhere opens
        -- that one's, after)
        if menu == m then ContextMenu.close() end
    end
end

return ContextMenu
