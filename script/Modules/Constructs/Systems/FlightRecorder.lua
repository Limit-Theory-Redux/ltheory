--- The player ship's flight recorder: the hits it took and dealt, kept for
--- the death screen (DeathPanel) so it can say how the ship was lost.
---
--- Fed one hit at a time (Meridian:onCombatHit). It keeps the current fight
--- (hits with no gap of `FIGHT_GAP` seconds between them) and turns the
--- incoming hits into a few lines: an attacker opening fire, the shields
--- going down, the hull passing 75/50/25%, and the killing blow.

---@class (exact) FlightRecorderHit
---@field incoming boolean the player's ship was hit (else it hit someone)
---@field attacker string|nil who fired, as the player knows them
---@field weapon string|nil
---@field hazard string|nil environmental hazard name (when not weapon fire)
---@field damage number before shields
---@field shield number|nil the ship's shields after the hit, 0..1 (nil: none fitted)
---@field hull number the ship's hull after the hit, 0..1
---@field killed boolean

---@class (exact) FlightRecorderLine
---@field at number sim time
---@field text string
---@field detail string|nil the weapon, shown dim after the text
---@field final boolean|nil the killing blow

---@class (exact) FlightRecorderSummary
---@field lines { t: number, text: string, detail: string|nil, final: boolean|nil }[] t: seconds before the end (<= 0)
---@field taken number damage taken this fight
---@field dealt number damage dealt this fight
---@field duration number seconds from the fight's first hit to the end

---@class (exact) FlightRecorder
---@field WINDOW number seconds of lines the death screen shows
---@field FIGHT_GAP number a quiet spell this long ends a fight
---@field MAX_LINES integer
---@field lines FlightRecorderLine[]
---@field fightStart number|nil
---@field lastHit number|nil
---@field taken number
---@field dealt number
---@field shieldsUp boolean
---@field hullMark number the lowest hull threshold reported this fight
---@field seen table<string, number> attacker -> when they last hit
local FlightRecorder = {}

FlightRecorder.WINDOW = 12     -- seconds of lines the death screen shows
FlightRecorder.FIGHT_GAP = 20  -- a quiet spell this long ends a fight
FlightRecorder.MAX_LINES = 6
local THRESHOLDS = { 0.75, 0.5, 0.25 }

function FlightRecorder:reset()
    self.lines = {}
    self.fightStart = nil
    self.lastHit = nil
    self.taken = 0
    self.dealt = 0
    self.shieldsUp = true
    self.hullMark = 1
    self.seen = {}
end

FlightRecorder:reset()

---@param now number
---@param text string
---@param detail string|nil
---@param final boolean|nil
function FlightRecorder:line(now, text, detail, final)
    self.lines[#self.lines + 1] = { at = now, text = text, detail = detail, final = final }
    -- Only the end of the fight is ever shown
    while #self.lines > 4 * FlightRecorder.MAX_LINES do table.remove(self.lines, 1) end
end

--- A hit on or by the player's ship at sim time `now`.
---@param now number
---@param hit FlightRecorderHit
function FlightRecorder:hit(now, hit)
    if not self.lastHit or now - self.lastHit >= FlightRecorder.FIGHT_GAP then
        self:reset()
        self.fightStart = now
    end
    self.lastHit = now
    if not hit.incoming then
        self.dealt = self.dealt + math.max(0, hit.damage)
        return
    end
    self.taken = self.taken + math.max(0, hit.damage)
    local detail = hit.weapon or hit.hazard
    if hit.hazard then
        local last = self.seen[hit.hazard]
        if not last or now - last >= FlightRecorder.FIGHT_GAP then
            self:line(now, hit.hazard, nil)
        end
        self.seen[hit.hazard] = now
    else
        local who = hit.attacker or "Unknown contact"
        local last = self.seen[who]
        if not last or now - last >= FlightRecorder.FIGHT_GAP then
            self:line(now, string.format("%s opens fire", who), hit.weapon)
        end
        self.seen[who] = now
    end
    if hit.killed then
        self:line(now, "Hull breach", detail, true)
        return
    end
    if hit.shield then
        if self.shieldsUp and hit.shield <= 0 then
            self:line(now, "Shields down", detail)
        end
        self.shieldsUp = hit.shield > 0
    end
    local mark = nil
    for _, th in ipairs(THRESHOLDS) do
        if hit.hull <= th and th < self.hullMark then mark = th end
    end
    if mark then
        self.hullMark = mark
        self:line(now, string.format("Hull %d%%", math.floor(hit.hull * 100 + 0.5)), detail)
    end
end

--- What the death screen shows, the ship lost at `now`; nil when nothing
--- was recorded leading up to it.
---@param now number
---@return FlightRecorderSummary|nil
function FlightRecorder:summary(now)
    if not self.lastHit or now - self.lastHit >= FlightRecorder.FIGHT_GAP or #self.lines == 0 then
        return nil
    end
    ---@type { t: number, text: string, detail: string|nil, final: boolean|nil }[]
    local out = {}
    for _, l in ipairs(self.lines) do
        if now - l.at <= FlightRecorder.WINDOW then
            out[#out + 1] = { t = l.at - now, text = l.text, detail = l.detail, final = l.final }
        end
    end
    while #out > FlightRecorder.MAX_LINES do table.remove(out, 1) end
    if #out == 0 then return nil end
    return {
        lines = out,
        taken = self.taken,
        dealt = self.dealt,
        duration = now - (self.fightStart or now),
    }
end

return FlightRecorder
