---@type UIView
local CreditsView = UICore.View {
    name = "Credits",
    noDarken = true -- the modal carries its own background
}

local Cache = require("Render.Cache")
---@type UIRouter
local UIRouter = require("UI.HmGui.UICore.UIRouter")
local MenuStyle = require("UI.HmGui.Styles.MenuStyle")

function CreditsView:onInput() end
function CreditsView:onUpdate(_dt) end
function CreditsView:onViewOpen(_isPageOpen) end
function CreditsView:onViewClose(_isPageClose) end

local function switchToMainScreen()
    UIRouter:getCurrentPage():setView("Main")
end

function CreditsView:onBack()
    switchToMainScreen()
end

-- The credits (Config/Credits.lua) as lines: a heading per group, then each
-- run of people with the same role under that role as a subheading.
local headerOrder = { "BASED ON THE IDEAS & WORKS OF", "MAINTAINERS", "CONTRIBUTORS" }

---@return { kind: string, text: string }[]
local function creditLines()
    ---@type string[]
    local headers = {}
    ---@type table<string, boolean>
    local listed = {}
    for _, header in ipairs(headerOrder) do
        if type(Config.credits[header]) == "table" and #Config.credits[header] > 0 then
            headers[#headers + 1] = header
            listed[header] = true
        end
    end
    ---@type string[]
    local others = {}
    for header, people in pairs(Config.credits) do
        if type(people) == "table" and #people > 0 and not listed[header] then others[#others + 1] = header end
    end
    table.sort(others)
    for _, header in ipairs(others) do headers[#headers + 1] = header end

    ---@type { kind: string, text: string }[]
    local lines = {}
    for _, header in ipairs(headers) do
        lines[#lines + 1] = { kind = "heading", text = MenuStyle.sentenceCase(header) }
        ---@type string|nil
        local lastRole = nil
        local group = Config.credits[header] --[[@as { name: string, teams?: string }[] ]]
        for _, person in ipairs(group) do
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

local MODAL_W = 590

local creditsList = UIComponent.MenuRaw {
    x = 0, y = 180, w = MODAL_W, h = 730,
    fn = function(_ctx)
        local C = MenuStyle.color
        Gui:beginVerticalContainer()
        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Top)
        Gui:setChildrenAlignment(AlignHorizontal.Center, AlignVertical.Top)
        for _, line in ipairs(lines) do
            if line.kind == "heading" then
                Gui:text(line.text, MenuStyle.fontOf("light", 37), C.heading)
                Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Top)
                Gui:setMarginEx(0, 16, 0, 4)
            elseif line.kind == "role" then
                Gui:text(line.text, MenuStyle.fontOf("light", 27), C.subheading)
                Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Top)
                Gui:setMarginEx(0, 8, 0, 2)
            else
                Gui:text(line.text, MenuStyle.fontOf("light", 25), C.text)
                Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Top)
                Gui:setMarginEx(0, 3, 0, 3)
            end
        end
        Gui:endContainer()
    end
}

CreditsView:addContent(UIComponent.MenuScreen {
    contents = {
        UIComponent.MenuPanel {
            x = 705, y = 55, w = MODAL_W, h = 1010, band = 172,
            contents = {
                UIComponent.MenuRaw {
                    x = 0, y = 52, w = MODAL_W, h = 76,
                    fn = function()
                        Gui:beginVerticalContainer()
                        Gui:setAlignment(AlignHorizontal.Stretch, AlignVertical.Center)
                        Gui:setChildrenAlignment(AlignHorizontal.Center, AlignVertical.Center)
                        Gui:setSpacing(8)
                        Gui:text("M E R I D I A N", Cache.Font("RobotoLight", 52) --[[@as Font]], MenuStyle.color.textHover)
                        Gui:beginStackContainer()
                        Gui:setFixedSize(220, 2)
                        Gui:setBackgroundColor(MenuStyle.color.heading)
                        Gui:endContainer()
                        Gui:endContainer()
                    end
                },
                UIComponent.MenuClose { x = MODAL_W - 48, y = 6, callback = switchToMainScreen },
                creditsList,
                UIComponent.MenuButton { x = 226, y = 930, w = 138, h = 44, size = 26, title = "Close", callback = switchToMainScreen },
            }
        },
    }
})

return CreditsView
