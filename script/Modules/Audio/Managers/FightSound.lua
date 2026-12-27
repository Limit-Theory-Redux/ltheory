local SoundBoard = require("Modules.Audio.Managers.SoundBoard")
local ScaleConfig = require("Config.Gen.UniverseScaleConfig")

---What is heard of a fight: guns, hits, breaking shields and explosions, the player's and all others'. It hears of
---them as a `CombatListener`.
---
---A gun that fires faster than the ear can follow is one lasting sound while it fires, and one more shot rings out
---when it stops. A few others' guns have one of their own (`MOST_GUNS`); the shots of the rest are thinned out, and
---the engine makes a far rumble of what it can't give a voice.
---@class FightSound : CombatListener
---@overload fun(self: FightSound): FightSound class internal
---@overload fun(): FightSound class external
local FightSound = Class("FightSound", function(self)
    self.now = 0
    self.ownId = nil
    -- The hull points of the player's ship when whole.
    self.strength = nil
    -- Where the ear is; without one nobody listens.
    self.ear = nil
    -- When the player last fired or was hit, and when a blow last dulled the ears.
    self.foughtAt, self.stunnedAt = -math.huge, -math.huge
    ---@type table[] Guns with a lasting sound: `{ ship, weapon, kind, voice, till, pos, gain, pitch, reach, own }`
    self.guns = {}
    ---@type table[] Beams burning on something: `{ target, voice, at, pos, own }`
    self.contacts = {}
    ---@type table<integer, number> When each target was last heard to be hit
    self.hitAt = {}
    self.hitCount = 0
    ---@type table<integer, number> When a shot of each ship without a lasting sound was last heard
    self.shotAt = {}
    self.shotCount = 0
    ---@type table<WeaponDefinition, table> What each weapon sounds like
    self.kinds = setmetatable({}, { __mode = "k" })
end)

local MOST_GUNS, MOST_CONTACTS = 10, 4
local THINNED = 0.45  -- seconds between two shots heard of a ship whose gun has no lasting sound
local REMEMBERED = 256 -- times kept of targets and ships before all are forgotten
local PITCHES = { sm = 1, m = 0.93, l = 0.85, xl = 0.76 }

local function metres(m) return ScaleConfig:toGameUnits(m, "starSystem") end

---@param a Position
---@param b Position
local function apart(a, b)
    local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

local function log2(x) return math.log(x) / math.log(2) end

---What a weapon sounds like, worked out once.
---@param weapon WeaponDefinition
---@return table
function FightSound:kindOf(weapon)
    local kind = self.kinds[weapon]
    if kind then return kind end
    local config, effect = Config.audio.mix.guns, weapon.effect
    local beam = effect.kind == Enums.Weapon.Effect.Beam
    local lasts = beam and (effect.duration or weapon.cooldown) or 0
    local entry = config.kinds[weapon.id or weapon.baseWeaponId]
    if beam and lasts < 0.2 and weapon.cooldown > 0.25 then
        entry = config.projectile -- a pulse
    elseif not entry then
        entry = effect.guidance and config.missile or beam and config.beam or config.projectile
    end
    local size = weapon.mountSizeClass
    local gain = entry.gain or 0
    local points = (weapon.damage or 0)
    if points > config.damage then gain = gain + math.min(config.most, 3 * log2(points / config.damage)) end
    local loops = entry.loop ~= nil and (beam or weapon.cooldown < config.fast)
    kind = {
        sound = entry.sound, loop = loops and entry.loop or nil,
        pitch = (entry.pitch or 1) * (PITCHES[size] or 1), gain = gain,
        reach = metres(config.reach[size] or config.reach.m),
        last = lasts + math.max(config.gap, weapon.cooldown < 0.3 and weapon.cooldown * 1.6 or 0),
    }
    self.kinds[weapon] = kind
    return kind
end

---@param ship Entity|nil
---@param weapon WeaponDefinition
---@param pos Position|nil
function FightSound:onShot(ship, weapon, pos)
    if not ship or not self.ear then return end
    local id = tonumber(ship.id)
    local kind, own = self:kindOf(weapon), id == self.ownId
    if own then self.foughtAt = self.now end
    if kind.loop then
        local count = 0
        for _, gun in ipairs(self.guns) do
            if gun.ship == id and gun.weapon == weapon then
                gun.till = self.now + kind.last
                if pos then gun.pos = pos end
                return
            end
            if not gun.own then count = count + 1 end
        end
        pos = pos or self:placeOf(ship)
        if not pos then return end
        if own or (count < MOST_GUNS and apart(pos, self.ear) < kind.reach * 25) then
            local gain = kind.gain + (own and 0 or Config.audio.mix.guns.others)
            local group = own and MixGroup.Own or MixGroup.World
            self.guns[#self.guns + 1] = { ship = id, weapon = weapon, kind = kind, own = own, pos = pos, gain = gain,
                till = self.now + kind.last, group = group,
                voice = SoundBoard:start(kind.loop, group, pos, gain, kind.pitch, kind.reach) }
            -- The lasting sound sets in softly, somewhere in its round: the first shot is one by itself.
            if kind.sound then SoundBoard:play(kind.sound, group, id, pos, gain, kind.pitch, kind.reach) end
            return
        end
        if not kind.sound or self.now - (self.shotAt[id] or -1) < THINNED then return end
        if not self.shotAt[id] then self.shotCount = self.shotCount + 1 end
        self.shotAt[id] = self.now
    end
    pos = pos or self:placeOf(ship)
    if not kind.sound or not pos then return end
    if own then
        SoundBoard:play(kind.sound, MixGroup.Own, id, pos, kind.gain, kind.pitch)
    else
        SoundBoard:play(kind.sound, MixGroup.World, id, pos, kind.gain + Config.audio.mix.guns.others, kind.pitch,
            kind.reach)
    end
