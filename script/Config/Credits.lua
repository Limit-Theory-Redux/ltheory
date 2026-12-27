-- The credits screen's groups (`UI/HmGui/Views/MainMenu/Credits.lua`), in the order shown, each a list of
-- names. The `lead` group stands across the top, with its `about` text; the others fill the `column` they name,
-- one under the other, and a `grid` group sets its names side by side and scrolls when they are more than fit. `github` is a
-- person's GitHub login, which keeps them out of the contributors.

local basedOn = {
    title = "Based on Limit Theory by",
    lead = true,
    names = { { name = "Josh Parnell", github = "JoshParnell" } },
    about = "Limit Theory was a space game by Josh Parnell, funded on Kickstarter in 2012. Development ended in "
        .. "2018, and in 2022 Josh released its source code for everyone. Limit Theory Redux is the community's "
        .. "continuation of it: free, open source, and made by volunteers.",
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

local thanks = {
    title = "Special thanks",
    column = 2,
    names = {
        { name = "dga", github = "dgavedissian", note = "Former maintainer" },
        {
            name = "The Limit Theory community",
            note = "The backers who made the original possible, and everyone who shared ideas on its forums",
        },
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

Config.credits = { basedOn, maintainers, thanks, contributors, music, material }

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
        contributors.names[#contributors.names + 1] = { name = login, github = login }
    end
end
