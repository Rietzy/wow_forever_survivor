local addonName, NS = ...
if type(NS) ~= "table" then
    NS = {}
end
NS.Combat = NS.Combat or {}
local Combat = NS.Combat

local Compat = NS.Compat
local State = NS.State

local type = type
local pairs = pairs
local ipairs = ipairs
local math_floor = math.floor
local math_max = math.max
local math_min = math.min
local math_abs = math.abs
local math_sqrt = math.sqrt
local math_cos = math.cos
local math_sin = math.sin
local math_atan2 = math.atan2
local math_pi = math.pi
local math_huge = math.huge
local table_sort = table.sort

local TWO_PI = 2 * math_pi
local MAX_EVENTS = 200

local scratchEnemies = {}
local scratchEnemyCount = 0
local scratchVisited = {}
local scratchOrbitalRelease = {}
local scratchOrbitalReleaseCount = 0
local oldestVisualZone = nil

local function findOldestVisualZone(existing)
    if existing.visualOnly and (not oldestVisualZone or (existing.id or 0) < (oldestVisualZone.id or 0)) then
        oldestVisualZone = existing
    end
end

local function getData()
    return NS.Data or {}
end

local function isFinite(v)
    return type(v) == "number" and v == v and v < math_huge and v > -math_huge
end

local function safeNum(v, fallback)
    if isFinite(v) then
        return v
    end
    return fallback or 0
end

local function nextId(run)
    local id = run.nextEntityId or 1
    run.nextEntityId = id + 1
    return id
end

local function pushEvent(run, ev)
    if type(run) ~= "table" or type(run.events) ~= "table" then
        return
    end
    local n = #run.events
    if n < MAX_EVENTS then
        run.events[n + 1] = ev
    end
end

local function collectEnemyCallback(e)
    scratchEnemyCount = scratchEnemyCount + 1
    scratchEnemies[scratchEnemyCount] = e
end

local function collectActiveEnemies(run)
    local prevCount = scratchEnemyCount
    scratchEnemyCount = 0
    if run and run.pools and run.pools.enemies then
        run.pools.enemies:ForEachActive(collectEnemyCallback)
    end
    for i = scratchEnemyCount + 1, prevCount do
        scratchEnemies[i] = nil
    end
    return scratchEnemyCount
end

local function clearVisited()
    for k in pairs(scratchVisited) do
        scratchVisited[k] = nil
    end
end

local function clearActiveEnemySlow(e)
    e.slowMult = 1.0
end

local function magnetizeXpPickup(p)
    if p.kind == "xp" then
        p.magnetized = true
    end
end

local function resolveWeaponSpec(slot)
    if type(slot) ~= "table" then
        return nil, nil, nil
    end
    local data = getData()
    if slot.evolved and slot.evolutionId and type(data.Evolutions) == "table" then
        local evo = data.Evolutions[slot.evolutionId]
        if evo and type(evo.stats) == "table" then
            return evo, evo.stats, evo.id
        end
    end
    if type(data.Weapons) == "table" then
        local def = data.Weapons[slot.id]
        if def and type(def.ranks) == "table" then
            local r = Compat.Clamp(math_floor(slot.rank or 1), 1, def.maxRank or 5)
            return def, def.ranks[r], def.id
        end
    end
    return nil, nil, nil
end

local function xpTierFromId(pickupId)
    if pickupId == "xp_small" then
        return 1
    elseif pickupId == "xp_medium" then
        return 2
    elseif pickupId == "xp_large" then
        return 3
    end
    return nil
end

local function xpIdFromValue(val)
    if val >= 15 then
        return "xp_large", 3
    elseif val >= 4 then
        return "xp_medium", 2
    end
    return "xp_small", 1
end

local function resolvePickupDef(kind, value)
    local data = getData()
    local defs = data.Pickups or {}
    local pickupId = kind
    if kind == "xp" then
        pickupId = xpIdFromValue(value or 1)
    elseif type(kind) ~= "string" then
        pickupId = "xp_small"
    end
    local def = defs[pickupId]
    if def then
        return pickupId, def
    end
    if xpTierFromId(pickupId) ~= nil then
        local fallbackId = xpIdFromValue(value or 1)
        return fallbackId, defs[fallbackId]
    end
    return pickupId, nil
end

local function damagePlayer(run, rawAmount)
    local player = run.player
    if not player then
        return false
    end
    if (player.invulnTimer or 0) > 0 or run.phase == "GAME_OVER" or run.phase == "VICTORY" then
        return false
    end
    local armor = (run.stats and run.stats.armor) or 0
    local dmg = math_max(1, math_floor(safeNum(rawAmount, 1) - armor + 0.5))
    player.hp = math_max(0, (player.hp or 0) - dmg)
    player.invulnTimer = 1.00
    pushEvent(run, { kind = "player_hit", amount = dmg, x = player.x, y = player.y })

    -- Push overlapping enemies slightly away on hit so player is not permanently body-pinned
    if player.hp > 0 and run.pools and run.pools.enemies then
        local arena = run.arena or State.ARENA
        local centerX = (arena.MIN_X + arena.MAX_X) * 0.5
        local centerY = (arena.MIN_Y + arena.MAX_Y) * 0.5
        local pushRadSq = ((player.radius or 14) + 56) ^ 2
        run.pools.enemies:ForEachActive(function(e)
            if not e.isBoss then
                local dx = e.x - player.x
                local dy = e.y - player.y
                local d2 = dx * dx + dy * dy
                if d2 <= pushRadSq then
                    local nx, ny, d = Compat.Normalize(dx, dy)
                    if d == 0 then
                        local inX, inY, inD = Compat.Normalize(centerX - player.x, centerY - player.y)
                        if inD > 0 then
                            nx, ny = inX, inY
                        else
                            nx, ny = 1, 0
                        end
                    end
                    local r = e.radius or 12
                    local minX = arena.MIN_X + r
                    local maxX = arena.MAX_X - r
                    local minY = arena.MIN_Y + r
                    local maxY = arena.MAX_Y - r
                    if (nx > 0 and e.x >= maxX - r * 2) or (nx < 0 and e.x <= minX + r * 2) then
                        nx = -nx
                    end
                    if (ny > 0 and e.y >= maxY - r * 2) or (ny < 0 and e.y <= minY + r * 2) then
                        ny = -ny
                    end
                    e.knockVX = (e.knockVX or 0) + nx * 240
                    e.knockVY = (e.knockVY or 0) + ny * 240
                end
            end
        end)
    end

    if player.hp <= 0 then
        if (player.revivalsRemaining or 0) > 0 then
            player.revivalsRemaining = player.revivalsRemaining - 1
            local maxHp = (run.stats and run.stats.maxHp) or 100
            player.hp = math_max(1, math_floor(maxHp * 0.5))
            player.invulnTimer = 2.0
            pushEvent(run, { kind = "revive", hp = player.hp, x = player.x, y = player.y })
        else
            run.phase = "GAME_OVER"
            pushEvent(run, { kind = "game_over", kills = run.kills or 0, elapsed = run.elapsed or 0 })
        end
    end
    return true
