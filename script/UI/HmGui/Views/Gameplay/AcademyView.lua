local E = require("UI.HmGui.Styles.EdgeStyle")
local Sfx = require("Shared.Audio.Sfx")
local RichText = require("UI.HmGui.Components.Hud.RichText")
local Academy = require("Modules.Progression.Academy")
local ControlsHelp = require("Input.ControlsHelp")
local GeneralActions = require("Input.ActionBindings.GeneralActions")

-- the Academy (Modules/Progression/Academy.lua) on screen: the
-- chapters as a list, the one picked opened out with its tasks and claim
-- buttons, and the hull waiting at the end. Drawn in design pixels inside a
-- scaled container: the drawer's page (B) and the docked screen's tab.

local AcademyView = {}

local C = E.color
local TEAL_WASH = Color(0.25, 0.82, 0.75, 0.14)

-- The chapter opened out (by id); nil picks the first with work left
local selected = nil
-- Cached rich-text layouts, by task id
---@type table<string, RichTextHolder>
local holders = {}

--- A claim: the reward, or why not.
---@param game Meridian
---@param ok boolean
---@param why string|nil
---@param what string
local function claimed(game, ok, why, what)
    if ok then
        Sfx.play("ui_confirm", 0.7)
        game:logMessage("Academy reward claimed: " .. what .. ".", { 0.45, 0.92, 0.85 })
    else
        Sfx.play("ui_error", 0.6)
        game:notify(why or "Cannot claim that yet.", { 1.0, 0.7, 0.3 })
    end
end

--- Text that wraps at `width`.
local function para(text, font, color, width)
    E.para(text, font, color, width)
end

--- The first chapter with something left to do or claim.
---@return AcademyChapter
local function defaultChapter()
    for _, ch in ipairs(Academy.chapters()) do
        if Academy:isOpen(ch) and not Academy.claimed[ch.id] then return ch end
    end
    return Academy.chapters()[1]
end

---@return AcademyChapter
local function current()
    for _, ch in ipairs(Academy.chapters()) do
        if ch.id == selected then return ch end
    end
    return defaultChapter()
end

