"""Which model each item is, and with what: read from res/data/items.toml and
modules.toml. Named items first; equipment by what it does (its weapon or tool,
its main stat, its ability), coloured by its gear line; the rest by group."""
import re
import zlib
import models as M

# ------------------------------------------------------------------ by name

C = M.c
ORE = {
    # matrix, crystal colour, habit, metallic, glow
    'Desoxene': ((0.05, 0.06, 0.05), (0.25, 0.45, 0.2), 'prism', 0.1, None),
    'Siderite': ((0.05, 0.045, 0.04), (0.36, 0.2, 0.08), 'rhomb', 0.6, None),
    'Pyrite': ((0.06, 0.055, 0.05), (0.8, 0.65, 0.28), 'cube', 1.0, None),
    'Bauxite': ((0.22, 0.09, 0.04), (0.5, 0.25, 0.12), 'nugget', 0.0, None),
    'Beronite': ((0.04, 0.05, 0.07), (0.2, 0.35, 0.65), 'prism', 0.3, None),
    'Moralite': ((0.05, 0.04, 0.05), (0.45, 0.2, 0.5), 'rhomb', 0.3, None),
    'Chondrite': ((0.12, 0.11, 0.1), (0.35, 0.33, 0.3), 'nugget', 0.5, None),
    'Iridite': ((0.04, 0.04, 0.05), (0.75, 0.78, 0.82), 'nugget', 1.0, None),
    'Cobaltite': ((0.05, 0.05, 0.06), (0.35, 0.4, 0.75), 'cube', 0.8, None),
    'Titanite': ((0.06, 0.05, 0.04), (0.55, 0.45, 0.2), 'rhomb', 0.4, None),
    'Wolframite': ((0.045, 0.04, 0.04), (0.16, 0.12, 0.1), 'prism', 1.0, None),
    'Neodymite': ((0.05, 0.045, 0.05), (0.55, 0.45, 0.6), 'prism', 0.5, None),
}
CONTAINED = {
    'Proton Condensate': dict(core=(2.4, 0.6, 0.3)),
    'Neutron Flux': dict(core=(0.5, 1.2, 2.6)),
    'Degenerate Matter': dict(core=(1.2, 0.4, 2.4), dark=True),
    'Xenon Gas': dict(core=(0.5, 0.9, 2.6), swirl=3.0),
    'Fullerene Vapor': dict(core=(2.2, 1.3, 0.3), swirl=3.0),
    'Higgs Condensate': dict(core=(1.8, 1.8, 2.2)),
    'Helium-3': dict(core=(2.0, 1.7, 1.0), swirl=3.0),
}
METALS = {
    # colour, roughness, shape
    'Iron': ((0.42, 0.42, 0.44), 0.35, 'trapezoid'),
    'Copper': ((0.95, 0.55, 0.36), 0.2, 'trapezoid'),
    'Aluminum': ((0.88, 0.89, 0.92), 0.25, 'trapezoid'),
    'Silver': ((0.96, 0.95, 0.93), 0.12, 'trapezoid'),
    'Gold': ((1.0, 0.76, 0.33), 0.12, 'trapezoid'),
    'Platinum': ((0.82, 0.8, 0.76), 0.14, 'trapezoid'),
    'Steel': ((0.6, 0.62, 0.65), 0.28, 'block'),
    'Micronite': ((0.55, 0.6, 0.7), 0.18, 'bar'),
    'Thorium': ((0.45, 0.47, 0.42), 0.3, 'block'),
    'Iridium': ((0.85, 0.86, 0.9), 0.15, 'bar'),
    'Beryllium': ((0.62, 0.66, 0.62), 0.3, 'bar'),
    'Carbon-Titanium Alloy': ((0.56, 0.57, 0.6), 0.24, 'trapezoid'),
}

