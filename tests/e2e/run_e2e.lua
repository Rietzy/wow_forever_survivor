-- tests/e2e/run_e2e.lua
-- CLI E2E Test Runner & Opaque-Box Probe Utilities for WoWForeverSurvivor.
-- Strict Lua 5.1 compatible (PUC Lua 5.1 & LuaJIT 2.1).

local scriptPath = (arg and arg[0]) or "tests/e2e/run_e2e.lua"
local scriptDir = scriptPath:match("^(.*)[/\\][^/\\]+$") or "."
package.path = scriptDir .. "/?.lua;tests/e2e/?.lua;" .. package.path

local WowMock = require("wow_mock")
local TocLoader = require("toc_loader")

local function printUsage()
  print([[
Usage: lua tests/e2e/run_e2e.lua [options]
Options:
  --tier=1|2|3|4|all   Select tier(s) to run (comma-separated supported, default: all)
  --self-test          Run standalone WowMock + TocLoader self-tests (no AddOn needed)
  --dry-run            Load tier & theming modules and verify test counts without executing
  --theming-only       Run theming_audit.lua checks only
  --no-theming         Skip theming_audit.lua when running --tier=all
  --addon-dir=<path>   Path to WoWForeverSurvivor folder (default: WoWForeverSurvivor)
  --fail-fast          Stop immediately on first failing test
  --verbose, -v        Print passing tests in addition to failures
  --help, -h           Show this help and exit 0
]])
end

local function parseArgs(argv)
  local opts = {
    tier = "all",
    selfTest = false,
    dryRun = false,
    themingOnly = false,
    noTheming = false,
    addonDir = "WoWForeverSurvivor",
    failFast = false,
    verbose = false,
    help = false,
  }
  for i = 1, #(argv or {}) do
    local a = argv[i]
    if a == "--self-test" then
      opts.selfTest = true
    elseif a == "--dry-run" or a == "--list" then
      opts.dryRun = true
    elseif a == "--theming-only" then
      opts.themingOnly = true
    elseif a == "--no-theming" then
      opts.noTheming = true
    elseif a == "--fail-fast" then
      opts.failFast = true
    elseif a == "--verbose" or a == "-v" then
      opts.verbose = true
    elseif a == "--help" or a == "-h" then
      opts.help = true
    elseif a:sub(1, 7) == "--tier=" then
      opts.tier = a:sub(8)
    elseif a:sub(1, 12) == "--addon-dir=" then
      opts.addonDir = a:sub(13)
    else
      print("[WARN] Unknown option: " .. tostring(a))
    end
  end
  return opts
end

