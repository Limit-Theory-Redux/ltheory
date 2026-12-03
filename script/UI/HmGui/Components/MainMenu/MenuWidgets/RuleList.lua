local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local Common = require("UI.HmGui.Components.MainMenu.MenuWidgets.Common")
local HudModeIcons = require("UI.HmGui.Components.Hud.HudModeIcons")
local HudRuleRows = require("UI.HmGui.Components.Hud.HudRuleRows")
local HudRules = require("UI.HmGui.Components.Hud.HudRules")
local C = MenuStyle.color
local value, makeToolTip, widget, glyphButton = Common.value, Common.makeToolTip, Common.widget, Common.glyphButton

local BUTTON, BUTTON_GAP, EDGE = 31, 5, 7 -- the buttons at a row's right, and the space around them
local SIZE, NUMBER_SIZE, CODE_SIZE = 21, 17, 16
local BAD = Color(0.96, 0.45, 0.40, 1.00) -- a rule that doesn't read

local function faded(color, dim)
    if not dim then return color end
    return Color(color.r, color.g, color.b, color.a * 0.45)
end

---A font for a piece of a rule: "regular" for a name or value, "light" for
---the words between, "code" for a rule shown as its text. HmGui scales the
---design size it is drawn at; `s` gives it at the size it shows, to measure.
local function fontFor(kind, size, s)
    local px = math.max(6, math.floor(size * (s or 1) + 0.5))
    if kind == "code" then return Cache.Font("FiraMono", px) end
    return Cache.Font(MenuStyle.font[kind], px)
end

---How wide `text` shows in a font, in design pixels.
local function widthOf(text, kind, size, s)
    return fontFor(kind, size, s):getSize2(text).x / s
end

---Text `text` at design x in the current container, `w` at most (ending
---with "…" past that), centred on the row's height `h`.
local function textAt(text, font, color, x, w, h)
    Gui:beginStackContainer()
    Gui:setPosition(x, 0)
    Gui:setFixedHeight(h)
    Gui:text(text, font, color)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setMaxWidth(w)
    Gui:endContainer()
end

---A small arrow pointing right, `size` wide, centred on y.
local function arrowAt(x, y, size, color)
    local strokes = { { 0.1, 0.5, 0.9, 0.5 }, { 0.55, 0.2, 0.9, 0.5 }, { 0.55, 0.8, 0.9, 0.5 } }
    for _, st in ipairs(strokes) do
        Gui:strokeBetween(color, st[1], st[2], st[3], st[4], 0, 1.8)
        Gui:setFixedSize(size, size)
        Gui:setPosition(x, y - size / 2)
        Gui:setStrokeRoundCaps(true)
    end
end

---The list of HUD mode rules in Settings: a row per rule, from the top, each
---with its number, "When" and the rule in words (see HudRuleRows.phrase), an
---arrow to the mode it shows, and buttons to edit it, move it up or down and
---remove it. A rule that doesn't read shows as its text, in red. Rows are
---`h` high (a number or a function) and `pitch()` apart; while `dim()` they
---are faded (and still work).
---@param args { x: number, y: number, w: number, h: number|function|nil, pitch: fun(): number, rules: fun(): table[], conditions: fun(): table[], mode: fun(id: string): table|nil, dim: fun(): boolean, edit: fun(i: integer), move: fun(i: integer, by: integer), remove: fun(i: integer), editTip: string|nil, upTip: string|nil, downTip: string|nil, removeTip: string|nil }
local function RuleList(args)
    local tips = {
        edit = makeToolTip(args.editTip), up = makeToolTip(args.upTip),
        down = makeToolTip(args.downTip), remove = makeToolTip(args.removeTip),
    }
    -- each rule's pieces and their widths, kept while the conditions and the scale stay
    local layouts, layoutsFor, layoutsAt = {}, nil, nil

    local function layoutOf(text, conditions, s)
        if conditions ~= layoutsFor or s ~= layoutsAt then
            layouts, layoutsFor, layoutsAt = {}, conditions, s
        end
        if layouts[text] then return layouts[text] end
        local ok = HudRules.compile(text, conditions).ok
        local pieces = { { text = "When ", kind = "light" } }
        for _, p in ipairs(HudRuleRows.phrase(text, conditions)) do
            local kind = p.code and "code" or (p.strong and "regular" or "light")
            pieces[#pieces + 1] = { text = p.text, kind = kind, strong = p.strong, code = p.code }
        end
        for _, p in ipairs(pieces) do
            local size = p.kind == "code" and CODE_SIZE or SIZE
            p.font = fontFor(p.kind, size)
            p.w = widthOf(p.text, p.kind, size, s)
        end
        layouts[text] = { pieces = pieces, ok = ok }
        return layouts[text]
    end

    return widget(function(self, ctx)
        local rules, conditions = args.rules(), args.conditions()
        local pitch, dim, h = args.pitch(), args.dim(), value(args.h) or 44
        local size = math.min(BUTTON, h - 8)
        local buttonsX = args.w - EDGE - 4 * size - 3 * BUTTON_GAP
        for i, rule in ipairs(rules) do
            local y = args.y + (i - 1) * pitch
            MenuStyle.beginAt(ctx, args.x, y, args.w, h)
            Gui:setBackgroundColor(C.cell)
            Gui:setBorderWidth(1)
            Gui:setBorderColor(C.bandRule)
            textAt(tostring(i), fontFor("light", NUMBER_SIZE), faded(C.dim, dim), 14, 30, h)
            -- the mode, at the right before the buttons
            local mode = args.mode(rule.mode)
            local name = mode and mode.name or rule.mode
            local nameW = math.min(170, widthOf(name, "regular", SIZE, ctx.s))
            local nameX = buttonsX - 14 - nameW
            textAt(name, fontFor("regular", SIZE), faded(C.text, dim), nameX, nameW + 4, h)
            HudModeIcons.draw(mode and mode.icon or "", nameX - 17, h / 2, 24, faded(C.text, dim))
            local arrowX = nameX - 34 - 18
            arrowAt(arrowX, h / 2, 14, faded(C.dim, dim))
            -- the rule in words, cut where the arrow starts
            local layout = layoutOf(rule.when or "", conditions, ctx.s)
            local x, right = 40, arrowX - 10
            for _, p in ipairs(layout.pieces) do
                if x >= right then break end
                local color = p.code and (layout.ok and C.text or BAD) or (p.strong and C.text or C.dim)
                textAt(p.text, p.font, faded(color, dim), x, right - x, h)
                x = x + p.w
            end
            -- the buttons
            local by = (h - size) / 2
            local function button(k, glyph, enabled)
                return glyphButton(MenuStyle.inside(ctx), buttonsX + (k - 1) * (size + BUTTON_GAP), by, size,
                    glyph, enabled, tips[glyph])
            end
            local edit, up, down, remove = button(1, "edit", true), button(2, "up", i > 1),
                button(3, "down", i < #rules), button(4, "remove", true)
            Gui:endContainer()
            if edit then args.edit(i) end
            if up then args.move(i, -1) end
            if down then args.move(i, 1) end
            if remove then args.remove(i) end
        end
    end)
end

-- Add to the global UIComponent table
UIComponent.MenuRuleList = RuleList

return RuleList
