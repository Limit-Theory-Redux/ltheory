-- Design: doc/script/news.md ("Whose paper it is")

---Words that lean. A: the paper belongs to the side that acts; B: to the side it happens to; N: to neither. The
---facts stay the same whichever is used.
---@type table<string, { A: string, B: string, N: string }>
return {
    takes = { A = "wins", B = "seizes", N = "takes" },
    taken = { A = "won", B = "seized", N = "taken" },
    took = { A = "won", B = "seized", N = "took" },
    declares = { A = "goes to war with", B = "attacks", N = "declares war on" },
    declared = { A = "gone to war with", B = "attacked", N = "declared war on" },
    drives = { A = "drives", B = "forces", N = "drives" },
    driven = { A = "driven", B = "forced", N = "driven" },
    breaks = { A = "wins independence from", B = "deserts", N = "breaks away from" },
    broken = { A = "won its independence from", B = "deserted", N = "broken away from" },
    rebels = { A = "founders", B = "rebels", N = "breakaway group" },
    grabs = { A = "takes charge of", B = "seizes power in", N = "seizes power in" },
}
