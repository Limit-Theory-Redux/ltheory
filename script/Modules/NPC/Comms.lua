local CommsData = require("Shared.Data.CommsData")
local Factions = require("Modules.NPC.Factions")
local Sfx = require("Shared.Audio.Sfx")
local Copy = require("Shared.Copy")
local Loaded = require("Shared.Helpers.Loaded")

--- Procedural comms and encounter narrative service.
---
--- Loads templates from `res/data/comms.toml` via `CommsData`, substitutes
--- live polity/entity tokens (`{callsign}`, `{faction}`, `{clan}`, `{system}`,
--- `{area}`, `{archetype}`, ...), enforces per-channel and per-sender
--- cooldowns, and emits prefixed `[COMMS]`, `[DISTRESS]`, and `[LOG]` lines
--- into `MessageLogPanel` with faction colors and optional throttled SFX.
---@class (exact) Comms
---@field reset fun()
---@field hash fun(seed: CommsSeed): integer
---@field pick fun(bucket: string[]|nil, seed: CommsSeed, fallback: string): string
---@field format fun(template: string, tokens?: table<string, string|number|boolean>|nil): string
---@field channelColor fun(faction: string|nil, channel: string): number[]
---@field voiceTag fun(faction: string|nil): string|nil
---@field detectShortage fun(game: Meridian|nil, systemId: integer, stationEntity?: Entity|nil): string|nil
---@field selectStationHail fun(game: Meridian|nil, dock: { faction?: string|nil, label?: string|nil, key?: string|nil, hideout?: boolean|nil, revealed?: boolean|nil, entity?: Entity|nil, position?: Position|NpcPoint|nil }): string, boolean, string|nil
---@field formatStationHail fun(game: Meridian|nil, dock: { faction?: string|nil, label?: string|nil, key?: string|nil, hideout?: boolean|nil, revealed?: boolean|nil, entity?: Entity|nil, position?: Position|NpcPoint|nil }, seed: CommsSeed): string, string, boolean, string|nil
---@field context fun(game: Meridian|nil, opts?: CommsContextOpts|nil): table<string, string>
---@field emit fun(game: Meridian|nil, channel: "comms"|"distress"|"log", text: string, opts?: CommsEmitOpts|nil): boolean
---@field bountyDossier fun(game: Meridian|nil, offer: { callsign: string, tier: integer, systemId: integer|nil, area: string|nil, nemesis: BountyNemesis|nil }): BountyDossier
---@field emitDistress fun(game: Meridian, victim: NpcRecord, _attacker?: Entity|nil): boolean
---@field emitResponderDispatch fun(game: Meridian, responder: NpcRecord, victim: NpcRecord): boolean
---@field emitBountyTaunt fun(game: Meridian, record: NpcRecord, contract: BountyContract, event: "engage"|"flee", gate?: JumpGatePlacement|nil): boolean
---@field emitHunterTaunt fun(game: Meridian|nil, hunter: NpcRecord, realmFaction: string): boolean
---@field emitSalvageLog fun(game: Meridian, site: SalvageSite, kind: "discover"|"cache", extraSeed?: CommsSeed): boolean
---@field contractBriefing fun(game: Meridian|nil, contract: Contract): string
---@field emitContractEvent fun(game: Meridian|nil, contract: Contract|nil, event: "accept"|"complete"|"fail", opts?: CommsEmitOpts|nil): boolean
---@field emitEscortComms fun(game: Meridian|nil, contract: Contract|nil, event: "departure"|"waiting"|"wave_start"|"wave_boss_taunt"|"wave_clear"|"arrived"|"lost", opts?: { wave?: integer, totalWaves?: integer, boss?: NpcRecord|nil, position?: Position|NpcPoint|nil }|nil): boolean
local Comms = {}

---@class (exact) CommsEmitOpts
---@field faction string|nil faction id for color resolution
---@field color ColorLike|nil explicit color override
---@field senderKey string|nil per-sender cooldown key
---@field senderCooldown number|nil per-sender cooldown in sim seconds
---@field channelCooldown number|nil global per-channel cooldown override
---@field sfx string|nil procedural SFX cue name (e.g. "sonar_ping", "ui_confirm")
---@field sfxGain number|nil gain passed to Sfx.play
---@field sfxGap number|nil minimum gap passed to Sfx.play

---@class (exact) BountyDossier
---@field clanFaction string
---@field clanName string
---@field offense string
---@field tauntKey string
---@field nemesisRemark string|nil

local CHANNEL_PREFIX = {
    comms = "[COMMS]",
    distress = "[DISTRESS]",
    log = "[LOG]",
}

local CHANNEL_DEFAULT_COLOR = {
    comms = { 0.72, 0.88, 0.96 },
    distress = { 1.00, 0.56, 0.36 },
    log = { 0.38, 0.92, 0.86 },
}

local CHANNEL_MIN_GAP = {
    comms = 0.4,
    distress = 2.5,
    log = 0.0,
}

