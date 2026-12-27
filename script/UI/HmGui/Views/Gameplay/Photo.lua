---@type UIView
local Photo = UICore.View {
    name = "Photo",
    noDarken = true -- over the picture being taken: never dim it
}

-- Photo mode's panel (PhotoModeSystem): a narrow, see-through column at the right edge of the window,
-- out of the picture's way. Its settings are in sections (camera, lens, look, colour, light, scene) that fold
-- away under their headings: only the camera's is open at first. While the mouse turns the camera
-- the panel steps aside, and the photo mode key that hides it (Z) leaves only a shot's notes: the file it
-- was saved to, and what it was to the photo commissions being run.
-- While a photo commission runs, a ring marks its subject, green once a picture would pass, with how much
-- of the picture it takes up or why it would fail (`PhotoModeSystem.aim`, read 4 times a second).
-- The game shows this view while photo mode is on, in place of the HUD's In_Game view.

local PhotoModeSystem = require("Modules.Cameras.Systems.PhotoModeSystem")
local PhotoActions    = require("Input.ActionBindings.PhotoActions")
local ColorTables     = require("Modules.Rendering.Managers.ColorTables")
local GeneralActions  = require("Input.ActionBindings.GeneralActions")
local Looks           = require("Shared.Rendering.Looks")
local CameraActions   = require("Input.ActionBindings.CameraActions")
local ControlsHelp    = require("Input.ControlsHelp")
local MenuStyle       = require("UI.HmGui.Styles.MenuStyle")
local Common          = require("UI.HmGui.Components.MainMenu.MenuWidgets.Common")
local C = MenuStyle.color

function Photo:onInput() end

function Photo:onUpdate(dt) end

-- Layout, in design pixels (MenuStyle): the panel's width, its padding, a row's height and the gap
-- under it, the label and value columns, a section heading's height, and the gap from the window's edges.
local W, PAD, ROW, GAP, LABEL_W, VALUE_W = 410, 14, 28, 2, 150, 70
local HEAD = 26
local MARGIN = 16
local TEXT = 16
local NOTE_COLOR = Color(1.0, 0.85, 0.4, 1.0)
-- Quiet colours, so the panel does not draw the eye from the picture: a see-through ground, grey
-- fills and only the chosen choice and the shutter button a little brighter.
local Q = {
    ground = Color(0.05, 0.06, 0.08, 0.62),
    border = Color(1.0, 1.0, 1.0, 0.07),
    heading = Color(0.62, 0.66, 0.72, 1.0),
    headingHover = Color(0.90, 0.92, 0.95, 1.0),
    headingBand = Color(1.0, 1.0, 1.0, 0.035),
    fill = Color(0.42, 0.47, 0.55, 1.0),
    fillHover = Color(0.55, 0.61, 0.70, 1.0),
}

local photo = Config.render.photo
local looks = Config.render.looks

---@param binding ActionBinding
---@return string
local function keys(binding)
    return ControlsHelp.keysOf(binding)
end

---@param binding ActionBinding
---@return string its first keys, "" when it has none
local function firstKey(binding)
    return keys(binding):match("^[^,]+") or ""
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

-- The panel's sections, in order: each folds away under its heading (`open`), its widgets placed
-- from its own top (`h` high when open).
local sections = {}
local section = nil
local y = 0
-- Where each control is, design pixels from its section's top, by its label (and its choice's): see
-- `controlRect`
local controls = {}
-- Each section's top in the panel, and the panel's context, as last drawn
local lastTops, lastCtx = {}, nil

