-- The common words names are put together from (`StandardNames`'s templates): each list by its word there.
-- Design: doc/script/names.md

local function list(text)
    local out = {}
    for word in text:gmatch("[^,]+") do out[#out + 1] = word:match("^%s*(.-)%s*$") end
    return out
end

return {
    -- What a ship is like.
    trait = list [[Patient, Quiet, Honest, Lucky, Stubborn, Weary, Merry, Gentle, Bold, Crooked, Faithful, Hopeful,
        Humble, Idle, Jolly, Keen, Lonely, Modest, Nimble, Plain, Proud, Restless, Rusty, Second, Silent, Sleepy,
        Steady, Tireless, Wandering, Wily, Distant, Early, Eager, Gilded, Golden, Grateful, Little, Old, Painted,
        Wayward, Winter, Summer, Autumn, Midnight, Morning, Copper, Silver, Amber, Scarlet, Blue]],
    -- What one is named for.
    thing = list [[Heron, Lantern, Harvest, Fortune, Promise, Sparrow, Anchor, Bargain, Candle, Comet, Compass, Dancer,
        Drifter, Echo, Errand, Falcon, Ferryman, Finch, Fox, Gambit, Garden, Hare, Horizon, Juniper, Kestrel, Kettle,
        Ledger, Magpie, Mariner, Meadow, Messenger, Mule, Orchard, Otter, Penny, Petrel, Pilgrim, Raven, River,
        Shepherd, Signal, Song, Sparrowhawk, Stork, Swallow, Tern, Thistle, Traveller, Vagabond, Wager, Weaver,
            Willow]],
    -- What those who dig name theirs for.
    dig = list [[Badger, Mole, Pickaxe, Hammer, Anvil, Chisel, Furnace, Boulder, Bedrock, Lode, Nugget, Quarry, Shovel,
        Sieve, Tunnel, Vein, Ember, Flint, Granite, Basalt, Cobalt, Gravel, Rockhopper, Sledge, Crowbar, Cinder,
        Keystone, Drill, Seam, Prospect]],
    -- A warship's virtue.
    virtue = list [[Vigilant, Dauntless, Steadfast, Unbowed, Resolute, Undaunted, Valiant, Defiant, Merciful,
        Relentless, Magnanimous, Indomitable, Righteous, Glorious, Implacable, Audacious, Intrepid, Tenacious,
        Unyielding, Inexorable, Sovereign, Triumphant, Illustrious, Formidable, Redoubtable, Fearless, Unbroken,
        Incorruptible, Watchful, Venerable]],
    -- What a warship is named for by a people of few words.
    force = list [[Hammer, Spear, Talon, Anvil, Bulwark, Gauntlet, Halberd, Javelin, Mace, Rampart, Sabre, Warden,
        Tempest, Thunder, Avalanche, Wolfhound, Viper, Raptor, Mastiff, Hornet, Scorpion, Basilisk, Leviathan,
            Warhammer]],
    -- What a ship carries for its owner's family.
    luck = list [[Fortune, Luck, Promise, Pride, Wager, Hope, Legacy, Errand, Folly, Dowry]],
    -- The two halves of a place named in plain words: "Emberfall".
    fore = list [[Ember, Hollow, Still, Far, Dusk, Frost, Iron, Star, Raven, Ash, Silver, Storm, Winter, Thorn,
        Glass, Amber, Bright, Copper, Lantern, Shadow, Cinder, Night, High, Long]],
    aft = list [[fall, reach, haven, mere, gate, hold, watch, crest, moor, light, mark, port, vale, wick, spire]],
    -- What a station's site is like.
    look = list [[Cold, Long, High, Deep, Quiet, Broken, Bright, Hollow, Grey, Far, Lonely, Golden, Black, Silver,
        Iron, White, Lost, Second, Last, Red]],
    site = list [[Harbour, Reach, Lantern, Anchorage, Crossing, Hollow, Landing, Watch, Beacon, Haven, Spindle, Terrace,
        Shoal, Threshold, Meridian, Horizon, Cradle, Crown, Hearth, Pillar]],
    -- Nods to where the game comes from, seldom drawn: Josh Parnell, who began Limit Theory; the mathematics of
    -- limits; and those whose methods generated worlds are made with.
    nodstar = list [[Parnell, Parnell, Parnell, Parnell, Parnell, Limit, Epsilon Delta, Lemma, Zeno, Cauchy,
        Weierstrass, Bolzano, Asymptote, Convergence, Infinity, Perlin, Voronoi, Mandelbrot, Lindenmayer]],
    nodsite = list [[Parnell's Dream, Parnell's Reach, Upper Bound, Lower Bound, Central Limit, Convergence,
        Vanishing Point, Backers' Rest]],
    nodship = list [[Parnell's Dream, Limit Theory, Procedural Dream, Patient Backer, Open Source, Unlicensed,
        Zeno's Arrow, Epsilon, Approaching Zero, Random Seed, Perlin's Noise, Nearly Infinite, Squeeze Theorem]],
    nodwar = list [[Limitless, Without Limit, Divergence, Upper Bound, Epsilon Delta, Infinity, Asymptote]],
}
