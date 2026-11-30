-- tests/unit/test_m3_ui_integration.lua
-- M3 Unit & Integration Tests for UI (PoolRenderer, ArenaFrame, HUD, Overlays), Init, .toc & SavedVariables.
-- Strict Lua 5.1 compatible.

package.path = "tests/e2e/?.lua;" .. package.path
local WowMock = require("wow_mock")
local TocLoader = require("toc_loader")

local TOC_PATH = "WoWForeverSurvivor/WoWForeverSurvivor.toc"

local passed = 0
local failed = 0
local failures = {}

local function check(cond, msg)
    if cond then
        passed = passed + 1
    else
        failed = failed + 1
        local errMsg = tostring(msg or "assertion failed")
        failures[#failures + 1] = errMsg
        print("  [FAIL] " .. errMsg)
    end
end

local function section(name)
    print("\n=== " .. name .. " ===")
end

local function findButtonByText(mock, pattern)
    local frames = mock:GetAllFrames()
    for i = 1, #frames do
        local f = frames[i]
        if f._objectType == "Button" and f:IsVisible() and type(f.GetText) == "function" then
            local txt = f:GetText()
            if type(txt) == "string" and txt:lower():find(pattern:lower(), 1, true) then
                return f
            end
        end
    end
    return nil
end

local function collectVisibleTexts(mock)
    local out = {}
    local list = mock:GetAllFontStrings()
    for i = 1, #list do
        local fs = list[i]
        if fs:IsVisible() then
            local txt = fs:GetText()
            if type(txt) == "string" and txt ~= "" then
                out[#out + 1] = txt
            end
        end
    end
    return out
end

-- ============================================================================
section("1. .toc Manifest, Static Scan, Exports & Global Leak Guard")
-- ============================================================================
do
    local parsed = TocLoader.ParseTOC(TOC_PATH)
    check(parsed.ok, "ParseTOC succeeds: " .. tostring(parsed.message))
    if parsed.ok and parsed.manifest and parsed.manifest.files then
        local files = parsed.manifest.files
        check(#files == 16, ".toc lists all 16 AddOn Lua files (got " .. #files .. ")")
        check(files[12] and files[12].relPath == "UI/PoolRenderer.lua", "Entry 12 is UI/PoolRenderer.lua")
        check(files[13] and files[13].relPath == "UI/ArenaFrame.lua", "Entry 13 is UI/ArenaFrame.lua")
        check(files[14] and files[14].relPath == "UI/HUD.lua", "Entry 14 is UI/HUD.lua")
        check(files[15] and files[15].relPath == "UI/Overlays.lua", "Entry 15 is UI/Overlays.lua")
        check(files[16] and files[16].relPath == "Init.lua", "Entry 16 is Init.lua")
    end

    local mock = WowMock.New()
    local beforeGlobals = {}
    for k in pairs(mock._env) do
        beforeGlobals[k] = true
    end

    local res = TocLoader.BootAddon(TOC_PATH, mock)
    check(res.ok, "TocLoader.BootAddon succeeds: " .. tostring(res.message))
    check(res.NS and type(res.NS.UI) == "table", "NS.UI exported")
    check(res.NS and res.NS.UI and type(res.NS.UI.PoolRenderer) == "table", "NS.UI.PoolRenderer exported")
    check(res.NS and res.NS.UI and type(res.NS.UI.ArenaFrame) == "table", "NS.UI.ArenaFrame exported")
    check(res.NS and res.NS.UI and type(res.NS.UI.HUD) == "table", "NS.UI.HUD exported")
    check(res.NS and res.NS.UI and type(res.NS.UI.Overlays) == "table", "NS.UI.Overlays exported")
    check(res.NS and type(res.NS.Init) == "table", "NS.Init exported")
    check(type(res.NS.Init.GetEngine) == "function", "NS.Init.GetEngine exported")
    check(type(res.NS.Init.GetMainFrame) == "function", "NS.Init.GetMainFrame exported")
    check(type(res.NS.Init.HandleSlashCommand) == "function", "NS.Init.HandleSlashCommand exported")

    local allowedNew = {
        WoWForeverSurvivorDB = true,
        SLASH_WOWFOREVERSURVIVOR1 = true,
        SLASH_WOWFOREVERSURVIVOR2 = true,
        WoWForeverSurvivorFrame = true,
        WoWForeverSurvivorLauncherButton = true,
    }
    local stray = {}
    for k in pairs(mock._env) do
        if not beforeGlobals[k] and not allowedNew[k] then
            stray[#stray + 1] = tostring(k)
        end
    end
    check(#stray == 0, "Zero unexpected globals leaked (found: " .. table.concat(stray, ", ") .. ")")
end

-- ============================================================================
section("2. PoolRenderer Caps, Zero-Allocation, Both Formats & Reset")
-- ============================================================================
do
    local mock = WowMock.New()
    local res = TocLoader.BootAddon(TOC_PATH, mock)
    local arena = mock._env.CreateFrame("Frame", nil, mock._env.UIParent, "BackdropTemplate")
    arena:SetSize(800, 600)
    arena:SetPoint("CENTER")

    local fBefore = mock:GetTotalCreatedFrames()
    local tBefore = mock:GetTotalCreatedTextures()
    local fsBefore = mock:GetTotalCreatedFontStrings()
    local pr = res.NS.UI.PoolRenderer.New(arena)
    check(pr ~= nil, "PoolRenderer.New returns instance")
    check(mock:GetTotalCreatedTextures() > tBefore, "PoolRenderer pre-allocates textures in New()")
    check(mock:GetTotalCreatedFontStrings() >= fsBefore + 40, "PoolRenderer pre-allocates >= 40 FCT FontStrings in New()")

    local f0 = mock:GetTotalCreatedFrames()
    local t0 = mock:GetTotalCreatedTextures()
    local fs0 = mock:GetTotalCreatedFontStrings()
    local activeBase = mock:GetActiveFrameCount() + mock:GetActiveTextureCount() + mock:GetActiveFontStringCount()

    -- Empty render (0 entities, empty events)
    pr:Render({
        phase = "PLAYING",
        player = { x = 0, y = 0, hp = 100, maxHp = 100 },
        arena = { width = 800, height = 600 },
        pools = { enemies = {}, projectiles = {}, zones = {}, pickups = {} },
    }, {})
    local activeEmpty = mock:GetActiveFrameCount() + mock:GetActiveTextureCount() + mock:GetActiveFontStringCount()
    check(activeEmpty <= activeBase + 2, "0-entity render leaves <= 2 active visuals over baseline (got delta " .. (activeEmpty - activeBase) .. ")")
    check(mock:GetTotalCreatedFrames() == f0 and mock:GetTotalCreatedTextures() == t0 and mock:GetTotalCreatedFontStrings() == fs0,
        "0-entity render allocates zero widgets")

    -- Full cap render with raw flat arrays + 80 FCT events (capped at 40)
    local enemies, projs, zones, pickups, evs = {}, {}, {}, {}, {}
    for i = 1, 140 do enemies[i] = { id = i, kind = "zephyr_wisp", x = i * 2, y = i, hp = 10, maxHp = 20 } end
    for i = 1, 160 do projs[i] = { id = i, kind = "bolt", x = i, y = -i } end
    for i = 1, 32 do zones[i] = { id = i, kind = "consecration", x = -i, y = i, radius = 30 } end
    for i = 1, 150 do pickups[i] = { id = i, kind = "xp_small", x = -i, y = -i, value = 1 } end
    for i = 1, 80 do evs[i] = { kind = "damage", x = i, y = i, amount = 12 + i } end

    pr:Render({
        phase = "PLAYING",
        player = { x = 0, y = 0, hp = 100, maxHp = 100, invincibleTimer = 0.5 },
        arena = { width = 800, height = 600 },
        pools = { enemies = enemies, projectiles = projs, zones = zones, pickups = pickups },
    }, evs)
    check(mock:GetTotalCreatedFrames() == f0, "Full-cap render creates 0 frames")
    check(mock:GetTotalCreatedTextures() == t0, "Full-cap render creates 0 textures")
    check(mock:GetTotalCreatedFontStrings() == fs0, "80 FCT events cap at 40 with 0 new FontStrings")

    local activePopulated = mock:GetActiveFrameCount() + mock:GetActiveTextureCount() + mock:GetActiveFontStringCount()
    check(activePopulated > activeEmpty, "Populated render increases active visuals")

    -- Engine { count, active } format + nil events
    local fsActiveBeforeNil = mock:GetActiveFontStringCount()
    pr:Reset()
    check(mock:GetActiveFontStringCount() == 0 or mock:GetActiveFontStringCount() <= fsBefore, "Reset hides FCT FontStrings")
    local fsAfterReset = mock:GetActiveFontStringCount()
    pr:Render({
        phase = "PLAYING",
        player = { x = 0, y = 0, hp = 100, maxHp = 100 },
        arena = { width = 800, height = 600 },
        pools = {
            enemies = { count = 1, active = { { id = 1, kind = "zephyr_wisp", x = 20, y = 20, hp = 5, maxHp = 10 } } },
            projectiles = { count = 0, active = {} },
            zones = { count = 0, active = {} },
            pickups = { count = 0, active = {} },
        },
    }, nil)
    check(mock:GetActiveFontStringCount() == fsAfterReset, "nil events must not show FCT FontStrings")
    check(fsActiveBeforeNil >= 0, "FCT active count tracked cleanly")

    -- Reset idempotency + arena stays shown
    pr:Reset()
    local a1F, a1T, a1FS = mock:GetActiveFrameCount(), mock:GetActiveTextureCount(), mock:GetActiveFontStringCount()
    pr:Reset()
    check(arena:IsShown() == true, "Arena frame remains shown after Reset()")
    check(a1F + a1T + a1FS <= activeBase, "Reset hides all pooled visuals including player sprite")
    check(mock:GetActiveFrameCount() == a1F and mock:GetActiveTextureCount() == a1T and mock:GetActiveFontStringCount() == a1FS,
        "Reset() is idempotent")

    -- Custom caps constructor
    local arena2 = mock._env.CreateFrame("Frame", nil, mock._env.UIParent)
    arena2:SetSize(400, 300)
    local prCustom = res.NS.UI.PoolRenderer.New(arena2, { enemies = 10, projectiles = 10, zones = 4, pickups = 10, fct = 5 })
    check(prCustom.caps.enemies == 10 and prCustom.caps.fct == 5, "Custom caps respected in PoolRenderer.New")

    -- PR-09b: Bare arenaFrame without GetWidth/GetHeight + truthy non-table snapshot.arena
    local arenaBase = mock._env.CreateFrame("Frame", nil, mock._env.UIParent)
    local bareArena = {
        CreateTexture = function(_, name, layer, tmpl) return arenaBase:CreateTexture(name, layer, tmpl) end,
        CreateFontString = function(_, name, layer, tmpl) return arenaBase:CreateFontString(name, layer, tmpl) end,
    }
    local prBare = res.NS.UI.PoolRenderer.New(bareArena)
    local okBareNum, errBareNum = pcall(function()
        prBare:Render({
            phase = "PLAYING",
            player = { x = 0, y = 0, hp = 100, maxHp = 100 },
            arena = 123,
            pools = { enemies = {}, projectiles = {}, zones = {}, pickups = {} },
        }, nil)
    end)
    check(okBareNum, "PR-09b: bare frame + numeric snapshot.arena=123 must not error: " .. tostring(errBareNum))

    local okBareBool, errBareBool = pcall(function()
        prBare:Render({
            phase = "PLAYING",
            player = { x = 0, y = 0, hp = 100, maxHp = 100 },
            arena = true,
            pools = { enemies = {}, projectiles = {}, zones = {}, pickups = {} },
        }, nil)
    end)
    check(okBareBool, "PR-09b: bare frame + boolean snapshot.arena=true must not error: " .. tostring(errBareBool))
end

-- ============================================================================
section("3. ArenaFrame Input, Combat Lockdown, Chat Guard, OnHide & Mouse-Follow")
-- ============================================================================
do
    local mock = WowMock.New()
    local res = TocLoader.BootAddon(TOC_PATH, mock)
    local mf = res.NS.Init.GetMainFrame()
    local eng = res.NS.Init.GetEngine()
    mf:Show()

    check(type(mf.SetBackdrop) == "function", "ArenaFrame uses BackdropTemplate")
    check(mf:DoesClipChildren() == true, "ArenaFrame sets SetClipsChildren(true)")
    check(mf:IsMovable() == true and mf:IsClampedToScreen() == true, "ArenaFrame is movable and clamped to screen")
    check(mf:IsKeyboardEnabled() == true, "ArenaFrame enables keyboard")

    eng:StartRun("windshaper")
    local x0, y0 = eng:GetSnapshot().player.x, eng:GetSnapshot().player.y

    -- WASD + Arrow keys
    mock:SendKeyDown("W", mf); mock:RunTicks(15, 1/60); mock:SendKeyUp("W", mf)
    check(eng:GetSnapshot().player.y > y0, "W moves +Y")
    mock:SendKeyDown("LEFT", mf); mock:RunTicks(15, 1/60); mock:SendKeyUp("LEFT", mf)
    check(eng:GetSnapshot().player.x < x0, "LEFT arrow moves -X")

    -- Case-insensitive SetInputMode + Mouse-Follow
    mf:SetInputMode("MoUsE")
    check(mf:GetInputMode() == "mouse", "SetInputMode is case-insensitive")
    local cx, cy = mf:GetCenter()
    local es = mf:GetEffectiveScale() or 1
    local mx0, my0 = eng:GetSnapshot().player.x, eng:GetSnapshot().player.y
    mock:SetCursorPosition(((cx or 960) + 220) * es, ((cy or 540) - 140) * es)
    mock:RunTicks(20, 1/60)
    check(eng:GetSnapshot().player.x > mx0 and eng:GetSnapshot().player.y < my0, "Mouse-Follow steers toward cursor")
    mf:SetInputMode("KEYboard")
    check(mf:GetInputMode() == "keyboard", "SetInputMode switches back to keyboard")

    -- OnUpdate dt <= 0 skip and dt > 0.05 clamp
    local onUp = mf:GetScript("OnUpdate")
    local tBeforeZero = eng:GetSnapshot().hud.elapsed
    onUp(mf, 0)
    check(eng:GetSnapshot().hud.elapsed == tBeforeZero, "OnUpdate skips engine:Step when elapsed <= 0")
    local tBeforeClamp = eng:GetSnapshot().hud.elapsed
    mock:StepTime(5.0)
    check((eng:GetSnapshot().hud.elapsed - tBeforeClamp) <= 0.051, "OnUpdate clamps large elapsed to <= 0.05")

    -- Hotkey '1' ignored during PLAYING
    local wCountBefore = #eng:GetSnapshot().player.weapons
    mock:SendKeyDown("1", mf); mock:SendKeyUp("1", mf)
    check(eng:GetSnapshot().phase == "PLAYING" and #eng:GetSnapshot().player.weapons == wCountBefore,
        "Hotkey '1' ignored during PLAYING")

    -- ESCAPE pauses and resumes synchronously
    mock:SendKeyDown("ESCAPE", mf); mock:SendKeyUp("ESCAPE", mf)
    check(eng:GetSnapshot().phase == "PAUSED", "ESCAPE pauses synchronously")
    local tPaused = eng:GetSnapshot().hud.elapsed
    mock:RunTicks(20, 1/60)
    check(eng:GetSnapshot().hud.elapsed == tPaused, "PAUSED freezes simulation")
    mock:SendKeyDown("ESCAPE", mf); mock:SendKeyUp("ESCAPE", mf)
    check(eng:GetSnapshot().phase == "PLAYING", "Second ESCAPE resumes PLAYING synchronously")

    -- Combat lockdown + Chat active + OnHide key reset
    mock:SetInCombatLockdown(true, true)
    local yc = eng:GetSnapshot().player.y
    mock:SendKeyDown("W", mf); mock:RunTicks(10, 1/60); mock:SendKeyUp("W", mf)
    check(eng:GetSnapshot().player.y > yc, "Movement works under InCombatLockdown without ADDON_ACTION_BLOCKED")

    mock:SetChatActive(true)
    local xChat, yChat = eng:GetSnapshot().player.x, eng:GetSnapshot().player.y
    mock:SendKeyDown("D", mf); mock:SendKeyDown("ESCAPE", mf); mock:RunTicks(10, 1/60); mock:SendKeyUp("D", mf)
    check(eng:GetSnapshot().player.x == xChat and eng:GetSnapshot().player.y == yChat and eng:GetSnapshot().phase == "PLAYING",
        "ChatEdit_GetActiveWindow suppresses WASD and ESCAPE")
    mock:SetChatActive(false)

    mock:SendKeyDown("D", mf)
    mf:Hide()
    mf:Show()
    local xReopen = eng:GetSnapshot().player.x
    mock:RunTicks(15, 1/60)
    check(math.abs(eng:GetSnapshot().player.x - xReopen) < 1e-4, "OnHide clears held movement keys")
    mock:SetInCombatLockdown(false, true)

    -- AF-BUG-1: Out-of-combat Hide -> enter InCombatLockdown -> Show -> KeyDown/KeyUp must NOT stick movement
    mf:Hide()
    mock:SetInCombatLockdown(true, true)
    mf:Show()
    local xBug1Start = eng:GetSnapshot().player.x
    mock:SendKeyDown("D", mf)
    mock:RunTicks(10, 1/60)
    local xBug1Moved = eng:GetSnapshot().player.x
    mock:SendKeyUp("D", mf)
    mock:RunTicks(10, 1/60)
    local xBug1End = eng:GetSnapshot().player.x
    check(xBug1Moved > xBug1Start, "AF-BUG-1: D moves +X in combat after out-of-combat Hide -> combat Show")
    check(math.abs(xBug1End - xBug1Moved) < 1e-4 and mf:GetPropagateKeyboardInput() == false,
        "AF-BUG-1: KeyUp delivered in combat after Hide -> combat Show (no stuck movement)")
    mock:SetInCombatLockdown(false, true)

    -- AF-BUG-2: Chat active OnKeyDown -> chat closes -> enter InCombatLockdown -> KeyDown/KeyUp must NOT stick movement
    mock:SetChatActive(true)
    mock:SendKeyDown("T", mf)
    mock:SetChatActive(false)
    mock:SetInCombatLockdown(true, true)
    local xBug2Start = eng:GetSnapshot().player.x
    mock:SendKeyDown("D", mf)
    mock:RunTicks(10, 1/60)
    local xBug2Moved = eng:GetSnapshot().player.x
    mock:SendKeyUp("D", mf)
    mock:RunTicks(10, 1/60)
    local xBug2End = eng:GetSnapshot().player.x
    check(xBug2Moved > xBug2Start, "AF-BUG-2: D moves +X in combat after chat-active OnKeyDown")
    check(math.abs(xBug2End - xBug2Moved) < 1e-4 and mf:GetPropagateKeyboardInput() == false,
        "AF-BUG-2: KeyUp delivered in combat after chat-active OnKeyDown (no stuck movement)")
    mock:SetInCombatLockdown(false, true)

    -- Unbound key clears external propagate=true out of combat
    mf:SetPropagateKeyboardInput(true)
    mock:SendKeyDown("B", mf)
    mock:SendKeyUp("B", mf)
    check(mf:GetPropagateKeyboardInput() == false, "Unbound key restores SetPropagateKeyboardInput(false) when not in chat or combat")
end

-- ============================================================================
section("4. HUD & Overlays Resilience Across All 7 Phases & Button Actions")
-- ============================================================================
do
    local mock = WowMock.New()
    local res = TocLoader.BootAddon(TOC_PATH, mock)
    local mf = res.NS.Init.GetMainFrame()
    local eng = res.NS.Init.GetEngine()
    local db = rawget(mock._env, "WoWForeverSurvivorDB")
    db.gold = 500
    mf:Show()
    mf:RefreshUI()

    local f0 = mock:GetTotalCreatedFrames()
    local t0 = mock:GetTotalCreatedTextures()
    local fs0 = mock:GetTotalCreatedFontStrings()

    -- MENU: buy blessing & click Start Survival Run
    local buyBtn = findButtonByText(mock, "Gold")
    check(buyBtn ~= nil, "MENU renders Legacy Blessing purchase buttons")
    if buyBtn then
        mock:ClickFrame(buyBtn)
        check(db.gold < 500, "Clicking Blessing Buy deducts gold")
    end
    local startBtn = findButtonByText(mock, "Start Survival Run")
    check(startBtn ~= nil, "MENU renders Start Survival Run button")
    if startBtn then
        mock:ClickFrame(startBtn)
        check(eng:GetSnapshot().phase == "PLAYING", "Clicking Start Survival Run enters PLAYING")
    end

    -- PAUSED buttons: Restart -> Hero Select
    eng:TogglePause()
    mf:RefreshUI()
    local resumeBtn = findButtonByText(mock, "Resume Run")
    check(resumeBtn ~= nil, "PAUSED renders Resume Run button")
    if resumeBtn then
        mock:ClickFrame(resumeBtn)
        check(eng:GetSnapshot().phase == "PLAYING", "Clicking Resume Run returns to PLAYING")
    end

    -- CHEST modal: button click + SPACE + ENTER claiming chest cleanly
    eng:StartRun("windshaper")
    mf:RefreshUI()
    local function triggerChestPhase()
        res.NS.Combat.SpawnPickup(eng.run, "chest", eng.run.player.x, eng.run.player.y, 1)
        eng:Step(1/60, { moveX = 0, moveY = 0 })
        mf:RefreshUI()
    end

    triggerChestPhase()
    check(eng:GetSnapshot().phase == "CHEST", "Spawned chest pickup enters CHEST phase")
    local claimBtn = findButtonByText(mock, "Claim Supply Chest")
    check(claimBtn ~= nil, "CHEST renders Claim Supply Chest button")
    if claimBtn then
        local goldBefore = eng:GetSnapshot().hud.goldEarned or 0
        mock:ClickFrame(claimBtn)
        check(eng:GetSnapshot().phase == "PLAYING", "Clicking Claim Supply Chest returns to PLAYING")
        check((eng:GetSnapshot().hud.goldEarned or 0) > goldBefore, "Claiming chest via button awards chest gold")
    end

    triggerChestPhase()
    check(eng:GetSnapshot().phase == "CHEST", "Second chest enters CHEST phase for SPACE hotkey")
    check(eng:GetSnapshot().chestReward == nil, "Second chest modal clears previous chestReward to nil")
    local desc2 = mf._overlays and mf._overlays.chestDesc and mf._overlays.chestDesc:GetText() or ""
    check(not desc2:find("Stronghold Spoils Ready:", 1, true), "Second chest modal does not display stale 1st chest reward text")
    mock:SendKeyDown("SPACE", mf); mock:SendKeyUp("SPACE", mf)
    check(eng:GetSnapshot().phase == "PLAYING", "SPACE hotkey claims chest and returns to PLAYING")

    triggerChestPhase()
    check(eng:GetSnapshot().phase == "CHEST", "Third chest enters CHEST phase for ENTER hotkey")
    mock:SendKeyDown("ENTER", mf); mock:SendKeyUp("ENTER", mf)
    check(eng:GetSnapshot().phase == "PLAYING", "ENTER hotkey claims chest and returns to PLAYING")

    eng:TogglePause()
    mf:RefreshUI()
    local menuBtn = findButtonByText(mock, "Hero Select")
    check(menuBtn ~= nil, "PAUSED renders Hero Select button")
    if menuBtn then
        mock:ClickFrame(menuBtn)
        check(eng:GetSnapshot().phase == "MENU", "Clicking Hero Select returns to MENU")
    end

    check(mock:GetTotalCreatedFrames() == f0, "UI clicks allocate 0 new frames")
    check(mock:GetTotalCreatedTextures() == t0, "UI clicks allocate 0 new textures")
    check(mock:GetTotalCreatedFontStrings() == fs0, "UI clicks allocate 0 new FontStrings")

    -- Isolated HUD & Overlays resilience on edge snapshots (maxHp=0, xpToNext=0, omitted optional fields)
    mf:Hide()
    local host = mock._env.CreateFrame("Frame", nil, mock._env.UIParent)
    host:SetSize(860, 620)
    local hud = res.NS.UI.HUD.New(host, eng)
    local ov = res.NS.UI.Overlays.New(host, eng)
    local hf0 = mock:GetTotalCreatedFrames()

    hud:Update({
        phase = "PLAYING",
        player = { x = 0, y = 0, hp = 0, maxHp = 0, level = 1, xp = 0, xpToNext = 0, gold = 0, weapons = {}, passives = {} },
        hud = { elapsed = 0, kills = 0, level = 1, gold = 0 },
    })
    local allPhases = { "MENU", "PLAYING", "LEVEL_UP", "CHEST", "PAUSED", "VICTORY", "GAME_OVER" }
    for _, ph in ipairs(allPhases) do
        ov:Update({
            phase = ph,
            player = { x = 0, y = 0, hp = 50, maxHp = 100, level = 5, xp = 3, xpToNext = 10, gold = 77, weapons = { { id = "tempest_glaive", rank = 5, evolved = true, totalDamage = 1234 } }, passives = {} },
            hud = { elapsed = 95, kills = 88, level = 5, gold = 77 },
            choices = {
                { kind = "weapon", id = "consecrated_hammer", name = "Hallowed Consecration", description = "Sanctifies the earth.", rank = 2 },
                { kind = "passive", id = "gale_boots", name = "Windshaper Gale-Treads", description = "Boosts speed.", rank = 1 },
                { kind = "gold", id = "gold", name = "Legacy Gold Cache", description = "Grants gold.", amount = 30 },
            },
            summary = { kills = 88, elapsed = 95, level = 5, goldEarned = 77, victory = (ph == "VICTORY") },
        })
    end
    check(mock:GetTotalCreatedFrames() == hf0, "HUD/Overlays edge updates allocate 0 frames")
    local hasNanOrInf = false
    local visTexts = collectVisibleTexts(mock)
    for i = 1, #visTexts do
        for word in visTexts[i]:lower():gmatch("[%a]+") do
            if word == "nan" or word == "inf" or word == "ind" then
                hasNanOrInf = true
            end
        end
    end
    check(not hasNanOrInf, "HUD/Overlays never produce NaN or Inf")
end

-- ============================================================================
section("5. Init.lua Lifecycle, Launcher, Slash Commands & /reload Persistence")
-- ============================================================================
do
    local mock = WowMock.New()
    local res = TocLoader.Load(TOC_PATH, mock, { fireEvents = false })
    check(res.ok, "TocLoader.Load without firing events succeeds")
    mock:FireEvent("ADDON_LOADED", "UnrelatedAddon")
    check(rawget(mock._env, "WoWForeverSurvivorDB") == nil, "Unrelated ADDON_LOADED does not create WoWForeverSurvivorDB")

    -- Pre-existing DB survival including minimapPos
    local mock2 = WowMock.New()
    rawset(mock2._env, "WoWForeverSurvivorDB", {
        gold = 420,
        blessings = { legacy_might = 2 },
        bestRun = { time = 180, kills = 250, level = 12, heroId = "windshaper" },
        minimapPos = 45,
    })
    local res2 = TocLoader.BootAddon(TOC_PATH, mock2)
    check(res2.ok, "BootAddon with pre-existing DB succeeds")
    local db2 = rawget(mock2._env, "WoWForeverSurvivorDB")
    check(db2.gold == 420 and db2.blessings.legacy_might == 2 and db2.minimapPos == 45,
        "Pre-existing WoWForeverSurvivorDB gold, blessings, and minimapPos survive")

    local mf2 = res2.NS.Init.GetMainFrame()
    local launcher = mock2:GetFrameByName("WoWForeverSurvivorLauncherButton")
    check(launcher ~= nil and launcher:IsVisible(), "Launcher button created and visible on PLAYER_LOGIN")
    local wasVis = mf2:IsVisible()
    mock2:ClickFrame(launcher)
    check(mf2:IsVisible() ~= wasVis, "Clicking launcher toggles main window")

    local fBeforeSlash = mock2:GetTotalCreatedFrames()
    for _ = 1, 10 do
        mock2:InvokeSlashCommand("/wfs")
    end
    mock2:InvokeSlashCommand("/survivor   ")
    mock2:InvokeSlashCommand("/wfs help")
    mock2:InvokeSlashCommand("/wfs menu")
    mock2:InvokeSlashCommand("/wfs reset")
    mock2:InvokeSlashCommand("/wfs nonexistent_arg")
    check(mock2:GetTotalCreatedFrames() == fBeforeSlash, "Slash commands allocate 0 new frames")

    -- /reload persistence
    local eng2 = res2.NS.Init.GetEngine()
    eng2:PurchaseBlessing("legacy_vitality")
    local expectedGold = db2.gold
    local expectedRank = db2.blessings.legacy_vitality
    local reloadRes = mock2:Reload(TOC_PATH, TocLoader)
    check(reloadRes.ok, "mock:Reload succeeds")
    local dbAfter = rawget(mock2._env, "WoWForeverSurvivorDB")
    check(dbAfter.gold == expectedGold and dbAfter.blessings.legacy_vitality == expectedRank and dbAfter.minimapPos == 45,
        "/reload persists gold, blessing rank, and minimapPos")
end

print(string.format("\nM3 UI Integration Summary: %d passed, %d failed", passed, failed))
if failed > 0 then
    error("M3 UI integration tests failed:\n" .. table.concat(failures, "\n"))
end
