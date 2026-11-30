local addonName, NS = ...
if type(NS) ~= "table" then
    NS = {}
end
NS.State = NS.State or {}
local State = NS.State

local Compat = NS.Compat
local Pool = NS.Pool

local type = type
local pairs = pairs
local ipairs = ipairs
local math_floor = math.floor
local math_max = math.max
local math_huge = math.huge

State.CAPS = {
    ENEMIES = 140,
    PROJECTILES = 160,
    ZONES = 32,
    PICKUPS = 150,
    FCT = 40,
}

State.ARENA = {
    WIDTH = 2400,
    HEIGHT = 2400,
    MIN_X = -1200,
    MAX_X = 1200,
    MIN_Y = -1200,
    MAX_Y = 1200,
}

State.MAX_WEAPON_SLOTS = 6
State.MAX_PASSIVE_SLOTS = 6
State.SCHEMA_VERSION = 1
State.MIN_COOLDOWN_MULT = 0.25
State.MAX_COOLDOWN_MULT = 2.0

local function isFiniteNumber(val)
    return type(val) == "number" and val == val and val ~= math_huge and val ~= -math_huge
end

local function sanitizeInt(val, defaultVal, minVal)
    if not isFiniteNumber(val) then
        return defaultVal
    end
    local floored = math_floor(val)
    local minBound = minVal or 0
    if floored < minBound then
        return defaultVal
    end
    return floored
end

local function sanitizeFloat(val, defaultVal, minVal, maxVal)
    if not isFiniteNumber(val) then
        return defaultVal
    end
    if minVal ~= nil and val < minVal then
        return minVal
    end
    if maxVal ~= nil and val > maxVal then
        return maxVal
    end
    return val
end

local function getData()
    return NS.Data or {}
end

local function getFirstHeroId()
    local data = getData()
    if type(data.HeroOrder) == "table" and type(data.HeroOrder[1]) == "string" then
        return data.HeroOrder[1]
    end
    if type(data.Heroes) == "table" then
        for id in pairs(data.Heroes) do
            if type(id) == "string" then
                return id
            end
        end
    end
    return "windshaper"
end

local function findHero(heroId)
    if type(heroId) ~= "string" then
        return nil
    end
    local data = getData()
    if type(data.Heroes) == "table" then
        return data.Heroes[heroId]
    end
    return nil
end

function State.DefaultDB()
    local data = getData()
    local blessings = {}
    if type(data.Blessings) == "table" then
        for id in pairs(data.Blessings) do
            if type(id) == "string" then
                blessings[id] = 0
            end
        end
    end

    local selectedHero = getFirstHeroId()
    local unlockedHeroes = {}
    if type(data.HeroOrder) == "table" then
        for _, id in ipairs(data.HeroOrder) do
            unlockedHeroes[id] = true
        end
    elseif type(data.Heroes) == "table" then
        for id in pairs(data.Heroes) do
            unlockedHeroes[id] = true
        end
    end
    unlockedHeroes[selectedHero] = true

    return {
        version = State.SCHEMA_VERSION,
        gold = 0,
        blessings = blessings,
        unlockedHeroes = unlockedHeroes,
        selectedHero = selectedHero,
        bestRun = {
            time = 0,
            kills = 0,
            level = 1,
            heroId = nil,
        },
        runsPlayed = 0,
        victories = 0,
        settings = {
            inputMode = "keyboard",
            soundEnabled = true,
            windowPos = nil,
            scale = 1.0,
        },
    }
end

