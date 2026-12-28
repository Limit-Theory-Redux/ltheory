-- How the invented tongues sound (`Shared/Names/Invent`): each people draws one of these and makes its sounds by it.
-- A temper weighs what its consonants are made of, by where in the mouth (`places`) and how (`manners`), and says how
-- its words are built. What reads as harsh or gentle follows what people were found to hear in made-up names: back
-- sounds, stops and clusters as hard and threatening, open syllables, l, m, n and r as mild.
-- Design: doc/script/names.md

local function list(text)
    local out = {}
    for sound in text:gmatch("%S+") do out[#out + 1] = sound == "_" and "" or sound end
    return out
end

---@class TongueTemper
---@field weight number How many peoples have it
---@field manners table<string, number> How likely each manner is one of its three or four
---@field vowels table<string, number> How likely each set of vowels (`vowels` below)
---@field rare string[] One or two of these mark all its words: sounds few tongues have
---@field clusters number How many of its onsets are two consonants, of ten
---@field middles number How many of its middles are two consonants, of ten
---@field closed number The share of words that end in a coda of their own
---@field hard boolean|nil Whether words may end in a stop
---@field tails string[] How its endings are built: V a vowel, C a consonant that may close a word, S one between vowels

---@type table<string, TongueTemper>
local tempers = {
    -- Hard and dark: "Vrakhul", "Drozgar".
    Harsh = { weight = 3, manners = { stop = 3, voiced = 3, rasp = 3, trill = 2, buzz = 1 },
        vowels = { dark = 4, wide = 1, plain = 1 }, rare = list "kh gh vr zg qu dr khr", clusters = 4, middles = 6,
        closed = 0.5, hard = true, tails = list "VC VC V" },
    -- Flowing, open: "Ylaea", "Oluen".
    Gliding = { weight = 3, manners = { liquid = 4, nasal = 3, glide = 2, breath = 2 },
        vowels = { bright = 3, wide = 2, plain = 1 }, rare = list "ll yl hl ae vh lh", clusters = 0, middles = 2,
        closed = 0.2, tails = list "V VSV VC" },
    -- Humming, round: "Omund", "Zhumbor".
    Humming = { weight = 2, manners = { nasal = 4, voiced = 3, buzz = 2, liquid = 2 },
        vowels = { dark = 2, wide = 2, plain = 1 }, rare = list "zh mb ng dh nz ou", clusters = 1, middles = 6,
        closed = 0.35, tails = list "VC V VSV" },
    -- Short and sharp: "Tikket", "Ixtal".
    Clicking = { weight = 3, manners = { stop = 5, hiss = 2, burst = 3, nasal = 1 },
        vowels = { bright = 3, small = 3, plain = 1 }, rare = list "tz x tl q kt ix", clusters = 1, middles = 5,
        closed = 0.55, hard = true, tails = list "VC V VC" },
    -- All breath and hiss: "Sythiss", "Hesshal".
    Whispering = { weight = 3, manners = { hiss = 4, breath = 4, liquid = 2, nasal = 1 },
        vowels = { bright = 2, small = 1, plain = 2 }, rare = list "sth ss vh sy hs th", clusters = 2, middles = 3,
        closed = 0.45, tails = list "VC VSV V" },
    -- Deep and slow: "Ghoumor", "Broul".
    Deep = { weight = 2, manners = { voiced = 4, liquid = 3, nasal = 2, trill = 1, rasp = 1 },
        vowels = { dark = 5, wide = 1 }, rare = list "gw ou dhr bh oo gl", clusters = 3, middles = 4,
        closed = 0.45, tails = list "VC VC VSV" },
    -- Crisp and grand: "Xerantis", "Qorvex".
    Glass = { weight = 3, manners = { stop = 2, buzz = 3, trill = 2, liquid = 2, hiss = 1 },
        vowels = { plain = 3, wide = 2, bright = 1 }, rare = list "x z qu vr xy zy", clusters = 2, middles = 5,
        closed = 0.4, tails = list "VSVC VC VSV" },
}

return {
    tempers = tempers,
    -- The consonants, by manner, each list by place: lips, teeth, palate, throat. "-" is one that is not used.
    places = { "lips", "teeth", "palate", "throat" },
    manners = {
        stop = list "p t ch k", voiced = list "b d j g", nasal = list "m n - ng", hiss = list "f s sh -",
        breath = list "- th - h", buzz = list "v z zh -", rasp = list "- - - kh", trill = list "- r - -",
        liquid = list "- l - -", glide = list "w - y -", burst = list "- ts - x",
    },
    -- How close a sound is to a vowel: an onset of two rises, a middle of two falls.
    sonority = { stop = 1, burst = 1, voiced = 2, hiss = 3, breath = 3, rasp = 3, buzz = 4, nasal = 5, trill = 6,
        liquid = 6, glide = 7 },
    -- The sets of vowels, the common ones first.
    vowels = {
        plain = list "a e i o", wide = list "a o e u ae", dark = list "a o u au", bright = list "e i a y ei",
        small = list "i a e u",
    },
    -- Vowels said at the front and at the back of the mouth. A tongue in harmony keeps to one side in a word; "a" and
    -- those not named go with both.
    front = { e = true, i = true, y = true, ei = true },
    back = { o = true, u = true, au = true, ou = true, oo = true },
    harmony = 0.6,
    -- How many places of the four a tongue uses, and how many manners.
    counts = { places = 3, manners = 4 },
}
