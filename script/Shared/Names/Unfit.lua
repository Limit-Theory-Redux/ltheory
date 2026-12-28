-- Design: doc/script/names.md

-- Common English words up to five letters: a generated word that is one reads as English, not as a
-- name ("the With Dominion"), so another is drawn. Longer generated words seldom make one.
local ENGLISH = {}
for w in ([[
    a about above after again age ago air all also am among an and any are arm army as ask at ate away back bad bank
    bat bath be bear bed been beer bee best big bird black blood blue boat body bone book born both boy bread bring
    brown burn but buy by call came can car case cash cat cause cave child city clean close coin cold come cool cost
    could court cow crown cruel cut dance dark dawn day days dead dear death debt deep den did die dirt dirty do
    does dog done door doom down draw drew drink drive dry dumb dusk dust each ear early earth eat egg eight end
    even ever eye eyes face fact fall far farm fast fat fate fear feel feet fell felt few field fight fill find fine
    fire first fish five fly fog fond fool foot for form found four fox free from full fun game gate gave get girl
    give glad go god gods goes gold gone good got gray great green grew grey grow gum gun had hair half hand happy
    hard has hate have he head heart held help her here hers hi hid hide high hill him his hit hold hole holy home
    hope horn horse hot hour house how i ice idea if ill in into iron is it its joy just keep kept kill kind king
    knew knife know lady laid land last late law lay lead leaf learn least leave led left leg less let lie life
    light like line lip lips live long look lord lose loss lost lot loud love low luck mad made main make man many
    may me mean meat meet men mend might milk mind mine mist moon more most mouth move much mud must my name near
    need nest never new next nice night nine no noon nor nose not now of off oil old on once one only onto open or
    our ours out over own page pain paid part pass past path pay peace pink place play point poor port pull pure
    push put queen quit quite rain ran rage rat raw read real red rest rich ride right rise road rock rode roof room
    root rose rule run rust sad safe said salt same sand sang sat save saw say sea see seed seem seen sell send sent
    set seven shall shape she ship shop short shot show shut sick side sin sing sit six size sky sleep slow small
    snow so soft sold some son song soon sort soul sound sour speak spoke stand star stars start state stay still
    stone stood stop such sun sure sweet sword tail take talk tea teach tell ten test than that the their them then
    there these they thick thin thing think this those thou three throw thus tie till time to told too took top town
    tree trio true truth try turn two type under until up upon us use vain very voice wait wake walk wall want war
    warm warn was water way we web week well wend went were wet what when where which white who whole whom whose why
    wide will win wind wine wing wise wish with wolf woman won wood word work world worst would write wrong wrote
    yard year yes yet yo you young your yours zero cock cum cunt dick fuck nazi piss porn rape shit slut tit tits
    whore
]]):gmatch("%a+") do ENGLISH[w] = true end

