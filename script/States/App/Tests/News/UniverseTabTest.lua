-- Checks the game menu's Universe tab (`UniverseScreen`: News, Your story and Finds) without a game, on a history of
-- its own that plays on for some years. What the pages draw is written down instead of drawn. The tab stands where the
-- Codex stood and opens on what is unread (`tab`); Finds draws all the Codex screen draws (`finds`); the big place and
-- the list hold what they should, reading counts down the number and moves nothing (`front`); every story and
-- documentary stays inside its panel at three window sizes, and the wheel reaches its end (`fits`); the map turns to
-- the place of a story and has its own view back afterwards (`picture`); Your story has a chapter for each life
-- (`story`); Realms shows a realm, and the talk with its leader stays on the screen at three sizes, weighs what is put
-- on the table and closes again (`realms`).
--
-- Run: LTHEORY_MUTE=1 LTHEORY_BACKGROUND=1 ./target/release/ltr News/UniverseTabTest
local Application = require("States.Application")
local DrawEx = require("UI.DrawEx")
local Genesis = require("Modules.History.Managers.Genesis")
local History = require("Shared.History")
local Knowledge = require("Modules.Discovery.Managers.Knowledge")
local DiscoveryDefs = require("Shared.Definitions.DiscoveryDefs")
local LiveHistorySystem = require("Modules.Strategy.Systems.LiveHistorySystem")
local MapCamera = require("Modules.Map.MapCamera")
local MapScroll = require("Modules.Map.MapScroll")
local MapStyle = require("Modules.Map.MapStyle")
local PlayerStory = require("Modules.Player.Managers.PlayerStory")
local NewsReader = require("Modules.Map.Screens.News.NewsReader")
local GameMenu = require("Modules.Map.GameMenu")
local CodexScreen = require("Modules.Map.Screens.CodexScreen")
local UniverseScreen = require("Modules.Map.Screens.UniverseScreen")
local NewsDefs = require("Shared.Definitions.NewsDefs")
local NewsDesk = require("Modules.News.Managers.NewsDesk")
local NewsFront = require("Shared.News.NewsFront")
local NewsList = require("Shared.News.NewsList")

---@class UniverseTabTest: Application
local UniverseTabTest = Subclass("UniverseTabTest", Application)

local SEED, YEARS, SYSTEMS = 5, 1900, 185
local PLAYED_YEARS, PIECES = 25, 5
local SIZES = { { 1280, 720 }, { 1920, 1080 }, { 3440, 1440 } }

function UniverseTabTest:check(ok, what, ...)
    if ok then
        self.passed = self.passed + 1
    else
        self.failed = self.failed + 1
        if self.failed <= 20 then Log.Warn("UniverseTabTest: FAILED: " .. what, ...) end
    end
    return ok
end