local function begin(title, open)
    section = { title = title, open = open, items = {}, h = 0 }
    sections[#sections + 1] = section
    y = GAP
end

local function finish()
    section.h = y + 6
end

---@param sec table
---@return number how high it is open
local function heightOf(sec) return sec.height and sec.height() or sec.h end

local function add(widget) section.items[#section.items + 1] = widget end

local function place(name, x, ry, w, h)
    controls[name] = { section = section, x = x, y = ry, w = w, h = h }
end

---A binding's first keys (`firstKey`), short: what the label's key column has room for.
---@param binding ActionBinding
---@return string
local function shortKeys(binding)
    local text = firstKey(binding)
    text = text:gsub("Mouse wheel", "Wheel"):gsub("Middle mouse", "MMB"):gsub("Right mouse", "RMB")
        :gsub("Left mouse", "LMB"):gsub("Left ", ""):gsub("Right ", "R"):gsub("Key(%d)", "%1"):gsub(" %+ ", "+")
    return text
end

---A row's label, with its shortcut (a binding, or text) dim at the right of the label column.
local function label(text, ry, shortcut)
    add(UIComponent.MenuLabel { x = PAD, y = ry, h = ROW, size = TEXT, text = text, w = LABEL_W - 8 })
    if shortcut then
        add(UIComponent.MenuLabel {
            x = PAD + LABEL_W - 8, y = ry, h = ROW, size = 13, align = "right", w = 84, color = C.dim,
            text = type(shortcut) == "string" and shortcut or function() return shortKeys(shortcut) end,
        })
    end
end

---A slider's row: MenuSliderRow's `args`, with its `shortcut` (a binding, text or a function giving it) and, where two
---have one label, the `name` it is found by.
local function slider(args)
    local shortcut = args.shortcut
    args.shortcut = nil
    args.x, args.y, args.w, args.h, args.labelW, args.valueW = PAD, y, W - 2 * PAD, ROW, LABEL_W, VALUE_W
    args.size, args.fill, args.fillHover = TEXT, Q.fill, Q.fillHover
    -- The bar: the row less its label and its value (MenuSliderRow's layout)
    place(args.name or args.label, PAD + LABEL_W, y, W - 2 * PAD - LABEL_W - VALUE_W - 12, ROW)
    add(UIComponent.MenuSliderRow(args))
    -- The shortcut over the label column's right end (the slider draws its own label)
    if shortcut then
        add(UIComponent.MenuLabel {
            x = PAD + LABEL_W - 8, y = y, h = ROW, size = 13, align = "right", w = 84, color = C.dim,
            text = (type(shortcut) == "string" or type(shortcut) == "function") and shortcut
                or function() return shortKeys(shortcut) end,
        })
    end
    y = y + ROW + GAP
end

---A row with a label (and its shortcut) at the left and `fn(x, y, w)` placing its control in the rest.
local function row(text, shortcut, fn)
    label(text, y, shortcut)
    fn(PAD + LABEL_W, y, W - 2 * PAD - LABEL_W)
    y = y + ROW + GAP
end

---A row of choices filling the row (MenuSegmented).
local function choices(text, shortcut, names, name, toolTip)
    row(text, shortcut, function(x, ry, w)
        for i, choice in ipairs(names) do
            place(text .. ":" .. choice, x + (i - 1) * w / #names, ry, w / #names, ROW)
        end
        add(UIComponent.MenuSegmented {
            x = x, y = ry, w = w, h = ROW, size = 14, choices = names, toolTip = toolTip,
            getIndex = get(name), setIndex = set(name), fill = Q.fill, fillHover = Q.fillHover,
        })
    end)
end

---A row stepping through a list with < and >: `setting` the PhotoModeSystem setting (an index into the list),
---`nameOf(i)` the name shown, `action` what > does (PhotoModeSystem:act: the key's), `toolTip` the >'s.
local function stepper(text, shortcut, count, nameOf, setting, action, toolTip)
    row(text, shortcut, function(x, ry, w)
        local arrow = ROW
        place(text .. ":<", x, ry, arrow, ROW)
        place(text .. ":>", x + w - arrow, ry, arrow, ROW)
        add(UIComponent.MenuButton {
            x = x, y = ry, w = arrow, h = ROW, size = 15, title = "<", uppercase = false,
            callback = function()
                local i = PhotoModeSystem:get(setting) - 1
                PhotoModeSystem:set(setting, i < 1 and count() or i)
            end,
        })
        add(UIComponent.MenuLabel {
            x = x + arrow, y = ry, w = w - 2 * arrow, h = ROW, size = TEXT, align = "center", color = C.text,
            text = function() return nameOf(PhotoModeSystem:get(setting)) end,
        })
        add(UIComponent.MenuButton {
            x = x + w - arrow, y = ry, w = arrow, h = ROW, size = 15, title = ">", uppercase = false,
            toolTip = toolTip,
            callback = function() PhotoModeSystem:act(action) end,
        })
    end)
end

begin("CAMERA", true)
slider {
    label = "Field of view", min = photo.camera.fovMin, max = photo.camera.fovMax, increment = 1, shortcut = PhotoActions.Fov,
    get = get("fov"), set = set("fov"), format = function(v) return string.format("%.0f\194\176", v) end,
    toolTip = function() return "The lens, narrow to wide (vertical angle). " .. keys(PhotoActions.Fov) .. " on the picture." end,
}
slider {
    label = "Roll", min = -180, max = 180, increment = 1, shortcut = CameraActions.Roll,
    get = get("roll"), set = set("roll"), format = function(v) return string.format("%+.0f\194\176", v) end,
    toolTip = function() return "Tilts the camera about its view. " .. keys(CameraActions.Roll) .. " roll it, " .. keys(PhotoActions.Reset) .. " levels it." end,
}
slider {
    label = "Speed", shortcut = CameraActions.Speed,
    min = math.log10(photo.camera.speedMin), max = math.log10(photo.camera.speedMax),
    get = function() return math.log10(math.max(PhotoModeSystem:get("speed"), 1e-9)) end,
    set = function(v) PhotoModeSystem:set("speed", 10 ^ v) end,
    format = function(v) return formatSpeed(10 ^ v) end,
    toolTip = function()
        return "How fast the camera flies. " .. keys(CameraActions.Speed) .. " changes it; hold "
            .. keys(CameraActions.FastMove) .. " for ten times, " .. keys(CameraActions.SlowMove) .. " for a tenth."
    end,
}
choices("Time", PhotoActions.Time, photo.timeNames, "time",
    function() return "Frozen stops the world; slow motion and live run it under the camera (" .. keys(PhotoActions.Time) .. ")." end)
finish()

begin("LENS", false)
slider {
    label = "Exposure", min = -photo.exposureEv, max = photo.exposureEv, increment = 0.1, shortcut = PhotoActions.Exposure,
    get = get("exposure"), set = set("exposure"), format = function(v) return string.format("%+.1f EV", v) end,
    toolTip = function() return "Brighter or darker, in stops. " .. keys(PhotoActions.Exposure) .. " step a third of a stop." end,
}
row("Depth of field", PhotoActions.DepthOfField, function(x, ry, w)
    local box = ROW - 4
    place("Depth of field", x, ry + 2, box, box)
    place("Focus", x + box + 10, ry, w - box - 10, ROW)
    add(UIComponent.MenuCheckbox {
        x = x, y = ry + 2, size = box, get = get("dof"), set = set("dof"),
        toolTip = function() return "Blurs what is nearer or farther than the focus (" .. keys(PhotoActions.DepthOfField) .. ")." end,
    })
    add(UIComponent.MenuButton {
        x = x + box + 10, y = ry, w = w - box - 10, h = ROW, size = 14, uppercase = false,
        title = function() return "Focus: " .. (PhotoModeSystem.focusLabel or "-") .. "  (" .. shortKeys(PhotoActions.FocusPick) .. ")" end,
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
    label = "Blur", min = 1, max = photo.dof.apertureMax, increment = 0.5, shortcut = PhotoActions.Aperture,
    get = get("aperture"), set = set("aperture"), format = function(v) return string.format("%.1f px", v) end,
    enabled = get("dof"),
    toolTip = function() return "How strongly what is out of focus blurs. " .. keys(PhotoActions.Aperture) .. " step it." end,
}
choices("Blur shape", nil, photo.dof.shapes, "blurShape",
    "The lens's opening, which small lights out of focus show: round, five or six blades, an anamorphic lens's oval, a mirror lens's ring.")
slider {
    label = "Streaks", min = 0, max = photo.streakMax, increment = 0.01, get = get("streak"), set = set("streak"),
    format = function(v) return percent(v / photo.streakMax) end,
    toolTip = "The thin lines an anamorphic lens draws through small, very bright lights.",
}
finish()

begin("LOOK", false)
stepper("Look", GeneralActions.CycleLook, function() return #looks.order end,
    function(i) return Looks.name(looks.order[i]) end, "look", "Look",
    function()
        return "The game's look under the photo's: Realistic, Limit Theory Redux or Limit Theory ("
            .. keys(GeneralActions.CycleLook) .. "). The colour and the sliders below start from it."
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
    label = "Shadows", min = -photo.shadowsRange, max = photo.shadowsRange, increment = 0.001,
    get = get("shadows"), set = set("shadows"), format = function(v) return signedPercent(v / photo.shadowsRange) end,
    toolTip = "Lifts or sinks the darkest parts.",
}
slider {
    label = "Midtones", min = -photo.midtonesRange, max = photo.midtonesRange, increment = 0.05,
    get = get("midtones"), set = set("midtones"), format = function(v) return string.format("%+.2f", v) end,
    toolTip = "Brightens or darkens the middle of the range, in stops.",
}
slider {
    label = "Highlights", min = -photo.highlightsRange, max = photo.highlightsRange, increment = 0.01,
    get = get("highlights"), set = set("highlights"), format = signedPercent,
    toolTip = "Brightens or darkens the bright parts.",
}
slider {
    label = "Split tone", min = 0, max = 1, increment = 0.01, get = get("splitTone"), set = set("splitTone"),
    format = percent, toolTip = "The original Limit Theory's grade: blue shadows and warm highlights across the frame.",
}
slider {
    label = "Glow", min = 0, max = photo.glowMax, increment = 0.01, get = get("glow"), set = set("glow"),
    format = function(v) return percent(v / photo.glowMax) end,
    toolTip = "The soft glow round bright light (the bloom's HDR glow).",
}
slider {
    label = "Halation", min = 0, max = 1, increment = 0.01, get = get("halation"), set = set("halation"),
    format = percent, toolTip = "A red rim round bright light, as film has: light comes back from behind the film.",
}
slider {
    label = "Vignette", min = 0, max = 1, increment = 0.01, get = get("vignette"), set = set("vignette"),
    format = percent, shortcut = PhotoActions.Vignette,
    toolTip = function() return "Darkens the corners. " .. keys(PhotoActions.Vignette) .. " steps through a few strengths." end,
}
slider {
    label = "Aberration", min = 0, max = 1, increment = 0.01, get = get("aberration"), set = set("aberration"),
    format = percent, toolTip = "Colour fringes toward the edges, as a real lens has.",
}
slider {
    label = "Film grain", min = 0, max = photo.grainMax, increment = 0.001, get = get("grain"), set = set("grain"),
    format = function(v) return percent(v / photo.grainMax) end, shortcut = PhotoActions.Grain,
    toolTip = function() return "Noise like film's. " .. keys(PhotoActions.Grain) .. " steps through a few strengths." end,
}
choices("Frame", PhotoActions.Letterbox, photo.letterboxNames, "frame",
    function() return "Crops the picture to an aspect ratio with black bars (" .. keys(PhotoActions.Letterbox) .. "): widescreen, square or portrait." end)
finish()

-- The picture in every colour table there is, a click takes one; as many rows as they fill.
local CELL_GAP = 4
local CELL_W = (W - 2 * PAD - (photo.previews.columns - 1) * CELL_GAP) / photo.previews.columns
local CELL_H = CELL_W * photo.previews.height / photo.previews.width
local NAME_BAND = Color(0.0, 0.0, 0.0, 0.55)

---@param i integer the table's place in `ColorTables.list`
---@return number x design pixels from the previews' top left
---@return number y
local function cellAt(i)
    local column = (i - 1) % photo.previews.columns
    local row = math.floor((i - 1) / photo.previews.columns)
    return column * (CELL_W + CELL_GAP), row * (CELL_H + CELL_GAP)
end

---@return number design pixels the previews take
local function previewsHeight()
    return math.ceil(#ColorTables.list() / photo.previews.columns) * (CELL_H + CELL_GAP)
end

-- A tooltip's text for the preview under the mouse
local hoveredTable = nil
local tableToolTip = Common.makeToolTip(function() return hoveredTable or "" end)

---@param top number where in the section they start
local function previews(top)
    add(Common.widget(function(self, ctx)
        local sheet = PhotoModeSystem:showTables()
        local tables, chosen = ColorTables.list(), PhotoModeSystem:get("table")
        local clicked = nil
        if sheet then
            MenuStyle.beginAt(ctx, PAD, top, W - 2 * PAD, previewsHeight() - CELL_GAP)
            Gui:image(sheet)
            Gui:setImageSmooth(true)
            Gui:setFixedSize(W - 2 * PAD, previewsHeight() - CELL_GAP)
            Gui:endContainer()
        end
        for i, entry in ipairs(tables) do
            local x, cy = cellAt(i)
            local on = entry.key == chosen
            MenuStyle.beginAt(ctx, PAD + x, top + cy, CELL_W, CELL_H)
            local hover = Gui:isMouseOver(FocusType.Mouse)
            Gui:setBorderWidth(on and 2 or 1)
            Gui:setBorderColor(on and C.text or hover and Q.fillHover or Q.border)
            Gui:endContainer()
            if hover then
                hoveredTable = entry.name
                tableToolTip:render()
                if MenuStyle.clicked() then clicked = entry.key end
            end
            MenuStyle.beginAt(ctx, PAD + x + 2, top + cy + CELL_H - 17, CELL_W - 4, 15)
            Gui:setBackgroundColor(NAME_BAND)
            Gui:text(entry.name, MenuStyle.fontOf("light", 12), on and C.text or C.label)
            Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
            Gui:setMaxWidth(CELL_W - 6)
            Gui:endContainer()
        end
        if clicked then
            MenuStyle.playClick()
            PhotoModeSystem:set("table", clicked)
        end
    end))
end

begin("COLOUR", false)
slider {
    label = "Strength", min = 0, max = 1, increment = 0.01, get = get("tableStrength"), set = set("tableStrength"),
    format = percent, enabled = function() return PhotoModeSystem:hasTableStrength() end,
    shortcut = function()
        local forth, back = shortKeys(PhotoActions.Grade), shortKeys(PhotoActions.GradeBack)
        return forth .. (forth ~= "" and back ~= "" and ", " or "") .. back
    end,
    toolTip = function()
        local forth, back = firstKey(PhotoActions.Grade), firstKey(PhotoActions.GradeBack)
        return "How much of the colour look chosen below (Neutral has none)."
            .. (forth ~= "" and " " .. forth .. " takes the next one." or "")
            .. (back ~= "" and " " .. back .. " takes the one before." or "")
            .. " Your own (.cube, or a PNG strip) go in " .. ColorTables.folder()
    end,
}
previews(y)
finish()
local colour = { section = section, y = y }
do
    local above = y
    -- As tall as the previews are now: the player's own files add to them
    section.height = function() return above + previewsHeight() + 2 end
end

begin("LIGHT", false)
local function degrees(v) return string.format("%+.0f\194\176", v) end
slider {
    label = "Sun round", min = -180, max = 180, increment = 1, get = get("sunTurn"), set = set("sunTurn"),
    format = degrees, toolTip = "Moves the sun round you, for the picture only: it is back when photo mode closes. A photo commission goes by the real sun.",
}
slider {
    label = "Sun height", min = -90, max = 90, increment = 1, get = get("sunHeight"), set = set("sunHeight"),
    format = degrees, toolTip = "Moves the sun up or down, for the picture only. A photo commission goes by the real sun.",
}
for i = 1, #photo.lamps.start do
    local name = "lamp" .. i
    row("Lamp " .. i, nil, function(x, ry, w)
        local box = ROW - 4
        place("Lamp " .. i, x, ry + 2, box, box)
        place("Lamp " .. i .. ":place", x + box + 10, ry, w - box - 10, ROW)
        add(UIComponent.MenuCheckbox {
            x = x, y = ry + 2, size = box, get = get(name), set = set(name),
            toolTip = "A light of your own, for the picture only. What it lights shows, the lamp itself doesn't.",
        })
        add(UIComponent.MenuButton {
            x = x + box + 10, y = ry, w = w - box - 10, h = ROW, size = 14, uppercase = false, title = "Put it here",
            toolTip = "Puts the lamp where the camera is: fly to the place, put it there, fly back.",
            callback = function() PhotoModeSystem:placeLamp(i) end,
        })
    end)
    slider {
        name = "Lamp " .. i .. ":brightness", label = "Brightness", min = -photo.lamps.stops, max = photo.lamps.stops, increment = 0.1,
        get = get(name .. "Stops"), set = set(name .. "Stops"), enabled = get(name),
        format = function(v) return string.format("%+.1f EV", v) end,
    }
    slider {
        name = "Lamp " .. i .. ":colour", label = "Colour", min = photo.lamps.kelvinMin, max = photo.lamps.kelvinMax, increment = 100,
        get = get(name .. "Kelvin"), set = set(name .. "Kelvin"), enabled = get(name),
        format = function(v) return string.format("%.0f K", v) end,
        toolTip = "Its colour as a temperature: candle orange, white, cold blue.",
    }
end
finish()

begin("SCENE", false)
row("Your ship", PhotoActions.ShowShip, function(x, ry, w)
    local box = ROW - 4
    place("Your ship", x, ry + 2, box, box)
    add(UIComponent.MenuCheckbox {
        x = x, y = ry + 2, size = box, get = get("showShip"), set = set("showShip"),
        toolTip = function() return "Shows or hides your ship (" .. keys(PhotoActions.ShowShip) .. ")." end,
    })
end)
finish()

-- The camera's keys, from their bindings: always shown under the buttons
local hints = {
    function()
        return string.format("Fly %s, %s, %s   Look %s", shortKeys(CameraActions.TranslateZ),
            shortKeys(CameraActions.TranslateX), shortKeys(CameraActions.TranslateY), shortKeys(CameraActions.MouseCapture))
    end,
    function()
        return string.format("Fast %s   Slow %s   Panel %s   Leave %s",
            shortKeys(CameraActions.FastMove), shortKeys(CameraActions.SlowMove), shortKeys(PhotoActions.HidePanel),
            shortKeys(PhotoActions.Toggle))
    end,
}

-- The title line, the buttons, the keys and a saved shot's note, under the sections
local BAND = 34
local title = {
    UIComponent.MenuLabel { x = PAD, y = 0, h = BAND, size = 17, font = "medium", text = "PHOTO MODE", color = C.label },
    UIComponent.MenuLabel {
        x = W - PAD, y = 0, h = BAND, size = 13, align = "right", w = 220, color = C.dim,
        text = function()
            return string.format("%s hide   %s leave", shortKeys(PhotoActions.HidePanel), shortKeys(PhotoActions.Toggle))
        end,
    },
}
local footer = {}
local FOOTER_H
do
    local fy = 10
    -- The shutter button wider than the other two: its key is in its title
    local unit = (W - 2 * PAD - 2 * 8) / 10
    local widths = { 3 * unit, 3 * unit, 4 * unit }
    local buttons = {
        { "Reset look", function() PhotoModeSystem:resetLook() end,
            "Back to the game's own look: the Graphics settings, no depth of field." },
        { "Level", function() PhotoModeSystem:act("Reset") end,
            function() return "Levels the roll and resets the field of view (" .. keys(PhotoActions.Reset) .. ")." end },
        { "Take photo", function() PhotoModeSystem:act("HiResShot") end,
            function()
                return string.format("Saves the picture at %d times the window's size to %s (%s).",
                    photo.shotScale, photo.shotDir, keys(PhotoActions.HiResShot))
            end, "go", PhotoActions.HiResShot },
        }
    local bx = PAD
    for i, b in ipairs(buttons) do
        local bw = widths[i]
        controls[b[1]] = { footer = true, x = bx, y = fy, w = bw, h = ROW + 4 }
        footer[#footer + 1] = UIComponent.MenuButton {
            x = bx, y = fy, w = bw, h = ROW + 4, size = 14, uppercase = false, callback = b[2], toolTip = b[3], style = b[4],
            title = b[5] and function() return b[1] .. "  (" .. shortKeys(b[5]) .. ")" end or b[1],
        }
        bx = bx + bw + 8
    end
    fy = fy + ROW + 4 + 8
    for _, hint in ipairs(hints) do
        footer[#footer + 1] = UIComponent.MenuLabel { x = PAD, y = fy, h = 20, size = 13, text = hint, color = C.dim, w = W - 2 * PAD }
        fy = fy + 20
    end
    footer[#footer + 1] = UIComponent.MenuLabel {
        x = PAD, y = fy, h = 20, size = 13, w = W - 2 * PAD, color = NOTE_COLOR,
        text = function() return PhotoModeSystem:currentNote() or "" end,
    }
    FOOTER_H = fy + 20 + 8
end

---A section's heading: its title and a fold mark, a click opens or folds it.
---@param sec table
local function drawHeading(sec, ctx, top)
    MenuStyle.beginAt(ctx, 1, top, W - 2, HEAD)
    local hover = Gui:isMouseOver(FocusType.Mouse)
    Gui:setBackgroundColor(Q.headingBand)
    Gui:endContainer()
    MenuStyle.beginAt(ctx, PAD, top, W - 2 * PAD, HEAD)
    Gui:text((sec.open and "-  " or "+  ") .. sec.title, MenuStyle.fontOf("medium", 13), hover and Q.headingHover or Q.heading)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Center)
    Gui:endContainer()
    if hover and MenuStyle.clicked() then
        MenuStyle.playClick()
        sec.open = not sec.open
    end
end

---The panel's height with its sections as they are open now.
local function panelHeight()
    local h = BAND
    for _, sec in ipairs(sections) do h = h + HEAD + (sec.open and heightOf(sec) or 0) end
    return h + FOOTER_H
end

-- While the panel is hidden: its keys, at the bottom left, so the way back is in sight
local hiddenKeys = UIComponent.MenuLabel {
    x = 0, y = 0, h = 20, size = 14, color = C.dim,
    text = function()
        return string.format("%s panel   %s photo   %s leave", shortKeys(PhotoActions.HidePanel),
            shortKeys(PhotoActions.HiResShot), shortKeys(PhotoActions.Toggle))
    end,
}
local hiddenNote = UIComponent.MenuLabel {
    x = 0, y = 0, h = 24, size = 17, color = NOTE_COLOR,
    text = function() return PhotoModeSystem:currentNote() or "" end,
}

-- The last shot's verdict for the photo commissions, wrapped to the panel's width: a line of it holds
-- about VERDICT_CHARS characters.
local VERDICT_LINE, VERDICT_CHARS = 18, 58

---@return number design pixels the verdict takes, 0 while there is none
local function verdictHeight()
    local text = PhotoModeSystem:currentVerdict()
    if not text then return 0 end
    local lines = 0
    for line in text:gmatch("[^\n]+") do lines = lines + math.ceil(#line / VERDICT_CHARS) end
    return lines * VERDICT_LINE + 6
end

local verdictText = Common.widget(function(self, ctx)
    local text = PhotoModeSystem:currentVerdict()
    if not text then return end
    MenuStyle.beginAt(ctx, PAD, 0, W - 2 * PAD, verdictHeight())
    Gui:text(text, MenuStyle.fontOf("light", 13), NOTE_COLOR)
    Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
    Gui:setMaxWidth(W - 2 * PAD)
    Gui:setTextWrap(true)
    Gui:endContainer()
end)

-- The live check of a photo commission's subject: a ring on it and a line under the ring (at the top of
-- the window while the subject is not in the frame).
local READY_COLOR = Color(0.55, 0.95, 0.6, 1.0)
local AIM_W, AIM_H, AIM_GAP, AIM_MIN_R = 620, 22, 6, 14

---@param aim { subject: string, verdict: PhotoVerdict, other: boolean }
---@return string
local function aimLine(aim)
    local v = aim.verdict
    local fill = v.fill >= 0.1 and string.format("%.0f%%", v.fill * 100) or string.format("%.1f%%", v.fill * 100)
    if v.ok then
        local ready = "%s: in frame, in sight, lit, %s of the picture (%.0f%%)"
        local subject = aim.other and aim.subject .. " (not the tracked mission)" or aim.subject
        return string.format(ready, subject, fill, v.score * 100)
    end
    return aim.subject .. ": " .. v.reason
end

local aimMark = Common.widget(function(self, ctx)
    local aim = PhotoModeSystem.aim
    if not aim then return end
    local s = ctx.s
    local winW, winH = Window:width() / s, Window:height() / s
    local color = aim.verdict.ok and READY_COLOR or NOTE_COLOR
    local ring = aim.verdict.ring
    local x, y = winW * 0.5, 2 * MARGIN
    if ring then
        local r = math.max(ring.r / s, AIM_MIN_R)
        MenuStyle.beginAt(ctx, ring.x / s - r, ring.y / s - r, 2 * r, 2 * r)
        Gui:ring(color, false)
        Gui:setFixedSize(2 * r, 2 * r)
        Gui:endContainer()
        x, y = ring.x / s, math.min(ring.y / s + r + AIM_GAP, winH - AIM_H - MARGIN)
    end
    x = Math.Clamp(x, AIM_W * 0.5, math.max(AIM_W * 0.5, winW - AIM_W * 0.5))
    MenuStyle.beginAt(ctx, x - AIM_W * 0.5, y, AIM_W, AIM_H)
    Gui:text(aimLine(aim), MenuStyle.fontOf("medium", 15), color)
    Gui:setAlignment(AlignHorizontal.Center, AlignVertical.Center)
    Gui:setMaxWidth(AIM_W)
    Gui:endContainer()
end)

---Whether the mouse turns the camera: the panel steps aside meanwhile.
local function looking()
    local cam = PhotoModeSystem.controller
    return cam and cam.mouseCaptured == true
end

Photo:addContent({
    state = {},
    render = function()
        local winW, winH = Window:width(), Window:height()
        local verdictH = verdictHeight()
        local H = panelHeight() + verdictH
        -- The design scale of the menus, smaller still when the panel would not fit the window's height
        local s = math.min(winW / MenuStyle.DESIGN_WIDTH, winH / MenuStyle.DESIGN_HEIGHT)
        s = math.min(s, (winH - 2 * MARGIN) / H)
        local margin = MARGIN / s
        Gui:beginStackContainer()
        Gui:setScale(s)
        Gui:setAlignment(AlignHorizontal.Left, AlignVertical.Top)
        Gui:setPercentSize(100, 100) -- the window: percentages aren't scaled
        -- Under the panel; hidden with it, shown while the mouse turns the camera to frame the subject
        if PhotoModeSystem.panelShown then aimMark:render({ s = s, ox = 0, oy = 0 }) end
        if PhotoModeSystem.panelShown and not looking() then
            local ctx = { s = s, ox = winW / s - W - margin, oy = margin }
            lastCtx = ctx
            MenuStyle.beginAt(ctx, 0, 0, W, H)
            Gui:setBackgroundColor(Q.ground)
            Gui:setBorderWidth(1)
            Gui:setBorderColor(Q.border)
            local inside = MenuStyle.inside(ctx)
            Common.renderChildren(title, inside)
            local top = BAND
            for i, sec in ipairs(sections) do
                drawHeading(sec, inside, top)
                top = top + HEAD
                lastTops[i] = top
                if sec.open then
                    Common.renderChildren(sec.items, { s = s, ox = 0, oy = top })
                    top = top + heightOf(sec)
                end
            end
            lastTops.footer = top
            Common.renderChildren(footer, { s = s, ox = 0, oy = top })
            verdictText:render({ s = s, ox = 0, oy = top + FOOTER_H - 8 })
            Gui:endContainer()
            PhotoModeSystem.panelRect = { x = ctx.ox * s, y = ctx.oy * s, w = W * s, h = H * s }
        else
            lastCtx = nil
            PhotoModeSystem.panelRect = nil
            if not PhotoModeSystem.panelShown then
                local ctx = { s = s, ox = margin, oy = winH / s - margin - 20 }
                hiddenKeys:render(ctx)
                if PhotoModeSystem:currentNote() then
                    hiddenNote:render({ s = s, ox = margin, oy = winH / s - margin - 50 })
                end
                verdictText:render({ s = s, ox = margin - PAD, oy = winH / s - margin - 56 - verdictH })
            end
        end
        Gui:endContainer()
    end,
})

--- Opens (or folds) every section of the panel: for scripted runs that reach all its controls.
---@param open boolean
function Photo:setSectionsOpen(open)
    for _, sec in ipairs(sections) do sec.open = open end
end

--- Where a control of the panel is on screen, window pixels, as last drawn: a slider's bar, a
--- button or a checkbox by its label ("Exposure", "Take photo"), a choice of a row of them by the
--- row's label and the choice's ("Frame:1:1"), a colour table by its key ("Table:ember");
--- nil while the panel is hidden, its section is folded
--- or it has no such control. For scripted runs that click the panel.
---@param name string
---@return { x: number, y: number, w: number, h: number }|nil
function Photo:controlRect(name)
    local r = controls[name]
    local key = name:match("^Table:(.+)$")
    local at = key and ColorTables.index(key)
    if at then
        local x, cy = cellAt(at)
        r = { section = colour.section, x = PAD + x, y = colour.y + cy, w = CELL_W, h = CELL_H }
    end
    if not (r and lastCtx) then return nil end
    local top
    if r.footer then
        top = lastTops.footer
    else
        for i, sec in ipairs(sections) do
            if sec == r.section then top = sec.open and lastTops[i] or nil end
        end
    end
    if not top then return nil end
    local s = lastCtx.s
    return { x = (lastCtx.ox + r.x) * s, y = (lastCtx.oy + top + r.y) * s, w = r.w * s, h = r.h * s }
end

return Photo
