-- Design: doc/script/news.md ("The text program")

---@class NewsAngle
---@field name string
---@field worth number How much the angle is worth telling: of the angles that are true, the best one is taken
---@field when fun(sheet: NewsSheet, writer: NewsWriter): any A table of words for the texts, or true; nil: not true
---@field head (string|table)[] Headlines
---@field lead (string|table)[] First sentences
---@field leadA string[]|nil First sentences of a paper that belongs to the side that acts
---@field leadB string[]|nil First sentences of a paper that belongs to the side it happens to

---What a kind of event is told with. Each part gives clauses for `NewsWriter:sentences`, or nil.
---@class NewsDesk
---@field angles NewsAngle[]
---@field own table|nil Headlines of the sides' own papers, for the angles in `only`
---@field details (fun(sheet: NewsSheet, writer: NewsWriter): table[]|nil)|nil
---@field quote (fun(sheet: NewsSheet, writer: NewsWriter): table[]|nil)|nil
---@field background (fun(sheet: NewsSheet, writer: NewsWriter): table[]|nil)|nil
---@field other (fun(sheet: NewsSheet, writer: NewsWriter): table[]|nil)|nil What else happened in the same story
---@field next (fun(sheet: NewsSheet, writer: NewsWriter): table[]|nil)|nil How things stand now

---The desks, by the kind of event they write about (`CivEvent.kind`, or a live event's own word).
---@type table<string, NewsDesk>
local Desks = {}

for _, part in ipairs({
    require("Shared.News.Desks.War"),
    require("Shared.News.Desks.Power"),
    require("Shared.News.Desks.Accords"),
    require("Shared.News.Desks.Realms"),
    require("Shared.News.Desks.Places"),
    require("Shared.News.Desks.Live"),
}) do
    for kind, desk in pairs(part) do Desks[kind] = desk end
end

return Desks
