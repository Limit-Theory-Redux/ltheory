local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local MusicPlayer = require("Shared.Audio.MusicPlayer")
local ScreenEvents = require("Shared.Helpers.ScreenEvents")

local C, F, I = Style.Color, Style.Font, Style.Icon
local min, max, floor = math.min, math.max, math.floor

---What the menu's screens are drawn from (doc/script/menus.md): the scale, the scenic list, the header's
---pieces, the key hints and the music line. Sizes are pixels of a 1920 x 1080 screen, scaled to fit the
---window; the look is the docked screens' (`Docked/Style`).
local PageKit = {}

PageKit.WIDTH, PageKit.HEIGHT = 1920, 1080

-- Where the game's name stands on the scenic screens.
PageKit.LOGO = { x = 120, y = 128, w = 420 }

-- How the main menu comes in after the intro (`UI/Intro`): how much of its list shows (0..1), and whether
-- it shows the game's name (until then the intro's own is on its way there).
PageKit.entrance = { list = 1, logo = true }

-- Over the scene behind a page.
local SHADE = Color(4 / 255, 7 / 255, 11 / 255, 0.62)
-- Over the scene's left side, behind the scenic list.
local SIDE_SHADE = Color(0, 0, 0, 0.55)
-- ..and over its lower edge, behind the keys and the music, so many pixels high.
local FOOT_SHADE, FOOT_H = Color(0, 0, 0, 0.8), 130
local LIST_INK = Color(210 / 255, 222 / 255, 236 / 255, 0.8)
-- Seconds an arrow key is held before it repeats, and between two repeats.
local REPEAT_AFTER, REPEAT_EVERY = 0.4, 0.07

------------------------------------------------------------------------------
-- The screen

---@class PageContext: MenuContext
---@field w number the window's width in design pixels
---@field h number the window's height in design pixels

---The scale and place of the 1920 x 1080 design in the window: as large as fits, in its middle.
---@return PageContext
function PageKit.context()
    local width, height = Window:width(), max(1, Window:height())
    local s = min(width / PageKit.WIDTH, height / PageKit.HEIGHT)
    local w, h = width / s, height / s
    return { s = s, w = w, h = h, ox = (w - PageKit.WIDTH) / 2, oy = (h - PageKit.HEIGHT) / 2 }
end

---Begins a screen over the whole window, whose children are placed in design pixels. End it with
---`Gui:endContainer`.
---@param shaded boolean|nil darkens the scene behind it
---@return PageContext
function PageKit.begin(shaded)
    local ctx = PageKit.context()
    Gui:beginStackContainer()
    Gui:setScale(ctx.s)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
    Gui:setPercentSize(100, 100) -- the window: percentages aren't scaled
    if shaded then Gui:setBackgroundColor(SHADE) end
    return ctx
end

---Begins a row at a place in the page, its children centred on its height.
---@param ctx PageContext
---@param x number
---@param y number
---@param w number|nil nil: as wide as what is in it
---@param h number
---@param spacing number|nil
function PageKit.beginRow(ctx, x, y, w, h, spacing)
    Gui:beginHorizontalContainer()
    Gui:setPosition(ctx.ox + x, ctx.oy + y)
    if w then Gui:setFixedWidth(w) end
    Gui:setFixedHeight(h)
    Gui:setSpacing(spacing or 0)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
end

---@param color Color
---@param alpha number|nil how much of it shows (1)
---@return Color
local function faded(color, alpha)
    if not alpha or alpha >= 1 then return color end
    return Color(color.r, color.g, color.b, color.a * alpha)
end

------------------------------------------------------------------------------
-- Text

-- The characters of the texts drawn letter by letter.
local letters = {}