--- A chapter's line in the list: its title and where it stands. Returns
--- whether it was clicked.
---@param ch AcademyChapter
---@param width number
---@param active boolean
---@return boolean
local function chapterRow(ch, width, active)
    local open = Academy:isOpen(ch)
    local done, waiting = 0, 0
    for _, t in ipairs(ch.tasks) do
        local _, isDone, isClaimed = Academy:taskState(t)
        if isDone then done = done + 1 end
        if isDone and not isClaimed then waiting = waiting + 1 end
    end
    if Academy:chapterDone(ch) and not Academy.claimed[ch.id] then waiting = waiting + 1 end

    ---@type string
    local status
    ---@type Color
    local statusColor
    if Academy.claimed[ch.id] then
        status, statusColor = "Complete", C.friendly
    elseif not open then
        status, statusColor = "Opens after " .. Academy.chapters()[1].title, C.disabled
    elseif waiting > 0 then
        status, statusColor = string.format("%d to claim", waiting), C.teal
    else
        status, statusColor = string.format("%d / %d", done, #ch.tasks), C.dim
    end

    Gui:beginStackContainer()
    Gui:setFixedWidth(width)
    Gui:setPadding(10, 7)
    local hover = Gui:isMouseOver(FocusType.Mouse)
    if active then
        Gui:setBackgroundColor(TEAL_WASH)
    elseif hover then
        Gui:setBackgroundColor(C.hover)
    end
    Gui:text(ch.title, E.font(13, "medium"), open and C.text or C.dim)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:text(status, E.font(12), statusColor)
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
    Gui:endContainer()
    return hover and Input:mouse():isPressed(MouseControl.Left) or false
end

--- The chapter list. Picks the clicked one.
---@param width number
function AcademyView.chapterList(width)
    local cur = current()
    for _, ch in ipairs(Academy.chapters()) do
        if chapterRow(ch, width, ch == cur) then
            Sfx.play("ui_click", 0.6)
            selected = ch.id
        end
    end
end

--- One task: progress, its line, what it pays, and a claim button or a hint.
---@param game Meridian
---@param t AcademyTask
---@param width number
---@param open boolean
local function taskRow(game, t, width, open)
    local n, done, isClaimed = Academy:taskState(t)
    local btnW = 68
    Gui:beginVerticalContainer()
    Gui:setFixedWidth(width)
    Gui:setSpacing(3)

    Gui:beginStackContainer()
    Gui:setFixedWidth(width)
    Gui:beginHorizontalContainer()
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setSpacing(10)
    Gui:beginStackContainer()
    Gui:setFixedSize(8, 8)
    Gui:setBackgroundColor(isClaimed and C.friendly or (done and C.teal or C.track))
    Gui:endContainer()
    Gui:text(t.text, E.font(13, done and "regular" or "medium"), isClaimed and C.dim or C.text)
    if t.goal > 1 and not done then Gui:text(string.format("%d / %d", n, t.goal), E.mono(E.type.mono), C.dim) end
    Gui:endContainer()
    if done and not isClaimed and open then
        Gui:beginStackContainer()
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
        if E.rowButton("CLAIM", btnW, true) then
            local ok, why = Academy:claimTask(game, t.id)
            claimed(game, ok, why, Academy.rewardText(t.credits, t.items))
        end
        Gui:endContainer()
    elseif isClaimed then
        -- (as tall as the button it replaces: the row does not move)
        Gui:beginStackContainer()
        Gui:setFixedHeight(20)
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
        Gui:setChildrenAlignment(AlignHorizontal.Right, AlignVertical.Center)
        Gui:text("Claimed", E.font(12), C.friendly)
        Gui:endContainer()
    end
    Gui:endContainer()

    Gui:beginVerticalContainer()
    Gui:setPaddingLeft(18)
    Gui:setSpacing(2)
    Gui:text("Reward: " .. Academy.rewardText(t.credits, t.items), E.font(E.type.caption), C.dim)
    if not done and t.hint and open then
        holders[t.id] = holders[t.id] or {}
        RichText.paragraph(t.hint, "Roboto", 12, C.sub, width - 18, holders[t.id])
    end
    Gui:endContainer()
    Gui:endContainer()
end

--- The picked chapter opened out.
---@param game Meridian
---@param width number
function AcademyView.chapterDetail(game, width)
    local ch = current()
    local open = Academy:isOpen(ch)
    Gui:beginVerticalContainer()
    Gui:setFixedWidth(width)
    Gui:setSpacing(12)
    Gui:text(ch.title, E.font(17, "medium"), C.text)
    para(ch.blurb, E.font(12), C.sub, width)
    if not open then
        para(string.format("Finish %s and claim its reward to open this chapter.", Academy.chapters()[1].title),
            E.font(12), C.dim, width)
    end
    for _, t in ipairs(ch.tasks) do taskRow(game, t, width, open) end

    -- The chapter's own reward
    E.hairline(width)
    Gui:beginStackContainer()
    Gui:setFixedWidth(width)
    Gui:beginVerticalContainer()
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:setSpacing(2)
    E.label("Chapter reward")
    Gui:text(Academy.rewardText(ch.reward.credits, ch.reward.items, ch.reward.blueprintRuns), E.font(12),
        Academy.claimed[ch.id] and C.dim or C.gold)
    Gui:endContainer()
    if Academy.claimed[ch.id] then
        -- (as tall as the button it replaces: the row does not move)
        Gui:beginStackContainer()
        Gui:setFixedHeight(20)
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
        Gui:setChildrenAlignment(AlignHorizontal.Right, AlignVertical.Center)
        Gui:text("Claimed", E.font(12), C.friendly)
        Gui:endContainer()
    else
        Gui:beginStackContainer()
        Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
        local ready = open and Academy:chapterDone(ch)
        if E.rowButton("CLAIM", 68, ready, ready) and ready then
            local ok, why = Academy:claimChapter(game, ch.id)
            claimed(game, ok, why, Academy.rewardText(ch.reward.credits, ch.reward.items, ch.reward.blueprintRuns))
        end
        Gui:endContainer()
    end
    Gui:endContainer()
    Gui:endContainer()
end

--- The hull at the end: what it takes, the choice when it is there, or the
--- one picked.
---@param game Meridian
---@param width number
---@param compact boolean|nil one line until the hull is there to pick
function AcademyView.graduation(game, width, compact)
    local hulls = Academy.graduationHulls()
    Gui:beginVerticalContainer()
    Gui:setFixedWidth(width)
    Gui:setSpacing(10)
    E.label("Your next ship")
    if Academy.graduated then
        para(string.format("You took the %s. It waits in the storage of the station you claimed it at: "
            .. "fit it out from the Hangar tab.", Academy.graduated), E.font(12), C.sub, width)
        Gui:endContainer()
        return
    end
    local ready = Academy:canGraduate()
    if compact and not ready then
        ---@type string[]
        local names = {}
        for _, h in ipairs(hulls) do names[#names + 1] = string.format("%s (%s)", h.hull, h.role:lower()) end
        para("Claim every chapter's reward, then pick a new hull: " .. table.concat(names, ", ") .. ".",
            E.font(12), C.dim, width)
        Gui:endContainer()
        return
    end
    para(ready and "Every chapter done. Pick the hull that suits how you like to fly; it comes with a starting kit."
        or "Claim every chapter's reward, then pick one of these hulls.", E.font(12), ready and C.text or C.dim, width)
    for _, h in ipairs(hulls) do
        Gui:beginStackContainer()
        Gui:setFixedWidth(width)
        Gui:setPadding(12, 10)
        Gui:setBorderWidth(1)
        Gui:setBorderColor(ready and C.tealSoft or C.hair)
        Gui:beginVerticalContainer()
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:setSpacing(3)
        Gui:beginHorizontalContainer()
        Gui:setSpacing(8)
        Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
        Gui:text(h.hull, E.font(14, "medium"), ready and C.text or C.sub)
        E.label(h.role, ready and C.teal or C.dim)
        Gui:endContainer()
        para(h.note, E.font(12), C.dim, width - 130)
        Gui:text("Kit: " .. Academy.rewardText(nil, h.items), E.font(E.type.caption), C.dim)
        Gui:endContainer()
        if ready then
            Gui:beginStackContainer()
            Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
            if E.rowButton("TAKE", 68, true) then
                local ok, why = Academy:graduate(game, h.hull)
                claimed(game, ok, why, "the " .. h.hull)
            end
            Gui:endContainer()
        end
        Gui:endContainer()
    end
    Gui:endContainer()
end

--- A line saying how far along the plan is, and the HUD tracker switch.
---@param width number
function AcademyView.summary(width)
    local total, claimedN = 0, 0
    for _, ch in ipairs(Academy.chapters()) do
        total = total + 1
        if Academy.claimed[ch.id] then claimedN = claimedN + 1 end
    end
    Gui:beginStackContainer()
    Gui:setFixedWidth(width)
    Gui:text(string.format("%d of %d chapters complete", claimedN, total), E.font(12), C.sub)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:beginStackContainer()
    Gui:setAlignment(AlignHorizontal.Right, AlignVertical.Center)
    local label = Academy.trackerHidden and "Show on HUD" or "Hide from HUD"
    local hover = Gui:isMouseOver(FocusType.Mouse)
    Gui:text(label, E.font(12), hover and C.teal or C.dim)
    if hover and Input:mouse():isPressed(MouseControl.Left) then
        Sfx.play("ui_click", 0.6)
        Academy.trackerHidden = not Academy.trackerHidden
    end
    Gui:endContainer()
    Gui:endContainer()
    E.bar(claimedN / math.max(1, total), width, C.teal)
end

--- The whole plan in one column (the drawer's page).
---@param game Meridian
---@param width number
---@param compact boolean|nil the graduation as one line until it is there
function AcademyView.column(game, width, compact)
    AcademyView.summary(width)
    Gui:beginVerticalContainer()
    Gui:setSpacing(2)
    AcademyView.chapterList(width)
    Gui:endContainer()
    E.hairline(width)
    AcademyView.chapterDetail(game, width)
    E.hairline(width)
    AcademyView.graduation(game, width, compact)
end

--- The HUD tracker: the next tasks, and how many rewards wait. Nothing when
--- hidden or the plan is over.
---@param width number
function AcademyView.tracker(width)
    if Academy.trackerHidden or Academy:finished() then return end
    local waiting = Academy:claimable()
    local next = Academy:nextTasks(2)
    if waiting == 0 and #next == 0 then return end
    Gui:beginVerticalContainer()
    Gui:setFixedWidth(width)
    Gui:setSpacing(4)
    Gui:beginHorizontalContainer()
    Gui:setSpacing(8)
    Gui:setChildrenAlignment(AlignHorizontal.Left, AlignVertical.Center)
    E.label("Academy")
    E.keycap(ControlsHelp.keyOf(GeneralActions.Academy) or "B")
    if waiting > 0 then Gui:text(string.format("%d to claim", waiting), E.font(12, "medium"), C.teal) end
    Gui:endContainer()
    for _, e in ipairs(next) do
        local n = Academy:taskState(e.task)
        local text = e.task.goal > 1 and string.format("%s  %d/%d", e.task.text, n, e.task.goal) or e.task.text
        Gui:text(text, E.font(12), C.sub)
    end
    Gui:endContainer()
end

return AcademyView