local function makeAssert()
  local A = {}
  function A.isTrue(v, msg)
    if v ~= true then
      error((msg or "Expected true") .. " (got " .. tostring(v) .. ")", 2)
    end
  end
  function A.isFalse(v, msg)
    if v ~= false then
      error((msg or "Expected false") .. " (got " .. tostring(v) .. ")", 2)
    end
  end
  function A.truthy(v, msg)
    if not v then
      error((msg or "Expected truthy") .. " (got " .. tostring(v) .. ")", 2)
    end
  end
  function A.falsy(v, msg)
    if v then
      error((msg or "Expected falsy") .. " (got " .. tostring(v) .. ")", 2)
    end
  end
  function A.equal(actual, expected, msg)
    if actual ~= expected then
      error(string.format("%s (expected %s, got %s)", msg or "Values not equal", tostring(expected), tostring(actual)), 2)
    end
  end
  function A.notEqual(actual, unexpected, msg)
    if actual == unexpected then
      error(string.format("%s (did not expect %s)", msg or "Values unexpectedly equal", tostring(unexpected)), 2)
    end
  end
  function A.notNil(v, msg)
    if v == nil then
      error(msg or "Expected non-nil value", 2)
    end
  end
  function A.isNil(v, msg)
    if v ~= nil then
      error((msg or "Expected nil") .. " (got " .. tostring(v) .. ")", 2)
    end
  end
  function A.near(actual, expected, tol, msg)
    tol = tol or 1e-4
    if type(actual) ~= "number" or type(expected) ~= "number" or math.abs(actual - expected) > tol then
      error(string.format("%s (expected %s +/- %s, got %s)", msg or "Numeric mismatch", tostring(expected), tostring(tol), tostring(actual)), 2)
    end
  end
  function A.match(str, pattern, msg)
    if type(str) ~= "string" or not str:match(pattern) then
      error(string.format("%s (pattern '%s' not matched in '%s')", msg or "Pattern mismatch", tostring(pattern), tostring(str)), 2)
    end
  end
  function A.gt(a, b, msg)
    if not (type(a) == "number" and type(b) == "number" and a > b) then
      error(string.format("%s (expected %s > %s)", msg or "Expected >", tostring(a), tostring(b)), 2)
    end
  end
  function A.ge(a, b, msg)
    if not (type(a) == "number" and type(b) == "number" and a >= b) then
      error(string.format("%s (expected %s >= %s)", msg or "Expected >=", tostring(a), tostring(b)), 2)
    end
  end
  function A.lt(a, b, msg)
    if not (type(a) == "number" and type(b) == "number" and a < b) then
      error(string.format("%s (expected %s < %s)", msg or "Expected <", tostring(a), tostring(b)), 2)
    end
  end
  function A.le(a, b, msg)
    if not (type(a) == "number" and type(b) == "number" and a <= b) then
      error(string.format("%s (expected %s <= %s)", msg or "Expected <=", tostring(a), tostring(b)), 2)
    end
  end
  function A.throws(fn, pattern, msg)
    local ok, err = pcall(fn)
    if ok then
      error((msg or "Expected function to throw error") .. " (succeeded)", 2)
    end
    if pattern and not tostring(err):match(pattern) then
      error(string.format("%s (error '%s' did not match '%s')", msg or "Unexpected error", tostring(err), tostring(pattern)), 2)
    end
  end
  return A
end

-- Opaque-Box Probe Utilities (aligned with PROJECT.md & TEST_INFRA.md)
local Probe = {}

