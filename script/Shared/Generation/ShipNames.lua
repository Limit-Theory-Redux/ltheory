--- The words ships and people are named from: outlaws' callsigns, the names on
--- lost hulls, what a ship of each trade is called, and pilots. No word is
--- in two of a name's lists, so no name says the same thing twice.
---@class (exact) ShipNames
---@field outlawFirst string[]
---@field outlawLast string[]
---@field hulls string[]
---@field trades table<string, string[]>
---@field givenNames string[]
---@field familyNames string[]
---@field outlaw fun(rng: RNG): string
---@field hull fun(rng: RNG, used: table<string, boolean>): string
---@field pilot fun(rng: RNG): string
---@field trade fun(label: string, seed: string): string
local ShipNames = {}

--- An outlaw's callsign is one of each: "Crooked Nettle".
ShipNames.outlawFirst = {
    "Grim", "Rusty", "Silent", "Crooked", "Black", "Hollow", "Red", "Lucky",
    "Ragged", "Cold", "Sly", "Mad", "Iron", "Pale", "Wicked", "Lame",
    "Ashen", "Bitter", "Bleak", "Blind", "Bloody", "Brazen", "Broken", "Burnt",
    "Cinder", "Cracked", "Cruel", "Cursed", "Dead", "Dire", "Dusty", "Feral",
    "Fickle", "Gaunt", "Gilded", "Greasy", "Grey", "Hungry", "Jagged", "Lean",
    "Limping", "Lonely", "Mangy", "Mean", "Murky", "Nasty", "Old", "One-Eyed",
    "Patchy", "Restless", "Rotten", "Salty", "Savage", "Scarred", "Shabby", "Sharp",
    "Smiling", "Sour", "Starved", "Stray", "Sullen", "Tarnished", "Twitchy", "Vile",
    "Airless", "Barefaced", "Brass", "Coilburnt", "Copper", "Crimson", "Derelict", "Drifting",
    "Eclipsed", "Faithless", "Forsworn", "Frostbit", "Gravel", "Half-Lit", "Hexed", "Howling",
    "Idle", "Irradiated", "Laughing", "Leaden", "Long", "Loose", "Midnight", "Muzzled",
    "Nameless", "Oathless", "Orphan", "Painted", "Quiet", "Radiant", "Reckless", "Riven",
    "Rogue", "Ruined", "Sainted", "Scrap", "Second-Hand", "Sleepless", "Slow", "Smoking",
    "Spiteful", "Static", "Sunken", "Tattered", "Thirsty", "Three-Time", "Tin", "Toothless",
    "Unlit", "Unpaid", "Unshriven", "Vagrant", "Velvet", "Void", "Wanted", "Weeping",
}
ShipNames.outlawLast = {
    "Kestrel", "Jackal", "Magpie", "Viper", "Hound", "Crow", "Moth", "Lamprey",
    "Shrike", "Weasel", "Gull", "Stoat", "Pike", "Wasp", "Rook", "Eel",
    "Adder", "Badger", "Barracuda", "Buzzard", "Cobra", "Cormorant", "Coyote", "Cutlass",
    "Dingo", "Ferret", "Gannet", "Gar", "Grackle", "Hatchet", "Hornet", "Hyena",
    "Jay", "Krait", "Lynx", "Mako", "Marten", "Mink", "Mongrel", "Mosquito",
    "Nettle", "Ocelot", "Piranha", "Polecat", "Raptor", "Ratchet", "Raven", "Scorpion",
    "Shiv", "Skua", "Spider", "Starling", "Stingray", "Tick", "Toad", "Vulture",
    "Wolverine", "Wraith", "Wrench", "Barb", "Cleaver", "Grub", "Leech", "Locust",
    "Airlock", "Anchor", "Asp", "Auger", "Bellows", "Boxer", "Bramble", "Breaker",
    "Bulkhead", "Candle", "Chaplain", "Cinch", "Comet", "Deacon", "Dirk", "Ditcher",
    "Dredger", "Flint", "Furnace", "Gallows", "Gambler", "Ghost", "Gimlet", "Hangman",
    "Harpoon", "Heretic", "Hook", "Jester", "Jinx", "Knuckle", "Lantern", "Lurcher",
    "Mantis", "Marrow", "Mule", "Needle", "Orca", "Parson", "Pilgrim", "Pistol",
    "Preacher", "Quill", "Razor", "Reaver", "Rivet", "Sexton", "Siren", "Skinner",
    "Sparrow", "Spindle", "Thistle", "Thorn", "Tinker", "Undertaker", "Warrant", "Widow",
}