-- Names of this world that a made word may hit: they take a player out of the galaxy.
local REAL = {}
for w in ([[
    aden algeria angola ankara arafat asia assad athens austria baku bali bandung basel basra beirut belarus berlin
    bern biden bogota bolivia bonn bosnia botswana brasil brazil brunei bulgaria burma burundi busan cairo canada
    canton castro caracas chad chile china congo corsica croatia cuba cyprus dakar dallas dakota damascus darfur
    delhi denver detroit dhaka doha dubai dublin duma ebola egypt eritrea estonia fidel fiji finland france gabon
    gambia gandhi gaza geneva genoa ghana goa grozny guinea haifa haiti hanoi harare havana hanover harris homs
    honda hussein india indiana indonesia iran iraq iraqi israel istanbul italia italy jakarta japan java jordan
    kabul kampala kansas karachi kazan kenya kiev korea kosovo kremlin kuwait kyoto laden lagos laos latvia lena
    lenin lebanon lhasa libya lima lisbon london luanda lusaka lyon macau madras madrid malawi malaya malaysia
    maldova mali malta manila mao maputo mecca medina merkel mexico miami milan minsk mogadishu moldova monaco
    mongolia montana morocco mosul moscow mumbai munich nagoya nairobi namibia naples nara nepal nevada nigeria
    nissan norway obama odesa odessa oman omsk osaka osama oslo ottawa pakistan panama paris persia peru poland
    porto prague pretoria putin qatar quebec rabat riga riyadh roma romania rome russia rwanda saddam sahara samara
    samoa sana santos saudi sapporo sarajevo senegal seoul serbia seville shanghai siberia sicily sinai singapore
    slovakia slovenia sofia somalia soweto spain sudan suzuki sweden syria taiwan taliban tallinn tampa tashkent
    tasmania tehran texas thailand tibet tijuana tirana togo tokyo toledo tonga toronto toyota tripoli trump tulsa
    tunis turin turkey tudor uganda ukraine uruguay utah valencia venezia venezuela verona vienna vietnam vilnius
    wales warsaw xanax yalta yemen zagreb zaire zambia zimbabwe zurich adam alan alex ali ana anders andrea anna
    anne anton aria ariel ben boris bruno carla carlo carmen clara dan daniel dara david diana dora elena eli elias
    elisa emil emma erik eva fatima gina greta hanna hans hassan helen hugo ian ibrahim igor ike ina inga ira irina
    iris isa ivan jan jana jon joseph josh juan julia julian kai kara karen karim karin karl kate ken kenji kim kira
    kurt lara lars laura lea leo leon lina linda lisa lola luca lucas lucy luis maria marina mario mark marta martin
    max maya mia mika mila mina mira miriam mona nadia nina noah nora ola olga oliver omar oscar otto paul pedro
    peter petra ralf rita robert roman rosa ruth sam samir sandra sara sergei simon sven tanya thomas tina tom tomas
    tony vera viktor vladimir yuri anal ass balls bra bum butt bummer fart gang hang hell lung hump kill lick loser
    moron nude panties pimp poo pus sex sexy shat sucker sucks tit tits vomit wang weed wank
]]):gmatch("%a+") do REAL[w] = true end

