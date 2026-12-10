---@type UIView
local Photo = UICore.View {
    name = "Photo",
    noDarken = true -- over the picture being taken: never dim it
}

-- Photo mode's panel (PhotoModeSystem), docked at the right edge of the window in the main menu's
-- look (MenuStyle): a slider or a switch for each of its settings, the buttons for what it does
-- once, and its keys. The photo mode key that hides the panel (Z) leaves only a saved shot's note.
-- The game shows this view while photo mode is on, in place of the HUD's In_Game view.

local PhotoModeSystem = require("Modules.Cameras.Systems.PhotoModeSystem")
local PhotoActions    = require("Input.ActionBindings.PhotoActions")
local CameraActions   = require("Input.ActionBindings.CameraActions")
local ControlsHelp    = require("Input.ControlsHelp")
local MenuStyle       = require("UI.HmGui.Styles.MenuStyle")
local C = MenuStyle.color

function Photo:onInput() end

function Photo:onUpdate(dt) end

-- Layout, in design pixels (MenuStyle): the panel's width, its padding, a row's height and the gap
-- under it, the label column, and the gap from the window's edges.
local W, PAD, ROW, GAP, LABEL_W = 540, 24, 38, 4, 170
local MARGIN = 20
local NOTE_COLOR = Color(1.0, 0.85, 0.4, 1.0)

local photo = Config.render.photo

---@param binding ActionBinding
---@return string
local function keys(binding)
    return ControlsHelp.keysOf(binding)
end

---@param v number metres per second
---@return string
local function formatSpeed(v)
    if v >= 1e5 then return string.format("%.0f km/s", v / 1000) end
    if v >= 1000 then return string.format("%.1f km/s", v / 1000) end
    if v >= 10 then return string.format("%.0f m/s", v) end
    return string.format("%.1f m/s", v)
end

---@param m number metres, math.huge = infinity
---@return string
local function formatDistance(m)
    if m == math.huge then return "infinity" end
    if m >= 1000 then return string.format("%.1f km", m / 1000) end
    return string.format("%.0f m", m)
end

---@param v number -1..1, as a share
---@return string
local function signedPercent(v)
    return string.format("%+.0f%%", v * 100)
end

---@param v number 0..1
---@return string
local function percent(v)
    return string.format("%.0f%%", v * 100)
end

local function get(name) return function() return PhotoModeSystem:get(name) end end
local function set(name) return function(v) PhotoModeSystem:set(name, v) end end

