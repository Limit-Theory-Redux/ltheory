---@type UIView
local CreditsView = UICore.View {
    name = "Credits",
    noDarken = true -- the screen darkens the scene itself
}

---@type UIRouter
local UIRouter = require("UI.HmGui.UICore.UIRouter")
local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local PageKit = require("UI.HmGui.Components.MainMenu.Pages.PageKit")

local C, F = Style.Color, Style.Font
local min, max, floor = math.min, math.max, math.floor

-- The names are a title sequence: one card to a group, between the intro's cinema bars, each coming in,
-- standing and going, round and round. Times are seconds.
local BARS_IN, FADE_OUT = 0.9, 0.5
local STANDS, HERO_STANDS = 6, 10
local LETTER_EVERY, LETTER_SECONDS, NAME_EVERY = 0.035, 0.5, 0.14
-- When a card's title, its line and its first name start to come.
local TITLE_AT, LINE_AT, NAMES_AT = 0.1, 0.35, 0.55
-- A grid's names side by side and line under line; more go on to a further card.
local ACROSS, LINES, CELL_W = 3, 6, 440
local LINE_W, TEXT_W = 420, 860
-- The marks under the stage, one to a card.
local MARK_W, MARK_GAP = 56, 8
local WHEEL_EVERY = 0.25

---@class CreditsCard
---@field title string
---@field people table[]
---@field hero boolean|nil one name, large, over its `about` text
---@field about string|nil
---@field grid boolean|nil
---@field foot string|nil
---@field stands number

---@type CreditsCard[]
local cards = {}
local state = { card = 1, age = 0, open = 0, paused = false, at = 0, wheel = 0 }

