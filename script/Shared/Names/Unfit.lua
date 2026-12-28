-- Design: doc/script/names.md

-- Common English words up to five letters: a generated word that is one reads as English, not as a
-- name ("the With Dominion"), so another is drawn. Longer generated words seldom make one.
local ENGLISH = {}
for w in ([[
    a about above after again age ago air all also am among an and any are arm army as ask at ate away back bad bank
    bat bath be bear bed been beer bee best big bird black blood blue boat body bone book born both boy bread bring
    brown burn but buy by call came can car case cash cat cause cave child city clean close coin cold come cool cost
    could court cow crown cruel cut dance dark dawn day days dead dear death debt deep den did die dirt dirty do
    does dog done door doom down draw drew drink drive dry dumb dusk dust each ear early earth eat egg eight end
    even ever eye eyes face fact fall far farm fast fat fate fear feel feet fell felt few field fight fill find fine
    fire first fish five fly fog fond fool foot for form found four fox free from full fun game gate gave get girl
    give glad go god gods goes gold gone good got gray great green grew grey grow gum gun had hair half hand happy
    hard has hate have he head heart held help her here hers hi hid hide high hill him his hit hold hole holy home
    hope horn horse hot hour house how i ice idea if ill in into iron is it its joy just keep kept kill kind king
    knew knife know lady laid land last late law lay lead leaf learn least leave led left leg less let lie life
    light like line lip lips live long look lord lose loss lost lot loud love low luck mad made main make man many
    may me mean meat meet men mend might milk mind mine mist moon more most mouth move much mud must my name near
    need nest never new next nice night nine no noon nor nose not now of off oil old on once one only onto open or
    our ours out over own page pain paid part pass past path pay peace pink place play point poor port pull pure
    push put queen quit quite rain ran rage rat raw read real red rest rich ride right rise road rock rode roof room
    root rose rule run rust sad safe said salt same sand sang sat save saw say sea see seed seem seen sell send sent
    set seven shall shape she ship shop short shot show shut sick side sin sing sit six size sky sleep slow small
    snow so soft sold some son song soon sort soul sound sour speak spoke stand star stars start state stay still
    stone stood stop such sun sure sweet sword tail take talk tea teach tell ten test than that the their them then
    there these they thick thin thing think this those thou three throw thus tie till time to told too took top town
    tree trio true truth try turn two type under until up upon us use vain very voice wait wake walk wall want war
    warm warn was water way we web week well wend went were wet what when where which white who whole whom whose why
    wide will win wind wine wing wise wish with wolf woman won wood word work world worst would write wrong wrote
    yard year yes yet yo you young your yours zero cock cum cunt dick fuck nazi piss porn rape shit slut tit tits
    whore
]]):gmatch("%a+") do ENGLISH[w] = true end