end

function Combat.SpawnPickup(run, kind, x, y, value)
    if type(run) ~= "table" or not run.pools or not run.pools.pickups then
        return nil
    end
    local pickupsPool = run.pools.pickups
    local val = safeNum(value, nil)
    if val ~= nil and val <= 0 then
        val = nil
    end
    local pickupId, def = resolvePickupDef(kind, val or 1)
    local tier = xpTierFromId(pickupId)
    local semanticKind = (def and def.kind) or (tier ~= nil and "xp") or pickupId

    if val == nil then
        if semanticKind == "xp" then
            if tier == 3 then
                val = 18
            elseif tier == 2 then
                val = 5
            else
                val = 1
            end
        elseif semanticKind == "heal" then
            val = 25
        elseif semanticKind == "gold" then
            val = 5
        else
            val = 1
        end
    end

    if pickupsPool:IsFull() then
        local oldest1, oldest2 = nil, nil
        local evictFallback = nil
        pickupsPool:ForEachActive(function(existing)
            if existing.tier ~= nil then
                if not oldest1
                    or existing.tier < oldest1.tier
                    or (existing.tier == oldest1.tier and (existing.spawnSeq or 0) < (oldest1.spawnSeq or 0)) then
                    oldest2 = oldest1
                    oldest1 = existing
                elseif not oldest2
                    or existing.tier < oldest2.tier
                    or (existing.tier == oldest2.tier and (existing.spawnSeq or 0) < (oldest2.spawnSeq or 0)) then
                    oldest2 = existing
                end
            elseif semanticKind == "chest" and (existing.kind == "gold" or existing.kind == "heal") then
                if not evictFallback or (existing.spawnSeq or 0) < (evictFallback.spawnSeq or 0) then
                    evictFallback = existing
                end
            end
        end)

        if oldest1 and oldest2 then
            local mergedVal = (oldest1.value or 1) + (oldest2.value or 1)
            local mergedId, mergedTier = xpIdFromValue(mergedVal)
            local data = getData()
            local mergedDef = data.Pickups and data.Pickups[mergedId]
            oldest1.value = mergedVal
            oldest1.pickupId = mergedId
            oldest1.tier = mergedTier
            oldest1.kind = "xp"
            if mergedDef then
                oldest1.color = mergedDef.color
                oldest1.icon = mergedDef.icon
            end
            pickupsPool:Release(oldest2)
        elseif oldest1 and semanticKind == "xp" then
            local mergedVal = (oldest1.value or 1) + val
            local mergedId, mergedTier = xpIdFromValue(mergedVal)
            local data = getData()
            local mergedDef = data.Pickups and data.Pickups[mergedId]
            oldest1.value = mergedVal
            oldest1.pickupId = mergedId
            oldest1.tier = mergedTier
            oldest1.kind = "xp"
            if mergedDef then
                oldest1.color = mergedDef.color
                oldest1.icon = mergedDef.icon
            end
            return oldest1
        elseif evictFallback then
            pickupsPool:Release(evictFallback)
        else
            return nil
        end
    end

    local p = pickupsPool:Acquire()
    if not p then
        return nil
    end

    local arena = run.arena or State.ARENA
    local cx = Compat.Clamp(safeNum(x, 0), arena.MIN_X + 16, arena.MAX_X - 16)
    local cy = Compat.Clamp(safeNum(y, 0), arena.MIN_Y + 16, arena.MAX_Y - 16)
    local id = nextId(run)

    p.id = id
    p.pickupId = pickupId
    p.kind = semanticKind
    p.tier = tier
    p.x = cx
    p.y = cy
    p.value = val
    p.radius = (semanticKind == "chest" and 16) or 10
    p.magnetized = false
    p.spawnSeq = id
    p.color = def and def.color or nil
    p.icon = def and def.icon or nil
    return p
end