NAMED = {
    'Credit': ('coin', {}),
    'Volatile Circuit': ('board', {}),
    'Encrypted Field Array': ('shard', dict(col=(0.02, 0.04, 0.06), glyph=(0.3, 1.4, 2.4), tall=0.8)),
    'Quantum Entangler': ('entangler', {}),
    'Encrypted Flight Record': ('blackbox', {}),
    'Overcharged Core Fragment': ('fragment', {}),
    'Diamond': ('gem', {}),
    'Resonant Quartz': ('cluster', dict(tint=(1.05, 0.6, 0.85))),
    'Cryonite': ('cluster', dict(tint=(0.55, 0.85, 1.1), base=(0.2, 0.25, 0.3))),
    'Lumen Spore': ('spore', {}),
    'Stillwater': ('cluster', dict(tint=(0.35, 0.62, 1.0), base=(0.1, 0.14, 0.2), n=3)),
    'Raw Remnant': ('shard', dict(col=(0.05, 0.02, 0.06), glyph=(2.2, 0.35, 0.9), tall=0.9)),
    'Refined Remnant': ('shard', dict(col=(0.35, 0.33, 0.38), glyph=(1.6, 1.1, 2.4), tall=0.7)),
    'Cut Remnant': ('barrel', dict(col=(0.12, 0.1, 0.12), band=(0.45, 0.1, 0.2), drip=(2.2, 0.35, 0.9))),
    'Silicon': ('wafer', {}),
    'Glassiron': ('ingots', dict(col=(0.25, 0.4, 0.42), rough=0.05, metal_=0.6, shape='block')),
    'Polymer Composite': ('sheets', dict(col=(0.85, 0.86, 0.82), edge=(0.2, 0.55, 0.85))),
    'Carbon': ('chunks', dict(col=(0.06, 0.06, 0.065), metal_=0.4, rough=0.3)),
    'Lithium': ('ingots', dict(col=(0.75, 0.76, 0.74), rough=0.45, shape='block', grain=0.3)),
    'Boron': ('chunks', dict(col=(0.22, 0.2, 0.18), metal_=0.6, rough=0.25)),
    'Hydrocarbons': ('barrel', dict(col=(0.08, 0.08, 0.09), band=(0.85, 0.6, 0.1))),
    'Fullerene Nanoweave': ('roll', {}),
    'Quantum Core Lattice': ('lattice', {}),
    'Hydrogen': ('tank', dict(band=(0.05, 0.25, 0.75))),
    'Helium': ('tank', dict(band=(0.75, 0.55, 0.1))),
    'Nitrogen': ('tank', dict(band=(0.12, 0.12, 0.13), body=(0.4, 0.42, 0.45))),
    'Oxygen': ('tank', dict(band=(0.85, 0.85, 0.88), body=(0.05, 0.2, 0.55))),
    'Biomass': ('organic', {}),
    'Ice': ('cluster', dict(tint=(0.82, 0.93, 1.05), base=(0.35, 0.38, 0.42), n=4)),
    'Water': ('barrel', dict(col=(0.1, 0.3, 0.7), band=(0.85, 0.88, 0.9))),
    'Energy Cell': ('cell', {}),
    'Capacitor Cell': ('cell', dict(core=(0.3, 0.9, 2.2), sleeve=(0.75, 0.88, 1.0))),
    'Radioactive Isotopes': ('cell', dict(core=(0.4, 2.0, 0.3), caps=(0.25, 0.26, 0.24), sleeve=(0.8, 1.0, 0.75), slim=0.8)),
    'Cryo-Propellant': ('tank', dict(band=(0.3, 0.75, 0.95), frost=True)),
    'Superconductor Coil': ('coil', {}),
    'Optics Matrix': ('computer', dict(lamp=(0.5, 1.4, 2.6), lens=True)),
    'Plasma Injector': ('thruster', dict(flame=(1.4, 0.5, 2.6))),
    'Guidance Chip': ('board', dict(pcb=(0.04, 0.2, 0.08), die=(0.4, 2.2, 0.8))),
    'Reinforced Bulkhead': ('plates', dict(hexes=False, n=2)),
    'Exotic Stabilizer': ('reactor', dict(core=(1.6, 0.4, 2.4))),
    'Structural Hull Frame': ('truss', {}),
    'Sublight Thruster Assembly': ('thruster', dict(nozzles=3)),
    'Fusion Reactor Core': ('reactor', {}),
    'Avionics & Sensor Suite': ('computer', dict(lamp=(0.4, 2.2, 0.9))),
    'Armored Keel Section': ('keel', {}),
    'Shield Emitter Matrix': ('shield', {}),
    'Modular Cargo Bay': ('crate', dict(col=(0.55, 0.57, 0.6), stripe=(0.85, 0.55, 0.1))),
    'Capital Drive Core': ('drive', {}),
    'Waste': ('barrel', dict(col=(0.3, 0.3, 0.27), band=(0.5, 0.45, 0.3))),
    'Radioactive Waste': ('barrel', dict(col=(0.85, 0.7, 0.1), band=(0.1, 0.1, 0.1), drip=(0.4, 2.0, 0.3))),
    'Anodised Sludge': ('barrel', dict(col=(0.2, 0.35, 0.3), band=(0.6, 0.2, 0.55), drip=(0.9, 0.3, 1.6))),
    'Hull Scrap': ('scrap', {}),
    'Salvaged Electronics': ('board', dict(pcb=(0.06, 0.18, 0.08), die=(0.6, 0.6, 0.3), broken=True)),
    'Sealed Cargo': ('crate', dict(col=(0.12, 0.3, 0.55), stripe=(0.9, 0.9, 0.9), light=(0.4, 1.8, 0.6))),
    'Combat Stims': ('vials', {}),
    'Unlicensed Arms': ('crate', dict(col=(0.12, 0.13, 0.12), stripe=(0.7, 0.1, 0.08), size=(0.75, 0.25, 0.35))),
    'Xeno Relics': ('shard', {}),
    'Starbase Fabricator': ('station', {}),
    'Refinery Outpost Kit': ('kit', dict(tower='refinery')),
    'Manufacturing Outpost Kit': ('kit', dict(col=(0.2, 0.45, 0.6), tower='factory', lamp=(0.4, 1.4, 2.4))),
    'Assault Drone': ('drone', {}),
    'Planetary Lance': ('lance', dict(scale=1.0)),
    # equipment with no fitting of its own (station and turret gear)
    'Ember Battery': ('turret', dict(barrels=4, length=0.5, bore=0.05, beam=(0.4, 1.6, 2.6), heavy=True)),
    'Hornet Battery': ('pod', dict(rows=3, cols=3)),
    'Familiar Core': ('reactor', dict(core=(0.4, 2.2, 1.2), ring=False)),
    'Lunar Lance': ('lance', dict(beam=(0.5, 1.6, 2.6), body=(0.45, 0.47, 0.5), stripe=(0.1, 0.5, 0.85), scale=0.9)),
}
for k, (m, ccol, h, mt, e) in ORE.items():
    NAMED[k] = ('ore', dict(matrix=m, crystal_col=ccol, habit=h, metal_=mt, emit=e))
