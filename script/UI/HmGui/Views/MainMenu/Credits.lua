---@type UIView
local CreditsView = UICore.View {
    name = "Credits",
    noDarken = true -- the page darkens the scene itself
}

---@type UIRouter
local UIRouter = require("UI.HmGui.UICore.UIRouter")
local MenuStyle = require("UI.HmGui.Styles.MenuStyle")
local Style = require("UI.HmGui.Views.Gameplay.Docked.Style")
local PageKit = require("UI.HmGui.Components.MainMenu.Pages.PageKit")

local C, F = Style.Color, Style.Font

function CreditsView:onInput() end
function CreditsView:onUpdate(dt) end
function CreditsView:onViewOpen(isPageOpen) PageKit.opened() end
function CreditsView:onViewClose(isPageClose) end

-- The groups' order; those not named here follow, by name.
local HEADER_ORDER = { "BASED ON THE IDEAS & WORKS OF", "CURRENT MAINTAINERS", "CONTRIBUTORS" }

---The credits (Config/Credits.lua) as lines: a heading for each group, then each run of people with the
---same role under that role.
---@return { kind: string, text: string }[]
local function creditLines()
    local headers, listed = {}, {}
    for _, header in ipairs(HEADER_ORDER) do
        if type(Config.credits[header]) == "table" then
            headers[#headers + 1] = header
            listed[header] = true
        end
    end
    local others = {}
    for header, people in pairs(Config.credits) do
        if type(people) == "table" and not listed[header] then others[#others + 1] = header end
    end
    table.sort(others)
    for _, header in ipairs(others) do headers[#headers + 1] = header end

    local lines = {}
    for _, header in ipairs(headers) do
        lines[#lines + 1] = { kind = "heading", text = MenuStyle.sentenceCase(header) }
        local lastRole
        for _, person in ipairs(Config.credits[header]) do
            if person.teams and person.teams ~= lastRole then
                lines[#lines + 1] = { kind = "role", text = person.teams }
                lastRole = person.teams
            end
            lines[#lines + 1] = { kind = "name", text = person.name }
        end
    end
    return lines
end

local lines = creditLines()

local WIDTH, LINE_H = 1000, 36
-- How each kind of line is set: size, colour, face.
local LOOK = {
    heading = { 24, C.Holo, F.Medium },
    role = { 13, C.Ink3, F.Regular },
    name = { 18, C.Ink, F.Medium },
}

CreditsView:addContent(PageKit.page {
    title = "CREDITS",
    back = function() UIRouter:getCurrentPage():setView("Main") end,
    width = WIDTH,
    hints = { { "Esc", "back" } },
    body = function(width)
        Style.gap(nil, 20)
        local first, last = Style.beginList("menu-credits", #lines, LINE_H)
        for i = first, last do
            local look = LOOK[lines[i].kind]
            Style.cell(lines[i].text, width, look[1], look[2], look[3], AlignHorizontal.Center, LINE_H)
        end
        Style.endList("menu-credits")
    end,
})

return CreditsView