---@type table<string, number>
local lastByChannel = {}
---@type table<string, number>
local lastBySender = {}

--- Clear all cooldown trackers (e.g. on new game or system reload).
function Comms.reset()
    lastByChannel = {}
    lastBySender = {}
end

---@alias CommsSeed string|number|ffi.cdata*|nil

--- Deterministic non-negative integer hash from any string, number, or uint64
--- cdata seed (never calls math.floor on raw cdata).
---@param seed CommsSeed
---@return integer
function Comms.hash(seed)
    local s = tostring(seed or 0)
    local h = 2166136261
    for i = 1, #s do
        h = (h * 16777619 + string.byte(s, i)) % 2147483647
    end
    return h
end

--- Deterministically pick a template from `bucket` using `seed`, returning
--- `fallback` when the bucket is empty or missing.
---@param bucket string[]|nil
---@param seed CommsSeed
---@param fallback string
---@return string
function Comms.pick(bucket, seed, fallback)
    if type(bucket) ~= "table" or #bucket == 0 then
        return fallback
    end
    local idx = (Comms.hash(seed) % #bucket) + 1
    return bucket[idx] or fallback
end

--- Substitute `{token}` placeholders in `template` using `tokens`, normalizing
--- leading articles at token boundaries. Unknown tokens fall back to a safe
--- readable string rather than raw braces.
---@param template string
---@param tokens table<string, string|number|boolean>|nil
---@return string
function Comms.format(template, tokens)
    return Copy.formatTokens(template, tokens, "unknown")
end

--- Lift dark faction colors slightly so radio text stays legible over space.
---@param faction string|nil
---@param channel string
---@return number[]
function Comms.channelColor(faction, channel)
    if faction and faction ~= "" then
        local r, g, b = Factions.color(faction)
        local lum = 0.3 * r + 0.59 * g + 0.11 * b
        if lum < 0.45 then
            local k = (0.45 - lum) / 0.45 * 0.55
            return { r + (1 - r) * k, g + (1 - g) * k, b + (1 - b) * k }
        end
        return { r, g, b }
    end
    return CHANNEL_DEFAULT_COLOR[channel] or CHANNEL_DEFAULT_COLOR.comms
end

---@class (exact) CommsContextOpts
---@field systemId? integer
---@field system? string
---@field clanFaction? string
---@field clanName? string
---@field faction? string
---@field hostility? string
---@field area? string
---@field position? NpcPoint|Position
---@field callsign? string
---@field gate? string
---@field escapes? integer
---@field escapePhrase? string
---@field wins? integer
---@field station? string
---@field item? string
---@field cargo? string
---@field reward? string|number
---@field target? string
---@field count? string|number
---@field rank? string
---@field rankAddress? string
---@field rankObject? string
---@field bounty? string|number
---@field archetype? string
---@field responder? string
---@field victim? string
---@field factionName? string
---@field realmName? string
---@field tier? string
---@field convoy? string
---@field destination? string
---@field wave? integer|string
---@field totalWaves? integer|string
---@field doctrine? string
---@field motto? string
---@field ethos? string
---@field warStatus? string
---@field shortage? string
---@field stationEntity? Entity

--- Return the authored `voiceTag` for a faction's polity doctrine, or nil.
---@param faction string|nil
---@return string|nil
function Comms.voiceTag(faction)
    local lore = Factions.lore(faction)
    return lore and lore.voiceTag or nil
end

--- Detect a local shortage item name for `systemId` (from active MarketEvents
--- spikes or low station stock), returning nil when none is active.
---@param game Meridian|nil
---@param systemId integer
---@param stationEntity Entity|nil
---@return string|nil
function Comms.detectShortage(game, systemId, stationEntity)
    local MarketEvents = Loaded.get("Modules.Economy.Managers.MarketEvents")
    if MarketEvents and MarketEvents.affecting then
        local now = MarketEvents.now or (game and game.simTime) or 0
        local Items = Loaded.get("Shared.Registries.Items")
        for _, e in ipairs(MarketEvents:affecting(systemId, nil)) do
            if e.factor and e.factor > 1.0 and MarketEvents.weight(e, now) > 0.15 then
                if Items and Items.getDefinition and type(e.items) == "table" then
                    local bestId = nil
                    for itemId in pairs(e.items) do
                        if not bestId or itemId < bestId then bestId = itemId end
                    end
                    local def = bestId and Items:getDefinition(bestId) or nil
                    if def and def.displayName then return def.displayName end
                end
                return "critical supplies"
            end
        end
    end
    local StationTradeSystem = Loaded.get("Modules.Economy.Systems.StationTradeSystem")
    if StationTradeSystem and StationTradeSystem.listing and StationTradeSystem.targetStock then
        ---@type Entity[]
        local stations = (stationEntity and { stationEntity }) or (game and game.stations) or {}
        local worstRatio, worstName = 0.45, nil
        for _, st in ipairs(stations) do
            if st and (not st.isValid or st:isValid()) then
                for _, row in ipairs(StationTradeSystem:listing(st)) do
                    local target = StationTradeSystem:targetStock(st, row.item.id)
                    if target and target > 0 then
                        local ratio = (row.units or 0) / target
                        if ratio < worstRatio then
                            worstRatio = ratio
                            worstName = row.item.displayName
                        end
                    end
                end
            end
        end
        if worstName then return worstName end
    end
    return nil
end

--- Select the prioritized station hail bucket key and whether a voiceTag
--- category overlay ("station") should be checked.
--- Priority: hideout -> hostile -> active border raid -> recent capture ->
--- local market shortage -> player FactionRanks title -> friendly -> neutral.
---@param game Meridian|nil
---@param dock { faction?: string, hideout?: boolean, revealed?: boolean, entity?: Entity }
---@return string bucketKey, boolean useVoiceOverlay, string|nil shortageName
function Comms.selectStationHail(game, dock)
    local systemId = game and game.currentSystemId or 1
    local faction = dock and dock.faction or nil
    if dock and dock.hideout and dock.revealed then
        return "station_hideout", true, nil
    end
    local Reputation = Loaded.get("Modules.NPC.Reputation") or require("Modules.NPC.Reputation")
    if faction and Reputation:isHostile(faction) then
        return "station_hostile", false, nil
    end
    local Polities = Loaded.get("Modules.NPC.Polities")
    local MarketEvents = Loaded.get("Modules.Economy.Managers.MarketEvents")
    local now = (MarketEvents and MarketEvents.now) or (game and game.simTime) or 0
    local hasRaidEvent, hasCaptureEvent = false, false
    if MarketEvents and MarketEvents.affecting then
        for _, e in ipairs(MarketEvents:affecting(systemId, nil)) do
            if MarketEvents.weight(e, now) > 0.15 then
                if e.kind == "war_raid" or e.kind == "raids" then
                    hasRaidEvent = true
                elseif e.kind == "war_capture" then
                    hasCaptureEvent = true
                end
            end
        end
    end
    if (Polities and Polities.recentRaid and Polities:recentRaid(systemId)) or hasRaidEvent then
        return "station_raid", false, Comms.detectShortage(game, systemId, dock and dock.entity or nil)
    end
    if (Polities and Polities.recentCapture and Polities:recentCapture(systemId)) or hasCaptureEvent then
        return "station_captured", false, Comms.detectShortage(game, systemId, dock and dock.entity or nil)
    end
    local shortage = Comms.detectShortage(game, systemId, dock and dock.entity or nil)
    if shortage then
        return "station_shortage", true, shortage
    end
    local FactionRanks = Loaded.get("Modules.NPC.FactionRanks")
    if faction and FactionRanks and FactionRanks.rankOf and FactionRanks:rankOf(faction) >= 1 then
        return "station_ranked", true, nil
    end
    if faction and Reputation:isFriendly(faction) then
        return "station_friendly", true, nil
    end
    return "station_neutral", true, nil
end

--- Format a deterministic station hail line for `dock`, preserving local
--- shortage information even when a doctrine voice overlay is selected.
---@param game Meridian|nil
---@param dock { faction?: string, label?: string, key?: string, hideout?: boolean, revealed?: boolean, entity?: Entity, position?: Position|NpcPoint }
---@param seed CommsSeed
---@return string text, string bucketKey, boolean useVoiceOverlay, string|nil shortageName
function Comms.formatStationHail(game, dock, seed)
    local bucketKey, useVoice, shortage = Comms.selectStationHail(game, dock)
    local tokens = Comms.context(game, {
        callsign = dock and dock.label or "Local Station",
        station = dock and dock.label or "Local Station",
        faction = dock and dock.faction or nil,
        position = dock and dock.position or nil,
        stationEntity = dock and dock.entity or nil,
        shortage = shortage,
    })
    local voiceTag = Comms.voiceTag(dock and dock.faction or nil)
    local tpl = Comms.pick(
        CommsData.voicedBucket(voiceTag, "hail", bucketKey, nil, useVoice and "station" or nil),
        seed,
        "{callsign} Control: Transponder logged in {system}."
    )
    local text = Comms.format(tpl, tokens)
    if bucketKey == "station_shortage" and shortage and not tpl:find("{shortage}", 1, true) then
        text = text .. " " .. Comms.format("Market advisory: {shortage} is in short supply.", tokens)
    end
    return text, bucketKey, useVoice, shortage
end

--- Build a token context table from live galaxy, polity, and entity state.
---@param game Meridian|nil
---@param opts CommsContextOpts|nil
---@return table<string, string>
function Comms.context(game, opts)
    opts = opts or {}
    local systemId = opts.systemId or (game and game.currentSystemId) or 1
    local system = game and game.galaxy and game.galaxy.systems and game.galaxy.systems[systemId]
    local systemName = opts.system or (system and system.name) or "this sector"

    local realmFaction = Factions.here(Factions.Security, systemId)
    local clanFaction = opts.clanFaction or Factions.here(Factions.Pirate, systemId)
    local speakerFaction = opts.faction or realmFaction
    local lore = Factions.lore(speakerFaction)

    local hostilityName = opts.hostility
    if not hostilityName and game and game.currentHostility then
        local level = game:currentHostility()
        hostilityName = level and level.name or "contested"
    end

    local area = opts.area
    if not area and opts.position and game and game.areaOf then
        area = game:areaOf(opts.position)
    end

    local baseNoun = Factions.isPirate(speakerFaction) and "freelancer" or "pilot"
    local rankTitle = opts.rank
    if not rankTitle or rankTitle == "" then
        local FactionRanks = Loaded.get("Modules.NPC.FactionRanks")
        if not FactionRanks then
            local ok, mod = pcall(require, "Modules.NPC.FactionRanks")
            if ok then FactionRanks = mod end
        end
        if FactionRanks and FactionRanks.title and speakerFaction then
            local ok, title = pcall(FactionRanks.title, FactionRanks, speakerFaction)
            if ok and type(title) == "string" and title ~= "" then
                rankTitle = title
            end
        end
    end
    local hasRankTitle = type(rankTitle) == "string" and rankTitle ~= ""
    if not hasRankTitle then
        rankTitle = baseNoun
    end
    local rankAddress = opts.rankAddress
    if not rankAddress or rankAddress == "" then
        local lowerRank = tostring(rankTitle):lower()
        if lowerRank == "pilot" or lowerRank == "freelancer"
            or lowerRank:match("%spilot$") or lowerRank:match("%sfreelancer$") then
            rankAddress = tostring(rankTitle)
        else
            rankAddress = tostring(rankTitle) .. " " .. baseNoun
        end
    end
    local rankObject = opts.rankObject
    if not rankObject or rankObject == "" then
        rankObject = Copy.indefiniteArticle(rankAddress) .. " " .. rankAddress
    end

    local warStatus = opts.warStatus
    if not warStatus or warStatus == "" then
        local Polities = Loaded.get("Modules.NPC.Polities")
        if Polities and Polities.warStatus then
            local _, summary = Polities:warStatus(systemId)
            warStatus = summary
        end
    end
    if not warStatus or warStatus == "" then
        warStatus = "stable"
    end

    local shortage = opts.shortage
    if not shortage or shortage == "" then
        shortage = Comms.detectShortage(game, systemId, opts.stationEntity) or "essential supplies"
    end

    local defaultDoctrine = Factions.isPirate(speakerFaction) and "Freebooter Code" or "Frontier Charter"
    local defaultMotto = Factions.isPirate(speakerFaction) and "Take what you can hold." or "Keep the lanes clear."
    local defaultEthos = Factions.isPirate(speakerFaction)
        and "Hunts unguarded lanes along the outer rim."
        or "Holds the local lanes under standing charter."

    local escapeCount = tonumber(opts.escapes) or 0
    local escapePhrase = opts.escapePhrase or Copy.plural(escapeCount, "slip-up")

    return {
        callsign = tostring(opts.callsign or "Unknown Vessel"),
        faction = tostring(opts.factionName or Factions.name(speakerFaction) or "Local Authority"),
        clan = tostring(opts.clanName or Factions.name(clanFaction) or "local raiders"),
        realm = tostring(opts.realmName or Factions.name(realmFaction) or "Sector Security"),
        doctrine = tostring(opts.doctrine or (lore and lore.title) or defaultDoctrine),
        motto = tostring(opts.motto or (lore and lore.motto) or defaultMotto),
        ethos = tostring(opts.ethos or (lore and lore.ethos) or defaultEthos),
        rank = tostring(rankTitle),
        rankAddress = tostring(rankAddress),
        rankObject = tostring(rankObject),
        warStatus = tostring(warStatus),
        shortage = tostring(shortage),
        system = tostring(systemName),
        area = tostring(area or "open space"),
        archetype = tostring(opts.archetype or "salvage site"),
        responder = tostring(opts.responder or "Patrol"),
        victim = tostring(opts.victim or "civilian vessel"),
        gate = tostring(opts.gate or "nearest"),
        hostility = tostring(hostilityName or "contested"),
        escapes = tostring(escapeCount),
        escapePhrase = tostring(escapePhrase),
        wins = tostring(opts.wins or 0),
        station = tostring(opts.station or "Local Station"),
        target = tostring(opts.target or "the objective"),
        tier = tostring(opts.tier or "Local"),
        reward = tostring(opts.reward or "0 cr"),
        count = tostring(opts.count or 1),
        convoy = tostring(opts.convoy or opts.callsign or "Convoy"),
        destination = tostring(opts.destination or "destination"),
        wave = tostring(opts.wave or 1),
        totalWaves = tostring(opts.totalWaves or 1),
    }
end

--- Emit a radio or log line into `MessageLogPanel` with channel prefix,
--- faction coloring, cooldown throttling, and optional procedural SFX.
---@param game Meridian|nil
---@param channel "comms"|"distress"|"log"
---@param text string
---@param opts CommsEmitOpts|nil
---@return boolean emitted
function Comms.emit(game, channel, text, opts)
    if not game or not text or text == "" then return false end
    opts = opts or {}
    local now = game.simTime or 0

    -- Per-channel throttle (reset safely if simTime moved backwards across loads)
    local chanGap = opts.channelCooldown
    if chanGap == nil then chanGap = CHANNEL_MIN_GAP[channel] or 0 end
    if chanGap > 0 then
        local lastC = lastByChannel[channel]
        if lastC and now >= lastC and (now - lastC) < chanGap then
            return false
        end
    end

    -- Per-sender cooldown
    local senderKey = opts.senderKey
    local senderCd = opts.senderCooldown or 0
    if senderKey and senderCd > 0 then
        local lastS = lastBySender[senderKey]
        if lastS and now >= lastS and (now - lastS) < senderCd then
            return false
        end
    end

    lastByChannel[channel] = now
    if senderKey and senderCd > 0 then
        lastBySender[senderKey] = now
    end

    local prefix = CHANNEL_PREFIX[channel] or CHANNEL_PREFIX.comms
    local line = text
    if line:sub(1, #prefix) ~= prefix then
        line = prefix .. " " .. line
    end

    local color = opts.color or Comms.channelColor(opts.faction, channel)
    if game.logMessage then
        game:logMessage(line, color)
    elseif game.notify then
        game:notify(line, color)
    end

    if opts.sfx and Sfx and Sfx.play then
        Sfx.play(opts.sfx, opts.sfxGain or 0.5, opts.sfxGap or 0)
    end
    return true
end

--- Build deterministic bounty dossier metadata (clan, offense summary, taunt
--- key, and nemesis remark) from `comms.toml`.
---@param game Meridian|nil
---@param offer { callsign: string, tier: integer, systemId: integer|nil, area: string|nil, nemesis: BountyNemesis|nil }
---@return BountyDossier
function Comms.bountyDossier(game, offer)
    local systemId = offer.systemId or (game and game.currentSystemId) or 1
    local clanFaction = Factions.here(Factions.Pirate, systemId)
    local clanName = Factions.name(clanFaction)
    local seed = string.format("%s:%d:%d", tostring(offer.callsign or ""), offer.tier or 1, systemId)
    local tokens = Comms.context(game, {
        systemId = systemId,
        callsign = offer.callsign,
        faction = clanFaction,
        clanFaction = clanFaction,
        clanName = clanName,
        area = offer.area or "the outer lanes",
        escapes = offer.nemesis and offer.nemesis.escapes or 0,
        wins = offer.nemesis and offer.nemesis.wins or 0,
    })

    local voiceTag = Comms.voiceTag(clanFaction)
    local crimeTpl = Comms.pick(
        CommsData.voicedBucket(voiceTag, "bounty", "crimes", nil, nil),
        seed .. ":crime",
        "Wanted for repeated raids against lawful shipping in {system} under {clan} colors."
    )
    local offense = Comms.format(crimeTpl, tokens)

    local nemesisRemark = nil
    if offer.nemesis then
        local remarkTpl = Comms.pick(
            CommsData.bucket("bounty", "nemesis_dossier"),
            seed .. ":nemesis",
            "Last transmission logged: \"Tell the board to raise the price.\""
        )
        nemesisRemark = Comms.format(remarkTpl, tokens)
    end

    local tauntKey = (offer.nemesis and "nemesis:" or "bounty:") .. tostring(Comms.hash(seed .. ":taunt"))
    return {
        clanFaction = clanFaction,
        clanName = clanName,
        offense = offense,
        tauntKey = tauntKey,
        nemesisRemark = nemesisRemark,
    }
end

--- Emit a distress call from an attacked NPC within sensor range.
---@param game Meridian
---@param victim NpcRecord
---@param _attacker Entity|nil
---@return boolean emitted
function Comms.emitDistress(game, victim, _attacker)
    if not game or not victim then return false end
    local bucketKey = "victim_generic"
    if victim.role == "trader" or victim.role == "blockadeRunner" or victim.role == "pirateMerchant" then
        bucketKey = "victim_trader"
    elseif victim.role == "miner" or victim.role == "worker" or victim.role == "pirateMiner" then
        bucketKey = "victim_miner"
    end
    local pos = victim.body and victim.body:getPos() or nil
    local tokens = Comms.context(game, {
        callsign = victim.label,
        victim = victim.label,
        faction = victim.faction,
        position = pos,
    })
    local seed = tostring(victim.entity and victim.entity.id or victim.label) .. ":" .. tostring(math.floor((game.simTime or 0) / 12))
    local tpl = Comms.pick(
        CommsData.voicedBucket(Comms.voiceTag(victim.faction), "distress", bucketKey, nil, "distress"),
        seed,
        "{victim}: Mayday! Under hostile fire near {area} in {system}!"
    )
    local senderKey = "distress:" .. tostring(victim.entity and victim.entity.id or victim.label)
    return Comms.emit(game, "distress", Comms.format(tpl, tokens), {
        faction = victim.faction,
        senderKey = senderKey,
        senderCooldown = 12.0,
        sfx = "sonar_ping",
        sfxGain = 0.55,
        sfxGap = 4.0,
    })
end

--- Emit a short responder dispatch notice naming the responder and victim.
---@param game Meridian
---@param responder NpcRecord
---@param victim NpcRecord
---@return boolean emitted
function Comms.emitResponderDispatch(game, responder, victim)
    if not game or not responder or not victim then return false end
    local bucketKey = responder.role == "mercenary" and "responder_mercenary" or "responder_security"
    local tokens = Comms.context(game, {
        callsign = responder.label,
        responder = responder.label,
        victim = victim.label,
        faction = responder.faction,
    })
    local seed = tostring(responder.entity and responder.entity.id or responder.label)
        .. ":" .. tostring(victim.entity and victim.entity.id or victim.label)
    local tpl = Comms.pick(
        CommsData.voicedBucket(Comms.voiceTag(responder.faction), "distress", bucketKey, nil, nil),
        seed,
        "{responder}: Copy distress from {victim}. Intercept vector set."
    )
    local senderKey = "dispatch:" .. tostring(victim.entity and victim.entity.id or victim.label)
    return Comms.emit(game, "comms", Comms.format(tpl, tokens), {
        faction = responder.faction,
        senderKey = senderKey,
        senderCooldown = 12.0,
        channelCooldown = 0.0,
    })
end

--- Emit a nemesis or bounty target taunt on engagement or flight.
---@param game Meridian
---@param record NpcRecord
---@param contract BountyContract
---@param event "engage"|"flee"
---@param gate JumpGatePlacement|nil
---@return boolean emitted
function Comms.emitBountyTaunt(game, record, contract, event, gate)
    if not game or not record or not contract then return false end
    local isNemesis = contract.nemesis ~= nil
    ---@type string
    local bucketKey
    ---@type string
    local fallback
    if event == "flee" then
        bucketKey = isNemesis and "nemesis_flee" or "taunts_flee"
        fallback = "{callsign}: Breaking off for the {gate} gate — you won't collect today!"
    else
        bucketKey = isNemesis and "nemesis_engage" or "taunts_engage"
        fallback = "{callsign}: Locking weapons! Come earn your voucher, hunter!"
    end
    local pos = record.body and record.body:getPos() or nil
    local escapeCount = contract.nemesis and contract.nemesis.escapes or 0
    local tokens = Comms.context(game, {
        callsign = contract.callsign or record.label,
        faction = record.faction,
        clanFaction = contract.clanFaction or record.faction,
        clanName = contract.clanName,
        position = pos,
        gate = gate and gate.destination and gate.destination.name or "nearest",
        escapes = escapeCount,
        escapePhrase = string.format("%d %s", escapeCount, escapeCount == 1 and "slip-up" or "slip-ups"),
        wins = contract.nemesis and contract.nemesis.wins or 0,
    })
    ---@type string
    local seed = tostring(contract.tauntKey or contract.callsign or record.label) .. ":" .. event
    local voiceCat = (event == "engage" and not isNemesis) and "bounty" or nil
    local tpl = Comms.pick(
        CommsData.voicedBucket(Comms.voiceTag(contract.clanFaction or record.faction), "bounty", bucketKey, nil, voiceCat),
        seed,
        fallback
    )
    ---@type string
    local senderKey = "bounty:" .. tostring(contract.callsign or record.label) .. ":" .. event
    return Comms.emit(game, "comms", Comms.format(tpl, tokens), {
        faction = record.faction,
        senderKey = senderKey,
        senderCooldown = 10.0,
        sfx = "ui_confirm",
        sfxGain = 0.35,
        sfxGap = 1.5,
    })
end

--- Emit a realm bounty hunter taunt when hunter squads drop in on a wanted or
--- infamous player, routing realm `voice.<tag>.bounty` overlays.
---@param game Meridian|nil
---@param hunter NpcRecord
---@param realmFaction string
---@return boolean emitted
function Comms.emitHunterTaunt(game, hunter, realmFaction)
    if not game or not hunter then return false end
    local faction = realmFaction or hunter.faction
    local pos = hunter.body and hunter.body:getPos() or nil
    local tokens = Comms.context(game, {
        callsign = hunter.label or "Bounty Hunter",
        faction = faction,
        position = pos,
    })
    local seed = tostring(hunter.entity and hunter.entity.id or hunter.label or "hunter")
        .. ":" .. tostring(math.floor((game.simTime or 0) / 10))
    local tpl = Comms.pick(
        CommsData.voicedBucket(Comms.voiceTag(faction), "hail", "security_wanted", nil, "bounty"),
        seed,
        "{callsign}: Your warrant is live in {system}. {faction} units are converging on your position."
    )
    return Comms.emit(game, "comms", Comms.format(tpl, tokens), {
        faction = faction,
        senderKey = "hunter:" .. tostring(faction),
        senderCooldown = 10.0,
        sfx = "ui_confirm",
        sfxGain = 0.35,
        sfxGap = 1.5,
    })
end

--- Emit a deterministic incident or black-box summary for a salvage site.
---@param game Meridian
---@param site SalvageSite
---@param kind "discover"|"cache"
---@param extraSeed CommsSeed
---@return boolean emitted
function Comms.emitSalvageLog(game, site, kind, extraSeed)
    if not game or not site then return false end
    local archetype = site.archetype or "generic"
    local bucket = CommsData.bucket("salvage", kind, archetype)
    if #bucket == 0 then
        bucket = CommsData.bucket("salvage", kind, "generic")
    end
    local fallback = kind == "cache"
        and "Black-box fragment: Sealed salvage container decrypted at {archetype} in {system}."
        or "Site telemetry: Unclaimed {archetype} drifting in {system}; origin unlogged."
    local tokens = Comms.context(game, {
        systemId = site.systemId or game.currentSystemId,
        callsign = site.name,
        archetype = site.archetypeLabel or archetype,
        position = site.position,
    })
    ---@type string
    local seed = tostring(site.seed or site.name or "salvage") .. ":" .. kind .. ":" .. tostring(extraSeed or 0)
    local tpl = Comms.pick(bucket, seed, fallback)
    return Comms.emit(game, "log", Comms.format(tpl, tokens), {
        color = { 0.42, 0.90, 0.88 },
        channelCooldown = 0.0,
    })
end

--- Build token table for a station contract (used by briefings, debriefs, and escorts).
---@param game Meridian|nil
---@param contract Contract
---@param extra CommsContextOpts|nil
---@return table<string, string>
local function contractTokens(game, contract, extra)
    extra = extra or {}
    local PlayerWallet = require("Modules.Economy.Managers.PlayerWallet")
    local dest = extra.destination
        or contract.destLabel
        or (contract.escortTo and contract.escortTo.label)
        or contract.siteName
        or "the target sector"
    local count = extra.count
        or (contract.surveySystems and #contract.surveySystems)
        or contract.goal
        or contract.units
        or 1
    return Comms.context(game, {
        systemId = extra.systemId or contract.issuerSystem or (game and game.currentSystemId) or 1,
        callsign = extra.callsign or contract.convoy or contract.markName or contract.issuerLabel or "Dispatch",
        faction = extra.faction or contract.issuerFaction,
        station = extra.station or contract.issuerLabel or "Station",
        target = extra.target or contract.markName or contract.siteName or dest,
        tier = extra.tier or contract.tierName or "Local",
        reward = extra.reward or PlayerWallet.format(contract.reward or 0),
        count = count,
        convoy = extra.convoy or contract.convoy or "Convoy",
        destination = dest,
        archetype = extra.archetype or contract.siteArchetype or "salvage site",
        wave = extra.wave,
        totalWaves = extra.totalWaves,
        position = extra.position,
    })
end

--- Generate a deterministic narrative briefing string for a station contract.
---@param game Meridian|nil
---@param contract Contract
---@return string
function Comms.contractBriefing(game, contract)
    if not contract then return "" end
    local kind = contract.kind or "generic"
    local voiceTag = Comms.voiceTag(contract.issuerFaction)
    local voiceCat = (kind == "generic") and "contract" or nil
    local bucket = CommsData.voicedBucket(voiceTag, "contracts", "briefings", kind, voiceCat)
    if #bucket == 0 then
        bucket = CommsData.voicedBucket(voiceTag, "contracts", "briefings", "generic", "contract")
    end
    local seed = string.format("%s:%s:%s:%d:%s",
        tostring(contract.issuerKey or ""),
        tostring(kind),
        tostring(contract.title or ""),
        tonumber(contract.tier or 1) or 1,
        tostring(contract.destKey or contract.convoy or contract.markName or contract.siteName or ""))
    local fallback = "{station} Operations: {faction} has authorized a {tier} contract in {system}."
    local tpl = Comms.pick(bucket, seed, fallback)
    local tokens = contractTokens(game, contract)
    local briefing = Comms.format(tpl, tokens)
    if kind ~= "generic" and voiceTag then
        local voiceLines = CommsData.bucket("voice", voiceTag, "contract")
        if #voiceLines > 0 then
            local pool = voiceLines
            if tpl:find("{motto}", 1, true) then
                ---@type string[]
                local filtered = {}
                for _, line in ipairs(voiceLines) do
                    if not line:find("{motto}", 1, true) then
                        filtered[#filtered + 1] = line
                    end
                end
                if #filtered > 0 then pool = filtered end
            end
            local flavorTpl = Comms.pick(pool, seed .. ":voice", "")
            if flavorTpl ~= "" then
                briefing = Comms.format(flavorTpl, tokens) .. " " .. briefing
            end
        end
    end
    return briefing
end

--- Emit a radio transmission on contract accept, completion, or failure.
---@param game Meridian|nil
---@param contract Contract|nil
---@param event "accept"|"complete"|"fail"
---@param opts CommsEmitOpts|nil
---@return boolean emitted
function Comms.emitContractEvent(game, contract, event, opts)
    if not game or not contract then return false end
    local faction = (opts and opts.faction) or contract.issuerFaction
    local bucket = CommsData.voicedBucket(Comms.voiceTag(faction), "contracts", "debriefs", event, nil)
    local fallback = event == "complete"
        and "{station} Dispatch: {tier} contract verified! {faction} has wired {reward} to your ledger."
        or (event == "fail"
            and "{station} Dispatch: Contract terminated — {faction} is closing the file."
            or "{station} Dispatch: {tier} contract logged, pilot. Good flying in {system}.")
    local seed = string.format("contract:%s:%s:%s",
        tostring(contract.id or contract.title or ""),
        tostring(event),
        tostring(math.floor((game.simTime or 0) / 5)))
    local tpl = Comms.pick(bucket, seed, fallback)
    return Comms.emit(game, "comms", Comms.format(tpl, contractTokens(game, contract)), {
        faction = faction,
        color = opts and opts.color or nil,
        senderKey = "contract:" .. tostring(contract.id or contract.issuerKey or "board") .. ":" .. tostring(event),
        senderCooldown = 1.0,
        channelCooldown = 0.0,
        sfx = opts and opts.sfx or (event == "fail" and "ui_error" or "ui_confirm"),
        sfxGain = opts and opts.sfxGain or 0.35,
        sfxGap = 1.0,
    })
end

--- Emit a convoy or raider radio transmission during an escort contract.
---@param game Meridian|nil
---@param contract Contract|nil
---@param event "departure"|"waiting"|"wave_start"|"wave_boss_taunt"|"wave_clear"|"arrived"|"lost"
---@param opts { wave?: integer, totalWaves?: integer, boss?: NpcRecord|nil, position?: Position|NpcPoint|nil }|nil
---@return boolean emitted
function Comms.emitEscortComms(game, contract, event, opts)
    if not game or not contract then return false end
    opts = opts or {}
    local fallbacks = {
        departure = "Convoy '{convoy}': Thrusters hot and clearing {station} lanes. Stay close, escort.",
        waiting = "Convoy '{convoy}': Holding position — close range so we can resume burn!",
        wave_start = "Convoy '{convoy}': Hostiles incoming! Wave {wave} of {totalWaves} locking weapons!",
        wave_boss_taunt = "{callsign}: {clan} claims this cargo — open fire!",
        wave_clear = "Convoy '{convoy}': Wave {wave} of {totalWaves} cleared! Resuming burn.",
        arrived = "Convoy '{convoy}': Entering safe warp corridor! Collect your {reward} at {station}.",
        lost = "Convoy '{convoy}': Hull breach—abandoning ship! Escort contract lost!",
    }
    local isBoss = event == "wave_boss_taunt"
    local isDistress = event == "wave_start" or event == "lost"
    local boss = opts.boss
    local extra = {
        wave = opts.wave,
        totalWaves = opts.totalWaves,
        position = opts.position,
        callsign = isBoss and (boss and boss.label or "Raider Lead") or contract.convoy,
        faction = isBoss and (boss and boss.faction or Factions.here(Factions.Pirate, game.currentSystemId))
            or contract.issuerFaction or Factions.Trader,
    }
    local bucket = CommsData.voicedBucket(Comms.voiceTag(extra.faction), "escort", event, nil, nil)
    local seed = string.format("escort:%s:%s:%s",
        tostring(contract.id or contract.convoy or ""),
        tostring(event),
        tostring(opts.wave or 0))
    local tpl = Comms.pick(bucket, seed, fallbacks[event] or fallbacks.departure)
    local channel = isDistress and "distress" or "comms"
    local senderKey = "escort:" .. tostring(contract.id or contract.convoy or "convoy") .. ":" .. tostring(event) .. ":" .. tostring(opts.wave or 0)
    return Comms.emit(game, channel, Comms.format(tpl, contractTokens(game, contract, extra)), {
        faction = extra.faction,
        senderKey = senderKey,
        senderCooldown = event == "waiting" and 18.0 or 2.0,
        channelCooldown = (isBoss or event == "arrived" or event == "lost" or event == "wave_clear") and 0.0 or nil,
        sfx = isDistress and "sonar_ping" or (isBoss and "ui_confirm" or nil),
        sfxGain = isDistress and 0.5 or 0.35,
        sfxGap = 2.0,
    })
end

return Comms
