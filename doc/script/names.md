# Names

Everything with a name of its own gets it from a seed: star systems, clusters and worlds, realms, people, ships,
stations, newspapers. A name comes from a **people** (`Shared/History/NameCulture`), and one people's names sound like
one language: strange, but not thrown together.

```
the Eternal Mandate of Ylshese     the Langauz Horde     the Kingdom of Kelava
Miner Dakhukh's Errand             Courier Auldorn       Expedition Ship Galorn
Broken Threshold Refinery          Khaukhal Shipyard     New Leife Refinery
```

## Files

| File | What it holds |
|---|---|
| `Shared/History/NameCulture.lua` | a people: its tongue, voice and state; every name is made by one of its methods |
| `Shared/Names/Tongue.lua` | roots, endings, words, and the choice of the best sounding |
| `Shared/Names/Invent.lua` | the sounds of an invented tongue |
| `Shared/Names/Unfit.lua` | words no name may be |
| `Shared/Names/Alike.lua` | names easily taken for one another |
| `Shared/Names/NameRandom.lua` | the random numbers of one name |
| `Shared/Names/OldTongue.lua` | the tongues of older games |
| `Rulesets/Names/Tempers.lua` | how invented tongues sound |
| `Rulesets/Names/Tongues.lua` | the families that sound like some of Earth's |
| `Rulesets/Names/NameWords.lua` | the common words of ship, station and place names |
| `Rulesets/Names/StandardNames.lua` | shares, lengths, templates, the kinds of state and their words |

## A tongue

Six peoples of ten speak an **invented** tongue, one of four one that sounds like a family of Earth's, and the rest an
invented one with such a family's endings (`tongue`).

1. **Temper.** Harsh, gliding, humming, clicking, whispering, deep or glass. Listeners agree on how made-up names
   sound: stops, clusters and sounds of the throat as hard and threatening, open syllables with l, m, n and r as mild.
2. **Consonants** come from three places in the mouth and four manners of speaking, with every pair of them there is,
   as real languages have them (p, t, k with b, d, g). They are not picked one by one.
3. **Vowels** are a set that goes together. Most invented tongues keep to **harmony**: the vowels of a word are of the
   front of the mouth or of the back, whatever consonants lie between.
4. **Rare sounds**, one or two ("zg", "hl", "tl"), stand first among the onsets, so they are heard again and again.
   They make a tongue foreign and easy to know again.
5. **Pairs of consonants** rise towards the vowel at the start of a word ("br") and fall from it in the middle ("rk").
   A nasal goes only before a sound of its own place ("mb", "nd").

## A word

A word is a **root**, sometimes a syllable more, and an **ending** that belongs to places, given names or families.
The roots are a stock made once (`roots`): most words use one, so names share their parts. This, more than the sounds,
makes them one language's.

Several words are made for each one taken (`choices`). Each fault costs points (`faults`: broken harmony, many
clusters, a sound soon said again, length), and a word's chance falls off with its points, as in maximum entropy
grammars. A word that is English, rude, a name of Earth's, a plain human name or hard to say is never taken.

Of a galaxy's clusters about half are named in such branches of one old tongue (`clusterKin`), the others each in one
of their own, so far places sound far.

No two systems of a cluster and no two realms of a history are easily **taken for one another** (`Alike`): one letter
apart ("Tegu", "Temu"), or alike in their first five ("Ylethe", "Yletheini").

A people that comes of another changes an onset, a middle, an ending and some roots, and keeps its vowels: kin sound
related.

## Nods

A few names are nods to where the game comes from: Josh Parnell, who began Limit Theory, the mathematics of limits
(Cauchy, Zeno's Arrow, Epsilon Delta) and the methods generated worlds are made with (Perlin, Voronoi). They are
ordinary words of `NameWords` (`nodstar`, `nodsite`, `nodship`, `nodwar`) with small weights in the templates: about
two systems of a galaxy of 300 and one ship in a hundred. Living people are never made a person of the game, only a
place or a ship's name.

## Rules to keep

- **One draw.** A culture or a name takes one draw of the generator it is given and makes the rest from its own
  (`NameRandom`). So a change to the naming rules renames things and changes nothing else in a history.
- **Kinds.** `NameCulture.KindOfPolity` says which kind of state a word means (a Duchy is a kingdom, a Consortium a
  corporation). A new word needs no more than a line in `polities`; a new kind of state is a change to the game's rules.
- **Parts.** A realm is "the Varn Compact" or "the High Kingdom of Orsa". Take it apart with `NameCulture.parts`,
  never by its last word.
- **Pirates.** A pirate realm's polity is "Freehold" to the history, whatever it calls itself.

## Older games

A culture saved without a `tongue` goes on with `OldTongue`, word for word, and so do those that come of it. A
history without `naming` names peoples without a realm the same way. Systems, realms and people keep their saved
names; worlds of a galaxy saved without `worlds` keep their numbers. A realm's paper is its Herald.

`History/NameCultureTest` checks all this: thousands of words for faults, the one draw, the parts of realms' names,
a galaxy without a name given twice, and words of the older tongues.

## Sources

- Hayes and Wilson, *A Maximum Entropy Model of Phonotactics and Phonotactic Learning* (2008): points for faults;
  harmony seen on the vowels alone.
- Swain and Kumar, *A Modular Architecture for Typologically Controlled Lexicon Generation* (preprint): rating
  words gives better ones than only forbidding some.
- Cai and Martens, *Towards Procedural Generation of Constructed Languages for Games* (2023): skewed choice of sounds.
- O'Leary, *Generating naming languages*: a stock of word parts that come back.
- Elsen, *Some Proper Names are more Equal than Others* (2018), on names in 52 science fiction and fantasy novels: rare
  pairs of letters and full vowels sound foreign; plain human names fit such beings worst.
