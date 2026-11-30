local addonName, NS = ...
if type(NS) ~= "table" then
    NS = {}
end
NS.Engine = NS.Engine or {}
local Engine = NS.Engine

local Compat = NS.Compat
local State = NS.State

local type = type
local pairs = pairs
local ipairs = ipairs
local tonumber = tonumber
local math_floor = math.floor
local math_max = math.max
local math_min = math.min
local math_huge = math.huge
local setmetatable = setmetatable

local MAX_EVENTS = 200
local MAX_STEP_DT = 0.05

local function getData()
    return NS.Data or {}
end

local function isFinite(v)
    return type(v) == "number" and v == v and v < math_huge and v > -math_huge
end

local function pushEvent(eng, ev)
    local buf = eng._eventBufs[eng._activeEventBuf]
    local n = #buf
    if n < MAX_EVENTS then
        buf[n + 1] = ev
    end
end

local function preallocArray(count)
    local t = {}
    for i = 1, count do
        t[i] = false
    end
    for i = 1, count do
        t[i] = nil
    end
    return t
end

local function makeEmptySnap()
    local caps = State.CAPS or {}
    return {
        phase = "MENU",
        heroId = nil,
        player = {
            x = 0,
            y = 0,
            facingX = 1,
            facingY = 0,
            radius = 14,
            hp = 100,
            maxHp = 100,
            speed = 170,
            moveSpeed = 170,
            damageMult = 1.0,
            might = 1.0,
            cooldownMult = 1.0,
            areaMult = 1.0,
            armor = 0,
            pickupRadius = 64,
            regen = 0,
            xpMult = 1.0,
            goldMult = 1.0,
            greedMult = 1.0,
            projectileBonus = 0,
            level = 1,
            xp = 0,
            xpToNext = 10,
            gold = 0,
            weapons = preallocArray(State.MAX_WEAPON_SLOTS or 6),
            passives = preallocArray(State.MAX_PASSIVE_SLOTS or 6),
            invincibleTimer = 0,
            revivalsRemaining = 0,
        },
        arena = {
            width = State.ARENA.WIDTH,
            height = State.ARENA.HEIGHT,
        },
        pools = {
            enemies = { count = 0, active = preallocArray(caps.ENEMIES or 140) },
            projectiles = { count = 0, active = preallocArray(caps.PROJECTILES or 160) },
            zones = { count = 0, active = preallocArray(caps.ZONES or 32) },
            pickups = { count = 0, active = preallocArray(caps.PICKUPS or 150) },
        },
        hud = {
            elapsed = 0,
            kills = 0,
            level = 1,
            gold = 0,
            goldEarned = 0,
        },
        choices = preallocArray(3),
        chestReward = nil,
        summary = {
            kills = 0,
            elapsed = 0,
            level = 1,
            goldEarned = 0,
            victory = false,
        },
        events = preallocArray(MAX_EVENTS),
    }
end

local function scrubExtraKeys(tbl, allowed)
    for k in pairs(tbl) do
        if not allowed[k] then
            tbl[k] = nil
        end
    end
end

local function scrubArrayTrailingAndExtras(arr, activeCount)
    for k in pairs(arr) do
        if type(k) ~= "number" or k < 1 or k > activeCount or math_floor(k) ~= k then
            arr[k] = nil
        end
    end
end

local function copyColor(srcColor, dstColor)
    if type(srcColor) ~= "table" then
        return nil
    end
    for k in pairs(dstColor) do
        if k ~= 1 and k ~= 2 and k ~= 3 and k ~= 4 then
            dstColor[k] = nil
        end
    end
    dstColor[1] = srcColor[1]
    dstColor[2] = srcColor[2]
    dstColor[3] = srcColor[3]
    dstColor[4] = srcColor[4]
    return dstColor
end

local function copyChestReward(src, dst, dstColor)
    if type(src) ~= "table" then
        return nil
    end
    for k in pairs(dst) do
        if src[k] == nil then
            dst[k] = nil
        end
    end
    for k, v in pairs(src) do
        if k == "color" then
            dst.color = copyColor(v, dstColor)
        else
            dst[k] = v
        end
    end
    return dst
end

local function copyEventRow(src, dst, dstColor, dstReward, dstRewardColor)
    for k in pairs(dst) do
        if src[k] == nil then
            dst[k] = nil
        end
    end
    for k, v in pairs(src) do
        if k == "color" then
            dst.color = copyColor(v, dstColor)
        elseif k == "reward" then
            dst.reward = copyChestReward(v, dstReward, dstRewardColor)
        else
            dst[k] = v
        end
    end
end

local function copyEventsIntoSnap(srcBuf, dstEvents, cache)
    local srcCount = type(srcBuf) == "table" and #srcBuf or 0
    if srcCount > MAX_EVENTS then
        srcCount = MAX_EVENTS
    end
    local evCache = cache.events
    local evColors = cache.eventColors
    local evRewards = cache.eventRewards
    local evRewardColors = cache.eventRewardColors
    for i = 1, srcCount do
        local src = srcBuf[i]
        if type(src) == "table" then
            local dst = evCache[i]
            if not dst then
                dst = {
                    kind = false, amount = 0, x = 0, y = 0, hp = 0,
                    kills = 0, elapsed = 0, weaponId = false, enemyKind = false,
                    x1 = 0, y1 = 0, x2 = 0, y2 = 0, ttl = 0, color = false,
                    eventId = false, text = false, eventKind = false,
                    level = 0, upgradeKind = false, id = false, reward = false,
                }
                for k in pairs(dst) do
                    dst[k] = nil
                end
                evCache[i] = dst
            end
            local dstColor = evColors[i]
            if not dstColor then
                dstColor = { 1, 1, 1, 1 }
                evColors[i] = dstColor
            end
            local dstReward = evRewards[i]
            if not dstReward then
                dstReward = {
                    kind = "", id = "", baseWeaponId = false,
                    name = "", description = "", rank = 0, amount = 0,
                    icon = false, color = { 1, 1, 1, 1 },
                }
                evRewards[i] = dstReward
            end
            local dstRewardColor = evRewardColors[i]
            if not dstRewardColor then
                dstRewardColor = dstReward.color or { 1, 1, 1, 1 }
                evRewardColors[i] = dstRewardColor
            end
            copyEventRow(src, dst, dstColor, dstReward, dstRewardColor)
            dstEvents[i] = dst
        else
            dstEvents[i] = src
        end
    end
    scrubArrayTrailingAndExtras(dstEvents, srcCount)