for k, kw in CONTAINED.items():
    NAMED[k] = ('containment', kw)
for k, (col, r, shape) in METALS.items():
    NAMED[k] = ('ingots', dict(col=col, rough=r, shape=shape))

# ------------------------------------------------------------------ hulls

HULLS = {
    # length, width, engines, wings, colour, accent
    'Imp': (0.6, 0.8, 1, 0.6, (0.5, 0.52, 0.55), (0.85, 0.3, 0.05)),
    'Harpy': (0.7, 0.8, 2, 0.9, (0.45, 0.42, 0.4), (0.7, 0.1, 0.1)),
    'Scarab': (0.65, 1.1, 2, 0.0, (0.35, 0.3, 0.22), (0.8, 0.6, 0.1)),
    'Griffin': (0.8, 0.9, 2, 0.7, (0.55, 0.56, 0.6), (0.1, 0.4, 0.8)),
    'Manticore': (0.85, 1.0, 3, 0.5, (0.32, 0.3, 0.3), (0.85, 0.2, 0.05)),
    'Sphinx': (0.85, 0.9, 2, 0.4, (0.75, 0.68, 0.5), (0.15, 0.35, 0.6)),
    'Wraith': (0.9, 0.7, 2, 1.0, (0.08, 0.08, 0.1), (0.5, 0.2, 0.8)),
    'Phoenix': (0.9, 0.85, 3, 0.9, (0.7, 0.3, 0.1), (0.95, 0.75, 0.2)),
    'Basilisk': (0.95, 1.0, 2, 0.3, (0.2, 0.32, 0.22), (0.85, 0.75, 0.2)),
    'Minotaur': (0.95, 1.2, 3, 0.2, (0.4, 0.35, 0.3), (0.8, 0.2, 0.1)),
    'Hydra': (1.0, 1.1, 3, 0.4, (0.42, 0.44, 0.47), (0.2, 0.7, 0.5)),
    'Behemoth': (1.0, 1.35, 4, 0.0, (0.35, 0.36, 0.38), (0.9, 0.6, 0.1)),
    'Titan': (1.05, 1.3, 4, 0.2, (0.55, 0.56, 0.58), (0.2, 0.4, 0.8)),
    'Leviathan': (1.1, 1.25, 4, 0.3, (0.3, 0.33, 0.38), (0.1, 0.6, 0.8)),
    'Bakunawa': (1.1, 1.1, 3, 0.5, (0.25, 0.3, 0.38), (0.4, 0.8, 0.9)),
    'Jormungandr': (1.15, 1.2, 4, 0.3, (0.42, 0.44, 0.47), (0.75, 0.25, 0.08)),
}