function State.MergeDB(saved)
    local out = State.DefaultDB()
    if type(saved) ~= "table" then
        return out
    end

    local data = getData()

    out.version = State.SCHEMA_VERSION
    out.gold = sanitizeInt(saved.gold, out.gold, 0)
    out.runsPlayed = sanitizeInt(saved.runsPlayed, out.runsPlayed, 0)
    out.victories = sanitizeInt(saved.victories, out.victories, 0)

    if type(saved.selectedHero) == "string" and findHero(saved.selectedHero) ~= nil then
        out.selectedHero = saved.selectedHero
    end

    if type(saved.blessings) == "table" then
        local blessingDefs = data.Blessings
        for id, rank in pairs(saved.blessings) do
            if type(id) == "string" and isFiniteNumber(rank) and rank >= 0 then
                local cleanRank = math_floor(rank)
                local def = type(blessingDefs) == "table" and blessingDefs[id] or nil
                if def then
                    if type(def.maxRank) == "number" and cleanRank > def.maxRank then
                        cleanRank = def.maxRank
                    end
                    out.blessings[id] = cleanRank
                elseif out.blessings[id] ~= nil then
                    out.blessings[id] = cleanRank
                end
            end
        end
    end

    if type(saved.unlockedHeroes) == "table" then
        for id, unlocked in pairs(saved.unlockedHeroes) do
            if type(id) == "string" and unlocked == true then
                out.unlockedHeroes[id] = true
            end
        end
    end
    out.unlockedHeroes[out.selectedHero] = true

    if type(saved.bestRun) == "table" then
        local br = saved.bestRun
        out.bestRun.time = sanitizeFloat(br.time, out.bestRun.time, 0, nil)
        out.bestRun.kills = sanitizeInt(br.kills, out.bestRun.kills, 0)
        out.bestRun.level = sanitizeInt(br.level, out.bestRun.level, 1)
        if type(br.heroId) == "string" then
            out.bestRun.heroId = br.heroId
        end
    end

    if type(saved.settings) == "table" then
        local s = saved.settings
        if s.inputMode == "keyboard" or s.inputMode == "mouse" then
            out.settings.inputMode = s.inputMode
        end
        if type(s.soundEnabled) == "boolean" then
            out.settings.soundEnabled = s.soundEnabled
        end
        if isFiniteNumber(s.scale) then
            out.settings.scale = Compat.Clamp(s.scale, 0.5, 2.0)
        end
        if type(s.windowPos) == "table" and isFiniteNumber(s.windowPos.x) and isFiniteNumber(s.windowPos.y) then
            out.settings.windowPos = {
                point = type(s.windowPos.point) == "string" and s.windowPos.point or "CENTER",
                relPoint = type(s.windowPos.relPoint) == "string" and s.windowPos.relPoint or "CENTER",
                x = s.windowPos.x,
                y = s.windowPos.y,
            }
        end
    end

    return out
end

function State.XPForNextLevel(level)
    local lv = sanitizeInt(level, 1, 1)
    local d = lv - 1
    if d <= 1 then
        return 10 + d * 9
    end
    return math_floor(10 + d * 7.5 + (d * d) * 0.85)
end

local function applySingleModifier(acc, statKey, delta)
    if type(statKey) ~= "string" or not isFiniteNumber(delta) then
        return
    end
    if statKey == "maxHp" then
        acc.maxHp = acc.maxHp + delta
    elseif statKey == "moveSpeed" or statKey == "speed" then
        acc.baseMoveSpeed = acc.baseMoveSpeed + delta
    elseif statKey == "moveSpeedMult" or statKey == "speedMult" then
        acc.moveSpeedMult = acc.moveSpeedMult + delta
    elseif statKey == "might" then
        acc.might = acc.might + delta
    elseif statKey == "cooldownMult" then
        acc.cooldownMult = acc.cooldownMult + delta
    elseif statKey == "cooldownReduction" then
        acc.cooldownMult = acc.cooldownMult - delta
    elseif statKey == "areaMult" then
        acc.areaMult = acc.areaMult + delta
    elseif statKey == "projectileBonus" or statKey == "amountBonus" then
        acc.projectileBonus = acc.projectileBonus + delta
    elseif statKey == "armor" then
        acc.armor = acc.armor + delta
    elseif statKey == "pickupRadius" then
        acc.basePickupRadius = acc.basePickupRadius + delta
    elseif statKey == "pickupRadiusMult" or statKey == "pickupMult" then
        acc.pickupRadiusMult = acc.pickupRadiusMult + delta
    elseif statKey == "regen" then
        acc.regen = acc.regen + delta
    elseif statKey == "xpMult" then
        acc.xpMult = acc.xpMult + delta
    elseif statKey == "greedMult" then
        acc.greedMult = acc.greedMult + delta
    elseif statKey == "revivals" then
        acc.revivals = acc.revivals + delta
    end
end

