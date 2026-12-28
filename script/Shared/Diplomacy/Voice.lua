local Character = require("Shared.History.Character")
local Standing = require("Shared.Diplomacy.Standing")
local Told = require("Shared.Diplomacy.Told")

-- Design: doc/script/diplomacy.md ("The talk")

---What a leader says to the player in their own words: at the start of a talk, and to a deal. Each line is one of the
---reasons the leader has (`DiploReason`), so it says nothing that isn't so. A line comes in two ways: a calm one, and a
---blunt one for the bold and the ruthless. `{who}` is another realm, `{good}` a good.
---@class DiploVoice
local Voice = {}

---@type table<string, string[]> At the start, by the reason that weighs most
local GREETS = {
    atWar = { "We are at war. Say what you came to say.", "We are at war. Be quick." },
    truce = { "The guns are quiet for now. Let us use the time.", "The guns are quiet. That can change." },
    liege = { "We are sworn to you. What do you need?", "We are sworn to you. What is it?" },
    sworn = { "You are sworn to us. Speak freely.", "You are sworn to us. Speak." },
    sameLiege = { "We serve the same lord. Speak freely.", "We serve the same lord. Speak." },
    goodDeeds = { "You have helped us before. Speak.", "You have been useful to us. Speak." },
    badDeeds = { "You have done us harm. Choose your words well.", "I know what you did to us. Speak." },
    borderTrouble = { "Our border is not quiet. Let us talk before it gets worse.",
        "There is trouble on our border. I am watching you." },
    oldWar = { "We have fought before. I would rather talk.", "We have fought before. I remember it." },
    rivals = { "You and I are no friends. Still, speak.", "I do not like you. Speak." },
    need = { "We are short of {good}, and you have some. I am listening.",
        "We need {good}. You have some. Speak." },
    trade = { "Our people live off the trade with yours. Speak.", "Our trade is worth something. Speak." },
    sameEnemy = { "You are against {who}. So we have something in common.", "You fight {who}. I like that." },
    tradesWithEnemy = { "You trade with {who}. That troubles me.", "You trade with {who}. Explain that." },
    keptWord = { "You kept your word. I am listening.", "You keep your word. Speak." },
    brokeWord = { "You have broken your word before. Why should I trust you?", "Your word is worth little. Speak." },
    brokeOurs = { "You gave us your word, and you broke it. Why should I listen?",
        "You broke your word to us. Make it short." },
    gaveGoods = { "Your {good} came when we needed it. Speak.", "You brought us {good}. Speak." },
    none = { "We hardly know you. What brings you here?", "I do not know you. What do you want?" },
}

---@type table<string, string[]> What stands in the way of a deal
local AGAINST = {
    noFight = { "We are not fighting. What should we stop?", "What fight?" },
    stopNow = { "I would have to call my ships back. For what?", "Call my ships back? For this?" },
    winning = { "We are winning. Why should we stop now?", "We are winning. No." },
    notAlone = { "I promised {who} not to make peace alone.", "{Who} has my word. No peace without them." },
    noDanger = { "You are no danger to us. Why should we stop?", "You? You are no danger to us." },
    bold = { "I would rather fight this out.", "I would rather fight." },
    already = { "You have that already.", "You have that already." },
    lessTax = { "I would lose the tax on your traders. What do we get for it?", "And who pays me for the lost tax?" },
    theyGive = { "That is much to ask of us.", "You want me to pay for this?" },
    cannotPay = { "We do not have that much.", "We do not have that much." },
    atWar = { "We are at war. Let us stop that first.", "We are at war. Nothing else before that." },
    badDeeds = { "I can't forget what you did to us.", "After what you did to us?" },
    borderTrouble = { "Not with this trouble on our border.", "First keep our border quiet." },
    oldWar = { "The last war is not forgotten here.", "I have not forgotten the last war." },
    rivals = { "I find it hard to trust you.", "With you? Hardly." },
    tradesWithEnemy = { "You trade with {who}. That stands between us.", "You trade with {who}. No." },
    brokeOurs = { "You gave us your word once, and you broke it.", "You broke your word to us. No." },
    brokeWord = { "You have broken your word before. I need more than words.", "Your word? You broke it before." },
    none = { "This is not enough for us.", "Not enough." },
}

