-- The credits screen's groups (`UI/HmGui/Views/MainMenu/Credits.lua`), in the order shown, each a list of
-- names. The `lead` group stands across the top; the others fill the `column` they name, one under the other,
-- and a `grid` group sets its names side by side and scrolls when they are more than fit. `github` is a
-- person's GitHub login, which keeps them out of the contributors.

-- The name a contributor is credited by, where it is not their GitHub login.
local CONTRIBUTOR_NAMES = {
    dgavedissian = "dga",
}

local basedOn = {
    title = "Based on Limit Theory by",
    lead = true,
    names = { { name = "Josh Parnell", github = "JoshParnell" } },
}

local maintainers = {
    title = "Maintainers",
    column = 1,
    names = {
        { name = "Haron",         github = "HaronK" },
        { name = "IllustrisJack", github = "IllustrisJack" },
        { name = "Flatfingers",   github = "Flatfingers" },
        { name = "BFett" },
    },
}

local contributors = { title = "Contributors", column = 2, grid = true, names = {} }

local music = {
    title = "Music",
    column = 3,
    names = { { name = "Illustris" }, { name = "MesoTroniK" } },
}

local material = {
    title = "With material from",
    column = 3,
    names = {
        { name = "Solar System Scope", note = "Planet textures, CC BY 4.0" },
        { name = "t3mujinpack by João Almeida", note = "Film looks, MIT" },
    },
    foot = "All licences are in NOTICE and THIRD_PARTY_LICENSES.txt.",
}

Config.credits = { basedOn, maintainers, contributors, music, material }

-- The repository's GitHub contributors (`Config/CreditsContributors.lua`, made by
-- tools/credits/update-contributors.sh), most commits first, without anyone credited above.
local credited = {}
for _, group in ipairs(Config.credits) do
    for _, person in ipairs(group.names) do
        if person.github then credited[person.github:lower()] = true end
    end
end
for _, login in ipairs(require("Config.CreditsContributors")) do
    if not credited[login:lower()] then
        contributors.names[#contributors.names + 1] = { name = CONTRIBUTOR_NAMES[login] or login, github = login }
    end
end
