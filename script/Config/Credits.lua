-- The credits screen's groups (`UI/HmGui/Views/MainMenu/Credits.lua`): each a list of people with
-- their role (`teams`). `github` is a person's GitHub login, which keeps them out of the contributors.
Config.credits = {
    ["BASED ON THE IDEAS & WORKS OF"] = {
        { name = "Josh Parnell", github = "JoshParnell", teams = "Original Limit Theory Development" },
    },
    ["RESEARCH"] = {
        { name = "Craig Reynolds", teams = "Steering Behaviors For Autonomous Characters, GDC 1999" },
        { name = "Garcia de Marina, Hattenberger", teams = "Guidance Vector Fields for Orbits, IMAV 2017 (arXiv 1709.01110)" },
        { name = "van den Berg, Lin, Manocha", teams = "Reciprocal Velocity Obstacles for Real-Time Multi-Agent Navigation, ICRA 2008 (doi 10.1109/ROBOT.2008.4543489)" },
        { name = "R. Craig Coulter", teams = "Implementation of the Pure Pursuit Path Tracking Algorithm, CMU-RI-TR-92-01, 1992" },
    },
    ["CURRENT MAINTAINERS"] = {
        { name = "Haron",         github = "HaronK",        teams = "Engine Development & Design" },
        { name = "IllustrisJack", github = "IllustrisJack", teams = "Engine Development & Scripting" },
        { name = "Flatfingers",   github = "Flatfingers",   teams = "Scripting, UI/UX & Game Design" },
        { name = "BFett",                                   teams = "UI/UX, Concept Art & Game Design" },
    },
}

-- The name a contributor is credited by, where it is not their GitHub login.
local CONTRIBUTOR_NAMES = {
    dgavedissian = "dga",
}

-- The repository's GitHub contributors (`Config/CreditsContributors.lua`, made by
-- tools/credits/update-contributors.sh), most commits first, without anyone credited above.
local function contributors()
    local credited = {}
    for _, people in pairs(Config.credits) do
        for _, person in ipairs(people) do
            if person.github then credited[person.github:lower()] = true end
        end
    end
    local list = {}
    for _, login in ipairs(require("Config.CreditsContributors")) do
        if not credited[login:lower()] then
            local name = CONTRIBUTOR_NAMES[login] or login
            list[#list + 1] = { name = name, github = login, teams = "GitHub Contributors" }
        end
    end
    return list
end

Config.credits["CONTRIBUTORS"] = contributors()