--- The name painted on a lost hull: "Drifting Freighter 'Vesper'".
ShipNames.hulls = {
    "Harrow", "Vesper", "Aethel", "Sable", "Orpheus", "Talon", "Merrow", "Vigil",
    "Halcyon", "Solstice", "Warden", "Nadir", "Caldera", "Dusk", "Osprey", "Albatross",
    "Anvil", "Arbiter", "Ardent", "Aurora", "Bastion", "Beacon", "Borealis", "Calyx",
    "Cassia", "Corsair", "Covenant", "Daybreak", "Dirge", "Ember", "Equinox", "Fathom",
    "Fidelity", "Galleon", "Gossamer", "Hearth", "Heron", "Ibis", "Jubilee", "Larkspur",
    "Lodestar", "Magnolia", "Marigold", "Nocturne", "Oriole", "Paragon", "Quarry", "Requiem",
    "Reverie", "Salvo", "Sentinel", "Tempest", "Tidewater", "Umbra", "Valiant", "Wayfarer",
    "Whitecap", "Zenith", "Abacus", "Almanac", "Amaranth", "Aphelion", "Apogee", "Argent",
    "Asphodel", "Axiom", "Bellwether", "Benediction", "Cadence", "Candor", "Cantata", "Carillon",
    "Catalyst", "Causeway", "Celandine", "Chimera", "Clarion", "Clemency", "Concordance", "Constance",
    "Coriolis", "Crucible", "Cygnet", "Damask", "Decorum", "Deliverance", "Diligence", "Dovetail",
    "Eidolon", "Elegy", "Endeavor", "Ephemeris", "Epilogue", "Errant", "Evensong", "Farthing",
    "Firebrand", "Foxglove", "Gallant", "Gauntlet", "Gloaming", "Hesper", "Hollyhock", "Hyacinth",
    "Interlude", "Isotope", "Juniper", "Keepsake", "Kingfisher", "Leeward", "Libration", "Lullaby",
    "Meridian Star", "Mistral", "Monsoon", "Obelisk", "Oleander", "Parallax", "Patience", "Penumbra",
    "Perihelion", "Petrel", "Prudence", "Psalter", "Quicksilver", "Resolute", "Saffron", "Sojourner",
    "Sonnet", "Starling Vane", "Steadfast", "Syzygy", "Tamarisk", "Temperance", "Tern", "Threnody",
    "Trillium", "Undaunted", "Verity", "Vermilion", "Windfall", "Wisteria", "Yarrow", "Zephyr",
}

--- What a ship of a role is called, by the role's label in npcs.toml: "Thalvane
--- Hauler". A role that is not here keeps its label.
---@type table<string, string[]>
ShipNames.trades = {
    ["Security"] = { "Patrol", "Picket", "Interceptor", "Outrider", "Enforcer", "Watch" },
    ["Miner"] = { "Miner", "Prospector", "Driller", "Ore Cutter", "Rockhound", "Digger" },
    ["Worker"] = { "Worker", "Tender", "Rigger", "Tug", "Fitter", "Yard Hand" },
    ["Trader"] = { "Trader", "Hauler", "Freighter", "Merchant", "Packet", "Courier", "Bulk Carrier" },
    ["Mercenary"] = { "Mercenary", "Gun Hand", "Freelancer", "Contractor", "Bondsman", "Escort" },
    ["Pirate Scout"] = { "Scout", "Skulker", "Lookout", "Prowler", "Stalker", "Runner" },
    ["Pirate Raider"] = { "Raider", "Reaver", "Cutthroat", "Marauder", "Boarder", "Plunderer" },
}

