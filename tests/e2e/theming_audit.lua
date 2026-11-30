-- tests/e2e/theming_audit.lua
-- Automated Warcraft / WoW Forever Theming & Zero-Placeholder Audit (AUDIT-01 .. AUDIT-06).
-- Strict Lua 5.1 compatible.

local M = {
  name = "Theming Audit: Warcraft / WoW Forever & Zero Placeholders (6 checks)",
}

local FORBIDDEN_PATTERNS = {
  "%f[%a]todo%f[%A]",
  "%f[%a]tbd%f[%A]",
  "%f[%a]fixme%f[%A]",
  "%f[%a]xxx%f[%A]",
  "placeholder",
  "%f[%a]lorem%f[%A]",
  "%f[%a]ipsum%f[%A]",
  "test hero",
  "test weapon",
  "test enemy",
  "%f[%a]dummy%f[%A]",
  "%f[%a]sample%f[%A]",
  "%f[%a]stub%f[%A]",
  "%f[%a]nyi%f[%A]",
  "coming soon",
  "{{",
  "}}",
  "%[tbd%]",
}

local GENERIC_ENUM_PATTERNS = {
  "^hero[%s_%-]*%d+$",
  "^weapon[%s_%-]*%d+$",
  "^enemy[%s_%-]*%d+$",
  "^passive[%s_%-]*%d+$",
  "^boss[%s_%-]*%d+$",
}

