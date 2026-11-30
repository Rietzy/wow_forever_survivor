local addonName, NS = ...
if type(NS) ~= "table" then
    NS = {}
end
NS.WaveDirector = NS.WaveDirector or {}
local WaveDirector = NS.WaveDirector

local Compat = NS.Compat
local State = NS.State

local type = type
local math_floor = math.floor
local math_max = math.max
local math_min = math.min
local math_cos = math.cos
local math_sin = math.sin
local math_pi = math.pi
local math_huge = math.huge

local TWO_PI = 2 * math_pi
local MAX_EVENTS = 200

local function getData()
    return NS.Data or {}
end

local function isFinite(v)
    return type(v) == "number" and v == v and v < math_huge and v > -math_huge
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

local function computeSpawnPos(run, radius)
    local data = getData()
    local waves = data.Waves or {}
    local player = run.player or { x = 0, y = 0 }
    local arena = run.arena or State.ARENA
    local rMin = waves.SpawnRingMin or 460
    local rMax = waves.SpawnRingMax or 530
    local angle = run.rng and run.rng.Range(0, TWO_PI) or 0
    local dist = run.rng and run.rng.Range(rMin, rMax) or rMin

    local minX = arena.MIN_X + radius
    local maxX = arena.MAX_X - radius
    local minY = arena.MIN_Y + radius
    local maxY = arena.MAX_Y - radius

    local sx = player.x + math_cos(angle) * dist
    local sy = player.y + math_sin(angle) * dist

    if sx > maxX then
        sx = maxX - (sx - maxX)
    elseif sx < minX then
        sx = minX + (minX - sx)
    end

    if sy > maxY then
        sy = maxY - (sy - maxY)
    elseif sy < minY then
        sy = minY + (minY - sy)
    end

    sx = Compat.Clamp(sx, minX, maxX)
    sy = Compat.Clamp(sy, minY, maxY)

    if Compat.DistSq(sx, sy, player.x, player.y) < 240 * 240 then
        local opp = angle + math_pi
        sx = player.x + math_cos(opp) * dist
        sy = player.y + math_sin(opp) * dist
        if sx > maxX then
            sx = maxX - (sx - maxX)
        elseif sx < minX then
            sx = minX + (minX - sx)
        end
        if sy > maxY then
            sy = maxY - (sy - maxY)
        elseif sy < minY then
            sy = minY + (minY - sy)
        end
        sx = Compat.Clamp(sx, minX, maxX)
        sy = Compat.Clamp(sy, minY, maxY)
    end
    return sx, sy
end

local function spawnEnemy(run, enemyId, hpScale, speedScale, dropsChestOverride, triggersVictoryOverride)
    local data = getData()
    local enemiesDef = data.Enemies
    if type(enemiesDef) ~= "table" then
        return nil
    end
    local def = enemiesDef[enemyId]
    if type(def) ~= "table" then
        return nil
    end
    local enemiesPool = run.pools and run.pools.enemies
    if not enemiesPool then
        return nil
    end

    local isPriority = (def.isBoss == true) or (def.isElite == true) or (triggersVictoryOverride == true)
    if enemiesPool:IsFull() then
        if isPriority then
            local player = run.player or { x = 0, y = 0 }
            local farthest = nil
            local bestD2 = -1
            enemiesPool:ForEachActive(function(existing)
                if not existing.isBoss and not existing.isElite and not existing.triggersVictory then
                    local d2 = Compat.DistSq(existing.x, existing.y, player.x, player.y)
                    if d2 > bestD2 then
                        bestD2 = d2
                        farthest = existing
                    end
                end
            end)
            if farthest then
                enemiesPool:Release(farthest)
            else
                return nil
            end
        else
            return nil
        end
    end

    local e = enemiesPool:Acquire()
    if not e then
        return nil
    end

    local rad = def.radius or 12
    local sx, sy = computeSpawnPos(run, rad)
    local id = run.nextEntityId or 1
    run.nextEntityId = id + 1

    local maxHp = math_max(1, math_floor((def.hp or 10) * (hpScale or 1.0) + 0.5))
    e.id = id
    e.kind = def.id or enemyId
    e.name = def.name
    e.role = def.role
    e.x = sx
    e.y = sy
    e.radius = rad
    e.maxHp = maxHp
    e.hp = maxHp
    e.speed = (def.speed or 75) * (speedScale or 1.0)
    e.damage = def.damage or 8
    e.xp = def.xp or 1
    e.isElite = def.isElite == true
    e.isBoss = def.isBoss == true
    if dropsChestOverride ~= nil then
        e.dropsChest = dropsChestOverride == true
    else
        e.dropsChest = def.dropsChest == true
    end
    if triggersVictoryOverride ~= nil then
        e.triggersVictory = triggersVictoryOverride == true
    else
        e.triggersVictory = def.triggersVictory == true
    end
    e.ranged = def.ranged
    e.rangedTimer = def.ranged and ((def.ranged.cooldown or 2.0) * 0.5) or nil
    e.knockVX = 0
    e.knockVY = 0
    e.slowMult = 1.0
    e.hitFlashTimer = 0
    e.color = def.color
    e.icon = def.icon
    return e