-- More English words, and first names and peoples of Earth, that a made word may hit.
for w in ([[
    aaron abel aching afghan african aim alain albert alexander alfred alice allan allen ally almost alter amber
    ambush amen american amish amy anderson andy angel angela anger angus animal annie ansel anthony anus apart apish
    apu arab arabian arcane archer arid armor armour arnold arthur ash ashen asian aural axis aztec babe bacon bagel
    bake baker bald ball ballet banana band bandit bang banker banner barbara barber bark barn barney baron barrel
    barry basil basin basket basque bastard batter beach bead beard beast beef belgian bench bender bengal bengali
    benjamin bernard beta beth betty bhang bike bill billy bind binder bingo bite blade blame bland blast bleed bless
    blob block bloom blur bob bobby bold bolero bomb bond bonded bonus boom boot border bore borer boring boss bottle
    bowl brad brag brain bran brand brandon brat breath brenda brent brett brian bride brigid brim brisk brit british
    broom broth bruce bucket buddy bullet bump bunch bung bunny burger burnt bush butter button cable cage cake caleb
    calvin camel camera cameron camp canal cancel candle candy cannon canoe canter cargo carol caroline carrot carry
    cart carter cartoon carve castle catherine cecil celia cellar cello celt cement center chain chair chalk champ
    chance chang change chant chap chapel charles charlie chart chase chaste chat cheap cheat check cheek cheese
    cherokee cherry chess chest chester chew chick chicken chill chime chimp chin chinese ching chip choir choke chong
    choose chop choral chord chore chose chosen chris christian chum chunk church cider cigar cindy circle circus
    claire clan clap class claude claw clay clerk clever click cliff clifford climb clint clip clive clone clown club
    clue coach coal coat coffee colin collar collie column comb comic condor cone connor cook cookie coral cord core
    cork corn corner corps corpse cossack cotton couch cough count couple cousin cover crab crack cradle craig cramp
    crane crash crate crazy cream creek creep creole crisp crop cross crowd crush crust crypt cube cult cupid curb
    cure curl curry curse curtain curtis curve cynthia cyrus czech dad daddy daisy damn damon damp dana dancer dandy
    danger danish danny daphne dare darin darren dash data date dating daughter dave dealer dean debbie debit decay
    decent deer defer delay demon denim denis dennis dental derek desert desk dessert deter detox devil diaper diary
    diego diesel diet dine diner dinner dirk disco dish disk ditch diva dive diver dizzy doctor dodge dollar dolly
    dolphin donald donkey donna donor donut dorian doris dorothy dose double doubt doug dough douglas dove dozen draft
    drag dragon drama drape dreg dress drift drill drip drool drug drum drunk duck duel dull dumber dummy dump duncan
    dung dustin dusty dutch duty dwarf dylan eager earl easter easy echo eddie edgar edith edward edwin egyptian
    eileen elaine elbow elder eleanor elect elite ella ellen elsa else emily emir empire empty enamel enema enemy
    engine english enter envy erase eric erika ernest error eskimo essay estate esther ethan ethel ethic ethos eugene
    evan evelyn evil exam exit fable fabric fade faint fairy faith fake false fame family famine famish fan fancy fang
    farmer fatal father faucet fault favor favour feast feather feces felix fence ferry fever fiber file filing
    filling filter final finger finish finn finnish fiona fishing fist flame flaming flash flask flea fleece flemish
    flesh fleshy flex flick fling flint flirt float flock flood floor flop flora florence flour flower fluid flush
    flute flux foam focus foil fold folk folly font foolish force forest forge forget fork fossil foul frame frances
    francis frank fraud freak fred french fresh fridge friend fries frog frost fruit fuel fume fungal fungi funky
    funny fury fuss fuzzy gabriel gadget gael gaelic gain gala gallon gamble gambler gaming ganja garage garbage
    garden gargle garlic gary gas gasp gather gaul gay gear geek gene genevan genie genital genius genre genus george
    gerald german ghost giant gift gilbert gin ginger gipsy giraffe glade gland glare glass glaze glen glenn global
    gloom gloria glory gloss glove glue goat goblin golf gong goon goose gordon gorilla gossip gown grab grace grade
    graham grain gram grand grant grape graph grass grave gravel gravy grease greed greek greet greg gregory grid
    grief grill grim grin grind grip groan groin groom grope gross group growl grub grumpy grunt guard guess guest
    guide guilt guitar gulf gully gulp guru gustav guts gutter guy gypsy habit hail hairy halo halt ham hamburger
    hammer hamster handle handy hanger hanging hanky happen harbor harbour harem harm harold harriet harry harsh
    harvey hash hashish hasten hatch hater haunt haven hawaiian hazard hazel healer heap heather heaven heavy hebrew
    hedge heel heinz heir helena hello helmet henry herb herbert herd herman hero heron hike hiker hilly hindi hindu
    hinge hippo hobby hockey holiday hollow holly homeless homer honest honey honor honour hook hooker hopi hopper
    hormone horny horror hose hotel hover howard howl hubert huge hula human humane humid humor humour hun hunch hung
    hunger hungry hunk hunt hunter hurdle hurry hurt hush husk hutu hymen hymn icon idiot idle idol igloo image imp
    inca inch indian infant ingrid injure insane insect inside invite irani irate irene irish irony isaac isabel islam
    island italian itch item ivory ivy jack jacket jacob jade jail jain jake jakob jam jamal james jane janet janine
    japanese jar jargon jason jasper javier jazz jealous jean jeans jeff jeffrey jelly jennifer jenny jeremy jerk
    jerome jerry jersey jessica jet jew jewel jewish jill jim jimmy jingle joan joanna job joe joel johan john johnny
    joke joker jolly jonas jonathan jorge jose josephine joshua joyce juanita judith judy jug juice julie jumbo jump
    june jungle junior junk jury kaffir kafir kansan kapo kareem kashmir kathleen katie kazak kazakh kebab keith kelly
    kennel kenneth kettle kevin kidney kike kilo kimono kinky kiss kissing kitchen kite kitten kiwi klaus knee kneel
    knight knit knob knock knot koala koran korana korean kraut kurd kurdish label labor labour ladder lagoon lake
    lakota lamb lame lamp lance lane language lantern lap lapel large larry larva laser lash later latex latin latino
    latter laugh launch lauren laurence lava lavish lawn lawrence lawyer lazy leader league leak lean leap leash
    leather legal legend leif leila lemon lend lens leonard leper leroy lesbian leslie lesser lesson lethal letter
    level lever levi lewis liam liar liber lice license lilian lily limb lime limit limp linen liner linger lint linus
    lion liquid liquor liter litter liver lizard loan lobby lobe lobster local lock locus lodge log logan logic logo
    lonely loose loren lorenzo lotion lotus louis louise lover lower loyal lumber lunar lunatic lunch lunge lurk lush
    lust luther lydia lynn lyric machine madam madder madeline maggie magic magma maid major maker making malcolm male
    mall malt mama mammal mandy mane mango mania manic manner manor mantle manual manuel maori maple marble marc
    marcel marcos margaret marian marie marilyn marine marion marker market marsh marvel marvin mary masai mask mason
    mass master match mating matter matthew mattress maurice maxim mayan meal melanie melissa melon melvin member
    menace mental menu mercy merit merry mesh mess message messy metal meter method michael michelle midget miguel
    mike mild mildred mile mill milo milton mime mince miner mingle mini minion minor mint minus misery miss mister
    mitchell mite mitten mixer moan mob model modem modern mohammed moist molar mold mole molly moment monday money
    mongol monica monk monkey monster month mood moor moose moral morgan mormon mortal moses moslem motel moth mother
    motion motor mount mourn mucus mug mule mum mumble mummy munch mural murder murmur murray muscle muse museum mush
    music musket muslim mustard mute mutter mutton muzzle mystic nancy nanny naomi nap napkin nasal nasty natalie
    natasha nathan nation native nature navajo naval navy neal neat nectar needle needy negro neil neither nelson
    nepali nephew nerd nerve nether neutral nicholas nick nicole nigel nipple nobody nodder noise nomad noodle normal
    norman norse nosy notch nothing notice noun novel nozzle nudity nun nurse nut nylon ocean odor offer office oily
    olive omen onion opera option oral orange orbit orchid order organ orgasm orgy orphan other otis otter oven owen
    owl owner oxen oyster paddle padre pager paint palace pale palm pamela panda pane panel panic pansy panther pants
    papa papal paper parade pardon parent parish park parrot parsley party pasta paste pastel pasty patch patent
    pathos patient patricia patrick patrol patron paula pauline paver payer pearl pecker pedal peel peg peggy pellet
    pelvis penal pencil pension people pepper percy perish perm perry persian person pest pester petal petty phantom
    phase phil philip phillip phoebe phone photo piano pickle picnic pier piety pig pigeon pile pill pillar pillow
    pilot pimping pimple pinch pine ping pint pipe piper pirate pistol piston pitch pity pivot pixel pizza plague
    plaid planet plank plant plaque plastic plate player plaza plea plenty plot plug plum plump plunge plus pocket
    poem poet poison poker polar pole police polish polite pollen polo pond pony ponytail pool pop pope poppy porch
    pork portal porter pose posh post poster pot potato potion potter pouch pound powder power prank prawn pray preach
    prefer pregnant press pretty prick priest prime prince print prior prison private prize probe problem profit
    promise prompt proof prophet prose proud prove proven prune prussian psycho pub pubic puddle puff puke pulley pulp
    pulse puma pump pumpkin punch punish punjab punk pupil puppet puppy purple purse quack quake quaker quarrel
    quarter quest quick quill quilt quiz quota quran rabbi rabbit racer rachel racing racist racket radar radio radish
    radium raft rail raise rally ralph ramp ranch randall randolph random randy ranger rank ransom rapid rapist rash
    rate rather ratio rattle raven ravish raymond razor reach react ready realm rear rebecca rebel recall recipe
    rector refer regard reginald regret reign relax relay relic remote remove render rene renee rent repair repel
    reply report rescue retail retire return revel revolt reward rex rhonda rhyme rib ribbon rice richard rick ricky
    rider rifle rigid rinse riot ripen ripper risk rite rival river roach roast robber robbie robe roberta robin robot
    rocket rodney roger roland roller romance romani ronald ronnie rookie rope rosie roster rot rotary rotor rotten
    rough round rover roxana roy royal rubber rubbish ruby rude rugged ruin ruler rumble rumor rumour runner rural
    rush russell russian rusty ruthless ryan saber sabre sack sadder saddle sage sail saint salad salami sale sally
    salman salmon salon saloon salute samantha samoan sample samuel sandal sandwich sandy sane sarah sasha satan satin
    sauce saul sauna sausage saver savior savor savory saxon scale scandal scar scare scarf scene scent scheme school
    scoop scope score scot scott scottish scout scrap scream screen screw script scroll scrub seal sean search season
    seat sebastian second secret sector secure seller semite senate senile senior sense sequel serb serial series
    serpent serum servant server sesame seth sever severe sewer shack shade shadow shady shaft shake shaken shaker
    shaky shale shallow sham shaman shame shampoo shane shannon shanty share shark sharon sharp shaun shave shaven
    shawn sheep sheet sheila shelf shell shelter shepherd sheriff sherman shield shift shiite shin shine shiny shirley
    shirt shiver shock shoe shore shoulder shout shove shovel shower shred shriek shrimp shrine shrub shudder shutter
    shy siberian sibling sickle sidney siege sigh sign signal sikh silas silence silk silly silver similar simple
    since singer single sinner sioux siren sister siter skate skeleton skill skin skinny skirt skull skunk slam slang
    slap slate slav slave slavic slayer sleek sleeve slender slice slide slim slime slip slope slot sloth slovak slug
    slum slump smack smart smash smell smelly smile smoke smooth snack snail snake snap sneak sneeze sniff snob snore
    snout soap soccer social sock soda sofa solar solemn solid solo solve somali sonar sonic sophia sophie sorrow
    sorry spam spanish spank spare spark sparrow spartan spasm speech speed spell spend sperm spice spider spike spin
    spine spiral spirit spit spleen splendid split spoil sponge spoon sport spot spray spring sprout spud spur spy
    squad squash squeak squid squirrel stable stack staff stage stain stair stake stale stalk stall stamp standard
    stanley staple starch stare starve static statue steady steak steal steam steel steep stella stem step stephen
    stereo stern steve steven steward stick stiff sting stink stinker stitch stock stomach stool storage store stork
    storm story stove stranger straw stray stream stress strike string strip stripper stroke strong stuart student
    studio stuff stump stun stupid sturdy style submit suffer sugar suit suite sultan summer sumo sunday sunken sunni
    supper supreme surf surgeon surrender susan suspect suzan swallow swamp swan swarm swear sweat sweater swede
    swedish sweep swell swim swing swiss switch sylvia symbol syrian syringe syrup system table taboo tackle tactic
    taino talent talker tamara tame tamil tampon tank tanker tape taper target tart taste tasty tatar tattoo taunt
    tavern tax taxi teacher tease ted teen telling temper temple tempo tenant tender tendon tenet tennis tenor tense
    tent teresa terror terry tester testis texan thai thane thank theater theft theme theodore theory theresa thesis
    thief thigh thinker thinner third thirst thirty thong thorn thread threat thrill throat throne thrush thud thug
    thumb thunder thyme tibetan ticket tickle tide tiffany tiger tile tilt tim timber timer times timid timing timothy
    tin tiny tire tired tissue titan title titty toad toast tobacco tobias toby today todd toddler toe toffee toilet
    token tomato tomb ton tone tongan tongue tonic tonsil tool tooth topic torah torch torment torn tornado torpedo
    torso torture toss total totem touch tough towel tower toxic toy tractor tracy trade trader traffic trail trailer
    train traitor tramp trance trap trash travel tray tread treason treasure treat trench trend trevor trial tribal
    tribe trick trigger trim trip triple troll trooper trophy tropical trot trouble trouser troy truck trumpet trunk
    trust tuba tube tulip tummy tumor tumour tuna tune tunnel turban turbine turbo turk turkish turtle tutor tutsi
    twelve twenty twin twist tycoon tyler tyrant udder ugly ulcer ulster ultra uncle undo union unit unite unity
    unless unlucky unto upper upset urban urdu urge urine ursula useful user usual uterus utter uzbek vacant vagina
    vague valerie valid valley valor value valve vampire vandal vanessa vanilla vanish vanity vapor vapour vase vast
    vault vector veil vein velvet vendor venom venue verbal vernon veronica verse vessel vest veteran veto victim
    victor video viking villa village villain vincent vine violet violin viper viral virgin virginia virtue virus
    vision visit visitor vital vitamin vivian vocal vodka volcano volley vomiting vote voter vowel voyage vulgar
    vulture vulva wafer wage wagon waist waiter wallace walter waltz wanda wander warden warren warrior wasp waste
    watch watt waver wax weak wealth weapon wedding wedge weird welcome welder welsh wendy wesley western whale wheat
    wheel while whine whip whisky whisper whistle widow width wiener wife wiggle wild wilhelm william willing willow
    willy wilson wimp window winner winter wipe wire wisdom witch within witness wizard wobble wonder wooden wool worm
    worry wound wrap wreck wrestle wrist xavier yankee yell yellow yiddish yoga yogurt yolk younger yvonne zach zebra
    zipper zombie zone zoo zulu zuni
]]):gmatch("%a+") do REAL[w] = true end

