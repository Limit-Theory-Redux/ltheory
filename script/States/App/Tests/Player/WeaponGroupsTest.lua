-- The player's weapon groups (doc/script/player.md, "Weapon groups"; `PlayerWeaponGroups`), in a running
-- game: starts the default scenario with the player's fighter armed with autocannons and checks that
--   1. the ship's groups follow its fit: its guns in group 1, the mining laser last, group 1 picked, and
--      the HUD's weapons feed shows them (a gun icon a mount, the laser's crystal);
--   2. the wheel (fed through its binding, as the mouse wheel does) picks the next group down and the
--      one before up, round the ends, once a turn however fast a touchpad's notches come; while the
--      player steers the chase camera leaves it the wheel;
--   3. the trigger fires the picked group's mounts alone (the guns split into two groups);
--   4. with the mining laser's group picked the trigger holds the laser on, and the guns stay quiet;
--   5. the groups and the pick last through a save and a load.
-- The test feeds the trigger and the wheel itself, so the live mouse doesn't count. Logs each failed
-- check and ends with a failure exit code.
--
--   LTHEORY_BACKGROUND=1 LTHEORY_MUTE=1 ./target/debug/ltr Player/WeaponGroupsTest
--   LTHEORY_WEAPON_GROUPS_SHOTS   a folder: screenshots of the HUD after a pick, firing, and mining

local Scenarios          = require('Config.Scenarios')
local Economy            = require('Modules.Economy.Components')
local Player             = require('Modules.Player.Components')
local ArmamentRecipes    = require('Shared.Definitions.ArmamentRecipeDefs')
local PlayerArmament     = require('Modules.Player.Managers.PlayerArmament')
local PlayerWeaponGroups = require('Modules.Player.Managers.PlayerWeaponGroups')
local PlayerController   = require('Modules.Constructs.Systems.PlayerController')
local ShipActions        = require('Input.ActionBindings.ShipActions')
local HudFeeds           = require('Modules.UI.HudFeeds')
local GameSave           = require('States.GameSave')
local Game               = require('States.App.LTheoryRedux')

---@class WeaponGroupsTest: LimitTheoryRedux
local WeaponGroupsTest = Subclass("WeaponGroupsTest", Game)

local SHOTS = os.getenv('LTHEORY_WEAPON_GROUPS_SHOTS')
local SLOT = "test-weapon-groups"
-- Frames each step waits before the next, and frames the trigger is held to count shots.
local STEP_FRAMES = 3
local FIRE_FRAMES = 90
-- Frames any one step may wait for something (the armament, a save, a load) before it counts as failed.
local STEP_LIMIT = 3600

Config.paths.files = Directory.GetPrefPath(Config.org, 'WeaponGroupsTest')

-- Every fighter, the player's too, carries autocannons: two mounts of one gun.
ArmamentRecipes.armFightersWith(Enums.Weapon.Type.Autocannon)

local scenario = {}
for key, value in pairs(Scenarios.default) do scenario[key] = value end
WeaponGroupsTest.autostartScenario = scenario
WeaponGroupsTest.autostartSeed = 3

-- The test's trigger (nil: the player's own) and its wheel notches for the next frame.
local trigger, wheel = false, 0
local realFireHeld = PlayerController.fireHeld
function PlayerController:fireHeld()
    if trigger ~= nil then return trigger end
    return realFireHeld(self)
end
local realWheel = ShipActions.WeaponGroup.get
ShipActions.WeaponGroup.get = function(binding)
    if trigger ~= nil then return wheel end
    return realWheel(binding)
end

function WeaponGroupsTest:onInit()
    Game.onInit(self)
    if SHOTS then self.captureMode = true end
end

function WeaponGroupsTest:captureTick()
    if not self.shot then return end
    local path = self.shot
    self.shot = nil
    self:captureSave(path)
    Log.Info("WeaponGroupsTest: saved %s", path)
end

function WeaponGroupsTest:snap(name)
    if SHOTS then self.shot = SHOTS .. "/weapon-groups-" .. name .. ".png" end
end

function WeaponGroupsTest:check(ok, what, ...)
    if ok then
        self.passed = (self.passed or 0) + 1
        Log.Info("WeaponGroupsTest: ok - " .. what, ...)
    else
        self.failed = (self.failed or 0) + 1
        Log.Warn("WeaponGroupsTest: FAILED: " .. what, ...)
    end
    return ok
end