function Combat.DamageEnemy(run, enemy, amount, knockX, knockY, sourceWeaponId)
    if type(run) ~= "table" or type(enemy) ~= "table" then
        return false, 0
    end
    local enemiesPool = run.pools and run.pools.enemies
    if not enemiesPool or not enemiesPool:IsActive(enemy) then
        return false, 0
    end
    if (enemy.hp or 0) <= 0 then
        return false, 0
    end
    if not isFinite(amount) or amount <= 0 then
        return false, 0
    end

    local dmg = math_max(1, math_floor(amount + 0.5))
    enemy.hp = enemy.hp - dmg
    enemy.hitFlashTimer = 0.12
    run.totalDamageDealt = (run.totalDamageDealt or 0) + dmg

    if sourceWeaponId ~= nil then
        local slot = run.weaponById and run.weaponById[sourceWeaponId]
        if not slot and type(run.weapons) == "table" then
            for i = 1, #run.weapons do
                local w = run.weapons[i]
                if w and w.evolutionId == sourceWeaponId then
                    slot = w
                    break
                end
            end
        end
        if slot then
            slot.totalDamage = (slot.totalDamage or 0) + dmg
        end
    end

    local kScale = enemy.isBoss and 0.15 or (enemy.isElite and 0.45 or 1.0)
    local kx = safeNum(knockX, 0) * kScale
    local ky = safeNum(knockY, 0) * kScale
    enemy.knockVX = (enemy.knockVX or 0) + kx
    enemy.knockVY = (enemy.knockVY or 0) + ky

    pushEvent(run, {
        kind = "damage",
        amount = dmg,
        x = enemy.x,
        y = enemy.y,
        weaponId = sourceWeaponId,
    })

    if enemy.hp <= 0 then
        local ex = enemy.x or 0
        local ey = enemy.y or 0
        local xpVal = enemy.xp or 1
        local dropsChest = enemy.dropsChest == true
        local triggersVictory = enemy.triggersVictory == true
        local eKind = enemy.kind

        run.kills = (run.kills or 0) + 1
        enemiesPool:Release(enemy)

        local gemId = xpIdFromValue(xpVal)
        Combat.SpawnPickup(run, gemId, ex, ey, xpVal)

        if dropsChest then
            Combat.SpawnPickup(run, "chest", ex + 12, ey, 1)
        end

        if run.rng and type(run.rng.NextFloat) == "function" then
            local roll = run.rng.NextFloat()
            if roll < 0.020 then
                Combat.SpawnPickup(run, "magnet", ex - 10, ey, 1)
            elseif roll < 0.050 then
                Combat.SpawnPickup(run, "heal", ex - 10, ey, 25)
            elseif roll < 0.080 then
                Combat.SpawnPickup(run, "gold", ex - 10, ey, 5)
            end
        end

        if triggersVictory then
            if run.wave then
                run.wave.finalBossDefeated = true
            end
            run.phase = "VICTORY"
            pushEvent(run, { kind = "victory", enemyKind = eKind, x = ex, y = ey })
        end

        pushEvent(run, { kind = "enemy_killed", enemyKind = eKind, x = ex, y = ey })
        return true, dmg
    end

    return false, dmg
end

local function findNearestEnemyIndex(px, py, enemyCount, excludeVisited)
    local bestIdx = nil
    local bestD2 = math_huge
    for i = 1, enemyCount do
        local e = scratchEnemies[i]
        if e and (e.hp or 0) > 0 and (not excludeVisited or not scratchVisited[e.id]) then
            local d2 = Compat.DistSq(px, py, e.x, e.y)
            if d2 < bestD2 then
                bestD2 = d2
                bestIdx = i
            end
        end
    end
    return bestIdx, bestD2
end

local sortOriginX, sortOriginY = 0, 0
local function sortByDistSq(a, b)
    local da = Compat.DistSq(sortOriginX, sortOriginY, a.x, a.y)
    local db = Compat.DistSq(sortOriginX, sortOriginY, b.x, b.y)
    return da < db
end

