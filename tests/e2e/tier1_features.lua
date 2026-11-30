-- tests/e2e/tier1_features.lua
-- Tier 1: 60 Isolated Feature Tests (T1-F01-01 .. T1-F12-05), 5 per Feature F1-F12.
-- Strict Lua 5.1 compatible, opaque-box against PROJECT.md & TEST_INFRA.md.

local M = {
  name = "Tier 1: Isolated Features (60 tests)",
}

local function stepUntil(eng, maxSteps, dt, inputFn, predFn)
  for step = 1, maxSteps do
    local snap = eng:GetSnapshot()
    if predFn(snap, step) then
      return true, snap, step
    end
    if snap.phase == "LEVEL_UP" then
      eng:SelectUpgrade(1)
    elseif snap.phase == "CHEST" then
      eng:ClaimChest()
    elseif snap.phase == "PLAYING" then
      local inp = inputFn and inputFn(snap, step) or { moveX = 0, moveY = 0, mouseActive = false }
      eng:Step(dt, inp)
    else
      break
    end
  end
  return false, eng:GetSnapshot(), maxSteps
end

local function moveIntoEnemyInput(snap)
  local enemies = {}
  local pe = snap.pools and snap.pools.enemies
  if type(pe) == "table" then
    enemies = pe.active or pe.items or pe
  end
  local px = snap.player and snap.player.x or 0
  local py = snap.player and snap.player.y or 0
  local bestE, bestD2 = nil, 1e15
  for i = 1, #enemies do
    local e = enemies[i]
    local dx = (e.x or 0) - px
    local dy = (e.y or 0) - py
    local d2 = dx * dx + dy * dy
    if d2 < bestD2 then
      bestD2 = d2
      bestE = e
    end
  end
  if bestE and bestD2 > 1e-6 then
    local d = math.sqrt(bestD2)
    return { moveX = ((bestE.x or 0) - px) / d, moveY = ((bestE.y or 0) - py) / d, mouseActive = false }
  end
  return { moveX = 0, moveY = 0, mouseActive = false }
end

