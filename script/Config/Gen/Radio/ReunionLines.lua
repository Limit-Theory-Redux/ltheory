---What a captain says when they meet someone again who saved or robbed them (`ReunionSystem`), worded as
---`RadioLines` are. Beside its names a line can name {name}, whom they met, and {tip}, something they can tell a
---friend. The kinds wait while a fight is on (`calm`).

---@type table<string, RadioCallKind>
return {
    savedBefore = {
        channel = "open", priority = 2, calm = true, staleS = 30, given = { name = true },
        parts = {
            {
                "{name}! Good to see you again.", "{name}, is that you?",
                { "Captain {name}. A pleasure.", manner = "formal" },
                { "Hey, {name}! Remember us?", manner = "brash" },
                { "{name}, thank the stars.", manner = "nervous" },
            },
            {
                "You got us out of that attack.", "We still owe you for that day.",
                { "This crew has not forgotten your help.", manner = "formal" },
            },
            { { "{tip}", weight = 1000 }, "Safe flying.", "Take care out there." },
        },
    },
    robbedBefore = {
        channel = "open", priority = 2, calm = true, staleS = 30, given = { name = true },
        parts = {
            {
                "All ships, {name} is near.", "Careful, everyone: that is {name}.",
                { "Notice to all ships: {name} is in the area.", manner = "formal" },
                { "{name}! I know that ship!", manner = "brash" },
                { "Oh no. That's {name}.", manner = "nervous" },
            },
            { "They robbed us.", "We gave up our goods to them once.", "They held us up before." },
            { "Keep your distance.", "Watch your holds.", { "We won't fly near them again.", manner = "nervous" } },
        },
    },
}