---The cards of the groups, in their order.
local function deal()
    cards = {}
    for _, group in ipairs(Config.credits) do
        local per = group.grid and ACROSS * LINES or max(1, #group.names)
        for first = 1, #group.names, per do
            local people = {}
            for i = first, min(#group.names, first + per - 1) do people[#people + 1] = group.names[i] end
            cards[#cards + 1] = {
                title = group.title:upper(), people = people, hero = group.lead, about = group.about,
                grid = group.grid, foot = group.foot, stands = group.lead and HERO_STANDS or STANDS,
            }
        end
    end
end

---0 before `from`, 1 `seconds` later, smooth between.
---@return number
local function ease(at, from, seconds)
    local u = max(0, min(1, (at - from) / seconds))
    return u * u * u * (u * (u * 6 - 15) + 10)
end

---@param color Color
---@param alpha number
---@return Color
local function faded(color, alpha) return Color(color.r, color.g, color.b, color.a * alpha) end

---@param by integer cards on, or back when negative
local function step(by)
    state.card = (state.card - 1 + by) % #cards + 1
    state.age = 0
end

---@return integer
function CreditsView:getCard() return state.card end

---@return integer
function CreditsView:getCardCount() return #cards end

---Shows a card and holds the sequence there.
---@param index integer
---@param age number|nil seconds into the card; nil: all of it has come in
function CreditsView:setCard(index, age)
    state.card, state.paused, state.open = index, true, BARS_IN
    state.age = age or cards[index].stands - FADE_OUT
end

function CreditsView:onInput() end
function CreditsView:onUpdate(dt) end
function CreditsView:onViewOpen(isPageOpen)
    deal()
    state.card, state.age, state.open, state.paused, state.wheel = 1, 0, 0, false, 0
    state.at = Engine:getTime()
    PageKit.opened()
end
function CreditsView:onViewClose(isPageClose) end

---Adds a line of text whose letters rise into place one after another.
---@param text string
---@param size number
---@param spacing number of the size
---@param color Color
---@param since number seconds since its first letter started
---@param alpha number
local function rising(text, size, spacing, color, since, alpha)
    Gui:beginHorizontalContainer()
    Gui:setFixedHeight(floor(size * 1.45))
    Gui:setSpacing(spacing * size)
    Gui:setChildrenVerticalAlignment(AlignVertical.Top)
    local i = 0
    for letter in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        if letter == " " then
            Style.gap(size * 0.22)
        else
            local u = ease(since, i * LETTER_EVERY, LETTER_SECONDS)
            Style.text(letter, size, faded(color, u * alpha), F.Medium)
            Gui:setMarginEx(0, (1 - u) * size * 0.4, 0, 0)
        end
        i = i + 1
    end
    Gui:endContainer()
end

---Adds a dim text, centred, that fades in.
local function quiet(text, size, color, since, alpha)
    Style.wrapped(text, size, faded(color, ease(since, 0, 0.8) * alpha), F.Regular, TEXT_W)
    Gui:setTextAlign(AlignHorizontal.Center)
end

---A card's title, tracking in from wide, over a line that runs out from its middle.
---@param card CreditsCard
local function title(card, age, alpha)
    local u = ease(age, TITLE_AT, 1.2)
    PageKit.spaced(card.title, 18, 0.34 + 0.3 * (1 - u), faded(C.Holo, u * alpha), F.Medium)
    Gui:beginStackContainer()
    Gui:setFixedSize(LINE_W, 1)
    Style.rect(max(1, LINE_W * ease(age, LINE_AT, 0.9)), 1, faded(C.Line2, alpha))
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:endContainer()
end

---@param card CreditsCard
local function names(card, age, alpha)
    local size = card.hero and 104 or card.grid and 30 or 46
    local across = card.grid and ACROSS or 1
    for first = 1, #card.people, across do
        Gui:beginHorizontalContainer()
        for i = first, min(#card.people, first + across - 1) do
            local person, since = card.people[i], age - NAMES_AT - (i - 1) * NAME_EVERY
            Gui:beginVerticalContainer()
            if card.grid then Gui:setFixedWidth(CELL_W) end
            Gui:setSpacing(2)
            Gui:setChildrenHorizontalAlignment(AlignHorizontal.Center)
            rising(person.name, size, card.hero and 0.08 or 0.04, C.Ink, since, alpha)
            if person.note then quiet(person.note, 17, C.Ink3, since - 0.4, alpha) end
            Gui:endContainer()
        end
        Gui:endContainer()
        if not card.grid then Style.gap(nil, 14) end
    end
end

---The card in the middle of the stage.
---@param ctx PageContext
---@param bar number the cinema bars' height
---@return boolean clicked
local function stage(ctx, bar)
    local card, age = cards[state.card], state.age
    local alpha = state.paused and 1 or 1 - ease(age, card.stands - FADE_OUT, FADE_OUT)
    MenuStyle.beginAt({ ox = ctx.ox, oy = 0 }, 0, bar, PageKit.WIDTH, ctx.h - 2 * bar)
    local clicked = PageKit.mouseIn() and Style.pressed()
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Stretch)
    Gui:setSpacing(22)
    Gui:setChildrenHorizontalAlignment(AlignHorizontal.Center)
    Style.fill()
    title(card, age, alpha)
    Style.gap(nil, 10)
    names(card, age, alpha)
    if card.about then
        Style.gap(nil, 8)
        quiet(card.about, 20, C.Ink2, age - NAMES_AT - 0.9, alpha)
    end
    if card.foot then
        Style.gap(nil, 18)
        quiet(card.foot, 14, C.Ink3, age - NAMES_AT - 0.9, alpha)
    end
    Style.fill()
    Gui:endContainer()
    Gui:endContainer()
    return clicked
end

---The marks under the stage: where the sequence is, how long the card still stands, and a way to another.
---@return integer|nil clicked
local function marks(ctx, bar)
    local width = #cards * MARK_W + (#cards - 1) * MARK_GAP
    local clicked
    PageKit.beginRow({ ox = ctx.ox, oy = 0 }, (PageKit.WIDTH - width) / 2, ctx.h - bar - 44, width, 24, MARK_GAP)
    for i = 1, #cards do
        Gui:beginStackContainer()
        Gui:setFixedSize(MARK_W, 24)
        local over = PageKit.mouseIn()
        Style.rect(MARK_W, 3, over and C.Line2 or C.Line)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        if i == state.card then
            Style.rect(max(1, MARK_W * min(1, state.age / cards[i].stands)), 3, C.Holo)
            Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        end
        Gui:endContainer()
        if over and Style.pressed() then clicked = i end
    end
    Gui:endContainer()
    return clicked
end

---@param keys PageKeys
---@param clicked boolean on the stage
---@param mark integer|nil clicked
local function control(keys, clicked, mark)
    local by = 0
    if keys.right or keys.down or keys.enter then by = 1 end
    if keys.left or keys.up then by = -1 end
    local wheel = Input:mouse():scroll().y
    local now = Engine:getTime()
    if wheel ~= 0 and now - state.wheel > WHEEL_EVERY then
        state.wheel, by = now, wheel > 0 and -1 or 1
    end
    -- (the click that opened the screen is not one on it)
    if clicked and state.open > 0.2 then by = 1 end
    if keys.space then state.paused = not state.paused end
    if mark then
        MenuStyle.playClick()
        state.card, state.age = mark, 0
    elseif by ~= 0 then
        step(by)
    end
end

---Moves the sequence on by the frame's time.
local function advance()
    local now = Engine:getTime()
    local dt = min(0.1, now - state.at)
    state.at = now
    state.open, state.age = state.open + dt, state.age + dt
    local card = cards[state.card]
    if state.paused then
        state.age = min(state.age, card.stands - FADE_OUT)
    elseif state.age >= card.stands then
        step(1)
    end
end

local function toMain() UIRouter:getCurrentPage():setView("Main") end

CreditsView:addContent({
    state = {},
    render = function()
        advance()
        local keys = PageKit.keys()
        local ctx = PageKit.begin(true)
        local letterbox = Config.render.intro.letterbox
        local bar = max(0, (ctx.h - ctx.w / letterbox) / 2)
        local shown = bar * ease(state.open, 0, BARS_IN)
        for _, y in ipairs({ 0, ctx.h - shown }) do
            MenuStyle.beginAt({ ox = 0, oy = 0 }, 0, y, ctx.w, shown)
            Gui:setBackgroundColor(Color(0, 0, 0, 1))
            Gui:endContainer()
        end
        local clicked = stage(ctx, bar)
        local mark = marks(ctx, bar)
        local back = PageKit.header({ title = "CREDITS", back = toMain }, ctx, keys)
        PageKit.footLine(ctx, {
            { { "←", "→" }, "previous, next" },
            { "Space", state.paused and "play" or "pause" },
            { "Esc", "back" },
        })
        Gui:endContainer()
        if back then
            MenuStyle.playClick()
            toMain()
        else
            control(keys, clicked, mark)
        end
    end,
})

return CreditsView