local contents = {}
local y = 0
-- Where each control is in the panel, design pixels, by its label (and its choice's): see `controlRect`
local controls = {}
-- The panel's context of the last frame drawn
local lastCtx = nil

local function add(widget) contents[#contents + 1] = widget end

local function place(name, x, ry, w, h)
    controls[name] = { x = x, y = ry, w = w, h = h }
end

local function heading(text)
    y = y + 10
    add(UIComponent.MenuLabel { x = PAD, y = y, h = 28, size = 20, text = text, color = C.subheading, font = "medium" })
    y = y + 30
end

local function slider(args)
    args.x, args.y, args.w, args.h, args.labelW = PAD, y, W - 2 * PAD, ROW, LABEL_W
    -- The bar: the row less its label and its value (MenuSliderRow's layout)
    place(args.label, PAD + LABEL_W, y, W - 2 * PAD - LABEL_W - 110 - 12, ROW)
    add(UIComponent.MenuSliderRow(args))
    y = y + ROW + GAP
end

---A row with a label at the left and `fn(x, y, w)` placing its control in the rest.
local function row(label, fn)
    add(UIComponent.MenuLabel { x = PAD, y = y, h = ROW, size = 21, text = label, w = LABEL_W - 8 })
    fn(PAD + LABEL_W, y, W - 2 * PAD - LABEL_W)
    y = y + ROW + GAP
end

---A row of choices filling the row (MenuSegmented).
local function choices(label, names, name, toolTip)
    row(label, function(x, ry, w)
        for i, choice in ipairs(names) do
            place(label .. ":" .. choice, x + (i - 1) * w / #names, ry, w / #names, ROW)
        end
        add(UIComponent.MenuSegmented {
            x = x, y = ry, w = w, h = ROW, size = 18, choices = names, toolTip = toolTip,
            getIndex = get(name), setIndex = set(name),
        })
    end)
end

-- The title band
local BAND = 52
add(UIComponent.MenuLabel { x = PAD, y = 0, h = BAND, size = 26, font = "medium", text = "PHOTO MODE", color = C.text })
add(UIComponent.MenuLabel {
    x = W - PAD, y = 0, h = BAND, size = 18, align = "right", w = 300, color = C.dim,
    text = function()
        return string.format("%s hides   %s leaves", keys(PhotoActions.HidePanel), keys(PhotoActions.Toggle))
    end,
})
y = BAND

heading("CAMERA")
slider {
    label = "Field of view", min = photo.camera.fovMin, max = photo.camera.fovMax, increment = 1,
    get = get("fov"), set = set("fov"), format = function(v) return string.format("%.0f\194\176", v) end,
    toolTip = function() return "The lens, narrow to wide (vertical angle). " .. keys(PhotoActions.Fov) .. " on the picture." end,
}
slider {
    label = "Roll", min = -180, max = 180, increment = 1,
    get = get("roll"), set = set("roll"), format = function(v) return string.format("%+.0f\194\176", v) end,
    toolTip = function() return "Tilts the camera about its view. Q / E roll it, " .. keys(PhotoActions.Reset) .. " levels it." end,
}
slider {
    label = "Flying speed",
    min = math.log10(photo.camera.speedMin), max = math.log10(photo.camera.speedMax),
    get = function() return math.log10(math.max(PhotoModeSystem:get("speed"), 1e-9)) end,
    set = function(v) PhotoModeSystem:set("speed", 10 ^ v) end,
    format = function(v) return formatSpeed(10 ^ v) end,
    toolTip = function()
        return "How fast the camera flies. " .. keys(CameraActions.Speed) .. " changes it; hold "
            .. keys(CameraActions.FastMove) .. " for ten times, " .. keys(CameraActions.SlowMove) .. " for a tenth."
    end,
}
choices("Time", photo.timeNames, "time",
    "Frozen stops the world; slow motion and live run it under the camera (P stops and starts it too).")

heading("LENS")
slider {
    label = "Exposure", min = -photo.exposureEv, max = photo.exposureEv, increment = 0.1,
    get = get("exposure"), set = set("exposure"), format = function(v) return string.format("%+.1f EV", v) end,
    toolTip = function() return "Brighter or darker, in stops. " .. keys(PhotoActions.Exposure) .. " step a third of a stop." end,
}
row("Depth of field", function(x, ry, w)
    place("Depth of field", x, ry, 40, 40)
    place("Focus", x + 56, ry, w - 56, ROW)
    add(UIComponent.MenuCheckbox {
        x = x, y = ry, get = get("dof"), set = set("dof"),
        toolTip = function() return "Blurs what is nearer or farther than the focus (" .. keys(PhotoActions.DepthOfField) .. ")." end,
    })
    add(UIComponent.MenuButton {
        x = x + 56, y = ry, w = w - 56, h = ROW, size = 18, uppercase = false,
        title = function() return "Focus: " .. (PhotoModeSystem.focusLabel or "-") end,
        toolTip = function()
            return "Focuses on what is at the centre of the view. " .. keys(PhotoActions.FocusPick)
                .. " focus on what is under the cursor."
        end,
        callback = function()
            local cam = PhotoModeSystem.controller
            if cam then PhotoModeSystem:focusAlong(cam:getPosition(), cam:getRotation():getForward()) end
        end,
    })
end)
slider {
    label = "Focus distance", min = math.log10(photo.dof.focusMin), max = math.log10(photo.dof.focusMax),
    get = function()
        local m = PhotoModeSystem:get("focus")
        return m == math.huge and math.log10(photo.dof.focusMax) or math.log10(math.max(m, photo.dof.focusMin))
    end,
    set = function(v)
        PhotoModeSystem:set("focus", v >= math.log10(photo.dof.focusMax) - 1e-3 and math.huge or 10 ^ v)
    end,
    format = function(v)
        return v >= math.log10(photo.dof.focusMax) - 1e-3 and "infinity" or formatDistance(10 ^ v)
    end,
    enabled = get("dof"),
    toolTip = "How far away the sharp part of the picture is; the far end is infinity.",
}
slider {
    label = "Blur", min = 1, max = photo.dof.apertureMax, increment = 0.5,
    get = get("aperture"), set = set("aperture"), format = function(v) return string.format("%.1f px", v) end,
    enabled = get("dof"),
    toolTip = function() return "How strongly what is out of focus blurs. " .. keys(PhotoActions.Aperture) .. " step it." end,
}

heading("LOOK")
row("Colour grade", function(x, ry, w)
    local arrow = 44
    place("Colour grade:<", x, ry, arrow, ROW)
    place("Colour grade:>", x + w - arrow, ry, arrow, ROW)
    add(UIComponent.MenuButton {
        x = x, y = ry, w = arrow, h = ROW, size = 20, title = "<", uppercase = false,
        callback = function()
            local i = PhotoModeSystem:get("grade") - 1
            PhotoModeSystem:set("grade", i < 1 and #photo.grades or i)
        end,
    })
    add(UIComponent.MenuLabel {
        x = x + arrow, y = ry, w = w - 2 * arrow, h = ROW, size = 21, align = "center", color = C.text,
        text = function() return photo.grades[PhotoModeSystem:get("grade")] end,
    })
    add(UIComponent.MenuButton {
        x = x + w - arrow, y = ry, w = arrow, h = ROW, size = 20, title = ">", uppercase = false,
        toolTip = function() return "The next colour grade (" .. keys(PhotoActions.Grade) .. ")." end,
        callback = function() PhotoModeSystem:act("Grade") end,
    })
end)
slider {
    label = "Saturation", min = 0, max = 2, increment = 0.01, get = get("saturation"), set = set("saturation"),
    format = percent, toolTip = "Colour strength: 0 is black and white.",
}
slider {
    label = "Contrast", min = 0.5, max = 1.5, increment = 0.01, get = get("contrast"), set = set("contrast"),
    format = percent,
}
slider {
    label = "Temperature", min = -1, max = 1, increment = 0.01, get = get("temperature"), set = set("temperature"),
    format = signedPercent, toolTip = "Cooler (blue) to warmer (orange).",
}
slider {
    label = "Vignette", min = 0, max = 1, increment = 0.01, get = get("vignette"), set = set("vignette"),
    format = percent,
    toolTip = function() return "Darkens the corners. " .. keys(PhotoActions.Vignette) .. " steps through a few strengths." end,
}
slider {
    label = "Aberration", min = 0, max = 1, increment = 0.01, get = get("aberration"), set = set("aberration"),
    format = percent, toolTip = "Colour fringes toward the edges, as a real lens has.",
}
slider {
    label = "Film grain", min = 0, max = photo.grainMax, increment = 0.001, get = get("grain"), set = set("grain"),
    format = function(v) return percent(v / photo.grainMax) end,
    toolTip = function() return "Noise like film's. " .. keys(PhotoActions.Grain) .. " steps through a few strengths." end,
}
choices("Frame", photo.letterboxNames, "frame",
    "Crops the picture to an aspect ratio with black bars (L): widescreen, square or portrait.")

heading("SCENE")
row("Your ship", function(x, ry, w)
    place("Your ship", x, ry, 40, 40)
    add(UIComponent.MenuCheckbox {
        x = x, y = ry, get = get("showShip"), set = set("showShip"),
        toolTip = function() return "Shows or hides your ship (" .. keys(PhotoActions.ShowShip) .. ")." end,
    })
end)

y = y + 8
do
    local bw = (W - 2 * PAD - 2 * 12) / 3
    local buttons = {
        { "Reset look", function() PhotoModeSystem:resetLook() end,
            "Back to the game's own look: the Graphics settings, no depth of field." },
        { "Level", function() PhotoModeSystem:act("Reset") end,
            function() return "Levels the roll and resets the field of view (" .. keys(PhotoActions.Reset) .. ")." end },
        { "Take photo", function() PhotoModeSystem:act("HiResShot") end,
            function()
                return string.format("Saves the picture at %d times the window's size to %s (%s).",
                    photo.shotScale, photo.shotDir, keys(PhotoActions.HiResShot))
            end, "go" },
    }
    for i, b in ipairs(buttons) do
        place(b[1], PAD + (i - 1) * (bw + 12), y, bw, 44)
        add(UIComponent.MenuButton {
            x = PAD + (i - 1) * (bw + 12), y = y, w = bw, h = 44, size = 19, title = b[1], callback = b[2],
            toolTip = b[3], style = b[4],
        })
    end
    y = y + 44 + 14
end

-- The keys of the camera, from their bindings
local hints = {
    function()
        return string.format("Fly: %s, %s, %s   Roll: %s", keys(CameraActions.TranslateZ),
            keys(CameraActions.TranslateX), keys(CameraActions.TranslateY), keys(CameraActions.Roll))
    end,
    function()
        return string.format("Look: %s   Lens: %s   Focus: %s",
            keys(CameraActions.MouseCapture), keys(PhotoActions.Fov), keys(PhotoActions.FocusPick))
    end,
    function()
        return string.format("Speed: %s   Fast: %s   Slow: %s",
            keys(CameraActions.Speed), keys(CameraActions.FastMove), keys(CameraActions.SlowMove))
    end,
}
for _, hint in ipairs(hints) do
    add(UIComponent.MenuLabel { x = PAD, y = y, h = 26, size = 17, text = hint, color = C.dim, w = W - 2 * PAD })
    y = y + 26
end
add(UIComponent.MenuLabel {
    x = PAD, y = y + 2, h = 26, size = 17, w = W - 2 * PAD, color = NOTE_COLOR,
    text = function() return PhotoModeSystem:currentNote() or "" end,
})
y = y + 30 + PAD

local H = y
local panel = UIComponent.MenuPanel { x = 0, y = 0, w = W, h = H, band = BAND, contents = contents }
local hiddenNote = UIComponent.MenuLabel {
    x = 0, y = 0, h = 30, size = 20, color = NOTE_COLOR,
    text = function() return PhotoModeSystem:currentNote() or "" end,
}

Photo:addContent({
    state = {},
    render = function()
        local winW, winH = Window:width(), Window:height()
        -- The design scale of the menus, smaller still when the panel would not fit the window's height
        local s = math.min(winW / MenuStyle.DESIGN_WIDTH, winH / MenuStyle.DESIGN_HEIGHT)
        s = math.min(s, (winH - 2 * MARGIN) / H)
        local margin = MARGIN / s
        Gui:beginStackContainer()
        Gui:setScale(s)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
        Gui:setPercentSize(100, 100) -- the window: percentages aren't scaled
        if PhotoModeSystem.panelShown then
            local ctx = { s = s, ox = winW / s - W - margin, oy = margin }
            lastCtx = ctx
            panel:render(ctx)
            PhotoModeSystem.panelRect = { x = ctx.ox * s, y = ctx.oy * s, w = W * s, h = H * s }
        else
            lastCtx = nil
            PhotoModeSystem.panelRect = nil
            if PhotoModeSystem:currentNote() then
                hiddenNote:render({ s = s, ox = margin, oy = winH / s - margin - 30 })
            end
        end
        Gui:endContainer()
    end,
})

--- Where a control of the panel is on screen, window pixels, as last drawn: a slider's bar, a
--- button or a checkbox by its label ("Exposure", "Take photo"), a choice of a row of them by the
--- row's label and the choice's ("Frame:1:1"); nil while the panel is hidden or has no such control.
--- For scripted runs that click the panel.
---@param name string
---@return { x: number, y: number, w: number, h: number }|nil
function Photo:controlRect(name)
    local r = controls[name]
    if not (r and lastCtx) then return nil end
    local s = lastCtx.s
    return { x = (lastCtx.ox + r.x) * s, y = (lastCtx.oy + r.y) * s, w = r.w * s, h = r.h * s }
end

return Photo