end

local function pickWeightedEnemy(stageEnemies, rng)
    if type(stageEnemies) ~= "table" or #stageEnemies == 0 then
        return nil
    end
    local total = 0
    for i = 1, #stageEnemies do
        total = total + (stageEnemies[i].weight or 1)
    end
    if total <= 0 then
        return stageEnemies[1].id
    end
    local roll = rng and rng.Range(0, total) or (total * 0.5)
    local acc = 0
    for i = 1, #stageEnemies do
        acc = acc + (stageEnemies[i].weight or 1)
        if roll <= acc then
            return stageEnemies[i].id
        end
    end
    return stageEnemies[#stageEnemies].id
end

function WaveDirector.Update(run, dt)
    if type(run) ~= "table" or not run.wave or not run.pools or not run.pools.enemies then
        return
    end
    if not isFinite(dt) or dt <= 0 then
        return
    end

    local data = getData()
    local waves = data.Waves
    if type(waves) ~= "table" then
        return
    end

    local wave = run.wave
    local elapsed = run.elapsed or 0
    local stages = waves.Stages or {}
    local stage = nil
    local stageIdx = #stages

    for i = 1, #stages do
        local s = stages[i]
        if elapsed >= (s.startTime or 0) and (s.endTime == nil or elapsed < s.endTime) then
            stage = s
            stageIdx = i
            break
        end
    end
    if not stage and #stages > 0 then
        stage = stages[#stages]
        stageIdx = #stages
    end

    wave.currentWaveIndex = stageIdx
    wave.endlessMode = elapsed >= (waves.VictoryTime or 300)

    local events = waves.Events or {}
    wave.triggeredEvents = wave.triggeredEvents or {}
    for i = 1, #events do
        local ev = events[i]
        if ev and ev.id and not wave.triggeredEvents[ev.id] and elapsed >= (ev.time or 0) then
            wave.triggeredEvents[ev.id] = true
            if ev.kind == "miniboss" then
                wave.miniBossSpawned = true
            elseif ev.kind == "boss" then
                wave.finalBossSpawned = true
            end
            pushEvent(run, {
                kind = "wave_announce",
                eventId = ev.id,
                text = ev.announce,
                eventKind = ev.kind,
            })
            local count = ev.count or 1
            local sScale = stage and stage.speedScale or 1.0
            for _ = 1, count do
                spawnEnemy(run, ev.enemyId, ev.hpScale or 1.0, sScale, ev.dropsChest, ev.triggersVictory)
            end
        end
    end

    local enemiesPool = run.pools.enemies
    if stage then
        local cap = math_min(stage.maxConcurrent or 140, waves.MaxActiveEnemies or 140, enemiesPool:GetCapacity())
        wave.spawnAccum = (wave.spawnAccum or 0) + dt
        local interval = math_max(0.05, stage.spawnInterval or 1.0)
        local guard = 0
        while wave.spawnAccum >= interval and guard < 8 do
            guard = guard + 1
            wave.spawnAccum = wave.spawnAccum - interval
            if enemiesPool:GetActiveCount() < cap then
                local pickedId = pickWeightedEnemy(stage.enemies, run.rng)
                if pickedId then
                    spawnEnemy(run, pickedId, stage.hpScale or 1.0, stage.speedScale or 1.0, nil, false)
                end
            end
        end
        if wave.spawnAccum >= interval then
            wave.spawnAccum = 0
        end
    end

    local recycleDist = waves.RecycleDistance or 880
    local recycleSq = recycleDist * recycleDist
    local player = run.player or { x = 0, y = 0 }
    enemiesPool:ForEachActive(function(e)
        if not e.isBoss and not e.isElite and not e.triggersVictory then
            if Compat.DistSq(e.x, e.y, player.x, player.y) > recycleSq then
                local rx, ry = computeSpawnPos(run, e.radius or 12)
                e.x = rx
                e.y = ry
                e.knockVX = 0
                e.knockVY = 0
            end
        end
    end)
end
