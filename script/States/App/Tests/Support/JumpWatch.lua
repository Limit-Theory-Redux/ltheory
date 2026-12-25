-- Logs what a jump waits on in a test app, and how long: each stage of the jump's job (its label, without
-- the counts in it) with its real seconds and its longest frame.
--
--   onInput: self.jumpWatch = self.jumpWatch or JumpWatch(); self.jumpWatch:look(self.loadJob)

---@class JumpWatch
---@field job table|nil The jump being watched
local JumpWatch = Class("JumpWatch", function(self)
    self.job = nil
end)

---Ends the stage it is in, and logs it.
---@param now number
function JumpWatch:close(now)
    if self.stage then
        Log.Info("JumpWatch: %s: %.2f s, longest frame %.0f ms", self.stage, now - self.since, self.longest * 1000)
    end
    self.stage = nil
end

---Looks at the running job once a frame; nil when there is none.
---@param job table|nil
function JumpWatch:look(job)
    local now = Engine:getTime()
    local frame = now - (self.last or now)
    self.last = now
    if self.stage then self.longest = math.max(self.longest, frame) end
    if job and (job.kind ~= "jump" or job.done) then job = nil end
    if job ~= self.job then
        self:close(now)
        if self.job then
            Log.Info("JumpWatch: jump %s to %s took %.2f s in all", tostring(self.job.from), tostring(self.job.to),
                now - self.began)
        end
        self.job, self.began = job, now
    end
    local stage = job and (job.label or ""):gsub("%s+%d.*$", "")
    if stage and stage ~= self.stage then
        self:close(now)
        self.stage, self.since, self.longest = stage, now, 0
    end
end

return JumpWatch