---@type table<string, string[]> What a deal is signed for
local FOR = {
    atWar = { "Then let us stop.", "Then we stop." },
    need = { "We need your {good}. I agree.", "We need {good}. Agreed." },
    youGive = { "That is a fair price. I agree.", "That will do." },
    gaveGood = { "We need {good}. That is a fair offer.", "{Good}. That will do." },
    tired = { "We are tired of this war. I agree.", "I have had enough of this war. Agreed." },
    lost = { "We have lost enough in this war. I agree.", "We have lost enough. Agreed." },
    youStronger = { "I know how strong you are. I agree.", "I can count your ships. Agreed." },
    careful = { "I would rather not fight. I agree.", "No need to fight. Agreed." },
    neighbours = { "We are neighbours. This helps us both.", "We are neighbours. Fine." },
    trade = { "Our people live off this trade. I agree.", "Trade is good. Agreed." },
    sameEnemy = { "You are against {who}, and so are we. I agree.", "You fight {who}. Agreed." },
    goodDeeds = { "You have helped us. I agree.", "You were useful to us. Agreed." },
    keptWord = { "You keep your word. I agree.", "You keep your word. Agreed." },
    gaveGoods = { "You brought us {good} when we needed it. I agree.", "You brought us {good}. Agreed." },
    liege = { "We are sworn to you. Of course.", "We are sworn to you. Agreed." },
    sworn = { "You are sworn to us. I agree.", "You are sworn to us. Agreed." },
    sameLiege = { "We serve the same lord. I agree.", "We serve the same lord. Agreed." },
    gift = { "A gift? We thank you.", "A gift? We take it." },
    none = { "I agree.", "Agreed." },
}
Voice.GREETS, Voice.AGAINST, Voice.FOR = GREETS, AGAINST, FOR

-- What a leader who keeps a reason to themselves says.
local SILENT = { "I have my reasons.", "My reasons are my own." }

---@param model CivModel
---@param me integer
---@param pair string[]
---@param reason DiploReason|nil
---@return string
local function say(model, me, pair, reason)
    local character = Standing.character(model, me)
    local blunt = Character.boldness(character) > 0.2 or character.fairness < 0.3
    local line = blunt and pair[2] or pair[1]
    local who = reason and reason.who and Told.name(model, reason.who) or "them"
    local good = reason and reason.good and Told.good(reason.good) or "goods"
    local words = { who = who, Who = Told.cap(who), good = good, Good = Told.cap(good) }
    return (line:gsub("{(%a+)}", words))
end

---What a leader says when the player calls.
---@param model CivModel
---@param me integer The leader's faction
---@param you integer
---@return string
function Voice.greeting(model, me, you)
    local tie = Standing.tie(model, me, you)
    if tie == "war" then return say(model, me, GREETS.atWar) end
    if tie == "truce" then return say(model, me, GREETS.truce) end
    for _, reason in ipairs(Standing.reasons(model, me, you)) do
        if GREETS[reason.key] then return say(model, me, GREETS[reason.key], reason) end
    end
    return say(model, me, GREETS.none)
end

---What a leader says to a deal.
---@param model CivModel
---@param me integer
---@param answer DiploAnswer
---@param hidden boolean|nil Whether what stands most in the way is kept back
---@return string
function Voice.answer(model, me, answer, hidden)
    if answer.answer ~= "yes" then
        if hidden then return say(model, me, SILENT) end
        local main = answer.main
        return say(model, me, main and AGAINST[main.key] or AGAINST.none, main)
    end
    local best
    for _, reason in ipairs(answer.reasons) do
        if reason.key == "gift" then return say(model, me, FOR.gift) end
        if reason.w > 0 and FOR[reason.key] and (not best or reason.w > best.w) then best = reason end
    end
    if best and best.key == "youGive" and best.good then return say(model, me, FOR.gaveGood, best) end
    return say(model, me, best and FOR[best.key] or FOR.none, best)
end

return Voice