end

local function preallocList(count, rowFactory)
    local t = {}
    for i = 1, count do
        t[i] = rowFactory()
    end
    return t
end

local function preallocEnemyRow()
    return {
        id = 0, kind = "", enemyId = "",
        x = 0, y = 0, hp = 0, maxHp = 0, radius = 0,
        isElite = false, isBoss = false, color = { 1, 1, 1, 1 }, icon = false,
    }
end

local function preallocProjectileRow()
    return {
        id = 0, kind = "", x = 0, y = 0, radius = 0,
        isEnemy = false, color = { 1, 1, 1, 1 }, icon = false,
    }
end

local function preallocZoneRow()
    return {
        id = 0, kind = "", x = 0, y = 0, radius = 0,
        visualOnly = false, color = { 1, 1, 1, 1 }, icon = false,
    }
end

local function preallocPickupRow()
    return {
        id = 0, kind = "", pickupId = "",
        x = 0, y = 0, value = 0, radius = 0,
        color = { 1, 1, 1, 1 }, icon = false,
    }
end

local function preallocWeaponRow()
    return {
        id = "", name = "", rank = 0,
        evolved = false, isEvolved = false, evolutionId = false,
        icon = false, color = { 1, 1, 1, 1 }, totalDamage = 0,
    }
end

local function preallocPassiveRow()
    return {
        id = "", name = "", rank = 0,
        icon = false, color = { 1, 1, 1, 1 },
    }
end

local function preallocChoiceRow()
    return {
        kind = "", id = "", baseWeaponId = false,
        name = "", description = "", rank = 0,
        icon = false, color = { 1, 1, 1, 1 },
    }
end

local function preallocChestRewardRow()
    return {
        kind = "", id = "", baseWeaponId = false,
        name = "", description = "", rank = 0, amount = 0,
        icon = false, color = { 1, 1, 1, 1 },
    }
end

local function preallocEventRow()
    local row = {
        kind = false, amount = 0, x = 0, y = 0, hp = 0,
        kills = 0, elapsed = 0, weaponId = false, enemyKind = false,
        x1 = 0, y1 = 0, x2 = 0, y2 = 0, ttl = 0, color = false,
        eventId = false, text = false, eventKind = false,
        level = 0, upgradeKind = false, id = false, reward = false,
    }
    for k in pairs(row) do
        row[k] = nil
    end
    return row
end

local function extractColorCache(rows)
    local colors = {}
    for i = 1, #rows do
        colors[i] = rows[i].color
    end
    return colors
end

local function makeRowCache()
    local caps = State.CAPS or {}
    local enemies = preallocList(caps.ENEMIES or 140, preallocEnemyRow)
    local projectiles = preallocList(caps.PROJECTILES or 160, preallocProjectileRow)
    local zones = preallocList(caps.ZONES or 32, preallocZoneRow)
    local pickups = preallocList(caps.PICKUPS or 150, preallocPickupRow)
    local weapons = preallocList(State.MAX_WEAPON_SLOTS or 6, preallocWeaponRow)
    local passives = preallocList(State.MAX_PASSIVE_SLOTS or 6, preallocPassiveRow)
    local choices = preallocList(3, preallocChoiceRow)
    local chestReward = preallocChestRewardRow()
    local events = preallocList(MAX_EVENTS, preallocEventRow)
    local eventColors = {}
    local eventRewards = preallocList(MAX_EVENTS, preallocChestRewardRow)
    local eventRewardColors = {}
    for i = 1, MAX_EVENTS do
        eventColors[i] = { 1, 1, 1, 1 }
        eventRewardColors[i] = eventRewards[i].color
    end
    return {
        enemies = enemies,
        enemyColors = extractColorCache(enemies),
        projectiles = projectiles,
        projectileColors = extractColorCache(projectiles),
        zones = zones,
        zoneColors = extractColorCache(zones),
        pickups = pickups,
        pickupColors = extractColorCache(pickups),
        weapons = weapons,
        weaponColors = extractColorCache(weapons),
        passives = passives,
        passiveColors = extractColorCache(passives),
        choices = choices,
        choiceColors = extractColorCache(choices),
        chestReward = chestReward,
        chestRewardColor = chestReward.color,
        events = events,
        eventColors = eventColors,
        eventRewards = eventRewards,
        eventRewardColors = eventRewardColors,
    }
end

local function makeSnapRefs(snap)
    return {
        snap = snap,
        player = snap.player,
        weapons = snap.player.weapons,
        passives = snap.player.passives,
        arena = snap.arena,
        pools = snap.pools,
        enemies = snap.pools.enemies,
        enemiesActive = snap.pools.enemies.active,
        projectiles = snap.pools.projectiles,
        projectilesActive = snap.pools.projectiles.active,
        zones = snap.pools.zones,
        zonesActive = snap.pools.zones.active,
        pickups = snap.pools.pickups,
        pickupsActive = snap.pools.pickups.active,
        hud = snap.hud,
        summary = snap.summary,
        choices = snap.choices,
        events = snap.events,
    }
end

local SNAP_KEYS = {
    phase = true, heroId = true, player = true, arena = true, pools = true,
    hud = true, choices = true, chestReward = true, summary = true, events = true,
}

local PLAYER_KEYS = {
    x = true, y = true, facingX = true, facingY = true, radius = true,
    hp = true, maxHp = true, speed = true, moveSpeed = true,
    damageMult = true, might = true, cooldownMult = true, areaMult = true,
    armor = true, pickupRadius = true, regen = true, xpMult = true,
    goldMult = true, greedMult = true, projectileBonus = true,
    level = true, xp = true, xpToNext = true, gold = true,
    weapons = true, passives = true, invincibleTimer = true, revivalsRemaining = true,
}