# ------------------------------------------------------------------ equipment

WEAPON_BEAMS = {
    'laser': (2.4, 0.4, 0.3), 'green': (0.4, 2.4, 0.5), 'blue': (0.4, 0.9, 2.6), 'violet': (1.6, 0.4, 2.6),
    'bolt': (2.4, 1.6, 0.5), 'plasma': (0.4, 1.6, 2.6), 'rail': (0.6, 1.4, 2.6), 'flak': (2.4, 1.2, 0.3),
}
LINES = ('bulwark', 'lance', 'vanguard', 'reaver', 'shade', 'corsair', 'sovereign')


def line_of(name, mod):
    if mod.get('line'):
        return mod['line']
    if mod.get('blackMarket'):
        return 'blackmarket'
    first = name.split()[0].lower()
    return first if first in LINES else None


def equipment(name, mod):
    line = line_of(name, mod)
    mk2 = bool(re.search(r'Mk II\b', name)) or bool(mod.get('prize'))
    base = dict(line=line, mk2=mk2)
    if mod['slot'] == 'weapon':
        tool = mod.get('tool')
        kind = tool.get('kind') if isinstance(tool, dict) else tool
        if kind == 'mining':
            return 'lance', dict(beam=(2.4, 1.0, 0.3), coils=M.COPPER, body=(0.75, 0.5, 0.1), stripe=(0.1, 0.1, 0.1), scale=0.85)
        if kind == 'salvage':
            return 'tractor', base
        if kind == 'scoop':
            return 'scoop', base
        if kind == 'collector':
            return 'collector', base
        w = (mod.get('weapon') or '').lower()
        size = mod.get('size', 'M')
        if 'missile' in w or 'torpedo' in w:
            big = 'torpedo' in w
            return 'pod', dict(base, rows=1 if big else 2, cols=2 if big else 3, big=big)
        if 'rail' in w:
            return 'rail', dict(base, beam=WEAPON_BEAMS['rail'], length=1.05 if size == 'L' else 0.85)
        if 'flak' in w:
            return 'turret', dict(base, barrels=2, length=0.45, bore=0.06, beam=WEAPON_BEAMS['flak'], flak=True)
        if 'plasma' in w or 'pulse' in w:
            return 'turret', dict(base, barrels=3, length=0.55, bore=0.05, beam=WEAPON_BEAMS['plasma'])
        if 'capital' in w:
            return 'turret', dict(base, barrels=1, length=0.95, bore=0.1, beam=WEAPON_BEAMS['violet'], heavy=True)
        beam = WEAPON_BEAMS['bolt'] if 'bolt' in w else WEAPON_BEAMS['laser']
        if line in ('bulwark',):
            beam = WEAPON_BEAMS['blue']
        if line in ('corsair',):
            beam = WEAPON_BEAMS['green']
        if line == 'sovereign':
            beam = (2.4, 1.9, 0.8)
        return 'turret', dict(base, barrels=2 if 'beam' in w else 1, length=0.7, bore=0.06, beam=beam)
    eff = mod.get('effects', {})
    keys = list(eff.get('add', {}).keys()) + list(eff.get('scale', {}).keys())
    ab = (mod.get('ability') or {}).get('key')
    first = keys[0] if keys else None
    lname = name.lower()
    if ab == 'afterburner':
        return 'thruster', dict(base, flame=(2.6, 0.9, 0.25), nozzles=1)
    if ab == 'chaff':
        return 'pod', dict(base, rows=2, cols=2, tip=(0.75, 0.75, 0.8))
    if ab == 'repairPulse':
        return 'shield', dict(base, field=(0.4, 2.2, 0.8), projector=True)
    if ab == 'shieldBoost':
        return 'shield', dict(base, field=(0.5, 1.4, 2.6), projector=True)
    if ab == 'surveyScan':
        return 'dish', dict(base, lamp=(2.2, 1.4, 0.3))
    if 'core' in lname and first in ('shieldRegen', 'maxHealth'):
        return 'reactor', dict(core=(0.4, 1.2, 2.4) if line != 'sovereign' else (2.2, 1.6, 0.6))
    if first in ('jumpRange', 'warpSpool') or 'warp' in lname or 'spool' in lname:
        if 'coil' in lname:
            return 'coil', dict(wire=(0.55, 0.75, 0.95) if mk2 else M.COPPER)
        return 'drive', dict(core=(1.3, 0.5, 2.6) if first == 'jumpRange' else (0.4, 0.9, 2.6))
    if first in ('thrust', 'turn'):
        return 'thruster', dict(base, flame=(2.4, 1.1, 0.35) if line != 'shade' else (1.2, 0.4, 2.4),
                                nozzles=3 if ('manifold' in lname or 'vectoring' in lname) else 1)
    if first in ('maxShield', 'shieldRegen', 'shieldResist'):
        return 'shield', dict(base)
    if first in ('armor', 'maxHealth'):
        if 'frame' in lname:
            return 'truss', dict(col=(0.75, 0.77, 0.8))
        hexes = line not in ('reaver', 'sovereign')
        return 'plates', dict(col=M.LINE_SCHEMES.get(line, M.LINE_SCHEMES[None])[0], accent=M.GOLD if mk2 else M.LINE_SCHEMES.get(line, M.LINE_SCHEMES[None])[1], hexes=hexes)
    if first in ('cargoMass', 'hiddenCargo'):
        if 'frame' in lname or 'rack' in lname:
            return 'truss', dict(col=(0.6, 0.62, 0.66), accent=(0.85, 0.55, 0.1))
        body = M.LINE_SCHEMES.get(line, M.LINE_SCHEMES[None])[0]
        return 'crate', dict(col=body, stripe=M.GOLD if mk2 else (0.85, 0.55, 0.1) if line is None else M.LINE_SCHEMES[line][1],
                             size=(0.6, 0.35, 0.4), light=(1.6, 0.3, 0.2) if first == 'hiddenCargo' else None)
    if first in ('scanRange', 'signatureRange', 'signatureAccuracy'):
        if 'eye' in lname or 'optic' in lname:
            return 'computer', dict(base, lens=True, lamp=(2.2, 1.2, 0.4))
        return 'dish', dict(base, array='array' in lname or 'sniffer' in lname or 'hunter' in lname)
    if first == 'marketReach':
        return 'antenna', dict(base)
    if first in ('weaponDamage', 'weaponTracking', 'weaponRange'):
        if 'optic' in lname or 'painter' in lname:
            return 'computer', dict(base, lens=True, lamp=(2.4, 0.4, 0.3))
        if 'gyro' in lname:
            return 'reactor', dict(core=(2.2, 1.0, 0.3), ring=True)
        return 'computer', dict(base, lamp=(2.4, 0.6, 0.3))
    if first == 'miningRate':
        return 'computer', dict(base, lamp=(2.4, 1.2, 0.3))
    return 'computer', dict(base)


def seed_of(name):
    return zlib.crc32(name.encode()) & 0xffff


def assign(item, mod):
    """(model name, keyword arguments) for an item."""
    name = item['name']
    if name in NAMED:
        model, kw = NAMED[name]
        return model, dict(kw)
    if name.endswith(' Hull'):
        ln, wd, eng, wg, col, acc = HULLS.get(name[:-5], (0.9, 1.0, 2, 0.5, (0.42, 0.44, 0.47), (0.75, 0.25, 0.08)))
        return 'hull', dict(length=ln, width=wd, engines=eng, wings=wg, col=col, accent=acc)
    if mod is not None:
        return equipment(name, mod)
    group = item['group']
    if group in ('Raw Materials',):
        return 'ore', {}
    if group in ('Refined Materials',):
        return 'ingots', {}
    return 'crate', {}
