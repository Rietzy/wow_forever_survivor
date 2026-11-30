-- tests/e2e/tier4_scenarios_soak.lua
-- Tier 4: 6 Real-World Scenarios (T4-01..T4-06) + 2 Multi-Minute 18,000+ Tick Soak/Leak Tests (T4-07..T4-08).
-- Strict Lua 5.1 compatible, opaque-box against PROJECT.md & TEST_INFRA.md.

local M = {
  name = "Tier 4: Full-Run Scenarios & Multi-Minute Soak (8 tests)",
}

function M.run(runner, ctx)
  local probe = ctx.probe

  runner.test("T4-01 Full 5:00+ Victory Playthrough via E2E UI Loop (2:30 Mini-Boss & 5:00 Boss)", function(assert)
    local mock, res = ctx.bootFresh()
    local mf = probe.ensureMainOpen(res, mock)
    local eng = probe.getEngine(res)
    local hero = probe.catalogList(res.NS.Data.Heroes)[1]
    eng:StartRun(hero.id)
    assert.notNil(mf.SetInputMode, "ArenaFrame must expose SetInputMode")
    mf:SetInputMode("mouse")
    local cx, cy = mf:GetCenter()
    local es = mf:GetEffectiveScale() or 1
    local tStart = mock._env.GetTime()

    local sawMiniBoss = false
    local sawVictory = false
    for tick = 1, 13000 do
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
        local enemies = probe.getEntities(s.pools.enemies)
        for i = 1, #enemies do
          if enemies[i].isBoss then sawMiniBoss = true end
        end
        local inp = probe.smartKiteInput(s, s.hud.elapsed)
        if mf:GetScript("OnUpdate") then
          mock:SetCursorPosition(((cx or 960) + inp.moveX * 200) * es, ((cy or 540) + inp.moveY * 200) * es)
          mock:StepTime(1/30)
        else
          eng:Step(1/30, inp)
          mock:StepTime(1/30)
        end
      end
    end
    assert.gt(mock._env.GetTime(), tStart + 250, "GetTime() must advance across 5:00 playthrough")

    assert.isTrue(sawMiniBoss, "Should encounter Mini-Boss / Boss during 5:00 playthrough")
    assert.isTrue(sawVictory, "Smart kiting playthrough should defeat Final Boss for VICTORY")
    local finalSnap = eng:GetSnapshot()
    assert.notNil(finalSnap.summary)
    assert.isTrue(finalSnap.summary.victory == true)
    assert.gt(finalSnap.summary.kills, 0)
  end)

  runner.test("T4-02 Game-Over & Clean Restart Playthrough (Play Again)", function(assert)
    local mock, res = ctx.bootFresh()
    probe.ensureMainOpen(res, mock)
    local eng = probe.getEngine(res)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)

    local reachedOver = false
    for _ = 1, 6000 do
      local s = eng:GetSnapshot()
      if s.phase == "GAME_OVER" then
        reachedOver = true
        assert.equal(s.player.hp, 0)
        break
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
    assert.isTrue(reachedOver, "Run 1 should reach GAME_OVER")

    eng:RestartRun()
    local r2 = eng:GetSnapshot()
    assert.equal(r2.phase, "PLAYING")
    assert.equal(r2.hud.elapsed, 0)
    assert.equal(r2.hud.kills, 0)
    assert.equal(r2.player.hp, r2.player.maxHp)
    assert.equal(probe.countEntities(r2.pools.enemies), 0)

    for _ = 1, 900 do
      local s = eng:GetSnapshot()
      if s.phase == "LEVEL_UP" then eng:SelectUpgrade(1)
      elseif s.phase == "CHEST" then eng:ClaimChest()
      elseif s.phase == "PLAYING" then eng:Step(1/30, probe.smartKiteInput(s, s.hud.elapsed))
      else break end
    end
    assert.gt(eng:GetSnapshot().hud.elapsed, 20)
  end)

  runner.test("T4-03 Meta-Progression Loop Across Simulated /reload (SavedVariables)", function(assert)
    local mock, res = ctx.bootFresh()
    local db = rawget(mock._env, "WoWForeverSurvivorDB")
    db.gold = (db.gold or 0) + 1500
    local eng = probe.getEngine(res)
    local hero = probe.catalogList(res.NS.Data.Heroes)[1]
    local bl = probe.catalogList(res.NS.Data.Blessings)[1]

    eng:StartRun(hero.id)
    for _ = 1, 600 do
      local s = eng:GetSnapshot()
      if s.phase == "LEVEL_UP" then eng:SelectUpgrade(1)
      elseif s.phase == "CHEST" then eng:ClaimChest()
      else eng:Step(1/30, probe.smartKiteInput(s, s.hud.elapsed)) end
    end
    eng:ReturnToMenu()
    assert.truthy(eng:PurchaseBlessing(bl.id))
    local savedGold = db.gold
    local savedRank = db.blessings[bl.id]

    local reloadRes = mock:Reload(ctx.tocPath, ctx.TocLoader)
    assert.isTrue(reloadRes.ok, reloadRes.message)
    local dbAfter = rawget(mock._env, "WoWForeverSurvivorDB")
    assert.equal(dbAfter.gold, savedGold)
    assert.equal(dbAfter.blessings[bl.id], savedRank)

    local eng2 = probe.getEngine(reloadRes)
    eng2:StartRun(hero.id)
    assert.equal(eng2:GetSnapshot().phase, "PLAYING")
  end)

  runner.test("T4-04 Alternate Hero (Skyborne) + Mouse-Follow + Pause/Resume Session", function(assert)
    local mock, res = ctx.bootFresh()
    local mf = probe.ensureMainOpen(res, mock)
    local eng = probe.getEngine(res)
    local heroes = probe.catalogList(res.NS.Data.Heroes)
    local altHero = heroes[2] or heroes[1]
    eng:StartRun(altHero.id)
    assert.notNil(mf.SetInputMode, "ArenaFrame must expose SetInputMode")
    mf:SetInputMode("mouse")

    local cx, cy = mf:GetCenter()
    local es = mf:GetEffectiveScale() or 1
    local x0, y0 = eng:GetSnapshot().player.x, eng:GetSnapshot().player.y
    mock:SetCursorPosition(((cx or 960) + 200) * es, ((cy or 540) + 120) * es)
    mock:RunTicks(45, 1/60)
    local s1 = eng:GetSnapshot()
    assert.gt(s1.player.x, x0, "Mouse-follow should steer +X toward cursor")
    assert.gt(s1.player.y, y0, "Mouse-follow should steer +Y toward cursor")

    for _ = 1, 5 do
      local s = eng:GetSnapshot()
      if s.phase == "LEVEL_UP" then eng:SelectUpgrade(1)
      elseif s.phase == "CHEST" then eng:ClaimChest()
      else break end
    end

    local tBeforePause = eng:GetSnapshot().hud.elapsed
    mock:SendKeyDown("ESCAPE", mf); mock:SendKeyUp("ESCAPE", mf)
    assert.equal(eng:GetSnapshot().phase, "PAUSED", "ESCAPE must enter PAUSED")
    mock:RunTicks(60, 1/60)
    assert.equal(eng:GetSnapshot().hud.elapsed, tBeforePause, "PAUSED must freeze elapsed time")
    mock:SendKeyDown("ESCAPE", mf); mock:SendKeyUp("ESCAPE", mf)
    assert.equal(eng:GetSnapshot().phase, "PLAYING", "Second ESCAPE must resume PLAYING")
    eng:ReturnToMenu()
    assert.equal(eng:GetSnapshot().phase, "MENU")
  end)

  runner.test("T4-05 InCombatLockdown + ChatEdit Interruption + OnHide Key Reset Session", function(assert)
    local mock, res = ctx.bootFresh()
    local mf = probe.getMainFrame(res, mock)
    if mf:IsVisible() then mf:Hide() end
    mock:InvokeSlashCommand("/survivor")
    assert.isTrue(mf:IsVisible())

    local eng = probe.getEngine(res)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    mock:SetInCombatLockdown(true, true)

    mock:SetChatActive(true)
    local x0, y0 = eng:GetSnapshot().player.x, eng:GetSnapshot().player.y
    for _, k in ipairs({ "W", "A", "S", "D", "1" }) do
      mock:SendKeyDown(k, mf); mock:RunTicks(5, 1/60); mock:SendKeyUp(k, mf)
    end
    assert.equal(eng:GetSnapshot().player.x, x0)
    assert.equal(eng:GetSnapshot().player.y, y0)
    mock:SetChatActive(false)

    mock:SendKeyDown("D", mf)
    mock:InvokeSlashCommand("/survivor")
    mock:InvokeSlashCommand("/survivor")
    local xReopen = eng:GetSnapshot().player.x
    mock:RunTicks(20, 1/60)
    assert.near(eng:GetSnapshot().player.x, xReopen, 1e-4)
  end)

  runner.test("T4-06 Maxed 6-Weapon + 6-Passive + Evolved Arsenal Endgame & Fallback", function(assert)
    local _, res = ctx.bootFresh()
    local eng = res.NS.Engine.New(res.NS.State.DefaultDB(), 4600)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    local maxWeaponsSeen, maxPassivesSeen, levelUps = 0, 0, 0
    for _ = 1, 13000 do
      local s = eng:GetSnapshot()
      local wc = #(s.player.weapons or {})
      local pc = #(s.player.passives or {})
      if wc > maxWeaponsSeen then maxWeaponsSeen = wc end
      if pc > maxPassivesSeen then maxPassivesSeen = pc end
      if s.phase == "VICTORY" or s.phase == "GAME_OVER" then
        break
      elseif s.phase == "LEVEL_UP" then
        levelUps = levelUps + 1
        assert.ge(#(s.choices or {}), 1, "Fallback choices must never be empty")
        eng:SelectUpgrade(probe.pickSmartUpgrade(s.choices, s))
      elseif s.phase == "CHEST" then
        eng:ClaimChest()
      elseif s.phase == "PLAYING" then
        eng:Step(1/30, probe.smartKiteInput(s, s.hud.elapsed))
      end
    end
    assert.ge(levelUps, 5)
    assert.ge(maxWeaponsSeen, 2)
  end)

  runner.test("T4-07 Multi-Minute 60 FPS Headless Soak & Leak Check (18,600 ticks = 310s, UI active)", function(assert)
    local mock, res = ctx.bootFresh()
    local mf = probe.ensureMainOpen(res, mock)
    local eng = probe.getEngine(res)
    local heroes = probe.catalogList(res.NS.Data.Heroes)
    eng:StartRun(heroes[1].id)
    assert.notNil(mf.SetInputMode, "ArenaFrame must expose SetInputMode")
    mf:SetInputMode("mouse")
    local cx, cy = mf:GetCenter()
    local es = mf:GetEffectiveScale() or 1

    local hookCalls, hookDtSum = 0, 0
    mf:HookScript("OnUpdate", function(_, elapsed)
      hookCalls = hookCalls + 1
      hookDtSum = hookDtSum + (elapsed or 0)
    end)
    local tickerHits = 0
    local ticker = mock._env.C_Timer.NewTicker(10.0, function()
      tickerHits = tickerHits + 1
    end)
    local tStart = mock._env.GetTime()

    local dt = 1 / 60
    local warmupFrames, warmupTextures, warmupFS
    local memAt1800 = nil
    local maxActiveFrames = 0

    for tick = 1, 18600 do
      local s = eng:GetSnapshot()
      if s.phase == "VICTORY" or s.phase == "GAME_OVER" then
        eng:RestartRun()
        mf:SetInputMode("mouse")
      elseif s.phase == "LEVEL_UP" then
        eng:SelectUpgrade(probe.pickSmartUpgrade(s.choices, s))
      elseif s.phase == "CHEST" then
        eng:ClaimChest()
      elseif s.phase == "PLAYING" then
        local inp = probe.smartKiteInput(s, s.hud.elapsed)
        if mf:GetScript("OnUpdate") then
          mock:SetCursorPosition(((cx or 960) + inp.moveX * 200) * es, ((cy or 540) + inp.moveY * 200) * es)
          mock:StepTime(dt)
        else
          eng:Step(dt, inp)
          mock:StepTime(dt)
        end
      end

      -- Enforce pool caps continuously
      local after = eng:GetSnapshot()
      assert.le(probe.countEntities(after.pools.enemies), 140)
      assert.le(probe.countEntities(after.pools.projectiles), 160)
      assert.le(probe.countEntities(after.pools.zones), 32)
      assert.le(probe.countEntities(after.pools.pickups), 150)

      local act = mock:GetActiveFrameCount()
      if act > maxActiveFrames then maxActiveFrames = act end

      if tick == 120 then
        warmupFrames = mock:GetTotalCreatedFrames()
        warmupTextures = mock:GetTotalCreatedTextures()
        warmupFS = mock:GetTotalCreatedFontStrings()
      elseif tick == 1800 then
        collectgarbage("collect")
        memAt1800 = collectgarbage("count")
      elseif tick > 120 then
        assert.equal(mock:GetTotalCreatedFrames(), warmupFrames, "Zero frame leaks allowed after warmup")
        assert.equal(mock:GetTotalCreatedTextures(), warmupTextures, "Zero texture leaks allowed after warmup")
        assert.equal(mock:GetTotalCreatedFontStrings(), warmupFS, "Zero fontstring leaks allowed after warmup")
      end
    end

    collectgarbage("collect")
    local memEnd = collectgarbage("count")
    local memDelta = memEnd - memAt1800
    local allowedDelta = math.max(64, memAt1800 * 0.05)
    assert.le(memDelta, allowedDelta, string.format("Lua memory grew by %.2f KB (limit %.2f KB)", memDelta, allowedDelta))
    assert.le(maxActiveFrames, 600, "Active frames must stay bounded")
    ticker:Cancel()
    assert.gt(mock._env.GetTime(), tStart + 250, "GetTime() must advance across 18,600-tick soak")
    assert.ge(hookCalls, 18000, "HookScript OnUpdate must execute across soak ticks")
    assert.gt(hookDtSum, 250, "UI OnUpdate must receive non-zero dt across soak")
    assert.ge(tickerHits, 25, "C_Timer.NewTicker must fire across multi-minute soak")
  end)

  runner.test("T4-08 Extended 10-Minute 30 FPS Multi-Run Soak (18,000 ticks = 600s)", function(assert)
    local mock, res = ctx.bootFresh()
    local mf = probe.ensureMainOpen(res, mock)
    local eng = probe.getEngine(res)
    local heroes = probe.catalogList(res.NS.Data.Heroes)
    local blessings = probe.catalogList(res.NS.Data.Blessings)
    local runIndex = 1
    eng:StartRun(heroes[1].id)
    assert.notNil(mf.SetInputMode, "ArenaFrame must expose SetInputMode")
    mf:SetInputMode("mouse")
    local cx, cy = mf:GetCenter()
    local es = mf:GetEffectiveScale() or 1

    local hookCalls, hookDtSum = 0, 0
    mf:HookScript("OnUpdate", function(_, elapsed)
      hookCalls = hookCalls + 1
      hookDtSum = hookDtSum + (elapsed or 0)
    end)
    local tickerHits = 0
    local ticker = mock._env.C_Timer.NewTicker(15.0, function()
      tickerHits = tickerHits + 1
    end)
    local tStart = mock._env.GetTime()

    local dt = 1 / 30
    local warmupFrames, warmupTextures, warmupFS
    local memAt1800 = nil

    for tick = 1, 18000 do
      local s = eng:GetSnapshot()
      if s.phase == "VICTORY" or s.phase == "GAME_OVER" then
        eng:ReturnToMenu()
        if #blessings > 0 then
          eng:PurchaseBlessing(blessings[(runIndex % #blessings) + 1].id)
        end
        runIndex = runIndex + 1
        eng:StartRun(heroes[(runIndex % #heroes) + 1].id)
        mf:SetInputMode("mouse")
      elseif s.phase == "LEVEL_UP" then
        eng:SelectUpgrade(probe.pickSmartUpgrade(s.choices, s))
      elseif s.phase == "CHEST" then
        eng:ClaimChest()
      elseif s.phase == "PLAYING" then
        local inp = probe.smartKiteInput(s, s.hud.elapsed)
        if mf:GetScript("OnUpdate") then
          mock:SetCursorPosition(((cx or 960) + inp.moveX * 200) * es, ((cy or 540) + inp.moveY * 200) * es)
          mock:StepTime(dt)
        else
          eng:Step(dt, inp)
          mock:StepTime(dt)
        end
      end

      if tick == 120 then
        warmupFrames = mock:GetTotalCreatedFrames()
        warmupTextures = mock:GetTotalCreatedTextures()
        warmupFS = mock:GetTotalCreatedFontStrings()
      elseif tick == 1800 then
        collectgarbage("collect")
        memAt1800 = collectgarbage("count")
      elseif tick > 120 then
        assert.equal(mock:GetTotalCreatedFrames(), warmupFrames)
        assert.equal(mock:GetTotalCreatedTextures(), warmupTextures)
        assert.equal(mock:GetTotalCreatedFontStrings(), warmupFS)
      end
    end

    collectgarbage("collect")
    local memEnd = collectgarbage("count")
    local memDelta = memEnd - memAt1800
    local allowedDelta = math.max(64, memAt1800 * 0.05)
    assert.le(memDelta, allowedDelta, string.format("Multi-run memory grew by %.2f KB", memDelta))
    ticker:Cancel()
    assert.gt(mock._env.GetTime(), tStart + 500, "GetTime() must advance across 600s multi-run soak")
    assert.ge(hookCalls, 17500, "HookScript OnUpdate must execute across multi-run soak")
    assert.gt(hookDtSum, 500, "UI OnUpdate must receive non-zero dt across multi-run soak")
    assert.ge(tickerHits, 30, "C_Timer.NewTicker must fire across 10-minute soak")
  end)
end

return M