function WeaponGroupsTest:finish()
    os.remove(GameSave.path(SLOT))
    ArmamentRecipes.armFightersWith(nil)
    trigger = nil
    Log.Info("WeaponGroupsTest: %d checks passed, %d failed", self.passed or 0, self.failed or 0)
    self.done = true
    self:quit((self.failed or 0) == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

---The groups as text: each group's kind and mounts, the picked one starred.
local function describe(cmp)
    local parts = {}
    for i, group in ipairs(cmp and cmp.groups or {}) do
        parts[i] = string.format("%s%d %s{%s}", i == cmp.picked and "*" or "", i, group.kind,
            table.concat(group.mounts, ","))
    end
    return table.concat(parts, " ")
end

---The battery's mount names, in its order.
local function mountIds()
    local ids = {}
    for _, mount in ipairs(PlayerArmament.battery.turrets) do ids[#ids + 1] = mount.mountId end
    return ids
end

---Starts counting each mount's shots: a shot starts its cooldown, which jumps above 0 (an idle one
---stays at minus a frame's time, which moves with the frame rate).
function WeaponGroupsTest:countShots()
    self.shots, self.cooldowns = {}, {}
    for _, mount in ipairs(PlayerArmament.battery.turrets) do
        self.shots[mount.mountId], self.cooldowns[mount.mountId] = 0, mount.component.cooldown or 0
    end
end

function WeaponGroupsTest:tallyShots()
    if not self.shots or not PlayerArmament.battery then return end
    for _, mount in ipairs(PlayerArmament.battery.turrets) do
        local id, cooldown = mount.mountId, mount.component.cooldown or 0
        if cooldown > 0 and cooldown > (self.cooldowns[id] or 0) + 1e-6 then
            self.shots[id] = (self.shots[id] or 0) + 1
        end
        self.cooldowns[id] = cooldown
    end
end

function WeaponGroupsTest:groups() return self.playerShip:get(Player.WeaponGroups) end

---Gives the ship `groups` and the pick `picked`, checked against the mounts at the next frame.
function WeaponGroupsTest:setGroups(groups, picked)
    local cmp = self:groups()
    cmp.groups, cmp.picked = groups, picked
    PlayerWeaponGroups.cmp = nil
end

---Turns the wheel `n` notches in the next frame, the last pick long enough ago to pick again.
local function notch(n)
    PlayerWeaponGroups.turnedAt = -math.huge
    wheel = n
end

-- The steps, one a call; a step returns true when done (nil: call it again next frame).
local steps = {}

-- 1. The groups follow the fit.
steps[#steps + 1] = function(self)
    if not PlayerArmament.battery or PlayerWeaponGroups:count() == 0 or not HudFeeds.weapons then return end
    local cmp, ids = self:groups(), mountIds()
    self:check(#ids == 2, "the fighter has two mounts (%s)", table.concat(ids, ","))
    local guns, mining = cmp.groups[1], cmp.groups[2]
    self:check(#cmp.groups == 2 and guns.kind == "guns" and mining.kind == "mining" and cmp.picked == 1,
        "the guns are group 1, the mining laser group 2, group 1 picked (%s)", describe(cmp))
    self:check(guns ~= nil and table.concat(guns.mounts, ",") == table.concat(ids, ","),
        "group 1 holds both mounts (%s)", describe(cmp))
    local feed = HudFeeds.weapons
    local icons = {}
    for i, group in ipairs(feed.groups) do icons[i] = table.concat(group.icons, ",") end
    self:check(#feed.groups == 2 and icons[1] == "gun,gun" and icons[2] == "mining" and feed.picked == 1,
        "the HUD's weapons feed shows them (%s; picked %d)", table.concat(icons, " | "), feed.picked)
    self:check(self.player.controllers[Enums.CameraMode.Chase].wheelTaken == true,
        "while the player steers the chase camera leaves the wheel to the groups")
    self.since = HudFeeds:since("group")
    notch(-1)
    return true
end

-- 2. The wheel picks.
steps[#steps + 1] = function(self)
    local cmp = self:groups()
    self:check(cmp.picked == 2, "a notch down picks group 2 (%s)", describe(cmp))
    self:check(HudFeeds:since("group") < self.since, "and the HUD feeds note a pick")
    self:snap("picked")
    notch(-1)
    return true
end

steps[#steps + 1] = function(self)
    self:check(self:groups().picked == 1, "a notch down from the last picks the first (%s)", describe(self:groups()))
    notch(1)
    return true
end

steps[#steps + 1] = function(self)
    self:check(self:groups().picked == 2, "a notch up from the first picks the last (%s)", describe(self:groups()))
    local t = PlayerWeaponGroups.turnedAt + 1
    local first, soon, later = PlayerWeaponGroups:turn(-1, t), PlayerWeaponGroups:turn(-1, t + 0.05),
        PlayerWeaponGroups:turn(-1, t + 0.2)
    self:check(first and not soon and later, "notches closer than %.2f s pick once (%s %s %s)",
        PlayerWeaponGroups.turnGapS, tostring(first), tostring(soon), tostring(later))
    PlayerWeaponGroups.turnedAt = -math.huge
    -- 3. Each gun in a group of its own, the first picked.
    local ids = mountIds()
    self:setGroups({ { kind = "guns", mounts = { ids[1] } }, { kind = "guns", mounts = { ids[2] } },
        { kind = "mining", mounts = {} } }, 1)
    return true
end

steps[#steps + 1] = function(self)
    self:check(#self:groups().groups == 3, "groups of the player's own are kept (%s)", describe(self:groups()))
    self:countShots()
    trigger = true
    return true
end

---A step that holds the trigger for FIRE_FRAMES and then checks that only mount `n` fired.
local function firesOnly(n)
    return function(self)
        self.fireFrames = (self.fireFrames or 0) + 1
        if self.fireFrames == 45 and n == 1 then self:snap("firing") end
        if self.fireFrames < FIRE_FRAMES then return end
        self.fireFrames = 0
        trigger = false
        local ids = mountIds()
        local other = ids[3 - n]
        self:check(self.shots[ids[n]] > 0 and self.shots[other] == 0,
            "the trigger fires group %d's gun alone (%s: %d shots, %s: %d)", n, ids[n], self.shots[ids[n]], other,
            self.shots[other])
        return true
    end
end

steps[#steps + 1] = firesOnly(1)

steps[#steps + 1] = function(self)
    PlayerWeaponGroups:pick(2)
    self:countShots()
    trigger = true
    return true
end

steps[#steps + 1] = firesOnly(2)

-- 4. The mining laser's group.
steps[#steps + 1] = function(self)
    PlayerWeaponGroups:pick(3)
    self:countShots()
    trigger = true
    return true
end

steps[#steps + 1] = function(self)
    self.fireFrames = (self.fireFrames or 0) + 1
    if self.fireFrames == 15 then self:snap("mining") end
    if self.fireFrames < 30 then return end
    self.fireFrames = 0
    self:check(self.playerShip:get(Economy.Mining) ~= nil,
        "with the mining group picked the trigger turns the laser on")
    local ids = mountIds()
    self:check(self.shots[ids[1]] == 0 and self.shots[ids[2]] == 0, "and the guns stay quiet (%d, %d shots)",
        self.shots[ids[1]], self.shots[ids[2]])
    local feed = HudFeeds.weapons
    self:check(feed.groups[3] and feed.groups[3].firing, "the HUD's weapons feed shows the laser's group at work")
    trigger = false
    return true
end

steps[#steps + 1] = function(self)
    self:check(self.playerShip:get(Economy.Mining) == nil, "letting go of the trigger turns the laser off")
    -- 5. Saved: the three groups, group 2 picked.
    PlayerWeaponGroups:pick(2)
    self.saved = describe(self:groups())
    self:check(self:saveGame(SLOT, { name = "WeaponGroupsTest" }), "the game starts saving")
    return true
end

steps[#steps + 1] = function(self)
    if self.saveJob then return end
    self:check(self:requestLoad(GameSave.path(SLOT)), "the save starts loading")
    return true
end

steps[#steps + 1] = function(self)
    if self.loadJob or not self.playerShip or not PlayerArmament.battery or PlayerWeaponGroups:count() == 0 then
        return
    end
    self:check(self.lastLoad ~= nil and not self.loadError, "the save loaded (%s)", tostring(self.loadError))
    local notes = self.lastLoad and self.lastLoad:reportLines() or {}
    self:check(#notes == 0, "the load has nothing to report (%s)", table.concat(notes, "; "))
    local loaded = describe(self:groups())
    self:check(loaded == self.saved, "after the load the groups and the pick are back (%s; saved %s)", loaded,
        self.saved)
    return true
end

steps[#steps + 1] = function(self) return self:finish() end

function WeaponGroupsTest:onInput(data)
    Game.onInput(self, data)
    if self.done or not self.playerShip or self.historyTimelapse then return end
    self:tallyShots()
    self.frames = (self.frames or 0) + 1
    self.stepFrames = (self.stepFrames or 0) + 1
    -- A step's notches are read in the frame after it; they end there.
    if self.wheelAt and self.wheelAt < self.frames then wheel, self.wheelAt = 0, nil end
    if self.frames < 60 or self.stepFrames < STEP_FRAMES then return end
    self.step = self.step or 1
    local step = steps[self.step]
    if not step then return end
    local before = wheel
    if step(self) then
        self.step, self.stepFrames = self.step + 1, 0
    elseif self.stepFrames > STEP_LIMIT then
        self:check(false, "step %d in time", self.step)
        self:finish()
    end
    if wheel ~= before and wheel ~= 0 then self.wheelAt = self.frames end
end

return WeaponGroupsTest
