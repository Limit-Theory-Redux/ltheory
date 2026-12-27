local Registry            = require("Core.ECS.Registry")
local CameraManager       = require("Modules.Cameras.Managers.CameraManager")
local PhotoJudge          = require("Modules.Cameras.Managers.PhotoJudge")
local BattleWatch         = require("Modules.Cameras.Managers.BattleWatch")
local ContactIndex        = require("Modules.Constructs.Systems.ContactIndex")
local ConstructComponents = require("Modules.Constructs.Components")
local CelestialComponents = require("Modules.CelestialObjects.Components")
local PhysicsComponents   = require("Modules.Physics.Components")
local Nav                 = require("Modules.Navigation")
local RaycastHelper       = require("Shared.Helpers.RaycastHelper")
local ScreenProjection    = require("Shared.Helpers.ScreenProjection")
local ScaleConfig         = require("Config.Gen.UniverseScaleConfig")

-- Design: doc/script/missions.md

---The world as a picture sees it: the shot the photo camera takes now (its projector, what blocks a
---line of sight, how lit a thing is) and, for a commission's subject, what there is to judge
---(`PhotoJudge`). Read only when a picture is taken.
---@class PhotoScene
local PhotoScene = {}

-- Ships this near a ship that fights are in its battle (metres).
local BATTLE_JOIN = 5000
-- A storm is one to picture from this share of its severity up.
local MIN_STORM_STRENGTH = 0.3
-- A black hole's disc reaches this share of its halo's radius (the disc's outer edge, blackhole.glsl).
local DISC_SHARE = 0.55
-- This share of a special star's halo counts to its size.
local GLOW_SHARE = 0.1
-- A sight line may graze a body's sphere by this share of its radius.
local GRAZE = 0.995

local sqrt, floor, max, min = math.sqrt, math.floor, math.max, math.min

---The player's ship's body while photo mode hides the ship: it is not in the picture.
local function hiddenShipBody()
    local PhotoModeSystem = require("Modules.Cameras.Systems.PhotoModeSystem")
    if PhotoModeSystem:get("showShip") then return nil end
    local ship = require("Modules.Player.Managers.PlayerManager"):getShip()
    local rb = ship and ship:isValid() and ship:get(PhysicsComponents.RigidBody)
    return rb and rb:getRigidBody() or nil
end

---The stars, planets and moons, as spheres.
local function celestials()
    local out = {}
    for _, marker in ipairs({ CelestialComponents.Star, CelestialComponents.Planet, CelestialComponents.Moon }) do
        for entity in Registry:view(marker) do
            local t = entity:get(PhysicsComponents.Transform)
            if t then
                local p = t:getPos()
                out[#out + 1] = {
                    x = p.x, y = p.y, z = p.z, radius = t:getScale(), entity = entity,
                    star = marker == CelestialComponents.Star,
                }
            end
        end
    end
    return out
end

---Whether the segment from (`ax`, `ay`, `az`) to (`bx`, `by`, `bz`) goes through the sphere `c`.
local function crosses(c, ax, ay, az, bx, by, bz)
    local dx, dy, dz = bx - ax, by - ay, bz - az
    local len2 = dx * dx + dy * dy + dz * dz
    if len2 <= 0 then return false end
    local t = max(0, min(1, ((c.x - ax) * dx + (c.y - ay) * dy + (c.z - az) * dz) / len2))
    local px, py, pz = ax + dx * t - c.x, ay + dy * t - c.y, az + dz * t - c.z
    local r = c.radius * GRAZE
    return px * px + py * py + pz * pz < r * r
end

---The share of a sphere seen lit from `eye`: half its phase towards the brightest-placed star, 0 in a
---planet's or moon's shadow. And the unit direction to that star, and whether it is in such a shadow.
---@return number share, { x: number, y: number, z: number }|nil sunward, boolean|nil eclipsed
local function litShare(eye, s, spheres)
    local best, sunward, eclipsed = -1, nil, nil
    local ex, ey, ez = eye.x - s.x, eye.y - s.y, eye.z - s.z
    local el = sqrt(ex * ex + ey * ey + ez * ez)
    if el <= 0 then return 1 end
    local function fromDirection(lx, ly, lz)
        return (1 + (lx * ex + ly * ey + lz * ez) / el) * 0.5
    end
    local stars = 0
    for _, star in ipairs(spheres) do
        if star.star then
            local lx, ly, lz = star.x - s.x, star.y - s.y, star.z - s.z
            local ll = sqrt(lx * lx + ly * ly + lz * lz)
            if ll > s.radius then
                stars = stars + 1
                local shaded = false
                for _, c in ipairs(spheres) do
                    local ox, oy, oz = c.x - s.x, c.y - s.y, c.z - s.z
                    -- Not the subject itself
                    if not c.star and ox * ox + oy * oy + oz * oz > s.radius * s.radius
                        and crosses(c, s.x, s.y, s.z, star.x, star.y, star.z) then
                        shaded = true
                        break
                    end
                end
                local share = shaded and 0 or fromDirection(lx / ll, ly / ll, lz / ll)
                if share > best then
                    best, sunward, eclipsed = share, { x = lx / ll, y = ly / ll, z = lz / ll }, shaded
                end
            end
        end
    end
    if stars == 0 then
        local d = CameraManager:getStarDir()
        return fromDirection(d.x, d.y, d.z), { x = d.x, y = d.y, z = d.z }
    end
    return best, sunward, eclipsed
end

---What the camera sees now, without the world in it: enough for where a thing is on the screen.
---@return PhotoShot shot without `blocked` and `lit`
function PhotoScene.view()
    local PhotoModeSystem = require("Modules.Cameras.Systems.PhotoModeSystem")
    return {
        proj = ScreenProjection.active(),
        eye = CameraManager:getEye(),
        forward = CameraManager:getViewRot():getForward(),
        crop = PhotoJudge.cropOf(Window:width(), Window:height(),
            Config.render.photo.letterboxes[PhotoModeSystem:get("frame")]),
    }
end

---The shot the camera takes now.
---@return PhotoShot
function PhotoScene.shot()
    local shot = PhotoScene.view()
    local eye = shot.eye
    local spheres = celestials()
    local world
    for _, navWorld in Registry:view(Nav.Components.NavWorld) do
        world = navWorld:getPhysics()
        break
    end
    local options = { ignoreBody = hiddenShipBody() }

    shot.blocked = function(x, y, z, body)
        for _, c in ipairs(spheres) do
            if crosses(c, eye.x, eye.y, eye.z, x, y, z) then return true end
        end
        if not world then return false end
        local hit = RaycastHelper:castSegment(world, eye, Position(x, y, z), options)
        return hit ~= nil and hit.body ~= body
    end
    shot.lit = function(subject) return litShare(eye, subject.sphere, spheres) end
    return shot
end

---@param problem "gone"|"noStorm"|"noBattle" There is nothing to judge
local function failed(problem, reason)
    return { ok = false, problem = problem, reason = reason, fill = 0, clear = 0, light = 0, score = 0 }
end

---Whether `a` says more than `b`: a pass over a failure, then the better score, the more ships shown,
---the more ships in the frame (the battle looked at), the larger share of the picture.
local function better(a, b)
    if not b then return true end
    if a.ok ~= b.ok then return a.ok end
    if a.score ~= b.score then return a.score > b.score end
    if (a.shown or 0) ~= (b.shown or 0) then return (a.shown or 0) > (b.shown or 0) end
    if (a.framed or 0) ~= (b.framed or 0) then return (a.framed or 0) > (b.framed or 0) end
    return a.fill > b.fill
end

---A subject's fields with the shape to judge.
local function subjectOf(def, shape, sphere, ships)
    return {
        shape = shape, sphere = sphere, ships = ships,
        minFill = def.minFill, goodFill = def.goodFill, selfLit = def.selfLit, outside = def.outside,
        minShips = def.minShips, minShipSize = def.minShipSize,
    }
end

---The sphere a body or station takes up in a picture.
---@param def PhotoSubjectDef
---@param entity Entity
---@return PhotoSphere|nil
function PhotoScene.sphereOf(def, entity)
    local rb = entity:get(PhysicsComponents.RigidBody)
    local body = rb and rb:getRigidBody() or nil
    if def.form == "station" and body then
        local p = body:getPos()
        return { x = p.x, y = p.y, z = p.z, radius = body:getBoundingRadius(), body = body }
    end
    local t = entity:get(PhysicsComponents.Transform)
    if not t then return nil end
    local p, radius = t:getPos(), t:getScale()
    local star = (def.disc or def.glow) and entity:get(CelestialComponents.Gen.Star)
    if star then
        local halo = star:getLook().halo
        radius = radius * (def.disc and halo * DISC_SHARE or max(1, halo * GLOW_SHARE))
    end
    return { x = p.x, y = p.y, z = p.z, radius = radius, body = body }
end

---Whether a storm (`WeatherSystem:getStorms`) is one to picture: there, and strong enough.
local function worthPicturing(s)
    return Registry:hasEntity(s.entity) and s.storm.strength >= MIN_STORM_STRENGTH
end

---The nearest storm to `pos` that can be pictured (any of them without a `pos`).
---@param pos Position|nil
---@return table|nil storm One of `WeatherSystem:getStorms`
function PhotoScene.nearestStorm(pos)
    local best, nearest = nil, math.huge
    for _, s in ipairs(require("Modules.Weather.Systems.WeatherSystem"):getStorms()) do
        if worthPicturing(s) then
            local d = 0
            if pos then d = (s.x - pos.x) ^ 2 + (s.y - pos.y) ^ 2 + (s.z - pos.z) ^ 2 end
            if d < nearest then best, nearest = s, d end
        end
    end
    return best
end

local function judgeStorm(shot, def)
    local best
    for _, s in ipairs(require("Modules.Weather.Systems.WeatherSystem"):getStorms()) do
        if worthPicturing(s) then
            local sphere = { x = s.x, y = s.y, z = s.z, radius = s.storm.radius }
            local verdict = PhotoJudge.judge(shot, subjectOf(def, "sphere", sphere))
            if better(verdict, best) then best = verdict end
        end
    end
    return best or failed("noStorm", "there is no storm to picture now")
end

---The battles under way: each a list of ships (`PhotoSphere`) near ships that fired or were hit just
---now, fights within reach of each other one battle.
---@return PhotoSphere[][]
function PhotoScene.battles()
    local rows, count = ContactIndex:all()
    local hidden = hiddenShipBody()
    local join = ScaleConfig:toGameUnits(BATTLE_JOIN, "starSystem")

    local ships, fighters = {}, {}
    for i = 1, count do
        local row = rows[i]
        if row.source == "body" and row.body ~= hidden and Registry:hasEntity(row.entity)
            and row.entity:get(ConstructComponents.ShipData) then
            ships[#ships + 1] = row
            if BattleWatch:fought(row.id) then fighters[#fighters + 1] = row end
        end
    end
    if #fighters == 0 then return {} end

    -- A grid of cells as wide as the join distance: a ship's battle is in the 27 cells round it. Cells
    -- share a number now and then; the distance test sorts those out.
    local cells, parent = {}, {}
    local function cellKey(x, y, z) return x * 73856093 + y * 19349663 + z * 83492791 end
    local function root(i)
        while parent[i] ~= i do
            parent[i] = parent[parent[i]]
            i = parent[i]
        end
        return i
    end
    ---Joins fighter `i` with the fighters near `row`, or (without `i`) returns the root of one.
    local function near(row, i)
        local cx, cy, cz = floor(row.x / join), floor(row.y / join), floor(row.z / join)
        for x = cx - 1, cx + 1 do
            for y = cy - 1, cy + 1 do
                for z = cz - 1, cz + 1 do
                    local cell = cells[cellKey(x, y, z)]
                    for k = 1, cell and #cell or 0 do
                        local j = cell[k]
                        local f = fighters[j]
                        local dx, dy, dz = f.x - row.x, f.y - row.y, f.z - row.z
                        if dx * dx + dy * dy + dz * dz <= join * join then
                            if not i then return root(j) end
                            parent[root(j)] = root(i)
                        end
                    end
                end
            end
        end
    end

    for i, f in ipairs(fighters) do
        parent[i] = i
        near(f, i)
        local key = cellKey(floor(f.x / join), floor(f.y / join), floor(f.z / join))
        local cell = cells[key]
        if not cell then
            cell = {}
            cells[key] = cell
        end
        cell[#cell + 1] = i
    end

    local battles, byRoot = {}, {}
    for _, row in ipairs(ships) do
        local first = near(row)
        if first then
            local battle = byRoot[first]
            if not battle then
                battle = {}
                byRoot[first] = battle
                battles[#battles + 1] = battle
            end
            battle[#battle + 1] = { x = row.x, y = row.y, z = row.z, radius = row.radius, body = row.body,
                entity = row.entity }
        end
    end
    return battles
end

local function judgeBattle(shot, def)
    local best
    for _, ships in ipairs(PhotoScene.battles()) do
        local verdict = PhotoJudge.judge(shot, subjectOf(def, "ships", nil, ships))
        if better(verdict, best) then best = verdict end
    end
    return best or failed("noBattle", "there is no battle: nobody has fired in the last few seconds")
end

---Judges the shot for a subject. `entity` is the thing a body's or station's commission names.
---@param shot PhotoShot
---@param def PhotoSubjectDef
---@param entity Entity|nil
---@return PhotoVerdict
function PhotoScene.judge(shot, def, entity)
    if def.form == "storm" then return judgeStorm(shot, def) end
    if def.form == "battle" then return judgeBattle(shot, def) end
    local sphere = entity and Registry:hasEntity(entity) and PhotoScene.sphereOf(def, entity)
    if not sphere then return failed("gone", "it is not here any more") end
    return PhotoJudge.judge(shot, subjectOf(def, "sphere", sphere))
end

---Brings a judged subject's places up to now, for a mark that follows it between two judgings. A star keeps
---its place: photo mode moves the stars for the frame it draws (`PhotoLight`), and they are judged where they are.
---@param subject PhotoSubject A verdict's
---@param def PhotoSubjectDef
---@param entity Entity|nil The thing a body's or station's commission names
function PhotoScene.follow(subject, def, entity)
    if subject.shape == "ships" then
        for _, s in ipairs(subject.ships) do
            if Registry:hasEntity(s.entity) then
                local p = s.body:getPos()
                s.x, s.y, s.z = p.x, p.y, p.z
            end
        end
    elseif entity and not (def.disc or def.glow) and Registry:hasEntity(entity) then
        subject.sphere = PhotoScene.sphereOf(def, entity) or subject.sphere
    end
end

return PhotoScene