function Probe.catalogList(tbl)
  local items = {}
  local seen = {}
  if type(tbl) ~= "table" then return items end
  for i = 1, #tbl do
    local v = tbl[i]
    if type(v) == "table" then
      items[#items + 1] = v
      seen[v] = true
    end
  end
  local keys = {}
  for k, v in pairs(tbl) do
    if type(v) == "table" and not seen[v] and type(k) == "string" then
      keys[#keys + 1] = k
    end
  end
  table.sort(keys)
  for i = 1, #keys do
    local k = keys[i]
    local entry = tbl[k]
    if entry.id == nil then
      -- Return shallow wrapper preserving id without mutating AddOn table
      local copy = {}
      for ek, ev in pairs(entry) do copy[ek] = ev end
      copy.id = k
      items[#items + 1] = copy
    else
      items[#items + 1] = entry
    end
  end
  return items
end

function Probe.findById(tbl, id)
  if type(tbl) ~= "table" or id == nil then return nil end
  if type(tbl[id]) == "table" then
    return tbl[id]
  end
  for i = 1, #tbl do
    if type(tbl[i]) == "table" and tbl[i].id == id then
      return tbl[i]
    end
  end
  for _, v in pairs(tbl) do
    if type(v) == "table" and v.id == id then
      return v
    end
  end
  return nil
end

function Probe.getEntities(poolEntry)
  if type(poolEntry) ~= "table" then return {} end
  if type(poolEntry.active) == "table" then return poolEntry.active end
  if type(poolEntry.items) == "table" then return poolEntry.items end
  return poolEntry
end

function Probe.countEntities(poolEntry)
  if type(poolEntry) == "number" then return poolEntry end
  if type(poolEntry) ~= "table" then return 0 end
  if type(poolEntry.count) == "number" then return poolEntry.count end
  if type(poolEntry.active) == "table" then return #poolEntry.active end
  if type(poolEntry.items) == "table" then return #poolEntry.items end
  return #poolEntry
end

function Probe.getEngine(loadResult)
  local NS = loadResult.NS
  if NS.Init and type(NS.Init.GetEngine) == "function" then
    local eng = NS.Init.GetEngine()
    if eng then return eng end
  end
  local db = NS.State and NS.State.DefaultDB and NS.State.DefaultDB() or {}
  return NS.Engine.New(db, 12345)
end

function Probe.getMainFrame(loadResult, mock)
  local NS = loadResult.NS
  if NS.Init and type(NS.Init.GetMainFrame) == "function" then
    local mf = NS.Init.GetMainFrame()
    if mf then return mf end
  end
  local named = mock:GetFrameByName("WoWForeverSurvivorArenaFrame")
    or mock:GetFrameByName("WoWForeverSurvivorFrame")
    or mock:GetFrameByName("WoWForeverSurvivorMainFrame")
  if named then return named end
  local frames = mock:GetAllFrames()
  for i = 1, #frames do
    if frames[i]._clipsChildren then
      return frames[i]
    end
  end
  for i = 1, #frames do
    if frames[i]:IsKeyboardEnabled() then
      return frames[i]
    end
  end
  return frames[1]
end

function Probe.ensureMainOpen(loadResult, mock)
  local mf = Probe.getMainFrame(loadResult, mock)
  if not mf or not mf:IsVisible() then
    pcall(function() mock:InvokeSlashCommand("/wfs") end)
    mf = Probe.getMainFrame(loadResult, mock)
  end
  if mf and not mf:IsVisible() then
    mf:Show()
  end
  return mf
end

function Probe.getVisibleButtons(mock)
  local out = {}
  local frames = mock:GetAllFrames()
  for i = 1, #frames do
    local f = frames[i]
    if f._objectType == "Button" and f:IsVisible() then
      out[#out + 1] = f
    end
  end
  return out
end

function Probe.findButtonByText(mock, pattern)
  local btns = Probe.getVisibleButtons(mock)
  for i = 1, #btns do
    local txt = btns[i].GetText and btns[i]:GetText()
    if type(txt) == "string" and txt:lower():match(pattern:lower()) then
      return btns[i]
    end
  end
  return nil
end

function Probe.collectFontStringTexts(mock, visibleOnly)
  local texts = {}
  local list = mock:GetAllFontStrings()
  for i = 1, #list do
    local fs = list[i]
    if (not visibleOnly) or fs:IsVisible() then
      local txt = fs:GetText()
      if type(txt) == "string" and txt ~= "" then
        texts[#texts + 1] = txt
      end
    end
  end
  return texts
end

function Probe.idleInput()
  return { moveX = 0, moveY = 0, mouseActive = false, targetX = 0, targetY = 0 }
end

local function computeKiteInput(snap, t, targetX, targetY, targetPull)
  local pools = snap.pools
  local enemies = Probe.getEntities(pools and pools.enemies)
  local projectiles = Probe.getEntities(pools and pools.projectiles)
  local pickups = Probe.getEntities(pools and pools.pickups)
  local player = snap.player
  local px = player and player.x or 0
  local py = player and player.y or 0
  local hp = player and player.hp or 100
  local maxHp = player and player.maxHp or 100
  local halfW = (snap.arena and snap.arena.width or 2400) * 0.5
  local halfH = (snap.arena and snap.arena.height or 2400) * 0.5

  local erx, ery = 0, 0
  local minEd2 = 1e12

  -- Smooth melee-contact enemy repulsion (70px across all enemies so weapons
  -- connect cleanly without pushing elites/bosses out of engagement range)
  for i = 1, #enemies do
    local e = enemies[i]
    local dx = px - (e.x or 0)
    local dy = py - (e.y or 0)
    local d2 = dx * dx + dy * dy
    if d2 < minEd2 then
      minEd2 = d2
    end
    if d2 < 4900 and d2 > 1e-6 then
      local d = math.sqrt(d2)
      local w = ((70 - d) / 70) * 2.2
      if d < 46 then
        w = w + ((46 - d) / 46) * 2.2
      end
      local inv = 1 / d
      erx = erx + dx * inv * w
      ery = ery + dy * inv * w
    end
  end

  -- Smooth enemy projectile avoidance within 80px
  for i = 1, #projectiles do
    local pr = projectiles[i]
    if pr.isEnemy then
      local dx = px - (pr.x or 0)
      local dy = py - (pr.y or 0)
      local d2 = dx * dx + dy * dy
      if d2 < 6400 and d2 > 1e-6 then
        local d = math.sqrt(d2)
        local w = ((80 - d) / 80) * 1.8
        local inv = 1 / d
        erx = erx + dx * inv * w
        ery = ery + dy * inv * w
      end
    end
  end

  -- Cap combined enemy+projectile repulsion so clustered mobs never overpower wall avoidance
  local eMag = math.sqrt(erx * erx + ery * ery)
  if eMag > 2.2 then
    local scale = 2.2 / eMag
    erx = erx * scale
    ery = ery * scale
  end
  local rx, ry = erx, ery

  -- Smooth arena boundary avoidance (>= 4.5 inside wallMargin) + gentle center bias
  local wallMargin = 350
  local limitX = math.max(100, halfW - wallMargin)
  local limitY = math.max(100, halfH - wallMargin)
  if px > limitX then
    rx = rx - ((px - limitX) / wallMargin) * 4.5
  elseif px < -limitX then
    rx = rx + ((-limitX - px) / wallMargin) * 4.5
  end
  if py > limitY then
    ry = ry - ((py - limitY) / wallMargin) * 4.5
  elseif py < -limitY then
    ry = ry + ((-limitY - py) / wallMargin) * 4.5
  end
  rx = rx - px * 0.0005
  ry = ry - py * 0.0005

  -- Continuous pickup scoring + optional engagement pull whenever outside melee danger (> 48px)
  if minEd2 > 2304 then
    local bestScore = 0
    local bestDx, bestDy, bestDist = 0, 0, 0
    for i = 1, #pickups do
      local p = pickups[i]
      local dx = (p.x or 0) - px
      local dy = (p.y or 0) - py
      local d2 = dx * dx + dy * dy
      if d2 > 4 and (p.kind == "chest" or d2 < 250000) then
        local val = p.value or 1
        if p.kind == "chest" then
          val = 250
        elseif p.kind == "magnet" then
          val = 120
        elseif p.kind == "heal" then
          val = (hp < maxHp * 0.85) and 90 or 0
        end
        if val > 0 then
          local d = math.sqrt(d2)
          local score = val / (d + 25)
          if score > bestScore then
            bestScore = score
            bestDx, bestDy, bestDist = dx, dy, d
          end
        end
      end
    end
    if bestDist > 1e-6 then
      local inv = 1 / bestDist
      rx = rx + bestDx * inv * 1.15
      ry = ry + bestDy * inv * 1.15
    end
    if targetPull and targetPull > 0 and targetX ~= nil and targetY ~= nil then
      local tdx = targetX - px
      local tdy = targetY - py
      local td2 = tdx * tdx + tdy * tdy
      if td2 > 1e-6 then
        local tinv = 1 / math.sqrt(td2)
        rx = rx + tdx * tinv * targetPull
        ry = ry + tdy * tinv * targetPull
      end
    end
  end

  local mag = math.sqrt(rx * rx + ry * ry)
  if mag < 1e-4 then
    local ang = (t or 0) * 1.1
    rx = math.cos(ang)
    ry = math.sin(ang)
  else
    rx = rx / mag
    ry = ry / mag
  end
  return { moveX = rx, moveY = ry, mouseActive = false, targetX = 0, targetY = 0 }
end

function Probe.smartKiteInput(snap, t)
  return computeKiteInput(snap, t, nil, nil, 0)
end

function Probe.pickSmartUpgrade(choices, snap)
  if type(choices) ~= "table" or #choices == 0 then return 1 end
  -- Prefer weapon or passive upgrades over generic fallback, and higher priority to weapons early
  for i = 1, #choices do
    local c = choices[i]
    if c.kind == "weapon" or c.kind == "evolution" then
      return i
    end
  end
  for i = 1, #choices do
    local c = choices[i]
    if c.kind == "passive" then
      return i
    end
  end
  return 1
end

function Probe.seekChestOrKiteInput(snap, t)
  local pools = snap.pools
  local pickups = Probe.getEntities(pools and pools.pickups)
  local px = snap.player and snap.player.x or 0
  local py = snap.player and snap.player.y or 0
  local bestChest = nil
  local bestD2 = 1e12
  for i = 1, #pickups do
    local p = pickups[i]
    if p.kind == "chest" then
      local dx = (p.x or 0) - px
      local dy = (p.y or 0) - py
      local d2 = dx * dx + dy * dy
      if d2 < bestD2 then
        bestD2 = d2
        bestChest = p
      end
    end
  end
  if bestChest then
    local enemies = Probe.getEntities(pools and pools.enemies)
    local projectiles = Probe.getEntities(pools and pools.projectiles)
    local danger = false
    local erx, ery = 0, 0
    for i = 1, #enemies do
      local e = enemies[i]
      local dx = px - (e.x or 0)
      local dy = py - (e.y or 0)
      local d2 = dx * dx + dy * dy
      if d2 < 4225 then
        danger = true
        break
      elseif d2 < 9025 and d2 > 1e-6 then
        local d = math.sqrt(d2)
        local w = ((95 - d) / 95) * 1.1
        local inv = 1 / d
        erx = erx + dx * inv * w
        ery = ery + dy * inv * w
      end
    end
    if not danger then
      for i = 1, #projectiles do
        local pr = projectiles[i]
        if pr.isEnemy then
          local dx = px - (pr.x or 0)
          local dy = py - (pr.y or 0)
          if (dx * dx + dy * dy) < 3600 then
            danger = true
            break
          end
        end
      end
    end
    if not danger then
      local eMag = math.sqrt(erx * erx + ery * ery)
      if eMag > 1.4 then
        local scale = 1.4 / eMag
        erx = erx * scale
        ery = ery * scale
      end
      local rx, ry = erx, ery
      local halfW = (snap.arena and snap.arena.width or 2400) * 0.5
      local halfH = (snap.arena and snap.arena.height or 2400) * 0.5
      local wallMargin = 350
      local limitX = math.max(100, halfW - wallMargin)
      local limitY = math.max(100, halfH - wallMargin)
      if px > limitX then
        rx = rx - ((px - limitX) / wallMargin) * 3.5
      elseif px < -limitX then
        rx = rx + ((-limitX - px) / wallMargin) * 3.5
      end
      if py > limitY then
        ry = ry - ((py - limitY) / wallMargin) * 3.5
      elseif py < -limitY then
        ry = ry + ((-limitY - py) / wallMargin) * 3.5
      end

      local dx = (bestChest.x or 0) - px
      local dy = (bestChest.y or 0) - py
      local d = math.sqrt(dx * dx + dy * dy)
      if d > 1e-6 then
        local inv = 1 / d
        rx = rx + dx * inv * 2.2
        ry = ry + dy * inv * 2.2
        local mag = math.sqrt(rx * rx + ry * ry)
        if mag > 1e-6 then
          return { moveX = rx / mag, moveY = ry / mag, mouseActive = false, targetX = 0, targetY = 0 }
        end
      end
    end
    return computeKiteInput(snap, t, nil, nil, 0)
  end

  -- No chest on the ground yet: stay engaged within ~115px of nearest elite/boss so weapons reach it
  local enemies = Probe.getEntities(pools and pools.enemies)
  local bestElite = nil
  local bestED2 = 1e12
  for i = 1, #enemies do
    local e = enemies[i]
    if e.isElite or e.isBoss then
      local dx = (e.x or 0) - px
      local dy = (e.y or 0) - py
      local d2 = dx * dx + dy * dy
      if d2 < bestED2 then
        bestED2 = d2
        bestElite = e
      end
    end
  end
  if bestElite and bestED2 > 13225 then
    return computeKiteInput(snap, t, bestElite.x or 0, bestElite.y or 0, 1.45)
  end
  return computeKiteInput(snap, t, nil, nil, 0)
end

function Probe.openReadme(addonDir)
  local normDir = TocLoader.NormalizePath(addonDir or "WoWForeverSurvivor"):gsub("/+$", "")
  local parentDir = normDir:match("^(.*)/[^/]+$")
  local candidates = {}
  if parentDir and parentDir ~= "" then
    candidates[#candidates + 1] = parentDir .. "/README.md"
  end
  candidates[#candidates + 1] = normDir .. "/../README.md"
  candidates[#candidates + 1] = "README.md"
  for i = 1, #candidates do
    local fh = io.open(candidates[i], "rb")
    if fh then
      return fh, candidates
    end
  end
  return nil, candidates
end

local function createRunner(opts)
  local assertLib = makeAssert()
  local totalPassed = 0
  local totalFailed = 0
  local totalTests = 0
  local abortNow = false

  local function runTierModule(modName)
    if abortNow then return true end
    local okLoad, modOrErr = pcall(require, modName)
    if not okLoad then
      print(string.format("[FAIL] Failed to load %s: %s", modName, tostring(modOrErr)))
      totalTests = totalTests + 1
      totalFailed = totalFailed + 1
      return false
    end
    local mod = modOrErr
    local tierPassed, tierFailed, tierStart = 0, 0, os.clock()
    print(string.format("\n=== %s ===", tostring(mod.name or modName)))

    local runner = {}
    function runner.test(testName, fn)
      if abortNow then return end
      totalTests = totalTests + 1
      local t0 = os.clock()
      local ok, err = xpcall(function()
        fn(assertLib)
      end, debug.traceback)
      local dt = os.clock() - t0
      if ok then
        totalPassed = totalPassed + 1
        tierPassed = tierPassed + 1
        if opts.verbose then
          print(string.format("  [PASS] %s (%.3fs)", testName, dt))
        end
      else
        totalFailed = totalFailed + 1
        tierFailed = tierFailed + 1
        print(string.format("  [FAIL] %s (%.3fs)\n    %s", testName, dt, tostring(err)))
        if opts.failFast then
          abortNow = true
        end
      end
    end

    local ctx = {
      addonDir = opts.addonDir,
      tocPath = TocLoader.NormalizePath(opts.addonDir .. "/WoWForeverSurvivor.toc"),
      WowMock = WowMock,
      TocLoader = TocLoader,
      probe = Probe,
      opts = opts,
    }

    function ctx.bootFresh(bootOpts)
      bootOpts = bootOpts or {}
      local mock = WowMock.New(bootOpts.mockOpts)
      if bootOpts.savedDB then
        rawset(mock._env, "WoWForeverSurvivorDB", bootOpts.savedDB)
      end
      local res = TocLoader.Load(ctx.tocPath, mock, {
        addonName = bootOpts.addonName,
        fireEvents = (bootOpts.fireEvents ~= false),
      })
      if not res.ok then
        error("bootFresh failed: " .. tostring(res.message), 2)
      end
      return mock, res
    end

    local okSuite, suiteErr = xpcall(function()
      mod.run(runner, ctx)
    end, debug.traceback)

    if not okSuite then
      totalTests = totalTests + 1
      totalFailed = totalFailed + 1
      tierFailed = tierFailed + 1
      print(string.format("  [FAIL] Suite %s aborted with error:\n    %s", modName, tostring(suiteErr)))
    end

    local elapsed = os.clock() - tierStart
    print(string.format("%s: %d passed, %d failed (%.2fs)", tostring(mod.name or modName), tierPassed, tierFailed, elapsed))
    return tierFailed == 0
  end

  return {
    runTierModule = runTierModule,
    summary = function()
      print(string.format("\nSUMMARY: %d/%d passed, %d failed", totalPassed, totalTests, totalFailed))
      return totalFailed == 0 and totalTests > 0
    end,
  }
end

local function main()
  local opts = parseArgs(arg)
  if opts.help then
    printUsage()
    os.exit(0)
  end

  if opts.selfTest then
    local okMock, repMock = WowMock.SelfTest()
    if opts.verbose or not okMock then
      print(repMock)
    else
      print(repMock:match("([^\n]+)$") or repMock)
    end
    local okToc, repToc = TocLoader.SelfTest()
    if opts.verbose or not okToc then
      print(repToc)
    else
      print(repToc:match("([^\n]+)$") or repToc)
    end
    local ok = okMock and okToc
    print(string.format("SELF-TEST RESULT: %s", ok and "PASS" or "FAIL"))
    os.exit(ok and 0 or 1)
  end

  if opts.dryRun then
    local mods = {
      { key = "tier1", mod = "tier1_features" },
      { key = "tier2", mod = "tier2_boundaries" },
      { key = "tier3", mod = "tier3_combinations" },
      { key = "tier4", mod = "tier4_scenarios_soak" },
      { key = "theming", mod = "theming_audit" },
    }
    local counts = {}
    local coreTotal = 0
    local total = 0
    for i = 1, #mods do
      local entry = mods[i]
      local okLoad, modObj = pcall(require, entry.mod)
      if not okLoad or type(modObj) ~= "table" or type(modObj.run) ~= "function" then
        print(string.format("[FAIL] Could not load %s: %s", entry.mod, tostring(modObj)))
        os.exit(1)
      end
      local names = {}
      local dryRunner = {
        test = function(testName, fn)
          if type(fn) ~= "function" then
            error("Test '" .. tostring(testName) .. "' missing function", 2)
          end
          names[#names + 1] = testName
        end,
      }
      local dryCtx = {
        addonDir = opts.addonDir,
        tocPath = TocLoader.NormalizePath(opts.addonDir .. "/WoWForeverSurvivor.toc"),
        WowMock = WowMock,
        TocLoader = TocLoader,
        probe = Probe,
        opts = opts,
      }
      modObj.run(dryRunner, dryCtx)
      counts[entry.key] = #names
      total = total + #names
      if entry.key ~= "theming" then
        coreTotal = coreTotal + #names
      end
      print(string.format("  [OK] %-22s -> %d tests (%s)", entry.mod, #names, tostring(modObj.name or "")))
      if opts.verbose then
        for j = 1, #names do
          print("    - " .. names[j])
        end
      end
    end
    print(string.format("DRY-RUN TOTAL: %d core + %d theming = %d checks", coreTotal, counts.theming or 0, total))
    os.exit(0)
  end

  local tocPath = TocLoader.NormalizePath(opts.addonDir .. "/WoWForeverSurvivor.toc")
  local f = io.open(tocPath, "rb")
  if not f then
    print(string.format("[FAIL] Missing AddOn manifest: %s (run --self-test to verify harness standalone)", tocPath))
    os.exit(1)
  end
  f:close()

  local runner = createRunner(opts)

  if opts.themingOnly then
    runner.runTierModule("theming_audit")
    os.exit(runner.summary() and 0 or 1)
  end

  local tiersToRun = {}
  if opts.tier == "all" then
    tiersToRun = { "1", "2", "3", "4" }
  else
    for part in opts.tier:gmatch("[^,]+") do
      tiersToRun[#tiersToRun + 1] = part
    end
  end

  local tierModules = {
    ["1"] = "tier1_features",
    ["2"] = "tier2_boundaries",
    ["3"] = "tier3_combinations",
    ["4"] = "tier4_scenarios_soak",
  }

  for i = 1, #tiersToRun do
    local modName = tierModules[tiersToRun[i]]
    if not modName then
      print("[FAIL] Unknown tier selector: " .. tostring(tiersToRun[i]))
      os.exit(1)
    end
    runner.runTierModule(modName)
  end

  if opts.tier == "all" and not opts.noTheming then
    runner.runTierModule("theming_audit")
  end

  local allOk = runner.summary()
  os.exit(allOk and 0 or 1)
end

main()