function Combat.UpdateWeapons(run, dt)
    if type(run) ~= "table" or type(run.weapons) ~= "table" or not run.player then
        return
    end
    if not isFinite(dt) or dt <= 0 then
        return
    end

    local player = run.player
    local stats = run.stats or {}
    local pools = run.pools or {}
    local enemiesPool = pools.enemies
    local projPool = pools.projectiles
    local zonesPool = pools.zones
    local arena = run.arena or State.ARENA

    local might = stats.might or 1.0
    local cooldownMult = stats.cooldownMult or 1.0
    local areaMult = stats.areaMult or 1.0
    local bonus = stats.projectileBonus or 0
    local fx, fy = Compat.Normalize(player.facingX or 1, player.facingY or 0)
    if fx == 0 and fy == 0 then
        fx, fy = 1, 0
    end
    local baseAngle = math_atan2(fy, fx)

    for wi = 1, #run.weapons do
        local slot = run.weapons[wi]
        if slot then
            local def, wStats, sourceId = resolveWeaponSpec(slot)
            if def and wStats then
                if def.pattern == "orbital" then
                    slot.orbitPhase = ((slot.orbitPhase or 0) + (wStats.speed or 2.6) * dt) % TWO_PI
                end

                slot.cooldownTimer = (slot.cooldownTimer or 0) - dt
                if slot.cooldownTimer <= 0 then
                    local enemyCount = collectActiveEnemies(run)
                    slot.cooldownTimer = math_max(0.05, (wStats.cooldown or 1.0) * cooldownMult)

                    local dmg = (wStats.damage or 10) * might
                    local count = math_max(1, math_floor((wStats.count or 1) + bonus))
                    local knockback = wStats.knockback or 0
                    local pattern = def.pattern

                    if pattern == "cleave" then
                        local radius = (wStats.area or 72) * areaMult
                        local cosHalf = 0.15
                        local pointBlankSq = ((player.radius or 14) + 14) ^ 2
                        local anyHit = false
                        local cleaveBaseAngle = baseAngle
                        if count == 1 and enemyCount > 0 then
                            local nearIdx, nearD2 = findNearestEnemyIndex(player.x, player.y, enemyCount, false)
                            if nearIdx and nearD2 <= (radius + 32) ^ 2 then
                                local ne = scratchEnemies[nearIdx]
                                local ndx, ndy, nd = Compat.Normalize(ne.x - player.x, ne.y - player.y)
                                if nd > 0 then
                                    cleaveBaseAngle = math_atan2(ndy, ndx)
                                end
                            end
                        end

                        clearVisited()
                        for arcIdx = 1, count do
                            local angle
                            if arcIdx == 1 then
                                angle = cleaveBaseAngle
                            elseif arcIdx == 2 and count == 2 then
                                angle = cleaveBaseAngle + math_pi
                            else
                                angle = cleaveBaseAngle + (arcIdx - 1) * (TWO_PI / count)
                            end
                            local ax, ay = math_cos(angle), math_sin(angle)

                            if zonesPool and zonesPool:GetActiveCount() < zonesPool:GetCapacity() - 8 then
                                local slash = zonesPool:Acquire()
                                if slash then
                                    slash.id = nextId(run)
                                    slash.kind = "cleave_arc"
                                    slash.visualOnly = true
                                    slash.x = player.x + ax * (radius * 0.45)
                                    slash.y = player.y + ay * (radius * 0.45)
                                    slash.radius = radius * 0.65
                                    slash.angle = angle
                                    slash.ttl = wStats.duration or 0.20
                                    slash.color = def.color
                                end
                            end

                            for ei = 1, enemyCount do
                                local enemy = scratchEnemies[ei]
                                if enemy and (enemy.id == nil or not scratchVisited[enemy.id])
                                    and enemiesPool and enemiesPool:IsActive(enemy) and (enemy.hp or 0) > 0 then
                                    local dx = enemy.x - player.x
                                    local dy = enemy.y - player.y
                                    local d2 = dx * dx + dy * dy
                                    local hitR = radius + (enemy.radius or 12)
                                    if d2 <= hitR * hitR then
                                        local nx, ny, dist = Compat.Normalize(dx, dy)
                                        local dot = (dist > 0) and (nx * ax + ny * ay) or 1
                                        if dot >= cosHalf or d2 <= pointBlankSq then
                                            if enemy.id ~= nil then
                                                scratchVisited[enemy.id] = true
                                            end
                                            local kDirX = (dist > 0) and nx or ax
                                            local kDirY = (dist > 0) and ny or ay
                                            Combat.DamageEnemy(run, enemy, dmg, kDirX * knockback, kDirY * knockback, sourceId)
                                            anyHit = true
                                        end
                                    end
                                end
                            end
                        end
                        clearVisited()

                        if anyHit and def.mechanic == "lifesteal_on_hit" and (def.lifestealPerCast or 0) > 0 then
                            if player.hp > 0 then
                                player.hp = math_min(stats.maxHp or 100, player.hp + def.lifestealPerCast)
                            end
                        end

                    elseif pattern == "projectile" then
                        if projPool then
                            if enemyCount > 1 then
                                sortOriginX, sortOriginY = player.x, player.y
                                table_sort(scratchEnemies, sortByDistSq)
                            end
                            for i = 1, count do
                                local proj = projPool:Acquire()
                                if not proj then
                                    break
                                end
                                local dx, dy
                                if enemyCount > 0 then
                                    local targetIdx = ((i - 1) % enemyCount) + 1
                                    local t = scratchEnemies[targetIdx]
                                    dx, dy = Compat.Normalize(t.x - player.x, t.y - player.y)
                                    if dx == 0 and dy == 0 then
                                        dx, dy = fx, fy
                                    end
                                    if i > enemyCount then
                                        local ang = math_atan2(dy, dx) + (i - enemyCount) * 0.14 * ((i % 2 == 0) and 1 or -1)
                                        dx, dy = math_cos(ang), math_sin(ang)
                                    end
                                else
                                    local ang = baseAngle + (i - (count + 1) * 0.5) * 0.22
                                    dx, dy = math_cos(ang), math_sin(ang)
                                end
                                local spd = wStats.speed or 340
                                proj.id = nextId(run)
                                proj.kind = "projectile"
                                proj.pattern = "projectile"
                                proj.isEnemy = false
                                proj.x = player.x
                                proj.y = player.y
                                proj.vx = dx * spd
                                proj.vy = dy * spd
                                proj.radius = (wStats.area or 10) * areaMult
                                proj.damage = dmg
                                proj.pierceRemaining = wStats.pierce or 1
                                proj.knockback = knockback
                                proj.ttl = wStats.duration or 1.60
                                proj.age = 0
                                proj.weaponId = sourceId
                                proj.color = def.color
                                proj.mechanic = def.mechanic
                                proj.burstRadius = def.burstRadius
                            end
                        end

                    elseif pattern == "orbital" then
                        if projPool then
                            local prevRel = scratchOrbitalReleaseCount
                            scratchOrbitalReleaseCount = 0
                            projPool:ForEachActive(function(existing)
                                if existing.pattern == "orbital" and existing.slotBaseId == slot.id then
                                    scratchOrbitalReleaseCount = scratchOrbitalReleaseCount + 1
                                    scratchOrbitalRelease[scratchOrbitalReleaseCount] = existing
                                end
                            end)
                            for ri = 1, scratchOrbitalReleaseCount do
                                projPool:Release(scratchOrbitalRelease[ri])
                                scratchOrbitalRelease[ri] = nil
                            end
                            for ri = scratchOrbitalReleaseCount + 1, prevRel do
                                scratchOrbitalRelease[ri] = nil
                            end
                            scratchOrbitalReleaseCount = 0

                            local orbitR = (wStats.area or 68) * areaMult
                            local orbHitR = (def.orbRadius or 14) * math_max(1.0, 0.5 + 0.5 * areaMult)
                            local baseOrbAngle = slot.orbitPhase or 0
                            local ttl = (def.mechanic == "permanent_orbit")
                                and (math_max(wStats.duration or 3.0, (wStats.cooldown or 3.0) * cooldownMult) + 0.25)
                                or (wStats.duration or 2.8)
                            for i = 1, count do
                                local proj = projPool:Acquire()
                                if not proj then
                                    break
                                end
                                local ang = baseOrbAngle + (i - 1) * (TWO_PI / count)
                                proj.id = nextId(run)
                                proj.kind = "orbital"
                                proj.pattern = "orbital"
                                proj.isEnemy = false
                                proj.slotBaseId = slot.id
                                proj.weaponId = sourceId
                                proj.angle = ang
                                proj.angularSpeed = wStats.speed or 2.6
                                proj.orbitRadius = orbitR
                                proj.x = player.x + math_cos(ang) * orbitR
                                proj.y = player.y + math_sin(ang) * orbitR
                                proj.radius = orbHitR
                                proj.damage = dmg
                                proj.knockback = knockback
                                proj.hitCooldown = def.hitCooldown or 0.45
                                proj.ttl = ttl
                                proj.age = 0
                                proj.color = def.color
                            end
                        end

                    elseif pattern == "zone" then
                        if zonesPool then
                            local zoneR = (wStats.area or 62) * areaMult
                            local tickInt = def.tickInterval or 0.50
                            local nearIdx, nearD2 = findNearestEnemyIndex(player.x, player.y, enemyCount, false)
                            for i = 1, count do
                                if zonesPool:IsFull() then
                                    oldestVisualZone = nil
                                    zonesPool:ForEachActive(findOldestVisualZone)
                                    if oldestVisualZone then
                                        local toRelease = oldestVisualZone
                                        oldestVisualZone = nil
                                        zonesPool:Release(toRelease)
                                    end
                                end
                                local zone = zonesPool:Acquire()
                                if not zone then
                                    break
                                end
                                local zx, zy = player.x, player.y
                                if i == 1 then
                                    if nearIdx and nearD2 <= 180 * 180 then
                                        zx = scratchEnemies[nearIdx].x
                                        zy = scratchEnemies[nearIdx].y
                                    end
                                else
                                    local dist = run.rng and run.rng.Range(70, 150) or 100
                                    local ang = (i - 2) * (TWO_PI / math_max(1, count - 1)) + (run.rng and run.rng.Range(-0.3, 0.3) or 0)
                                    zx = player.x + math_cos(ang) * dist
                                    zy = player.y + math_sin(ang) * dist
                                end
                                zx = Compat.Clamp(zx, arena.MIN_X + 24, arena.MAX_X - 24)
                                zy = Compat.Clamp(zy, arena.MIN_Y + 24, arena.MAX_Y - 24)
                                zone.id = nextId(run)
                                zone.kind = "ground_zone"
                                zone.visualOnly = false
                                zone.x = zx
                                zone.y = zy
                                zone.radius = zoneR
                                zone.damage = dmg
                                zone.knockback = knockback
                                zone.tickInterval = tickInt
                                zone.tickTimer = 0
                                zone.ttl = wStats.duration or 2.20
                                zone.weaponId = sourceId
                                zone.color = def.color
                                zone.slowFactor = def.slowFactor or 0
                            end
                        end

                    elseif pattern == "chain" then
                        if enemyCount > 0 then
                            local jumpRange = (wStats.area or 220) * areaMult
                            local jumpRangeSq = jumpRange * jumpRange
                            local maxBounces = wStats.pierce or 3
                            clearVisited()

                            for _ = 1, count do
                                local startIdx, startD2 = findNearestEnemyIndex(player.x, player.y, enemyCount, true)
                                if not startIdx or startD2 > jumpRangeSq then
                                    startIdx, startD2 = findNearestEnemyIndex(player.x, player.y, enemyCount, false)
                                end
                                if not startIdx or startD2 > jumpRangeSq then
                                    break
                                end

                                local prevX, prevY = player.x, player.y
                                local cur = scratchEnemies[startIdx]
                                for _ = 1, maxBounces do
                                    if not cur or not enemiesPool or not enemiesPool:IsActive(cur) or (cur.hp or 0) <= 0 then
                                        break
                                    end
                                    scratchVisited[cur.id] = true
                                    local cx, cy = cur.x, cur.y
                                    local nx, ny, d = Compat.Normalize(cx - prevX, cy - prevY)
                                    if d == 0 then
                                        nx, ny = fx, fy
                                    end
                                    Combat.DamageEnemy(run, cur, dmg, nx * knockback, ny * knockback, sourceId)
                                    pushEvent(run, {
                                        kind = "chain_arc",
                                        x1 = prevX,
                                        y1 = prevY,
                                        x2 = cx,
                                        y2 = cy,
                                        ttl = wStats.duration or 0.22,
                                        color = def.color,
                                    })

                                    if def.mechanic == "overload_split" then
                                        local splitIdx, splitD2 = findNearestEnemyIndex(cx, cy, enemyCount, true)
                                        if splitIdx and splitD2 <= (jumpRange * 0.6) ^ 2 then
                                            local splitTarget = scratchEnemies[splitIdx]
                                            if splitTarget and enemiesPool:IsActive(splitTarget) and (splitTarget.hp or 0) > 0 then
                                                scratchVisited[splitTarget.id] = true
                                                local sx, sy = splitTarget.x, splitTarget.y
                                                local snx, sny, sd = Compat.Normalize(sx - cx, sy - cy)
                                                if sd == 0 then snx, sny = nx, ny end
                                                Combat.DamageEnemy(run, splitTarget, dmg * 0.5, snx * knockback * 0.5, sny * knockback * 0.5, sourceId)
                                                pushEvent(run, {
                                                    kind = "chain_arc",
                                                    x1 = cx,
                                                    y1 = cy,
                                                    x2 = sx,
                                                    y2 = sy,
                                                    ttl = wStats.duration or 0.22,
                                                    color = def.color,
                                                })
                                            end
                                        end
                                    end

                                    local nextIdx, nextD2 = findNearestEnemyIndex(cx, cy, enemyCount, true)
                                    if nextIdx and nextD2 <= jumpRangeSq then
                                        prevX, prevY = cx, cy
                                        cur = scratchEnemies[nextIdx]
                                    else
                                        cur = nil
                                        break
                                    end
                                end
                            end
                            clearVisited()
                        end

                    elseif pattern == "boomerang" then
                        if projPool then
                            local aimAngle = baseAngle
                            if enemyCount > 0 then
                                local nearIdx = findNearestEnemyIndex(player.x, player.y, enemyCount, false)
                                if nearIdx then
                                    local t = scratchEnemies[nearIdx]
                                    local dx, dy, d = Compat.Normalize(t.x - player.x, t.y - player.y)
                                    if d > 0 then
                                        aimAngle = math_atan2(dy, dx)
                                    end
                                end
                            end
                            local dur = wStats.duration or 1.60
                            for i = 1, count do
                                local proj = projPool:Acquire()
                                if not proj then
                                    break
                                end
                                local ang = aimAngle + (i - (count + 1) * 0.5) * 0.30
                                proj.id = nextId(run)
                                proj.kind = "boomerang"
                                proj.pattern = "boomerang"
                                proj.isEnemy = false
                                proj.x = player.x
                                proj.y = player.y
                                proj.dirX = math_cos(ang)
                                proj.dirY = math_sin(ang)
                                proj.speed = wStats.speed or 320
                                proj.radius = (wStats.area or 16) * areaMult
                                proj.damage = dmg
                                proj.knockback = knockback
                                proj.ttl = dur
                                proj.maxDuration = dur
                                proj.returnTime = dur * 0.45
                                proj.age = 0
                                proj.returning = false
                                proj.turnResetDone = false
                                proj.hitCooldown = 0.35
                                proj.weaponId = sourceId
                                proj.color = def.color
                            end
                        end
                    end
                end
            end
        end
    end
