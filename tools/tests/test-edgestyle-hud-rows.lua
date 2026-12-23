--[[----------------------------------------------------------------------------
  test-edgestyle-hud-rows: headless regression test for EdgeStyle.splitRow,
  EdgeStyle font floor enforcement across 0.7x/1.0x/1.3x HUD scales, UTF-8-safe
  truncation, and Gameplay view guardrails (no local clip() helpers or direct
  Cache.Font bypasses).

  Usage:
      luajit tools/tests/test-edgestyle-hud-rows.lua

  Exit status 1 on any assertion failure.
------------------------------------------------------------------------------]]

---@type string
local repoRoot = (function()
    local thisFile = debug.getinfo(1, "S").source:gsub("^@", "")
    local dir = thisFile:match("^(.*)[/\\]tools[/\\]tests[/\\]test%-edgestyle%-hud%-rows%.lua$")
    return dir or "."
end)()

package.path = table.concat({
    repoRoot .. "/script/?.lua",
    repoRoot .. "/script/?/__init__.lua",
    repoRoot .. "/tools/?.lua",
    package.path,
}, ";")

local HeadlessEnv = require("lib.headless_env")
HeadlessEnv.setup({ repoRoot = repoRoot, quietWarn = true })

local passed = 0
local failed = 0

---@param name string
---@param cond boolean
---@param detail? string
local function check(name, cond, detail)
    if cond then
        passed = passed + 1
    else
        failed = failed + 1
        io.stderr:write(string.format("FAIL: %s%s\n", name, detail and (" (" .. tostring(detail) .. ")") or ""))
    end
end

-- Mock UI globals for EdgeStyle
local viewport = { w = 1920, h = 1080 }
local gameStateUi = { hudScale = 1.0 }

HeadlessEnv.setGlobal("Window", {
    width = function() return viewport.w end,
    height = function() return viewport.h end,
})
HeadlessEnv.setGlobal("GameState", { ui = gameStateUi })
HeadlessEnv.setGlobal("AlignHorizontal", { Left = 1, Center = 2, Right = 3, Stretch = 4 })
HeadlessEnv.setGlobal("AlignVertical", { Top = 1, Center = 2, Bottom = 3, Stretch = 4, Default = 0 })
HeadlessEnv.setGlobal("FocusType", { Mouse = 1, Scroll = 2 })

--- Count UTF-8 codepoints in `s` for proportional mock font measurement.
---@param s string
---@return integer
local function utf8Len(s)
    local n, i, len = 0, 1, #s
    while i <= len do
        local b = s:byte(i) or 0
        local step = b >= 240 and 4 or (b >= 224 and 3 or (b >= 192 and 2 or 1))
        i = i + step
        n = n + 1
    end
    return n
end

---@type table<string, { name: string, size: number, getSize: fun(self: table<string, unknown>, s: string): { z: number } }>
local fontCache = {}
HeadlessEnv.setPreload("Render.Cache", function()
    return {
        ---@param name string
        ---@param size number
        Font = function(name, size)
            local key = name .. ":" .. tostring(size)
            if not fontCache[key] then
                local charW = size * 0.58
                fontCache[key] = {
                    name = name,
                    size = size,
                    ---@param _ table<string, unknown>
                    ---@param s string
                    ---@return { z: number }
                    getSize = function(_, s)
                        return { z = utf8Len(s) * charW }
                    end,
                }
            end
            return fontCache[key]
        end,
    }
end)
HeadlessEnv.setPreload("Shared.Audio.Sfx", function() return { hover = function() end, play = function() end } end)
HeadlessEnv.setPreload("UI.HmGui.Components.ScrollBar", function()
    return { anyHovered = function() return false end, drag = function() return nil end, draw = function() end, dragging = function() return false end, hovered = function() return false end }
end)
HeadlessEnv.setPreload("UI.HmGui.Components.Motion", function()
    return { press = function() return 0 end, mix = function(a) return a end }
end)

