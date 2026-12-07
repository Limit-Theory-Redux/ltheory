-- Scripted photo mode and cinematic camera runs, for captures and checks: the game with a script
-- on top that opens photo mode, works its keys and moves its camera, or starts the cinematic
-- camera, at given frames.
--
--   LTHEORY_PHOTO=<frame>[:<actions>]  opens photo mode at that game frame, then does the
--       comma-separated actions one a frame: a PhotoModeSystem:act name (Grade, Letterbox,
--       DepthOfField, HiResShot...), or one of this test's own:
--         FocusCenter              focus through the view's centre (a capture's cursor is anywhere)
--         ZoomIn, ZoomOut          four notches of the lens
--         Orbit:<yaw>;<pitch>;<dolly>  swing the camera round the player's ship, degrees and a
--                                  distance factor, and look at it
--         Stats                    log the renderer's texture count and bytes
--         ~<n>                     wait n frames
--       e.g. "150:HidePanel,Orbit:180;10;1.3,~20,FocusCenter,Letterbox,HiResShot"
--   LTHEORY_CINEMATIC_GAME=<frame>     starts the cinematic camera at that game frame
--   LTHEORY_CINEMATIC=1                films the main menu's attract mode under LTHEORY_CAPTURE too
--                                      (the game keeps the menu's fixed orbit for captures)
-- With LTHEORY_PHOTO or LTHEORY_CINEMATIC_GAME the default scenario starts at once.
--
-- Launch: ./bin/ltr Cameras/PhotoCaptureTest
local Scenarios         = require('Config.Scenarios')
local Game              = require('States.App.LTheoryRedux')
local EntityPosition    = require('Shared.Helpers.EntityPosition')
local PhotoModeSystem   = require('Modules.Cameras.Systems.PhotoModeSystem')
local CinematicDirector = require('Modules.Cameras.Systems.CinematicDirector')

---@class PhotoCaptureTest: LimitTheoryRedux
local PhotoCaptureTest = Subclass("PhotoCaptureTest", Game)

local ZOOM_NOTCHES = 4

---@return table script { frame, actions, cinematic }
local function readScript()
    local frame, actions = (os.getenv('LTHEORY_PHOTO') or ''):match('^(%d+):?(.*)$')
    local script = { frame = tonumber(frame), actions = {} }
    for name in (actions or ''):gmatch('[^,]+') do table.insert(script.actions, name) end
    script.cinematic = tonumber(os.getenv('LTHEORY_CINEMATIC_GAME') or '')
    return script
end

local SCRIPT = readScript()
if SCRIPT.frame or SCRIPT.cinematic then PhotoCaptureTest.autostartScenario = Scenarios.default end

function PhotoCaptureTest:createMenuBackground()
    Game.createMenuBackground(self)
    if os.getenv('LTHEORY_CINEMATIC') and not CinematicDirector:isActive() then CinematicDirector:start(true) end
end

function PhotoCaptureTest:onInput(data)
    Game.onInput(self, data)
    if not self.playerShip then return end
    self.frame = (self.frame or 0) + 1
    local frame = self.frame
    if SCRIPT.cinematic and frame == SCRIPT.cinematic then CinematicDirector:start() end
    if not SCRIPT.frame or frame < SCRIPT.frame then return end
    if frame == SCRIPT.frame then
        PhotoModeSystem:enter(self.playerShip)
    elseif (self.waitUntil or 0) <= frame and #SCRIPT.actions > 0 then
        local action = table.remove(SCRIPT.actions, 1)
        local wait = tonumber(action:match('^~(%d+)$'))
        if wait then
            self.waitUntil = frame + wait
        else
            self:act(action)
        end
    end
end

---One scripted action: this test's own, or a photo mode key's.
---@param name string
function PhotoCaptureTest:act(name)
    local camera = PhotoModeSystem.controller
    if name == "Stats" then
        Log.Info("PhotoCaptureTest: %d textures, %.0f MB", tonumber(Renderer:statsTextures()),
            tonumber(Renderer:statsTextureBytes()) / 2 ^ 20)
    elseif name == "FocusCenter" then
        PhotoModeSystem:focusAlong(camera:getPosition(), camera:getRotation():getForward())
    elseif name == "ZoomIn" or name == "ZoomOut" then
        PhotoModeSystem:zoom(name == "ZoomIn" and ZOOM_NOTCHES or -ZOOM_NOTCHES)
    elseif name:match("^Orbit:") then
        local yaw, pitch, dolly = name:match("^Orbit:([%-%d%.]+);?([%-%d%.]*);?([%d%.]*)$")
        self:orbitShip(tonumber(yaw) or 0, tonumber(pitch) or 0, tonumber(dolly) or 1)
    else
        PhotoModeSystem:act(name)
    end
end

---`v` turned by `angle` about the unit `axis` (Rodrigues).
local function turn(v, axis, angle)
    local c, s = math.cos(angle), math.sin(angle)
    local d = v.x * axis.x + v.y * axis.y + v.z * axis.z
    local cx = axis.y * v.z - axis.z * v.y
    local cy = axis.z * v.x - axis.x * v.z
    local cz = axis.x * v.y - axis.y * v.x
    return {
        x = v.x * c + cx * s + axis.x * d * (1 - c),
        y = v.y * c + cy * s + axis.y * d * (1 - c),
        z = v.z * c + cz * s + axis.z * d * (1 - c),
    }
end

---Swings photo mode's camera round the player's ship: `yaw` degrees about the world's up, `pitch`
---degrees up or down, `dolly` times as far; then looks at the ship.
---@param yaw number
---@param pitch number
---@param dolly number
function PhotoCaptureTest:orbitShip(yaw, pitch, dolly)
    local camera = PhotoModeSystem.controller
    local center = EntityPosition.Get(self.playerShip)
    local eye = camera:getPosition()
    local v = { x = eye.x - center.x, y = eye.y - center.y, z = eye.z - center.z }
    v = turn(v, { x = 0, y = 1, z = 0 }, math.rad(yaw))
    -- Pitch about the horizontal axis across the line of sight
    local rx, rz = -v.z, v.x
    local rl = math.sqrt(rx * rx + rz * rz)
    if rl > 1e-12 and pitch ~= 0 then v = turn(v, { x = rx / rl, y = 0, z = rz / rl }, math.rad(pitch)) end
    v = { x = v.x * dolly, y = v.y * dolly, z = v.z * dolly }
    local len = math.sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
    if len < 1e-12 then return end
    camera:place(Position(center.x + v.x, center.y + v.y, center.z + v.z),
        Quat.FromLook(Vec3f(-v.x / len, -v.y / len, -v.z / len), Vec3f(0, 1, 0)))
end

return PhotoCaptureTest