---@param text string
---@return string[]
local function lettersOf(text)
    local list = letters[text]
    if not list then
        list = {}
        for letter in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do list[#list + 1] = letter end
        letters[text] = list
    end
    return list
end

---Adds a text with room between its letters.
---@param text string one of a few: its letters are kept
---@param size number
---@param spacing number of the size
---@param color Color|nil
---@param face string|nil
function PageKit.spaced(text, size, spacing, color, face)
    Gui:beginHorizontalContainer()
    Gui:setSpacing(spacing * size)
    for _, letter in ipairs(lettersOf(text)) do
        if letter == " " then Style.gap(size * 0.22) else Style.text(letter, size, color, face) end
    end
    Gui:endContainer()
end

---How long ago a moment was, in words.
---@param seconds number the moment, Unix time
---@return string
function PageKit.ago(seconds)
    local past = os.time() - seconds
    if past < 60 then return "just now" end
    if past < 3600 then return string.format("%d min ago", floor(past / 60)) end
    if past < 86400 then return string.format("%d h ago", floor(past / 3600)) end
    if past < 7 * 86400 then
        local days = floor(past / 86400)
        return days == 1 and "yesterday" or days .. " days ago"
    end
    return tostring(os.date("%Y-%m-%d", seconds))
end

---A length of play: "3 h 12 min", "8 min".
---@param seconds number
---@return string
function PageKit.playTime(seconds)
    local minutes = floor(seconds / 60)
    if minutes < 60 then return minutes .. " min" end
    return string.format("%d h %02d min", floor(minutes / 60), minutes % 60)
end

------------------------------------------------------------------------------
-- Mouse and keys

-- Whether something in front of the page takes the mouse: a question or a dialog (`blocked`), or an open
-- list, which says so in each frame it draws in (`listOpen`, and `listWas` for the frame after).
local blocked, listOpen, listWas = false, false, false

---An open list draws over the page this frame.
function PageKit.coverPage()
    listOpen = true
end

---@return boolean whether a list is open over the page: it closes itself on Escape
function PageKit.hasList()
    return listOpen
end

---@return boolean covered whether something is in front of the page, or was in the last frame
function PageKit.isCovered()
    return blocked or listOpen or listWas
end

---Whether the mouse is in the container just begun, over it or over anything in it (`Style.hover` is only
---the topmost piece's), with nothing in front of the page.
---@return boolean
function PageKit.mouseIn()
    if PageKit.isCovered() then return false end
    local pos, size, mouse = Gui:containerPos(), Gui:containerSize(), Input:mouse():position()
    return mouse.x >= pos.x and mouse.x < pos.x + size.x and mouse.y >= pos.y and mouse.y < pos.y + size.y
end

---@class PageKeys what the keys and the gamepad ask of a screen this frame
---@field up boolean
---@field down boolean
---@field left boolean
---@field right boolean
---@field enter boolean
---@field space boolean
---@field escape boolean the Escape key
---@field back boolean the gamepad's B
---@field nextTab boolean
---@field previousTab boolean
---@field mouseMoved boolean

local keys = {}
local holding = { up = 0, down = 0, left = 0, right = 0 }
local lastMouse = { x = 0, y = 0 }
local fresh, polledAt = true, 0

---A screen has just opened: the press that opened it is none of its own.
function PageKit.opened()
    fresh = true
end

---@param name string
---@param key integer
---@param pad integer
---@param dt number
---@return boolean
local function arrow(name, key, pad, dt)
    if Input:isPressed(key) or Input:isPressed(pad) then
        holding[name] = REPEAT_AFTER
        return true
    end
    if not (Input:isDown(key) or Input:isDown(pad)) then return false end
    holding[name] = holding[name] - dt
    if holding[name] > 0 then return false end
    holding[name] = REPEAT_EVERY
    return true
end

---Reads the keys for the screen shown: once a frame, as it draws.
---@param covered boolean|nil something in front of the screen takes them and the mouse
---@return PageKeys
function PageKit.keys(covered)
    blocked, listWas, listOpen = covered == true, listOpen, false
    local now = Engine:getTime()
    local dt = min(0.1, now - polledAt)
    polledAt = now
    local mouse = Input:mouse():position()
    keys.mouseMoved = mouse.x ~= lastMouse.x or mouse.y ~= lastMouse.y
    lastMouse.x, lastMouse.y = mouse.x, mouse.y
    -- (what is typed into a field is the field's)
    local on = not (fresh or blocked or listWas or Gui:hasActiveInput())
    fresh = false
    keys.up = on and arrow("up", Button.KeyboardUp, Button.GamepadDPadUp, dt)
    keys.down = on and arrow("down", Button.KeyboardDown, Button.GamepadDPadDown, dt)
    keys.left = on and arrow("left", Button.KeyboardLeft, Button.GamepadDPadLeft, dt)
    keys.right = on and arrow("right", Button.KeyboardRight, Button.GamepadDPadRight, dt)
    keys.enter = on and (Input:isPressed(Button.KeyboardEnter) or Input:isPressed(Button.KeyboardNumpadEnter)
        or Input:isPressed(Button.GamepadSouth))
    keys.space = on and Input:isPressed(Button.KeyboardSpace)
    keys.escape = on and Input:isPressed(Button.KeyboardEscape)
    keys.back = on and Input:isPressed(Button.GamepadEast)
    keys.nextTab = on and (Input:isPressed(Button.KeyboardE) or Input:isPressed(Button.GamepadRightTrigger))
    keys.previousTab = on and (Input:isPressed(Button.KeyboardQ) or Input:isPressed(Button.GamepadLeftTrigger))
    return keys
end

------------------------------------------------------------------------------
-- Small pieces

-- The arrow keys' pictures.
local ARROWS = { ["↑"] = I.ArrowUp, ["↓"] = I.ArrowDown, ["←"] = "\u{f060}", ["→"] = "\u{f061}" }

---Adds a key as it looks on the keyboard.
---@param text string its name, or an arrow
function PageKit.keyCap(text)
    Gui:beginStackContainer()
    Gui:setFixedHeight(20)
    Gui:setMinWidth(20)
    Gui:setPadding(6, 0)
    Gui:setBackgroundColor(C.Raise)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(C.Line2)
    if ARROWS[text] then Style.icon(ARROWS[text], 9, C.Ink2) else Style.text(text, 11, C.Ink2, F.Medium) end
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:endContainer()
end

---Adds what keys do, in a row: `{ { "Enter", "choose" }, … }`; several keys of one meaning are a list.
---@param hints { [1]: string|string[], [2]: string }[]
---@param ink Color|nil of the words
function PageKit.hints(hints, ink)
    for i, hint in ipairs(hints) do
        if i > 1 then Style.gap(10) end
        if type(hint[1]) == "table" then
            for _, key in ipairs(hint[1]) do PageKit.keyCap(key) end
        else
            PageKit.keyCap(hint[1])
        end
        Style.text(hint[2], 12, ink or C.Ink3, F.Regular)
    end
end

---Adds an icon that can be clicked, without a frame.
---@param icon string
---@param size number
---@param ink Color
---@return boolean clicked
local function plainIcon(icon, size, ink)
    Gui:beginStackContainer()
    Gui:setFixedSize(24, 24)
    local hover = Style.hover()
    Style.icon(icon, size, hover and C.Ink or ink)
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:endContainer()
    return hover and Style.pressed()
end

-- The room of the playing track's sign and name: as wide for every name and for none, with the sign at its left,
-- so that nothing in the line moves as tracks change. A longer name is cut.
local TRACK_W, TRACK_CHARS = 320, 46
-- The name shown last: it stays until the next track's is there.
local lastTitle = ""

---Adds the track that plays, with buttons for the one before and the next.
---@param onScene boolean|nil brighter, for a screen without a panel
function PageKit.music(onScene)
    lastTitle = MusicPlayer:currentTitle() or lastTitle
    local title = lastTitle
    if title == "" and #MusicPlayer.trackList == 0 then return end
    if #title > TRACK_CHARS then title = title:sub(1, TRACK_CHARS - 1) .. "…" end
    local ink = onScene and C.Ink2 or C.Ink3
    Gui:beginHorizontalContainer()
    Gui:setFixedSize(TRACK_W, 24)
    Gui:setSpacing(8)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    Style.icon("\u{f001}", 11, ink)
    Style.text(title, 12, onScene and C.Ink or C.Ink2, F.Regular)
    Style.fill()
    Gui:endContainer()
    if plainIcon("\u{f048}", 10, ink) then MusicPlayer:step(-1) end
    if plainIcon("\u{f051}", 10, ink) then MusicPlayer:step(1) end
end

---The line at a screen's lower right: what the keys do, and the music.
---@param ctx PageContext
---@param hints { [1]: string|string[], [2]: string }[]|nil
---@param onScene boolean|nil brighter, for a screen without a panel (over `footShade`)
function PageKit.footLine(ctx, hints, onScene)
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Bottom)
    Gui:setMarginEx(0, 0, 48, 12)
    Gui:setFixedHeight(24)
    Gui:setSpacing(8)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    if hints then
        PageKit.hints(hints, onScene and C.Ink)
        Style.gap(4)
        Style.rect(1, 14, C.Line)
        Style.gap(4)
    end
    PageKit.music(onScene)
    Gui:endContainer()
end

------------------------------------------------------------------------------
-- The scenic list

---@class ScenicItem
---@field title string in capitals
---@field about string|fun(): string|nil the line under the list while it is picked
---@field run fun()
---@field visible fun(): boolean|nil

local ITEM_H, ITEM_W = 44, 460

---The items shown now, in `state.shown`.
---@param state { picked: integer, shown: ScenicItem[] }
---@param items ScenicItem[]
local function refresh(state, items)
    local shown = state.shown
    for i = #shown, 1, -1 do shown[i] = nil end
    for _, item in ipairs(items) do
        if not item.visible or item.visible() then shown[#shown + 1] = item end
    end
    state.picked = max(1, min(#shown, state.picked))
end

---Draws a list of large words over the scene, with a line about the picked one under it, and runs the item
---clicked or entered. It stands at the window's left edge, whatever the window's shape.
---@param ctx PageContext
---@param state { picked: integer, shown: ScenicItem[] }
---@param items ScenicItem[]
---@param pageKeys PageKeys
---@param x number
---@param y number
---@param alpha number|nil how much of it shows (1)
function PageKit.scenicList(ctx, state, items, pageKeys, x, y, alpha)
    refresh(state, items)
    local shown, run = state.shown, nil
    if pageKeys.up then state.picked = (state.picked - 2) % #shown + 1 end
    if pageKeys.down then state.picked = state.picked % #shown + 1 end
    if pageKeys.up or pageKeys.down then ScreenEvents:report("step") end
    if pageKeys.enter then run = shown[state.picked] end
    local left = x - (1 - (alpha or 1)) * 40
    for i, item in ipairs(shown) do
        PageKit.beginRow({ ox = 0, oy = ctx.oy }, left - 24, y + (i - 1) * ITEM_H, ITEM_W, ITEM_H)
        local hover = Style.hover()
        if hover then ScreenEvents:hover(item.title) end
        if hover and pageKeys.mouseMoved then state.picked = i end
        if hover and Style.pressed() then run = item end
        local on = state.picked == i
        Style.rect(4, 22, on and faded(C.Holo, alpha) or C.Clear)
        Style.gap(20)
        PageKit.spaced(item.title, 18, 0.16, faded(on and C.Ink or LIST_INK, alpha), F.Medium)
        Gui:endContainer()
    end
    local foot = y + #shown * ITEM_H + 18
    MenuStyle.beginAt({ ox = 0, oy = ctx.oy }, left, foot, 560, 48)
    Gui:strokeBetween(faded(C.Line2, alpha), 0, 0, 1, 0, 0, 1)
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setStrokeFade(0, 60, 560)
    local picked = shown[state.picked]
    local about = picked and picked.about
    if type(about) == "function" then about = about() end
    if about then
        Style.text(about, 15, faded(C.Ink2, alpha), F.Regular)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:setMarginEx(0, 8, 0, 0)
    end
    Gui:endContainer()
    if run then
        MenuStyle.playClick()
        run.run()
    end
end

---Darkens the scene's left side, for the list to read over whatever is there.
---@param ctx PageContext
---@param alpha number|nil
function PageKit.leftShade(ctx, alpha)
    MenuStyle.beginAt({ ox = 0, oy = 0 }, 0, 0, 1000, ctx.h)
    Gui:strokeBetween(faded(SIDE_SHADE, alpha), 0, 0.5, 1, 0.5, 0, ctx.h)
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setStrokeFade(0, 100, 960)
    Gui:endContainer()
end

---Darkens the scene's lower edge, for the keys and the music to read over a bright sky.
---@param ctx PageContext
---@param alpha number|nil
function PageKit.footShade(ctx, alpha)
    MenuStyle.beginAt({ ox = 0, oy = 0 }, 0, ctx.h - FOOT_H, ctx.w, FOOT_H)
    Gui:strokeBetween(faded(FOOT_SHADE, alpha), 0.5, 1, 0.5, 0, 0, ctx.w)
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setStrokeFade(0, 30, FOOT_H)
    Gui:endContainer()
end

---The game's name, at its place on the scenic screens.
---@param ctx PageContext
function PageKit.masthead(ctx)
    local logo, place = MenuStyle.logo(), PageKit.LOGO
    local size = logo:getSize()
    local h = place.w * size.y / size.x
    MenuStyle.beginAt({ ox = 0, oy = ctx.oy }, place.x, place.y, place.w, h)
    Gui:image(logo)
    Gui:setImageSmooth(true)
    Gui:setFixedSize(place.w, h)
    Gui:endContainer()
end

---The game's build, at the window's lower left.
function PageKit.build()
    Gui:beginStackContainer()
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Bottom)
    Gui:setMarginEx(PageKit.LOGO.x, 0, 0, 12)
    Style.text("Build " .. tostring(Config.gameVersion), 12, C.Ink3, F.Number)
    Gui:endContainer()
end

------------------------------------------------------------------------------
-- The page

---@class MenuPageArgs
---@field title string in capitals
---@field subtitle string|fun(): string|nil after the title
---@field back fun()|nil what Back does
---@field escape boolean|(fun(): boolean)|nil Escape goes back (not where the game's own Escape does)
---@field blocked fun(): boolean|nil whether something is in front of the page
---@field cancel fun()|nil closes what is in front of the page: Escape and the gamepad's B there
---@field confirm fun()|nil says yes to it: Enter and the gamepad's A there
---@field header fun(keys: PageKeys)|nil adds the header's right side
---@field body fun(width: number, height: number, keys: PageKeys) adds the panel's left side
---@field side fun(width: number, height: number, keys: PageKeys)|nil adds the panel's right side
---@field sideWidth number|fun(): number|nil its width (560); 0: no right side
---@field footer fun(keys: PageKeys)|nil adds the panel's foot
---@field hints table|fun(): table what the keys do
---@field width number|nil the panel's width (1824), in the middle of the screen

local MARGIN, HEADER_Y, HEADER_H = 48, 34, 56
PageKit.PANEL = { x = MARGIN, y = 112, w = PageKit.WIDTH - 2 * MARGIN, h = PageKit.HEIGHT - 112 - MARGIN }
PageKit.FOOTER_H = 64

---@param args MenuPageArgs
---@return boolean whether the Escape key is the page's
local function escapes(args)
    local escape = args.escape
    if type(escape) == "function" then return escape() end
    return escape ~= false
end

---The keys for what is in front of the page.
---@param args MenuPageArgs
local function answer(args)
    if Gui:hasActiveInput() then return end -- (a field's own)
    if args.cancel and (Input:isPressed(Button.GamepadEast)
            or Input:isPressed(Button.KeyboardEscape) and escapes(args)) then
        args.cancel()
    elseif args.confirm and (Input:isPressed(Button.KeyboardEnter) or Input:isPressed(Button.KeyboardNumpadEnter)
            or Input:isPressed(Button.GamepadSouth)) then
        args.confirm()
    end
end

---@return boolean clicked
local function backButton()
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(40)
    Gui:setPadding(14, 0)
    Gui:setSpacing(10)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    local over = Style.hover()
    Gui:setBackgroundColor(over and C.Raise or C.Panel)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(C.Line2)
    Style.icon("\u{f053}", 11, C.Ink2)
    Style.text("Back", 15, C.Ink, F.Medium)
    PageKit.keyCap("Esc")
    Gui:endContainer()
    return over and Style.pressed()
end

---A screen's header: Back, the title, and what `args` adds. True: go back.
---@param args MenuPageArgs
---@param ctx PageContext
---@param pageKeys PageKeys
---@return boolean back
function PageKit.header(args, ctx, pageKeys)
    PageKit.beginRow(ctx, MARGIN, HEADER_Y, PageKit.WIDTH - 2 * MARGIN, HEADER_H, 18)
    local back = args.back and backButton()
    Style.rect(1, 28, C.Line)
    PageKit.spaced(args.title, 30, 0.18, C.Ink, F.Medium)
    local subtitle = args.subtitle
    if type(subtitle) == "function" then subtitle = subtitle() end
    if subtitle then Style.text(subtitle, 15, C.Ink3, F.Regular) end
    Style.fill()
    if args.header then args.header(pageKeys) end
    Gui:endContainer()
    return back or args.back ~= nil and (pageKeys.back or pageKeys.escape and escapes(args))
end

---Adds a column of the panel, `width` by `height`, and fills it.
---@param fill fun(width: number, height: number, keys: PageKeys)
---@param width number
---@param height number
---@param pageKeys PageKeys
local function column(fill, width, height, pageKeys)
    Gui:beginVerticalContainer()
    Gui:setFixedSize(width, height)
    Gui:setClipping(true)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Stretch)
    fill(width, height, pageKeys)
    Gui:endContainer()
end

---A full screen page of the menu: a header with Back and the title, one panel with a column for what the
---page is for and one about what is picked, its foot with the page's actions, and what the keys do.
---@param args MenuPageArgs
---@return table widget
function PageKit.page(args)
    return {
        state = {},
        render = function()
            local covered = args.blocked ~= nil and args.blocked()
            if covered then answer(args) end
            local pageKeys = PageKit.keys(covered)
            local ctx = PageKit.begin(true)
            local back = PageKit.header(args, ctx, pageKeys)

            local panel = PageKit.PANEL
            local w = args.width or panel.w
            local h = panel.h - 2 - (args.footer and PageKit.FOOTER_H + 1 or 0)
            local side = args.sideWidth or 560
            if type(side) == "function" then side = side() end
            if not args.side then side = 0 end
            MenuStyle.beginAt(ctx, (PageKit.WIDTH - w) / 2, panel.y, w, panel.h)
            Style.beginPanel(w, panel.h)
            Gui:beginHorizontalContainer()
            Gui:setFixedHeight(h)
            column(args.body, w - 2 - side, h, pageKeys)
            if side > 0 then
                Style.rect(1, h, C.Line)
                column(args.side, side - 1, h, pageKeys)
            end
            Gui:endContainer()
            if args.footer then
                Style.rule(C.Line)
                Gui:beginHorizontalContainer()
                Gui:setFixedHeight(PageKit.FOOTER_H)
                Gui:setPadding(20, 0)
                Gui:setSpacing(14)
                Gui:setChildrenVerticalAlignment(AlignVertical.Center)
                args.footer(pageKeys)
                Gui:endContainer()
            end
            Style.endPanel()
            Gui:endContainer()

            local hints = args.hints
            if type(hints) == "function" then hints = hints() end
            PageKit.footLine(ctx, hints)
            Gui:endContainer()
            if back then
                MenuStyle.playClick("back")
                args.back()
            end
        end,
    }
end

---Adds a page's button for its foot; `key` shows the key that does the same.
---@param title string
---@param look DockedButtonLook|nil
---@param key string|nil
---@return boolean clicked
---@return boolean hovered
function PageKit.action(title, look, key)
    look = look or Style.Button.Plain
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(40)
    Gui:setPadding(18, 0)
    Gui:setSpacing(10)
    Gui:setChildrenVerticalAlignment(AlignVertical.Center)
    local hovered = Style.hover()
    local over = look ~= Style.Button.Off and hovered
    if over then ScreenEvents:hover(title) end
    Gui:setBackgroundColor(over and look.hover or look.ground)
    Gui:setBorderWidth(1)
    Gui:setBorderColor(look.border)
    Style.text(title, 15, look.text, F.Medium)
    if key then PageKit.keyCap(key) end
    Gui:endContainer()
    if not (over and Style.pressed()) then return false, hovered end
    MenuStyle.playClick(look == Style.Button.Primary and "confirm" or nil)
    return true, hovered
end

---Adds what the panel's right side says: a title over a text, and a dim line under it.
---@param width number
---@param title string
---@param text string|nil
---@param note string|nil
function PageKit.about(width, title, text, note, picture)
    Gui:beginVerticalContainer()
    Gui:setPadding(28, 26)
    Gui:setSpacing(12)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Left)
    Style.wrapped(title, 20, C.Ink, F.Medium, width - 56)
    if text and text ~= "" then Style.wrapped(text, 15, C.Ink2, F.Regular, width - 56) end
    if note then Style.wrapped(note, 13, C.Ink3, F.Regular, width - 56) end
    if picture then picture(width - 56) end
    Gui:endContainer()
end

return PageKit