local function applyDefModifiers(acc, def, rank)
    if type(def) ~= "table" or not isFiniteNumber(rank) or rank <= 0 then
        return
    end
    if type(def.stat) == "string" and isFiniteNumber(def.perRank) then
        applySingleModifier(acc, def.stat, def.perRank * rank)
    end
    if type(def.modifiers) == "table" then
        for k, v in pairs(def.modifiers) do
            if isFiniteNumber(v) then
                applySingleModifier(acc, k, v * rank)
            end
        end
    end
    if type(def.perRank) == "table" then
        for k, v in pairs(def.perRank) do
            if isFiniteNumber(v) then
                applySingleModifier(acc, k, v * rank)
            end
        end
    end
end

function State.RecomputeStats(run)
    if type(run) ~= "table" then
        return nil
    end

    local oldMaxHp = (type(run.stats) == "table" and isFiniteNumber(run.stats.maxHp) and run.stats.maxHp) or 0
    local prevHp = (type(run.player) == "table" and isFiniteNumber(run.player.hp) and run.player.hp) or 0

    local acc = {
        maxHp = 100,
        baseMoveSpeed = 170,
        moveSpeedMult = 1.0,
        might = 1.0,
        cooldownMult = 1.0,
        areaMult = 1.0,
        projectileBonus = 0,
        armor = 0,
        basePickupRadius = 64,
        pickupRadiusMult = 1.0,
        regen = 0,
        xpMult = 1.0,
        greedMult = 1.0,
        revivals = 0,
    }

    local hero = findHero(run.heroId)
    local heroStats = hero and (hero.stats or hero.baseStats) or nil
    if type(heroStats) == "table" then
        if isFiniteNumber(heroStats.maxHp) then acc.maxHp = heroStats.maxHp end
        if isFiniteNumber(heroStats.moveSpeed) then
            acc.baseMoveSpeed = heroStats.moveSpeed
        elseif isFiniteNumber(heroStats.speed) then
            acc.baseMoveSpeed = heroStats.speed
        end
        if isFiniteNumber(heroStats.might) then acc.might = heroStats.might end
        if isFiniteNumber(heroStats.cooldownMult) then acc.cooldownMult = heroStats.cooldownMult end
        if isFiniteNumber(heroStats.areaMult) then acc.areaMult = heroStats.areaMult end
        if isFiniteNumber(heroStats.projectileBonus) then
            acc.projectileBonus = heroStats.projectileBonus
        elseif isFiniteNumber(heroStats.amountBonus) then
            acc.projectileBonus = heroStats.amountBonus
        end
        if isFiniteNumber(heroStats.armor) then acc.armor = heroStats.armor end
        if isFiniteNumber(heroStats.pickupRadius) then acc.basePickupRadius = heroStats.pickupRadius end
        if isFiniteNumber(heroStats.regen) then acc.regen = heroStats.regen end
        if isFiniteNumber(heroStats.xpMult) then acc.xpMult = heroStats.xpMult end
        if isFiniteNumber(heroStats.greedMult) then acc.greedMult = heroStats.greedMult end
        if isFiniteNumber(heroStats.revivals) then acc.revivals = heroStats.revivals end
    end

    local data = getData()
    local blessingDefs = data.Blessings
    if type(run.db) == "table" and type(run.db.blessings) == "table" and type(blessingDefs) == "table" then
        for id, rank in pairs(run.db.blessings) do
            if isFiniteNumber(rank) and rank > 0 and blessingDefs[id] ~= nil then
                applyDefModifiers(acc, blessingDefs[id], math_floor(rank))
            end
        end
    end

    local passiveDefs = data.Passives
    if type(run.passives) == "table" and type(passiveDefs) == "table" then
        for _, slot in ipairs(run.passives) do
            if type(slot) == "table" and type(slot.id) == "string" and isFiniteNumber(slot.rank) and slot.rank > 0 then
                local def = passiveDefs[slot.id]
                if def ~= nil then
                    applyDefModifiers(acc, def, math_floor(slot.rank))
                end
            end
        end
    end

    local moveSpeed = math_max(40, acc.baseMoveSpeed * math_max(0.25, acc.moveSpeedMult))
    local pickupRadius = math_max(16, acc.basePickupRadius * math_max(0.25, acc.pickupRadiusMult))
    local projBonus = math_max(0, math_floor(acc.projectileBonus))

    local stats = run.stats or {}
    stats.maxHp = math_max(1, math_floor(acc.maxHp))
    stats.moveSpeed = moveSpeed
    stats.speed = moveSpeed
    stats.might = math_max(0.1, acc.might)
    stats.cooldownMult = Compat.Clamp(acc.cooldownMult, State.MIN_COOLDOWN_MULT, State.MAX_COOLDOWN_MULT)
    stats.areaMult = math_max(0.25, acc.areaMult)
    stats.projectileBonus = projBonus
    stats.amountBonus = projBonus
    stats.armor = math_max(0, acc.armor)
    stats.pickupRadius = pickupRadius
    stats.regen = math_max(0, acc.regen)
    stats.xpMult = math_max(0.1, acc.xpMult)
    stats.greedMult = math_max(0.1, acc.greedMult)
    stats.revivals = math_max(0, math_floor(acc.revivals))
    run.stats = stats

    if type(run.player) == "table" then
        if oldMaxHp > 0 and stats.maxHp > oldMaxHp and prevHp > 0 then
            run.player.hp = prevHp + (stats.maxHp - oldMaxHp)
        end
        run.player.hp = Compat.Clamp(run.player.hp, 0, stats.maxHp)
    end

    return stats
