-- The tongues that sound like some of Earth's, for the peoples that have one (`Shared/Names/Tongue`; most are invented,
-- `Tempers`). A people takes a few of each list, so two peoples of one family sound related and are still told apart.
-- Lists are in order of how common a sound is; "_" is no sound at all. Endings begin with a vowel. `closed` is the
-- share of words that take a vowel and a coda instead of an ending.
-- Design: doc/script/names.md

local function list(text)
    local out = {}
    for sound in text:gmatch("%S+") do out[#out + 1] = sound == "_" and "" or sound end
    return out
end

---@class TongueFamily
---@field onsets string[]
---@field nuclei string[]
---@field mids string[]
---@field codas string[]
---@field place string[]
---@field given string[]
---@field family string[]
---@field closed number

---@param f table<string, string|number>
---@return TongueFamily
local function family(f)
    for key, value in pairs(f) do
        if type(value) == "string" then f[key] = list(value) end
    end
    return f
end

---@type table<string, TongueFamily>
return {
    Marble = family {
        onsets = "c v m l s _ t p f r d n b g pr cl tr fl", nuclei = "a e i o u",
        mids = "l r n v t d s m c nt ll st rv rc nn ct lv", codas = "s r n x",
        place = "ia ium ara ena ora um entia ona", given = "us a ius ian ia o en",
            family = "ius orin ellis atti ane ero",
        closed = 0.2,
    },
    Frost = family {
        onsets = "h sk th v b r s st br g f t k gr fr", nuclei = "a o e i u ei",
        mids = "l r g v ld rn nd rg gn dr lm ll", codas = "r n k d rn rd ld lf",
        place = "avik eim und ard oy orn enfell", given = "ar ulf ir a i ild un",
            family = "ersen assen olm und quist ek",
        closed = 0.35,
    },
    Birch = family {
        onsets = "v z k d m b r s st dr l br t p g vl", nuclei = "a o e i u",
        mids = "r l v n d s k z dr gr rk nk st sl", codas = "n k v r t sk m",
        place = "ov ova ica insk ograd ava ynia", given = "an a ek ir imir ya en", family = "ov ev ic enko ovic in ak",
        closed = 0.25,
    },
    Dune = family {
        onsets = "h s k _ sh z n m r t b f d j", nuclei = "a i u", mids = "r l m n d s b f rr mm sh z h ss",
        codas = "r d m n l b k sh f", place = "ah an ar iyah ud at", given = "im a an ir ud iya",
            family = "i ani awi ari oun id",
        closed = 0.4,
    },
    Reed = family {
        onsets = "k s t m h n y r sh ch", nuclei = "a i o u e", mids = "k s t n m r sh z g b j", codas = "_ n",
        place = "ura ama awa ima oka ori", given = "o a i uki iko aro ei", family = "ada oto ami awa ura ino",
            closed = 0.3,
    },
    Tide = family {
        onsets = "k l m n _ p t h w", nuclei = "a e i o u ai", mids = "l k m n h t p v r w", codas = "_ _ n",
        place = "oa ua ahi ao ei una", given = "a i o ani ele oa", family = "oa anu alo ui ane", closed = 0.35,
    },
    Heather = family {
        onsets = "c g m d br t gw l r b cr f n", nuclei = "a e i o y", mids = "l r n dd nn rr ll dr rv th w",
        codas = "n r th d l nn s", place = "an yn och enn eth ogh", given = "en an idh ion eth a",
            family = "agan ennan ock evan yn",
        closed = 0.35,
    },
    Steppe = family {
        onsets = "t k b d s y sh ch m n j", nuclei = "a e o u i", mids = "r l n m k z rk lt ng rd lm nd",
        codas = "k n r sh t z m g", place = "an ar istan uz end ul", given = "ay an ur en ek uk",
            family = "ash ayev uz ay ogul",
        closed = 0.4,
    },
    Olive = family {
        onsets = "p t k th _ d l m n x s ph kr", nuclei = "a e i o", mids = "l r n m d t th s ndr str kl ll ph",
        codas = "s n r x", place = "os ea ion ara ope is", given = "es os a ias ine on",
            family = "ides akis ou atos ellis",
        closed = 0.2,
    },
    Jade = family {
        onsets = "l x zh m w h j sh ch g t f y", nuclei = "a e i o ia ua ai ao", mids = "n l ng sh j m",
        codas = "n ng _", place = "ang an ou ei uan", given = "in ei ua ao an", family = "an ang ou ei in",
            closed = 0.4,
    },
    Slag = family {
        onsets = "k g dr z gr kr vr th kh sk", nuclei = "a o u i", mids = "rg zz k rk gr z dr th rz gg",
        codas = "k x g r th z rk sk", place = "ax ok ur oth ar", given = "ak ar ox ur", family = "arg uk oth azz ok",
        closed = 0.5,
    },
    Silk = family {
        onsets = "l s v _ n y sh th f m", nuclei = "a e i ae", mids = "l r s n th v ll ss",
        codas = "l s n th r", place = "iel essa ira eth oriel ae", given = "iel a ael is",
            family = "enel asin ora ariel", closed = 0.3,
    },
    Spice = family {
        onsets = "v r k s d p m n j b g _", nuclei = "a i u e o", mids = "r n d t k sh j m ndr nd v l rm",
        codas = "n r t sh j", place = "ana apur ara ali or", given = "esh it a i an ika",
            family = "ani akar ava unda al",
        closed = 0.25,
    },
    Drum = family {
        onsets = "m n b k z t l w nd mb j", nuclei = "a e i o u", mids = "b mb nd ng z l k m w nj t s",
        codas = "_ _ n", place = "ala uru ani ezi ombe", given = "i a o ani eka", family = "ende ila umba anda ova",
            closed = 0.2,
    },
}
