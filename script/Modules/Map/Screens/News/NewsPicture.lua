local DrawEx = require("UI.DrawEx")
local EntityName = require("Shared.Helpers.EntityName")
local MapStyle = require("Modules.Map.MapStyle")
local ScreenKit = require("Modules.Map.Screens.ScreenKit")

local C, F = MapStyle.Color, MapStyle.Font

---The picture over a story: the map itself, bright in a part of the screen, turned to where the story happened.
---The view the map had is given back when the picture goes.
---@class NewsPicture
local NewsPicture = {}

-- How much of the galaxy shows, in links between systems, and of the player's system, in its framed distances.
local LINKS, SYSTEM = 3.2, 0.75
local FLY_S = 1.1

---@class NewsPictureBefore The map's view from before
---@field view MapView
---@field focus number[]
---@field dist number
---@field follow table|nil
---@field away integer|nil

---@type NewsPictureBefore|nil
local before = nil
---@type string|nil What it is turned to
local shown = nil

---The map's entry of a station by its name, in the player's system.
---@param view MapView
---@param name string|nil
---@return table|nil
function NewsPicture.stationIn(view, name)
    for _, e in ipairs(name and view.entries or {}) do
        if e.kind == "station" and EntityName.kept(e.entity) == name then return e end
    end
    return nil
end

---@class NewsPictureTarget
---@field system integer
---@field entry table|nil A station of the player's system
---@field name string What the mark is called
---@field color Color

---Where a target is in the map's frame, and how far off the camera looks at it from.
---@return number x, number y, number z, number dist
local function placeOf(view, target)
    if target.entry then
        local x, y, z = view:toMap(view:entryPos(target.entry.entity))
        return x, y, z, view:systemDistance() * SYSTEM
    end
    local x, y, z = view:systemPos(target.system)
    if target.system == view.here then return x, y, z, view:systemDistance() end
    return x, y, z, view.data.medianLink * LINKS
end

---Turns the map so that the target is in the middle of a box of the screen, in a flight when it is another one.
---@param view MapView
---@param target NewsPictureTarget
---@param x number
---@param y number
---@param w number
---@param h number
function NewsPicture.aim(view, target, x, y, w, h)
    if view.data.count == 0 or not view.data.px[target.system] then return end
    local cam = view.camera
    if not before or before.view ~= view then
        local f = cam.focus
        before = { view = view, focus = { f[1], f[2], f[3] }, dist = cam.distTarget, follow = view.follow, away = view.away }
        shown = nil
    end
    -- The player's system is shown as it is, not one the map remembers.
    if target.system == view.here and view.away then view:showSystem(view.here) end
    view:letGo()
    local px, py, pz, dist = placeOf(view, target)
    -- The camera looks past the target, by as much as the box is off the middle of the screen.
    local focal = 1 / math.tan(cam.fovY * 0.5)
    local at = cam:flying() and dist or cam.dist
    local right = (x + w * 0.5 - cam.w * 0.5) * 2 * at / (focal * cam.h)
    local up = (cam.h * 0.5 - y - h * 0.5) * 2 * at / (focal * cam.h)
    local fx = px - right * cam.rx - up * cam.ux
    local fy = py - right * cam.ry - up * cam.uy
    local fz = pz - right * cam.rz - up * cam.uz
    local key = target.system .. ":" .. (target.entry and target.name or "")
    if key ~= shown then
        shown = key
        cam:flyTo(fx, fy, fz, dist, FLY_S)
    elseif cam.flight then
        local to = cam.flight.to
        to[1], to[2], to[3] = fx, fy, fz
    else
        cam.focus[1], cam.focus[2], cam.focus[3] = fx, fy, fz
    end
end

---Gives the map its view back.
function NewsPicture.leave()
    local b = before
    before, shown = nil, nil
    if not b then return end
    if b.away ~= b.view.away then b.view:showSystem(b.away) end
    b.view.camera:set(b.focus[1], b.focus[2], b.focus[3], b.dist)
    b.view.follow, b.view.followAt = b.follow, nil
end

---Leaves the map where the picture is, for a flight on from there.
function NewsPicture.keep()
    before, shown = nil, nil
end

---@class NewsPictureMark
---@field system integer
---@field name string
---@field color Color

---The names over the picture: the place itself with its mark, where the player is, other `marks`, and the systems the
---player knows. A name that would lie on one of these is left out.
---@param view MapView
---@param target NewsPictureTarget|nil
---@param marks NewsPictureMark[]|nil
function NewsPicture.draw(view, target, x, y, w, h, marks)
    if not target or view.data.count == 0 then return end
    local k, data = MapStyle.scale, view.data
    local function inside(px, py, pad) return px and px > x + pad and px < x + w - pad and py > y + pad and py < y + h - pad end
    local mx, my
    if target.entry then
        mx, my = view:worldToScreen(view:entryPos(target.entry.entity))
    elseif data.px[target.system] then
        mx, my = view:systemScreen(target.system)
    end
    local taken = {}
    if inside(mx, my, 24 * k) then
        DrawEx.Ring(mx, my, 20 * k, MapStyle.color(target.color), true)
        ScreenKit.tag(target.name, 13, mx, my + 26 * k, x, x + w, target.color, taken)
    end
    if view:systemAlpha() >= 0.5 then return end
    local hx, hy = view:systemScreen(view.here)
    if inside(hx, hy, 30 * k) then
        if view.here ~= target.system then DrawEx.Ring(hx, hy, 13 * k, MapStyle.color(C.UpInk, 0.9), true) end
        ScreenKit.tag("YOU ARE HERE", 11, hx, hy - 38 * k, x, x + w, C.UpInk, taken)
    end
    for _, mark in ipairs(marks or {}) do
        local sx, sy = view:systemScreen(mark.system)
        if inside(sx, sy, 24 * k) then ScreenKit.tag(mark.name, 12, sx, sy + 16 * k, x, x + w, mark.color, taken) end
    end
    local font = MapStyle.font(F.Medium, 12)
    for i = 1, data.count do
        local sx, sy = nil, nil
        if i ~= target.system and data:known(i) then sx, sy = view:systemScreen(i) end
        if inside(sx, sy, 10 * k) then
            local nw = font:getSize2(data.names[i]).x
            if sx + 14 * k + nw < x + w and ScreenKit.free(taken, sx + 14 * k, sy - 9 * k, nw, 18 * k) then
                MapStyle.text(data.names[i], 12, sx + 14 * k, sy - 9 * k, 240 * k, 18 * k, C.Ink2, 0.8, F.Medium)
            end
        end
    end
end

return NewsPicture