end

function Combat.UpdateProjectiles(run, dt)
    if type(run) ~= "table" or not run.pools or not run.pools.projectiles or not run.player then
        return
    end
    if not isFinite(dt) or dt <= 0 then
        return
    end

    local projPool = run.pools.projectiles
    local enemiesPool = run.pools.enemies
    local zonesPool = run.pools.zones
    local player = run.player
    local arena = run.arena or State.ARENA
    local areaMult = (run.stats and run.stats.areaMult) or 1.0
    local enemyCount = collectActiveEnemies(run)

    projPool:ForEachActive(function(proj)
        proj.age = (proj.age or 0) + dt
        proj.ttl = (proj.ttl or 0) - dt
        if proj.ttl <= 0 then
            projPool:Release(proj)
            return
        end

        if proj.pattern == "orbital" then
            proj.angle = (proj.angle or 0) + (proj.angularSpeed or 2.6) * dt
            local r = proj.orbitRadius or 70
            proj.x = player.x + math_cos(proj.angle) * r
            proj.y = player.y + math_sin(proj.angle) * r
        elseif proj.pattern == "boomerang" then
            local retT = proj.returnTime or 0.72
            if proj.age < retT then
                local spd = (proj.speed or 320) * (1 - 0.35 * (proj.age / retT))
                proj.x = proj.x + (proj.dirX or 1) * spd * dt
                proj.y = proj.y + (proj.dirY or 0) * spd * dt
                local edgePad = 20
                if proj.x <= arena.MIN_X - edgePad or proj.x >= arena.MAX_X + edgePad
                    or proj.y <= arena.MIN_Y - edgePad or proj.y >= arena.MAX_Y + edgePad then
                    proj.x = Compat.Clamp(proj.x, arena.MIN_X - edgePad, arena.MAX_X + edgePad)
                    proj.y = Compat.Clamp(proj.y, arena.MIN_Y - edgePad, arena.MAX_Y + edgePad)
                    proj.age = retT
                end
            else
                if not proj.turnResetDone then
                    proj.returning = true
                    proj.turnResetDone = true
                    if proj.hitTimers then
                        Compat.Wipe(proj.hitTimers)
                    end
                end
                local dx, dy, dist = Compat.Normalize(player.x - proj.x, player.y - proj.y)
                local playerSpd = (run.stats and run.stats.moveSpeed) or 170
                local retSpd = math_max((proj.speed or 320) * 1.5, playerSpd + (proj.speed or 320) * 0.9)
                local step = retSpd * dt
                if dist <= step + (player.radius or 14) then
                    projPool:Release(proj)
                    return
                end
                proj.x = proj.x + dx * step
                proj.y = proj.y + dy * step
            end
        else
            proj.x = (proj.x or 0) + (proj.vx or 0) * dt
            proj.y = (proj.y or 0) + (proj.vy or 0) * dt
        end

        if proj.pattern ~= "orbital" and proj.pattern ~= "boomerang" and not proj.returning then
            local margin = 120
            if proj.x < arena.MIN_X - margin or proj.x > arena.MAX_X + margin
                or proj.y < arena.MIN_Y - margin or proj.y > arena.MAX_Y + margin then
                projPool:Release(proj)
                return
            end
        end

        if proj.isEnemy == true then
            local hitR = (proj.radius or 7) + (player.radius or 14)
            if Compat.DistSq(proj.x, proj.y, player.x, player.y) <= hitR * hitR then
                damagePlayer(run, proj.damage or 10)
                projPool:Release(proj)
                return
            end
        else
            local pRadius = proj.radius or 10
            for ei = 1, enemyCount do
                local enemy = scratchEnemies[ei]
                if enemy and enemiesPool and enemiesPool:IsActive(enemy) and (enemy.hp or 0) > 0 then
                    local hitR = pRadius + (enemy.radius or 12)
                    if Compat.DistSq(proj.x, proj.y, enemy.x, enemy.y) <= hitR * hitR then
                        local hitTimers = proj.hitTimers
                        local eId = enemy.id
                        if not hitTimers or (hitTimers[eId] or 0) <= run.elapsed then
                            local kx, ky
                            if proj.pattern == "orbital" then
                                local nx, ny, d = Compat.Normalize(enemy.x - player.x, enemy.y - player.y)
                                if d == 0 then
                                    nx, ny = math_cos(proj.angle or 0), math_sin(proj.angle or 0)
                                end
                                kx = nx * (proj.knockback or 0)
                                ky = ny * (proj.knockback or 0)
                            elseif proj.pattern == "boomerang" then
                                local nx, ny, d = Compat.Normalize(enemy.x - proj.x, enemy.y - proj.y)
                                if d == 0 then
                                    nx, ny = proj.dirX or 1, proj.dirY or 0
                                end
                                kx = nx * (proj.knockback or 0)
                                ky = ny * (proj.knockback or 0)
                            else
                                local nx, ny, d = Compat.Normalize(proj.vx or 1, proj.vy or 0)
                                if d == 0 then nx, ny = 1, 0 end
                                kx = nx * (proj.knockback or 0)
                                ky = ny * (proj.knockback or 0)
                            end

                            local hitX, hitY = enemy.x, enemy.y
                            Combat.DamageEnemy(run, enemy, proj.damage or 10, kx, ky, proj.weaponId)

                            if proj.mechanic == "explosive_pierce" then
                                local bRadius = (proj.burstRadius or 36) * areaMult
                                local bRadSq = bRadius * bRadius
                                local burstDmg = math_max(1, math_floor((proj.damage or 10) * 0.5 + 0.5))
                                for bi = 1, enemyCount do
                                    local other = scratchEnemies[bi]
                                    if other and other.id ~= eId and enemiesPool:IsActive(other) and (other.hp or 0) > 0 then
                                        if Compat.DistSq(hitX, hitY, other.x, other.y) <= bRadSq then
                                            Combat.DamageEnemy(run, other, burstDmg, 0, 0, proj.weaponId)
                                        end
                                    end
                                end
                                if zonesPool and zonesPool:GetActiveCount() < zonesPool:GetCapacity() - 8 then
                                    local bz = zonesPool:Acquire()
                                    if bz then
                                        bz.id = nextId(run)
                                        bz.kind = "burst_flash"
                                        bz.visualOnly = true
                                        bz.x = hitX
                                        bz.y = hitY
                                        bz.radius = bRadius
                                        bz.ttl = 0.16
                                        bz.color = proj.color
                                    end
                                end
                            end

                            if proj.pattern == "orbital" or proj.pattern == "boomerang" then
                                if not hitTimers then
                                    hitTimers = {}
                                    proj.hitTimers = hitTimers
                                end
                                hitTimers[eId] = run.elapsed + (proj.hitCooldown or 0.35)
                            else
                                proj.pierceRemaining = (proj.pierceRemaining or 1) - 1
                                if proj.pierceRemaining <= 0 then
                                    projPool:Release(proj)
                                    break
                                else
                                    if not hitTimers then
                                        hitTimers = {}
                                        proj.hitTimers = hitTimers
                                    end
                                    hitTimers[eId] = math_huge
                                end
                            end
                        end
                    end
                end
            end
        end
    end)