local ARENA_KEYS = { width = true, height = true }
local POOLS_KEYS = { enemies = true, projectiles = true, zones = true, pickups = true }
local POOL_ENTRY_KEYS = { count = true, active = true }
local HUD_KEYS = { elapsed = true, kills = true, level = true, gold = true, goldEarned = true }
local SUMMARY_KEYS = { kills = true, elapsed = true, level = true, goldEarned = true, victory = true }

local ENEMY_ROW_KEYS = {
    id = true, kind = true, enemyId = true,
    x = true, y = true, hp = true, maxHp = true, radius = true,
    isElite = true, isBoss = true, color = true, icon = true,
}

local PROJECTILE_ROW_KEYS = {
    id = true, kind = true, x = true, y = true, radius = true,
    isEnemy = true, color = true, icon = true,
}

local ZONE_ROW_KEYS = {
    id = true, kind = true, x = true, y = true, radius = true,
    visualOnly = true, color = true, icon = true,
}

local PICKUP_ROW_KEYS = {
    id = true, kind = true, pickupId = true,
    x = true, y = true, value = true, radius = true,
    color = true, icon = true,
}

local WEAPON_ROW_KEYS = {
    id = true, name = true, rank = true,
    evolved = true, isEvolved = true, evolutionId = true,
    icon = true, color = true, totalDamage = true,
}

local PASSIVE_ROW_KEYS = {
    id = true, name = true, rank = true,
    icon = true, color = true,
}

local CHOICE_ROW_KEYS = {
    kind = true, id = true, baseWeaponId = true,
    name = true, description = true, rank = true,
    icon = true, color = true,
}

local function syncDBInPlace(db)
    local clean = State.MergeDB(db)
    db.version = clean.version
    db.gold = clean.gold
    db.blessings = clean.blessings
    db.unlockedHeroes = clean.unlockedHeroes
    db.selectedHero = clean.selectedHero
    db.bestRun = clean.bestRun
    db.runsPlayed = clean.runsPlayed
    db.victories = clean.victories
    db.settings = clean.settings
    return db
end

local function finalizeRun(eng, isVictory)
    if eng._runRecorded or not eng.run then
        return
    end
    eng._runRecorded = true

    local run = eng.run
    local earned = math_max(0, math_floor(run.goldEarned or 0))
    eng.db.gold = (eng.db.gold or 0) + earned
    if isVictory then
        eng.db.victories = (eng.db.victories or 0) + 1
    end

    local br = eng.db.bestRun
    if type(br) ~= "table" then
        br = { time = 0, kills = 0, level = 1, heroId = nil }
        eng.db.bestRun = br
    end
    local elapsed = run.elapsed or 0
    local kills = run.kills or 0
    local level = (run.player and run.player.level) or 1
    if elapsed > (br.time or 0) or (elapsed == (br.time or 0) and kills > (br.kills or 0)) then
        br.time = elapsed
        br.kills = kills
        br.level = level
        br.heroId = run.heroId
    end

    eng._summary.kills = kills
    eng._summary.elapsed = elapsed
    eng._summary.level = level
    eng._summary.goldEarned = earned
    eng._summary.victory = isVictory and true or false
end

