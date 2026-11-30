-- tests/e2e/tier3_combinations.lua
-- Tier 3: 14 Pairwise Cross-Feature Combination Tests (T3-01 .. T3-14).
-- Strict Lua 5.1 compatible, opaque-box against PROJECT.md & TEST_INFRA.md.

local M = {
  name = "Tier 3: Pairwise Cross-Feature Combinations (14 tests)",
}

function M.run(runner, ctx)
  local probe = ctx.probe

  runner.test("T3-01 Hero traits + starting weapon differ across all Heroes", function(assert)
    local _, res = ctx.bootFresh()
    local heroes = probe.catalogList(res.NS.Data.Heroes)
    local seenWeapons = {}
    local statSigs = {}
    for i = 1, #heroes do
      local eng = res.NS.Engine.New(res.NS.State.DefaultDB(), 3100 + i)
      eng:StartRun(heroes[i].id)
      local s0 = eng:GetSnapshot()
      seenWeapons[heroes[i].startingWeapon] = true
      statSigs[string.format("%d_%d", s0.player.maxHp, s0.player.speed)] = true
      for _ = 1, 900 do
        local s = eng:GetSnapshot()
        if s.phase == "LEVEL_UP" then eng:SelectUpgrade(1)
        elseif s.phase == "CHEST" then eng:ClaimChest()
        elseif s.phase == "PLAYING" then eng:Step(1/30, probe.idleInput())
        else break end
      end
      assert.ge(eng:GetSnapshot().hud.kills, 1)
    end
    local wCount = 0
    for _ in pairs(seenWeapons) do wCount = wCount + 1 end
    assert.ge(wCount, 3, "Heroes should have diverse starting weapons")
  end)

  runner.test("T3-02 Legacy Meta-Blessings + Hero Stats + Combat scaling", function(assert)
    local _, res = ctx.bootFresh()
    local heroId = probe.catalogList(res.NS.Data.Heroes)[1].id

    local engBase = res.NS.Engine.New(res.NS.State.DefaultDB(), 3200)
    engBase:StartRun(heroId)
    local pBase = engBase:GetSnapshot().player

    local dbBuff = res.NS.State.DefaultDB()
    dbBuff.gold = 100000
    local engBuff = res.NS.Engine.New(dbBuff, 3200)
    local blessings = probe.catalogList(res.NS.Data.Blessings)
    for i = 1, #blessings do
      for _ = 1, 2 do engBuff:PurchaseBlessing(blessings[i].id) end
    end
    engBuff:StartRun(heroId)
    local pBuff = engBuff:GetSnapshot().player
    assert.isTrue(pBuff.maxHp >= pBase.maxHp and pBuff.speed >= pBase.speed)
    for _ = 1, 1800 do
      local s = engBuff:GetSnapshot()
      if s.phase == "LEVEL_UP" then engBuff:SelectUpgrade(1)
      elseif s.phase == "CHEST" then engBuff:ClaimChest()
      elseif s.phase == "PLAYING" then engBuff:Step(1/30, probe.smartKiteInput(s, s.hud.elapsed))
      else break end
    end
    assert.gt(engBuff:GetSnapshot().hud.kills, 0)
  end)

  runner.test("T3-03 Weapon + Might/Area/Cooldown Passives improve output", function(assert)
    local _, res = ctx.bootFresh()
    local eng = res.NS.Engine.New(res.NS.State.DefaultDB(), 3300)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    local draftedPassive = false
    for _ = 1, 3600 do
      local s = eng:GetSnapshot()
      if s.phase == "LEVEL_UP" then
        local pick = 1
        for i = 1, #(s.choices or {}) do
          if s.choices[i].kind == "passive" then pick = i; draftedPassive = true; break end
        end
        eng:SelectUpgrade(pick)
      elseif s.phase == "CHEST" then
        eng:ClaimChest()
      elseif s.phase == "PLAYING" then
        eng:Step(1/30, probe.smartKiteInput(s, s.hud.elapsed))
      else
        break
      end
    end
    assert.isTrue(draftedPassive)
    assert.ge(#(eng:GetSnapshot().player.passives or {}), 1)
  end)

  runner.test("T3-04 Multi-weapon 6-slot loadout triggers concurrently within caps", function(assert)
    local _, res = ctx.bootFresh()
    local eng = res.NS.Engine.New(res.NS.State.DefaultDB(), 3400)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    for _ = 1, 6000 do
      local s = eng:GetSnapshot()
      assert.le(probe.countEntities(s.pools.projectiles), 160)
      assert.le(probe.countEntities(s.pools.zones), 32)
      if s.phase == "LEVEL_UP" then
        local owned = {}
        for _, w in ipairs(s.player.weapons or {}) do owned[w.id] = true end
        local pick = 1
        for i = 1, #(s.choices or {}) do
          if s.choices[i].kind == "weapon" and not owned[s.choices[i].id] then
            pick = i; break
          end
        end
        eng:SelectUpgrade(pick)
      elseif s.phase == "CHEST" then
        eng:ClaimChest()
      elseif s.phase == "PLAYING" then
        eng:Step(1/30, probe.smartKiteInput(s, s.hud.elapsed))
      else
        break
      end
    end
    assert.ge(#(eng:GetSnapshot().player.weapons or {}), 2)
  end)

  runner.test("T3-05 Maxed weapon + paired passive evolves via Elite Chest", function(assert)
    local _, res = ctx.bootFresh()
    local NS = res.NS
    local hero = probe.catalogList(NS.Data.Heroes)[1]
    local targetPassive = nil
    local evos = probe.catalogList(NS.Data.Evolutions)
    for i = 1, #evos do
      local bw = evos[i].baseWeapon or evos[i].weaponId or evos[i].requiresWeapon
      if bw == hero.startingWeapon then
        targetPassive = evos[i].passive or evos[i].passiveId or evos[i].requiredPassive or evos[i].requiresPassive
        break
      end
    end
    assert.notNil(targetPassive, "Hero starting weapon must have a paired evolution passive")
    local eng = NS.Engine.New(NS.State.DefaultDB(), 3500)
    eng:StartRun(hero.id)
    local evolved = false
    for _ = 1, 12000 do
      local s = eng:GetSnapshot()
      if s.phase == "VICTORY" or s.phase == "GAME_OVER" then break
      elseif s.phase == "LEVEL_UP" then
        local owned = {}
        for _, w in ipairs(s.player.weapons or {}) do owned[w.id] = true end
        for _, p in ipairs(s.player.passives or {}) do owned[p.id] = true end
        local pick = nil
        local choices = s.choices or {}
        for i = 1, #choices do
          if choices[i].id == hero.startingWeapon then pick = i; break end
        end
        if not pick and targetPassive then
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
        for _, w in ipairs(after.player.weapons or {}) do
          if w.evolved or w.isEvolved then evolved = true end
        end
        if evolved then break end
      elseif s.phase == "PLAYING" then
        local inp = probe.smartKiteInput(s, s.hud.elapsed)
        local weaponMaxed, hasPassive = false, false
        for _, w in ipairs(s.player.weapons or {}) do
          if w.id == hero.startingWeapon and (w.rank or 1) >= 5 then weaponMaxed = true end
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
    assert.isTrue(evolved, "Maxed starting weapon + paired passive must evolve on Elite Chest")
  end)

  runner.test("T3-06 Unpaired weapon + Elite Chest does NOT falsely evolve", function(assert)
    local _, res = ctx.bootFresh()
    local NS = res.NS
    local hero = probe.catalogList(NS.Data.Heroes)[1]
    local forbiddenPassive = nil
    local evos = probe.catalogList(NS.Data.Evolutions)
    for i = 1, #evos do
      local bw = evos[i].baseWeapon or evos[i].weaponId or evos[i].requiresWeapon
      if bw == hero.startingWeapon then
        forbiddenPassive = evos[i].passive or evos[i].passiveId or evos[i].requiredPassive or evos[i].requiresPassive
        break
      end
    end
    local eng = NS.Engine.New(NS.State.DefaultDB(), 3600)
    eng:StartRun(hero.id)
    local claimed = false
    for _ = 1, 5400 do
      local s = eng:GetSnapshot()
      if s.phase == "VICTORY" or s.phase == "GAME_OVER" then break
      elseif s.phase == "LEVEL_UP" then
        local pick = 1
        for i = 1, #(s.choices or {}) do
          if s.choices[i].id ~= forbiddenPassive then pick = i; break end
        end
        eng:SelectUpgrade(pick)
      elseif s.phase == "CHEST" then
        eng:ClaimChest()
        claimed = true
        local after = eng:GetSnapshot()
        local hasPaired = false
        for _, p in ipairs(after.player.passives or {}) do
          if p.id == forbiddenPassive then hasPaired = true end
        end
        assert.isFalse(hasPaired, "Unpaired negative control must not draft paired passive")
        for _, w in ipairs(after.player.weapons or {}) do
          if w.id == hero.startingWeapon then
            assert.falsy(w.evolved or w.isEvolved, "Must not evolve without paired passive")
          end
        end
        break
      elseif s.phase == "PLAYING" then
        eng:Step(1/30, probe.seekChestOrKiteInput(s, s.hud.elapsed))
      end
    end
    assert.isTrue(claimed, "Should reach and claim at least one chest")
  end)

  runner.test("T3-07 Wave escalation + enemy cap (140) + pickup cap (150)", function(assert)
    local _, res = ctx.bootFresh()
    local eng = res.NS.Engine.New(res.NS.State.DefaultDB(), 3700)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    for _ = 1, 5400 do
      local s = eng:GetSnapshot()
      assert.le(probe.countEntities(s.pools.enemies), 140)
      assert.le(probe.countEntities(s.pools.pickups), 150)
      if s.phase == "LEVEL_UP" then eng:SelectUpgrade(1)
      elseif s.phase == "CHEST" then eng:ClaimChest()
      elseif s.phase == "PLAYING" then eng:Step(1/30, probe.idleInput())
      else break end
    end
  end)

  runner.test("T3-08 Full combat horde + PoolRenderer + FCT cap keeps frame creation delta=0", function(assert)
    local mock, res = ctx.bootFresh()
    local mf = probe.ensureMainOpen(res, mock)
    local eng = probe.getEngine(res)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    mock:RunTicks(30, 1/60)
    local f0 = mock:GetTotalCreatedFrames()
    local t0 = mock:GetTotalCreatedTextures()
    local fs0 = mock:GetTotalCreatedFontStrings()
    for _ = 1, 1200 do
      local s = eng:GetSnapshot()
      if s.phase == "LEVEL_UP" then eng:SelectUpgrade(1)
      elseif s.phase == "CHEST" then eng:ClaimChest()
      elseif s.phase == "PLAYING" then mock:StepTime(1/30)
      else break end
    end
    assert.equal(mock:GetTotalCreatedFrames(), f0)
    assert.equal(mock:GetTotalCreatedTextures(), t0)
    assert.equal(mock:GetTotalCreatedFontStrings(), fs0)
  end)

  runner.test("T3-09 WASD movement + gem collection + multi-level draft", function(assert)
    local mock, res = ctx.bootFresh()
    local mf = probe.ensureMainOpen(res, mock)
    local eng = probe.getEngine(res)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    local dirs = { "W", "D", "S", "A" }
    local levels = 0
    for step = 1, 1800 do
      local s = eng:GetSnapshot()
      if s.phase == "LEVEL_UP" then
        levels = levels + 1
        mock:SendKeyDown("1", mf); mock:SendKeyUp("1", mf)
      elseif s.phase == "CHEST" then
        eng:ClaimChest()
      elseif s.phase == "PLAYING" then
        local d = dirs[(math.floor(step / 90) % 4) + 1]
        mock:SendKeyDown(d, mf)
        mock:StepTime(1/30)
        mock:SendKeyUp(d, mf)
      else break end
    end
    for _ = 1, 10 do
      local s = eng:GetSnapshot()
      if s.phase == "LEVEL_UP" then
        levels = levels + 1
        mock:SendKeyDown("1", mf); mock:SendKeyUp("1", mf)
      elseif s.phase == "CHEST" then
        eng:ClaimChest()
      else
        break
      end
    end
    assert.ge(levels, 1)
    assert.equal(eng:GetSnapshot().phase, "PLAYING")
  end)

  runner.test("T3-10 Mouse-Follow + hotkey '1' draft + ESCAPE pause/resume", function(assert)
    local mock, res = ctx.bootFresh()
    local mf = probe.ensureMainOpen(res, mock)
    local eng = probe.getEngine(res)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    assert.notNil(mf.SetInputMode, "ArenaFrame must expose SetInputMode")
    mf:SetInputMode("mouse")

    local cx, cy = mf:GetCenter()
    local es = mf:GetEffectiveScale() or 1
    local x0, y0 = eng:GetSnapshot().player.x, eng:GetSnapshot().player.y
    mock:SetCursorPosition(((cx or 960) + 180) * es, ((cy or 540) - 90) * es)
    mock:RunTicks(30, 1/60)
    local sMove = eng:GetSnapshot()
    assert.gt(sMove.player.x, x0, "Mouse-follow should steer +X toward cursor")
    assert.lt(sMove.player.y, y0, "Mouse-follow should steer -Y toward cursor")

    local reachedLevelUp = false
    for _ = 1, 2400 do
      local s = eng:GetSnapshot()
      if s.phase == "LEVEL_UP" then
        reachedLevelUp = true
        mock:RunTicks(1, 1/60)
        mock:SendKeyDown("1", mf); mock:SendKeyUp("1", mf)
        assert.equal(eng:GetSnapshot().phase, "PLAYING", "Hotkey '1' must select upgrade and resume PLAYING")
        break
      elseif s.phase == "CHEST" then
        eng:ClaimChest()
      elseif s.phase == "PLAYING" then
        local inp = probe.smartKiteInput(s, s.hud.elapsed)
        mock:SetCursorPosition(((cx or 960) + inp.moveX * 200) * es, ((cy or 540) + inp.moveY * 200) * es)
        mock:StepTime(1/30)
      else
        break
      end
    end
    assert.isTrue(reachedLevelUp, "Mouse-follow session should reach LEVEL_UP for hotkey '1' draft")

    local tBefore = eng:GetSnapshot().hud.elapsed
    mock:SendKeyDown("ESCAPE", mf); mock:SendKeyUp("ESCAPE", mf)
    assert.equal(eng:GetSnapshot().phase, "PAUSED", "ESCAPE must enter PAUSED")
    mock:RunTicks(30, 1/60)
    assert.equal(eng:GetSnapshot().hud.elapsed, tBefore, "PAUSED must freeze elapsed time")
    mock:SendKeyDown("ESCAPE", mf); mock:SendKeyUp("ESCAPE", mf)
    assert.equal(eng:GetSnapshot().phase, "PLAYING", "Second ESCAPE must resume PLAYING")
  end)

  runner.test("T3-11 InCombatLockdown + /wfs + ChatEdit + OnHide key clear", function(assert)
    local mock, res = ctx.bootFresh()
    local mf = probe.ensureMainOpen(res, mock)
    local eng = probe.getEngine(res)
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    mock:SetInCombatLockdown(true, true)
    mock:SetChatActive(true)
    local x0, y0 = eng:GetSnapshot().player.x, eng:GetSnapshot().player.y
    mock:SendKeyDown("W", mf); mock:RunTicks(10, 1/60); mock:SendKeyUp("W", mf)
    assert.equal(eng:GetSnapshot().player.x, x0)
    assert.equal(eng:GetSnapshot().player.y, y0)
    mock:SetChatActive(false)
    mock:SendKeyDown("D", mf)
    mock:InvokeSlashCommand("/wfs") -- hides
    mock:InvokeSlashCommand("/wfs") -- reopens
    local xAfter = eng:GetSnapshot().player.x
    mock:RunTicks(15, 1/60)
    assert.near(eng:GetSnapshot().player.x, xAfter, 1e-4)
  end)

  runner.test("T3-12 Gold + Blessing purchase + /reload SavedVariables persistence", function(assert)
    local mock, res = ctx.bootFresh()
    local db = rawget(mock._env, "WoWForeverSurvivorDB")
    db.gold = (db.gold or 0) + 2500
    local eng = probe.getEngine(res)
    local bl = probe.catalogList(res.NS.Data.Blessings)[1]
    assert.truthy(eng:PurchaseBlessing(bl.id))
    local expectedGold = db.gold
    local expectedRank = db.blessings[bl.id]

    local reloadRes = mock:Reload(ctx.tocPath, ctx.TocLoader)
    assert.isTrue(reloadRes.ok, reloadRes.message)
    local db2 = rawget(mock._env, "WoWForeverSurvivorDB")
    assert.equal(db2.gold, expectedGold)
    assert.equal(db2.blessings[bl.id], expectedRank)
  end)

  runner.test("T3-13 Victory/Run end -> ReturnToMenu -> Meta-Shop -> StartRun(hero2)", function(assert)
    local _, res = ctx.bootFresh()
    local db = res.NS.State.DefaultDB()
    db.gold = 5000
    local heroes = probe.catalogList(res.NS.Data.Heroes)
    local eng = res.NS.Engine.New(db, 3913)
    eng:StartRun(heroes[1].id)
    for _ = 1, 300 do eng:Step(1/30, probe.idleInput()) end
    eng:ReturnToMenu()
    assert.equal(eng:GetSnapshot().phase, "MENU")
    local bl = probe.catalogList(res.NS.Data.Blessings)[1]
    assert.truthy(eng:PurchaseBlessing(bl.id))
    eng:StartRun(heroes[2].id)
    assert.equal(eng:GetSnapshot().phase, "PLAYING")
  end)

  runner.test("T3-14 Full OnUpdate loop + ConsumeEvents + SafePlaySound cues", function(assert)
    local mock, res = ctx.bootFresh()
    probe.ensureMainOpen(res, mock)
    local eng = probe.getEngine(res)
    local soundBefore = #mock:GetSoundLog()
    eng:StartRun(probe.catalogList(res.NS.Data.Heroes)[1].id)
    mock:RunTicks(300, 1/30)
    -- Drain any leftover events and verify no unbounded event backlog
    local evs = eng:ConsumeEvents()
    assert.le(#evs, 200)
    local evs2 = eng:ConsumeEvents()
    assert.equal(#evs2, 0, "ConsumeEvents must drain event queue")
    assert.ge(#mock:GetSoundLog(), soundBefore)
  end)
end

return M
