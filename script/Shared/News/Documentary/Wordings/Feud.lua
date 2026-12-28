-- The sentences of a documentary about a quarrel between two realms, by the spot they stand at (`Teller:pick`).
--
-- Every version of a spot says the same, with only the facts the spot gives it: {R:A} a realm, {P:K} a person,
-- {S:X} a system, {n} a number or a word. A new one is a line more here. It must not claim what the history does
-- not say, and name no gender: the history knows none. One that is only true sometimes is a table: with the
-- fact `when` its first text, without it the second.

-- Design: doc/script/news.md ("Documentaries")

---@type table<string, (string|table)[]>
return {
    ["feud.title.child"] = {
        "The child that buried its mother",
        "Broken away, and back again",
        "The war in the family",
        "{A} against {B}: how a break ended",
        "What {B} let go",
    },
    ["feud.title.final"] = {
        "The last of {wars}",
        "How a feud ends",
        "{A} and {B}, to the end",
        "The enemy that is gone",
        "One war too many",
    },
    ["feud.title.vain"] = {
        "{k} attacks and nothing to show",
        "The realm that kept attacking",
        "How to lose {k} wars",
        "Always the first to fire",
        "{k} wars for nothing",
    },
    ["feud.title.alive"] = {
        "A war every generation",
        "The peace that never lasts",
        "{A} and {B}, again",
        "{n} wars and no end",
    },
    ["feud.title"] = {
        "Two realms and one quarrel",
        "The long quarrel",
        "{A} and {B}",
        "What stood between {A} and {B}",
        "The story of {n} wars",
        "Old enemies",
    },
    ["feud.cold"] = {
        "In {y} a war began that cost {ships} ships. It was the {nth} war between the same two realms, {R:A} and {R:B}. There "
            .. "have been {n}.",
        "{ships} ships. That was one war, and it began in {y}. {R:A} and {R:B} had fought before, and they would fight again. "
            .. "In all they did it {n} times.",
        "The year is {y}. {R:A} and {R:B} are going to war, and {ships} ships will not come back from it. It is the {nth} of "
            .. "{n} wars between them.",
    },
    ["feud.open.child"] = {
        "{R:A} and {R:B} were one realm once. They have fought {n} wars since.",
        "Before there was {R:A}, there was only {R:B}. Then there were two, and {n} wars between them.",
        "This is a family story, in a way. {R:A} was once a part of {R:B}. Since the two parted, they have gone to war {n} times.",
        "Every ship {R:A} ever sent against {R:B} was sent against the realm it came from. There have been {n} wars.",
        "{R:A} was born out of {R:B}. The two never got over it. {n} wars say so.",
    },
    ["feud.open"] = {
        "{R:A} and {R:B} have gone to war with each other {n} times.",
        "There have been {n} wars between {R:A} and {R:B}.",
        "Some realms have an enemy. {R:A} and {R:B} had each other. They went to war {n} times.",
        "Ask who fought {R:A}, and one name comes up {n} times: {R:B}.",
        "{n} times {R:A} and {R:B} went to war with each other. This is how it went.",
        "Two realms, {n} wars. {R:A} was one side. {R:B} was the other.",
    },
    ["feud.open.old"] = {
        "The first was fought {ago} years ago. Nobody alive has seen it, and nobody alive has seen it settled.",
        "The first began in the year {y0}, the latest in {yn}.",
        "The first of these wars began in the year {y0}.",
        "The oldest of these wars is {ago} years old now. The newest began in {yn}.",
        "Between the first of them and today lie {ago} years.",
    },
    ["feud.open.gone"] = {
        "The first began in the year {y0}, the last in {yn}. Then one of the two was gone.",
        "It took {span} years from the first shot to the last. After that there was only one of them.",
        "It began in the year {y0}. The last war came in {yn}, and after it one of the two disappeared.",
        "Count from the first war to the last, and you get {span} years.",
        "The first came in the year {y0}. The last came in {yn}. Then one of the two was no longer there.",
    },
    ["feud.birth"] = {
        "In {y}, {S:X} stopped answering {R:B's} calls. {P:K} had taken {systems} out of the realm and started a new one.",
        "The break came in {y}, at {S:X}. {P:K} led {systems} out of {R:B}, and {R:A} was born.",
        "It began with a rebellion. In {y} {P:K} led {systems} away from {R:B}, with {S:X} at the centre. The new realm was {R:A}.",
        "Until {y}, {S:X} belonged to {R:B}. Then {P:K} broke away and took {systems} along. That was the beginning of {R:A}.",
        "{P:K} is where this starts. In {y}, at {S:X}, {P:K} declared {systems} free of {R:B}. The new realm was called {R:A}.",
    },
    ["feud.birth.size"] = {
        "{R:B} held {held} systems then. It must have looked like a small loss.",
        "{R:B} was a realm of {held} systems. It could have done without {systems}.",
        "At that time {R:B} had {held} systems. On the map the difference was small.",
        "{held} systems belonged to {R:B} in those days. Nobody could have guessed how much this one break would cost.",
        "{R:B} had {held} systems on that day.",
    },
    ["feud.birth.why"] = {
        "What {P:K} held against {P:L}, who ruled there, was never written down.",
        "The records name the {title} of the day, {P:L}. They give no reason for the break.",
        "{P:L} was {title} at the time. What had gone wrong between the two is not on record.",
        "It happened under {P:L}, the {title}. Why, the archives don't say.",
        "The {title} at the time was {P:L}. Whether there had been talks, or threats, nobody wrote down.",
    },
    ["feud.birth.wait"] = {
        "Both sides kept their guns quiet for {wait} years. Then the first war began.",
        "It took {wait} more years before anyone fired.",
        "For {wait} years nothing happened. Then it did.",
        "{wait} years went by. They ended with a declaration of war.",
        "The first {wait} years were quiet ones. Then there was war.",
    },
    ["feud.birth.now"] = {
        "The first war began almost at once.",
        "They were at war within the year.",
        "The answer was war, and it came quickly.",
        "Nobody waited long. The first war followed within a year or so.",
    },
    ["feud.met"] = {
        "They first met in the year {y}. The peace lasted {wait} years.",
        "In {y}, ships of the two met for the first time. {wait} years later they were shooting at each other.",
        "The first contact was in {y}. It took {wait} years to turn it into a war.",
        "They found each other in {y}. For {wait} years that went well.",
        "{y} was the year of the first meeting. {wait} years of peace came after it, and then a war.",
        "They met in {y}. {wait} years later they were enemies.",
    },
    ["feud.met.now"] = {
        "They met in the year {y}, and it went wrong almost at once.",
        "In {y} they met. By the next year they were at war.",
        "The first contact was in {y}. The first war followed at once.",
        "They found each other in {y}, and hardly had time to talk.",
    },
    ["feud.unmet"] = {
        "The first war began in the year {y0}.",
        "It began in {y0}.",
        "The first war on record dates from {y0}.",
        "The first war came in {y0}.",
    },
    ["feud.over"] = {
        "{R:F} moved first, and the reason is on record: it was short of {over}, and {R:G} had some.",
        "It was {R:F} that declared it. It wanted {R:G's} {over}.",
        "It started over {over}. {R:F} was running short, and {R:G} was not.",
        "{R:F} needed {over}. {R:G} had it. That was reason enough.",
        "The declaration came from {R:F}, and the archives give the reason: {over}.",
    },
    ["feud.nocause"] = {
        "{R:F} moved first. Why, nobody wrote down.",
        "{R:F} fired first. The record gives no reason.",
        "The declaration came from {R:F}. No reason is on record.",
        "{R:F} started it. What for, the archives don't say.",
        "It was {R:F} that declared war on {R:G}. The date is known. The reason isn't.",
    },
    ["feud.because"] = {
        "{R:F} moved first, and the reason is on record: {reason}.",
        "It was {R:F} that declared it. The archives give the reason: {reason}.",
        "It started over one thing: {reason}. {R:F} made the first move.",
    },
    ["feud.whys"] = {
        "{overN} were fought over goods that one side lacked. The others had other reasons.",
        "{overN} times it was about goods that one side needed. The rest of the wars had reasons of their own.",
    },
    ["feud.first"] = {
        "That first war ran for {len}. It ended with {S:X} in new hands and nothing else decided.",
        "It was over after {len}. {R:F} had taken {S:X}, and both sides signed.",
        "The fighting took {len}. At the end of it {S:X} belonged to {R:F}.",
        "The war lasted {len}. At the end of it {S:X} went to {R:F}.",
        "{len} later there was peace again. {R:F} had won {S:X}, and that was all there was to show.",
    },
    ["feud.first.none"] = {
        "That first war ran for {len}. When it ended, no system had changed hands.",
        "After {len} both sides signed a peace. The border was where it had been.",
        "The first war took {len} and decided nothing. Every system stayed where it was.",
        "The war lasted {len}. The map looked the same afterwards.",
        "{len} later there was peace again. Nobody had won a system.",
    },
    ["feud.c1.child"] = {
        "The break",
        "One realm becomes two",
        "The day they parted",
        "How {A} began",
        "A piece breaks off",
    },
    ["feud.c1"] = {
        "How it began",
        "The first meeting",
        "First contact",
        "The first war",
        "Strangers",
        "Where it starts",
    },
    ["feud.habit"] = {
        "It could have ended there. It became a habit instead. Each treaty held for about a generation, and when it ran out the "
            .. "next war was waiting. A child born on the day of a signing was grown up in time for the next one.",
        "After that the wars came round like seasons, one every {avg} years or so. The shortest peace lasted {short} years. The "
            .. "longest lasted {long}.",
        "Then came the next one, and the next. On average {avg} years lay between one war and the one after it. No peace was "
            .. "shorter than {short} years, and none was longer than {long}.",
        "What followed always looked the same. A war, a treaty, some years of quiet, and again a war. {long} years was the "
            .. "longest the guns ever rested.",
        "They kept every treaty for a time. {short} years, at the least. {long}, at the most. Then somebody declared war again.",
        "You could almost have put it in the calendar: a new war every {avg} years. The longest pause in all that time was {long} years.",
    },
    ["feud.habit.mostly"] = {
        "It could have ended there. It became a habit instead. Most of the treaties held for about {mid} years, and when they "
            .. "ran out the next war was waiting. The longest peace lasted {long} years.",
        "After that the wars came round like seasons, one every {avg} years or so. The longest peace between them held for "
            .. "{long} years, the shortest for {short}.",
        "Then came the next one, and the next. On average {avg} years lay between one war and the one after it. The longest "
            .. "peace held for {long} years.",
        "Most of the treaties held for something like {mid} years. The longest made it to {long}.",
        "You could almost have put it in the calendar: a new war every {avg} years or so. The longest quiet lasted {long} years.",
        "A war, a treaty, about {mid} years of quiet, and again a war. That was the usual pattern. The longest peace lasted {long} years.",
    },
    ["feud.habit.uneven"] = {
        "The wars did not come evenly. Once the peace held for {long} years. Once it was over after {short}.",
        "Peace between them could last {long} years, or only {short}. Nobody could tell beforehand which it would be.",
        "There was no rhythm to it. The shortest peace was over after {short}. The longest held for {long} years.",
        "Some treaties were worth more than others. One lasted {long} years. One lasted {short}.",
        "{long} years of quiet were possible. It could also be over after {short}.",
    },
    ["feud.habit.single"] = {
        "They had one peace in all that time. It held for {short} years.",
    },
    ["feud.habit.equal"] = {
        "Every peace between them held for {short} years, and not one of them for longer. Then came the next war.",
    },
    ["feud.who.all"] = {
        "{R:M} was the one that kept coming back. It declared every one of them.",
        "It was always {R:M} that moved first. Every one of the {n} wars was its own.",
        "All {n} declarations of war came from the same side: {R:M}. {R:L} never once began it.",
        "If you look for the one who started it, you find {R:M}. All {n} times.",
        "{R:L} declared none of these wars. {R:M} declared all {n}.",
    },
    ["feud.who"] = {
        "{R:M} was the one that kept coming back. It declared {k} of the {n} wars.",
        "Most of the time it was {R:M} that moved first: {k} wars out of {n}.",
        "{k} of the {n} declarations came from {R:M}. {R:L} wrote the others.",
        "The record is clear about who started more of them. {R:M} did, {k} times out of {n}.",
        "{R:L} was usually the one attacked. {R:M} began {k} of the {n} wars.",
        "Look at who declared them: {R:M} {k} times, {R:L} {l}.",
    },
    ["feud.who.even"] = {
        "Neither side was the innocent one. {R:M} declared {k} of the wars, {R:L} {l}.",
        "Both took their turns. {R:M} started {k} of the wars and {R:L} {l}.",
        "It would be hard to name a guilty side. {k} times the declaration came from {R:M}, {l} from {R:L}.",
        "{R:M} began {k} of them. {R:L} began {l}. Neither could complain.",
        "Who started it? Both did. {R:M} {k} times and {R:L} {l}.",
    },
    ["feud.why"] = {
        "In {overN} of them the reason is known: somebody was short of something the other had. For the other {rest} the record "
            .. "has only a date.",
        "{overN} were fought over goods that one side lacked. For the rest, no reason was ever given.",
        "What was it all for? {overN} times the archives name goods that one side needed. For the rest they name nothing.",
        "For {overN} of the wars a reason is on record, and it is always the same kind: one side lacked something. The rest have none.",
        "Behind {overN} of them stood an empty store: goods that one realm needed and the other had. About the rest the "
            .. "archives give no reason.",
    },
    ["feud.c2"] = {
        "The habit",
        { when = "thirty", "Thirty years of quiet", "The habit" },
        "War and treaty",
        "Again, and again",
        "The clock",
        "A treaty, then a war",
        "How it went on",
    },
    ["feud.spot"] = {
        "If the quarrel has a heart, it is {S:X}. {R:U} drove the other side out of it {u}, {R:D} {d}. No other place in the "
            .. "whole quarrel was won and lost as often.",
        "One name comes back in war after war: {S:X}. {R:U} drove the other side out of it {u}. {R:D} did the same {d}.",
        "They kept coming back to {S:X}. {R:U} cleared it of the enemy {u}, {R:D} {d}.",
        "Look at a map of all these wars, and one system stands out. It is {S:X}. {R:U} threw the enemy out of it {u}. {R:D} did so {d}.",
        "Most of it comes down to one place. {S:X} was cleared by {R:U} {u} and by {R:D} {d}.",
        "Nowhere did they meet as often as in {S:X}. {R:U} won there {u}. {R:D} won there {d}.",
    },
    ["feud.spot.one"] = {
        "One name comes back in war after war: {S:X}. {R:U} drove {R:D} out of it {u}. Every time but the last we know of, "
            .. "{R:D} came back.",
        "If the quarrel has a heart, it is {S:X}. {R:U} threw {R:D} out of it {u}, which means {R:D} went back there {back}.",
        "Look at a map of all these wars, and one system stands out. It is {S:X}. {R:U} threw {R:D} out of it {u}.",
        "Nowhere did they meet as often as in {S:X}, and it always ended the same way. {R:U} drove {R:D} out, {u} in all.",
        "Most of it comes down to one place. {S:X} was cleared by {R:U} {u}. {R:D} never managed it once.",
    },
    ["feud.worst.cold"] = {
        "Then there was the war of {y}, the one this story began with. None of the others cost as much.",
        "The {nth} of the wars was the worst. That is the one from the beginning.",
        "And in {y} came the war that cost more than any other.",
    },
    ["feud.worst"] = {
        "The worst of the wars was the {nth}, which began in {y}. It cost the two sides {ships} ships.",
        "The war of {y} was the hardest of them all. {ships} ships were lost in it.",
        "One of these wars stands above the rest. It began in {y}, it was the {nth}, and {ships} ships did not come home from it.",
        "In {y} it got worse than ever before or after. By the end of that war, {ships} ships were gone.",
        "{ships} ships: that is what the war of {y} cost. No other of theirs cost as much.",
        "If you ask which was the worst, the answer is the war of {y}. It destroyed {ships} ships.",
    },
    ["feud.worst.battle"] = {
        "Pilots still have a name for its largest fight, {battle}. {bships} ships never came back from {S:X}.",
        "Its largest fight still has a name: {battle}, at {S:X}. {bships} ships were lost there.",
        "{bships} ships were lost in one battle, at {S:X}. It is remembered as {battle}.",
        "Its darkest hour was at {S:X}. That fight cost {bships} ships, and people still call it {battle}.",
        "The name that stayed is {battle}. {bships} ships were lost at {S:X}.",
    },
    ["feud.worst.none"] = {
        "It went on for {len}. When both sides signed, not one system had changed hands.",
        "After {len} they made peace. Nobody had won a single system.",
        "It was over after {len}. And what had changed on the map? Nothing.",
        "After {len} every border was where it had been.",
        "Peace came after {len}. All those ships had not bought a single system.",
    },
    ["feud.worst.took"] = {
        "It went on for {len}, and when it was over {systems} had a new owner.",
        "After {len} they made peace, with {systems} in new hands.",
        "It was over after {len}. {systems} had changed sides.",
        "It took {len}, and it moved {systems} from one side to the other.",
        "Peace came after {len}. By then {systems} had a new flag.",
    },
    ["feud.c3"] = {
        "The place they could not leave alone",
        "One name on the map",
        "The place in the middle",
        "Where they always met",
        "{X}",
        "One system",
    },
    ["feud.c4"] = {
        "The worst of them",
        "The hard war",
        "The bloodiest one",
        "The year it got worse",
        "The war above all others",
    },
    ["feud.low"] = {
        "Once it nearly ended by itself. In {y}, {R:Z} was down to {k}. It had held {b} before that. It came back, and later held {l}.",
        "There was a moment when one side was almost gone. In {y} {R:Z} had {k} left, of {b} in better days. It recovered, and "
            .. "grew to {l}.",
        "It could have been over early. {R:Z}, once {b} systems strong, had {k} left in {y}. But it held on, and one day it had {l}.",
        "In {y} it looked decided. {R:Z} had fallen from {b} systems to {k}. Nobody would have bet on it. Later it had {l}.",
        "{y} was the low point for {R:Z}: {k}, after {b} in earlier times. It climbed back to {l}.",
    },
    ["feud.turn"] = {
        "For a long time it went {R:U's} way. By {y2} it had taken {lead} from {R:D}.",
        "Until {y2}, {R:U} did the winning. It took {lead} from {R:D} over the years.",
        "At first there seemed to be a winner. Up to {y2}, {R:U} had won {lead} from {R:D}.",
        "{R:U} was ahead for a long time. {lead} had come over from {R:D} by {y2}.",
        "Up to {y2} one side was ahead, and it was {R:U}. {R:D} had lost {lead} to it.",
    },
    ["feud.turn2"] = {
        "Then the wind changed. In {y} {P:K} took {S:X} for {R:D}.",
        "{y} was different. {R:D's} admiral {P:K} took {S:X}, and this time the prize went the other way.",
        "In {y} that ended. {P:K} won {S:X}, and it was a victory for {R:D}.",
        "Then came {P:K}. In {y} the admiral took {S:X} for {R:D}, and it was the other side's turn to lose.",
        "The answer came in {y}. {P:K} led {R:D's} ships to {S:X} and took it.",
    },
    ["feud.turn3"] = {
        "It was the first of {back}.",
        "{back} systems went that way in the end.",
        "In the end {back} systems went that way.",
        "{back} systems would go that way before it was done.",
        "It didn't stay the only one. {back} systems went that way.",
    },
    ["feud.final"] = {
        "The last war began in {yn}. {When}, {P:K} brought {R:V's} fleet to {S:X}, {R:G's} capital. The capital fell, and the "
            .. "realm fell with it. {R:G} had lasted {life} years.",
        "It ended at {S:X}. {R:G} had its capital there, and in {y} {P:K} took it for {R:V}. The realm fell apart with it, "
            .. "after {life} years.",
        "One more war began in {yn}. {P:K} went straight for {S:X}, where {R:G} had its capital, and took it in {y} for {R:V}. "
            .. "After {life} years, that was the end of {R:G}.",
        "The end came in {y}. {R:V} had sent {P:K} to {S:X}, the capital of {R:G}. When it fell, there was nothing to hold the "
            .. "rest together. {R:G} was {life} years old.",
    },
    ["feud.final.system"] = {
        "The last war began in {yn}. {When}, {P:K} took {S:X} for {R:V}. {R:G} did not outlive the year.",
        "In {y}, {R:V} took {S:X}. It was among the last things {R:G} had.",
        "The last war began in {yn}. {S:X} fell to {R:V} in {y}, and soon there was no {R:G} any more.",
        "{P:K} took {S:X} in {y}, for {R:V}. For {R:G} it was one loss too many.",
    },
    ["feud.final.child"] = {
        "The part had outlived the whole.",
        "What had once been a few lost systems had finished the realm it came from.",
        "The rebels had come back as the stronger side.",
        "So the realm that had once lost a few systems lost everything to them.",
    },
    ["feud.end"] = {
        "The feud did not end with a victory. {R:G} fell in {y}, and {R:V} had to find other enemies.",
        "In {y} {R:G} was gone, and the quarrel with it.",
        "There was never a last victory. {R:G} was gone in {y}, and with it the enemy that {R:V} had known.",
        "Nobody won it. In {y} {R:G} came to its end, and {R:V} was left without its old enemy.",
        "It stopped because one side stopped. {R:G} fell in {y}.",
    },
    ["feud.c5.final"] = {
        "The last war",
        "How it ended",
        "The end of one of them",
        "The capital",
        "The last act",
    },
    ["feud.c5"] = {
        "The turn",
        "The wind changes",
        "The other side's turn",
        "When it changed",
        "A new direction",
    },
    ["feud.bill"] = {
        "All of it together cost {ships} ships.",
        "Add it up, and the two have shot {ships} of each other's ships to pieces.",
        "What did it cost? {ships} ships, on both sides together.",
        "{ships} ships were lost in these wars. That is the sum of both sides.",
        "The two sides together lost {ships} ships.",
        "Here is the bill: {ships} ships.",
    },
    ["feud.bill.took"] = {
        "For that, {k} systems changed hands: {p} went to {R:P} and {q} to {R:Q}. It comes to {per} ships for each.",
        "{k} systems changed hands for it, {p} in one direction and {q} in the other. That is {per} ships a system.",
        "What was won with them? {k} systems. {R:P} got {p}, {R:Q} got {q}. Each one was paid for with {per} ships.",
        "The gain was {k} systems, {p} for {R:P} and {q} for {R:Q}. Divide it, and every one of them cost {per} ships.",
        "{R:P} took {p} of the other side's systems, {R:Q} took {q}. The price was {per} ships for each.",
    },
    ["feud.bill.one"] = {
        "For that, {k} systems changed hands, all of them to {R:P}. It comes to {per} ships for each.",
        "{k} systems changed hands for it, and every one went to {R:P}. That is {per} ships a system.",
        "What was won with them? {k} systems, and {R:P} got them all. Each one was paid for with {per} ships.",
        "The gain was {k} systems, every one for {R:P}. Divide it, and each of them cost {per} ships.",
        "{R:P} took {k} systems and lost none. The price was {per} ships for each.",
    },
    ["feud.bill.none"] = {
        "In all that time, neither took a single system from the other.",
        "The border never moved by one system.",
        "What was won with them? Nothing. No system ever changed hands.",
        "And the gain was nothing at all, for either side.",
    },
    ["feud.bill.vain"] = {
        "{R:V} started {k} of these wars. It has never won a system by them.",
        "Think of who started it: {R:V}, {k} times. It is the one with nothing to show for it.",
        "The strangest part is this. {R:V} began {k} of the wars, and not one of them brought it a system.",
        "{k} times {R:V} began it. {k} times it came home with nothing.",
    },
    ["feud.bill.signed"] = {
        "{signs} leaders of {R:P} put their names under a peace with {R:Q}.",
        "The archive of {R:P} holds {signs} different signatures under peace with {R:Q}.",
        "Peace was signed often enough. On the side of {R:P} alone, {signs} different leaders did it.",
        "{signs} leaders of {R:P} promised peace to {R:Q}, one after the other.",
        "It was never one person's war. {signs} leaders of {R:P} signed a peace with {R:Q}.",
    },
    ["feud.now"] = {
        "Today {R:A} holds {na} and {R:B} {nb}.",
        "On today's map {R:A} has {na}, {R:B} {nb}.",
        "And now? {R:A} has {na}. {R:B} has {nb}.",
        "Both are still there. {R:A} holds {na}, {R:B} {nb}.",
        "Look at the map today: {na} for {R:A}, {nb} for {R:B}.",
        "Neither has gone away. {R:A} has {na} today, and {R:B} has {nb}.",
    },
    ["feud.now.war"] = {
        "They are at war as you read this.",
        "The latest war is still being fought.",
        "Right now they are at war again.",
        "And it isn't over. There is war between them now.",
    },
    ["feud.now.long"] = {
        "The latest treaty is {since} years old. None of the earlier ones held for more than {long}. Something came to an end "
            .. "here, and no record says what.",
        "Their last peace was signed {since} years ago. The longest there ever was between them lasted {long}. Why this one "
            .. "holds, nobody wrote down.",
        "There has been no war between them for {since} years. {long} was the most they had ever managed before. No archive explains it.",
        "Then it simply stopped. The last treaty is {since} years old, and no peace before it had lasted longer than {long}. "
            .. "Nobody knows what changed.",
        "The present peace is {since} years old. That has never happened before: the old record was {long}. The reason isn't "
            .. "written anywhere.",
    },
    ["feud.now.peace"] = {
        "The latest treaty is {since} years old. None of the earlier ones held for more than {long}.",
        "Their last peace was signed {since} years ago. The longest there ever was between them lasted {long} years.",
        "At the moment there is peace. It is {since} years old. The longest one before it lasted {long}.",
        "The present peace has held for {since} years. The longest one before it lasted {long}.",
        "It has been quiet for {since} years. An earlier peace lasted {long}, and then came the next war.",
    },
    ["feud.now.fresh"] = {
        "The last treaty between them was signed only a short time ago.",
        "They made peace just now. It has yet to show what it is worth.",
    },
    ["feud.now.quiet"] = {
        "The last treaty between them is {since} years old, and it still holds.",
        "They have kept the peace for {since} years now.",
        "It has been quiet between them for {since} years.",
        "The present peace is {since} years old.",
    },
    ["feud.now.neither"] = {
        "{R:V} did not last either. It fell in {y}. Neither of the two is on the map today.",
        "In {y} {R:V} was gone as well. Both names are history now.",
        "The other one is gone too. {R:V} fell in {y}.",
        "{R:V} was left alone for a while. In {y} it was gone as well.",
    },
    ["feud.now.one"] = {
        "{R:V} is still here. It holds {na} today.",
        "Today {R:V} holds {na}.",
        "Of the two, {R:V} is the one you can still find. It has {na}.",
        "{R:V} is left. It holds {na} now.",
        "Only {R:V} is on today's map, with {na}.",
    },
    ["feud.now.prize"] = {
        "{S:X}, where it ended, is still one of them.",
        "{S:X}, the last prize, is among them.",
        "One of them is {S:X}, where the last fight was.",
        "{S:X} still belongs to it.",
    },
    ["feud.now.lost"] = {
        "{S:X} is not one of them any more. It belongs to {R:O}.",
        "It could not keep {S:X}, though. That belongs to {R:O} now.",
        "{S:X} went on to others. {R:O} has it now.",
        "Even {S:X} is gone. It is {R:O's} now.",
    },
    ["feud.now.empty"] = {
        "{S:X} belongs to nobody now.",
        "Nobody governs {S:X} any more.",
    },
    ["feud.field.known"] = {
        "You can fly to {S:X} and see where the worst of it happened.",
        "{S:X} is still there too. Nothing keeps you from flying out to have a look.",
        "If you want to see where it was worst, fly to {S:X}.",
        "{S:X} is on your map. That is where the worst of it happened.",
        "The way to {S:X} is open to anyone who wants to see where that was.",
    },
    ["feud.field"] = {
        "The largest of the old battlefields lies in {S:X}. {ships} ships were lost there. You can fly out and see the place.",
        "And in {S:X} there is a battlefield from the war of {y}, where {ships} ships were lost. The place can be visited.",
        "If you want to see where it happened, fly to {S:X}. In the war of {y}, {ships} ships were lost there.",
        "One place to start is {S:X}. {ships} ships went down there in the war of {y}.",
        "The biggest of their battlefields is in {S:X}, from the war of {y}: {ships} ships. You can go there.",
    },
    ["feud.c6"] = {
        "What is left",
        "What it cost",
        "The bill",
        "After all that",
        "Today",
        "What it came to",
    },
}