---The map as far as the pages use it: its camera, the galaxy's places and the player's system.
local function standInView(model, here)
    local camera, d = MapCamera(), { count = #model.systems, px = {}, py = {}, pz = {}, names = {}, medianLink = 4 }
    for i, s in ipairs(model.systems) do d.px[i], d.py[i], d.pz[i], d.names[i] = s.x, 0, -s.y, s.name end
    function d.known() return true end
    local view = { camera = camera, data = d, here = here, time = 0, entries = {}, picks = {} }
    function view:systemPos(i) return d.px[i], d.py[i], d.pz[i] end
    function view:systemScreen(i) return camera:project(self:systemPos(i)) end
    function view:systemDistance() return 1 end
    function view:systemAlpha() return 0 end
    function view:letGo() self.follow = nil end
    function view:showSystem(id) self.away = id ~= here and id or nil end
    function view:select(what) self.selected = what end
    function view:flyTo(what) self.flownTo = what end
    return view
end

---Draws the shown tab once at a window's size; returns what was written: { text, x, y, w, h }, y its middle.
---@param w number
---@param h number
---@param dt number|nil
---@return table[] texts
function UniverseTabTest:frame(w, h, dt)
    self.texts, self.overlay.ui.buttons = {}, {}
    self.view.time = self.view.time + (dt or 0.02)
    self.view.camera:update(dt or 0.02, w, h)
    MapStyle.setWindow(w, h)
    MapScroll.frame()
    GameMenu.drawScreen(self.overlay, w, h)
    GameMenu.drawBar(self.overlay, w)
    return self.texts
end

---@param text string
---@return table|nil
function UniverseTabTest:find(text)
    for _, t in ipairs(self.texts) do
        if t[1] == text then return t end
    end
    return nil
end

---Clicks the last button drawn at a text.
function UniverseTabTest:click(text)
    local t = self:find(text)
    local hit
    for _, b in ipairs(t and self.overlay.ui.buttons or {}) do
        if t[2] >= b.x - 1 and t[2] <= b.x + b.w and t[3] >= b.y and t[3] <= b.y + b.h then hit = b end
    end
    if hit then hit.action() end
    return hit ~= nil
end

function UniverseTabTest:tab()
    local tab = GameMenu.tab("codex")
    self:check(#GameMenu.TABS == 5, "the bar grew to %d tabs", #GameMenu.TABS)
    self:check(tab.index == 5 and tab.name == "Universe" and tab.action == "Codex", "the tab or its key moved")
    local unread = NewsDesk.list:unread()
    self:check(unread > 3, "the player heard nothing (%d)", unread)
    UniverseScreen.page = "finds"
    GameMenu.show("codex")
    self:check(UniverseScreen.page == "news", "it opens on %s though news waits", UniverseScreen.page)
    self:frame(1920, 1080)
    local numbers = 0
    for _, t in ipairs(self.texts) do if t[1] == tostring(unread) then numbers = numbers + 1 end end
    self:check(numbers >= 2, "the number %d stands on the tab and on the page's name (%d times)", unread, numbers)
    for _, name in ipairs({ "NEWS", "YOUR STORY", "FINDS", "REALMS" }) do
        self:check(self:find(name), "the page's name %s is there", name)
    end
    self:check(self:click("FINDS") and UniverseScreen.page == "finds", "a click on Finds shows it")
    -- With nothing to read it opens where it was.
    local waiting = {}
    for _, item in ipairs(NewsDesk.list:heard()) do
        if not item.read then waiting[#waiting + 1], item.read = item, true end
    end
    GameMenu.show("ship")
    GameMenu.show("codex")
    self:check(UniverseScreen.page == "finds", "it opens on the page used last")
    self:frame(1920, 1080)
    for _, item in ipairs(waiting) do item.read = nil end
    UniverseScreen.show("news")
end

function UniverseTabTest:finds()
    Knowledge:clear()
    Knowledge:begin("explore")
    for i = 1, 6 do Knowledge:learn("system", i, 1 + i % 4, "scan", "system") end
    for i = 1, 5 do Knowledge:learn("field", i, 1 + i % 4, "passive", "field") end
    for _, on in ipairs({ true, false }) do
        local enabled = Knowledge.enabled
        if not on then Knowledge.enabled = function() return false end end
        self.texts = {}
        MapStyle.setWindow(1920, 1080)
        CodexScreen.draw(self.overlay, 64, 80, 1792, 952)
        local alone = self.texts
        UniverseScreen.show("finds")
        self:frame(1920, 1080)
        self:check(#alone >= (on and 40 or 3), "the Codex drew little (%d)", #alone)
        for _, t in ipairs(alone) do self:check(self:find(t[1]), "Finds has no \"%s\"", t[1]) end
        Knowledge.enabled = enabled
    end
    UniverseScreen.show("news")
end

function UniverseTabTest:front()
    local list, archive = NewsDesk.list, NewsDesk.archive
    for _, item in ipairs(list:heard()) do item.read = nil end
    for _, piece in ipairs(archive.pieces) do piece.read = nil end
    GameMenu.show("codex")
    self:frame(1920, 1080)
    -- The most important story is the headline and isn't in the list as well.
    local best
    for _, item in ipairs(list:heard()) do
        local score = NewsList.score(item, self.now)
        if item.worth >= NewsDefs.Big and (not best or score > NewsList.score(best, self.now)) then best = item end
    end
    if self:check(best, "there is no big story") then
        local t = self:find(best.head) or {}
        self:check(t[2] and t[2] < 200, "the big place doesn't show \"%s\"", best.head)
        local before = list:unread()
        self:frame(1920, 1080, NewsDefs.Front.readS + 0.5)
        self:check(list:unread() == before - 1 and best.read, "the story in the big place is read after a while")
    end
    -- Reading moves nothing: a story picked from the list stays where it is in it.
    self:frame(1920, 1080)
    local other
    for _, item in ipairs(list:heard()) do
        local t = not item.read and self:find(item.head)
        if t and t[2] > 1100 and t[3] < 900 then other = item break end
    end
    if self:check(other, "the list shows nothing unread") then
        local before = list:unread()
        self:check(self:click(other.head), "a story in the list can be clicked")
        self:frame(1920, 1080)
        self:check(other.read and list:unread() == before - 1, "a story picked is read")
        local order = {}
        for _, t in ipairs(self.texts) do if t[2] > 1100 then order[#order + 1] = t[1] end end
        self:frame(1920, 1080)
        local i = 0
        for _, t in ipairs(self.texts) do
            if t[2] > 1100 then
                i = i + 1
                if order[i] ~= t[1] then self:check(false, "the list moved at \"%s\"", t[1]) break end
            end
        end
    end
    -- On a quiet day the documentary that waits has the big place.
    for _, item in ipairs(list:heard()) do item.read = true end
    GameMenu.show("codex")
    self:frame(1920, 1080)
    local piece = archive.pieces[#archive.pieces]
    local title = archive:text(Genesis.last.model, piece).title
    local t = self:find(title) or {}
    self:check(t[2] and t[2] < 200, "a quiet day opens with \"%s\"", title)
    self:check(self:find("LOOKING BACK") and self:find("That is all for now."), "a quiet day has no end")
    self:frame(1920, 1080, NewsDefs.Front.readS + 0.5)
    self:check(piece.read, "a documentary is read as well")
    -- The folds at the bottom.
    self:check(self:find("YOUR MESSAGES"), "the player's messages are missing")
    self:check(self:click("YOUR MESSAGES"), "their heading can be clicked")
    self:frame(1920, 1080)
    self:check(self:find("YOUR MESSAGES")[3] < 200 and not self:find("LOOKING BACK"), "they have the list's place")
    self:check(self:click("YOUR MESSAGES"), "it can be folded away")
    self:frame(1920, 1080)
    self:check(self:find("LOOKING BACK"), "the day's news are back")
    -- What was read long ago goes under "Earlier", and every story is in one of the two.
    local front = NewsFront.lay(list, archive, self.now + 2 * NewsDefs.Front.freshS)
    self:check(#front.top + #front.earlier == #list:heard() and #front.earlier > 0, "a story is in neither list")
    self:check(#front.pieces + #front.older == #archive.pieces, "a documentary is in neither list")
    -- The filters split the stories between them.
    for _, name in ipairs({ "Galaxy", "Near you", "All" }) do
        self:check(self:click(name), "the filter %s can be clicked", name)
        self:frame(1920, 1080)
    end
end

---Your story: a chapter for each life, the latest first, folded and picked by a click, at every size.
function UniverseTabTest:story()
    local list, here = PlayerStory.list, self.view.here
    UniverseScreen.show("story")
    self:frame(1920, 1080)
    self:check(self:find("Nothing has happened yet.") and not self:find("WATCH YOUR STORY"), "an empty story has a film")
    list:begin("Mira Voss", 0)
    list:add("start", { place = here }, 0)
    for i = 1, 30 do list:add("built", { place = i, name = "Outpost " .. i }, i * 600) end
    list:add("died", { place = here, name = "Mira Voss", by = "raiders" }, 40000)
    list:finish(40000)
    list:begin("Sera Voss", 40000)
    list:add("wentOn", { place = here, what = "captain", name = "Sera Voss", who = "Mira Voss" }, 40000)
    for _, size in ipairs(SIZES) do
        GameMenu.show("ship")
        GameMenu.show("codex")
        UniverseScreen.show("story")
        self:frame(size[1], size[2])
        self:inside(size[1], size[2], "Your story")
        self:check(self:find("WATCH YOUR STORY"), "there is no film at %dx%d", size[1], size[2])
        local now, before = self:find("SERA VOSS"), self:find("MIRA VOSS")
        self:check(now and before and now[3] < before[3], "the chapters are not in order")
        self:check(self:find("You take over the ships of Mira Voss"), "the latest entry is missing")
    end
    self:frame(1920, 1080)
    self:check(self:click("You founded Outpost 30"), "an entry can be clicked")
    for _ = 1, 40 do self:frame(1920, 1080, 0.05) end
    self:check(self:find("Outpost 30, founded by you"), "the map doesn't name the entry picked")
    self:check(self:click("MIRA VOSS"), "a chapter can be clicked")
    self:frame(1920, 1080)
    self:check(not self:find("You founded Outpost 30"), "a chapter folded away still shows")
    self:check(self:click("MIRA VOSS"), "it can be opened again")
    PlayerStory:clear()
    UniverseScreen.show("news")
end

---Everything the shown page writes lies in the window and, in the big place, above its panel's edge.
function UniverseTabTest:inside(w, h, what)
    local k = MapStyle.scale
    local bottom, right = h - 48 * k, 64 * k + (w - 128 * k) * 0.625
    for _, t in ipairs(self.texts) do
        if t[3] > 110 * k and t[3] < h - 40 * k then
            self:check(t[3] + t[4] * 0.4 <= bottom, "%s at %dx%d: \"%s\" is under the panel", what, w, h, t[1])
            if t[2] < right - 60 * k and t[5] == 0 then
                self:check(t[2] + t[6] <= right + 1, "%s at %dx%d: \"%s\" leaves the panel", what, w, h, t[1])
            end
        end
    end
end

function UniverseTabTest:fits()
    local list, archive, model = NewsDesk.list, NewsDesk.archive, Genesis.last.model
    for _, item in ipairs(list:heard()) do item.read = nil end
    local front = NewsFront.lay(list, archive, self.now)
    local subjects = {}
    for _, item in ipairs(list:heard()) do subjects[#subjects + 1] = { item = item, last = list:article(item) } end
    for _, piece in ipairs(front.pieces) do subjects[#subjects + 1] = { piece = piece, last = archive:text(model, piece) } end
    local last = archive:text(model, front.pieces[#front.pieces]).title
    for _, size in ipairs(SIZES) do
        local w, h = size[1], size[2]
        GameMenu.show("codex")
        self:frame(w, h)
        self:inside(w, h, "the page")
        -- The list down to its end.
        MapScroll.frame()
        local r = MapScroll.rect("newsList")
        self:check(r, "the list has no place")
        MapScroll.wheel(r[1] + 5, r[2] + 5, 500)
        self:frame(w, h)
        self:inside(w, h, "the list's end")
        self:check(self:find("YOUR MESSAGES") and self:find(last), "the wheel doesn't reach the list's end at %dx%d", w, h)
        for _, subject in ipairs(subjects) do
            local name = subject.piece and subject.last.title or subject.item.head
            for i = #list.items, 1, -1 do list.items[i].read = true end
            for _, piece in ipairs(archive.pieces) do piece.read = piece ~= subject.piece or nil end
            local kept, worth = list.items, subject.item and subject.item.worth
            if subject.item then
                subject.item.read, subject.item.worth, list.items = nil, 100, { subject.item }
            end
            GameMenu.show("codex")
            self:frame(w, h)
            self:check(self.texts[1], "nothing is drawn for %s", name)
            self:inside(w, h, name)
            local paras = subject.item and subject.last.paras or subject.last.chapters[#subject.last.chapters].paras
            local final = paras[#paras]:match("(%S+)$")
            local function ends()
                for _, t in ipairs(self.texts) do
                    if t[2] < w * 0.6 and t[1]:sub(-#final) == final then return true end
                end
                return false
            end
            if not ends() then
                self.scrolled = self.scrolled + 1
                MapScroll.frame()
                local a = MapScroll.rect("newsReader")
                MapScroll.wheel(a[1] + 5, a[2] + 5, 500)
                self:frame(w, h)
                self:inside(w, h, name)
                self:check(ends(), "the wheel doesn't reach the end of \"%s\" at %dx%d", name, w, h)
            end
            if subject.item then list.items, subject.item.worth = kept, worth end
        end
        -- A text longer than any of them.
        local para = ("A sentence like the others. "):rep(12)
        for _, columns in ipairs({ 1, 2 }) do
            local text = {
                key = "long" .. columns, stamp = "", head = "A long one", paper = "Test", meta = "", open = para, actions = {},
            }
            local paras = {}
            for i = 1, 24 do paras[i] = para .. "End" .. i end
            if columns == 2 then text.chapters = { { title = "One", paras = paras } } else text.paras = paras end
            local function draw()
                self.texts = {}
                MapScroll.frame()
                NewsReader.draw(self.overlay, text, 0, 0, w * 0.6, h * 0.8)
            end
            local seen = {}
            for _ = 1, 400 do
                draw()
                for _, t in ipairs(self.texts) do
                    local n = t[1]:match("End(%d+)$")
                    if n then seen[tonumber(n)] = true end
                    self:check(t[3] <= h * 0.8, "a long text leaves its panel at %dx%d", w, h)
                end
                MapScroll.frame()
                local r = MapScroll.rect("newsReader")
                if not MapScroll.wheel(r[1] + 5, r[2] + 5, 3) then break end
            end
            self:check(#seen == 24, "the wheel shows %d of 24 paragraphs in %d columns", #seen, columns)
        end
    end
end

function UniverseTabTest:picture()
    local list, view = NewsDesk.list, self.view
    local kept, place = list.items, nil
    for _, item in ipairs(list:heard()) do
        item.read = nil
        if item.place and item.place ~= view.here then list.items, place, item.worth = { item }, item.place, 10 end
    end
    GameMenu.show("map")
    for i = 1, 3 do view.camera.focus[i] = 10 * i end
    view.camera.dist, view.camera.distTarget, view.camera.flight = 33, 33, nil
    GameMenu.show("codex")
    for _ = 1, 40 do self:frame(1920, 1080, 0.05) end
    if self:check(place, "no story has a place") then
        local x, y = view:systemScreen(place)
        local wx, wy, ww, wh = UniverseScreen.window(self.overlay, 64, 80, 1792, 952)
        self:check(math.abs(x - wx - ww * 0.5) < 3 and math.abs(y - wy - wh * 0.5) < 3,
            "the place is in the middle of the picture (%.0f, %.0f of %.0f, %.0f)", x, y, wx + ww * 0.5, wy + wh * 0.5)
    end
    GameMenu.show("ship")
    self:check(view.camera.focus[2] == 20 and view.camera.dist == 33, "the map has its own view back")
    GameMenu.show("codex")
    self:frame(1920, 1080)
    self:check(self:click("SHOW ON MAP"), "the button shows the place on the map")
    self:check(GameMenu.current == "map" and view.flownTo and view.flownTo.system == place, "the map flies to the place")
    list.items = kept
    -- A war begins nowhere: the map shows who was attacked.
    for _, item in ipairs(kept) do
        if item.picks and not item.place and item.sides then
            list.items, item.read, item.worth = { item }, nil, 10
            GameMenu.show("codex")
            self:frame(1920, 1080)
            self:check(self:find("SHOW ON MAP"), "\"%s\" has no place on the map", item.head)
        end
    end
    list.items = kept
end

function UniverseTabTest:realms()
    local RealmsPage = require("Modules.Map.Screens.RealmsPage")
    GameMenu.show("codex")
    UniverseScreen.show("realms")
    self:frame(1920, 1080)
    local id = RealmsPage.picked()
    if not self:check(id, "a realm is shown") then return end
    self:check(self:find("Their word"), "and what its word is worth")
    for _, size in ipairs(SIZES) do
        local w, h = size[1], size[2]
        self:frame(w, h)
        if not self:check(self:click("TALK TO THEM"), "the talk opens at %d x %d", w, h) then return end
        self:frame(w, h)
        self:check(self:find("BOTH OF YOU") and self:find("WHY, IN THEIR EYES"), "the talk is drawn")
        local speaks = false
        for _, t in ipairs(self.texts) do speaks = speaks or t[1]:find("^“") ~= nil end
        self:check(speaks, "the leader speaks")
        self:check(self:find("+  Credits") ~= nil, "credits can be given")
        for _, t in ipairs(self.texts) do
            local on = t[2] >= 0 and t[2] <= w and t[3] >= 0 and t[3] <= h
            self:check(on, "\"%s\" is off the screen at %d x %d", t[1], w, h)
        end
        self:click("+  Credits")
        self:frame(w, h)
        self:check(self:find("Credits  1,000"), "credits are on the table")
        self:check(self:click("CLEAR"), "the table can be cleared")
        self:frame(w, h)
        self:check(self:find("Nothing on the table yet"), "and is empty")
        self:check(self:click("BACK"), "the talk can be left")
        self:frame(w, h)
        self:check(not self:find("BOTH OF YOU") and self:find("TALK TO THEM"), "the page is back")
    end
    UniverseScreen.show("news")
end

function UniverseTabTest:onInit()
    self.passed, self.failed, self.scrolled = 0, 0, 0
    local model = History.runOnGalaxy(nil, SEED, YEARS, { systems = SYSTEMS })
    local here
    for _, system in ipairs(model.systems) do
        if system.owner and system.capital then here = here or system.id end
    end
    Genesis.last = { model = model }
    NewsDesk:clear()
    NewsDesk:begin(model, 0)
    self.now = 0
    for _ = 1, PLAYED_YEARS do
        model:run(1, 1)
        self.now = self.now + NewsDefs.LookS
        NewsDesk:look(model, self.now, here)
        NewsDesk.list:hear(self.now)
    end
    self.now = self.now + NewsDefs.Reach * NewsDefs.JumpS
    NewsDesk.list:hear(self.now)
    for i = 1, PIECES do NewsDesk.archive:search(model, i * NewsDefs.LookS) end
    LiveHistorySystem.system, LiveHistorySystem.game = here, { playTime = self.now }
    self.view = standInView(model, here)
    self.view.camera:update(0.02, 1920, 1080)
    self.overlay = { view = self.view, ui = { buttons = {} }, place = function() end }
    -- What is drawn is written down.
    local kept = {}
    for name, f in pairs(DrawEx) do
        if type(f) == "function" and (name:find("^Simple") or name == "Ring") then
            kept[name], DrawEx[name] = f, function() end
        end
    end
    local text = MapStyle.text
    MapStyle.text = function(s, size, x, y, w, h, _, _, face, ax)
        local tw = MapStyle.font(face or MapStyle.Font.Medium, size):getSize2(s).x
        self.texts[#self.texts + 1] = { s, x + (ax or 0) * (w - tw), y + h * 0.5, size * MapStyle.scale, ax or 0, tw }
    end
    for _, part in ipairs({ "tab", "finds", "front", "fits", "picture", "story", "realms" }) do
        local ok, err = xpcall(function() self[part](self) end, debug.traceback)
        self:check(ok, "%s ran (%s)", part, tostring(err))
    end
    MapStyle.text = text
    for name, f in pairs(kept) do DrawEx[name] = f end
    Log.Info("UniverseTabTest: %d checks passed, %d failed; %d texts were longer than their place", self.passed, self.failed,
        self.scrolled)
    self:quit(self.failed == 0 and Core.ExitCode.Success or Core.ExitCode.Failure)
end

return UniverseTabTest
