-- The sentences of a documentary about a system and all who held it, by the spot they stand at (`Teller:pick`).
--
-- Every version of a spot says the same, with only the facts the spot gives it: {R:A} a realm, {P:K} a person,
-- {S:X} a system, {n} a number or a word. A new one is a line more here. It must not claim what the history does
-- not say, and name no gender: the history knows none. One that is only true sometimes is a table: with the
-- fact `when` its first text, without it the second.

-- Design: doc/script/news.md ("Documentaries")

---@type table<string, (string|table)[]>
return {
    ["place.title.born"] = {
        "Where realms are born",
        "The cradle at {X}",
        "{X}, capital of the lost",
        "{X} and its {born} children",
        "The system that kept rebelling",
        "Free {X}, {born} times over",
        "The birthplace",
    },
    ["place.title"] = {
        "The story of {X}",
        "Everybody's {X}",
        "The flags of {X}",
        "Who owns {X}?",
        "{X}, taken and taken again",
        "Fleets over {X}",
    },
    ["place.cold"] = {
        "In {y} a war reached {S:X}, and {n} ships were lost there. It was not the only thing that ever happened in this place.",
        "{n} ships were lost in {S:X} in one war, the one that came in {y}. This is what else there is to know about the place.",
        "The year is {y}. {R:P} and {R:Q} are fighting over {S:X}. {n} ships will be lost.",
    },
    ["place.open.haven"] = {
        "{born} times somebody in {S:X} broke away and declared a new realm. The first realm here had been a pirates' one.",
        "It began with pirates. After them, {born} times, somebody in {S:X} broke away and declared a new realm.",
        "Pirates made the first realm in {S:X}. After that, {born} more were declared here.",
        "{S:X} has a habit of starting realms. Pirates began it, and {born} others followed.",
    },
    ["place.open.born"] = {
        "Most places have one founding day. {S:X} has had {born}. {born} times somebody stood up here and declared a new realm.",
        "{born} realms were founded in {S:X}. {rare}.",
        "{S:X} is a place where realms begin. It has happened {born} times.",
        "On a map {S:X} is one point among many. But {born} realms began at this one.",
        "If realms had birthplaces, {S:X} would be on {born} birth records.",
    },
    ["place.open"] = {
        "{S:X} has been taken by force {taken} times. The stations are still running.",
        "{taken} times a fleet has come to {S:X} and left it with a new owner.",
        "People in {S:X} have seen new flags before. {taken} times one came with a fleet.",
        "On a map {S:X} is one point among many. It has been conquered {taken} times.",
        "{S:X} is a place that others want. It was conquered {taken} times.",
    },
    ["place.open.quiet"] = {
        "{ships} ships have been lost in {S:X}. That is most of its history.",
    },
    ["place.first"] = {
        "The first to settle here were people of {R:F}, in the year {y}.",
        "{R:F} settled {S:X} in the year {y}.",
        "In {y} people of {R:F} came to {S:X}, and stayed.",
        "It begins with {R:F}, whose people came to {S:X} in {y}.",
        "The first settlers on record came in {y}. They were people of {R:F}.",
    },
    ["place.first.haven"] = {
        "No realm came here first. The first on record are pirates, who had a haven in {S:X} by {y}. In {y2} they called it a "
            .. "realm of their own: {R:W}.",
        "The first on record here are pirates. They had their haven by {y}, and in {y2} they made a realm of it, {R:W}.",
        "By {y} pirates had a haven in {S:X}. In {y2} it was a realm, and they called it {R:W}.",
        "The oldest entry, from {y}, is about a pirate haven. In {y2} it had become a realm with a name: {R:W}.",
    },
    ["place.first.den"] = {
        "The first on record here are pirates. They had a haven in {S:X} by {y}.",
        "Pirates were here before anyone else we know of. Their haven is on record from {y} on.",
        "It begins with pirates. The oldest entry, from {y}, is about their haven.",
        "By {y} there was a pirate haven in {S:X}. Nothing older is on record.",
    },
    ["place.first.none"] = {
        "Nobody wrote down who came here first.",
        "The first settlers left no record.",
        "Who settled {S:X}, and when, is not on record.",
        "The beginning is missing. No archive says who the first people here were.",
        "The story has no first page. Nobody knows who settled {S:X}.",
    },
    ["place.quiet"] = {
        "For {n} years nothing happened here that anyone thought worth writing down.",
        "Then the archives have nothing to say for {n} years. For the people who lived here those may have been the best ones.",
        "{n} quiet years followed.",
        "For the next {n} years the archives are empty.",
        "Nothing more is on record for {n} years.",
    },
    ["place.h1.born"] = {
        "In {y} {P:K} broke with {R:V} and made {S:X} the capital of something new: {R:W}.",
        "In {y} {P:K} declared {S:X} free of {R:V}. {R:W} was born, with its capital here.",
        "The first break came in {y}. {P:K} took {S:X} away from {R:V} and founded {R:W}.",
        "Then came {P:K}. In {y} {S:X} left {R:V} and became the capital of {R:W}.",
        "{S:X} was {R:V's} until {y}. That year {P:K} founded {R:W} here.",
    },
    ["place.h1.war"] = {
        "In {y} a fleet came. {P:K} took the system from {R:V} for {R:W}.",
        "{R:W} took it from {R:V} in {y}. {P:K} led the fleet.",
        "The first conquest was in {y}. {R:V} lost the system to {R:W}, whose ships were led by {P:K}.",
        "{P:K} came with a fleet in {y}. From then on the system belonged to {R:W} and no longer to {R:V}.",
        "{S:X} was {R:V's} until {y}. That year {P:K} took it for {R:W}.",
    },
    ["place.h1.out"] = {
        "In {y} it passed from {R:V} to {R:W} without a war.",
        "The first change was a quiet one. In {y} {S:X} passed from {R:V} to {R:W}, without a war.",
        "Nobody declared a war for it. In {y} {R:W} had the system, and {R:V} no longer did.",
    },
    ["place.c1"] = {
        "The first people",
        "The early days",
        "The beginning",
        "Before the wars",
        "First entries",
    },
    ["place.pattern.all"] = {
        "It became the story of the place. {b} times {S:X} was where a new realm began, and every time a stronger fleet took it "
            .. "away again.",
        "What happened then happened again and again. Somebody in {S:X} breaks away. A fleet comes. {b} realms were born here, "
            .. "and all of them were driven out of their own birthplace.",
        "Then the same story was told {b} times. A new realm began in {S:X}, and one day it lost {S:X} to a fleet.",
        "{b} realms started here. {S:X} was taken from every one of them.",
        "You could call it bad luck, if it had happened once. It happened {b} times: a realm is born in {S:X}, and then a fleet "
            .. "takes its first home away.",
    },
    ["place.pattern"] = {
        "It became the story of the place. {b} times {S:X} was where a new realm began. {e} of those realms lost it again to a "
            .. "stronger fleet.",
        "What happened then happened again and again. Somebody in {S:X} breaks away. A fleet comes. {b} realms were born here, "
            .. "and {e} of them were driven out of their own birthplace.",
        "{b} times a new realm began in {S:X}. Of those realms, {e} later lost it to a fleet.",
        "{b} realms started here. {S:X} was taken from {e} of them.",
        "Being born here was no blessing. Of {b} realms, {e} lost {S:X} to an enemy.",
    },
    ["place.killer.all"] = {
        "Every time it was {R:T}.",
        "The fleet was always the same one. It belonged to {R:T}.",
        "And it was always {R:T} that did it.",
        "One name stands under all of it: {R:T}.",
    },
    ["place.killer"] = {
        "In {k} cases that fleet flew the flag of {R:T}.",
        "{k} times it was {R:T} that came.",
        "{R:T} did it {k} times.",
        "In {k} of those stories the enemy was {R:T}.",
        "One name comes up {k} times on the other side: {R:T}.",
    },
    ["place.short"] = {
        "The shortest-lived was {R:S1}, founded in {y}. It had {S:X} for {n}.",
        "{R:S1} had the least time of all. It was founded in {y}, and {n} later the system was gone.",
        "{R:S1} had the shortest time. It began in {y} and had lost {S:X} {n} later.",
        "Nobody lost the system sooner than {R:S1}, founded in {y}. It was gone after {n}.",
        "For {R:S1} it was over soonest: founded in {y}, driven out after {n}.",
    },
    ["place.taken"] = {
        "After that nobody kept it for good. {taken} times in all it was taken by force. {R:T} did it most often, {k} times.",
        "It was the start of a long row. {S:X} has been taken by force {taken} times, {k} of them by {R:T}.",
        "From then on it went from hand to hand. {taken} times a fleet took it, and {k} of those times it was {R:T's}.",
        "It has been conquered {taken} times in all. {R:T} alone did it {k} times.",
        "Count the conquests, and you get {taken}. {k} of them belong to {R:T}.",
    },
    ["place.taken.each"] = {
        "After that nobody kept it for good. {taken} times in all it was taken by force, by {n} different realms.",
        "It was the start of a long row. Fleets have taken it {taken} times, and each time it was somebody else's.",
        "From then on it went from hand to hand. {n} realms took it by force, each of them once.",
        "It has been conquered {taken} times in all, never twice by the same realm.",
    },
    ["place.tale"] = {
        {
            when = "lifetime",
            "One of them nearly made it. {R:R1} began in {y}, when {P:K} led it out of {R:V}, and it held on for {n} years. A "
                .. "child could be born under its flag here, grow old and die under it.",
            "One of them nearly made it. {R:R1} began in {y}, when {P:K} led it out of {R:V}, and it held on for {n} years.",
        },
        {
            when = "lifetime",
            "The luckiest was {R:R1}. {P:K} founded it in {y}, and for {n} years {S:X} was its own. That is long enough for "
                .. "people to forget there was ever another flag.",
            "The luckiest was {R:R1}. {P:K} founded it in {y}, and for {n} years {S:X} was its own.",
        },
        "{R:R1} did better than most. {P:K} had led it out of {R:V} in {y}, and {S:X} stayed its own for {n} years.",
        "It could also go well for a while. In {y} {P:K} broke with {R:V}. The new realm, {R:R1}, kept {S:X} for {n} years.",
        "Of those who lost it, {R:R1} had the longest run. It began with {P:K} in {y}, and {n} years passed before anyone took "
            .. "{S:X} from it.",
    },
    ["place.tale.end"] = {
        "In {z} {P:Z} came with the fleet of {R:T}, and that was over too.",
        "Then, in {z}, {P:Z} took the system for {R:T}.",
        "It ended in {z}, when {P:Z} arrived with the ships of {R:T}.",
        "In {z} it was over. {P:Z} had taken {S:X}, and it belonged to {R:T}.",
        "{R:T} ended it in {z}. The admiral was {P:Z}.",
    },
    ["place.tale.fell"] = {
        "The realm did not survive the loss.",
        "The realm ended with it.",
        "Without {S:X} there was no realm.",
        "That was the end of the whole realm.",
    },
    ["place.tale.late"] = {
        "The realm lived on elsewhere for {late} years.",
        "It had other systems, and lasted another {late} years there.",
        "The rest of the realm went on without {S:X} for {late} years.",
        "It took another {late} years until the realm itself was gone.",
    },
    ["place.long"] = {
        "There were quieter times. From {a} to {b} nobody is known to have taken it.",
        "It wasn't always like that. Between {a} and {b} the record names no new owner, {n} years in a row.",
        "The longest pause lasted from {a} to {b}. No new owner is on record for those {n} years.",
        "It could be quiet here. From {a} to {b} the system never changed hands, as far as we know.",
        "Once {n} years passed, from {a} to {b}, without a new flag on record.",
    },
    ["place.c2"] = {
        "Again and again",
        "The pattern",
        "The same story, many times",
        "Born here, driven out",
        "What became of them",
    },
    ["place.c2b"] = {
        "Many flags",
        "Again and again",
        "From hand to hand",
        "One fleet after another",
        "The conquests",
    },
    ["place.flags"] = {
        "{n} different realms have governed {S:X}, as far as the record shows.",
        "Count the flags, and you get {n} at least.",
        "All in all, at least {n} realms have called {S:X} theirs.",
        "At least {n} realms have ruled here at one time or another.",
        "The list of owners has {n} names on it, and it may not be complete.",
    },
    ["place.top"] = {
        "{R:T} came most often. It took the system {k} times, the first time in {a}, the last time in {b}.",
        "No one wanted it as much as {R:T}, which took it {k} times between {a} and {b}.",
        "{R:T} took it more often than any other. It did so {k} times, from {a} to {b}.",
        "One realm kept coming back. {R:T} took {S:X} {k} times between {a} and {b}.",
        "{R:T} holds the record with {k} conquests. The first was in {a}, the last in {b}.",
    },
    ["place.last"] = {
        "In {y} it changed hands once more. {P:K} took it from {R:V} for {R:W}.",
        "One more name belongs here: {P:K}, who took the system from {R:V} for {R:W} in {y}.",
        "Then there was {y}. {R:W} sent {P:K} with a fleet, and {R:V} lost the system.",
        "{R:V} had it until {y}. That year {P:K} arrived with the fleet of {R:W}.",
        "In {y} {P:K} won it for {R:W}, and it was {R:V} that lost.",
    },
    ["place.last.held"] = {
        "{R:V} had held it for {n} years by then.",
        "That ended {n} years under {R:V}.",
        "{n} years of {R:V} were over.",
        "For {n} years before that it had been {R:V's}.",
        "It had belonged to {R:V} for {n} years.",
    },
    ["place.c25"] = {
        "Whose is it?",
        "Everybody's system",
        "The owners",
        "A list of flags",
        "So many masters",
    },
    ["place.battle.cold"] = {
        "The war of {y} was the worst that {S:X} has seen. It cost {n} ships.",
        "No other war here cost as much as the one that came in {y}: {n} ships.",
        "The worst of the wars here is the one this story began with. {R:A} and {R:B} lost {n} ships in it.",
    },
    ["place.battle"] = {
        "The worst year was {y}. {R:A} and {R:B} fought over the system, and {n} ships were lost in it.",
        "Nothing here was as bad as the year {y}. {n} ships were destroyed in the system, in a war between {R:A} and {R:B}.",
        "It was never worse than in {y}. {R:A} and {R:B} met here, and {n} ships were lost.",
        "The largest battlefield is from {y}, when {R:A} fought {R:B}. {n} ships were lost in the system.",
        "{n} ships were lost here in {y} alone. It was a war between {R:A} and {R:B}.",
    },
    ["place.battle.long"] = {
        "The worst years were {y} to {y2}. {R:A} and {R:B} fought over the system, and {n} ships were lost in it.",
        "Nothing here was as bad as the war that came in {y}. {R:A} and {R:B} fought in the system until {y2}, and {n} ships were lost.",
        "It was never worse than between {y} and {y2}. {R:A} and {R:B} fought here, and {n} ships were lost.",
        "The largest battlefield is from the war of {R:A} against {R:B}. They fought here from {y} to {y2}, and lost {n} ships.",
        "From {y} to {y2} this was a front line. {R:A} stood against {R:B}, and {n} ships were lost.",
    },
    ["place.battle.name"] = {
        "Pilots call it {battle}.",
        "It has a name: {battle}.",
        "The name for it is still in use: {battle}.",
        "In the archives it is called {battle}.",
        "People remember it as {battle}.",
    },
    ["place.battle.side"] = {
        "{R:big} lost {more} of them.",
        "Most of the wrecks were {R:big's}, {more} of them.",
        "Of those, {more} belonged to {R:big}.",
        "{R:big} paid most of it, with {more} ships.",
        "The heavier loss was {R:big's}: {more} ships.",
    },
    ["place.battle.all"] = {
        "It was one of {wars} wars that reached {S:X}. All together they cost {ships} ships here.",
        "{wars} different wars have left wrecks here, {ships} ships in all.",
        "And that was only one war of {wars}. All together {ships} ships have been lost in {S:X}.",
        "{wars} wars came through here in all. They left {ships} ships behind.",
        "Add the other wars, {wars} in all, and you get {ships} ships.",
    },
    ["place.plague"] = {
        "War was not the only thing that came. In {y} a plague killed {n} people here.",
        "And in {y} there was the plague. It killed {n} people in {S:X}.",
        "Not every visitor was a fleet. In {y} a plague came, and {n} people died of it.",
        "In {y} people here died of something else. A plague took {n} of them.",
        "Then there is the year {y}, the year of the plague. {n} people died.",
    },
    ["place.c3"] = {
        "The worst of it",
        "What the wars left",
        "The front line",
        "The price",
        "The worst years",
        "What it cost to live here",
    },
    ["place.now"] = {
        "Today {S:X} belongs to {R:O}. {n} and {pop} people are here.",
        "{R:O} holds it today, with {n} and {pop} people.",
        "Fly there now, and you'll see the flag of {R:O} over {n}. {pop} people live there.",
        "Today it is {R:O's}. It has {n}, and {pop} people live in the system.",
        "The owner today is {R:O}. {pop} people live in the system, and it has {n}.",
    },
    ["place.now.none"] = {
        "Today {S:X} belongs to nobody.",
    },
    ["place.now.since"] = {
        "It has been in the same hands since {y}. That is {n} years.",
        "Nobody has taken it since {y}.",
        "That has been so since {y}, for {n} years now.",
        "The last change was in {y}, {n} years ago.",
        "For {n} years now, no one has changed that.",
    },
    ["place.now.new"] = {
        "It has had the system only since {y}.",
        "That is new. Until {y} it was somebody else's.",
        "The last change is recent. It was in {y}.",
        "It has been that way since {y}, and that is not long.",
    },
    ["place.now.one"] = {
        "Of the {b} realms that began here, only {R:N} is still on the map. It holds {n}, {here}.",
        "One of the {b} realms born here is still alive: {R:N}, with {n}, {here}.",
        "Of all {b} realms born here, one is left: {R:N}. It has {n}, {here}.",
        "{R:N} is the last of the {b} that began here. It holds {n}, {here}.",
    },
    ["place.now.dead"] = {
        "None of the {b} realms that began here is left.",
        "Of the {b} realms that were born here, not one is still on the map.",
        "Look for the {b} realms that started here, and you'll find none.",
        "The {b} realms that called this home are all gone.",
        "All {b} realms that began here have ended.",
    },
    ["place.now.alive"] = {
        "Of the {b} realms that began here, {a} are still on the map.",
        "{a} of the {b} realms born here still exist.",
        "{a} of the {b} that started here can still be found on the map.",
        "Not all of it was for nothing. {a} of the {b} realms born here still exist.",
    },
    ["place.top.gone"] = {
        "{R:T}, which came here most often, no longer exists.",
        "{R:T} came here most often. It is gone itself.",
        "And {R:T}, which wanted it more than anyone? Gone.",
        "{R:T}, with all its conquests here, is not on the map any more.",
    },
    ["place.now.field"] = {
        "You can fly there and see where it happened.",
        "You can fly there and see where it happened.",
        "What is left of the battles can be visited.",
        "If you pass through, take a look around.",
        "It is a system like any other when you arrive. Now you know better.",
    },
    ["place.c4"] = {
        "Today",
        "What is left",
        "Now",
        "If you go there",
        "The flag today",
    },
}