local function checkStringClean(s, path, findings)
  local lower = s:lower()
  for i = 1, #FORBIDDEN_PATTERNS do
    -- Lua 5.1 safe word-check fallback if %f fails or use plain/word checks
    local pat = FORBIDDEN_PATTERNS[i]
    if not pat:find("%%f") then
      if lower:find(pat) then
        findings[#findings + 1] = string.format("%s matched forbidden pattern '%s': %s", path, pat, s)
      end
    end
  end
  -- Explicit whole-word checks without relying on %f
  for word in lower:gmatch("[%a]+") do
    if word == "todo" or word == "tbd" or word == "fixme" or word == "xxx"
      or word == "dummy" or word == "sample" or word == "stub" or word == "nyi"
      or word == "lorem" or word == "ipsum" then
      findings[#findings + 1] = string.format("%s matched forbidden word '%s': %s", path, word, s)
    end
  end
  for i = 1, #GENERIC_ENUM_PATTERNS do
    if lower:match(GENERIC_ENUM_PATTERNS[i]) then
      findings[#findings + 1] = string.format("%s matched generic placeholder name: %s", path, s)
    end
  end
end

local function collectAllStrings(tbl, prefix, out, seen)
  seen = seen or {}
  if type(tbl) ~= "table" or seen[tbl] then return end
  seen[tbl] = true
  for k, v in pairs(tbl) do
    local p = prefix .. "." .. tostring(k)
    if type(v) == "string" then
      out[#out + 1] = { path = p, val = v }
    elseif type(v) == "table" then
      collectAllStrings(v, p, out, seen)
    end
  end
end

function M.run(runner, ctx)
  local probe = ctx.probe

  runner.test("AUDIT-01 Zero placeholder tokens in NS.Data and live UI strings", function(assert)
    local mock, res = ctx.bootFresh()
    probe.ensureMainOpen(res, mock)
    mock:RunTicks(2, 1/60)

    local strings = {}
    collectAllStrings(res.NS.Data, "NS.Data", strings)
    local uiTexts = probe.collectFontStringTexts(mock, false)
    for i = 1, #uiTexts do
      strings[#strings + 1] = { path = "UI.FontString[" .. i .. "]", val = uiTexts[i] }
    end

    local findings = {}
    for i = 1, #strings do
      checkStringClean(strings[i].val, strings[i].path, findings)
    end
    assert.equal(#findings, 0, "Placeholder findings:\n" .. table.concat(findings, "\n"))
  end)

  runner.test("AUDIT-02 Completeness & uniqueness across Heroes, Blessings, Weapons, Evolutions, Passives, Enemies, Pickups", function(assert)
    local _, res = ctx.bootFresh()
    local catalogs = {
      { name = "Heroes", tbl = res.NS.Data.Heroes, needDesc = true },
      { name = "Blessings", tbl = res.NS.Data.Blessings, needDesc = true },
      { name = "Weapons", tbl = res.NS.Data.Weapons, needDesc = true },
      { name = "Evolutions", tbl = res.NS.Data.Evolutions, needDesc = true },
      { name = "Passives", tbl = res.NS.Data.Passives, needDesc = true },
      { name = "Enemies", tbl = res.NS.Data.Enemies, needDesc = false },
      { name = "Pickups", tbl = res.NS.Data.Pickups, needDesc = false },
    }
    for ci = 1, #catalogs do
      local cat = catalogs[ci]
      local list = probe.catalogList(cat.tbl)
      assert.ge(#list, 1, cat.name .. " must be non-empty")
      local seenId, seenName = {}, {}
      for i = 1, #list do
        local item = list[i]
        assert.equal(type(item.id), "string", cat.name .. " item missing id")
        assert.isNil(seenId[item.id], "Duplicate id in " .. cat.name .. ": " .. item.id)
        seenId[item.id] = true

        assert.equal(type(item.name), "string", cat.name .. " item missing name: " .. item.id)
        assert.ge(#item.name, 3, cat.name .. " name too short: " .. item.name)
        assert.isNil(seenName[item.name], "Duplicate name in " .. cat.name .. ": " .. item.name)
        seenName[item.name] = true

        if cat.needDesc then
          local desc = item.description or item.lore or item.summary or item.title
          assert.equal(type(desc), "string", cat.name .. " missing description for " .. item.id)
          assert.ge(#desc, 10, cat.name .. " description too short for " .. item.id)
        end
      end
    end
  end)

  runner.test("AUDIT-03 Authentic Warcraft / WoW Forever lexicon present across catalogs", function(assert)
    local _, res = ctx.bootFresh()
    local strings = {}
    collectAllStrings(res.NS.Data, "NS.Data", strings)
    local corpusParts = {}
    for i = 1, #strings do corpusParts[i] = strings[i].val:lower() end
    local corpus = table.concat(corpusParts, " ")

    local lexicon = {
      "skyborne", "zephras", "windshaper", "high order", "azeroth", "lordaeron",
      "dalaran", "hyjal", "nordrassil", "barrow", "krol'dok", "riverglades",
      "shen'dralas", "paladin", "shaman", "archmage", "mage", "warlock", "druid",
      "warrior", "rogue", "hunter", "priest", "scourge", "twilight", "fel",
      "arcane", "storm", "frost", "holy", "shadow", "totem", "rune", "glaive",
      "consecration", "chain lightning", "aether", "legacy", "camping", "silver hand",
      "wildhammer", "blackmaw", "alcaz", "shockadin", "tempest",
    }
    local matches = {}
    for i = 1, #lexicon do
      if corpus:find(lexicon[i], 1, true) then
        matches[#matches + 1] = lexicon[i]
      end
    end
    assert.ge(#matches, 8, "Expected >= 8 Warcraft/WoW Forever lexicon motifs, found: " .. table.concat(matches, ", "))
  end)

  runner.test("AUDIT-04 Visual asset icons and RGBA color tuples are valid", function(assert)
    local _, res = ctx.bootFresh()
    local catalogs = {
      res.NS.Data.Heroes,
      res.NS.Data.Blessings,
      res.NS.Data.Weapons,
      res.NS.Data.Evolutions,
      res.NS.Data.Passives,
      res.NS.Data.Enemies,
      res.NS.Data.Pickups,
    }
    for ci = 1, #catalogs do
      local list = probe.catalogList(catalogs[ci])
      for i = 1, #list do
        local item = list[i]
        if item.icon ~= nil then
          if type(item.icon) == "number" then
            assert.gt(item.icon, 0, "Numeric icon FileDataID must be > 0")
          elseif type(item.icon) == "string" then
            assert.gt(#item.icon, 0, "Empty icon string for " .. tostring(item.id))
            assert.truthy(item.icon:match("%S"), "Whitespace-only icon string for " .. tostring(item.id))
            local low = item.icon:lower()
            assert.isNil(low:find("placeholder", 1, true))
            assert.isNil(low:find("missing", 1, true))
            for word in low:gmatch("[%a]+") do
              assert.isFalse(word == "temp" or word == "tmp", "Placeholder icon token '" .. word .. "' in " .. item.icon)
            end
          else
            error("Unexpected icon type for " .. tostring(item.id))
          end
        end
        if type(item.color) == "table" then
          assert.ge(#item.color, 3)
          for k = 1, math.min(4, #item.color) do
            assert.ge(item.color[k], 0)
            assert.le(item.color[k], 1)
          end
        end
      end
    end
  end)

  runner.test("AUDIT-05 Live UI FontStrings across real Engine phases & all 7 states contain no nil/raw-table/placeholder text", function(assert)
    local mock, res = ctx.bootFresh()
    local mf = probe.ensureMainOpen(res, mock)
    local eng = probe.getEngine(res)
    local allTexts = {}

    local function appendVisibleTexts()
      local texts = probe.collectFontStringTexts(mock, true)
      for i = 1, #texts do
        allTexts[#allTexts + 1] = texts[i]
      end
    end

    -- Part A: Real Init/ArenaFrame HUD & Overlays driven by real Engine phases (MENU, PLAYING, PAUSED, LEVEL_UP)
    mock:RunTicks(2, 1/60)
    appendVisibleTexts()

    local heroId = (res.NS.Data.HeroOrder and res.NS.Data.HeroOrder[1]) or "windshaper"
    eng:StartRun(heroId)
    mock:RunTicks(2, 1/60)
    appendVisibleTexts()

    eng:TogglePause()
    mock:RunTicks(1, 1/60)
    appendVisibleTexts()
    eng:TogglePause()

    local onUp = mf:GetScript("OnUpdate")
    local reachedLevelUp = false
    for _ = 1, 2400 do
      local s = eng:GetSnapshot()
      if s.phase == "LEVEL_UP" then
        reachedLevelUp = true
        if onUp then onUp(mf, 1/30) else mock:StepTime(1/30) end
        assert.ge(#(s.choices or {}), 1, "Real Engine LEVEL_UP must provide choices")
        assert.ge(#(s.player and s.player.weapons or {}), 1, "Real Engine run must have starting weapon")
        appendVisibleTexts()
        eng:SelectUpgrade(probe.pickSmartUpgrade(s.choices, s))
        if onUp then onUp(mf, 1/30) else mock:StepTime(1/30) end
        appendVisibleTexts()
        break
      end
      eng:Step(1/30, probe.smartKiteInput(s, s.hud and s.hud.elapsed or 0))
    end
    assert.isTrue(reachedLevelUp, "Engine must reach LEVEL_UP within 2400 ticks to audit real draft choices")

    -- Part B: Clean isolated host frame for all 7 phases + populated weapon/passive HUD slots (no mf collision)
    mf:Hide()
    local auditHost = mock._env.CreateFrame("Frame", nil, mock._env.UIParent)
    auditHost:SetSize(800, 600)
    auditHost:SetPoint("CENTER", mock._env.UIParent, "CENTER", 0, 0)
    local ov = res.NS.UI.Overlays.New(auditHost, eng)
    local hud = res.NS.UI.HUD.New(auditHost, eng)

    local populatedWeapons = {
      { id = "tempest_glaive", name = "Zephras Wind-Glaive", rank = 3, evolved = false },
      { id = "shadow_volley", name = "Wracking Shadow Bolt", rank = 2, evolved = false },
    }
    local populatedPassives = {
      { id = "gale_boots", name = "Windshaper Gale-Treads", rank = 2 },
      { id = "arcane_tome", name = "Kirin Tor Spellbook", rank = 1 },
    }
    local phases = { "MENU", "PLAYING", "LEVEL_UP", "CHEST", "PAUSED", "VICTORY", "GAME_OVER" }
    for _, ph in ipairs(phases) do
      local snap = {
        phase = ph,
        player = {
          x = 0, y = 0, hp = 80, maxHp = 100, level = 3, xp = 5, xpToNext = 20, gold = 42,
          weapons = populatedWeapons, passives = populatedPassives,
        },
        arena = { width = 800, height = 600 },
        pools = { enemies = {}, projectiles = {}, zones = {}, pickups = {} },
        hud = { elapsed = 125, kills = 42, level = 3, gold = 42 },
        choices = {
          { kind = "weapon", id = "consecrated_hammer", name = "Hallowed Consecration", description = "Sanctifies patches of ground with golden Light.", rank = 2 },
          { kind = "weapon", id = "storm_chain", name = "Wildhammer Chain Lightning", description = "Strikes nearby foes with Wildhammer lightning.", rank = 1 },
          { kind = "passive", id = "zephyr_charm", name = "Aetherion Storm-Charm", description = "Increases XP-gem & pickup magnet radius.", rank = 1 },
        },
        summary = { kills = 42, elapsed = 125, level = 3, goldEarned = 42, victory = (ph == "VICTORY") },
      }
      hud:Update(snap)
      ov:Update(snap)
      appendVisibleTexts()
    end

    assert.ge(#allTexts, 10, "Live UI should render visible FontStrings across real & all-7-phase states")
    local findings = {}
    for i = 1, #allTexts do
      local txt = allTexts[i]
      if txt == "nil" or txt:find("table: 0x", 1, true) or txt:find("function: 0x", 1, true) then
        findings[#findings + 1] = "Invalid serialized UI text: " .. txt
      end
      checkStringClean(txt, "LiveUI[" .. i .. "]", findings)
    end
    assert.equal(#findings, 0, table.concat(findings, "\n"))
  end)

  runner.test("AUDIT-06 .toc metadata and README.md pass theming & zero-placeholder audit", function(assert)
    local parsed = ctx.TocLoader.ParseTOC(ctx.tocPath)
    assert.isTrue(parsed.ok, parsed.message)
    local findings = {}
    checkStringClean(parsed.manifest.headers.Title or "", "TOC.Title", findings)
    if parsed.manifest.headers.Notes then
      checkStringClean(parsed.manifest.headers.Notes, "TOC.Notes", findings)
    end
    local fh, candidates = probe.openReadme(ctx.addonDir)
    assert.notNil(fh, "README.md missing (checked: " .. table.concat(candidates, ", ") .. ")")
    local readme = fh:read("*a")
    fh:close()
    checkStringClean(readme, "README.md", findings)
    assert.equal(#findings, 0, table.concat(findings, "\n"))
    assert.truthy(readme:find("16001", 1, true) or readme:find("1.60", 1, true))
    assert.truthy(readme:find("/wfs", 1, true) and readme:find("/survivor", 1, true))
  end)
end

return M