-- Names of this world that a made word may hit: they take a player out of the galaxy.
local REAL = {}
for w in ([[
    aden algeria angola ankara arafat asia assad athens austria baku bali bandung basel basra beirut belarus berlin
    bern biden bogota bolivia bonn bosnia botswana brasil brazil brunei bulgaria burma burundi busan cairo canada
    canton castro caracas chad chile china congo corsica croatia cuba cyprus dakar dallas dakota damascus darfur
    delhi denver detroit dhaka doha dubai dublin duma ebola egypt eritrea estonia fidel fiji finland france gabon
    gambia gandhi gaza geneva genoa ghana goa grozny guinea haifa haiti hanoi harare havana hanover harris homs
    honda hussein india indiana indonesia iran iraq iraqi israel istanbul italia italy jakarta japan java jordan
    kabul kampala kansas karachi kazan kenya kiev korea kosovo kremlin kuwait kyoto laden lagos laos latvia lena
    lenin lebanon lhasa libya lima lisbon london luanda lusaka lyon macau madras madrid malawi malaya malaysia
    maldova mali malta manila mao maputo mecca medina merkel mexico miami milan minsk mogadishu moldova monaco
    mongolia montana morocco mosul moscow mumbai munich nagoya nairobi namibia naples nara nepal nevada nigeria
    nissan norway obama odesa odessa oman omsk osaka osama oslo ottawa pakistan panama paris persia peru poland
    porto prague pretoria putin qatar quebec rabat riga riyadh roma romania rome russia rwanda saddam sahara samara
    samoa sana santos saudi sapporo sarajevo senegal seoul serbia seville shanghai siberia sicily sinai singapore
    slovakia slovenia sofia somalia soweto spain sudan suzuki sweden syria taiwan taliban tallinn tampa tashkent
    tasmania tehran texas thailand tibet tijuana tirana togo tokyo toledo tonga toronto toyota tripoli trump tulsa
    tunis turin turkey tudor uganda ukraine uruguay utah valencia venezia venezuela verona vienna vietnam vilnius
    wales warsaw xanax yalta yemen zagreb zaire zambia zimbabwe zurich adam alan alex ali ana anders andrea anna
    anne anton aria ariel ben boris bruno carla carlo carmen clara dan daniel dara david diana dora elena eli elias
    elisa emil emma erik eva fatima gina greta hanna hans hassan helen hugo ian ibrahim igor ike ina inga ira irina
    iris isa ivan jan jana jon joseph josh juan julia julian kai kara karen karim karin karl kate ken kenji kim kira
    kurt lara lars laura lea leo leon lina linda lisa lola luca lucas lucy luis maria marina mario mark marta martin
    max maya mia mika mila mina mira miriam mona nadia nina noah nora ola olga oliver omar oscar otto paul pedro
    peter petra ralf rita robert roman rosa ruth sam samir sandra sara sergei simon sven tanya thomas tina tom tomas
    tony vera viktor vladimir yuri anal ass balls bra bum butt bummer fart gang hang hell lung hump kill lick loser
    moron nude panties pimp poo pus sex sexy shat sucker sucks tit tits vomit wang weed wank
]]):gmatch("%a+") do REAL[w] = true end

-- Pieces no name may hold, whatever stands around them.
local RUDE = { "fuck", "shit", "cunt", "nigg", "fag", "rape", "porn", "slut", "whor", "anus", "penis", "dick", "cock",
    "nazi", "hitler", "stalin", "jesus", "allah", "isis", "hamas", "kkk", "titt", "puss", "semen", "vagin", "turd",
    "poop", "piss", "nil", "null", "bitch", "arse", "boob", "crap", "sperm", "retar", "negr", "jihad", "pedo" }

---What a made word must not be: a common English word, rude, a name of this world, or hard to say.
local Unfit = {}

---Whether a word is a name of this world's, or one that makes people laugh.
---@param word string Lower case
---@return boolean
function Unfit.isKnown(word) return REAL[word] == true end

---Whether `word` is one of the common English words (any case).
---@param word string
---@return boolean
function Unfit.isEnglish(word) return ENGLISH[word:lower()] == true end

---@param word string Lower case
---@return boolean
function Unfit.isRude(word)
    for _, piece in ipairs(RUDE) do
        if word:find(piece, 1, true) then return true end
    end
    return false
end

---Whether a word is hard to say: three vowels or four consonants running, a sound said twice ("Thouthou"), a
---doubled i, u or y, an i beside a y, or one consonant in three places.
---@param word string Lower case
---@return boolean
function Unfit.isHard(word)
    return word:find("[aeiou][aeiou][aeiou]") ~= nil or word:find("[^aeiouy][^aeiouy][^aeiouy][^aeiouy]") ~= nil
        or word:find("(%a%a+)%1") ~= nil or word:find("([iuy])%1") ~= nil or word:find("yi", 1, true) ~= nil
        or word:find("iy", 1, true) ~= nil or word:find("([^aeiouy]).*%1.*%1") ~= nil
end

return Unfit