local function buildChoices(run)
    local data = getData()
    local weapons = data.Weapons or {}
    local weaponOrder = data.WeaponOrder or {}
    local passives = data.Passives or {}
    local passiveOrder = data.PassiveOrder or {}
    local evolutions = data.Evolutions or {}

    local cands = {}
    local weaponCount = #run.weapons
    local passiveCount = #run.passives

    for i = 1, #weaponOrder do
        local wId = weaponOrder[i]
        local def = weapons[wId]
        if def then
            local slot = run.weaponById[wId]
            local maxRank = def.maxRank or 5
            if slot then
                if not slot.evolved then
                    if slot.rank < maxRank then
                        local nextRank = slot.rank + 1
                        local rDef = def.ranks and def.ranks[nextRank]
                        cands[#cands + 1] = {
                            kind = "weapon",
                            id = wId,
                            name = def.name,
                            description = (rDef and rDef.notes) or def.description,
                            rank = nextRank,
                            icon = def.icon,
                            color = def.color,
                        }
                    elseif def.evolvesTo and def.requiredPassive and run.passiveById[def.requiredPassive] ~= nil then
                        local evo = evolutions[def.evolvesTo]
                        if evo then
                            cands[#cands + 1] = {
                                kind = "evolution",
                                id = evo.id,
                                baseWeaponId = wId,
                                name = evo.name,
                                description = evo.description,
                                rank = maxRank + 1,
                                icon = evo.icon,
                                color = evo.color,
                            }
                        end
                    end
                end
            elseif weaponCount < (run.maxWeaponSlots or 6) then
                cands[#cands + 1] = {
                    kind = "weapon",
                    id = wId,
                    name = def.name,
                    description = def.description,
                    rank = 1,
                    icon = def.icon,
                    color = def.color,
                }
            end
        end
    end

    for i = 1, #passiveOrder do
        local pId = passiveOrder[i]
        local def = passives[pId]
        if def then
            local slot = run.passiveById[pId]
            local maxRank = def.maxRank or 5
            if slot then
                if slot.rank < maxRank then
                    cands[#cands + 1] = {
                        kind = "passive",
                        id = pId,
                        name = def.name,
                        description = def.description,
                        rank = slot.rank + 1,
                        icon = def.icon,
                        color = def.color,
                    }
                end
            elseif passiveCount < (run.maxPassiveSlots or 6) then
                cands[#cands + 1] = {
                    kind = "passive",
                    id = pId,
                    name = def.name,
                    description = def.description,
                    rank = 1,
                    icon = def.icon,
                    color = def.color,
                }
            end
        end
    end

    local weights = {}
    local totalW = 0
    for i = 1, #cands do
        local c = cands[i]
        local w = 1
        if c.kind == "evolution" then
            w = 6
        elseif c.kind == "weapon" then
            if run.weaponById[c.id] ~= nil then
                w = 6
            end
        elseif c.kind == "passive" then
            if run.passiveById[c.id] ~= nil then
                w = 2
            else
                for wi = 1, #run.weapons do
                    local wDef = weapons[run.weapons[wi].id]
                    if wDef and wDef.requiredPassive == c.id then
                        w = 4
                        break
                    end
                end
            end
        end
        weights[i] = w
        totalW = totalW + w
    end

    local choices = {}
    local take = math_min(3, #cands)
    for _ = 1, take do
        local pickIdx = 1
        if #cands > 1 and run.rng and totalW > 0 then
            local roll = run.rng.NextInt(1, totalW)
            local acc = 0
            for i = 1, #cands do
                acc = acc + weights[i]
                if acc >= roll then
                    pickIdx = i
                    break
                end
            end
        end
        choices[#choices + 1] = cands[pickIdx]
        totalW = totalW - weights[pickIdx]
        local last = #cands
        if pickIdx ~= last then
            cands[pickIdx] = cands[last]
            weights[pickIdx] = weights[last]
        end
        cands[last] = nil
        weights[last] = nil
    end

    local fallbacks = {
        {
            kind = "gold",
            id = "fallback_gold",
            name = "Stronghold Gold Cache",
            description = "Claim +25 Legacy Gold.",
            rank = 1,
            amount = 25,
        },
        {
            kind = "heal",
            id = "fallback_heal",
            name = "Crimson Draught",
            description = "Restore 30 Health immediately.",
            rank = 1,
            amount = 30,
        },
        {
            kind = "gold",
            id = "fallback_bounty",
            name = "Expedition Bounty",
            description = "Claim +15 Legacy Gold and restore 10 Health.",
            rank = 1,
            amount = 15,
            healAmount = 10,
        },
    }
    local fbIdx = 1
    while #choices < 3 and fbIdx <= #fallbacks do
        choices[#choices + 1] = fallbacks[fbIdx]
        fbIdx = fbIdx + 1
    end

    return choices
end

local function applyChestReward(run)
    local data = getData()
    local weapons = data.Weapons or {}
    local passives = data.Passives or {}
    local evolutions = data.Evolutions or {}

    -- Priority 1: Evolve eligible max-rank weapon with paired passive
    for i = 1, #run.weapons do
        local slot = run.weapons[i]
        local def = weapons[slot.id]
        if def and not slot.evolved and slot.rank >= (def.maxRank or 5)
            and def.evolvesTo and def.requiredPassive and run.passiveById[def.requiredPassive] ~= nil then
            local evo = evolutions[def.evolvesTo]
            if evo then
                slot.evolved = true
                slot.evolutionId = evo.id
                return {
                    kind = "evolution",
                    id = evo.id,
                    baseWeaponId = slot.id,
                    name = evo.name,
                    description = evo.description,
                    rank = (def.maxRank or 5) + 1,
                    icon = evo.icon,
                    color = evo.color,
                }
            end
        end
    end

    -- Priority 2: Upgrade an owned weapon or passive
    local cands = {}
    for i = 1, #run.weapons do
        local slot = run.weapons[i]
        local def = weapons[slot.id]
        if def and not slot.evolved and slot.rank < (def.maxRank or 5) then
            cands[#cands + 1] = { kind = "weapon", slot = slot, def = def }
        end
    end
    for i = 1, #run.passives do
        local slot = run.passives[i]
        local def = passives[slot.id]
        if def and slot.rank < (def.maxRank or 5) then
            cands[#cands + 1] = { kind = "passive", slot = slot, def = def }
        end
    end

    if #cands > 0 then
        local idx = run.rng and run.rng.NextInt(1, #cands) or 1
        local pick = cands[idx]
        pick.slot.rank = pick.slot.rank + 1
        if pick.kind == "passive" then
            State.RecomputeStats(run)
        end
        return {
            kind = pick.kind,
            id = pick.def.id,
            name = pick.def.name,
            description = pick.def.description,
            rank = pick.slot.rank,
            icon = pick.def.icon,
            color = pick.def.color,
        }
    end

    -- Priority 3: Gold + Heal fallback
    local bonusGold = math_floor(50 * ((run.stats and run.stats.greedMult) or 1.0))
    run.goldEarned = (run.goldEarned or 0) + bonusGold
    if run.player and run.player.hp > 0 then
        run.player.hp = math_min(run.stats.maxHp or 100, run.player.hp + 20)
    end
    return {
        kind = "gold",
        id = "chest_gold_hoard",
        name = "Stronghold Gold Hoard",
        description = "Claim bonus Legacy Gold and restore 20 Health.",
        rank = 1,
        amount = bonusGold,
    }
end

local EngineMethods = {}
local EngineMeta = { __index = EngineMethods }

function Engine.New(db, seed)
    local boundDb
    if type(db) == "table" then
        boundDb = syncDBInPlace(db)
    else
        boundDb = State.DefaultDB()
    end

    local numSeed = tonumber(seed)
    if not isFinite(numSeed) then
        numSeed = 12345
    end

    local snaps = { makeEmptySnap(), makeEmptySnap() }
    local inst = {
        db = boundDb,
        _baseSeed = numSeed,
        _selectedHeroId = boundDb.selectedHero,
        run = nil,
        _phase = "MENU",
        _runRecorded = false,
        _summary = {
            kills = 0,
            elapsed = 0,
            level = 1,
            goldEarned = 0,
            victory = false,
        },
        _eventBufs = { {}, {} },
        _activeEventBuf = 1,
        _snaps = snaps,
        _snapRefs = { makeSnapRefs(snaps[1]), makeSnapRefs(snaps[2]) },
        _rowCache = { makeRowCache(), makeRowCache() },
        _snapIdx = 1,
    }

    -- Persistent zero-allocation pool snapshot collectors
    local targetList = nil
    local targetCache = nil
    local targetColorCache = nil
    local targetCount = 0

    local function ensureRow(i, rowFactory)
        local row = targetCache[i]
        if not row then
            row = rowFactory()
            targetCache[i] = row
            targetColorCache[i] = row.color
        end
        local col = targetColorCache[i]
        if not col then
            col = { 1, 1, 1, 1 }
            targetColorCache[i] = col
        end
        return row, col
    end

    inst._collectEnemy = function(e)
        targetCount = targetCount + 1
        local row, col = ensureRow(targetCount, preallocEnemyRow)
        scrubExtraKeys(row, ENEMY_ROW_KEYS)
        row.id = e.id
        row.kind = e.kind
        row.enemyId = e.kind
        row.x = e.x
        row.y = e.y
        row.hp = e.hp
        row.maxHp = e.maxHp
        row.radius = e.radius
        row.isElite = e.isElite
        row.isBoss = e.isBoss
        row.color = copyColor(e.color, col)
        row.icon = e.icon
        targetList[targetCount] = row
    end

    inst._collectProjectile = function(p)
        targetCount = targetCount + 1
        local row, col = ensureRow(targetCount, preallocProjectileRow)
        scrubExtraKeys(row, PROJECTILE_ROW_KEYS)
        row.id = p.id
        row.kind = p.kind
        row.x = p.x
        row.y = p.y
        row.radius = p.radius
        row.isEnemy = p.isEnemy
        row.color = copyColor(p.color, col)
        row.icon = p.icon
        targetList[targetCount] = row
    end

    inst._collectZone = function(z)
        targetCount = targetCount + 1
        local row, col = ensureRow(targetCount, preallocZoneRow)
        scrubExtraKeys(row, ZONE_ROW_KEYS)
        row.id = z.id
        row.kind = z.kind
        row.x = z.x
        row.y = z.y
        row.radius = z.radius
        row.visualOnly = z.visualOnly
        row.color = copyColor(z.color, col)
        row.icon = z.icon
        targetList[targetCount] = row
    end

    inst._collectPickup = function(pk)
        targetCount = targetCount + 1
        local row, col = ensureRow(targetCount, preallocPickupRow)
        scrubExtraKeys(row, PICKUP_ROW_KEYS)
        row.id = pk.id
        row.kind = pk.kind
        row.pickupId = pk.pickupId
        row.x = pk.x
        row.y = pk.y
        row.value = pk.value
        row.radius = pk.radius
        row.color = copyColor(pk.color, col)
        row.icon = pk.icon
        targetList[targetCount] = row
    end

    inst._fillPoolSnap = function(poolObj, collectorFn, snapEntry, cacheTbl, colorCacheTbl)
        targetList = snapEntry.active
        targetCache = cacheTbl
        targetColorCache = colorCacheTbl
        targetCount = 0
        if poolObj then
            poolObj:ForEachActive(collectorFn)
        end
        snapEntry.count = targetCount
        scrubArrayTrailingAndExtras(targetList, targetCount)
    end

    setmetatable(inst, EngineMeta)
    return inst
end

function EngineMethods:StartRun(heroId)
    if self.run and self.run.pools then
        if self.run.pools.enemies then self.run.pools.enemies:ReleaseAll() end
        if self.run.pools.projectiles then self.run.pools.projectiles:ReleaseAll() end
        if self.run.pools.zones then self.run.pools.zones:ReleaseAll() end
        if self.run.pools.pickups then self.run.pools.pickups:ReleaseAll() end
    end

    local data = getData()
    local resolvedHeroId = self._selectedHeroId
    if type(heroId) == "string" and type(data.Heroes) == "table" and data.Heroes[heroId] ~= nil then
        resolvedHeroId = heroId
        self._selectedHeroId = heroId
        self.db.selectedHero = heroId
    end

    local rng = Compat.NewRNG(self._baseSeed)
    self.run = State.NewRunState(resolvedHeroId, self.db, rng)
    self.run.pendingChests = 0
    self._selectedHeroId = self.run.heroId

    Compat.Wipe(self._eventBufs[1])
    Compat.Wipe(self._eventBufs[2])
    self._activeEventBuf = 1
    self.run.events = self._eventBufs[1]

    self._runRecorded = false
    self._summary.kills = 0
    self._summary.elapsed = 0
    self._summary.level = 1
    self._summary.goldEarned = 0
    self._summary.victory = false

    self.db.runsPlayed = (self.db.runsPlayed or 0) + 1
    return true
end

function EngineMethods:Step(dt, input)
    local run = self.run
    if not run then
        return
    end
    if run.phase == "GAME_OVER" or run.phase == "VICTORY" then
        if not self._runRecorded then
            finalizeRun(self, run.phase == "VICTORY")
        end
        return
    end
    if run.phase ~= "PLAYING" then
        return
    end
    if not isFinite(dt) or dt <= 0 then
        return
    end
    if dt > MAX_STEP_DT then
        dt = MAX_STEP_DT
    end

    run.elapsed = (run.elapsed or 0) + dt
    local p = run.player
    local stats = run.stats or {}

    if (stats.regen or 0) > 0 and p.hp > 0 and p.hp < (stats.maxHp or 100) then
        p.hp = math_min(stats.maxHp, p.hp + stats.regen * dt)
    end

    local dirX, dirY = 0, 0
    local maxStepDist = nil
    if type(input) == "table" then
        local mx = isFinite(input.moveX) and input.moveX or 0
        local my = isFinite(input.moveY) and input.moveY or 0
        if mx ~= 0 or my ~= 0 then
            dirX, dirY = Compat.Normalize(mx, my)
        elseif input.mouseActive and isFinite(input.targetX) and isFinite(input.targetY) then
            local nx, ny, len = Compat.Normalize(input.targetX - p.x, input.targetY - p.y)
            if len > 4 then
                dirX, dirY = nx, ny
                maxStepDist = len
            end
        end
    end

    if dirX ~= 0 or dirY ~= 0 then
        p.facingX = dirX
        p.facingY = dirY
        local moveSpd = stats.moveSpeed or stats.speed or 170
        local stepDist = moveSpd * dt
        if maxStepDist and maxStepDist < stepDist then
            stepDist = maxStepDist
        end
        p.x = p.x + dirX * stepDist
        p.y = p.y + dirY * stepDist
    end

    local r = p.radius or 14
    local arena = run.arena or State.ARENA
    p.x = Compat.Clamp(p.x, arena.MIN_X + r, arena.MAX_X - r)
    p.y = Compat.Clamp(p.y, arena.MIN_Y + r, arena.MAX_Y - r)

    NS.WaveDirector.Update(run, dt)
    NS.Combat.UpdateWeapons(run, dt)
    NS.Combat.UpdateProjectiles(run, dt)
    NS.Combat.UpdateZones(run, dt)
    NS.Combat.UpdateEnemyCollisions(run, dt)

    if p.hp <= 0 or run.phase == "GAME_OVER" then
        p.hp = 0
        run.phase = "GAME_OVER"
        finalizeRun(self, false)
        return
    end

    if (run.wave and run.wave.finalBossDefeated == true) or run.phase == "VICTORY" then
        run.phase = "VICTORY"
        finalizeRun(self, true)
        return
    end

    NS.Combat.UpdatePickups(run, dt)

    while p.xp >= (p.nextLevelXp or 10) do
        p.xp = p.xp - p.nextLevelXp
        p.level = (p.level or 1) + 1
        p.nextLevelXp = State.XPForNextLevel(p.level)
        run.pendingLevelUps = (run.pendingLevelUps or 0) + 1
    end

    if (run.pendingChests or 0) > 0 then
        run.pendingChests = run.pendingChests - 1
        run.chestReward = nil
        run.phase = "CHEST"
        pushEvent(self, { kind = "chest_open", x = p.x, y = p.y })
    elseif (run.pendingLevelUps or 0) > 0 then
        run.choices = buildChoices(run)
        run.phase = "LEVEL_UP"
        pushEvent(self, { kind = "level_up", level = p.level })
    end
end

function EngineMethods:SelectUpgrade(index)
    local run = self.run
    if not run or run.phase ~= "LEVEL_UP" then
        return false
    end
    local choices = run.choices
    if type(choices) ~= "table" or #choices == 0 then
        return false
    end
    if type(index) ~= "number" or index ~= index or math_floor(index) ~= index or index < 1 or index > #choices then
        return false
    end

    local choice = choices[index]
    local data = getData()
    if choice.kind == "weapon" then
        local slot = run.weaponById[choice.id]
        local def = data.Weapons and data.Weapons[choice.id]
        local maxRank = (def and def.maxRank) or 5
        if slot then
            slot.rank = math_min(maxRank, (slot.rank or 1) + 1)
        else
            local newSlot = {
                id = choice.id,
                rank = 1,
                evolved = false,
                evolutionId = nil,
                cooldownTimer = 0,
                totalDamage = 0,
            }
            run.weapons[#run.weapons + 1] = newSlot
            run.weaponById[choice.id] = newSlot
        end
    elseif choice.kind == "evolution" then
        local slot = choice.baseWeaponId and run.weaponById[choice.baseWeaponId]
        if slot then
            slot.evolved = true
            slot.evolutionId = choice.id
        end
    elseif choice.kind == "passive" then
        local slot = run.passiveById[choice.id]
        local def = data.Passives and data.Passives[choice.id]
        local maxRank = (def and def.maxRank) or 5
        if slot then
            slot.rank = math_min(maxRank, (slot.rank or 1) + 1)
        else
            local newSlot = {
                id = choice.id,
                rank = 1,
            }
            run.passives[#run.passives + 1] = newSlot
            run.passiveById[choice.id] = newSlot
        end
        State.RecomputeStats(run)
    elseif choice.kind == "gold" then
        local greed = (run.stats and run.stats.greedMult) or 1.0
        run.goldEarned = (run.goldEarned or 0) + math_floor((choice.amount or 25) * greed)
        if choice.healAmount and run.player.hp > 0 then
            run.player.hp = math_min(run.stats.maxHp or 100, run.player.hp + choice.healAmount)
        end
    elseif choice.kind == "heal" then
        if run.player.hp > 0 then
            run.player.hp = math_min(run.stats.maxHp or 100, run.player.hp + (choice.amount or 30))
        end
    end

    run.pendingLevelUps = math_max(0, (run.pendingLevelUps or 1) - 1)
    Compat.Wipe(run.choices)

    if run.pendingLevelUps > 0 then
        run.choices = buildChoices(run)
        run.phase = "LEVEL_UP"
    elseif (run.pendingChests or 0) > 0 then
        run.pendingChests = run.pendingChests - 1
        run.chestReward = nil
        run.phase = "CHEST"
        pushEvent(self, { kind = "chest_open", x = run.player.x, y = run.player.y })
    else
        run.phase = "PLAYING"
    end

    pushEvent(self, { kind = "upgrade_selected", upgradeKind = choice.kind, id = choice.id })
    return true
end

function EngineMethods:ClaimChest()
    local run = self.run
    if not run or run.phase ~= "CHEST" then
        return false
    end

    local reward = applyChestReward(run)
    local baseChestGold = math_floor(15 * ((run.stats and run.stats.greedMult) or 1.0))
    run.goldEarned = (run.goldEarned or 0) + baseChestGold
    run.chestReward = reward

    pushEvent(self, { kind = "chest_claimed", reward = reward })

    if (run.pendingChests or 0) > 0 then
        run.pendingChests = run.pendingChests - 1
        run.chestReward = nil
        run.phase = "CHEST"
        pushEvent(self, { kind = "chest_open", x = run.player.x, y = run.player.y })
    elseif (run.pendingLevelUps or 0) > 0 then
        run.choices = buildChoices(run)
        run.phase = "LEVEL_UP"
    else
        run.phase = "PLAYING"
    end

    return true, reward
end

function EngineMethods:TogglePause()
    local run = self.run
    if not run then
        return false
    end
    if run.phase == "PLAYING" then
        run.phase = "PAUSED"
        return true
    elseif run.phase == "PAUSED" then
        run.phase = "PLAYING"
        return true
    end
    return false
end

function EngineMethods:ReturnToMenu()
    if self.run then
        if not self._runRecorded then
            finalizeRun(self, false)
        end
        if self.run.pools then
            if self.run.pools.enemies then self.run.pools.enemies:ReleaseAll() end
            if self.run.pools.projectiles then self.run.pools.projectiles:ReleaseAll() end
            if self.run.pools.zones then self.run.pools.zones:ReleaseAll() end
            if self.run.pools.pickups then self.run.pools.pickups:ReleaseAll() end
        end
        self.run = nil
    end
    self._phase = "MENU"
    return true
end

function EngineMethods:RestartRun()
    if self.run and not self._runRecorded then
        finalizeRun(self, false)
    end
    return self:StartRun(self._selectedHeroId)
end

function EngineMethods:PurchaseBlessing(blessingId)
    if type(blessingId) ~= "string" then
        return false
    end
    local data = getData()
    local def = data.Blessings and data.Blessings[blessingId]
    if type(def) ~= "table" then
        return false
    end
    if type(self.db.blessings) ~= "table" then
        self.db.blessings = {}
    end
    local rank = self.db.blessings[blessingId] or 0
    if type(def.maxRank) == "number" and rank >= def.maxRank then
        return false
    end
    local cost = (def.baseCost or 0) + (def.costStep or 0) * rank
    if (self.db.gold or 0) < cost then
        return false
    end
    self.db.gold = self.db.gold - cost
    self.db.blessings[blessingId] = rank + 1
    return true
end

function EngineMethods:ConsumeEvents()
    local drained = self._eventBufs[self._activeEventBuf]
    local nextBufIdx = 3 - self._activeEventBuf
    self._activeEventBuf = nextBufIdx
    local freshBuf = self._eventBufs[nextBufIdx]
    Compat.Wipe(freshBuf)
    if self.run then
        self.run.events = freshBuf
    end
    return drained
end

function EngineMethods:GetSnapshot()
    local idx = self._snapIdx
    self._snapIdx = 3 - idx
    local snap = self._snaps[idx]
    local refs = self._snapRefs[idx]
    local cache = self._rowCache[idx]
    local run = self.run
    local data = getData()
    local weaponsData = data.Weapons or {}
    local evoData = data.Evolutions or {}
    local passivesData = data.Passives or {}

    if type(snap) ~= "table" then
        snap = refs.snap
        self._snaps[idx] = snap
    end
    scrubExtraKeys(snap, SNAP_KEYS)
    snap.player = refs.player
    scrubExtraKeys(refs.player, PLAYER_KEYS)
    refs.player.weapons = refs.weapons
    refs.player.passives = refs.passives
    snap.arena = refs.arena
    scrubExtraKeys(refs.arena, ARENA_KEYS)
    snap.pools = refs.pools
    scrubExtraKeys(refs.pools, POOLS_KEYS)
    refs.pools.enemies = refs.enemies
    scrubExtraKeys(refs.enemies, POOL_ENTRY_KEYS)
    refs.enemies.active = refs.enemiesActive
    refs.pools.projectiles = refs.projectiles
    scrubExtraKeys(refs.projectiles, POOL_ENTRY_KEYS)
    refs.projectiles.active = refs.projectilesActive
    refs.pools.zones = refs.zones
    scrubExtraKeys(refs.zones, POOL_ENTRY_KEYS)
    refs.zones.active = refs.zonesActive
    refs.pools.pickups = refs.pickups
    scrubExtraKeys(refs.pickups, POOL_ENTRY_KEYS)
    refs.pickups.active = refs.pickupsActive
    snap.hud = refs.hud
    scrubExtraKeys(refs.hud, HUD_KEYS)
    snap.summary = refs.summary
    scrubExtraKeys(refs.summary, SUMMARY_KEYS)
    snap.choices = refs.choices
    snap.events = refs.events

    if not run then
        snap.phase = self._phase or "MENU"
        snap.heroId = self._selectedHeroId
        local sp = snap.player
        sp.x = 0
        sp.y = 0
        sp.facingX = 1
        sp.facingY = 0
        sp.radius = 14
        sp.hp = 100
        sp.maxHp = 100
        sp.speed = 170
        sp.moveSpeed = 170
        sp.damageMult = 1.0
        sp.might = 1.0
        sp.cooldownMult = 1.0
        sp.areaMult = 1.0
        sp.armor = 0
        sp.pickupRadius = 64
        sp.regen = 0
        sp.xpMult = 1.0
        sp.goldMult = 1.0
        sp.greedMult = 1.0
        sp.projectileBonus = 0
        sp.level = 1
        sp.xp = 0
        sp.xpToNext = 10
        sp.gold = self.db.gold or 0
        sp.invincibleTimer = 0
        sp.revivalsRemaining = 0
        scrubArrayTrailingAndExtras(sp.weapons, 0)
        scrubArrayTrailingAndExtras(sp.passives, 0)

        snap.arena.width = State.ARENA.WIDTH
        snap.arena.height = State.ARENA.HEIGHT

        snap.pools.enemies.count = 0
        scrubArrayTrailingAndExtras(snap.pools.enemies.active, 0)
        snap.pools.projectiles.count = 0
        scrubArrayTrailingAndExtras(snap.pools.projectiles.active, 0)
        snap.pools.zones.count = 0
        scrubArrayTrailingAndExtras(snap.pools.zones.active, 0)
        snap.pools.pickups.count = 0
        scrubArrayTrailingAndExtras(snap.pools.pickups.active, 0)

        snap.hud.elapsed = 0
        snap.hud.kills = 0
        snap.hud.level = 1
        snap.hud.gold = self.db.gold or 0
        snap.hud.goldEarned = 0

        scrubArrayTrailingAndExtras(snap.choices, 0)
        snap.chestReward = nil

        snap.summary.kills = self._summary.kills
        snap.summary.elapsed = self._summary.elapsed
        snap.summary.level = self._summary.level
        snap.summary.goldEarned = self._summary.goldEarned
        snap.summary.victory = self._summary.victory
        copyEventsIntoSnap(self._eventBufs[self._activeEventBuf], snap.events, cache)
        return snap
    end

    snap.phase = run.phase
    snap.heroId = run.heroId
    if (run.phase == "VICTORY" or run.phase == "GAME_OVER") and not self._runRecorded then
        finalizeRun(self, run.phase == "VICTORY")
    end

    local rp = run.player
    local rs = run.stats or {}
    local sp = snap.player
    sp.x = rp.x
    sp.y = rp.y
    sp.facingX = rp.facingX
    sp.facingY = rp.facingY
    sp.radius = rp.radius or 14
    sp.hp = rp.hp
    sp.maxHp = rs.maxHp or 100
    sp.speed = rs.speed or rs.moveSpeed or 170
    sp.moveSpeed = sp.speed
    sp.damageMult = rs.might or 1.0
    sp.might = sp.damageMult
    sp.cooldownMult = rs.cooldownMult or 1.0
    sp.areaMult = rs.areaMult or 1.0
    sp.armor = rs.armor or 0
    sp.pickupRadius = rs.pickupRadius or 64
    sp.regen = rs.regen or 0
    sp.xpMult = rs.xpMult or 1.0
    sp.goldMult = rs.greedMult or 1.0
    sp.greedMult = sp.goldMult
    sp.projectileBonus = rs.projectileBonus or 0
    sp.level = rp.level
    sp.xp = rp.xp
    sp.xpToNext = rp.nextLevelXp
    sp.gold = self.db.gold or 0
    sp.invincibleTimer = rp.invulnTimer or 0
    sp.revivalsRemaining = rp.revivalsRemaining or 0

    local wCount = #run.weapons
    for i = 1, wCount do
        local slot = run.weapons[i]
        local row = cache.weapons[i]
        if not row then
            row = preallocWeaponRow()
            cache.weapons[i] = row
            cache.weaponColors[i] = row.color
        end
        local col = cache.weaponColors[i]
        if not col then
            col = { 1, 1, 1, 1 }
            cache.weaponColors[i] = col
        end
        scrubExtraKeys(row, WEAPON_ROW_KEYS)
        local baseDef = weaponsData[slot.id]
        local evoDef = (slot.evolved and slot.evolutionId) and evoData[slot.evolutionId] or nil
        local activeDef = evoDef or baseDef
        row.id = slot.id
        row.name = activeDef and activeDef.name or slot.id
        row.rank = slot.rank
        row.evolved = slot.evolved == true
        row.isEvolved = row.evolved
        row.evolutionId = slot.evolutionId
        row.icon = activeDef and activeDef.icon or nil
        row.color = copyColor(activeDef and activeDef.color or nil, col)
        row.totalDamage = slot.totalDamage or 0
        sp.weapons[i] = row
    end
    scrubArrayTrailingAndExtras(sp.weapons, wCount)

    local pCount = #run.passives
    for i = 1, pCount do
        local slot = run.passives[i]
        local row = cache.passives[i]
        if not row then
            row = preallocPassiveRow()
            cache.passives[i] = row
            cache.passiveColors[i] = row.color
        end
        local col = cache.passiveColors[i]
        if not col then
            col = { 1, 1, 1, 1 }
            cache.passiveColors[i] = col
        end
        scrubExtraKeys(row, PASSIVE_ROW_KEYS)
        local def = passivesData[slot.id]
        row.id = slot.id
        row.name = def and def.name or slot.id
        row.rank = slot.rank
        row.icon = def and def.icon or nil
        row.color = copyColor(def and def.color or nil, col)
        sp.passives[i] = row
    end
    scrubArrayTrailingAndExtras(sp.passives, pCount)

    snap.arena.width = (run.arena and run.arena.WIDTH) or State.ARENA.WIDTH
    snap.arena.height = (run.arena and run.arena.HEIGHT) or State.ARENA.HEIGHT

    local pools = run.pools or {}
    self._fillPoolSnap(pools.enemies, self._collectEnemy, snap.pools.enemies, cache.enemies, cache.enemyColors)
    self._fillPoolSnap(pools.projectiles, self._collectProjectile, snap.pools.projectiles, cache.projectiles, cache.projectileColors)
    self._fillPoolSnap(pools.zones, self._collectZone, snap.pools.zones, cache.zones, cache.zoneColors)
    self._fillPoolSnap(pools.pickups, self._collectPickup, snap.pools.pickups, cache.pickups, cache.pickupColors)

    snap.hud.elapsed = run.elapsed or 0
    snap.hud.kills = run.kills or 0
    snap.hud.level = rp.level or 1
    snap.hud.gold = self.db.gold or 0
    snap.hud.goldEarned = math_floor(run.goldEarned or 0)

    local cList = run.choices or {}
    local cCount = #cList
    for i = 1, cCount do
        local ch = cList[i]
        local row = cache.choices[i]
        if not row then
            row = preallocChoiceRow()
            cache.choices[i] = row
            cache.choiceColors[i] = row.color
        end
        local col = cache.choiceColors[i]
        if not col then
            col = { 1, 1, 1, 1 }
            cache.choiceColors[i] = col
        end
        scrubExtraKeys(row, CHOICE_ROW_KEYS)
        row.kind = ch.kind
        row.id = ch.id
        row.baseWeaponId = ch.baseWeaponId
        row.name = ch.name
        row.description = ch.description
        row.rank = ch.rank
        row.icon = ch.icon
        row.color = copyColor(ch.color, col)
        snap.choices[i] = row
    end
    scrubArrayTrailingAndExtras(snap.choices, cCount)

    if type(run.chestReward) == "table" then
        snap.chestReward = copyChestReward(run.chestReward, cache.chestReward, cache.chestRewardColor)
    else
        snap.chestReward = nil
    end

    if self._runRecorded then
        snap.summary.kills = self._summary.kills
        snap.summary.elapsed = self._summary.elapsed
        snap.summary.level = self._summary.level
        snap.summary.goldEarned = self._summary.goldEarned
        snap.summary.victory = self._summary.victory
    else
        snap.summary.kills = run.kills or 0
        snap.summary.elapsed = run.elapsed or 0
        snap.summary.level = rp.level or 1
        snap.summary.goldEarned = math_floor(run.goldEarned or 0)
        snap.summary.victory = (run.phase == "VICTORY")
    end

    copyEventsIntoSnap(self._eventBufs[self._activeEventBuf], snap.events, cache)
    return snap
end
