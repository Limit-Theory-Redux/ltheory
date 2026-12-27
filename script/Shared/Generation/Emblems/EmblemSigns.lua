-- Every way of building an emblem's sign, by the name its rules have (`EmblemSigns` ruleset).
-- Design: doc/script/emblems.md

---@type table<string, fun(m: table, hand: EmblemHand): EmblemShape>
local Signs = {}
for _, part in ipairs({ "SkySigns", "RuleSigns", "WorldSigns" }) do
    for name, build in pairs(require("Shared.Generation.Emblems." .. part)) do
        assert(not Signs[name], "EmblemSigns: two signs named " .. name)
        Signs[name] = build
    end
end

return Signs
