local totalPassed = 0
local totalFailed = 0
local currentSection = ""

local function section(name)
    currentSection = name
    io.write("\n=== " .. name .. " ===\n")
end

local function check(cond, msg)
    if cond then
        totalPassed = totalPassed + 1
    else
        totalFailed = totalFailed + 1
        io.stderr:write(string.format("FAIL [%s]: %s\n", currentSection, tostring(msg)))
    end
end

local function checkNear(actual, expected, eps, msg)
    eps = eps or 1e-5
    local ok = type(actual) == "number" and actual == actual and math.abs(actual - expected) <= eps
    if not ok then
        check(false, string.format("%s (expected %s, got %s)", tostring(msg), tostring(expected), tostring(actual)))
    else
        totalPassed = totalPassed + 1
    end
end

local function isFinite(v)
    return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge
end

local function readAll(path)
    local f, err = io.open(path, "rb")
    if not f then
        return nil, err
    end
    local data = f:read("*a")
    f:close()
    return data
end

local function normalizePath(p)
    return (p:gsub("\\", "/"))
end

local function stripCommentsAndStrings(src)
    local out = {}
    local i = 1
    local len = #src
    while i <= len do
        local c = src:sub(i, i)
        if c == "-" and src:sub(i, i + 1) == "--" then
            if src:sub(i, i + 3) == "--[[" then
                local closeIdx = src:find("]]", i + 4, true)
                if closeIdx then
                    out[#out + 1] = " "
                    i = closeIdx + 2
                else
                    break
                end
            else
                local nl = src:find("\n", i + 2, true)
                if nl then
                    out[#out + 1] = "\n"
                    i = nl + 1
                else
                    break
                end
            end
        elseif c == "\"" or c == "'" then
            local quote = c
            i = i + 1
            while i <= len do
                local ch = src:sub(i, i)
                if ch == "\\" then
                    i = i + 2
                elseif ch == quote then
                    i = i + 1
                    break
                else
                    i = i + 1
                end
            end
            out[#out + 1] = " \"\" "
        elseif c == "[" then
            local slice = src:sub(i, math.min(i + 16, len))
            local eqs = slice:match("^%[(=*)%[")
            if eqs then
                local openLen = #eqs + 2
                local closePat = "]" .. eqs .. "]"
                local closeIdx = src:find(closePat, i + openLen, true)
                if closeIdx then
                    out[#out + 1] = " \"\" "
                    i = closeIdx + openLen
                else
                    out[#out + 1] = c
                    i = i + 1
                end
            else
                out[#out + 1] = c
                i = i + 1
            end
        else
            out[#out + 1] = c
            i = i + 1
        end
    end
    return table.concat(out)
end

-- ============================================================================
-- Group 1: M2 .toc & Sandbox Static/Load Gate
-- ============================================================================
section("1. M2 .toc & Sandbox Static/Load Gate")

local tocPath = "WoWForeverSurvivor/WoWForeverSurvivor.toc"
local tocRaw = readAll(tocPath)
check(tocRaw ~= nil, "Able to read " .. tocPath)

local tocFiles = {}
if tocRaw then
    check(tocRaw:sub(1, 3) ~= "\239\187\191", ".toc has no UTF-8 BOM")
    for line in tocRaw:gmatch("[^\r\n]+") do
        local trimmed = line:match("^%s*(.-)%s*$")
        if trimmed ~= "" and trimmed:sub(1, 1) ~= "#" then
            tocFiles[#tocFiles + 1] = normalizePath(trimmed)
        end
    end
end

local expectedOrder = {
    "Compat.lua",
    "Data/Heroes.lua",
    "Data/Weapons.lua",
    "Data/Passives.lua",
    "Data/Enemies.lua",
    "Data/Waves.lua",
    "Core/Pool.lua",
    "Core/State.lua",
    "Core/Combat.lua",
    "Core/WaveDirector.lua",
    "Core/Engine.lua",
}
check(#tocFiles >= #expectedOrder, "M2 .toc has at least 11 files (got " .. #tocFiles .. ")")
for i = 1, #expectedOrder do
    check(tocFiles[i] == expectedOrder[i], "M2 .toc order[" .. i .. "] == " .. expectedOrder[i] .. " (got " .. tostring(tocFiles[i]) .. ")")
end

local forbiddenPatterns = {
    { pat = "table%.getn", name = "table.getn" },
    { pat = "math%.mod", name = "math.mod" },
    { pat = "math%.fmod", name = "math.fmod" },
    { pat = "math%.random", name = "math.random" },
    { pat = "%f[%a_]wipe%f[^%a%d_]", name = "global wipe" },
    { pat = "%f[%a_]arg[1-9]%f[^%a%d_]", name = "implicit arg1..9" },
    { pat = "%f[%a_]this%f[^%a%d_]", name = "implicit this" },
    { pat = "%f[%a_]io%s*%.", name = "io.*" },
    { pat = "%f[%a_]os%s*%.", name = "os.*" },
    { pat = "%f[%a_]require%s*%(", name = "require()" },
    { pat = "%f[%a_]goto%s+[%a_]", name = "goto" },
    { pat = "::[%a_][%w_]*::", name = "label ::" },
    { pat = "table%.unpack", name = "table.unpack" },
    { pat = "//", name = "floor division //" },
    { pat = "%f[%a_]CreateFrame%f[^%a%d_]", name = "CreateFrame" },
    { pat = "%f[%a_]UIParent%f[^%a%d_]", name = "UIParent" },
    { pat = "%f[%a_]GetTime%f[^%a%d_]", name = "GetTime" },
    { pat = "%f[%a_]C_Timer%f[^%a%d_]", name = "C_Timer" },
    { pat = "%f[%a_]PlaySound%f[^%a%d_]", name = "PlaySound" },
    { pat = "%f[%a_]SOUNDKIT%f[^%a%d_]", name = "SOUNDKIT" },
    { pat = "%f[%a_]C_Secrets%f[^%a%d_]", name = "C_Secrets" },
    { pat = "%f[%a_]UnitHealth%f[^%a%d_]", name = "UnitHealth" },
    { pat = "COMBAT_LOG_EVENT_UNFILTERED", name = "CLEU" },
}

for _, rel in ipairs({ "Core/Combat.lua", "Core/WaveDirector.lua", "Core/Engine.lua" }) do
    local fullPath = "WoWForeverSurvivor/" .. rel
    local src = readAll(fullPath)
    check(src ~= nil, "Read " .. fullPath)
    if src then
        check(src:sub(1, 3) ~= "\239\187\191", "No UTF-8 BOM in " .. rel)
        local firstLine = src:match("^([^\r\n]+)") or ""
        check(firstLine:find("local%s+addonName%s*,%s*NS%s*=%s*%.%.%.") ~= nil, "First line binds addonName, NS in " .. rel)
        local stripped = stripCommentsAndStrings(src)
        for _, rule in ipairs(forbiddenPatterns) do
            check(stripped:find(rule.pat) == nil, rel .. " must not reference " .. rule.name)
        end
        check(stripped:find("rng%s*:") == nil, rel .. " must use dot-call rng.* (never rng:*)")
    end
end

local sandboxEnv = {
    type = type, pairs = pairs, ipairs = ipairs, next = next, select = select, unpack = unpack,
    tonumber = tonumber, tostring = tostring, error = error, pcall = pcall, xpcall = xpcall, assert = assert,
    setmetatable = setmetatable, getmetatable = getmetatable, rawget = rawget, rawset = rawset,
    math = {
        abs = math.abs, floor = math.floor, ceil = math.ceil, min = math.min, max = math.max,
        sqrt = math.sqrt, huge = math.huge, sin = math.sin, cos = math.cos, atan2 = math.atan2, pi = math.pi,
    },
    string = {
        format = string.format, sub = string.sub, find = string.find, match = string.match,
        gsub = string.gsub, lower = string.lower, upper = string.upper, len = string.len,
    },
    table = { insert = table.insert, remove = table.remove, concat = table.concat, sort = table.sort },
}
sandboxEnv._G = sandboxEnv
local beforeKeys = {}
for k in pairs(sandboxEnv) do beforeKeys[k] = true end

local NS = {}
for _, rel in ipairs(tocFiles) do
    local chunk, err = loadfile("WoWForeverSurvivor/" .. rel)
    check(chunk ~= nil, "loadfile " .. rel .. ": " .. tostring(err))
    if chunk then
        if type(setfenv) == "function" then setfenv(chunk, sandboxEnv) end
        local ok, runErr = pcall(chunk, "WoWForeverSurvivor", NS)
        check(ok, "exec " .. rel .. ": " .. tostring(runErr))
    end
end

local leaks = {}
for k in pairs(sandboxEnv) do
    if not beforeKeys[k] then leaks[#leaks + 1] = tostring(k) end
end
check(#leaks == 0, "Zero global leaks into sandboxEnv (found: " .. table.concat(leaks, ", ") .. ")")
check(type(NS.Combat) == "table", "NS.Combat exported")
check(type(NS.WaveDirector) == "table", "NS.WaveDirector exported")
check(type(NS.Engine) == "table" and type(NS.Engine.New) == "function", "NS.Engine.New exported")

local Combat = NS.Combat
local WaveDirector = NS.WaveDirector
local Engine = NS.Engine
local State = NS.State
local Compat = NS.Compat
local Data = NS.Data

local function makeBareRun(seed, heroId)
    local db = State.DefaultDB()
    local rng = Compat.NewRNG(seed or 101)
    local run = State.NewRunState(heroId or "windshaper", db, rng)
    run.pendingChests = 0
    return run
end

local function spawnTestEnemy(run, enemyId, x, y, hpOverride)
    local def = Data.Enemies[enemyId or "lordaeron_ghoul"]
    local e = run.pools.enemies:Acquire()
    local id = run.nextEntityId
    run.nextEntityId = id + 1
    e.id = id
    e.kind = def.id
    e.name = def.name
    e.role = def.role
    e.x = x
    e.y = y
    e.radius = def.radius or 12
    e.maxHp = hpOverride or def.hp
    e.hp = e.maxHp
    e.speed = def.speed or 75
    e.damage = def.damage or 8
    e.xp = def.xp or 1
    e.isElite = def.isElite == true
    e.isBoss = def.isBoss == true
    e.dropsChest = def.dropsChest == true
    e.triggersVictory = false
    e.ranged = def.ranged
    e.rangedTimer = def.ranged and (def.ranged.cooldown * 0.5) or nil
    e.knockVX = 0
    e.knockVY = 0
    e.slowMult = 1.0
    e.hitFlashTimer = 0
    return e
end

-- ============================================================================
-- Group 2: Movement, Normalization, dt Clamping & Arena Clamping
-- ============================================================================
section("2. Movement, Normalization, dt Clamping & Arena Clamping")

do
    local eng = Engine.New(State.DefaultDB(), 202)
    check(eng:GetSnapshot().phase == "MENU", "Engine starts in MENU")
    eng:Step(1.0, { moveX = 1, moveY = 0 })
    check(eng:GetSnapshot().phase == "MENU", "Step in MENU is no-op")

    eng:StartRun("windshaper")
    local s0 = eng:GetSnapshot()
    check(s0.phase == "PLAYING", "StartRun enters PLAYING")
    local spd = s0.player.speed
    check(spd > 0, "Player speed > 0")

    eng:Step(0, { moveX = 1, moveY = 0 })
    eng:Step(-0.5, { moveX = 1, moveY = 0 })
    eng:Step(0 / 0, { moveX = 1, moveY = 0 })
    local sAfterBadDt = eng:GetSnapshot()
    checkNear(sAfterBadDt.hud.elapsed, 0, 1e-9, "Zero/negative/NaN dt are no-ops")
    checkNear(sAfterBadDt.player.x, 0, 1e-9, "Player x unchanged after invalid dt")

    eng:Step(5.0, { moveX = 1, moveY = 0 })
    local sClamped = eng:GetSnapshot()
    check(sClamped.hud.elapsed <= 0.05 + 1e-9 and sClamped.hud.elapsed > 0, "Large dt clamped to <= 0.05")
    checkNear(sClamped.player.x, spd * 0.05, 1e-4, "Cardinal +X movement uses clamped dt")

    -- Diagonal normalization
    eng:RestartRun()
    eng:Step(0.04, { moveX = 1, moveY = 1 })
    local sDiag = eng:GetSnapshot()
    local distDiag = math.sqrt(sDiag.player.x ^ 2 + sDiag.player.y ^ 2)
    checkNear(distDiag, spd * 0.04, 1e-3, "Diagonal (1,1) movement is normalized")
    checkNear(sDiag.player.x, sDiag.player.y, 1e-4, "Diagonal (1,1) moves equally on x and y")

    -- Mouse-follow steering and deadzone stop
    eng:RestartRun()
    eng:Step(0.05, { mouseActive = true, targetX = 100, targetY = 0 })
    local sMouse = eng:GetSnapshot()
    check(sMouse.player.x > 0 and math.abs(sMouse.player.y) < 1e-6, "Mouse-follow steers toward targetX, targetY")
    local pxBefore = sMouse.player.x
    eng:Step(0.05, { mouseActive = true, targetX = pxBefore + 1, targetY = 0 })
    checkNear(eng:GetSnapshot().player.x, pxBefore, 1e-6, "Mouse-follow stops within deadzone")

    -- Arena boundary clamping
    for _ = 1, 500 do
        if eng:GetSnapshot().phase == "PLAYING" then
            eng:Step(0.05, { moveX = 1, moveY = 1 })
        elseif eng:GetSnapshot().phase == "LEVEL_UP" then
            eng:SelectUpgrade(1)
        elseif eng:GetSnapshot().phase == "CHEST" then
            eng:ClaimChest()
        else
            break
        end
    end
    local sBound = eng:GetSnapshot()
    check(sBound.player.x <= sBound.arena.width * 0.5, "Player x clamped inside arena")
    check(sBound.player.y <= sBound.arena.height * 0.5, "Player y clamped inside arena")
    check(isFinite(sBound.player.x) and isFinite(sBound.player.y), "Player position finite")
end

-- ============================================================================
-- Group 3: All 6 Base Weapons (Unit & Combat Mechanics)
-- ============================================================================
section("3. All 6 Base Weapons (Unit & Combat Mechanics)")

-- Test 0-enemy safety for every weapon
for _, wId in ipairs(Data.WeaponOrder) do
    local run = makeBareRun(301, "windshaper")
    run.weapons = { { id = wId, rank = 3, evolved = false, evolutionId = nil, cooldownTimer = 0, totalDamage = 0 } }
    run.weaponById = { [wId] = run.weapons[1] }
    local ok = pcall(function()
        for _ = 1, 30 do
            Combat.UpdateWeapons(run, 0.05)
            Combat.UpdateProjectiles(run, 0.05)
            Combat.UpdateZones(run, 0.05)
        end
    end)
    check(ok, "Weapon " .. wId .. " fires cleanly with 0 enemies")
end

-- 3a. ranger_cleave (front + rear at rank 3+)
do
    local run = makeBareRun(302, "riverglades_ranger")
    run.weapons[1].rank = 3
    run.player.facingX = 1
    run.player.facingY = 0
    local frontE = spawnTestEnemy(run, "thane_automaton", 45, 0, 500)
    local backE = spawnTestEnemy(run, "thane_automaton", -45, 0, 500)
    local farE = spawnTestEnemy(run, "thane_automaton", 300, 0, 500)
    Combat.UpdateWeapons(run, 0.05)
    check(frontE.hp < 500, "ranger_cleave r3 hits front enemy")
    check(backE.hp < 500, "ranger_cleave r3 hits rear enemy")
    check(farE.hp == 500, "ranger_cleave ignores out-of-range enemy")
    check(run.weapons[1].totalDamage > 0, "ranger_cleave records totalDamage")
end

-- 3b. shadow_volley (seeking projectile + pierce + projectileBonus)
do
    local run = makeBareRun(303, "darkspear_warlock")
    run.weapons[1].rank = 3 -- pierce = 2, count = 2 (+1 hero bonus = 3)
    local e1 = spawnTestEnemy(run, "thane_automaton", 120, 0, 500)
    local e2 = spawnTestEnemy(run, "thane_automaton", 150, 0, 500)
    Combat.UpdateWeapons(run, 0.05)
    check(run.pools.projectiles:GetActiveCount() == 3, "shadow_volley spawns count + projectileBonus (3)")
    for _ = 1, 30 do
        Combat.UpdateProjectiles(run, 0.03)
    end
    check(e1.hp < 500 and e2.hp < 500, "shadow_volley bolts pierce through multiple enemies")
end

-- 3c. earthbind_orbit (orbiting totems with hitCooldown)
do
    local run = makeBareRun(304, "hyjal_warden")
    Combat.UpdateWeapons(run, 0.05)
    local activeOrbs = run.pools.projectiles:GetActiveCount()
    check(activeOrbs == 2, "earthbind_orbit r1 spawns 2 orbitals (got " .. activeOrbs .. ")")
    local orbRadius = Data.Weapons.earthbind_orbit.ranks[1].area * run.stats.areaMult
    local e = spawnTestEnemy(run, "thane_automaton", orbRadius, 0, 500)
    for _ = 1, 50 do
        Combat.UpdateProjectiles(run, 0.04)
    end
    check(e.hp < 500, "earthbind_orbit damages enemy in orbit path")
end

-- 3d. consecrated_hammer (ground AoE zone ticking at tickInterval)
do
    local run = makeBareRun(305, "forsaken_paladin")
    local e = spawnTestEnemy(run, "thane_automaton", 10, 0, 500)
    Combat.UpdateWeapons(run, 0.05)
    check(run.pools.zones:GetActiveCount() >= 1, "consecrated_hammer spawns ground zone")
    Combat.UpdateZones(run, 0.02)
    local hpAfterTick1 = e.hp
    check(hpAfterTick1 < 500, "consecrated_hammer ticks immediately on spawn")
    for _ = 1, 20 do
        Combat.UpdateZones(run, 0.05)
    end
    check(e.hp < hpAfterTick1, "consecrated_hammer ticks repeatedly at tickInterval")
end

-- 3e. storm_chain (chain lightning bouncing across distinct enemies)
do
    local run = makeBareRun(306, "wildhammer_shaman")
    local e1 = spawnTestEnemy(run, "thane_automaton", 60, 0, 500)
    local e2 = spawnTestEnemy(run, "thane_automaton", 140, 0, 500)
    local e3 = spawnTestEnemy(run, "thane_automaton", 220, 0, 500)
    Combat.UpdateWeapons(run, 0.05)
    check(e1.hp < 500 and e2.hp < 500 and e3.hp < 500, "storm_chain bounces across 3 adjacent enemies")
end

-- 3f. tempest_glaive (outbound then returning boomerang)
do
    local run = makeBareRun(307, "windshaper")
    local e = spawnTestEnemy(run, "thane_automaton", 90, 0, 500)
    Combat.UpdateWeapons(run, 0.05)
    check(run.pools.projectiles:GetActiveCount() >= 1, "tempest_glaive launches boomerang")
    local hitOutbound = false
    for _ = 1, 60 do
        Combat.UpdateProjectiles(run, 0.03)
        if e.hp < 500 then hitOutbound = true end
    end
    check(hitOutbound, "tempest_glaive hits enemy along path")
    check(run.pools.projectiles:GetActiveCount() == 0, "tempest_glaive returns and releases cleanly")
end

-- ============================================================================
-- Group 4: All 6 Evolutions (Conditions & Mechanics)
-- ============================================================================
section("4. All 6 Evolutions (Conditions & Mechanics)")

-- Negative control: rank 5 without paired passive does NOT evolve
do
    local eng = Engine.New(State.DefaultDB(), 401)
    eng:StartRun("windshaper")
    eng.run.weapons[1].rank = 5
    eng.run.pendingChests = 0
    eng.run.phase = "CHEST"
    local ok, reward = eng:ClaimChest()
    check(ok and reward.kind ~= "evolution", "Rank 5 weapon without paired passive does not evolve")
    check(eng.run.weapons[1].evolved == false, "Weapon remains unevolved without paired passive")
end

-- Negative control: rank 4 with paired passive does NOT evolve
do
    local eng = Engine.New(State.DefaultDB(), 402)
    eng:StartRun("windshaper")
    eng.run.weapons[1].rank = 4
    eng.run.passives[1] = { id = "gale_boots", rank = 1 }
    eng.run.passiveById["gale_boots"] = eng.run.passives[1]
    eng.run.phase = "CHEST"
    local ok, reward = eng:ClaimChest()
    check(ok and reward.kind ~= "evolution", "Rank 4 weapon with paired passive does not evolve")
    check(eng.run.weapons[1].evolved == false, "Rank 4 weapon remains unevolved")
end

-- Positive controls for all 6 evolutions
for _, evoId in ipairs(Data.EvolutionOrder) do
    local evo = Data.Evolutions[evoId]
    local eng = Engine.New(State.DefaultDB(), 410)
    eng:StartRun("windshaper")
    local run = eng.run
    local slot = { id = evo.baseWeapon, rank = 5, evolved = false, evolutionId = nil, cooldownTimer = 0, totalDamage = 0 }
    run.weapons = { slot }
    run.weaponById = { [evo.baseWeapon] = slot }
    local pSlot = { id = evo.requiredPassive, rank = 1 }
    run.passives = { pSlot }
    run.passiveById = { [evo.requiredPassive] = pSlot }
    State.RecomputeStats(run)
    run.phase = "CHEST"

    local ok, reward = eng:ClaimChest()
    check(ok and reward and reward.kind == "evolution" and reward.id == evoId,
        "ClaimChest evolves " .. evo.baseWeapon .. " + " .. evo.requiredPassive .. " -> " .. evoId)
    check(slot.evolved == true and slot.evolutionId == evoId, "Slot marks evolved & evolutionId = " .. evoId)

    -- Test evolved mechanic fires cleanly
    if evoId == "savage_vorpal_cleave" then
        run.player.hp = 50
        spawnTestEnemy(run, "thane_automaton", 40, 0, 500)
        Combat.UpdateWeapons(run, 0.05)
        check(run.player.hp > 50, "savage_vorpal_cleave heals via lifesteal_on_hit")
    elseif evoId == "silver_hand_reckoning" then
        local e = spawnTestEnemy(run, "thane_automaton", 0, 0, 500)
        Combat.UpdateWeapons(run, 0.05)
        Combat.UpdateZones(run, 0.05)
        check(e.slowMult < 1.0, "silver_hand_reckoning applies slow_aura")
    elseif evoId == "incinerate_barrage" then
        local e1 = spawnTestEnemy(run, "thane_automaton", 60, 0, 500)
        local e2 = spawnTestEnemy(run, "thane_automaton", 75, 10, 500)
        Combat.UpdateWeapons(run, 0.05)
        for _ = 1, 20 do Combat.UpdateProjectiles(run, 0.02) end
        check(e1.hp < 500 and e2.hp < 500, "incinerate_barrage hits & bursts nearby foes")
    elseif evoId == "nordrassil_sanctum_orbs" then
        local orbR = evo.stats.area * run.stats.areaMult
        local e1 = spawnTestEnemy(run, "thane_automaton", orbR, 0, 500)
        local e2 = spawnTestEnemy(run, "thane_automaton", -orbR, 0, 500)
        Combat.UpdateWeapons(run, 0.05)
        check(run.pools.projectiles:GetActiveCount() == 6, "nordrassil_sanctum_orbs spawns 6 active orbs")
        for _ = 1, 10 do Combat.UpdateProjectiles(run, 0.05) end
        check(slot.totalDamage > 0 and (e1.hp < 500 or e2.hp < 500), "nordrassil_sanctum_orbs deals damage on orbit")
        slot.cooldownTimer = 0
        Combat.UpdateWeapons(run, 0.05)
        check(run.pools.projectiles:GetActiveCount() == 6, "nordrassil_sanctum_orbs does not double-stack on refresh")
    elseif evoId == "overload_tempest" then
        local e1 = spawnTestEnemy(run, "thane_automaton", 60, 0, 500)
        local eSplit = spawnTestEnemy(run, "thane_automaton", 60, 80, 500)
        local e2 = spawnTestEnemy(run, "thane_automaton", 180, 0, 500)
        Combat.UpdateWeapons(run, 0.05)
        check(slot.totalDamage > 0, "overload_tempest records totalDamage > 0")
        check(e1.hp < 500 and e2.hp < 500, "overload_tempest chains across primary targets")
        check(eSplit.hp == 500 - math.floor(evo.stats.damage * 0.5 + 0.5),
            "overload_tempest deals 0.5x split damage to nearby unvisited enemy (got hp=" .. eSplit.hp .. ")")
    elseif evoId == "typhoon_crescent" then
        local e1 = spawnTestEnemy(run, "thane_automaton", 180, 0, 500)
        Combat.UpdateWeapons(run, 0.05)
        check(run.pools.projectiles:GetActiveCount() == 4, "typhoon_crescent spawns 4 giant boomerangs")
        local hpMid = 500
        for tick = 1, 45 do
            Combat.UpdateProjectiles(run, 0.04)
            if tick == 20 then
                hpMid = e1.hp
            end
        end
        check(slot.totalDamage > 0, "typhoon_crescent records totalDamage > 0")
        check(hpMid < 500 and e1.hp < hpMid,
            "typhoon_crescent hits outbound and hits again after return reset (hpMid=" .. hpMid .. ", hpEnd=" .. e1.hp .. ")")
    end
end

-- ============================================================================
-- Group 5: All 6 Passives (Stat Aggregation & In-Run Effect)
-- ============================================================================
section("5. All 6 Passives (Stat Aggregation & In-Run Effect)")

do
    local run = makeBareRun(501, "windshaper")
    local baseMight = run.stats.might
    local baseCd = run.stats.cooldownMult
    local baseArea = run.stats.areaMult
    local baseArmor = run.stats.armor
    local basePickup = run.stats.pickupRadius
    local baseSpeed = run.stats.moveSpeed

    for _, pId in ipairs(Data.PassiveOrder) do
        local pSlot = { id = pId, rank = 3 }
        run.passives[#run.passives + 1] = pSlot
        run.passiveById[pId] = pSlot
    end
    State.RecomputeStats(run)

    check(run.stats.might > baseMight, "forgemaster_whetstone increases might")
    check(run.stats.cooldownMult < baseCd and run.stats.cooldownMult >= State.MIN_COOLDOWN_MULT,
        "arcane_tome lowers cooldownMult with 0.25 floor")
    check(run.stats.areaMult > baseArea, "ley_resonator increases areaMult")
    check(run.stats.armor == baseArmor + 3, "hallowed_plate increases armor by 3 at rank 3")
    check(run.stats.pickupRadius > basePickup, "zephyr_charm increases pickupRadius")
    check(run.stats.moveSpeed > baseSpeed, "gale_boots increases moveSpeed")
end

-- ============================================================================
-- Group 6: Collision, Damage, Knockback, I-Frames & Revival
-- ============================================================================
section("6. Collision, Damage, Knockback, I-Frames & Revival")

do
    local run = makeBareRun(601, "forsaken_paladin") -- armor = 2
    local e = spawnTestEnemy(run, "thane_automaton", 0, 0, 500) -- damage = 13
    local hpBefore = run.player.hp
    Combat.UpdateEnemyCollisions(run, 0.016)
    local expectedDmg = math.max(1, 13 - run.stats.armor)
    check(run.player.hp == hpBefore - expectedDmg, "Contact damage respects armor")
    check(run.player.invulnTimer > 0, "Contact damage grants invulnTimer")

    local hpAfterFirst = run.player.hp
    Combat.UpdateEnemyCollisions(run, 0.016)
    check(run.player.hp == hpAfterFirst, "I-frames block repeat contact damage")

    -- Zero-distance overlap knockback produces finite coordinates
    Combat.DamageEnemy(run, e, 10, 0, 0, "consecrated_hammer")
    Combat.UpdateEnemyCollisions(run, 0.05)
    check(isFinite(e.x) and isFinite(e.y), "Zero-distance overlap yields finite position")

    -- Double-death never double-increments kills
    local killsBefore = run.kills
    local killed1 = Combat.DamageEnemy(run, e, 9999, 10, 0, "consecrated_hammer")
    local killed2 = Combat.DamageEnemy(run, e, 9999, 10, 0, "consecrated_hammer")
    check(killed1 == true and killed2 == false, "Second DamageEnemy on dead enemy returns false")
    check(run.kills == killsBefore + 1, "Double-death never double-increments kills")

    -- Revival and fatal GAME_OVER clamping
    run.player.invulnTimer = 0
    run.player.revivalsRemaining = 1
    run.player.hp = 1
    local crusher = spawnTestEnemy(run, "kroldok_enforcer", run.player.x, run.player.y, 500)
    Combat.UpdateEnemyCollisions(run, 0.016)
    check(run.player.revivalsRemaining == 0, "Revival consumed on lethal hit")
    check(run.player.hp == math.floor(run.stats.maxHp * 0.5), "Revived at 50% maxHp")
    check(run.phase == "PLAYING", "Phase stays PLAYING after revival")

    run.player.invulnTimer = 0
    run.player.hp = 1
    crusher.x, crusher.y = run.player.x, run.player.y
    Combat.UpdateEnemyCollisions(run, 0.016)
    check(run.player.hp == 0, "Fatal damage clamps hp == 0")
    check(run.phase == "GAME_OVER", "Fatal damage with 0 revivals sets GAME_OVER")
end

-- ============================================================================
-- Group 7: Wave Escalation, Cap 140, 2:30 Mini-Boss & 5:00 Final Boss Victory
-- ============================================================================
section("7. Wave Escalation, Cap 140, 2:30 Mini-Boss & 5:00 Final Boss Victory")

do
    local run = makeBareRun(701, "windshaper")
    local kindsSeen = {}
    local sawElite, sawMiniBoss, sawFinalBoss = false, false, false
    local maxEnemiesSeen = 0

    -- Place a far-off non-boss enemy and verify it recycles, while boss persists
    local farMob = spawnTestEnemy(run, "zephyr_wisp", 1100, 0, 50)
    WaveDirector.Update(run, 0.05)
    local dFar = math.sqrt((farMob.x - run.player.x) ^ 2 + (farMob.y - run.player.y) ^ 2)
    check(dFar <= 540, "Far-off normal enemy recycles onto spawn ring (d=" .. string.format("%.1f", dFar) .. ")")

    for step = 1, 330 do
        run.elapsed = step
        WaveDirector.Update(run, 0.25)
        local cnt = run.pools.enemies:GetActiveCount()
        if cnt > maxEnemiesSeen then maxEnemiesSeen = cnt end
        check(cnt <= 140, "Active enemies <= 140 (got " .. cnt .. ")")

        run.pools.enemies:ForEachActive(function(e)
            kindsSeen[e.kind] = true
            if e.isElite then sawElite = true end
            if e.kind == "miniboss_kroldok_overlord" then sawMiniBoss = true end
            if e.kind == "boss_kazrogal" then sawFinalBoss = true end
        end)
    end

    local distinctKinds = 0
    for _ in pairs(kindsSeen) do distinctKinds = distinctKinds + 1 end
    check(distinctKinds >= 5, "Multiple enemy archetypes appear across 0..330s (got " .. distinctKinds .. ")")
    check(sawElite, "Elites spawn across timed events")
    check(sawMiniBoss and run.wave.miniBossSpawned, "2:30 Mini-Boss spawns")
    check(sawFinalBoss and run.wave.finalBossSpawned, "5:00 Final Boss spawns")
    check(run.wave.endlessMode == true, "Overtime past 300s sets endlessMode cleanly")

    -- Test boss persistence past RecycleDistance and victory on boss kill
    local bossRef = nil
    run.pools.enemies:ForEachActive(function(e)
        if e.triggersVictory then bossRef = e end
    end)
    check(bossRef ~= nil, "Final boss has triggersVictory = true")
    if bossRef then
        bossRef.x = 1150
        bossRef.y = 1150
        WaveDirector.Update(run, 0.05)
        check(run.pools.enemies:IsActive(bossRef) and bossRef.x == 1150, "Final boss is never recycled or dropped")
        Combat.DamageEnemy(run, bossRef, 99999, 0, 0, "tempest_glaive")
        check(run.wave.finalBossDefeated == true and run.phase == "VICTORY", "Defeating Kaz'rogal sets VICTORY")
    end

    -- Elite chest drop verification
    local run2 = makeBareRun(702, "windshaper")
    local elite = spawnTestEnemy(run2, "elite_stormspeaker", 30, 0, 10)
    Combat.DamageEnemy(run2, elite, 50, 0, 0, "tempest_glaive")
    local foundChest = false
    run2.pools.pickups:ForEachActive(function(p)
        if p.kind == "chest" then foundChest = true end
    end)
    check(foundChest, "Killing dropsChest elite spawns chest pickup")
end

-- ============================================================================
-- Group 8: Pickups & Gem Consolidation at Cap 150
-- ============================================================================
section("8. Pickups & Gem Consolidation at Cap 150")

do
    local run = makeBareRun(801, "windshaper")
    for i = 1, 150 do
        Combat.SpawnPickup(run, "xp_small", 300 + (i % 20), 300 + math.floor(i / 20), 1)
    end
    check(run.pools.pickups:GetActiveCount() == 150, "Spawned 150 XP gems to cap")

    for i = 1, 20 do
        Combat.SpawnPickup(run, "xp_small", 400 + i, 400, 1)
        check(run.pools.pickups:GetActiveCount() <= 150, "Pickup count stays <= 150 on overflow #" .. i)
    end

    local totalXpValue = 0
    local mergedMediumOrLarge = false
    run.pools.pickups:ForEachActive(function(p)
        if p.kind == "xp" then
            totalXpValue = totalXpValue + (p.value or 0)
            if p.tier >= 2 then mergedMediumOrLarge = true end
        end
    end)
    check(totalXpValue == 170, "All 170 XP conserved during consolidation (got " .. totalXpValue .. ")")
    check(mergedMediumOrLarge, "Oldest xp_small gems merged into higher-tier gem")

    -- Test heal, gold, magnet, chest pickups
    local run2 = makeBareRun(802, "windshaper")
    run2.player.hp = run2.stats.maxHp - 5
    Combat.SpawnPickup(run2, "heal", run2.player.x, run2.player.y, 25)
    Combat.UpdatePickups(run2, 0.05)
    check(run2.player.hp == run2.stats.maxHp, "Heal pickup clamps HP <= maxHp")

    Combat.SpawnPickup(run2, "gold", run2.player.x, run2.player.y, 10)
    Combat.UpdatePickups(run2, 0.05)
    check(run2.goldEarned >= 10, "Gold pickup increments goldEarned")

    local farGem = Combat.SpawnPickup(run2, "xp_small", 900, 900, 1)
    Combat.SpawnPickup(run2, "magnet", run2.player.x, run2.player.y, 1)
    Combat.UpdatePickups(run2, 0.05)
    check(farGem.magnetized == true, "Magnet pickup magnetizes distant XP gems")

    Combat.SpawnPickup(run2, "chest", run2.player.x, run2.player.y, 1)
    Combat.UpdatePickups(run2, 0.05)
    check(run2.pendingChests == 1, "Chest pickup increments pendingChests")
end

-- ============================================================================
-- Group 9: Level-Up 3-Choice Draft, Surplus XP & Maxed Fallback
-- ============================================================================
section("9. Level-Up 3-Choice Draft, Surplus XP & Maxed Fallback")

do
    local eng = Engine.New(State.DefaultDB(), 901)
    eng:StartRun("windshaper")
    -- Grant enough XP for 2 levels + surplus (lvl1->2=10, lvl2->3=19 -> total 33 leaves lvl 3 with 4 xp)
    Combat.SpawnPickup(eng.run, "xp_large", 0, 0, 33)
    eng:Step(0.016, { moveX = 0, moveY = 0 })

    local s1 = eng:GetSnapshot()
    check(s1.phase == "LEVEL_UP", "Crossing xpToNext enters LEVEL_UP")
    check(#s1.choices == 3, "LEVEL_UP offers 3 choices")
    check(s1.player.level == 3 and s1.player.xp == 4, "Multi-level XP surge retains exact surplus XP (4)")

    -- Invalid indices are no-ops
    check(eng:SelectUpgrade(0) == false, "SelectUpgrade(0) rejected")
    check(eng:SelectUpgrade(99) == false, "SelectUpgrade(99) rejected")
    check(eng:SelectUpgrade(nil) == false, "SelectUpgrade(nil) rejected")
    check(eng:GetSnapshot().phase == "LEVEL_UP", "Phase stays LEVEL_UP after invalid SelectUpgrade")

    -- First upgrade still leaves 1 pendingLevelUp -> stays LEVEL_UP
    check(eng:SelectUpgrade(1) == true, "First SelectUpgrade(1) succeeds")
    check(eng:GetSnapshot().phase == "LEVEL_UP", "Second pending level-up keeps LEVEL_UP")
    check(eng:SelectUpgrade(1) == true, "Second SelectUpgrade(1) succeeds")
    local sAfter = eng:GetSnapshot()
    check(sAfter.phase == "PLAYING", "Returns to PLAYING once pendingLevelUps == 0")
    check(sAfter.player.xp == 4 and sAfter.player.xp < sAfter.player.xpToNext, "Surplus XP < next threshold")

    -- Maxed 6 weapons + 6 passives fallback choices
    local run = eng.run
    run.weapons = {}
    run.weaponById = {}
    for _, wId in ipairs(Data.WeaponOrder) do
        local def = Data.Weapons[wId]
        local slot = { id = wId, rank = 5, evolved = true, evolutionId = def.evolvesTo, cooldownTimer = 0, totalDamage = 0 }
        run.weapons[#run.weapons + 1] = slot
        run.weaponById[wId] = slot
    end
    run.passives = {}
    run.passiveById = {}
    for _, pId in ipairs(Data.PassiveOrder) do
        local slot = { id = pId, rank = 5 }
        run.passives[#run.passives + 1] = slot
        run.passiveById[pId] = slot
    end
    State.RecomputeStats(run)
    Combat.SpawnPickup(run, "xp_large", 0, 0, run.player.nextLevelXp)
    eng:Step(0.016, { moveX = 0, moveY = 0 })
    local sMax = eng:GetSnapshot()
    check(sMax.phase == "LEVEL_UP" and #sMax.choices == 3, "Maxed 6+6 inventory still produces 3 fallback choices")
    check(eng:SelectUpgrade(1) == true and eng:GetSnapshot().phase == "PLAYING", "Fallback choice applies cleanly")
end

-- ============================================================================
-- Group 10: Chest Reward, Pause, Game-Over, Victory, Restart & bestRun DB Update
-- ============================================================================
section("10. Chest, Pause, Run End, Restart & bestRun DB")

do
    local db = State.DefaultDB()
    db.gold = 100
    local eng = Engine.New(db, 1001)

    -- PurchaseBlessing checks
    check(eng:PurchaseBlessing("nonexistent") == false, "Unknown blessing rejected")
    check(eng:PurchaseBlessing("legacy_vitality") == true, "PurchaseBlessing succeeds with enough gold")
    check(db.gold == 80 and db.blessings.legacy_vitality == 1, "PurchaseBlessing mutates caller db in-place")
    check(eng:TogglePause() == false, "TogglePause in MENU is no-op")

    eng:StartRun("windshaper")
    eng:Step(0.05, { moveX = 1, moveY = 0 })
    local t0 = eng:GetSnapshot().hud.elapsed
    check(eng:TogglePause() == true and eng:GetSnapshot().phase == "PAUSED", "TogglePause enters PAUSED")
    eng:Step(0.05, { moveX = 1, moveY = 0 })
    check(eng:GetSnapshot().hud.elapsed == t0, "PAUSED freezes elapsed")
    check(eng:TogglePause() == true and eng:GetSnapshot().phase == "PLAYING", "TogglePause resumes PLAYING")

    -- Chest modal
    Combat.SpawnPickup(eng.run, "chest", eng.run.player.x, eng.run.player.y, 1)
    eng:Step(0.05, { moveX = 0, moveY = 0 })
    check(eng:GetSnapshot().phase == "CHEST", "Chest pickup enters CHEST phase")
    check(eng:TogglePause() == false, "TogglePause in CHEST is no-op")
    local okClaim = eng:ClaimChest()
    check(okClaim and eng:GetSnapshot().phase == "PLAYING", "ClaimChest returns to PLAYING")

    -- Victory updates db.gold, db.victories, db.bestRun
    eng.run.elapsed = 305.5
    eng.run.kills = 420
    eng.run.goldEarned = 75
    local boss = spawnTestEnemy(eng.run, "boss_kazrogal", 20, 0, 10)
    boss.triggersVictory = true
    Combat.DamageEnemy(eng.run, boss, 100, 0, 0, "tempest_glaive")
    eng:Step(0.016, { moveX = 0, moveY = 0 })
    local sVic = eng:GetSnapshot()
    check(sVic.phase == "VICTORY" and sVic.summary.victory == true, "Victory finalized cleanly")
    check(db.victories == 1, "db.victories incremented")
    check(db.gold == 80 + 75, "db.gold credited with run goldEarned")
    checkNear(db.bestRun.time, 305.5, 1e-4, "db.bestRun.time updated")
    check(db.bestRun.kills == 421 and db.bestRun.heroId == "windshaper", "db.bestRun.kills and heroId updated")

    -- RestartRun & ReturnToMenu zero all pools
    eng:RestartRun()
    local sRest = eng:GetSnapshot()
    check(sRest.phase == "PLAYING" and sRest.hud.elapsed == 0 and sRest.hud.kills == 0, "RestartRun resets run")
    check(sRest.pools.enemies.count == 0 and sRest.pools.projectiles.count == 0
        and sRest.pools.zones.count == 0 and sRest.pools.pickups.count == 0, "RestartRun clears all 4 pools")

    eng:ReturnToMenu()
    check(eng:GetSnapshot().phase == "MENU", "ReturnToMenu transitions to MENU")
end

-- ============================================================================
-- Group 11: Determinism, ConsumeEvents Bound & Multi-Minute Headless Soak
-- ============================================================================
section("11. Determinism, ConsumeEvents Bound & 18,600-Tick Soak")

do
    local e1 = Engine.New(State.DefaultDB(), 777)
    local e2 = Engine.New(State.DefaultDB(), 777)
    e1:StartRun("windshaper")
    e2:StartRun("windshaper")
    for t = 1, 1800 do
        local inp = { moveX = math.cos(t * 0.02), moveY = math.sin(t * 0.02) }
        if e1:GetSnapshot().phase == "LEVEL_UP" then e1:SelectUpgrade(1) end
        if e2:GetSnapshot().phase == "LEVEL_UP" then e2:SelectUpgrade(1) end
        if e1:GetSnapshot().phase == "CHEST" then e1:ClaimChest() end
        if e2:GetSnapshot().phase == "CHEST" then e2:ClaimChest() end
        e1:Step(1 / 60, inp)
        e2:Step(1 / 60, inp)
    end
    local s1, s2 = e1:GetSnapshot(), e2:GetSnapshot()
    check(s1.hud.kills == s2.hud.kills and s1.player.level == s2.player.level, "Identical seed produces identical kills/level")
    checkNear(s1.player.x, s2.player.x, 1e-6, "Identical seed produces identical player.x")
    checkNear(s1.player.y, s2.player.y, 1e-6, "Identical seed produces identical player.y")

    -- ConsumeEvents drain & 200 cap
    local evs1 = e1:ConsumeEvents()
    check(#evs1 <= 200, "Unconsumed event queue bounded <= 200 (got " .. #evs1 .. ")")
    local evs2 = e1:ConsumeEvents()
    check(#evs2 == 0, "Second immediate ConsumeEvents returns empty")

    -- 18,600-tick (310s @ 60 FPS) headless soak + GC stability check
    local soakEng = Engine.New(State.DefaultDB(), 12345)
    soakEng:StartRun("windshaper")
    local memAt1800 = nil
    local soakOk = true
    local soakErr = nil
    for tick = 1, 18600 do
        local okTick, errTick = pcall(function()
            local s = soakEng:GetSnapshot()
            if s.phase == "VICTORY" or s.phase == "GAME_OVER" then
                soakEng:RestartRun()
            elseif s.phase == "LEVEL_UP" then
                soakEng:SelectUpgrade(1)
            elseif s.phase == "CHEST" then
                soakEng:ClaimChest()
            elseif s.phase == "PLAYING" then
                local ang = s.hud.elapsed * 1.1
                soakEng:Step(1 / 60, { moveX = math.cos(ang), moveY = math.sin(ang) })
            end
            soakEng:ConsumeEvents()
            local after = soakEng:GetSnapshot()
            if after.pools.enemies.count > 140 or after.pools.projectiles.count > 160
                or after.pools.zones.count > 32 or after.pools.pickups.count > 150 then
                error("Pool cap exceeded during soak")
            end
            if not isFinite(after.player.x) or not isFinite(after.player.y) or not isFinite(after.player.hp) then
                error("Non-finite player state during soak")
            end
        end)
        if not okTick then
            soakOk = false
            soakErr = errTick
            break
        end
        if tick == 1800 then
            collectgarbage("collect")
            memAt1800 = collectgarbage("count")
        end
    end
    check(soakOk, "18,600-tick headless soak completed cleanly: " .. tostring(soakErr))
    collectgarbage("collect")
    local memEnd = collectgarbage("count")
    local memDelta = memEnd - (memAt1800 or memEnd)
    local allowedDelta = math.max(64, (memAt1800 or 0) * 0.05)
    check(memDelta <= allowedDelta,
        string.format("Post-warmup Lua memory delta <= %.2f KB (got %.2f KB)", allowedDelta, memDelta))
end

-- ============================================================================
-- Group 12: M2 Remediation Regression Tests
-- ============================================================================
section("12. M2 Remediation Regression Tests")

-- 12a. zonesPool non-starvation under darkspear_warlock evolved overlap + eviction
do
    local eng = Engine.New(State.DefaultDB(), 999)
    eng:StartRun("darkspear_warlock")
    local er = eng.run
    er.weapons = {
        { id = "shadow_volley", rank = 5, evolved = true, evolutionId = "incinerate_barrage", cooldownTimer = 0, totalDamage = 0 },
        { id = "ranger_cleave", rank = 5, evolved = true, evolutionId = "savage_vorpal_cleave", cooldownTimer = 0, totalDamage = 0 },
        { id = "consecrated_hammer", rank = 5, evolved = true, evolutionId = "silver_hand_reckoning", cooldownTimer = 0.14, totalDamage = 0 },
    }
    er.weaponById = {
        shadow_volley = er.weapons[1],
        ranger_cleave = er.weapons[2],
        consecrated_hammer = er.weapons[3],
    }
    for i = 1, 50 do
        local e = er.pools.enemies:Acquire()
        e.id = 1000 + i
        e.kind = "lordaeron_ghoul"
        e.x = 50 + i * 3
        e.y = 0
        e.radius = 12
        e.hp = 50000
        e.maxHp = 50000
        e.speed = 0
        e.damage = 0
        e.xp = 1
        e.knockVX = 0
        e.knockVY = 0
        e.slowMult = 1
    end
    local starved = 0
    local maxVis = 0
    for t = 1, 20 do
        eng:Step(0.02, {})
        local vis, real = 0, 0
        er.pools.zones:ForEachActive(function(z)
            if z.visualOnly then vis = vis + 1 else real = real + 1 end
        end)
        if vis > maxVis then maxVis = vis end
        -- silver_hand_reckoning starts with cooldownTimer = 0.14, firing at t = 7 (0.14s)
        if t >= 7 and real == 0 then starved = starved + 1 end
    end
    check(starved == 0, "zonesPool never starves silver_hand_reckoning under darkspear_warlock overlap (starved=" .. starved .. ")")
    check(maxVis <= er.pools.zones:GetCapacity() - 8, "visualOnly zones respect 8-slot reserve (maxVis=" .. maxVis .. ")")

    -- Direct eviction check when zonesPool is artificially filled with visualOnly zones
    local runEv = makeBareRun(1201, "forsaken_paladin")
    for i = 1, runEv.pools.zones:GetCapacity() do
        local z = runEv.pools.zones:Acquire()
        z.id = i
        z.kind = "burst_flash"
        z.visualOnly = true
        z.ttl = 5.0
    end
    check(runEv.pools.zones:IsFull(), "zonesPool filled to capacity for eviction test")
    runEv.weapons[1].cooldownTimer = 0
    Combat.UpdateWeapons(runEv, 0.05)
    local realCount = 0
    runEv.pools.zones:ForEachActive(function(z)
        if not z.visualOnly then realCount = realCount + 1 end
    end)
    check(realCount >= 1, "pattern == 'zone' evicts oldest visualOnly zone when pool is full")
end

-- 12b. ranger_cleave r3+ & count=3 single-hit-per-cast deduplication
do
    local run = makeBareRun(1202, "windshaper")
    run.weapons = { { id = "ranger_cleave", rank = 3, evolved = false, cooldownTimer = 0, totalDamage = 0 } }
    run.weaponById = { ranger_cleave = run.weapons[1] }
    local pbEnemy = spawnTestEnemy(run, "thane_automaton", 5, 0, 1000)
    local rearEnemy = spawnTestEnemy(run, "thane_automaton", -45, 0, 1000)
    Combat.UpdateWeapons(run, 0.016)
    check(1000 - pbEnemy.hp == 25, "ranger_cleave r3 deals 1x damage (25) to point-blank enemy (got " .. (1000 - pbEnemy.hp) .. ")")
    check(1000 - rearEnemy.hp == 25, "ranger_cleave r3 still hits rear enemy once for 25 (got " .. (1000 - rearEnemy.hp) .. ")")

    -- count = 3 (projectileBonus = 1) overlapping 60-degree arc deduplication
    local run3 = makeBareRun(1203, "windshaper")
    run3.weapons = { { id = "ranger_cleave", rank = 3, evolved = false, cooldownTimer = 0, totalDamage = 0 } }
    run3.weaponById = { ranger_cleave = run3.weapons[1] }
    run3.stats.projectileBonus = 1
    local ang60 = math.pi / 3
    local overlapEnemy = spawnTestEnemy(run3, "thane_automaton", 70 * math.cos(ang60), 70 * math.sin(ang60), 1000)
    Combat.UpdateWeapons(run3, 0.016)
    check(1000 - overlapEnemy.hp == 25, "ranger_cleave count=3 deals 1x damage (25) at 60 deg overlap (got " .. (1000 - overlapEnemy.hp) .. ")")
end

-- 12c. Boomerang wall-return without early cull
do
    local run = makeBareRun(1204, "windshaper")
    run.player.x = run.arena.MAX_X - 14 -- 1186
    run.player.y = 0
    run.player.facingX = 1
    run.player.facingY = 0
    run.weapons = { { id = "tempest_glaive", rank = 5, evolved = true, evolutionId = "typhoon_crescent", cooldownTimer = 0, totalDamage = 0 } }
    run.weaponById = { tempest_glaive = run.weapons[1] }
    local wallEnemy = spawnTestEnemy(run, "thane_automaton", run.arena.MAX_X - 5, 0, 500)
    Combat.UpdateWeapons(run, 0.05)
    local sawReturning = false
    for _ = 1, 30 do
        Combat.UpdateProjectiles(run, 0.016)
        run.pools.projectiles:ForEachActive(function(p)
            if p.pattern == "boomerang" and p.returning then
                sawReturning = true
            end
        end)
    end
    check(sawReturning, "Boomerang fired near arena wall reverses and sweeps back instead of culling early")
    check(run.pools.projectiles:GetActiveCount() == 0, "Wall boomerang completes return sweep and releases cleanly")
    check(wallEnemy.hp < 500, "Wall boomerang damages enemy near boundary")
end

-- 12d. nordrassil_sanctum_orbs ttl scales with cooldownMult > 1.0
do
    local run = makeBareRun(1205, "windshaper")
    run.stats.cooldownMult = 1.5
    run.weapons = { { id = "earthbind_orbit", rank = 5, evolved = true, evolutionId = "nordrassil_sanctum_orbs", cooldownTimer = 0, totalDamage = 0 } }
    run.weaponById = { earthbind_orbit = run.weapons[1] }
    Combat.UpdateWeapons(run, 0.05)
    local minTtl = math.huge
    run.pools.projectiles:ForEachActive(function(p)
        if p.pattern == "orbital" and p.ttl < minTtl then minTtl = p.ttl end
    end)
    check(minTtl >= 3.0 * 1.5 + 0.25 - 1e-6, "nordrassil_sanctum_orbs ttl covers cooldown * cooldownMult (got " .. tostring(minTtl) .. ")")
    local hadGap = false
    for _ = 1, 120 do
        Combat.UpdateWeapons(run, 0.05)
        Combat.UpdateProjectiles(run, 0.05)
        if run.pools.projectiles:GetActiveCount() ~= 6 then
            hadGap = true
            break
        end
    end
    check(not hadGap, "nordrassil_sanctum_orbs maintains 6 orbs with zero gap at cooldownMult=1.5")
end

-- 12e. mouseActive convergence without oscillation
do
    local eng = Engine.New(State.DefaultDB(), 111)
    eng:StartRun("windshaper")
    local xs = {}
    for i = 1, 6 do
        eng:Step(0.05, { mouseActive = true, targetX = 4.5, targetY = 0 })
        xs[i] = eng:GetSnapshot().player.x
    end
    checkNear(xs[1], 4.5, 1e-6, "mouseActive converges to targetX=4.5 on step 1")
    checkNear(xs[6], 4.5, 1e-6, "mouseActive stays converged at 4.5 without oscillation")
end

-- 12f. snap.events isolation & single level_up emission
do
    local eng = Engine.New(State.DefaultDB(), 1206)
    eng:StartRun("windshaper")
    local s1 = eng:GetSnapshot()
    local s1InitialLen = #s1.events
    check(s1InitialLen == 0, "Initial snapshot events empty")

    -- Mutate xp externally above multiple level thresholds before Step
    eng.run.player.xp = 100
    eng:Step(0.016, {})
    local s2 = eng:GetSnapshot()
    check(#s1.events == s1InitialLen, "Holding s1 = GetSnapshot() is not mutated by subsequent Step/GetSnapshot")
    check(#s2.events >= 1, "s2.events captures newly emitted events")

    local evs = eng:ConsumeEvents()
    local levelUpCount = 0
    for i = 1, #evs do
        if evs[i].kind == "level_up" then
            levelUpCount = levelUpCount + 1
        end
    end
    check(levelUpCount == 1, "External XP surge emits exactly 1 level_up event per LEVEL_UP transition (got " .. levelUpCount .. ")")
end

-- 12g. chestReward cleared upon entering any subsequent CHEST modal (Step, ClaimChest, SelectUpgrade)
do
    local eng = Engine.New(State.DefaultDB(), 1207)
    eng:StartRun("windshaper")

    -- 1. First chest via Step
    Combat.SpawnPickup(eng.run, "chest", eng.run.player.x, eng.run.player.y, 1)
    eng:Step(0.016, {})
    local sFirst = eng:GetSnapshot()
    check(sFirst.phase == "CHEST" and sFirst.chestReward == nil, "1st CHEST via Step starts with chestReward == nil")
    local ok1, r1 = eng:ClaimChest()
    local sAfter1 = eng:GetSnapshot()
    check(ok1 and type(r1) == "table" and type(sAfter1.chestReward) == "table"
        and sAfter1.chestReward ~= r1 and sAfter1.chestReward.kind == r1.kind
        and sAfter1.chestReward.id == r1.id and sAfter1.chestReward.name == r1.name
        and sAfter1.chestReward.rank == r1.rank,
        "ClaimChest populates isolated chestReward snapshot matching 1st reward")

    -- 2. Second chest via Step clears stale 1st chestReward
    Combat.SpawnPickup(eng.run, "chest", eng.run.player.x, eng.run.player.y, 1)
    eng:Step(0.016, {})
    local sSecond = eng:GetSnapshot()
    check(sSecond.phase == "CHEST" and sSecond.chestReward == nil, "2nd CHEST via Step clears stale chestReward to nil")
    local ok2, r2 = eng:ClaimChest()
    local sAfter2 = eng:GetSnapshot()
    check(ok2 and type(r2) == "table" and type(sAfter2.chestReward) == "table"
        and sAfter2.chestReward ~= r2 and sAfter2.chestReward.kind == r2.kind
        and sAfter2.chestReward.id == r2.id and sAfter2.chestReward.name == r2.name
        and sAfter2.chestReward.rank == r2.rank,
        "2nd ClaimChest populates isolated new chestReward")

    -- 3. Queued consecutive chests via ClaimChest clears stale chestReward
    Combat.SpawnPickup(eng.run, "chest", eng.run.player.x, eng.run.player.y, 1)
    Combat.SpawnPickup(eng.run, "chest", eng.run.player.x, eng.run.player.y, 1)
    eng:Step(0.016, {})
    check(eng:GetSnapshot().phase == "CHEST" and eng:GetSnapshot().chestReward == nil, "1st of 2 queued chests starts with chestReward == nil")
    local okQ1, rQ1 = eng:ClaimChest()
    check(okQ1 and type(rQ1) == "table", "1st queued chest claimed")
    local sQueued = eng:GetSnapshot()
    check(sQueued.phase == "CHEST" and sQueued.chestReward == nil, "2nd queued CHEST via ClaimChest clears stale chestReward to nil")
    local okQ2, rQ2 = eng:ClaimChest()
    local sAfterQ2 = eng:GetSnapshot()
    check(okQ2 and type(rQ2) == "table" and type(sAfterQ2.chestReward) == "table"
        and sAfterQ2.chestReward ~= rQ2 and sAfterQ2.chestReward.kind == rQ2.kind
        and sAfterQ2.chestReward.id == rQ2.id and sAfterQ2.chestReward.name == rQ2.name
        and sAfterQ2.chestReward.rank == rQ2.rank,
        "2nd queued ClaimChest populates isolated new chestReward")

    -- 4. Post-level-up chest via SelectUpgrade clears stale chestReward
    eng.run.player.xp = eng.run.player.nextLevelXp
    eng:Step(0.016, {})
    check(eng:GetSnapshot().phase == "LEVEL_UP", "XP threshold enters LEVEL_UP")
    eng.run.pendingChests = (eng.run.pendingChests or 0) + 1
    local okSel = eng:SelectUpgrade(1)
    local sPostLvl = eng:GetSnapshot()
    check(okSel and sPostLvl.phase == "CHEST" and sPostLvl.chestReward == nil, "CHEST entered via SelectUpgrade clears stale chestReward to nil")
    eng:ClaimChest()
end

-- 12h. GetSnapshot() read-only purity, NS.Data/event isolation, extra-key scrubbing & nil container recovery
do
    local eng = Engine.New(State.DefaultDB(), 4005)
    eng:StartRun("darkspear_warlock")

    -- Add a passive and level-up choices so weapons, passives, choices, and all 4 pools are populated
    eng.run.passives[1] = { id = "gale_boots", rank = 1 }
    eng.run.passiveById.gale_boots = eng.run.passives[1]
    State.RecomputeStats(eng.run)

    local enemy = spawnTestEnemy(eng.run, "zephyr_wisp", 160, 0, 50)
    enemy.color = Data.Enemies.zephyr_wisp.color
    local proj = eng.run.pools.projectiles:Acquire()
    proj.id = 9001
    proj.kind = "projectile"
    proj.x, proj.y, proj.radius, proj.ttl = 200, 0, 8, 5.0
    proj.isEnemy = false
    proj.color = Data.Weapons.shadow_volley.color

    local zone = eng.run.pools.zones:Acquire()
    zone.id = 9002
    zone.kind = "ground_zone"
    zone.x, zone.y, zone.radius, zone.ttl = 240, 0, 40, 5.0
    zone.visualOnly = false
    zone.color = Data.Weapons.consecrated_hammer.color

    local pickup = Combat.SpawnPickup(eng.run, "xp_small", 220, 0, 1)

    -- 1. chestReward isolation (including color subtable) + extra-key scrubbing
    eng.run.pendingChests = 1
    eng:Step(1 / 30, {})
    local okClaim, claimedReward = eng:ClaimChest()
    check(okClaim and type(claimedReward) == "table", "Chest claimed for purity test")
    local origRewardKind = eng.run.chestReward.kind
    local origWeaponColor1 = Data.Weapons.shadow_volley.color[1]
    local origEnemyColor1 = Data.Enemies.zephyr_wisp.color[1]
    local origPassiveColor1 = Data.Passives.gale_boots.color[1]
    local origHammerColor1 = Data.Weapons.consecrated_hammer.color[1]
    local origPickupColor1 = Data.Pickups.xp_small.color[1]

    -- Push a chain_arc event with color into the active event buffer before GetSnapshot
    eng.run.events[#eng.run.events + 1] = {
        kind = "chain_arc", x1 = 0, y1 = 0, x2 = 10, y2 = 10, ttl = 0.2,
        color = Data.Weapons.storm_chain.color,
    }
    local origChainColor1 = Data.Weapons.storm_chain.color[1]

    local snap1 = eng:GetSnapshot()
    check(snap1.chestReward ~= eng.run.chestReward, "snap.chestReward is NOT the same table reference as engine.run.chestReward")
    snap1.chestReward.kind = "CORRUPTED"
    snap1.chestReward.extraChestKey = "stale"
    if snap1.chestReward.color then
        snap1.chestReward.color[1] = 0.12345
    end
    check(eng.run.chestReward.kind == origRewardKind, "Mutating snap.chestReward.kind does not mutate engine.run.chestReward.kind")

    -- 2. row.color isolation against NS.Data.*
    check(snap1.pools.enemies.active[1].color ~= Data.Enemies.zephyr_wisp.color, "Enemy row.color does not alias NS.Data.Enemies")
    snap1.pools.enemies.active[1].color[1] = 0.12345
    snap1.pools.enemies.active[1].color.extraCol = "bad"
    snap1.pools.enemies.active[1].extraEnemyKey = "stale"
    check(Data.Enemies.zephyr_wisp.color[1] == origEnemyColor1, "Mutating enemy row.color[1] does not corrupt NS.Data.Enemies")

    snap1.pools.projectiles.active[1].color[1] = 0.12345
    snap1.pools.projectiles.active[1].extraProjKey = "stale"
    check(Data.Weapons.shadow_volley.color[1] == origWeaponColor1, "Mutating projectile row.color[1] does not corrupt NS.Data.Weapons")

    snap1.pools.zones.active[1].color[1] = 0.12345
    snap1.pools.zones.active[1].extraZoneKey = "stale"
    check(Data.Weapons.consecrated_hammer.color[1] == origHammerColor1, "Mutating zone row.color[1] does not corrupt NS.Data.Weapons")

    snap1.pools.pickups.active[1].color[1] = 0.12345
    snap1.pools.pickups.active[1].extraPickupKey = "stale"
    check(Data.Pickups.xp_small.color[1] == origPickupColor1, "Mutating pickup row.color[1] does not corrupt NS.Data.Pickups")

    snap1.player.weapons[1].color[1] = 0.12345
    snap1.player.weapons[1].extraWeaponKey = "stale"
    check(Data.Weapons.shadow_volley.color[1] == origWeaponColor1, "Mutating weapon row.color[1] does not corrupt NS.Data.Weapons")

    snap1.player.passives[1].color[1] = 0.12345
    snap1.player.passives[1].extraPassiveKey = "stale"
    check(Data.Passives.gale_boots.color[1] == origPassiveColor1, "Mutating passive row.color[1] does not corrupt NS.Data.Passives")

    -- 3. snap.events isolation against ConsumeEvents() and nested reward/color
    check(#snap1.events >= 2, "Snapshot events populated before ConsumeEvents")
    local chestClaimedIdx, chainArcIdx = nil, nil
    for i = 1, #snap1.events do
        if snap1.events[i].kind == "chest_claimed" then
            chestClaimedIdx = i
        elseif snap1.events[i].kind == "chain_arc" then
            chainArcIdx = i
        end
    end
    check(chestClaimedIdx ~= nil and chainArcIdx ~= nil, "Both chest_claimed and chain_arc events visible in snap.events")
    if chestClaimedIdx then
        snap1.events[chestClaimedIdx].kind = "CORRUPTED_EVENT"
        snap1.events[chestClaimedIdx].extraEventKey = "stale"
        if snap1.events[chestClaimedIdx].reward then
            snap1.events[chestClaimedIdx].reward.kind = "CORRUPTED_REWARD"
        end
    end
    if chainArcIdx and snap1.events[chainArcIdx].color then
        snap1.events[chainArcIdx].color[1] = 0.12345
    end
    check(Data.Weapons.storm_chain.color[1] == origChainColor1, "Mutating chain_arc event color does not corrupt NS.Data.Weapons")

    -- 4. LEVEL_UP choices color isolation & extra key scrub
    eng.run.player.xp = eng.run.player.nextLevelXp
    eng:Step(1 / 30, {})
    local snapChoice = eng:GetSnapshot()
    check(snapChoice.phase == "LEVEL_UP" and #snapChoice.choices == 3, "Entered LEVEL_UP for choice purity test")
    snapChoice.choices[1].extraChoiceKey = "stale"
    if snapChoice.choices[1].color then
        local cId = snapChoice.choices[1].id
        local cKind = snapChoice.choices[1].kind
        local dataRef = (cKind == "weapon" and Data.Weapons[cId]) or (cKind == "passive" and Data.Passives[cId]) or (cKind == "evolution" and Data.Evolutions[cId])
        local origC1 = dataRef and dataRef.color and dataRef.color[1]
        snapChoice.choices[1].color[1] = 0.12345
        if origC1 then
            check(dataRef.color[1] == origC1, "Mutating snap.choices[1].color[1] does not corrupt NS.Data")
        end
    end

    -- Verify ConsumeEvents() was completely unaffected by mutations on snap1.events
    local drained = eng:ConsumeEvents()
    local sawOriginalChestClaimed = false
    for i = 1, #drained do
        if drained[i].kind == "chest_claimed" then
            sawOriginalChestClaimed = true
            check(drained[i].reward == nil or drained[i].reward.kind == origRewardKind,
                "Mutating snap.events[i].reward did not corrupt ConsumeEvents() reward")
        end
        check(drained[i].kind ~= "CORRUPTED_EVENT", "Mutating snap.events[i].kind did not corrupt ConsumeEvents()")
    end
    check(sawOriginalChestClaimed, "ConsumeEvents() retains uncorrupted chest_claimed event")

    -- Re-emit an event so resNext1 populates events[1] and verifies extraEventKey was scrubbed
    eng.run.events[#eng.run.events + 1] = { kind = "heal", amount = 10 }

    -- 5. Corrupt/nil top-level containers on snap1 (buf 1) and snapChoice (buf 2) before rotating back
    snap1.player.weapons[1].color = nil
    snap1.pools.enemies.active[1].color = "corrupt"
    snap1.pools.enemies.active.extraArrayKey = "stale"
    snap1.player.extraPlayerKey = "stale"
    snap1.player = nil
    snap1.arena = nil
    snap1.pools = nil
    snap1.hud = nil
    snap1.summary = nil
    snap1.choices = nil
    snap1.events = nil
    snap1.chestReward = nil

    -- Call GetSnapshot() twice more to hit both buffer 1 (snap1) and buffer 2 (snapChoice)
    local okNext1, resNext1 = pcall(function() return eng:GetSnapshot() end)
    local okNext2, resNext2 = pcall(function() return eng:GetSnapshot() end)
    check(okNext1 and okNext2, "GetSnapshot() survives snap.player=nil / snap.pools=nil across both double-buffers")
    if okNext1 and okNext2 then
        -- resNext1 reuses snap1's buffer (buf 1)
        check(type(resNext1.player) == "table" and resNext1.player.extraPlayerKey == nil, "Restored snap.player and scrubbed extra key")
        check(type(resNext1.arena) == "table" and type(resNext1.pools) == "table" and type(resNext1.hud) == "table" and type(resNext1.summary) == "table",
            "Restored all top-level snapshot containers")
        check(resNext1.pools.enemies.active[1].extraEnemyKey == nil, "Enemy extra key does not persist in _rowCache")
        check(resNext1.pools.enemies.active.extraArrayKey == nil, "Pool active array extra key does not persist")
        check(resNext1.pools.enemies.active[1].color[1] == origEnemyColor1 and resNext1.pools.enemies.active[1].color.extraCol == nil,
            "Enemy row.color restored and scrubbed")
        check(resNext1.pools.projectiles.active[1].extraProjKey == nil and resNext1.pools.projectiles.active[1].color[1] == origWeaponColor1,
            "Projectile extra key scrubbed and color restored")
        check(resNext1.pools.zones.active[1].extraZoneKey == nil and resNext1.pools.zones.active[1].color[1] == origHammerColor1,
            "Zone extra key scrubbed and color restored")
        check(resNext1.pools.pickups.active[1].extraPickupKey == nil and resNext1.pools.pickups.active[1].color[1] == origPickupColor1,
            "Pickup extra key scrubbed and color restored")
        check(resNext1.player.weapons[1].extraWeaponKey == nil and resNext1.player.weapons[1].color[1] == origWeaponColor1,
            "Weapon extra key scrubbed and color restored")
        check(resNext1.player.passives[1].extraPassiveKey == nil and resNext1.player.passives[1].color[1] == origPassiveColor1,
            "Passive extra key scrubbed and color restored")
        check(type(resNext1.chestReward) == "table" and resNext1.chestReward.extraChestKey == nil and resNext1.chestReward.kind == origRewardKind,
            "ChestReward extra key scrubbed and kind restored")
        check(resNext1.events[1] and resNext1.events[1].extraEventKey == nil and resNext1.events[1].kind == "heal",
            "Event extra key scrubbed on reused event slot")
        -- resNext2 reuses snapChoice's buffer (buf 2)
        check(resNext2.choices[1].extraChoiceKey == nil, "Choice extra key does not persist in _rowCache")
    end

    -- Verify MENU (not run) GetSnapshot() also recovers from nilled containers
    eng:ReturnToMenu()
    local sMenu1 = eng:GetSnapshot()
    sMenu1.player = nil
    sMenu1.pools = nil
    local okM1 = pcall(function() return eng:GetSnapshot() end)
    local okM2, sMenu2 = pcall(function() return eng:GetSnapshot() end)
    check(okM1 and okM2 and type(sMenu2.player) == "table" and type(sMenu2.pools) == "table",
        "MENU GetSnapshot() also recovers from nilled top-level containers")
    check(enemy ~= nil and proj ~= nil and zone ~= nil and pickup ~= nil, "Test entities valid")
end

-- ============================================================================
-- Group 13: M4.2 Defensive Hardening & Wall Physics Regression Tests
-- ============================================================================
section("13. M4.2 Defensive Hardening & Wall Physics Regression Tests")

do
    -- 13a. SpawnPickup rejects non-positive values (<= 0) and never subtracts HP
    local run = makeBareRun(1301, "windshaper")
    run.player.hp = 50
    local pHealNeg = Combat.SpawnPickup(run, "heal", run.player.x, run.player.y, -20)
    local pHealZero = Combat.SpawnPickup(run, "heal", run.player.x + 100, run.player.y, 0)
    local pXpNeg = Combat.SpawnPickup(run, "xp_small", run.player.x + 200, run.player.y, -5)
    local pGoldZero = Combat.SpawnPickup(run, "gold", run.player.x + 300, run.player.y, 0)
    check(pHealNeg ~= nil and pHealNeg.value > 0, "SpawnPickup('heal', -20) falls back to positive value")
    check(pHealZero ~= nil and pHealZero.value > 0, "SpawnPickup('heal', 0) falls back to positive value")
    check(pXpNeg ~= nil and pXpNeg.value > 0, "SpawnPickup('xp_small', -5) falls back to positive value")
    check(pGoldZero ~= nil and pGoldZero.value > 0, "SpawnPickup('gold', 0) falls back to positive value")
    Combat.UpdatePickups(run, 0.05)
    check(run.player.hp > 50, "Collecting fallback heal pickup heals player instead of damaging")

    -- 13b. WaveDirector spawnEnemy falls back to def.triggersVictory == true when override is nil
    local runVic = makeBareRun(1302, "windshaper")
    local origBossVic = Data.Enemies.boss_kazrogal.triggersVictory
    local origEvents = Data.Waves.Events
    Data.Enemies.boss_kazrogal.triggersVictory = true
    Data.Waves.Events = {
        { id = "test_nil_override_boss", time = 0, kind = "boss", enemyId = "boss_kazrogal", count = 1, hpScale = 1.0, dropsChest = false, triggersVictory = nil },
    }
    WaveDirector.Update(runVic, 0.05)
    Data.Enemies.boss_kazrogal.triggersVictory = origBossVic
    Data.Waves.Events = origEvents
    local bossSpawnedVic = false
    runVic.pools.enemies:ForEachActive(function(e)
        if e.kind == "boss_kazrogal" and e.triggersVictory == true then
            bossSpawnedVic = true
        end
    end)
    check(bossSpawnedVic, "WaveDirector spawnEnemy inherits def.triggersVictory == true when override is nil")

    -- 13c. WaveDirector wall-reflection prevents spawn compression onto east wall
    local runWall = makeBareRun(1303, "darkspear_warlock")
    runWall.player.x = runWall.arena.MAX_X - 14
    runWall.player.y = 0
    for step = 1, 40 do
        runWall.elapsed = step * 0.5
        WaveDirector.Update(runWall, 0.5)
    end
    local interiorCount, totalWallSpawns, outOfBounds = 0, 0, 0
    runWall.pools.enemies:ForEachActive(function(e)
        totalWallSpawns = totalWallSpawns + 1
        local r = e.radius or 12
        if e.x < runWall.arena.MIN_X + r - 1e-4 or e.x > runWall.arena.MAX_X - r + 1e-4
            or e.y < runWall.arena.MIN_Y + r - 1e-4 or e.y > runWall.arena.MAX_Y - r + 1e-4 then
            outOfBounds = outOfBounds + 1
        end
        if e.x < runWall.arena.MAX_X - r - 20 then
            interiorCount = interiorCount + 1
        end
    end)
    check(totalWallSpawns > 5 and outOfBounds == 0, "Wall-reflected spawns stay strictly inside arena bounds")
    check(interiorCount > 0, "Wall-reflected spawns spread into interior instead of compressing onto east wall")

    -- 13d. Combat damagePlayer pushes d==0 and wall-adjacent enemies inward away from east wall
    local runPush = makeBareRun(1304, "darkspear_warlock")
    runPush.player.x = runPush.arena.MAX_X - 14
    runPush.player.y = 0
    runPush.player.invulnTimer = 0
    local eZero = spawnTestEnemy(runPush, "zephyr_wisp", runPush.player.x, 0, 500)
    local eEast = spawnTestEnemy(runPush, "zephyr_wisp", runPush.arena.MAX_X - 11, 0, 500)
    Combat.UpdateEnemyCollisions(runPush, 0.016)
    check(eZero.knockVX < 0, "d==0 hit-push at east wall pushes enemy inward (knockVX < 0, got " .. tostring(eZero.knockVX) .. ")")
    check(eEast.knockVX < 0, "Wall-adjacent hit-push at east wall reflects inward (knockVX < 0, got " .. tostring(eEast.knockVX) .. ")")
end

-- ============================================================================
-- Summary
-- ============================================================================
io.write(string.format("\nSummary: %d passed, %d failed\n", totalPassed, totalFailed))
if totalFailed > 0 then
    os.exit(1)
end
os.exit(0)