-- Pieces no name may hold, whatever stands around them.
local RUDE = { "fuck", "shit", "cunt", "nigg", "fag", "rape", "porn", "slut", "whor", "anus", "penis", "dick", "cock",
    "nazi", "hitler", "stalin", "jesus", "allah", "isis", "hamas", "kkk", "titt", "puss", "semen", "vagin", "turd",
    "poop", "piss", "nil", "null", "bitch", "arse", "boob", "crap", "sperm", "retar", "negr", "jihad",
    "pedo", "thing", "bum", "homo", "sex", "arab", "vulv", "puke", "tush", "chink", "gook", "kike", "fuk", "vomit",
    "snot", "poo" }

---What a made word must not be: a common English word, rude, a name of this world, or hard to say.
local Unfit = {}

---Whether a word is a name of this world's, or one that makes people laugh.
---@param word string Lower case
---@return boolean
function Unfit.isKnown(word) return REAL[word] == true end

---Whether `word` is one of the common English words (any case).
---@param word string
---@return boolean
function Unfit.isEnglish(word) return ENGLISH[word:lower()] == true end

---@param word string Lower case
---@return boolean
function Unfit.isRude(word)
    for _, piece in ipairs(RUDE) do
        if word:find(piece, 1, true) then return true end
    end
    return false
end

---Whether a word is hard to say: three vowels or four consonants running, a sound said twice ("Thouthou"), a
---doubled i, u or y, an i beside a y, or one consonant in three places.
---@param word string Lower case
---@return boolean
function Unfit.isHard(word)
    return word:find("[aeiou][aeiou][aeiou]") ~= nil or word:find("[^aeiouy][^aeiouy][^aeiouy][^aeiouy]") ~= nil
        or word:find("(%a%a+)%1") ~= nil or word:find("([iuy])%1") ~= nil or word:find("yi", 1, true) ~= nil
        or word:find("iy", 1, true) ~= nil or word:find("([^aeiouy]).*%1.*%1") ~= nil
end

return Unfit