end

function Combat.UpdateZones(run, dt)
    if type(run) ~= "table" or not run.pools or not run.pools.zones then
        return
    end
    if not isFinite(dt) or dt <= 0 then
        return
    end

    local zonesPool = run.pools.zones
    local enemiesPool = run.pools.enemies
    if enemiesPool then
        enemiesPool:ForEachActive(clearActiveEnemySlow)
    end
    local enemyCount = collectActiveEnemies(run)

    zonesPool:ForEachActive(function(zone)
        zone.ttl = (zone.ttl or 0) - dt
        if zone.ttl <= 0 then
            zonesPool:Release(zone)
            return
        end
        if zone.visualOnly then
            return
        end

        local hasSlow = (zone.slowFactor or 0) > 0
        zone.tickTimer = (zone.tickTimer or 0) - dt
        local doTick = zone.tickTimer <= 0
        if doTick then
            local interval = zone.tickInterval or 0.50
            zone.tickTimer = zone.tickTimer + interval
            if zone.tickTimer < 0 then
                zone.tickTimer = interval
            end
        end

        if hasSlow or doTick then
            local zRad = zone.radius or 60
            for ei = 1, enemyCount do
                local enemy = scratchEnemies[ei]
                if enemy and enemiesPool and enemiesPool:IsActive(enemy) and (enemy.hp or 0) > 0 then
                    local hitR = zRad + (enemy.radius or 12)
                    if Compat.DistSq(zone.x, zone.y, enemy.x, enemy.y) <= hitR * hitR then
                        if hasSlow then
                            enemy.slowMult = math_min(enemy.slowMult or 1.0, 1.0 - zone.slowFactor)
                        end
                        if doTick then
                            local nx, ny, d = Compat.Normalize(enemy.x - zone.x, enemy.y - zone.y)
                            if d == 0 then nx, ny = 1, 0 end
                            local kb = zone.knockback or 0
                            Combat.DamageEnemy(run, enemy, zone.damage or 10, nx * kb, ny * kb, zone.weaponId)
                        end
                    end
                end
            end
        end
    end)