end

function State.NewRunState(heroId, db, rng)
    local cleanDb = (type(db) == "table") and db or State.DefaultDB()
    local resolvedHeroId = heroId or cleanDb.selectedHero or getFirstHeroId()
    local hero = findHero(resolvedHeroId)
    if hero == nil then
        resolvedHeroId = getFirstHeroId()
        hero = findHero(resolvedHeroId)
    end

    local resolvedRng = rng or Compat.NewRNG(1)
    local startingWeaponId = (hero and hero.startingWeapon) or "tempest_glaive"
    local startingWeaponSlot = {
        id = startingWeaponId,
        rank = 1,
        evolved = false,
        evolutionId = nil,
        cooldownTimer = 0,
        totalDamage = 0,
    }

    local run = {
        heroId = resolvedHeroId,
        db = cleanDb,
        rng = resolvedRng,
        phase = "PLAYING",
        elapsed = 0,
        kills = 0,
        goldEarned = 0,
        totalDamageDealt = 0,
        pendingLevelUps = 0,
        choices = {},
        chestReward = nil,
        events = {},
        nextEntityId = 1,
        arena = {
            WIDTH = State.ARENA.WIDTH,
            HEIGHT = State.ARENA.HEIGHT,
            MIN_X = State.ARENA.MIN_X,
            MAX_X = State.ARENA.MAX_X,
            MIN_Y = State.ARENA.MIN_Y,
            MAX_Y = State.ARENA.MAX_Y,
        },
        player = {
            x = 0,
            y = 0,
            facingX = 1,
            facingY = 0,
            radius = (hero and hero.radius) or 14,
            hp = 100,
            invulnTimer = 0,
            regenAccum = 0,
            level = 1,
            xp = 0,
            nextLevelXp = State.XPForNextLevel(1),
            revivalsRemaining = 0,
        },
        weapons = { startingWeaponSlot },
        weaponById = { [startingWeaponId] = startingWeaponSlot },
        maxWeaponSlots = State.MAX_WEAPON_SLOTS,
        passives = {},
        passiveById = {},
        maxPassiveSlots = State.MAX_PASSIVE_SLOTS,
        pools = {
            enemies = Pool.New(State.CAPS.ENEMIES, nil, Compat.Wipe, true),
            projectiles = Pool.New(State.CAPS.PROJECTILES, nil, Compat.Wipe, true),
            zones = Pool.New(State.CAPS.ZONES, nil, Compat.Wipe, true),
            pickups = Pool.New(State.CAPS.PICKUPS, nil, Compat.Wipe, true),
        },
        wave = {
            currentWaveIndex = 1,
            spawnAccum = 0,
            eliteTimer = 0,
            miniBossSpawned = false,
            finalBossSpawned = false,
            finalBossDefeated = false,
            endlessMode = false,
            triggeredEvents = {},
        },
        stats = nil,
    }

    State.RecomputeStats(run)
    run.player.hp = run.stats.maxHp
    run.player.revivalsRemaining = run.stats.revivals

    return run
end