function M.run(runner, ctx)
  local probe = ctx.probe

  -- =========================================================================
  -- F1: .toc Manifest & AddOn Packaging (T1-F01-01 .. T1-F01-05)
  -- =========================================================================
  runner.test("T1-F01-01 .toc parses 16001, camelot, SavedVariables", function(assert)
    local parsed = ctx.TocLoader.ParseTOC(ctx.tocPath)
    assert.isTrue(parsed.ok, parsed.message)
    assert.match(parsed.manifest.headers.Interface or "", "16001")
    local hasCamelot = false
    for i = 1, #parsed.manifest.gameTypes do
      if parsed.manifest.gameTypes[i]:lower() == "camelot" then hasCamelot = true end
    end
    assert.isTrue(hasCamelot, "AllowLoadGameType must include camelot")
    local hasDB = false
    for i = 1, #parsed.manifest.savedVariables do
      if parsed.manifest.savedVariables[i] == "WoWForeverSurvivorDB" then hasDB = true end
    end
    assert.isTrue(hasDB, "SavedVariables must include WoWForeverSurvivorDB")
  end)

  runner.test("T1-F01-02 .toc listed .lua files exist and Init.lua is last", function(assert)
    local parsed = ctx.TocLoader.ParseTOC(ctx.tocPath)
    assert.isTrue(parsed.ok, parsed.message)
    local files = parsed.manifest.files
    assert.ge(#files, 12, "Expected >= 12 AddOn lua files")
    for i = 1, #files do
      local fh = io.open(files[i].fullPath, "rb")
      assert.notNil(fh, "Missing listed file: " .. files[i].fullPath)
      fh:close()
    end
    assert.equal(files[#files].relPath, "Init.lua", "Init.lua must be loaded last")
  end)

  runner.test("T1-F01-03 LoadAddon populates shared NS modules cleanly", function(assert)
    local _, res = ctx.bootFresh()
    local NS = res.NS
    assert.notNil(NS.Compat, "NS.Compat")
    assert.notNil(NS.Data, "NS.Data")
    assert.notNil(NS.Pool, "NS.Pool")
    assert.notNil(NS.State, "NS.State")
    assert.notNil(NS.Combat, "NS.Combat")
    assert.notNil(NS.WaveDirector, "NS.WaveDirector")
    assert.notNil(NS.Engine, "NS.Engine")
    assert.notNil(NS.UI, "NS.UI")
    assert.notNil(NS.Init, "NS.Init")
  end)

  runner.test("T1-F01-04 _G snapshot shows no stray global variable leaks", function(assert)
    local mock = ctx.WowMock.New()
    local before = {}
    for k in pairs(mock._env) do before[k] = true end
    local res = ctx.TocLoader.BootAddon(ctx.tocPath, mock)
    assert.isTrue(res.ok, res.message)
    local forbiddenLeaks = { player = true, enemies = true, dt = true, NS = true, engine = true, state = true }
    for k in pairs(mock._env) do
      if not before[k] then
        assert.isNil(forbiddenLeaks[k], "Unexpected global leak: " .. tostring(k))
      end
    end
    assert.notNil(rawget(mock._env, "WoWForeverSurvivorDB"), "WoWForeverSurvivorDB should exist after ADDON_LOADED")
  end)

  runner.test("T1-F01-05 Independent sandbox instances have zero cross-contamination", function(assert)
    local _, res1 = ctx.bootFresh()
    local _, res2 = ctx.bootFresh()
    local e1 = probe.getEngine(res1)
    local e2 = probe.getEngine(res2)
    local heroId = probe.catalogList(res1.NS.Data.Heroes)[1].id
    e1:StartRun(heroId)
    e1:Step(0.5, probe.idleInput())
    assert.equal(e1:GetSnapshot().phase, "PLAYING")
    assert.equal(e2:GetSnapshot().phase, "MENU", "Second sandbox engine must remain in MENU")
  end)

  -- =========================================================================
  -- F2: Lua 5.1 Sandbox & Compat.lua Guarded APIs (T1-F02-01 .. T1-F02-05)
  -- =========================================================================
  runner.test("T1-F02-01 600 ticks in stripped Lua 5.1 sandbox triggers zero violations", function(assert)
    local mock, res = ctx.bootFresh()
    local eng = probe.getEngine(res)
    local heroId = probe.catalogList(res.NS.Data.Heroes)[1].id
    eng:StartRun(heroId)
    for _ = 1, 600 do
      local s = eng:GetSnapshot()
      if s.phase == "LEVEL_UP" then eng:SelectUpgrade(1)
      elseif s.phase == "CHEST" then eng:ClaimChest()
      elseif s.phase == "PLAYING" then eng:Step(1/60, probe.idleInput())
      end
    end
    assert.equal(#mock:GetSecretAccessLog(), 0, "Zero C_Secrets accesses allowed")
  end)

  runner.test("T1-F02-02 NS.Compat math helpers Clamp, DistSq, Normalize", function(assert)
    local _, res = ctx.bootFresh()
    local C = res.NS.Compat
    assert.equal(C.Clamp(15, 0, 10), 10)
    assert.equal(C.Clamp(-5, 0, 10), 0)
    assert.equal(C.DistSq(0, 0, 3, 4), 25)
    local nx, ny = C.Normalize(3, 4)
    assert.near(nx, 0.6, 1e-5)
    assert.near(ny, 0.8, 1e-5)
  end)

  runner.test("T1-F02-03 NS.Compat.NewRNG is deterministic and range-bounded [0, 1)", function(assert)
    local _, res = ctx.bootFresh()
    local r1 = res.NS.Compat.NewRNG(42)
    local r2 = res.NS.Compat.NewRNG(42)
    local r3 = res.NS.Compat.NewRNG(43)
    local draw = function(rng)
      if type(rng) == "function" then return rng() end
      if rng.Next then return rng:Next() end
      if rng.Random then return rng:Random() end
      return rng:Float()
    end
    local diffFound = false
    for _ = 1, 50 do
      local v1, v2, v3 = draw(r1), draw(r2), draw(r3)
      assert.ge(v1, 0)
      assert.lt(v1, 1)
      assert.equal(v1, v2, "Same seed must match")
      if math.abs(v1 - v3) > 1e-9 then diffFound = true end
    end
    assert.isTrue(diffFound, "Different seed should diverge")
  end)

  runner.test("T1-F02-04 NS.Compat.SafePlaySound delegates to PlaySound cleanly", function(assert)
    local mock, res = ctx.bootFresh()
    local before = #mock:GetSoundLog()
    res.NS.Compat.SafePlaySound(mock._env.SOUNDKIT.IG_MAINMENU_OPEN)
    assert.gt(#mock:GetSoundLog(), before, "SafePlaySound should record sound in wow_mock")
  end)

  runner.test("T1-F02-05 NS.Compat.HasBackdropTemplate and IconOrColor", function(assert)
    local _, res = ctx.bootFresh()
    local C = res.NS.Compat
    assert.isTrue(type(C.HasBackdropTemplate()) == "boolean")
    local w = probe.catalogList(res.NS.Data.Weapons)[1]
    local c = w.color or { 1, 1, 1, 1 }
    local icon, r, g, b, a = C.IconOrColor(w.icon, c[1], c[2], c[3], c[4])
    assert.notNil(icon or r, "IconOrColor should return valid icon path/id or RGBA")
    if r ~= nil then
      assert.ge(r, 0); assert.le(r, 1)
      assert.ge(g, 0); assert.le(g, 1)
      assert.ge(b, 0); assert.le(b, 1)
      assert.ge(a, 0); assert.le(a, 1)
    end
    local fbIcon, fr, fg, fb, fa = C.IconOrColor("", 0.2, 0.4, 0.6, 0.8)
    assert.isNil(fbIcon, "Empty icon path should normalize to nil")
    assert.near(fr, 0.2, 1e-6); assert.near(fg, 0.4, 1e-6); assert.near(fb, 0.6, 1e-6); assert.near(fa, 0.8, 1e-6)
  end)

  -- =========================================================================
  -- F3: WoW Forever Themed Data/* Catalogs (T1-F03-01 .. T1-F03-05)
  -- =========================================================================
  runner.test("T1-F03-01 Data.Heroes has >= 4 valid hero definitions", function(assert)
    local _, res = ctx.bootFresh()
    local heroes = probe.catalogList(res.NS.Data.Heroes)
    assert.ge(#heroes, 4, "Expected >= 4 heroes")
    for i = 1, #heroes do
      local h = heroes[i]
      assert.notNil(h.id)
      assert.notNil(h.name)
      assert.notNil(h.startingWeapon)
      assert.gt(h.maxHp or h.baseHp or h.hp or (h.stats and h.stats.maxHp) or 0, 0)
      assert.gt(h.speed or h.moveSpeed or (h.stats and h.stats.moveSpeed) or 0, 0)
    end
  end)

  runner.test("T1-F03-02 Data.Weapons (>= 6, 5 ranks) and Data.Evolutions (>= 6)", function(assert)
    local _, res = ctx.bootFresh()
    local weapons = probe.catalogList(res.NS.Data.Weapons)
    local evos = probe.catalogList(res.NS.Data.Evolutions)
    assert.ge(#weapons, 6, "Expected >= 6 base weapons")
    assert.ge(#evos, 6, "Expected >= 6 evolved weapons")
    for i = 1, #weapons do
      local w = weapons[i]
      assert.notNil(w.ranks, "Weapon missing ranks: " .. tostring(w.id))
      assert.ge(#w.ranks, 5, "Weapon must have 5 ranks: " .. tostring(w.id))
    end
  end)

  runner.test("T1-F03-03 Data.Passives has >= 6 valid passive definitions", function(assert)
    local _, res = ctx.bootFresh()
    local passives = probe.catalogList(res.NS.Data.Passives)
    assert.ge(#passives, 6, "Expected >= 6 passives")
    for i = 1, #passives do
      local p = passives[i]
      assert.notNil(p.id)
      assert.notNil(p.name)
      assert.ge(p.maxRank or (p.ranks and #p.ranks) or 1, 1)
    end
  end)

  runner.test("T1-F03-04 Data.Enemies includes >= 8 types, elite, mini-boss, final boss", function(assert)
    local _, res = ctx.bootFresh()
    local enemies = probe.catalogList(res.NS.Data.Enemies)
    assert.ge(#enemies, 8, "Expected >= 8 enemy types")
    local hasElite, hasBoss = false, false
    for i = 1, #enemies do
      local e = enemies[i]
      assert.gt(e.hp or e.maxHp or 0, 0)
      assert.gt(e.speed or 0, 0)
      if e.isElite then hasElite = true end
      if e.isBoss or e.isMiniBoss then hasBoss = true end
    end
    assert.isTrue(hasElite, "Must define elite enemy type")
    assert.isTrue(hasBoss, "Must define boss/mini-boss enemy type")
  end)

  runner.test("T1-F03-05 Data.Waves spans 0..300s+ and Data.Blessings has meta-upgrades", function(assert)
    local _, res = ctx.bootFresh()
    local wavesTbl = res.NS.Data.Waves
    local waves = probe.catalogList((type(wavesTbl) == "table" and wavesTbl.Stages) or wavesTbl)
    local blessings = probe.catalogList(res.NS.Data.Blessings)
    assert.ge(#waves, 3, "Expected >= 3 wave phases")
    local maxTime = (type(wavesTbl) == "table" and wavesTbl.VictoryTime) or 0
    for i = 1, #waves do
      local t = waves[i].endTime or waves[i].startTime or waves[i].time or 0
      if t > maxTime then maxTime = t end
    end
    assert.ge(maxTime, 240, "Waves should span toward 5:00 (300s)")
    assert.ge(#blessings, 3, "Expected >= 3 Legacy blessings")
  end)

  -- =========================================================================
  -- F4: Bounded Object Pool, Run State & Meta-DB (T1-F04-01 .. T1-F04-05)
  -- =========================================================================
  runner.test("T1-F04-01 Pool Acquire, Release, ForEachActive, GetStats", function(assert)
    local _, res = ctx.bootFresh()
    local resets = 0
    local pool = res.NS.Pool.New(5, function() return {} end, function() resets = resets + 1 end)
    local a = pool:Acquire()
    local b = pool:Acquire()
    local c = pool:Acquire()
    assert.notNil(a); assert.notNil(b); assert.notNil(c)
    pool:Release(b)
    local visited = 0
    pool:ForEachActive(function() visited = visited + 1 end)
    assert.equal(visited, 2)
    local st = pool:GetStats()
    assert.equal(st.active, 2)
    assert.equal(st.capacity, 5)
    assert.equal(st.highWater, 3)
    assert.ge(resets, 1)
  end)

  runner.test("T1-F04-02 Pool ReleaseAll resets and reuses within capacity", function(assert)
    local _, res = ctx.bootFresh()
    local created, resets = 0, 0
    local pool = res.NS.Pool.New(4, function() created = created + 1; return {} end, function() resets = resets + 1 end)
    for _ = 1, 4 do pool:Acquire() end
    pool:ReleaseAll()
    assert.equal(pool:GetStats().active, 0)
    assert.ge(resets, 4)
    pool:Acquire()
    assert.equal(pool:GetStats().active, 1)
    assert.le(pool:GetStats().totalCreated, 4)
  end)

  runner.test("T1-F04-03 State DefaultDB and MergeDB produce valid schema", function(assert)
    local _, res = ctx.bootFresh()
    local d1 = res.NS.State.DefaultDB()
    local d2 = res.NS.State.MergeDB(nil)
    assert.ge(d1.gold or 0, 0)
    assert.notNil(d1.blessings)
    assert.notNil(d1.bestRun or d1.records)
    assert.ge(d2.gold or 0, 0)
    assert.notNil(d2.blessings)
    assert.notNil(d2.bestRun or d2.records)
  end)

  runner.test("T1-F04-04 PurchaseBlessing deducts gold and increments rank", function(assert)
    local _, res = ctx.bootFresh()
    local db = res.NS.State.DefaultDB()
    db.gold = 10000
    local eng = res.NS.Engine.New(db, 1001)
    local bl = probe.catalogList(res.NS.Data.Blessings)[1]
    local ok = eng:PurchaseBlessing(bl.id)
    assert.truthy(ok, "PurchaseBlessing should succeed with 10000 gold")
    assert.lt(db.gold, 10000)
    assert.equal(db.blessings[bl.id], 1)
  end)

  runner.test("T1-F04-05 Purchased blessing alters starting run stats", function(assert)
    local _, res = ctx.bootFresh()
    local heroId = probe.catalogList(res.NS.Data.Heroes)[1].id
    local dbBase = res.NS.State.DefaultDB()
    local engBase = res.NS.Engine.New(dbBase, 1001)
    engBase:StartRun(heroId)
    local pBase = engBase:GetSnapshot().player

    local dbBuff = res.NS.State.DefaultDB()
    dbBuff.gold = 50000
    local engBuff = res.NS.Engine.New(dbBuff, 1001)
    local blessings = probe.catalogList(res.NS.Data.Blessings)
    for i = 1, #blessings do
      engBuff:PurchaseBlessing(blessings[i].id)
    end
    engBuff:StartRun(heroId)
    local pBuff = engBuff:GetSnapshot().player
    local improved = (pBuff.maxHp > pBase.maxHp) or (pBuff.speed > pBase.speed)
      or ((pBuff.damageMult or 1) > (pBase.damageMult or 1))
      or ((pBuff.goldMult or 1) > (pBase.goldMult or 1))
    assert.isTrue(improved, "Purchased blessings should improve player stats")
  end)

  -- =========================================================================
  -- F5: Simulation Engine Lifecycle (T1-F05-01 .. T1-F05-05)
  -- =========================================================================
  runner.test("T1-F05-01 Engine starts in MENU phase", function(assert)
    local _, res = ctx.bootFresh()
    local eng = res.NS.Engine.New(res.NS.State.DefaultDB(), 1001)
    assert.equal(eng:GetSnapshot().phase, "MENU")
  end)

  runner.test("T1-F05-02 StartRun initializes every hero cleanly", function(assert)
    local _, res = ctx.bootFresh()
    local heroes = probe.catalogList(res.NS.Data.Heroes)
    for i = 1, #heroes do
      local eng = res.NS.Engine.New(res.NS.State.DefaultDB(), 1000 + i)
      eng:StartRun(heroes[i].id)
      local s = eng:GetSnapshot()
      assert.equal(s.phase, "PLAYING")
      assert.equal(s.player.hp, s.player.maxHp)
      assert.equal(s.player.level, 1)
      assert.equal(s.hud.elapsed, 0)
      assert.ge(#(s.player.weapons or {}), 1)
    end
  end)

  runner.test("T1-F05-03 TogglePause freezes elapsed and resumes cleanly", function(assert)
    local _, res = ctx.bootFresh()
    local eng = res.NS.Engine.New(res.NS.State.DefaultDB(), 1001)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    eng:Step(0.5, probe.idleInput())
    local tBefore = eng:GetSnapshot().hud.elapsed
    eng:TogglePause()
    assert.equal(eng:GetSnapshot().phase, "PAUSED")
    for _ = 1, 10 do eng:Step(1/30, probe.idleInput()) end
    assert.equal(eng:GetSnapshot().hud.elapsed, tBefore)
    eng:TogglePause()
    assert.equal(eng:GetSnapshot().phase, "PLAYING")
    eng:Step(0.5, probe.idleInput())
    assert.gt(eng:GetSnapshot().hud.elapsed, tBefore)
  end)

  runner.test("T1-F05-04 GAME_OVER -> RestartRun resets cleanly", function(assert)
    local _, res = ctx.bootFresh()
    local eng = res.NS.Engine.New(res.NS.State.DefaultDB(), 1001)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    local died = stepUntil(eng, 6000, 1/30, moveIntoEnemyInput, function(s) return s.phase == "GAME_OVER" end)
    assert.isTrue(died, "Player should reach GAME_OVER when steering into enemies")
    eng:RestartRun()
    local s = eng:GetSnapshot()
    assert.equal(s.phase, "PLAYING")
    assert.equal(s.hud.elapsed, 0)
    assert.equal(s.hud.kills, 0)
    assert.equal(s.player.hp, s.player.maxHp)
  end)

  runner.test("T1-F05-05 ReturnToMenu transitions to MENU and clears active pools", function(assert)
    local _, res = ctx.bootFresh()
    local eng = res.NS.Engine.New(res.NS.State.DefaultDB(), 1001)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    for _ = 1, 120 do eng:Step(1/30, probe.idleInput()) end
    eng:ReturnToMenu()
    local s = eng:GetSnapshot()
    assert.equal(s.phase, "MENU")
    assert.equal(probe.countEntities(s.pools.enemies), 0)
  end)

  -- =========================================================================
  -- F6: Auto-Attacking Weapons & Combat Collisions (T1-F06-01 .. T1-F06-05)
  -- =========================================================================
  runner.test("T1-F06-01 Starting weapon auto-fires within 3s without attack input", function(assert)
    local _, res = ctx.bootFresh()
    local eng = res.NS.Engine.New(res.NS.State.DefaultDB(), 1001)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    local fired = false
    for _ = 1, 180 do
      eng:Step(1/60, probe.idleInput())
      local s = eng:GetSnapshot()
      local evs = eng:ConsumeEvents()
      if probe.countEntities(s.pools.projectiles) > 0
        or probe.countEntities(s.pools.zones) > 0
        or #evs > 0 or s.hud.kills > 0 then
        fired = true
        break
      end
    end
    assert.isTrue(fired, "Auto-attack should trigger within 3 seconds")
  end)

  runner.test("T1-F06-02 Distinct weapons deal positive damage and score kills", function(assert)
    local _, res = ctx.bootFresh()
    local heroes = probe.catalogList(res.NS.Data.Heroes)
    local testedWeapons = {}
    for hi = 1, #heroes do
      local eng = res.NS.Engine.New(res.NS.State.DefaultDB(), 2000 + hi)
      eng:StartRun(heroes[hi].id)
      testedWeapons[heroes[hi].startingWeapon] = true
      local dealtDamage = false
      for _ = 1, 1200 do
        local s = eng:GetSnapshot()
        if s.phase == "LEVEL_UP" then
          -- Draft any untested weapon if offered
          local pickIdx = 1
          for ci = 1, #(s.choices or {}) do
            local ch = s.choices[ci]
            if ch.kind == "weapon" and not testedWeapons[ch.id] then
              pickIdx = ci
              testedWeapons[ch.id] = true
              break
            end
          end
          eng:SelectUpgrade(pickIdx)
        elseif s.phase == "CHEST" then
          eng:ClaimChest()
        elseif s.phase == "PLAYING" then
          eng:Step(1/30, probe.smartKiteInput(s, s.hud.elapsed))
          local after = eng:GetSnapshot()
          if after.hud.kills > 0 then
            dealtDamage = true
          end
        end
      end
      assert.isTrue(dealtDamage, "Hero " .. tostring(heroes[hi].id) .. " failed to score kills")
    end
    local countTested = 0
    for _ in pairs(testedWeapons) do countTested = countTested + 1 end
    assert.ge(countTested, #heroes, "At least one distinct weapon per hero tested")
  end)

  runner.test("T1-F06-03 Upgrading a weapon rank improves rank/combat output", function(assert)
    local _, res = ctx.bootFresh()
    local weapons = probe.catalogList(res.NS.Data.Weapons)
    for i = 1, #weapons do
      local r1 = weapons[i].ranks[1]
      local r2 = weapons[i].ranks[2]
      local better = ((r2.damage or 0) > (r1.damage or 0))
        or ((r2.cooldown or 99) < (r1.cooldown or 99))
        or ((r2.count or 1) > (r1.count or 1))
        or ((r2.area or 1) > (r1.area or 1))
      assert.isTrue(better, "Rank 2 must improve weapon " .. tostring(weapons[i].id))
    end
  end)

  runner.test("T1-F06-04 Weapon hit applies knockback or kills close enemy", function(assert)
    local _, res = ctx.bootFresh()
    local eng = res.NS.Engine.New(res.NS.State.DefaultDB(), 3001)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    local sawKnockOrKill = false
    local prevDist = {}
    for _ = 1, 900 do
      local s = eng:GetSnapshot()
      if s.phase == "LEVEL_UP" then eng:SelectUpgrade(1)
      elseif s.phase == "CHEST" then eng:ClaimChest()
      elseif s.phase == "PLAYING" then
        local px, py = s.player.x, s.player.y
        local enemies = probe.getEntities(s.pools.enemies)
        for i = 1, #enemies do
          local e = enemies[i]
          local d = math.sqrt((e.x - px)^2 + (e.y - py)^2)
          if prevDist[e.id] and d > prevDist[e.id] + 1.0 then
            sawKnockOrKill = true
          end
          prevDist[e.id] = d
        end
        if s.hud.kills > 0 then sawKnockOrKill = true end
        eng:Step(1/60, probe.idleInput())
        if sawKnockOrKill then break end
      end
    end
    assert.isTrue(sawKnockOrKill, "Combat should knock back or kill approaching enemies")
  end)

  runner.test("T1-F06-05 Player invincibility frames prevent instant multi-frame death", function(assert)
    local _, res = ctx.bootFresh()
    local eng = res.NS.Engine.New(res.NS.State.DefaultDB(), 3002)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    local tookDamage = false
    local ticksAfterHit = 0
    local hpAtFirstHit = nil
    for _ = 1, 2400 do
      local s = eng:GetSnapshot()
      if s.phase == "LEVEL_UP" then eng:SelectUpgrade(1)
      elseif s.phase == "CHEST" then eng:ClaimChest()
      elseif s.phase == "PLAYING" then
        eng:Step(1/60, moveIntoEnemyInput(s))
        local after = eng:GetSnapshot()
        if not tookDamage and after.player.hp < after.player.maxHp then
          tookDamage = true
          hpAtFirstHit = after.player.hp
          assert.gt(after.player.invincibleTimer or 0, 0, "Contact damage must grant i-frames")
        elseif tookDamage then
          ticksAfterHit = ticksAfterHit + 1
          if ticksAfterHit <= 10 then
            assert.gt(after.player.hp, 0, "I-frames must prevent instant frame-by-frame death")
            assert.ge(after.player.hp, hpAtFirstHit, "I-frames must block repeat hit damage (allowing passive regen)")
          else
            break
          end
        end
      end
    end
    assert.isTrue(tookDamage, "Player moving into enemies should take contact damage")
  end)

  -- =========================================================================
  -- F7: Enemy Wave Director, Elites & Bosses (T1-F07-01 .. T1-F07-05)
  -- =========================================================================
  runner.test("T1-F07-01 Enemies spawn on ring outside player and converge", function(assert)
    local _, res = ctx.bootFresh()
    local eng = res.NS.Engine.New(res.NS.State.DefaultDB(), 4001)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    local sawSpawn = false
    for _ = 1, 900 do
      eng:Step(1/60, probe.idleInput())
      local s = eng:GetSnapshot()
      local enemies = probe.getEntities(s.pools.enemies)
      if #enemies > 0 then
        sawSpawn = true
        local d = math.sqrt((enemies[1].x - s.player.x)^2 + (enemies[1].y - s.player.y)^2)
        assert.gt(d, 40, "Enemy should spawn outside immediate player overlap")
        break
      end
    end
    assert.isTrue(sawSpawn, "Enemies should spawn within 15s")
  end)

  runner.test("T1-F07-02 Wave progression introduces escalated enemies over 0..120s", function(assert)
    local _, res = ctx.bootFresh()
    local eng = res.NS.Engine.New(res.NS.State.DefaultDB(), 4002)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    local kinds = {}
    for _ = 1, 3600 do
      local s = eng:GetSnapshot()
      if s.phase == "LEVEL_UP" then eng:SelectUpgrade(1)
      elseif s.phase == "CHEST" then eng:ClaimChest()
      elseif s.phase == "PLAYING" then
        local enemies = probe.getEntities(s.pools.enemies)
        for i = 1, #enemies do kinds[enemies[i].kind or "mob"] = true end
        eng:Step(1/30, probe.smartKiteInput(s, s.hud.elapsed))
      end
    end
    local distinct = 0
    for _ in pairs(kinds) do distinct = distinct + 1 end
    assert.ge(distinct, 2, "Multiple enemy archetypes should appear across waves")
  end)

  runner.test("T1-F07-03 Elite enemy spawns and drops Chest pickup", function(assert)
    local _, res = ctx.bootFresh()
    local eng = res.NS.Engine.New(res.NS.State.DefaultDB(), 4003)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    local sawElite = false
    local sawChest = false
    for _ = 1, 5400 do
      local s = eng:GetSnapshot()
      if s.phase == "CHEST" then
        sawChest = true
        eng:ClaimChest()
        break
      elseif s.phase == "LEVEL_UP" then
        eng:SelectUpgrade(probe.pickSmartUpgrade(s.choices, s))
      elseif s.phase == "PLAYING" then
        local enemies = probe.getEntities(s.pools.enemies)
        for i = 1, #enemies do
          if enemies[i].isElite or enemies[i].isBoss then sawElite = true end
        end
        local pickups = probe.getEntities(s.pools.pickups)
        for i = 1, #pickups do
          if pickups[i].kind == "chest" then sawChest = true end
        end
        eng:Step(1/30, probe.smartKiteInput(s, s.hud.elapsed))
      end
    end
    assert.isTrue(sawElite, "An elite/boss enemy should spawn during first 180s")
    assert.isTrue(sawChest, "Defeating an elite should yield a chest")
  end)

  runner.test("T1-F07-04 Mini-Boss spawns around 2:30 (150s)", function(assert)
    local _, res = ctx.bootFresh()
    local eng = res.NS.Engine.New(res.NS.State.DefaultDB(), 4004)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    local sawBoss = false
    for _ = 1, 5400 do
      local s = eng:GetSnapshot()
      if s.phase == "LEVEL_UP" then eng:SelectUpgrade(probe.pickSmartUpgrade(s.choices, s))
      elseif s.phase == "CHEST" then eng:ClaimChest()
      elseif s.phase == "PLAYING" then
        local enemies = probe.getEntities(s.pools.enemies)
        for i = 1, #enemies do
          if enemies[i].isBoss then sawBoss = true end
        end
        if sawBoss or s.hud.elapsed >= 165 then break end
        eng:Step(1/30, probe.smartKiteInput(s, s.hud.elapsed))
      else
        break
      end
    end
    assert.isTrue(sawBoss, "Mini-Boss must spawn by ~150s (2:30)")
  end)

  runner.test("T1-F07-05 Final Boss spawns at 5:00 (300s) and defeating it yields VICTORY", function(assert)
    local _, res = ctx.bootFresh()
    local eng = res.NS.Engine.New(res.NS.State.DefaultDB(), 4005)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    local sawVictory = false
    for _ = 1, 13000 do
      local s = eng:GetSnapshot()
      if s.phase == "VICTORY" then
        sawVictory = true
        break
      elseif s.phase == "GAME_OVER" then
        break
      elseif s.phase == "LEVEL_UP" then
        eng:SelectUpgrade(probe.pickSmartUpgrade(s.choices, s))
      elseif s.phase == "CHEST" then
        eng:ClaimChest()
      elseif s.phase == "PLAYING" then
        eng:Step(1/30, probe.smartKiteInput(s, s.hud.elapsed))
      end
    end
    assert.isTrue(sawVictory, "Surviving to 5:00 and defeating Final Boss should trigger VICTORY")
  end)

  -- =========================================================================
  -- F8: XP Pickups, Gem Consolidation, Draft & Evolutions (T1-F08-01 .. 05)
  -- =========================================================================
  runner.test("T1-F08-01 Defeated enemies drop XP gems that increase player.xp on pickup", function(assert)
    local _, res = ctx.bootFresh()
    local eng = res.NS.Engine.New(res.NS.State.DefaultDB(), 5001)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    local gainedXP = false
    for _ = 1, 1500 do
      local s = eng:GetSnapshot()
      if s.phase == "LEVEL_UP" or s.player.xp > 0 or s.player.level > 1 then
        gainedXP = true
        break
      end
      eng:Step(1/30, probe.smartKiteInput(s, s.hud.elapsed))
    end
    assert.isTrue(gainedXP, "Killing enemies and collecting gems should increase player XP")
  end)

  runner.test("T1-F08-02 Collecting enough XP enters LEVEL_UP with 3 valid choices", function(assert)
    local _, res = ctx.bootFresh()
    local eng = res.NS.Engine.New(res.NS.State.DefaultDB(), 5002)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    local leveled = false
    for _ = 1, 2400 do
      local s = eng:GetSnapshot()
      if s.phase == "LEVEL_UP" then
        leveled = true
        assert.ge(#(s.choices or {}), 1)
        assert.le(#s.choices, 3)
        assert.notNil(s.choices[1].name)
        break
      end
      eng:Step(1/30, probe.smartKiteInput(s, s.hud.elapsed))
    end
    assert.isTrue(leveled, "Should reach LEVEL_UP phase")
  end)

  runner.test("T1-F08-03 SelectUpgrade increments level and returns to PLAYING", function(assert)
    local _, res = ctx.bootFresh()
    local eng = res.NS.Engine.New(res.NS.State.DefaultDB(), 5003)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    local leveled = stepUntil(eng, 2400, 1/30, function(s) return probe.smartKiteInput(s, s.hud.elapsed) end, function(s) return s.phase == "LEVEL_UP" end)
    assert.isTrue(leveled)
    local lvBefore = eng:GetSnapshot().player.level
    eng:SelectUpgrade(1)
    local s = eng:GetSnapshot()
    assert.equal(s.phase, "PLAYING")
    assert.ge(s.player.level, lvBefore)
  end)

  runner.test("T1-F08-04 Magnet / Heal pickups operate cleanly without errors", function(assert)
    local _, res = ctx.bootFresh()
    local NS = res.NS
    local eng = NS.Engine.New(NS.State.DefaultDB(), 5004)
    eng:StartRun(probe.catalogList(NS.Data.Heroes)[1].id)
    local sawPickupKind = false
    for _ = 1, 3000 do
      local s = eng:GetSnapshot()
      if s.phase == "LEVEL_UP" then eng:SelectUpgrade(1)
      elseif s.phase == "CHEST" then eng:ClaimChest()
      elseif s.phase == "PLAYING" then
        local pickups = probe.getEntities(s.pools.pickups)
        for i = 1, #pickups do
          if pickups[i].kind == "xp" or pickups[i].kind == "magnet" or pickups[i].kind == "heal" or pickups[i].kind == "chest" then
            sawPickupKind = true
          end
        end
        eng:Step(1/30, probe.smartKiteInput(s, s.hud.elapsed))
      end
    end
    assert.isTrue(sawPickupKind)
  end)

  runner.test("T1-F08-05 Maxed weapon + paired passive evolves on ClaimChest", function(assert)
    local _, res = ctx.bootFresh()
    local NS = res.NS
    local eng = NS.Engine.New(NS.State.DefaultDB(), 5005)
    local hero = probe.catalogList(NS.Data.Heroes)[1]
    local targetWeapon = hero.startingWeapon
    local targetPassive = nil
    local evos = probe.catalogList(NS.Data.Evolutions)
    for i = 1, #evos do
      local bw = evos[i].baseWeapon or evos[i].weaponId or evos[i].requiresWeapon
      if bw == targetWeapon then
        targetPassive = evos[i].passive or evos[i].passiveId or evos[i].requiredPassive or evos[i].requiresPassive
        break
      end
    end
    assert.notNil(targetPassive, "Starting weapon must have a paired evolution passive")

    eng:StartRun(hero.id)
    local evolved = false
    for _ = 1, 12000 do
      local s = eng:GetSnapshot()
      if s.phase == "VICTORY" or s.phase == "GAME_OVER" then break end
      if s.phase == "LEVEL_UP" then
        local owned = {}
        for _, w in ipairs(s.player.weapons or {}) do owned[w.id] = true end
        for _, p in ipairs(s.player.passives or {}) do owned[p.id] = true end
        local pick = nil
        local choices = s.choices or {}
        for i = 1, #choices do
          if choices[i].id == targetWeapon then pick = i; break end
        end
        if not pick then
          for i = 1, #choices do
            if choices[i].id == targetPassive then pick = i; break end
          end
        end
        if not pick then
          for i = 1, #choices do
            if owned[choices[i].id] then pick = i; break end
          end
        end
        eng:SelectUpgrade(pick or 1)
      elseif s.phase == "CHEST" then
        eng:ClaimChest()
        local after = eng:GetSnapshot()
        for wi = 1, #(after.player.weapons or {}) do
          local w = after.player.weapons[wi]
          if w.evolved or w.isEvolved then evolved = true end
        end
        if evolved then break end
      elseif s.phase == "PLAYING" then
        local inp = probe.smartKiteInput(s, s.hud.elapsed)
        local weaponMaxed, hasPassive = false, false
        for _, w in ipairs(s.player.weapons or {}) do
          if w.id == targetWeapon and (w.rank or 1) >= 5 then weaponMaxed = true end
        end
        for _, p in ipairs(s.player.passives or {}) do
          if p.id == targetPassive then hasPassive = true end
        end
        if weaponMaxed and hasPassive then
          inp = probe.seekChestOrKiteInput(s, s.hud.elapsed)
        end
        eng:Step(1/30, inp)
      end
    end
    assert.ge(#evos, 6)
    assert.isTrue(evolved, "Maxed starting weapon + paired passive must evolve on ClaimChest")
  end)

  -- =========================================================================
  -- F9: Pre-Allocated UI Frame Pools (PoolRenderer) (T1-F09-01 .. T1-F09-05)
  -- =========================================================================
  runner.test("T1-F09-01 PoolRenderer pre-allocates within caps on New()", function(assert)
    local mock, res = ctx.bootFresh()
    local arena = mock._env.CreateFrame("Frame", "TestPoolArena", mock._env.UIParent, "BackdropTemplate")
    arena:SetSize(800, 600)
    local beforeF = mock:GetTotalCreatedFrames()
    local pr = res.NS.UI.PoolRenderer.New(arena)
    assert.notNil(pr)
    assert.gt(mock:GetTotalCreatedFrames() + mock:GetTotalCreatedTextures(), beforeF)
  end)

  runner.test("T1-F09-02 PoolRenderer:Render shows active entity visuals", function(assert)
    local mock, res = ctx.bootFresh()
    local arena = mock._env.CreateFrame("Frame", nil, mock._env.UIParent, "BackdropTemplate")
    arena:SetSize(800, 600)
    arena:SetPoint("CENTER")
    local pr = res.NS.UI.PoolRenderer.New(arena)
    local snap = {
      phase = "PLAYING",
      player = { x = 0, y = 0, hp = 100, maxHp = 100 },
      arena = { width = 800, height = 600 },
      pools = {
        enemies = { { id = 1, kind = "kobold", x = 50, y = 40, hp = 20, maxHp = 20 } },
        projectiles = { { id = 2, kind = "bolt", x = 20, y = 10 } },
        zones = { { id = 3, kind = "consecration", x = 0, y = 0, radius = 40 } },
        pickups = { { id = 4, kind = "xp", x = -30, y = 10, value = 5 } },
      },
    }
    pr:Render(snap, { { kind = "damage", x = 50, y = 40, amount = 15 } })
    assert.gt(mock:GetActiveFrameCount() + mock:GetActiveTextureCount(), 0)
  end)

  runner.test("T1-F09-03 PoolRenderer hides unused slots when entity count shrinks", function(assert)
    local mock, res = ctx.bootFresh()
    local arena = mock._env.CreateFrame("Frame", nil, mock._env.UIParent, "BackdropTemplate")
    arena:SetSize(800, 600)
    arena:SetPoint("CENTER")
    local pr = res.NS.UI.PoolRenderer.New(arena)
    pr:Render({
      phase = "PLAYING",
      player = { x = 0, y = 0, hp = 100, maxHp = 100 },
      arena = { width = 800, height = 600 },
      pools = {
        enemies = {
          { id = 1, kind = "m", x = 30, y = 30, hp = 10, maxHp = 10 },
          { id = 2, kind = "m", x = -30, y = 20, hp = 10, maxHp = 10 },
        },
        projectiles = { { id = 3, kind = "p", x = 15, y = 15 } },
        zones = { { id = 4, kind = "z", x = 0, y = 0, radius = 30 } },
        pickups = { { id = 5, kind = "xp", x = -15, y = -15, value = 1 } },
      },
    }, {})
    local activePopulated = mock:GetActiveTextureCount() + mock:GetActiveFrameCount() + mock:GetActiveFontStringCount()
    pr:Render({
      phase = "PLAYING",
      player = { x = 0, y = 0, hp = 100, maxHp = 100 },
      arena = { width = 800, height = 600 },
      pools = { enemies = {}, projectiles = {}, zones = {}, pickups = {} },
    }, {})
    local activeAfter = mock:GetActiveTextureCount() + mock:GetActiveFrameCount() + mock:GetActiveFontStringCount()
    assert.lt(activeAfter, activePopulated, "Shrinking entity counts to 0 must hide unused pooled visuals")
  end)

  runner.test("T1-F09-04 PoolRenderer creates zero new frames/textures across 100 renders", function(assert)
    local mock, res = ctx.bootFresh()
    local arena = mock._env.CreateFrame("Frame", nil, mock._env.UIParent, "BackdropTemplate")
    arena:SetSize(800, 600)
    local pr = res.NS.UI.PoolRenderer.New(arena)
    local f0 = mock:GetTotalCreatedFrames()
    local t0 = mock:GetTotalCreatedTextures()
    local fs0 = mock:GetTotalCreatedFontStrings()
    for i = 1, 100 do
      pr:Render({
        phase = "PLAYING",
        player = { x = 0, y = 0, hp = 100, maxHp = 100 },
        arena = { width = 800, height = 600 },
        pools = {
          enemies = { { id = i, kind = "m", x = i, y = i, hp = 10, maxHp = 10 } },
          projectiles = {}, zones = {}, pickups = {},
        },
      }, {})
    end
    assert.equal(mock:GetTotalCreatedFrames(), f0)
    assert.equal(mock:GetTotalCreatedTextures(), t0)
    assert.equal(mock:GetTotalCreatedFontStrings(), fs0)
  end)

  runner.test("T1-F09-05 PoolRenderer:Reset hides all pooled visuals", function(assert)
    local mock, res = ctx.bootFresh()
    local arena = mock._env.CreateFrame("Frame", nil, mock._env.UIParent, "BackdropTemplate")
    arena:SetSize(800, 600)
    local pr = res.NS.UI.PoolRenderer.New(arena)
    local activeBaseline = mock:GetActiveFrameCount() + mock:GetActiveTextureCount() + mock:GetActiveFontStringCount()
    pr:Render({
      phase = "PLAYING",
      player = { x = 0, y = 0, hp = 100, maxHp = 100 },
      arena = { width = 800, height = 600 },
      pools = {
        enemies = { { id = 1, kind = "m", x = 10, y = 10, hp = 10, maxHp = 10 } },
        projectiles = { { id = 2, kind = "p", x = 20, y = 20 } },
        zones = { { id = 3, kind = "z", x = 0, y = 0, radius = 25 } },
        pickups = { { id = 4, kind = "xp", x = -20, y = 10, value = 2 } },
      },
    }, { { kind = "damage", x = 10, y = 10, amount = 25 } })
    local activeDuring = mock:GetActiveFrameCount() + mock:GetActiveTextureCount() + mock:GetActiveFontStringCount()
    assert.gt(activeDuring, activeBaseline, "Render must activate visuals for pooled entities")
    pr:Reset()
    local activeAfterReset = mock:GetActiveFrameCount() + mock:GetActiveTextureCount() + mock:GetActiveFontStringCount()
    assert.isTrue(arena:IsShown(), "Arena frame itself must remain shown after Reset()")
    assert.lt(activeAfterReset, activeDuring, "Reset() must hide all active pooled visuals")
    assert.le(activeAfterReset, activeBaseline, "Active visuals after Reset() must not exceed pre-render baseline")
  end)

  -- =========================================================================
  -- F10: Arena Window, Movement & Safe Input (T1-F10-01 .. T1-F10-05)
  -- =========================================================================
  runner.test("T1-F10-01 WASD keys move player in cardinal directions", function(assert)
    local mock, res = ctx.bootFresh()
    local mf = probe.ensureMainOpen(res, mock)
    local eng = probe.getEngine(res)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    local p0 = eng:GetSnapshot().player
    local x0, y0 = p0.x, p0.y

    mock:SendKeyDown("W", mf); mock:RunTicks(15, 1/60); mock:SendKeyUp("W", mf)
    assert.gt(eng:GetSnapshot().player.y, y0, "W must move +Y")

    local y1 = eng:GetSnapshot().player.y
    mock:SendKeyDown("S", mf); mock:RunTicks(15, 1/60); mock:SendKeyUp("S", mf)
    assert.lt(eng:GetSnapshot().player.y, y1, "S must move -Y")

    mock:SendKeyDown("D", mf); mock:RunTicks(15, 1/60); mock:SendKeyUp("D", mf)
    assert.gt(eng:GetSnapshot().player.x, x0, "D must move +X")

    local x1 = eng:GetSnapshot().player.x
    mock:SendKeyDown("A", mf); mock:RunTicks(15, 1/60); mock:SendKeyUp("A", mf)
    assert.lt(eng:GetSnapshot().player.x, x1, "A must move -X")
  end)

  runner.test("T1-F10-02 Diagonal W+D movement speed is normalized", function(assert)
    local mock, res = ctx.bootFresh()
    local mf = probe.ensureMainOpen(res, mock)
    local eng = probe.getEngine(res)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    local s0 = eng:GetSnapshot()
    local x0, y0 = s0.player.x, s0.player.y
    local speed = s0.player.speed

    mock:SendKeyDown("W", mf)
    mock:SendKeyDown("D", mf)
    mock:RunTicks(30, 1/60) -- 0.5s
    mock:SendKeyUp("W", mf)
    mock:SendKeyUp("D", mf)

    local s1 = eng:GetSnapshot()
    local dist = math.sqrt((s1.player.x - x0)^2 + (s1.player.y - y0)^2)
    assert.near(dist, speed * 0.5, speed * 0.15, "Diagonal distance should match normalized speed * dt")
  end)

  runner.test("T1-F10-03 Arrow keys move player identically to WASD", function(assert)
    local mock, res = ctx.bootFresh()
    local mf = probe.ensureMainOpen(res, mock)
    local eng = probe.getEngine(res)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    local y0 = eng:GetSnapshot().player.y
    mock:SendKeyDown("UP", mf); mock:RunTicks(15, 1/60); mock:SendKeyUp("UP", mf)
    assert.gt(eng:GetSnapshot().player.y, y0)
    local x0 = eng:GetSnapshot().player.x
    mock:SendKeyDown("RIGHT", mf); mock:RunTicks(15, 1/60); mock:SendKeyUp("RIGHT", mf)
    assert.gt(eng:GetSnapshot().player.x, x0)
  end)

  runner.test("T1-F10-04 Mouse-Follow mode steers player toward cursor", function(assert)
    local mock, res = ctx.bootFresh()
    local mf = probe.ensureMainOpen(res, mock)
    local eng = probe.getEngine(res)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    assert.notNil(mf.SetInputMode, "ArenaFrame must expose SetInputMode")
    mf:SetInputMode("mouse")
    local cx, cy = mf:GetCenter()
    local es = mf:GetEffectiveScale() or 1
    mock:SetCursorPosition(((cx or 960) + 250) * es, ((cy or 540) + 150) * es)
    local x0, y0 = eng:GetSnapshot().player.x, eng:GetSnapshot().player.y
    mock:RunTicks(20, 1/60)
    local s1 = eng:GetSnapshot()
    assert.gt(s1.player.x, x0, "Mouse-follow should steer +X toward cursor")
    assert.gt(s1.player.y, y0, "Mouse-follow should steer +Y toward cursor")
  end)

  runner.test("T1-F10-05 ArenaFrame uses BackdropTemplate and SetClipsChildren(true)", function(assert)
    local mock, res = ctx.bootFresh()
    local mf = probe.ensureMainOpen(res, mock)
    assert.notNil(mf)
    assert.notNil(mf.SetBackdrop, "Main/Arena frame must inherit BackdropTemplate")
    assert.isTrue(mf:DoesClipChildren(), "Arena frame must enable SetClipsChildren(true)")
    assert.isTrue(mf:IsClampedToScreen() or mf:IsMovable(), "Main window should be movable or clamped")
  end)

  -- =========================================================================
  -- F11: HUD & Overlays (T1-F11-01 .. T1-F11-05)
  -- =========================================================================
  runner.test("T1-F11-01 MENU phase displays Hero Select & Legacy Meta-Shop UI", function(assert)
    local mock, res = ctx.bootFresh()
    probe.ensureMainOpen(res, mock)
    mock:RunTicks(2, 1/60)
    local texts = table.concat(probe.collectFontStringTexts(mock, true), " | "):lower()
    assert.isTrue(texts:find("legacy", 1, true) ~= nil or texts:find("select", 1, true) ~= nil or texts:find("start", 1, true) ~= nil,
      "Menu overlay should render hero select / legacy text")
  end)

  runner.test("T1-F11-02 HUD displays timer, HP, kills during PLAYING", function(assert)
    local mock, res = ctx.bootFresh()
    probe.ensureMainOpen(res, mock)
    local eng = probe.getEngine(res)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    mock:RunTicks(600, 1/60) -- 10s
    local texts = table.concat(probe.collectFontStringTexts(mock, true), " | ")
    assert.isTrue(texts:find("00:10", 1, true) ~= nil or texts:find("10", 1, true) ~= nil, "HUD should display elapsed timer")
  end)

  runner.test("T1-F11-03 LEVEL_UP overlay accepts hotkey '1' to select upgrade", function(assert)
    local mock, res = ctx.bootFresh()
    local mf = probe.ensureMainOpen(res, mock)
    local eng = probe.getEngine(res)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    local reached = false
    for _ = 1, 2400 do
      local s = eng:GetSnapshot()
      if s.phase == "LEVEL_UP" then
        reached = true
        mock:RunTicks(1, 1/60)
        mock:SendKeyDown("1", mf)
        mock:SendKeyUp("1", mf)
        break
      end
      eng:Step(1/30, probe.smartKiteInput(s, s.hud.elapsed))
    end
    assert.isTrue(reached, "Should reach LEVEL_UP")
    assert.equal(eng:GetSnapshot().phase, "PLAYING", "Key '1' should select upgrade and return to PLAYING")
  end)

  runner.test("T1-F11-04 CHEST phase modal renders and advances on ClaimChest", function(assert)
    local mock, res = ctx.bootFresh()
    probe.ensureMainOpen(res, mock)
    local eng = probe.getEngine(res)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    local reachedChest = false
    for _ = 1, 5400 do
      local s = eng:GetSnapshot()
      if s.phase == "CHEST" then
        reachedChest = true
        mock:RunTicks(1, 1/60)
        eng:ClaimChest()
        mock:RunTicks(1, 1/60)
        assert.equal(eng:GetSnapshot().phase, "PLAYING")
        break
      elseif s.phase == "LEVEL_UP" then
        eng:SelectUpgrade(1)
      elseif s.phase == "PLAYING" then
        eng:Step(1/30, probe.seekChestOrKiteInput(s, s.hud.elapsed))
      end
    end
    assert.isTrue(reachedChest, "Elite/Boss chest modal should be reachable")
  end)

  runner.test("T1-F11-05 PAUSED and GAME_OVER overlays show dedicated UI", function(assert)
    local mock, res = ctx.bootFresh()
    probe.ensureMainOpen(res, mock)
    local eng = probe.getEngine(res)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    eng:TogglePause()
    mock:RunTicks(1, 1/60)
    local pauseTexts = table.concat(probe.collectFontStringTexts(mock, true), " "):lower()
    assert.truthy(pauseTexts:find("pause", 1, true) or pauseTexts:find("resume", 1, true), "Paused overlay should display pause/resume")
    eng:TogglePause()
    local reachedOver = stepUntil(eng, 6000, 1/30, moveIntoEnemyInput, function(s) return s.phase == "GAME_OVER" end)
    assert.isTrue(reachedOver, "Should reach GAME_OVER when moving into enemies")
    mock:RunTicks(1, 1/60)
    local overTexts = table.concat(probe.collectFontStringTexts(mock, true), " "):lower()
    assert.truthy(overTexts:find("again", 1, true) or overTexts:find("over", 1, true) or overTexts:find("defeat", 1, true),
      "Game-over overlay should display Play Again / Defeat text")
  end)

  -- =========================================================================
  -- F12: Lifecycle Events, Slash Commands & Docs (T1-F12-01 .. T1-F12-05)
  -- =========================================================================
  runner.test("T1-F12-01 ADDON_LOADED + PLAYER_LOGIN initializes DB and /wfs, /survivor", function(assert)
    local mock = ctx.WowMock.New()
    local res = ctx.TocLoader.BootAddon(ctx.tocPath, mock)
    assert.isTrue(res.ok, res.message)
    assert.notNil(rawget(mock._env, "WoWForeverSurvivorDB"))
    local cmds = mock:GetCreatedSlashCommands()
    assert.notNil(cmds["/wfs"], "/wfs slash command must be registered")
    assert.notNil(cmds["/survivor"], "/survivor slash command must be registered")
  end)

  runner.test("T1-F12-02 /wfs slash command toggles main window", function(assert)
    local mock, res = ctx.bootFresh()
    local mf = probe.getMainFrame(res, mock)
    local wasVis = mf:IsVisible()
    mock:InvokeSlashCommand("/wfs")
    assert.notEqual(mf:IsVisible(), wasVis)
    mock:InvokeSlashCommand("/wfs")
    assert.equal(mf:IsVisible(), wasVis)
  end)

  runner.test("T1-F12-03 /survivor slash command toggles main window", function(assert)
    local mock, res = ctx.bootFresh()
    local mf = probe.getMainFrame(res, mock)
    local wasVis = mf:IsVisible()
    mock:InvokeSlashCommand("/survivor")
    assert.notEqual(mf:IsVisible(), wasVis)
    mock:InvokeSlashCommand("/survivor")
    assert.equal(mf:IsVisible(), wasVis)
  end)

  runner.test("T1-F12-04 Launcher button exists after PLAYER_LOGIN and opens main window", function(assert)
    local mock, res = ctx.bootFresh()
    local mf = probe.getMainFrame(res, mock)
    if mf:IsVisible() then mf:Hide() end
    local launcher = mock:GetFrameByName("WoWForeverSurvivorLauncherButton")
    if not launcher then
      local btns = probe.getVisibleButtons(mock)
      launcher = btns[1]
    end
    assert.notNil(launcher, "Launcher button should be created on PLAYER_LOGIN")
    mock:ClickFrame(launcher)
    assert.isTrue(mf:IsVisible(), "Clicking launcher should open main window")
  end)

  runner.test("T1-F12-05 README.md documents WoW Forever 16001, /wfs, /survivor, controls", function(assert)
    local fh, candidates = probe.openReadme(ctx.addonDir)
    assert.notNil(fh, "README.md must exist relative to addonDir parent or CWD (checked: " .. table.concat(candidates, ", ") .. ")")
    local txt = fh:read("*a")
    fh:close()
    assert.gt(#txt, 200, "README.md must be substantive")
    assert.truthy(txt:find("16001", 1, true) or txt:find("1.60", 1, true))
    assert.truthy(txt:find("/wfs", 1, true))
    assert.truthy(txt:find("/survivor", 1, true))
  end)
end

return M
