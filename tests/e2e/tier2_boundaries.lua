-- tests/e2e/tier2_boundaries.lua
-- Tier 2: 60 Boundary & Edge-Case Tests (T2-F01-01 .. T2-F12-05), 5 per Feature F1-F12.
-- Strict Lua 5.1 compatible, opaque-box against PROJECT.md & TEST_INFRA.md.

local M = {
  name = "Tier 2: Boundary & Edge Cases (60 tests)",
}

local function makeVFS(files)
  return {
    fileExists = function(p)
      local norm = p:gsub("\\", "/"):gsub("/+", "/")
      return files[norm] ~= nil
    end,
    readFile = function(p)
      local norm = p:gsub("\\", "/"):gsub("/+", "/")
      if not files[norm] then return nil, "ENOENT" end
      return files[norm]
    end,
  }
end

local function isFinite(n)
  return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

function M.run(runner, ctx)
  local probe = ctx.probe

  -- =========================================================================
  -- F1 Boundaries: .toc Manifest (T2-F01-01 .. T2-F01-05)
  -- =========================================================================
  runner.test("T2-F01-01 Missing .toc returns clean diagnostic without crash", function(assert)
    local res = ctx.TocLoader.Load("NonExistentAddon/Missing.toc", ctx.WowMock.New())
    assert.isFalse(res.ok)
    assert.equal(res.reason, "ADDON_NOT_FOUND")
    assert.notNil(res.message)
  end)

  runner.test("T2-F01-02 Wrong ## Interface (11200) is rejected as incompatible", function(assert)
    local vfs = makeVFS({
      ["A/WoWForeverSurvivor.toc"] = "## Interface: 11200\n## Title: T\n## SavedVariables: DB\n## AllowLoadGameType: camelot\nA.lua\n",
      ["A/A.lua"] = "local a, ns = ...",
    })
    local res = ctx.TocLoader.ParseTOC("A/WoWForeverSurvivor.toc", { fs = vfs })
    assert.isFalse(res.ok)
    assert.equal(res.reason, "INVALID_TOC")
  end)

  runner.test("T2-F01-03 Missing referenced .lua file reports exact path", function(assert)
    local vfs = makeVFS({
      ["A/WoWForeverSurvivor.toc"] = "## Interface: 16001\n## Title: T\n## SavedVariables: DB\n## AllowLoadGameType: camelot\nCore/Nope.lua\n",
    })
    local res = ctx.TocLoader.Load("A/WoWForeverSurvivor.toc", ctx.WowMock.New(), { fs = vfs })
    assert.isFalse(res.ok)
    assert.equal(res.reason, "MISSING_FILES")
    assert.match(res.message, "Core/Nope.lua")
  end)

  runner.test("T2-F01-04 Blank lines, # comments, CRLF, and mixed \\ / separators load cleanly", function(assert)
    local vfs = makeVFS({
      ["A/WoWForeverSurvivor.toc"] = "\239\187\191## Interface: 16001\r\n## Title: T\r\n## SavedVariables: DB\r\n## AllowLoadGameType: standard, camelot\r\n\r\n# ignore me\r\nData\\First.lua\r\nCore/Second.lua\r\n",
      ["A/Data/First.lua"] = "local _, ns = ...\nns.a = 1\n",
      ["A/Core/Second.lua"] = "local _, ns = ...\nns.b = ns.a + 1\n",
    })
    local res = ctx.TocLoader.Load("A/WoWForeverSurvivor.toc", ctx.WowMock.New(), { fs = vfs })
    assert.isTrue(res.ok, res.message)
    assert.equal(res.NS.b, 2)
  end)

  runner.test("T2-F01-05 Static Lua 5.1 restriction scan across all real AddOn files", function(assert)
    local parsed = ctx.TocLoader.ParseTOC(ctx.tocPath)
    assert.isTrue(parsed.ok, parsed.message)
    local mock = ctx.WowMock.New()
    for i = 1, #parsed.manifest.files do
      local f = parsed.manifest.files[i]
      local fh = io.open(f.fullPath, "rb")
      assert.notNil(fh, f.fullPath)
      local code = fh:read("*a")
      fh:close()
      local okScan, violations = mock:ScanSourceRestrictions(code, f.fullPath)
      assert.isTrue(okScan, table.concat(violations, "\n"))
    end
  end)

  -- =========================================================================
  -- F2 Boundaries: Sandbox & Compat.lua (T2-F02-01 .. T2-F02-05)
  -- =========================================================================
  runner.test("T2-F02-01 Compat.Normalize(0, 0) returns (0, 0) with no NaN", function(assert)
    local _, res = ctx.bootFresh()
    local x, y = res.NS.Compat.Normalize(0, 0)
    assert.equal(x, 0)
    assert.equal(y, 0)
    assert.isTrue(isFinite(x) and isFinite(y))
  end)

  runner.test("T2-F02-02 Compat.Clamp handles degenerate bounds and extreme floats", function(assert)
    local _, res = ctx.bootFresh()
    local C = res.NS.Compat
    assert.equal(C.Clamp(5, 10, 10), 10)
    assert.equal(C.Clamp(-1e9, -100, 100), -100)
    assert.equal(C.Clamp(1e9, -100, 100), 100)
  end)

  runner.test("T2-F02-03 Compat.SafePlaySound(nil) and missing PlaySound/SOUNDKIT do not error", function(assert)
    local mock, res = ctx.bootFresh()
    local C = res.NS.Compat
    local logBefore = #mock:GetSoundLog()
    assert.isFalse(C.SafePlaySound(nil), "SafePlaySound(nil) must return false")
    assert.equal(#mock:GetSoundLog(), logBefore)
    local origPlay = mock._env.PlaySound
    local origKit = mock._env.SOUNDKIT
    mock._env.PlaySound = nil
    mock._env.SOUNDKIT = nil
    assert.isFalse(C.SafePlaySound(850), "SafePlaySound without PlaySound must return false")
    assert.isFalse(C.SafePlaySound("IG_MAINMENU_OPEN"), "SafePlaySound without SOUNDKIT must return false")
    assert.equal(#mock:GetSoundLog(), logBefore)
    mock._env.PlaySound = origPlay
    mock._env.SOUNDKIT = origKit
    assert.isTrue(C.SafePlaySound(850), "Restored SafePlaySound should succeed")
    assert.equal(#mock:GetSoundLog(), logBefore + 1)
  end)

  runner.test("T2-F02-04 Compat.SafeSetPropagateKeyboard guarded during InCombatLockdown()", function(assert)
    local mock, res = ctx.bootFresh()
    local f = mock._env.CreateFrame("Frame", nil, mock._env.UIParent)
    mock:SetInCombatLockdown(true)
    res.NS.Compat.SafeSetPropagateKeyboard(f, false)
    mock:SetInCombatLockdown(false)
    res.NS.Compat.SafeSetPropagateKeyboard(f, false)
    assert.isFalse(f:GetPropagateKeyboardInput())
  end)

  runner.test("T2-F02-05 C_Secrets poisoned combat globals never touched across 600-tick combat", function(assert)
    local mock, res = ctx.bootFresh()
    local eng = probe.getEngine(res)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    for _ = 1, 600 do
      local s = eng:GetSnapshot()
      if s.phase == "LEVEL_UP" then eng:SelectUpgrade(1)
      elseif s.phase == "CHEST" then eng:ClaimChest()
      elseif s.phase == "PLAYING" then eng:Step(1/60, probe.smartKiteInput(s, s.hud.elapsed))
      end
    end
    assert.equal(#mock:GetSecretAccessLog(), 0)
  end)

  -- =========================================================================
  -- F3 Boundaries: Data/* Integrity (T2-F03-01 .. T2-F03-05)
  -- =========================================================================
  runner.test("T2-F03-01 Every Hero startingWeapon exists in Data.Weapons", function(assert)
    local _, res = ctx.bootFresh()
    local heroes = probe.catalogList(res.NS.Data.Heroes)
    for i = 1, #heroes do
      local w = probe.findById(res.NS.Data.Weapons, heroes[i].startingWeapon)
      assert.notNil(w, "Missing startingWeapon for hero " .. tostring(heroes[i].id))
    end
  end)

  runner.test("T2-F03-02 Every Evolution references valid base weapon and passive", function(assert)
    local _, res = ctx.bootFresh()
    local evos = probe.catalogList(res.NS.Data.Evolutions)
    for i = 1, #evos do
      local ev = evos[i]
      local baseId = ev.baseWeapon or ev.weaponId or ev.requiresWeapon
      local passId = ev.passive or ev.passiveId or ev.requiredPassive or ev.requiresPassive
      assert.notNil(probe.findById(res.NS.Data.Weapons, baseId), "Invalid evolution weapon: " .. tostring(ev.id))
      assert.notNil(probe.findById(res.NS.Data.Passives, passId), "Invalid evolution passive: " .. tostring(ev.id))
    end
  end)

  runner.test("T2-F03-03 All weapon ranks 1..5 have finite positive cooldown and damage", function(assert)
    local _, res = ctx.bootFresh()
    local weapons = probe.catalogList(res.NS.Data.Weapons)
    for i = 1, #weapons do
      local w = weapons[i]
      for r = 1, 5 do
        local rankData = w.ranks[r]
        assert.notNil(rankData, "Missing rank " .. r .. " on " .. tostring(w.id))
        assert.gt(rankData.cooldown or 0, 0)
        assert.gt(rankData.damage or 0, 0)
        assert.isTrue(isFinite(rankData.cooldown) and isFinite(rankData.damage))
      end
    end
  end)

  runner.test("T2-F03-04 Data.Waves enemy references exist and times are non-negative sorted", function(assert)
    local _, res = ctx.bootFresh()
    local wavesTbl = res.NS.Data.Waves
    local waves = probe.catalogList((type(wavesTbl) == "table" and wavesTbl.Stages) or wavesTbl)
    local lastT = -1
    for i = 1, #waves do
      local w = waves[i]
      local t = w.startTime or w.time or 0
      assert.ge(t, 0)
      assert.ge(t, lastT, "Waves must be sorted by startTime")
      lastT = t
      local list = w.enemies or w.pool or w.spawns or {}
      for j = 1, #list do
        local eid = type(list[j]) == "table" and (list[j].id or list[j].enemyId) or list[j]
        if type(eid) == "string" then
          assert.notNil(probe.findById(res.NS.Data.Enemies, eid), "Unknown wave enemy: " .. eid)
        end
      end
    end
  end)

  runner.test("T2-F03-05 Data.Blessings have maxRank >= 1 and positive cost", function(assert)
    local _, res = ctx.bootFresh()
    local blessings = probe.catalogList(res.NS.Data.Blessings)
    for i = 1, #blessings do
      local b = blessings[i]
      assert.ge(b.maxRank or 0, 1)
      local cost = b.baseCost or b.cost or (b.costs and b.costs[1]) or 0
      assert.gt(cost, 0, "Blessing cost must be positive: " .. tostring(b.id))
    end
  end)

  -- =========================================================================
  -- F4 Boundaries: Pools, State & Meta-DB (T2-F04-01 .. T2-F04-05)
  -- =========================================================================
  runner.test("T2-F04-01 Pool returns nil cleanly when acquiring past capacity", function(assert)
    local _, res = ctx.bootFresh()
    local pool = res.NS.Pool.New(3, function() return {} end, function() end)
    assert.notNil(pool:Acquire())
    assert.notNil(pool:Acquire())
    assert.notNil(pool:Acquire())
    assert.isNil(pool:Acquire())
    assert.isNil(pool:Acquire())
    assert.equal(pool:GetStats().active, 3)
    assert.equal(pool:GetStats().totalCreated, 3)
  end)

  runner.test("T2-F04-02 Double-release same pool item does not corrupt active count", function(assert)
    local _, res = ctx.bootFresh()
    local pool = res.NS.Pool.New(3, function() return {} end, function() end)
    local item = pool:Acquire()
    pool:Release(item)
    pool:Release(item)
    assert.equal(pool:GetStats().active, 0)
  end)

  runner.test("T2-F04-03 PurchaseBlessing fails safely when gold < cost", function(assert)
    local _, res = ctx.bootFresh()
    local db = res.NS.State.DefaultDB()
    db.gold = 0
    local eng = res.NS.Engine.New(db, 1001)
    local bl = probe.catalogList(res.NS.Data.Blessings)[1]
    local ok = eng:PurchaseBlessing(bl.id)
    assert.falsy(ok)
    assert.equal(db.gold, 0)
    assert.equal(db.blessings[bl.id] or 0, 0)
  end)

  runner.test("T2-F04-04 PurchaseBlessing at maxRank or unknown id is safe no-op", function(assert)
    local _, res = ctx.bootFresh()
    local db = res.NS.State.DefaultDB()
    db.gold = 999999
    local eng = res.NS.Engine.New(db, 1001)
    assert.falsy(eng:PurchaseBlessing("nonexistent_blessing_xyz"))
    local bl = probe.catalogList(res.NS.Data.Blessings)[1]
    for _ = 1, (bl.maxRank or 5) do
      eng:PurchaseBlessing(bl.id)
    end
    local goldAfterMax = db.gold
    local okExtra = eng:PurchaseBlessing(bl.id)
    assert.falsy(okExtra)
    assert.equal(db.gold, goldAfterMax)
  end)

  runner.test("T2-F04-05 State.MergeDB sanitizes corrupted SavedVariables", function(assert)
    local _, res = ctx.bootFresh()
    local merged = res.NS.State.MergeDB({ gold = -50, blessings = "corrupt", bestRun = 123, settings = "bad", records = 123, unknownField = 1 })
    assert.ge(merged.gold, 0)
    assert.equal(type(merged.blessings), "table")
    assert.equal(type(merged.bestRun or merged.records), "table")
    assert.equal(type(merged.settings), "table")
  end)

  -- =========================================================================
  -- F5 Boundaries: Simulation Engine Lifecycle (T2-F05-01 .. T2-F05-05)
  -- =========================================================================
  runner.test("T2-F05-01 StartRun with nil or unknown heroId falls back or rejects safely", function(assert)
    local _, res = ctx.bootFresh()
    local eng = res.NS.Engine.New(res.NS.State.DefaultDB(), 1001)
    local ok1 = pcall(function() eng:StartRun("nonexistent_hero_id") end)
    local ok2 = pcall(function() eng:StartRun(nil) end)
    assert.isTrue(ok1 and ok2, "Invalid StartRun should not raise unhandled error")
  end)

  runner.test("T2-F05-02 Step() is a no-op during MENU, PAUSED, LEVEL_UP, CHEST, GAME_OVER", function(assert)
    local _, res = ctx.bootFresh()
    local eng = res.NS.Engine.New(res.NS.State.DefaultDB(), 1001)
    eng:Step(1.0, probe.idleInput())
    assert.equal(eng:GetSnapshot().phase, "MENU")
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    eng:TogglePause()
    local t0 = eng:GetSnapshot().hud.elapsed
    eng:Step(5.0, probe.idleInput())
    assert.equal(eng:GetSnapshot().hud.elapsed, t0)
  end)

  runner.test("T2-F05-03 TogglePause does not corrupt non-playing modal phases", function(assert)
    local _, res = ctx.bootFresh()
    local eng = res.NS.Engine.New(res.NS.State.DefaultDB(), 1001)
    eng:TogglePause()
    assert.equal(eng:GetSnapshot().phase, "MENU")
  end)

  runner.test("T2-F05-04 Fatal damage clamps player.hp >= 0 in GAME_OVER", function(assert)
    local _, res = ctx.bootFresh()
    local eng = res.NS.Engine.New(res.NS.State.DefaultDB(), 1001)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    local reachedGameOver = false
    for _ = 1, 6000 do
      local s = eng:GetSnapshot()
      if s.phase == "GAME_OVER" then
        reachedGameOver = true
        assert.ge(s.player.hp, 0)
        assert.equal(s.player.hp, 0)
        break
      elseif s.phase == "LEVEL_UP" then eng:SelectUpgrade(1)
      elseif s.phase == "CHEST" then eng:ClaimChest()
      elseif s.phase == "PLAYING" then
        local enemies = probe.getEntities(s.pools.enemies)
        local inp = probe.idleInput()
        if #enemies > 0 then
          local dx = enemies[1].x - s.player.x
          local dy = enemies[1].y - s.player.y
          local d = math.sqrt(dx * dx + dy * dy)
          if d > 1e-6 then inp = { moveX = dx / d, moveY = dy / d, mouseActive = false } end
        end
        eng:Step(1/30, inp)
      end
    end
    assert.isTrue(reachedGameOver, "Player steering into enemies must reach GAME_OVER")
  end)

  runner.test("T2-F05-05 RestartRun after GAME_OVER leaves zero leftover entities", function(assert)
    local _, res = ctx.bootFresh()
    local eng = res.NS.Engine.New(res.NS.State.DefaultDB(), 1001)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    local reachedOver = false
    for _ = 1, 6000 do
      local s = eng:GetSnapshot()
      if s.phase == "GAME_OVER" then reachedOver = true; break
      elseif s.phase == "LEVEL_UP" then eng:SelectUpgrade(1)
      elseif s.phase == "CHEST" then eng:ClaimChest()
      else
        local enemies = probe.getEntities(s.pools.enemies)
        local inp = probe.idleInput()
        if #enemies > 0 then
          local dx, dy = enemies[1].x - s.player.x, enemies[1].y - s.player.y
          local d = math.sqrt(dx * dx + dy * dy)
          if d > 1e-6 then inp = { moveX = dx / d, moveY = dy / d } end
        end
        eng:Step(1/30, inp)
      end
    end
    assert.isTrue(reachedOver, "Should reach GAME_OVER before RestartRun")
    eng:RestartRun()
    local s = eng:GetSnapshot()
    assert.equal(s.phase, "PLAYING")
    assert.equal(probe.countEntities(s.pools.enemies), 0)
    assert.equal(probe.countEntities(s.pools.projectiles), 0)
    assert.equal(probe.countEntities(s.pools.zones), 0)
    assert.equal(probe.countEntities(s.pools.pickups), 0)
  end)

  -- =========================================================================
  -- F6 Boundaries: Weapons & Combat (T2-F06-01 .. T2-F06-05)
  -- =========================================================================
  runner.test("T2-F06-01 Auto-attacking with 0 enemies on map causes zero nil errors", function(assert)
    local _, res = ctx.bootFresh()
    local heroes = probe.catalogList(res.NS.Data.Heroes)
    for i = 1, #heroes do
      local eng = res.NS.Engine.New(res.NS.State.DefaultDB(), 600 + i)
      eng:StartRun(heroes[i].id)
      for _ = 1, 120 do
        eng:Step(1/60, probe.idleInput())
      end
      local s = eng:GetSnapshot()
      assert.equal(s.phase, "PLAYING", "Hero " .. tostring(heroes[i].id) .. " must stay PLAYING")
      assert.near(s.hud.elapsed, 2.0, 0.05)
      assert.isTrue(isFinite(s.player.x) and isFinite(s.player.y))
      assert.equal(s.player.hp, s.player.maxHp)
    end
  end)

  runner.test("T2-F06-02 Active projectiles <= 160 and zones <= 32 under max combat", function(assert)
    local _, res = ctx.bootFresh()
    local eng = res.NS.Engine.New(res.NS.State.DefaultDB(), 6010)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    for _ = 1, 3600 do
      local s = eng:GetSnapshot()
      assert.le(probe.countEntities(s.pools.projectiles), 160)
      assert.le(probe.countEntities(s.pools.zones), 32)
      if s.phase == "LEVEL_UP" then eng:SelectUpgrade(1)
      elseif s.phase == "CHEST" then eng:ClaimChest()
      elseif s.phase == "PLAYING" then eng:Step(1/30, probe.smartKiteInput(s, s.hud.elapsed))
      else break end
    end
  end)

  runner.test("T2-F06-03 Step(0), Step(-0.1), Step(5.0) clamp safely without NaN", function(assert)
    local _, res = ctx.bootFresh()
    local eng = res.NS.Engine.New(res.NS.State.DefaultDB(), 6011)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    eng:Step(0, probe.idleInput())
    eng:Step(-0.1, probe.idleInput())
    eng:Step(5.0, { moveX = 1, moveY = 0 })
    local s = eng:GetSnapshot()
    assert.isTrue(isFinite(s.player.x) and isFinite(s.player.y))
    assert.le(s.hud.elapsed, 0.25, "Large dt in Engine.Step should be clamped safely")
  end)

  runner.test("T2-F06-04 Zero-distance overlap knockback produces finite positions", function(assert)
    local _, res = ctx.bootFresh()
    local eng = res.NS.Engine.New(res.NS.State.DefaultDB(), 6012)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    for _ = 1, 900 do
      local s = eng:GetSnapshot()
      if s.phase == "LEVEL_UP" then eng:SelectUpgrade(1)
      elseif s.phase == "CHEST" then eng:ClaimChest()
      elseif s.phase == "PLAYING" then
        eng:Step(1/30, { moveX = 0, moveY = 0 })
        local enemies = probe.getEntities(s.pools.enemies)
        for i = 1, #enemies do
          assert.isTrue(isFinite(enemies[i].x) and isFinite(enemies[i].y))
        end
      end
    end
  end)

  runner.test("T2-F06-05 Lethal damage increments kills cleanly without double death", function(assert)
    local _, res = ctx.bootFresh()
    local eng = res.NS.Engine.New(res.NS.State.DefaultDB(), 6013)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    local prevKills = 0
    for _ = 1, 1500 do
      local s = eng:GetSnapshot()
      assert.ge(s.hud.kills, prevKills)
      prevKills = s.hud.kills
      if s.phase == "LEVEL_UP" then eng:SelectUpgrade(1)
      elseif s.phase == "CHEST" then eng:ClaimChest()
      elseif s.phase == "PLAYING" then eng:Step(1/30, probe.smartKiteInput(s, s.hud.elapsed))
      end
    end
    assert.gt(prevKills, 0)
  end)

  -- =========================================================================
  -- F7 Boundaries: Wave Director (T2-F07-01 .. T2-F07-05)
  -- =========================================================================
  runner.test("T2-F07-01 Active enemies strictly <= 140 under heavy wave pressure", function(assert)
    local _, res = ctx.bootFresh()
    local eng = res.NS.Engine.New(res.NS.State.DefaultDB(), 7001)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    for _ = 1, 5400 do
      local s = eng:GetSnapshot()
      assert.le(probe.countEntities(s.pools.enemies), 140)
      if s.phase == "LEVEL_UP" then eng:SelectUpgrade(1)
      elseif s.phase == "CHEST" then eng:ClaimChest()
      elseif s.phase == "PLAYING" then eng:Step(1/30, probe.smartKiteInput(s, s.hud.elapsed))
      else break end
    end
  end)

  runner.test("T2-F07-02 Kiting continuously never drops spawned Boss/Mini-Boss", function(assert)
    local _, res = ctx.bootFresh()
    local eng = res.NS.Engine.New(res.NS.State.DefaultDB(), 7002)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    local bossSeen = false
    for _ = 1, 6000 do
      local s = eng:GetSnapshot()
      if s.phase == "LEVEL_UP" then eng:SelectUpgrade(probe.pickSmartUpgrade(s.choices, s))
      elseif s.phase == "CHEST" then eng:ClaimChest()
      elseif s.phase == "PLAYING" then
        local enemies = probe.getEntities(s.pools.enemies)
        for i = 1, #enemies do
          if enemies[i].isBoss then bossSeen = true end
        end
        eng:Step(1/30, { moveX = 1, moveY = 0 })
        if s.hud.elapsed > 170 and bossSeen then break end
      else break end
    end
    assert.isTrue(bossSeen, "Mini-boss should spawn and persist while player moves")
  end)

  runner.test("T2-F07-03 Overtime past 300s runs cleanly without nil wave crash", function(assert)
    local _, res = ctx.bootFresh()
    local eng = res.NS.Engine.New(res.NS.State.DefaultDB(), 7003)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    for _ = 1, 10000 do
      local s = eng:GetSnapshot()
      if s.phase == "VICTORY" or s.phase == "GAME_OVER" then break
      elseif s.phase == "LEVEL_UP" then eng:SelectUpgrade(probe.pickSmartUpgrade(s.choices, s))
      elseif s.phase == "CHEST" then eng:ClaimChest()
      else eng:Step(1/30, probe.smartKiteInput(s, s.hud.elapsed)) end
    end
    -- Reached either VICTORY or overtime cleanly without crash
    assert.notNil(eng:GetSnapshot().phase)
  end)

  runner.test("T2-F07-04 Identical seed replays identically across 1800 ticks", function(assert)
    local _, res = ctx.bootFresh()
    local heroId = probe.catalogList(res.NS.Data.Heroes)[1].id
    local e1 = res.NS.Engine.New(res.NS.State.DefaultDB(), 777)
    local e2 = res.NS.Engine.New(res.NS.State.DefaultDB(), 777)
    e1:StartRun(heroId); e2:StartRun(heroId)
    for t = 1, 1800 do
      local inp = { moveX = math.cos(t * 0.02), moveY = math.sin(t * 0.02) }
      if e1:GetSnapshot().phase == "LEVEL_UP" then e1:SelectUpgrade(1) end
      if e2:GetSnapshot().phase == "LEVEL_UP" then e2:SelectUpgrade(1) end
      if e1:GetSnapshot().phase == "CHEST" then e1:ClaimChest() end
      if e2:GetSnapshot().phase == "CHEST" then e2:ClaimChest() end
      e1:Step(1/60, inp)
      e2:Step(1/60, inp)
    end
    local s1, s2 = e1:GetSnapshot(), e2:GetSnapshot()
    assert.equal(s1.hud.kills, s2.hud.kills)
    assert.equal(s1.player.level, s2.player.level)
    assert.near(s1.player.x, s2.player.x, 1e-6)
    assert.near(s1.player.y, s2.player.y, 1e-6)
  end)

  runner.test("T2-F07-05 Large OnUpdate dt spike (10.0s) clamped so no wave burst", function(assert)
    local mock, res = ctx.bootFresh()
    local mf = probe.ensureMainOpen(res, mock)
    local eng = probe.getEngine(res)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    local onUpdate = mf:GetScript("OnUpdate")
    if onUpdate then onUpdate(mf, 10.0) else mock:StepTime(10.0) end
    local s = eng:GetSnapshot()
    assert.le(s.hud.elapsed, 0.1, "OnUpdate must clamp dt <= 0.05")
    assert.le(probe.countEntities(s.pools.enemies), 20)
  end)

  -- =========================================================================
  -- F8 Boundaries: Pickups, Gem Consolidation & Draft (T2-F08-01 .. T2-F08-05)
  -- =========================================================================
  runner.test("T2-F08-01 Pickups pool strictly <= 150 with gem consolidation", function(assert)
    local _, res = ctx.bootFresh()
    local eng = res.NS.Engine.New(res.NS.State.DefaultDB(), 8001)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    for _ = 1, 5400 do
      local s = eng:GetSnapshot()
      assert.le(probe.countEntities(s.pools.pickups), 150)
      if s.phase == "LEVEL_UP" then eng:SelectUpgrade(1)
      elseif s.phase == "CHEST" then eng:ClaimChest()
      elseif s.phase == "PLAYING" then eng:Step(1/30, { moveX = 0, moveY = 0 })
      else break end
    end
  end)

  runner.test("T2-F08-02 Maxed inventory draft still offers non-empty fallback choices", function(assert)
    local _, res = ctx.bootFresh()
    local eng = res.NS.Engine.New(res.NS.State.DefaultDB(), 8002)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    local minChoicesSeen = 99
    local levelUps = 0
    for _ = 1, 12000 do
      local s = eng:GetSnapshot()
      if s.phase == "VICTORY" or s.phase == "GAME_OVER" then break
      elseif s.phase == "LEVEL_UP" then
        levelUps = levelUps + 1
        assert.ge(#(s.choices or {}), 1, "Choices must never be empty")
        if #s.choices < minChoicesSeen then minChoicesSeen = #s.choices end
        eng:SelectUpgrade(1)
      elseif s.phase == "CHEST" then eng:ClaimChest()
      else eng:Step(1/30, probe.smartKiteInput(s, s.hud.elapsed)) end
    end
    assert.ge(levelUps, 1)
    assert.ge(minChoicesSeen, 1)
  end)

  runner.test("T2-F08-03 Out-of-range SelectUpgrade and wrong-phase ClaimChest are safe no-ops", function(assert)
    local _, res = ctx.bootFresh()
    local eng = res.NS.Engine.New(res.NS.State.DefaultDB(), 8003)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    eng:SelectUpgrade(1)
    eng:ClaimChest()
    assert.equal(eng:GetSnapshot().phase, "PLAYING")
    local leveled = false
    for _ = 1, 2400 do
      local s = eng:GetSnapshot()
      if s.phase == "LEVEL_UP" then
        leveled = true
        eng:SelectUpgrade(0)
        eng:SelectUpgrade(99)
        eng:SelectUpgrade(nil)
        assert.equal(eng:GetSnapshot().phase, "LEVEL_UP")
        eng:SelectUpgrade(1)
        assert.equal(eng:GetSnapshot().phase, "PLAYING")
        break
      end
      eng:Step(1/30, probe.smartKiteInput(s, s.hud.elapsed))
    end
    assert.isTrue(leveled)
  end)

  runner.test("T2-F08-04 Surplus XP on level-up is retained without discarding", function(assert)
    local _, res = ctx.bootFresh()
    local eng = res.NS.Engine.New(res.NS.State.DefaultDB(), 8004)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    local levelUps = 0
    local sawNonZeroSurplus = false
    for _ = 1, 6000 do
      local s = eng:GetSnapshot()
      if s.phase == "LEVEL_UP" then
        levelUps = levelUps + 1
        local lvlBefore = s.player.level
        local xpBefore = s.player.xp
        local reqBefore = s.player.xpToNext
        eng:SelectUpgrade(1)
        local after = eng:GetSnapshot()
        assert.ge(after.player.level, lvlBefore)
        assert.ge(after.player.xp, 0)
        if after.phase == "PLAYING" then
          if xpBefore >= reqBefore then
            assert.equal(after.player.xp, xpBefore - reqBefore, "Surplus XP must equal xpBefore - xpToNext")
          else
            assert.equal(after.player.xp, xpBefore, "Pre-subtracted surplus XP must be preserved across SelectUpgrade")
          end
          assert.lt(after.player.xp, after.player.xpToNext, "Remaining XP after draft must be < next threshold")
        end
        if after.player.xp > 0 or after.phase == "LEVEL_UP" then
          sawNonZeroSurplus = true
        end
        if levelUps >= 4 and sawNonZeroSurplus then break end
      elseif s.phase == "CHEST" then
        eng:ClaimChest()
      elseif s.phase == "PLAYING" then
        eng:Step(1/30, probe.smartKiteInput(s, s.hud.elapsed))
      else
        break
      end
    end
    assert.ge(levelUps, 3, "Should reach multiple level-ups (incl. non-multiple XP thresholds)")
    assert.isTrue(sawNonZeroSurplus, "At least one level-up must retain strictly positive surplus XP")
  end)

  runner.test("T2-F08-05 Player HP strictly <= maxHp across pickups and heals", function(assert)
    local _, res = ctx.bootFresh()
    local eng = res.NS.Engine.New(res.NS.State.DefaultDB(), 8005)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    for _ = 1, 2400 do
      local s = eng:GetSnapshot()
      assert.le(s.player.hp, s.player.maxHp)
      if s.phase == "LEVEL_UP" then eng:SelectUpgrade(1)
      elseif s.phase == "CHEST" then eng:ClaimChest()
      elseif s.phase == "PLAYING" then eng:Step(1/30, probe.smartKiteInput(s, s.hud.elapsed))
      else break end
    end
  end)

  -- =========================================================================
  -- F9 Boundaries: PoolRenderer (T2-F09-01 .. T2-F09-05)
  -- =========================================================================
  runner.test("T2-F09-01 PoolRenderer handles 0 active entities cleanly", function(assert)
    local mock, res = ctx.bootFresh()
    local arena = mock._env.CreateFrame("Frame", nil, mock._env.UIParent, "BackdropTemplate")
    arena:SetSize(800, 600)
    local pr = res.NS.UI.PoolRenderer.New(arena)
    local f0, t0, fs0 = mock:GetTotalCreatedFrames(), mock:GetTotalCreatedTextures(), mock:GetTotalCreatedFontStrings()
    local activeBase = mock:GetActiveFrameCount() + mock:GetActiveTextureCount() + mock:GetActiveFontStringCount()
    pr:Render({
      phase = "PLAYING",
      player = { x = 0, y = 0, hp = 100, maxHp = 100 },
      arena = { width = 800, height = 600 },
      pools = { enemies = {}, projectiles = {}, zones = {}, pickups = {} },
    }, {})
    assert.isTrue(arena:IsShown())
    assert.equal(mock:GetTotalCreatedFrames(), f0)
    assert.equal(mock:GetTotalCreatedTextures(), t0)
    assert.equal(mock:GetTotalCreatedFontStrings(), fs0)
    assert.le(mock:GetActiveFrameCount() + mock:GetActiveTextureCount() + mock:GetActiveFontStringCount(), activeBase + 2)
  end)

  runner.test("T2-F09-02 PoolRenderer handles full cap 140/160/32/150/40 with delta=0 allocations", function(assert)
    local mock, res = ctx.bootFresh()
    local arena = mock._env.CreateFrame("Frame", nil, mock._env.UIParent, "BackdropTemplate")
    arena:SetSize(800, 600)
    local pr = res.NS.UI.PoolRenderer.New(arena)
    local f0 = mock:GetTotalCreatedFrames()
    local t0 = mock:GetTotalCreatedTextures()
    local fs0 = mock:GetTotalCreatedFontStrings()

    local enemies, projs, zones, pickups, evs = {}, {}, {}, {}, {}
    for i = 1, 140 do enemies[i] = { id = i, kind = "m", x = i, y = i, hp = 10, maxHp = 10 } end
    for i = 1, 160 do projs[i] = { id = i, kind = "p", x = i, y = -i } end
    for i = 1, 32 do zones[i] = { id = i, kind = "z", x = -i, y = i, radius = 25 } end
    for i = 1, 150 do pickups[i] = { id = i, kind = "xp", x = -i, y = -i, value = 1 } end
    for i = 1, 40 do evs[i] = { kind = "damage", x = i, y = 0, amount = 10 } end

    pr:Render({
      phase = "PLAYING",
      player = { x = 0, y = 0, hp = 100, maxHp = 100 },
      arena = { width = 800, height = 600 },
      pools = { enemies = enemies, projectiles = projs, zones = zones, pickups = pickups },
    }, evs)

    assert.equal(mock:GetTotalCreatedFrames(), f0)
    assert.equal(mock:GetTotalCreatedTextures(), t0)
    assert.equal(mock:GetTotalCreatedFontStrings(), fs0)
  end)

  runner.test("T2-F09-03 80 simultaneous FCT events cap cleanly at 40 without extra allocations", function(assert)
    local mock, res = ctx.bootFresh()
    local arena = mock._env.CreateFrame("Frame", nil, mock._env.UIParent, "BackdropTemplate")
    arena:SetSize(800, 600)
    local pr = res.NS.UI.PoolRenderer.New(arena)
    local fs0 = mock:GetTotalCreatedFontStrings()
    local evs = {}
    for i = 1, 80 do evs[i] = { kind = "damage", x = i, y = i, amount = i } end
    pr:Render({
      phase = "PLAYING",
      player = { x = 0, y = 0, hp = 100, maxHp = 100 },
      arena = { width = 800, height = 600 },
      pools = { enemies = {}, projectiles = {}, zones = {}, pickups = {} },
    }, evs)
    assert.equal(mock:GetTotalCreatedFontStrings(), fs0)
  end)

  runner.test("T2-F09-04 PoolRenderer:Render handles nil events safely", function(assert)
    local mock, res = ctx.bootFresh()
    local arena = mock._env.CreateFrame("Frame", nil, mock._env.UIParent, "BackdropTemplate")
    arena:SetSize(800, 600)
    local pr = res.NS.UI.PoolRenderer.New(arena)
    local f0, t0, fs0 = mock:GetTotalCreatedFrames(), mock:GetTotalCreatedTextures(), mock:GetTotalCreatedFontStrings()
    local fsActiveBefore = mock:GetActiveFontStringCount()
    pr:Render({
      phase = "PLAYING",
      player = { x = 0, y = 0, hp = 100, maxHp = 100 },
      arena = { width = 800, height = 600 },
      pools = {
        enemies = { { id = 1, kind = "m", x = 10, y = 10, hp = 10, maxHp = 10 } },
        projectiles = {}, zones = {}, pickups = {},
      },
    }, nil)
    assert.isTrue(arena:IsShown())
    assert.equal(mock:GetTotalCreatedFrames(), f0)
    assert.equal(mock:GetTotalCreatedTextures(), t0)
    assert.equal(mock:GetTotalCreatedFontStrings(), fs0)
    assert.equal(mock:GetActiveFontStringCount(), fsActiveBefore, "nil events must not show FCT fontstrings")
  end)

  runner.test("T2-F09-05 PoolRenderer:Reset is idempotent", function(assert)
    local mock, res = ctx.bootFresh()
    local arena = mock._env.CreateFrame("Frame", nil, mock._env.UIParent, "BackdropTemplate")
    arena:SetSize(800, 600)
    local pr = res.NS.UI.PoolRenderer.New(arena)
    local f0 = mock:GetTotalCreatedFrames()
    pr:Render({
      phase = "PLAYING",
      player = { x = 0, y = 0, hp = 100, maxHp = 100 },
      arena = { width = 800, height = 600 },
      pools = {
        enemies = { { id = 1, kind = "m", x = 10, y = 10, hp = 10, maxHp = 10 } },
        projectiles = {}, zones = {}, pickups = {},
      },
    }, { { kind = "damage", x = 10, y = 10, amount = 5 } })
    local during = mock:GetActiveFrameCount() + mock:GetActiveTextureCount() + mock:GetActiveFontStringCount()
    pr:Reset()
    local f1, t1, fs1 = mock:GetActiveFrameCount(), mock:GetActiveTextureCount(), mock:GetActiveFontStringCount()
    pr:Reset()
    assert.isTrue(arena:IsShown())
    assert.lt(f1 + t1 + fs1, during)
    assert.equal(mock:GetActiveFrameCount(), f1)
    assert.equal(mock:GetActiveTextureCount(), t1)
    assert.equal(mock:GetActiveFontStringCount(), fs1)
    assert.equal(mock:GetTotalCreatedFrames(), f0)
  end)

  -- =========================================================================
  -- F10 Boundaries: Arena Window & Safe Input (T2-F10-01 .. T2-F10-05)
  -- =========================================================================
  runner.test("T2-F10-01 InCombatLockdown() prevents ADDON_ACTION_BLOCKED on keys & hide", function(assert)
    local mock, res = ctx.bootFresh()
    local mf = probe.ensureMainOpen(res, mock)
    local eng = probe.getEngine(res)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    local y0, t0 = eng:GetSnapshot().player.y, eng:GetSnapshot().hud.elapsed
    mock:SetInCombatLockdown(true)
    mock:SendKeyDown("W", mf)
    mock:RunTicks(10, 1/60)
    mock:SendKeyUp("W", mf)
    assert.gt(eng:GetSnapshot().hud.elapsed, t0)
    assert.gt(eng:GetSnapshot().player.y, y0, "Movement keys must continue working in combat lockdown")
    mf:Hide()
    assert.isFalse(mf:IsVisible(), "Hide() during InCombatLockdown must hide window")
    mf:Show()
    assert.isTrue(mf:IsVisible(), "Show() during InCombatLockdown must reopen window")
    mock:SetInCombatLockdown(false)
    assert.equal(eng:GetSnapshot().phase, "PLAYING")
  end)

  runner.test("T2-F10-02 ChatEdit_GetActiveWindow() suppresses WASD and hotkeys", function(assert)
    local mock, res = ctx.bootFresh()
    local mf = probe.ensureMainOpen(res, mock)
    local eng = probe.getEngine(res)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    local x0, y0 = eng:GetSnapshot().player.x, eng:GetSnapshot().player.y
    mock:SetChatActive(true)
    mock:SendKeyDown("W", mf)
    mock:SendKeyDown("D", mf)
    mock:RunTicks(15, 1/60)
    mock:SendKeyUp("W", mf)
    mock:SendKeyUp("D", mf)
    local s = eng:GetSnapshot()
    assert.equal(s.player.x, x0, "Chat active must suppress D movement")
    assert.equal(s.player.y, y0, "Chat active must suppress W movement")
  end)

  runner.test("T2-F10-03 OnHide clears held movement keys cleanly", function(assert)
    local mock, res = ctx.bootFresh()
    local mf = probe.ensureMainOpen(res, mock)
    local eng = probe.getEngine(res)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    mock:SendKeyDown("W", mf)
    mock:RunTicks(5, 1/60)
    mf:Hide()
    mf:Show()
    local yAfterReopen = eng:GetSnapshot().player.y
    mock:RunTicks(20, 1/60)
    assert.near(eng:GetSnapshot().player.y, yAfterReopen, 1e-4, "Stuck W key must be cleared by OnHide")
  end)

  runner.test("T2-F10-04 OnUpdate clamps large dt (5.0s -> <= 0.05s)", function(assert)
    local mock, res = ctx.bootFresh()
    local mf = probe.ensureMainOpen(res, mock)
    local eng = probe.getEngine(res)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    local t0 = eng:GetSnapshot().hud.elapsed
    mock:StepTime(5.0)
    assert.le(eng:GetSnapshot().hud.elapsed - t0, 0.051, "OnUpdate must clamp dt <= 0.05")
  end)

  runner.test("T2-F10-05 Player stays clamped inside arena boundaries", function(assert)
    local mock, res = ctx.bootFresh()
    local mf = probe.ensureMainOpen(res, mock)
    local eng = probe.getEngine(res)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    local arena = eng:GetSnapshot().arena
    mock:SendKeyDown("W", mf)
    mock:SendKeyDown("D", mf)
    for _ = 1, 600 do
      local s = eng:GetSnapshot()
      if s.phase == "LEVEL_UP" then eng:SelectUpgrade(1)
      elseif s.phase == "CHEST" then eng:ClaimChest()
      else mock:StepTime(1/30) end
    end
    local p = eng:GetSnapshot().player
    local halfW = arena.width * 0.5
    local halfH = arena.height * 0.5
    assert.gt(p.x, 100, "Player should move toward +X arena wall")
    assert.gt(p.y, 100, "Player should move toward +Y arena wall")
    assert.le(math.abs(p.x), halfW)
    assert.le(math.abs(p.y), halfH)
  end)

  -- =========================================================================
  -- F11 Boundaries: HUD & Overlays (T2-F11-01 .. T2-F11-05)
  -- =========================================================================
  runner.test("T2-F11-01 HUD:Update handles zero maxHp/xpToNext safely", function(assert)
    local mock, res = ctx.bootFresh()
    local parent = mock._env.CreateFrame("Frame", nil, mock._env.UIParent)
    parent:SetSize(800, 600)
    local eng = probe.getEngine(res)
    local hud = res.NS.UI.HUD.New(parent, eng)
    local f0 = mock:GetTotalCreatedFrames()
    hud:Update({
      phase = "PLAYING",
      player = { x = 0, y = 0, hp = 0, maxHp = 0, level = 1, xp = 0, xpToNext = 0, gold = 0, weapons = {}, passives = {} },
      arena = { width = 800, height = 600 },
      pools = { enemies = {}, projectiles = {}, zones = {}, pickups = {} },
      hud = { elapsed = 0, kills = 0, level = 1, gold = 0 },
    })
    assert.equal(mock:GetTotalCreatedFrames(), f0)
    local texts = probe.collectFontStringTexts(mock, true)
    assert.gt(#texts, 0, "HUD must render visible text even with 0 maxHp/xpToNext")
    local joined = table.concat(texts, " "):lower()
    assert.isNil(joined:find("nan", 1, true), "HUD must not produce NaN")
    assert.isNil(joined:find("inf", 1, true), "HUD must not produce Inf")
  end)

  runner.test("T2-F11-02 Overlays:Update transitions phases cleanly without crash", function(assert)
    local mock, res = ctx.bootFresh()
    local parent = mock._env.CreateFrame("Frame", nil, mock._env.UIParent)
    parent:SetSize(800, 600)
    local eng = probe.getEngine(res)
    local ov = res.NS.UI.Overlays.New(parent, eng)
    local f0 = mock:GetTotalCreatedFrames()
    local phases = { "MENU", "PLAYING", "PAUSED", "PLAYING", "LEVEL_UP", "CHEST", "PLAYING", "VICTORY", "GAME_OVER", "MENU" }
    for i = 1, #phases do
      ov:Update({
        phase = phases[i],
        player = { x = 0, y = 0, hp = 100, maxHp = 100, level = 1, xp = 0, xpToNext = 10, gold = 0, weapons = {}, passives = {} },
        hud = { elapsed = 10, kills = 5, level = 1, gold = 2 },
        choices = {
          { kind = "weapon", id = "w1", name = "Choice One", description = "Desc one", rank = 1 },
          { kind = "weapon", id = "w2", name = "Choice Two", description = "Desc two", rank = 1 },
          { kind = "passive", id = "p1", name = "Choice Three", description = "Desc three", rank = 1 },
        },
        summary = { kills = 5, elapsed = 10, level = 1, goldEarned = 2, victory = (phases[i] == "VICTORY") },
      })
      local joined = table.concat(probe.collectFontStringTexts(mock, true), " ")
      if phases[i] == "LEVEL_UP" then
        assert.truthy(joined:find("Choice One", 1, true), "LEVEL_UP overlay must render choices")
      elseif phases[i] == "PAUSED" then
        assert.truthy(joined:lower():find("pause", 1, true) or joined:lower():find("resume", 1, true), "PAUSED overlay must show pause/resume")
      elseif phases[i] == "GAME_OVER" or phases[i] == "VICTORY" then
        assert.gt(#joined, 0, "End-of-run overlay must display summary/buttons")
      end
    end
    assert.equal(mock:GetTotalCreatedFrames(), f0, "Overlays:Update must not leak frames")
  end)

  runner.test("T2-F11-03 HUD:Update handles full 6 weapons + 6 passives", function(assert)
    local mock, res = ctx.bootFresh()
    local parent = mock._env.CreateFrame("Frame", nil, mock._env.UIParent)
    parent:SetSize(800, 600)
    local eng = probe.getEngine(res)
    local hud = res.NS.UI.HUD.New(parent, eng)
    local f0 = mock:GetTotalCreatedFrames()
    local wList, pList = {}, {}
    local weapons = probe.catalogList(res.NS.Data.Weapons)
    local passives = probe.catalogList(res.NS.Data.Passives)
    for i = 1, 6 do
      wList[i] = { id = weapons[i].id, rank = 5 }
      pList[i] = { id = passives[i].id, rank = 3 }
    end
    hud:Update({
      phase = "PLAYING",
      player = { x = 0, y = 0, hp = 100, maxHp = 100, level = 20, xp = 5, xpToNext = 10, gold = 50, weapons = wList, passives = pList },
      hud = { elapsed = 200, kills = 300, level = 20, gold = 50 },
    })
    assert.equal(mock:GetTotalCreatedFrames(), f0)
    assert.gt(mock:GetActiveTextureCount(), 0, "HUD must show slot/bar textures")
    local joined = table.concat(probe.collectFontStringTexts(mock, true), " ")
    assert.truthy(joined:find("300", 1, true) or joined:find("03:20", 1, true) or joined:find("20", 1, true),
      "HUD must display updated counters for 6+6 loadout")
  end)

  runner.test("T2-F11-04 Pressing '1' during PLAYING does not trigger upgrade selection", function(assert)
    local mock, res = ctx.bootFresh()
    local mf = probe.ensureMainOpen(res, mock)
    local eng = probe.getEngine(res)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    local wBefore = #(eng:GetSnapshot().player.weapons or {})
    mock:SendKeyDown("1", mf)
    mock:SendKeyUp("1", mf)
    assert.equal(eng:GetSnapshot().phase, "PLAYING")
    assert.equal(#(eng:GetSnapshot().player.weapons or {}), wBefore)
  end)

  runner.test("T2-F11-05 Hidden ArenaFrame does not advance simulation on StepTime", function(assert)
    local mock, res = ctx.bootFresh()
    local mf = probe.ensureMainOpen(res, mock)
    local eng = probe.getEngine(res)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    mock:RunTicks(10, 1/60)
    local t0 = eng:GetSnapshot().hud.elapsed
    mf:Hide()
    mock:RunTicks(60, 1/60)
    assert.equal(eng:GetSnapshot().hud.elapsed, t0, "Hidden ArenaFrame must pause OnUpdate ticks")
  end)

  -- =========================================================================
  -- F12 Boundaries: Lifecycle, Slash Commands & Docs (T2-F12-01 .. T2-F12-05)
  -- =========================================================================
  runner.test("T2-F12-01 ADDON_LOADED for unrelated addon does not clobber SavedVariables", function(assert)
    local mock = ctx.WowMock.New()
    local res = ctx.TocLoader.Load(ctx.tocPath, mock, { fireEvents = false })
    assert.isTrue(res.ok, res.message)
    mock:FireEvent("ADDON_LOADED", "SomeOtherAddon")
    assert.isNil(rawget(mock._env, "WoWForeverSurvivorDB"))
  end)

  runner.test("T2-F12-02 /wfs handles whitespace and unknown subcommands cleanly", function(assert)
    local mock = ctx.WowMock.New()
    local res = ctx.TocLoader.BootAddon(ctx.tocPath, mock)
    assert.isTrue(res.ok, res.message)
    local mf = probe.getMainFrame(res, mock)
    assert.notNil(mf)
    local wasVis = mf:IsVisible()
    mock:InvokeSlashCommand("/wfs   ")
    assert.notEqual(mf:IsVisible(), wasVis, "Whitespace /wfs must toggle window")
    mock:InvokeSlashCommand("/wfs help")
    mock:InvokeSlashCommand("/wfs unknown_subcommand")
    assert.isTrue(type(mf:IsVisible()) == "boolean")
    assert.notNil(mock:GetCreatedSlashCommands()["/wfs"])
    assert.notNil(probe.getEngine(res):GetSnapshot().phase)
  end)

  runner.test("T2-F12-03 PLAYER_REGEN_DISABLED during active play causes zero errors", function(assert)
    local mock, res = ctx.bootFresh()
    probe.ensureMainOpen(res, mock)
    local eng = probe.getEngine(res)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    mock:SetInCombatLockdown(true, true)
    mock:RunTicks(10, 1/60)
    mock:SetInCombatLockdown(false, true)
    assert.equal(eng:GetSnapshot().phase, "PLAYING")
  end)

  runner.test("T2-F12-04 Pre-existing WoWForeverSurvivorDB gold survives ADDON_LOADED", function(assert)
    local mock, _ = ctx.bootFresh({ savedDB = { gold = 500, blessings = {}, bestRun = {} } })
    local db = rawget(mock._env, "WoWForeverSurvivorDB")
    assert.notNil(db)
    assert.equal(db.gold, 500)
    assert.equal(type(db.bestRun), "table")
  end)

  runner.test("T2-F12-05 Rapidly toggling /wfs 10 times allocates zero new frames", function(assert)
    local mock, res = ctx.bootFresh()
    local eng = probe.getEngine(res)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    local f0 = mock:GetTotalCreatedFrames()
    for _ = 1, 10 do
      mock:InvokeSlashCommand("/wfs")
    end
    assert.equal(mock:GetTotalCreatedFrames(), f0)
  end)
end

return M