end

---Where a ship is; nil when it has no place any more. `SoundSystem` knows how to look.
---@param ship Entity|integer
---@return Position|nil
function FightSound:placeOf(ship)
    return self.locate and self.locate(ship) or nil
end

---How much louder or quieter than an ordinary hit one of `damage` points is.
---@param damage number
---@return number dB
local function strike(damage)
    local config = Config.audio.mix.hits
    if damage <= 0 then return config.range[1] end
    return math.max(config.range[1], math.min(config.range[2], 3 * log2(damage / config.damage)))
end

---@param targetId integer|nil
---@param pos Position
---@param onShield boolean
---@param damage number
---@param beam boolean
function FightSound:onImpact(targetId, pos, onShield, damage, beam)
    if not self.ear then return end
    local id = tonumber(targetId) or 0
    local own = id ~= 0 and id == self.ownId
    if own then
        self.foughtAt = self.now
        if not onShield and self.strength and damage > self.strength * Config.audio.mix.hits.heavy then
            self.stunnedAt = self.now
        end
    end
    if beam and self:burn(id, pos, own) then return end

    local config = Config.audio.mix.hits
    local last = self.hitAt[id]
    if last and self.now - last < config.together then return end
    if not last then self.hitCount = self.hitCount + 1 end
    self.hitAt[id] = self.now
    local sound = onShield and "ShieldHit" or "HullHit"
    if own then
        SoundBoard:play(sound, MixGroup.Own, 0, pos, strike(damage))
    else
        SoundBoard:play(sound, MixGroup.World, 0, pos, strike(damage) + config.others, 1, metres(config.reach))
    end
end

---A beam goes on burning on a target: true when that is heard by itself.
---@param id integer
---@param pos Position
---@param own boolean
---@return boolean
function FightSound:burn(id, pos, own)
    for _, contact in ipairs(self.contacts) do
        if contact.target == id then
            contact.at, contact.pos = self.now, pos
            return true
        end
    end
    if #self.contacts >= MOST_CONTACTS and not own then return false end
    local config = Config.audio.mix.hits
    local gain = config.contact.gain + (own and 0 or config.others)
    local group, reach = own and MixGroup.Own or MixGroup.World, metres(config.reach)
    self.contacts[#self.contacts + 1] = { target = id, at = self.now, pos = pos, gain = gain,
        voice = SoundBoard:start("BeamContact", group, pos, gain, 1, reach) }
    -- The first touch strikes as a shot does.
    return false
end

---@param targetId integer
---@param pos Position
function FightSound:onShieldBroken(targetId, pos)
    if not self.ear then return end
    if tonumber(targetId) == self.ownId then
        self.stunnedAt = self.now
        SoundBoard:play("ShieldBreak", MixGroup.Own, 0, pos)
    else
        local config = Config.audio.mix.hits
        SoundBoard:play("ShieldBreak", MixGroup.World, 0, pos, config.others, 1, metres(config.reach * 2))
    end
end

---@param pos Position
---@param size number
---@param kind string|nil
function FightSound:onBlast(pos, size, kind)
    if not self.ear then return end
    local config = Config.audio.mix.blasts
    local across = size / metres(1)
    local breach = kind == "breach"
    for _, class in ipairs(config) do
        if across <= class.size then
            local reach = math.max(config.reach[1], math.min(config.reach[2], across * config.radii))
            local gain = (class.gain or 0) + (breach and config.breach or 0)
            SoundBoard:play(class.sound, MixGroup.World, 0, pos, gain, 1, metres(reach))
            break
        end
    end
    if not breach and apart(pos, self.ear) < size * config.stun then self.stunnedAt = self.now end
end

---@param dt number
---@param ownId integer|nil The player's ship
---@param strength number|nil Its hull points when whole
---@param ear Position
function FightSound:update(dt, ownId, strength, ear)
    self.now = self.now + dt
    self.ownId, self.strength, self.ear = ownId, strength, ear
    local now, guns, contacts = self.now, self.guns, self.contacts
    for i = #guns, 1, -1 do
        local gun = guns[i]
        local pos = self:placeOf(gun.ship)
        if pos then gun.pos = pos end
        if now >= gun.till or not pos then
            local kind = gun.kind
            SoundBoard:stop(gun.voice, 0.05)
            if kind.sound then
                SoundBoard:play(kind.sound, gun.group, gun.ship, gun.pos, gun.gain, kind.pitch, kind.reach)
            end
            table.remove(guns, i)
        else
            SoundBoard:change(gun.voice, gun.pos, gun.gain, gun.kind.pitch)
        end
    end
    local last = Config.audio.mix.hits.contact.last
    for i = #contacts, 1, -1 do
        local contact = contacts[i]
        if now - contact.at > last then
            SoundBoard:stop(contact.voice, 0.15)
            table.remove(contacts, i)
        else
            SoundBoard:change(contact.voice, contact.pos, contact.gain, 1)
        end
    end
    if self.hitCount > REMEMBERED then self.hitAt, self.hitCount = {}, 0 end
    if self.shotCount > REMEMBERED then self.shotAt, self.shotCount = {}, 0 end
end

function FightSound:stop()
    for _, gun in ipairs(self.guns) do SoundBoard:stop(gun.voice, 0.2) end
    for _, contact in ipairs(self.contacts) do SoundBoard:stop(contact.voice, 0.2) end
    self.guns, self.contacts, self.hitAt, self.shotAt = {}, {}, {}, {}
    self.hitCount, self.shotCount = 0, 0
    self.foughtAt, self.stunnedAt = -math.huge, -math.huge
    self.ear = nil
end

return FightSound