end

function Combat.UpdateEnemyCollisions(run, dt)
    if type(run) ~= "table" or not run.player or not run.pools or not run.pools.enemies then
        return
    end
    if not isFinite(dt) or dt <= 0 then
        return
    end

    local player = run.player
    local arena = run.arena or State.ARENA
    local projPool = run.pools.projectiles

    if (player.invulnTimer or 0) > 0 then
        player.invulnTimer = math_max(0, player.invulnTimer - dt)
    end

    local n = collectActiveEnemies(run)
    local decay = math_max(0, 1 - 10 * dt)

    -- Pass 1: AI chase, ranged attacks, knockback & hit flash decay
    for i = 1, n do
        local e = scratchEnemies[i]
        if (e.hitFlashTimer or 0) > 0 then
            e.hitFlashTimer = math_max(0, e.hitFlashTimer - dt)
        end

        local dx, dy, dist = Compat.Normalize(player.x - e.x, player.y - e.y)
        local speedMult = e.slowMult or 1.0
        local moveScale = 1.0

        local ranged = e.ranged
        if ranged then
            if dist <= (ranged.range or 260) then
                e.rangedTimer = (e.rangedTimer or ranged.cooldown or 2.5) - dt
                if e.rangedTimer <= 0 then
                    e.rangedTimer = ranged.cooldown or 2.5
                    if projPool and projPool:GetActiveCount() < projPool:GetCapacity() - 20 then
                        local bolt = projPool:Acquire()
                        if bolt then
                            local bSpd = ranged.projectileSpeed or 190
                            local bx, by = dx, dy
                            if bx == 0 and by == 0 then bx = 1 end
                            bolt.id = nextId(run)
                            bolt.kind = "enemy_bolt"
                            bolt.pattern = "projectile"
                            bolt.isEnemy = true
                            bolt.x = e.x
                            bolt.y = e.y
                            bolt.vx = bx * bSpd
                            bolt.vy = by * bSpd
                            bolt.radius = ranged.projectileRadius or 7
                            bolt.damage = ranged.projectileDamage or 10
                            bolt.ttl = ((ranged.range or 260) * 1.6) / bSpd
                            bolt.age = 0
                            bolt.color = ranged.color
                        end
                    end
                end
                if dist <= (ranged.range or 260) * 0.65 then
                    moveScale = 0.25
                else
                    moveScale = 0.65
                end
            end
        end

        local kvx = e.knockVX or 0
        local kvy = e.knockVY or 0
        local spd = (e.speed or 70) * speedMult * moveScale
        e.x = e.x + (dx * spd + kvx) * dt
        e.y = e.y + (dy * spd + kvy) * dt
        e.knockVX = kvx * decay
        e.knockVY = kvy * decay
    end

    -- Pass 2: Soft separation between enemies
    for i = 1, n - 1 do
        local a = scratchEnemies[i]
        local ar = a.radius or 12
        local wa = a.isBoss and 0.1 or 1.0
        for j = i + 1, n do
            local b = scratchEnemies[j]
            local minDist = ar + (b.radius or 12)
            local dx = b.x - a.x
            local dy = b.y - a.y
            local dSq = dx * dx + dy * dy
            if dSq < minDist * minDist then
                local nx, ny, d = Compat.Normalize(dx, dy)
                if d == 0 then
                    nx, ny = 1, 0
                end
                local overlap = minDist - d
                local wb = b.isBoss and 0.1 or 1.0
                local wSum = wa + wb
                local pushA = overlap * (wa / wSum)
                local pushB = overlap * (wb / wSum)
                a.x = a.x - nx * pushA
                a.y = a.y - ny * pushA
                b.x = b.x + nx * pushB
                b.y = b.y + ny * pushB
            end
        end
    end

    -- Pass 3: Arena clamp & player contact damage
    local pRad = player.radius or 14
    for i = 1, n do
        local e = scratchEnemies[i]
        local r = e.radius or 12
        e.x = Compat.Clamp(e.x, arena.MIN_X + r, arena.MAX_X - r)
        e.y = Compat.Clamp(e.y, arena.MIN_Y + r, arena.MAX_Y - r)
        local contactR = r + pRad
        if Compat.DistSq(e.x, e.y, player.x, player.y) <= contactR * contactR then
            if (player.invulnTimer or 0) <= 0 then
                damagePlayer(run, e.damage or 8)
            end
        end
        scratchEnemies[i] = nil
    end
    scratchEnemyCount = 0