---@class (exact) RecordedNode
---@field kind string
---@field width number|nil
---@field height number|nil
---@field clipped boolean
---@field texts { text: string, size: number, widthPx: number }[]
---@field children RecordedNode[]

---@type RecordedNode[]
local nodeStack = {}
---@type RecordedNode[]
local rootNodes = {}

local function resetGuiLog()
    nodeStack = {}
    rootNodes = {}
end

---@param kind string
local function pushContainer(kind)
    ---@type RecordedNode
    local node = { kind = kind, width = nil, height = nil, clipped = false, texts = {}, children = {} }
    local parent = nodeStack[#nodeStack]
    if parent then
        parent.children[#parent.children + 1] = node
    else
        rootNodes[#rootNodes + 1] = node
    end
    nodeStack[#nodeStack + 1] = node
end

---@type number|nil
local mockContainerScale = nil

local mockGui = {
    beginHorizontalContainer = function() pushContainer("hbox") end,
    beginVerticalContainer = function() pushContainer("vbox") end,
    beginStackContainer = function() pushContainer("stack") end,
    endContainer = function()
        if #nodeStack > 0 then nodeStack[#nodeStack] = nil end
    end,
    ---@param _ table<string, unknown>
    ---@param w number
    setFixedWidth = function(_, w)
        local cur = nodeStack[#nodeStack]
        if cur then cur.width = w end
    end,
    ---@param _ table<string, unknown>
    ---@param w number
    ---@param h number
    setFixedSize = function(_, w, h)
        local cur = nodeStack[#nodeStack]
        if cur then
            cur.width = w
            cur.height = h
        end
    end,
    ---@param _ table<string, unknown>
    ---@param clipped boolean
    setClipping = function(_, clipped)
        local cur = nodeStack[#nodeStack]
        if cur then cur.clipped = clipped end
    end,
    setChildrenAlignment = function() end,
    setAlignment = function() end,
    ---@param _ table<string, unknown>
    ---@param s string
    ---@param font { size: number, getSize: fun(self: table<string, unknown>, s: string): { z: number } }
    text = function(_, s, font)
        local cur = nodeStack[#nodeStack]
        if cur then
            cur.texts[#cur.texts + 1] = {
                text = s,
                size = font.size,
                widthPx = font:getSize(s).z,
            }
        end
    end,
}
HeadlessEnv.setGlobal("Gui", mockGui)

local EdgeStyle = require("UI.HmGui.Styles.EdgeStyle")

--------------------------------------------------------------------------------
-- 1. EdgeStyle.effectiveSize floor across 0.7x, 1.0x, 1.3x HUD scales
--------------------------------------------------------------------------------
for _, scale in ipairs({ 0.7, 1.0, 1.3 }) do
    gameStateUi.hudScale = scale
    local eff10 = EdgeStyle.effectiveSize(10, scale)
    local eff12 = EdgeStyle.effectiveSize(12, scale)
    check(
        string.format("effectiveSize(10, %.1f) enforces >= 12px design and >= 11px effective", scale),
        eff10 >= EdgeStyle.MIN_DESIGN_PX and eff10 * scale >= EdgeStyle.MIN_EFFECTIVE_PX - 1e-6,
        string.format("eff10=%d onScreen=%.2f", eff10, eff10 * scale)
    )
    check(
        string.format("effectiveSize(12, %.1f) enforces >= 11px effective", scale),
        eff12 >= EdgeStyle.MIN_DESIGN_PX and eff12 * scale >= EdgeStyle.MIN_EFFECTIVE_PX - 1e-6,
        string.format("eff12=%d onScreen=%.2f", eff12, eff12 * scale)
    )
end

--------------------------------------------------------------------------------
-- 1b. Omitted scale resolves from active Gui:containerScale() before hudScale()
--------------------------------------------------------------------------------
do
    viewport.w, viewport.h = 1920, 1080
    gameStateUi.hudScale = 0.5

    -- Without Gui:containerScale, falls back to EdgeStyle.hudScale() (0.5 -> 22px)
    rawset(mockGui, "containerScale", nil)
    check("effectiveSize(12) falls back to hudScale when containerScale unavailable",
        EdgeStyle.effectiveSize(12) == 22,
        string.format("got=%d", EdgeStyle.effectiveSize(12)))
    check("textBoost() falls back to hudScale when containerScale unavailable",
        math.abs(EdgeStyle.textBoost() - (11 / 0.5 / 12)) < 1e-6,
        string.format("got=%.4f", EdgeStyle.textBoost()))

    rawset(mockGui, "containerScale", function() return mockContainerScale or 0 end)

    -- Inside a screenScale() (1.0) container at 0.5x HUD scale, text stays at 12px
    mockContainerScale = EdgeStyle.screenScale()
    check("effectiveSize(12) in screenScale container returns 12 at 0.5x hudScale",
        EdgeStyle.effectiveSize(12) == 12,
        string.format("got=%d", EdgeStyle.effectiveSize(12)))
    check("textBoost() in screenScale container returns 1 at 0.5x hudScale",
        EdgeStyle.textBoost() == 1,
        string.format("got=%.4f", EdgeStyle.textBoost()))

    -- Explicit scale argument takes precedence over containerScale
    check("effectiveSize(12, 0.5) overrides screenScale container",
        EdgeStyle.effectiveSize(12, 0.5) == 22,
        string.format("got=%d", EdgeStyle.effectiveSize(12, 0.5)))

    -- Inside a hudScale() (0.5) container, 11px effective floor is preserved (22px)
    mockContainerScale = EdgeStyle.hudScale()
    check("effectiveSize(12) in hudScale container returns 22 at 0.5x hudScale",
        EdgeStyle.effectiveSize(12) == 22,
        string.format("got=%d", EdgeStyle.effectiveSize(12)))
    check("textBoost() in hudScale container boosts at 0.5x hudScale",
        math.abs(EdgeStyle.textBoost() - (11 / 0.5 / 12)) < 1e-6,
        string.format("got=%.4f", EdgeStyle.textBoost()))

    -- EdgeStyle.withScale takes precedence over containerScale
    EdgeStyle.withScale(1.0, function()
        check("withScale(1.0) overrides hudScale containerScale",
            EdgeStyle.effectiveSize(12) == 12,
            string.format("got=%d", EdgeStyle.effectiveSize(12)))
    end)

    -- Non-positive containerScale falls back to hudScale()
    mockContainerScale = 0
    check("non-positive containerScale falls back to hudScale",
        EdgeStyle.effectiveSize(12) == 22,
        string.format("got=%d", EdgeStyle.effectiveSize(12)))

    mockContainerScale = nil
    rawset(mockGui, "containerScale", nil)
    gameStateUi.hudScale = 1.0
end

--------------------------------------------------------------------------------
-- 2. EdgeStyle.splitRow with 40-char procedural names across 0.7x / 1.0x / 1.3x
--------------------------------------------------------------------------------
local longName = "Vanguard Sovereign Orbital Refinery — IX" -- 40+ bytes with UTF-8 em-dash
for _, scale in ipairs({ 0.7, 1.0, 1.3 }) do
    gameStateUi.hudScale = scale
    resetGuiLog()
    local rowW = 220
    EdgeStyle.splitRow(rowW, longName, "14.8 km", {
        leftFont = EdgeStyle.font(EdgeStyle.type.title, "medium"),
        leftColor = EdgeStyle.color.text,
        rightFont = EdgeStyle.mono(EdgeStyle.type.mono),
        rightColor = EdgeStyle.color.dim,
    })

    local row = rootNodes[1]
    check(string.format("splitRow at %.1fx creates clipped hbox", scale),
        row ~= nil and row.kind == "hbox" and row.clipped and row.width == rowW)
    if row then
        -- children: left stack, gap stack, right stack
        local leftNode = row.children[1]
        local gapNode = row.children[2]
        local rightNode = row.children[3]
        check(string.format("splitRow at %.1fx has left/gap/right children", scale),
            leftNode ~= nil and gapNode ~= nil and rightNode ~= nil)
        if leftNode and gapNode and rightNode then
            local sumW = (leftNode.width or 0) + (gapNode.width or 0) + (rightNode.width or 0)
            check(string.format("splitRow at %.1fx has zero overlap (sumW <= rowW)", scale),
                sumW <= rowW and leftNode.clipped and rightNode.clipped,
                string.format("left=%s gap=%s right=%s sum=%d rowW=%d",
                    tostring(leftNode.width), tostring(gapNode.width), tostring(rightNode.width), sumW, rowW))
            local leftText = leftNode.texts[1]
            local rightText = rightNode.texts[1]
            check(string.format("splitRow at %.1fx truncates left with UTF-8 ellipsis and fits leftW", scale),
                leftText ~= nil and leftText.text:sub(-3) == "…" and leftText.widthPx <= (leftNode.width or 0) + 1e-6,
                leftText and ("text=" .. leftText.text .. " px=" .. tostring(leftText.widthPx)) or "nil")
            check(string.format("splitRow at %.1fx preserves right value without overlap", scale),
                rightText ~= nil and rightText.text == "14.8 km" and rightText.widthPx <= (rightNode.width or 0) + 1e-6)
        end
    end
end

-- Custom widget callbacks (e.g. AcademyView CLAIM button & ShowInfo RichText)
do
    gameStateUi.hudScale = 1.0
    resetGuiLog()
    local receivedLeftW, receivedRightW = 0, 0
    EdgeStyle.splitRow(300, function(availW)
        receivedLeftW = availW
    end, function(rightW)
        receivedRightW = rightW
    end, { rightWidth = 68, gap = 10 })
    check("splitRow passes exact available width to left/right callbacks",
        receivedLeftW == 222 and receivedRightW == 68,
        string.format("leftW=%d rightW=%d", receivedLeftW, receivedRightW))
end

--------------------------------------------------------------------------------
-- 3. Regression check: no local clip() or direct Cache.Font in migrated views
--------------------------------------------------------------------------------
local migratedViews = {
    "script/UI/HmGui/Views/Gameplay/ActionBarPanel.lua",
    "script/UI/HmGui/Views/Gameplay/TargetsPanel.lua",
    "script/UI/HmGui/Views/Gameplay/OverviewPanel.lua",
    "script/UI/HmGui/Views/Gameplay/StatusPanel.lua",
    "script/UI/HmGui/Views/Gameplay/TargetSensorPanel.lua",
    "script/UI/HmGui/Views/Gameplay/WindowsPanel.lua",
    "script/UI/HmGui/Views/Gameplay/AcademyView.lua",
    "script/UI/HmGui/Views/Gameplay/ShowInfo.lua",
    "script/UI/HmGui/Views/Gameplay/AckAlertsPanel.lua",
}

for _, relPath in ipairs(migratedViews) do
    local f = assert(io.open(repoRoot .. "/" .. relPath, "r"), "unable to open " .. relPath)
    local src = f:read("*a")
    f:close()
    check(relPath .. " has no local function clip()", src:find("local%s+function%s+clip%s*%(") == nil)
    check(relPath .. " has no direct Cache.Font() call", src:find("Cache%.Font%s*%(") == nil)
end

if failed > 0 then
    io.stderr:write(string.format("test-edgestyle-hud-rows: %d FAILED, %d passed.\n", failed, passed))
    os.exit(1)
end
print(string.format("test-edgestyle-hud-rows: ALL %d CHECKS PASSED.", passed))