--- Pilots, who come from every realm there is.
ShipNames.givenNames = {
    "Adira", "Alaric", "Anneke", "Ansel", "Arden", "Aurek", "Briar", "Caspian",
    "Cato", "Corin", "Dace", "Delphine", "Dorian", "Edda", "Elio", "Emeric",
    "Fenn", "Galen", "Hale", "Hesper", "Idris", "Ilse", "Imre", "Isolde",
    "Jace", "Joren", "Juno", "Kael", "Katya", "Kestra", "Lena", "Leoric",
    "Linnea", "Lucan", "Maren", "Marisol", "Mika", "Mirela", "Nadia", "Nerys",
    "Niko", "Odalys", "Orin", "Osric", "Petra", "Quill", "Rafe", "Renata",
    "Rhea", "Ronan", "Sabine", "Sanna", "Selwyn", "Signe", "Soren", "Tamsin",
    "Teodor", "Thea", "Tobias", "Ulric", "Vesna", "Wren", "Yara", "Zeno",
}
ShipNames.familyNames = {
    "Achterberg", "Aldane", "Ashgrove", "Bexley", "Blackmoor", "Brandt", "Calloway", "Carrow",
    "Castellan", "Corvane", "Croft", "Dalgaard", "Darrow", "Drummond", "Ellery", "Falk",
    "Farrow", "Fenwick", "Garrick", "Greaves", "Hallow", "Harkness", "Hawke", "Holloway",
    "Imber", "Jarrah", "Karst", "Kessler", "Kincaid", "Lindqvist", "Locke", "Lorne",
    "Marchetti", "Marlowe", "Mercer", "Morrow", "Nightingale", "Okafor", "Oyelaran", "Pell",
    "Quillon", "Radek", "Ravenna", "Reyes", "Rook", "Sato", "Sayer", "Sinclair",
    "Stroud", "Tallis", "Tanaka", "Thorne", "Tremaine", "Ueda", "Vale", "Varga",
    "Vance", "Voss", "Wexler", "Whitlock", "Winter", "Yilmaz", "Zamora", "Zoric",
}

---@param rng RNG
---@param words string[]
---@return string
local function pick(rng, words)
    return words[rng:getInt(1, #words)]
end

---@param rng RNG
---@return string "Crooked Nettle"
function ShipNames.outlaw(rng)
    return pick(rng, ShipNames.outlawFirst) .. " " .. pick(rng, ShipNames.outlawLast)
end

--- A lost hull's name, not one in `used` (while there are others), which it
--- is then added to.
---@param rng RNG
---@param used table<string, boolean>
---@return string
function ShipNames.hull(rng, used)
    local list = ShipNames.hulls
    local at = rng:getInt(1, #list)
    for step = 0, #list - 1 do
        local name = list[(at + step - 1) % #list + 1]
        if not used[name] then
            used[name] = true
            return name
        end
    end
    return list[at] or ""
end

---@param rng RNG
---@return string "Maren Holloway"
function ShipNames.pilot(rng)
    return pick(rng, ShipNames.givenNames) .. " " .. pick(rng, ShipNames.familyNames)
end

--- What a ship is called for its role; the same ship always the same.
---@param label string the role's label
---@param seed string tells the ships of a role apart
---@return string
function ShipNames.trade(label, seed)
    local names = ShipNames.trades[label]
    if not names then return label end
    local h = 7
    for i = 1, #seed do h = (h * 31 + seed:byte(i)) % 1000003 end
    return names[h % #names + 1] or label
end

return ShipNames