end

function Combat.UpdatePickups(run, dt)
    if type(run) ~= "table" or not run.player or not run.pools or not run.pools.pickups then
        return
    end
    if not isFinite(dt) or dt <= 0 then
        return
    end

    local player = run.player
    local stats = run.stats or {}
    local pickupsPool = run.pools.pickups
    local magnetSq = (stats.pickupRadius or 64) ^ 2
    local collectSq = ((player.radius or 14) + 14) ^ 2
    local pullSpeed = math_max(380, (stats.moveSpeed or 170) * 2.3)

    pickupsPool:ForEachActive(function(p)
        local dSq = Compat.DistSq(p.x, p.y, player.x, player.y)
        if p.kind ~= "chest" and dSq <= magnetSq then
            p.magnetized = true
        end

        if p.magnetized then
            local dx, dy, d = Compat.Normalize(player.x - p.x, player.y - p.y)
            local step = pullSpeed * dt
            if d <= step then
                p.x = player.x
                p.y = player.y
                dSq = 0
            else
                p.x = p.x + dx * step
                p.y = p.y + dy * step
                dSq = Compat.DistSq(p.x, p.y, player.x, player.y)
            end
        end

        if dSq <= collectSq then
            if p.kind == "xp" then
                local xpGain = math_max(1, math_floor((p.value or 1) * (stats.xpMult or 1.0) + 0.5))
                player.xp = (player.xp or 0) + xpGain
                while player.xp >= (player.nextLevelXp or 10) do
                    player.xp = player.xp - player.nextLevelXp
                    player.level = (player.level or 1) + 1
                    player.nextLevelXp = State.XPForNextLevel(player.level)
                    run.pendingLevelUps = (run.pendingLevelUps or 0) + 1
                end
            elseif p.kind == "heal" then
                local healAmt = math_max(0, p.value or 25)
                if player.hp > 0 then
                    player.hp = math_min(stats.maxHp or 100, player.hp + healAmt)
                end
                pushEvent(run, { kind = "heal", amount = healAmt })
            elseif p.kind == "gold" then
                local g = math_max(1, math_floor((p.value or 5) * (stats.greedMult or 1.0) + 0.5))
                run.goldEarned = (run.goldEarned or 0) + g
                pushEvent(run, { kind = "gold", amount = g })
            elseif p.kind == "magnet" then
                pickupsPool:ForEachActive(magnetizeXpPickup)
                pushEvent(run, { kind = "magnet" })
            elseif p.kind == "chest" then
                run.pendingChests = (run.pendingChests or 0) + 1
                pushEvent(run, { kind = "chest_pickup" })
            end
            pickupsPool:Release(p)
        end
    end)
end
