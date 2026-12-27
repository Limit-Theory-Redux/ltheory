-- What leaders and commanders say to the press: by the moment, then by the speaker's character. A line claims nothing
-- but a mood, because the game knows no more of the speaker than that.
--
-- Design: doc/script/news.md ("Quotes")

---@type table<string, table<string, string[]>>
return {
    attack = {
        aggressive = {
            "We have waited long enough. Now we act.",
            "They were warned. This is what comes after a warning.",
            "I would rather fight this war now than leave it to those who come after me.",
        },
        cautious = {
            "I did not decide this quickly. But it is decided.",
            "We weighed this for a long time, and we are ready.",
            "No one should be glad of a war. We will fight this one with care.",
        },
        ambitious = {
            "We can be more than we are today, and we will be.",
            "Our borders are not where they should be.",
            "This is our time, and we will not let it pass.",
        },
        cruel = {
            "They will learn what it costs to stand in our way.",
            "I am not interested in their excuses.",
            "Let them count their ships. It will not take them long.",
        },
        just = {
            "We have a cause, and we will answer for how we fight for it.",
            "Our quarrel is with their leaders, not with their people.",
            "We will keep to the rules of war. I expect the same of them.",
        },
        pious = {
            "We go into this with a clear conscience.",
            "I have asked for guidance, and I have my answer.",
            "We pray it will be short.",
        },
        brilliant = {
            "We know their strength and we know ours. The rest is work.",
            "This was planned to the last ship.",
            "Wars are won before they begin. We have done our part.",
        },
    },
    attackOver = {
        any = {
            "We need {:good}. They have more than they use. It is as simple as that.",
            "A realm without {:good} has no future. We are securing ours.",
            "This is about {:good}. No one here pretends otherwise.",
        },
    },
    defend = {
        aggressive = {
            "They wanted a war. They will not like the one they get.",
            "Every ship they send will find us waiting.",
            "We will not only defend ourselves. We will hit back.",
        },
        cautious = {
            "We will hold what is ours and take no foolish risks.",
            "I ask everyone to stay calm. We have prepared for this.",
            "We will answer, at a time of our choosing.",
        },
        ambitious = {
            "Whoever starts a war should think about how it may end.",
            "They have opened a door. We may walk through it.",
            "This will make us stronger, not weaker.",
        },
        cruel = {
            "There will be no mercy for those who began this.",
            "They will beg for the peace they threw away.",
            "I will remember every name on their side.",
        },
        just = {
            "We did not start this, and everyone knows it.",
            "We will defend our people, and we will do it honourably.",
            "There was no reason for this war. There is every reason to resist it.",
        },
        pious = {
            "Our faith will outlast their fleet.",
            "We did not ask for this trial, but we will bear it.",
            "I ask our people to stand together, and to pray.",
        },
        brilliant = {
            "They have made a mistake, and we intend to show them which one.",
            "We expected this. We are not where they think we are.",
            "Numbers are not everything. They will find out.",
        },
    },
    victory = {
        aggressive = { "We are not finished.", "They ran. We will be there when they stop.", "One down." },
        cautious = {
            "We took our time, and it was worth it.",
            "It went as planned. The next one may not.",
            "The hard part is to hold it.",
        },
        ambitious = {
            "This is a beginning.",
            "People will remember this day, and who was here.",
            "I promised results. Here they are.",
        },
        cruel = {
            "They had their chance to leave.",
            "I have nothing to say to those who stood in our way.",
            "They broke. They always do.",
        },
        just = {
            "The people here have nothing to fear from us.",
            "I honour those who fell, on both sides.",
            "We gave them the chance to withdraw. I wish they had taken it.",
        },
        pious = {
            "I give thanks that it is over.",
            "We were not alone today.",
            "We will pray for the dead of both sides.",
        },
        brilliant = {
            "They looked where we wanted them to look.",
            "It was decided before the first shot.",
            "They had good ships. We had a better plan.",
        },
    },
    loss = {
        aggressive = { "We will be back.", "This is not over, and they know it.", "Let them enjoy it while it lasts." },
        cautious = {
            "We saved what could be saved.",
            "It was right not to throw away more ships.",
            "We will look at what went wrong, calmly.",
        },
        ambitious = {
            "A setback is not an end.",
            "One system does not decide our future.",
            "We have come back from worse.",
        },
        cruel = {
            "Those who failed here will answer for it.",
            "They will pay for this, one by one.",
            "I do not forgive, and I do not forget.",
        },
        just = {
            "I owe our people the truth: we have lost it.",
            "The blame is mine and not that of our crews.",
            "Our first duty now is to those who lived there.",
        },
        pious = {
            "We mourn, and we go on.",
            "This is a hard day. It is not the last day.",
            "We commend our dead to the stars.",
        },
        brilliant = {
            "They used a weakness we knew of. It will not be there next time.",
            "We learned something today. It was expensive.",
            "I would have done the same in their place.",
        },
    },
    hit = {
        aggressive = {
            "They will find out what this costs.",
            "We have their names, and we have ships.",
            "This will be answered.",
        },
        cautious = {
            "First we look after those who got out.",
            "We have moved ships to the other stations.",
            "We will not do anything in anger.",
        },
        ambitious = {
            "We will build it again, and larger.",
            "This slows us down. It does not stop us.",
            "They would not attack us if we did not matter.",
        },
        cruel = {
            "Someone over there will wish this day had not happened.",
            "I count what they take from us, and I never lose count.",
            "They have made it easy for me.",
        },
        just = {
            "People lived and worked there. That is what was attacked.",
            "Whoever gave this order should have to answer for it.",
            "We will take care of the families.",
        },
        pious = {
            "We pray for everyone who was on board.",
            "Tonight we are quiet, and we remember them.",
            "What was built by hands can be built again.",
        },
        brilliant = {
            "We knew it was exposed. We were too slow.",
            "One station more or less does not decide this.",
            "There is a lesson in it, and I intend to learn it.",
        },
    },
    heavy = {
        aggressive = {
            "I will not sleep until we have it back.",
            "They think we are finished. We are not.",
            "Everything that can fly will fight.",
        },
        cautious = {
            "We must save what is left. Everything else can wait.",
            "I will not promise what I cannot keep.",
            "We lost more than we can replace this year.",
        },
        ambitious = {
            "We were great once, and we will be again.",
            "This is the lowest point. From here we climb.",
            "I will not be remembered for this day.",
        },
        cruel = {
            "Someone will pay for this, and not only over there.",
            "I have replaced those who failed.",
            "Mercy is over.",
        },
        just = {
            "I have led our people into this, and I will answer for it.",
            "We have lost homes, not only stations.",
            "I will not hide how bad it is.",
        },
        pious = {
            "We have lost much. We have not lost hope.",
            "There are no words today, only prayers.",
            "We will bury our dead before we speak of anything else.",
        },
        brilliant = {
            "We were beaten, and I know exactly why.",
            "The numbers are bad. I will not dress them up.",
            "We need a new plan. The old one is gone.",
        },
    },
    peaceWon = {
        aggressive = {
            "They know now what it costs.",
            "We took what we came for.",
            "They asked for peace. We could have gone on.",
        },
        cautious = {
            "We stop while we are ahead.",
            "We have more to look after now, and that is enough.",
            "The hard part starts now: we have to hold it.",
        },
        ambitious = {
            "This realm is larger today, and it will not be the last time.",
            "We said we would grow, and we have.",
            "History will be kind to this war.",
        },
        cruel = {
            "They should be grateful that we stopped.",
            "They keep what we did not want.",
            "Next time there will be nothing left to sign for.",
        },
        just = {
            "Those who live there now are our people too, and will be treated so.",
            "We won. That does not make every part of it right.",
            "We will be fair to those we have beaten.",
        },
        pious = {
            "We give thanks, and we stay humble.",
            "We were given this victory. We must deserve it.",
            "Let us be good to those who lost.",
        },
        brilliant = {
            "It went as we had worked it out.",
            "Every further month would have cost more than it brought.",
            "We had our goals. We reached them. We stopped.",
        },
    },
    peaceLost = {
        aggressive = {
            "We signed. We did not forget.",
            "They have our stations for now.",
            "We needed time, and now we have it.",
        },
        cautious = {
            "It was this, or lose the rest.",
            "The price was high. More war would have cost more.",
            "We have kept what we could.",
        },
        ambitious = {
            "We start again, from less.",
            "We are smaller today. That will change.",
            "Ask me again in twenty years.",
        },
        cruel = {
            "I signed it with my teeth together.",
            "I will remember who made us do this.",
            "There is nothing to celebrate.",
        },
        just = {
            "I could not ask any more families to pay for this war.",
            "It is not a good treaty. It is an end.",
            "The people we had to leave behind deserve better.",
        },
        pious = {
            "We have lost homes, but the dying has stopped.",
            "We ask for the strength to accept it.",
            "We pray for those who now live under others.",
        },
        brilliant = {
            "We had lost already. Now it is written down.",
            "I can count, and I counted.",
            "Going on would have been an error on top of an error.",
        },
    },
    peace = {
        aggressive = {
            "We stopped because we chose to.",
            "A treaty is only as good as the fleet behind it.",
            "Our guns are silent. They are not gone.",
        },
        cautious = {
            "This is what I wanted from the first day.",
            "A quiet border is worth more than a proud one.",
            "Now we must see to it that it lasts.",
        },
        ambitious = {
            "Peace gives us room to grow.",
            "There is a great deal to build now.",
            "We lost years to this. We will catch up.",
        },
        cruel = {
            "They got more than they deserved.",
            "I signed it. Do not ask me to like it.",
            "They know what happens if they break it.",
        },
        just = {
            "Nobody won this war. That is why it is good that it is over.",
            "It is a fair treaty, and we will keep it.",
            "Enough families have lost someone.",
        },
        pious = {
            "Our prayers were heard.",
            "Let this be the last war between us.",
            "We give thanks, and we remember the dead.",
        },
        brilliant = {
            "It was plain for a while that neither side would gain more.",
            "The numbers no longer spoke for this war.",
            "The best time to end a war is before you must.",
        },
    },
    power = {
        aggressive = {
            "Weakness has had its turn.",
            "We will no longer wait for others to decide for us.",
            "Anyone who tests us will be answered.",
        },
        cautious = {
            "There will be no sudden changes.",
            "First I will listen. Then I will decide.",
            "Our people need calm more than promises.",
        },
        ambitious = {
            "We have been small for too long.",
            "I did not come here to manage what we have.",
            "In ten years no one will recognise this realm.",
        },
        cruel = {
            "Loyalty will be rewarded. The rest I need not explain.",
            "Those who stood against me know who they are.",
            "I do not ask to be loved.",
        },
        just = {
            "The law will bind me as it binds everyone.",
            "I will be judged by what I do, and that is right.",
            "Everyone will get a hearing.",
        },
        pious = {
            "I take this up humbly.",
            "This office is a duty, not a prize.",
            "I ask for your patience, and for your prayers.",
        },
        brilliant = {
            "We have work to do, and I know where to start.",
            "I have read every report. We can do better.",
            "Good government is mostly arithmetic.",
        },
    },
    free = {
        aggressive = {
            "We asked. Then we stopped asking.",
            "If they want us back, they can come and try.",
            "We belong to nobody now.",
        },
        cautious = {
            "It was the last choice we had, not the first.",
            "We seek no quarrel. We only want to be left alone.",
            "The next years will be hard, and we know it.",
        },
        ambitious = {
            "We are small today.",
            "This is where our own story starts.",
            "We will do better alone than we ever did under them.",
        },
        cruel = {
            "Whoever here is still loyal to them should leave now.",
            "They will get nothing from us, not even an apology.",
            "We remember how we were treated.",
        },
        just = {
            "People should be governed by those who live among them.",
            "We will honour our debts, but not their orders.",
            "We hold no grudge against their people.",
        },
        pious = {
            "We follow our conscience.",
            "It was written that we would stand alone one day.",
            "We begin with a prayer and with empty hands.",
        },
        brilliant = {
            "We did the sums. We pay more than we get.",
            "They were too far away to govern us, and they knew it.",
            "It was a matter of time. We chose the time.",
        },
    },
    lossOfPeople = {
        aggressive = {
            "They will not get away with this.",
            "We will bring them back, one way or another.",
            "This is treason, and it has a price.",
        },
        cautious = {
            "We will not rush into anything.",
            "We are looking at this calmly.",
            "There is still time to talk.",
        },
        ambitious = {
            "We will be greater without them.",
            "They will regret it before we do.",
            "This does not change where we are going.",
        },
        cruel = {
            "Traitors have names, and we have a list.",
            "They will wish they had stayed.",
            "I will not say the name of their realm.",
        },
        just = {
            "We should ask ourselves why they left.",
            "We would rather have them as neighbours than as prisoners.",
            "They had a right to be heard. I am sorry it came to this.",
        },
        pious = {
            "We pray they find what they are looking for.",
            "Our door stays open.",
            "It hurts to see a family break.",
        },
        brilliant = {
            "We saw it coming, and could not prevent it.",
            "They were expensive to hold. That is all I will say.",
            "It is a loss on the map. It is less of one in the books.",
        },
    },
}

