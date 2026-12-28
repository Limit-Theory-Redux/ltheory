local NameCulture = require("Shared.History.NameCulture")

-- Design: doc/script/news.md ("The text program")

---The small grammar of the news: numbers, years, lists and names the way people say them.
local Words = {}

local ONES = { "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve" }
local ORD = {
    "first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth", "eleventh",
    "twelfth",
}

---A count people would say: exact and in words up to twelve, then in figures.
---@param n number
---@return string
function Words.num(n)
    n = math.floor(n + 0.5)
    return ONES[n] or tostring(n)
end

---A count nobody knows exactly: "about 40", "nearly 200", "more than 300".
---@param n number
---@return string
function Words.about(n)
    if n < 1.5 then return "one" end
    if n < 11 then return Words.num(n) end
    if n < 14 then return "about a dozen" end
    local step = n < 50 and 5 or n < 100 and 10 or n < 300 and 25 or n < 1000 and 50 or 100
    local r = math.floor(n / step + 0.5) * step
    if n > r * 1.02 then
        return "more than " .. r
    elseif n < r * 0.98 then
        return "nearly " .. r
    end
    return "about " .. r
end

---People, from millions.
---@param m number
---@return string
function Words.people(m)
    if m < 0.95 then return string.format("about %d,000", math.max(1, math.floor(m * 10 + 0.5)) * 100) end
    if m < 10 then
        local r = math.floor(m * 2 + 0.5) / 2
        if r == math.floor(r) then return "about " .. Words.num(r) .. " million" end
        return "about " .. (r == 1.5 and "one and a half" or (Words.num(math.floor(r)) .. " and a half")) .. " million"
    end
    if m >= 100 then return "about " .. math.floor(m / 10 + 0.5) * 10 .. " million" end
    return "about " .. math.floor(m + 0.5) .. " million"
end

local TENS = { "ten", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety" }
local TEENS = { "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen" }
---A whole number up to 99 in words.
---@param n integer
---@return string
function Words.words(n)
    if n <= 12 then return ONES[n] or tostring(n) end
    if n < 20 then return TEENS[n - 12] end
    return TENS[math.floor(n / 10)] .. (n % 10 > 0 and "-" .. ONES[n % 10] or "")
end

---"third", "21st".
---@param n integer
---@return string
function Words.ord(n)
    if ORD[n] then return ORD[n] end
    local t, o = n % 100, n % 10
    return n .. ((t > 10 and t < 14) and "th" or o == 1 and "st" or o == 2 and "nd" or o == 3 and "rd" or "th")
end

---@param n number
---@param one string
---@param many string|nil `one` with an s when left out
---@return string
function Words.plural(n, one, many) return math.floor(n + 0.5) == 1 and one or many or one .. "s" end

---A span of time in years.
---@param n number
---@return string
function Words.years(n)
    n = math.floor(n + 0.5)
    if n <= 0 then return "less than a year" end
    return n == 1 and "a year" or Words.num(n) .. " years"
end

---"a, b and c".
---@param t string[]
---@return string
function Words.list(t)
    if #t <= 1 then return t[1] or "" end
    return table.concat(t, ", ", 1, #t - 1) .. " and " .. t[#t]
end

---@param s string
---@return string
function Words.poss(s) return s .. (s:sub(-1) == "s" and "'" or "'s") end

---@param s string
---@return string
function Words.cap(s) return (s:gsub("^%l", string.upper)) end

---The word with "a" or "an".
---@param s string
---@return string
function Words.a(s) return (s:match("^[aeiouAEIOU]") and "an " or "a ") .. s end

---The realm's plain name for a headline: without its article.
---@param name string
---@return string
function Words.bare(name) return (name:gsub("^the ", "")) end

---A realm's own name, without its kind: "Hapha" of the Hapha Union.
---@param name string
---@return string
function Words.stem(name) return (NameCulture.parts(name)) end

---What kind of realm it calls itself: "Union".
---@param name string
---@return string
function Words.kind(name) return (select(2, NameCulture.parts(name))) end

local LEADERS = { Kingdom = "monarch", Marauders = "chief", TradingGuild = "chief", Corporation = "chief" }
---What the leader of a realm is called, by the realm's kind.
---@param realm string The realm's name
---@return string
function Words.leader(realm) return LEADERS[NameCulture.KindOfPolity[Words.kind(realm)]] or "ruler" end

local GOODS = { goods = "manufactured goods" }
---A good of the galaxy's markets, as people call it.
---@param good string
---@return string
function Words.goods(good) return GOODS[good] or good end

---"no system", "one system", "14 systems".
---@param n integer
---@param one string
---@param many string
---@return string
function Words.several(n, one, many)
    if n == 0 then return "no " .. one end
    return Words.num(n) .. " " .. (n == 1 and one or many)
end

---@param n integer
---@return string
function Words.times(n) return n == 1 and "once" or n == 2 and "twice" or Words.num(n) .. " times" end

---How long ago something was, by the seconds of play since.
---@param seconds number
---@return string
function Words.ago(seconds)
    if seconds < 60 then return "just now" end
    if seconds < 3600 then return string.format("%d min ago", math.floor(seconds / 60)) end
    if seconds < 172800 then return string.format("%d h ago", math.floor(seconds / 3600)) end
    return string.format("%d days ago", math.floor(seconds / 86400))
end

return Words
