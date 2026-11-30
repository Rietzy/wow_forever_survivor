local addonName, NS = ...
if type(NS) ~= "table" then
    NS = {}
end
NS.UI = NS.UI or {}
NS.UI.HUD = {}
local HUD = NS.UI.HUD

local Compat = NS.Compat

local type = type
local math_floor = math.floor
local math_max = math.max
local math_min = math.min
local math_huge = math.huge
local string_format = string.format

local function sanitizeNum(val, fallback)
    if type(val) == "number" and val == val and val < math_huge and val > -math_huge then
        return val
    end
    return fallback
end

local function createControlButton(parent, width, height, label)
    local template = Compat.HasBackdropTemplate() and "BackdropTemplate" or nil
    local btn = CreateFrame("Button", nil, parent, template)
    btn:SetSize(width, height)
    if type(btn.SetBackdrop) == "function" then
        btn:SetBackdrop({
            bgFile = "Interface\\Buttons\\WHITE8x8",
            edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true, tileSize = 8, edgeSize = 10,
            insets = { left = 2, right = 2, top = 2, bottom = 2 },
        })
        btn:SetBackdropColor(0.14, 0.16, 0.22, 0.92)
        btn:SetBackdropBorderColor(0.75, 0.60, 0.25, 0.95)
    end
    btn:SetText(label)
    local fs = btn:GetFontString()
    if fs then
        fs:SetFontObject("GameFontHighlightSmall")
        fs:SetTextColor(0.98, 0.92, 0.72, 1.0)
    end
    return btn
end

local HUDMethods = {}
local HUDMeta = { __index = HUDMethods }

function HUD.New(parentFrame, engine)
    local hudFrame = CreateFrame("Frame", nil, parentFrame)
    hudFrame:SetAllPoints(parentFrame)
    hudFrame:SetFrameLevel((parentFrame.GetFrameLevel and parentFrame:GetFrameLevel() or 1) + 5)

    -- Top XP Bar
    local xpBg = hudFrame:CreateTexture(nil, "BACKGROUND")
    xpBg:SetHeight(14)
    xpBg:SetPoint("TOPLEFT", hudFrame, "TOPLEFT", 10, -8)
    xpBg:SetPoint("TOPRIGHT", hudFrame, "TOPRIGHT", -10, -8)
    xpBg:SetColorTexture(0.06, 0.08, 0.14, 0.90)

    local xpBar = CreateFrame("StatusBar", nil, hudFrame)
    xpBar:SetHeight(10)
    xpBar:SetPoint("TOPLEFT", xpBg, "TOPLEFT", 2, -2)
    xpBar:SetPoint("TOPRIGHT", xpBg, "TOPRIGHT", -2, -2)
    xpBar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
    xpBar:SetStatusBarColor(0.24, 0.58, 0.98, 1.0)
    xpBar:SetMinMaxValues(0, 1)
    xpBar:SetValue(0)

    local xpText = hudFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    xpText:SetPoint("CENTER", xpBg, "CENTER", 0, 0)
    xpText:SetText("Level 1  |  0 / 10 XP")

    -- Top Info Row (Timer, Kills, Gold)
    local timerText = hudFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    timerText:SetPoint("TOP", xpBg, "BOTTOM", 0, -6)
    timerText:SetTextColor(1.0, 0.88, 0.35, 1.0)
    timerText:SetText("00:00")

    local killsText = hudFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    killsText:SetPoint("RIGHT", timerText, "LEFT", -24, 0)
    killsText:SetText("Slain: 0")

    local goldText = hudFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    goldText:SetPoint("LEFT", timerText, "RIGHT", 24, 0)
    goldText:SetTextColor(1.0, 0.82, 0.22, 1.0)
    goldText:SetText("Legacy Gold: 0")

    -- Top-Right Control Buttons
    local closeBtn = createControlButton(hudFrame, 24, 22, "X")
    closeBtn:SetPoint("TOPRIGHT", xpBg, "BOTTOMRIGHT", 0, -4)
    closeBtn:SetScript("OnClick", function()
        if parentFrame and type(parentFrame.Hide) == "function" then
            parentFrame:Hide()
        end
    end)

    local soundBtn = createControlButton(hudFrame, 76, 22, "Sound: On")
    soundBtn:SetPoint("RIGHT", closeBtn, "LEFT", -4, 0)
    soundBtn:SetScript("OnClick", function()
        if engine and type(engine.db) == "table" and type(engine.db.settings) == "table" then
            engine.db.settings.soundEnabled = not (engine.db.settings.soundEnabled ~= false)
        end
        if parentFrame and type(parentFrame.RefreshUI) == "function" then
            parentFrame:RefreshUI()
        end
    end)

    local modeBtn = createControlButton(hudFrame, 84, 22, "Mode: Keys")
    modeBtn:SetPoint("RIGHT", soundBtn, "LEFT", -4, 0)
    modeBtn:SetScript("OnClick", function()
        if parentFrame and type(parentFrame.GetInputMode) == "function" and type(parentFrame.SetInputMode) == "function" then
            local cur = parentFrame:GetInputMode()
            parentFrame:SetInputMode(cur == "mouse" and "keyboard" or "mouse")
            if type(parentFrame.RefreshUI) == "function" then
                parentFrame:RefreshUI()
            end
        end
    end)

    local pauseBtn = createControlButton(hudFrame, 64, 22, "Pause")
    pauseBtn:SetPoint("RIGHT", modeBtn, "LEFT", -4, 0)
    pauseBtn:SetScript("OnClick", function()
        if engine and type(engine.TogglePause) == "function" then
            engine:TogglePause()
        end
        if parentFrame and type(parentFrame.RefreshUI) == "function" then
            parentFrame:RefreshUI()
        end
    end)

    -- Bottom-Left HP Bar + Hero Label
    local hpBg = hudFrame:CreateTexture(nil, "BACKGROUND")
    hpBg:SetSize(220, 18)
    hpBg:SetPoint("BOTTOMLEFT", hudFrame, "BOTTOMLEFT", 14, 14)
    hpBg:SetColorTexture(0.10, 0.04, 0.04, 0.90)

    local hpBar = CreateFrame("StatusBar", nil, hudFrame)
    hpBar:SetSize(216, 14)
    hpBar:SetPoint("CENTER", hpBg, "CENTER", 0, 0)
    hpBar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
    hpBar:SetStatusBarColor(0.20, 0.82, 0.32, 1.0)
    hpBar:SetMinMaxValues(0, 1)
    hpBar:SetValue(1)

    local hpText = hudFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    hpText:SetPoint("CENTER", hpBg, "CENTER", 0, 0)
    hpText:SetText("100 / 100 HP")

    local heroText = hudFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    heroText:SetPoint("BOTTOMLEFT", hpBg, "TOPLEFT", 0, 4)
    heroText:SetTextColor(0.95, 0.85, 0.45, 1.0)
    heroText:SetText("Kaelen Windshaper")

    -- Top-Left Weapon (6) & Passive (6) Slots
    local weaponSlots = {}
    for i = 1, 6 do
        local bg = hudFrame:CreateTexture(nil, "BACKGROUND")
        bg:SetSize(26, 26)
        bg:SetPoint("TOPLEFT", xpBg, "BOTTOMLEFT", (i - 1) * 30, -6)
        bg:SetColorTexture(0.10, 0.12, 0.18, 0.85)
        bg:Hide()

        local icon = hudFrame:CreateTexture(nil, "ARTWORK")
        icon:SetSize(22, 22)
        icon:SetPoint("CENTER", bg, "CENTER", 0, 0)
        icon:Hide()

        local rankFs = hudFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        rankFs:SetPoint("BOTTOMRIGHT", bg, "BOTTOMRIGHT", -1, 1)
        rankFs:SetText("")
        rankFs:Hide()

        weaponSlots[i] = { bg = bg, icon = icon, rankFs = rankFs }
    end

    local passiveSlots = {}
    for i = 1, 6 do
        local bg = hudFrame:CreateTexture(nil, "BACKGROUND")
        bg:SetSize(22, 22)
        bg:SetPoint("TOPLEFT", xpBg, "BOTTOMLEFT", (i - 1) * 26, -36)
        bg:SetColorTexture(0.12, 0.10, 0.18, 0.85)
        bg:Hide()

        local icon = hudFrame:CreateTexture(nil, "ARTWORK")
        icon:SetSize(18, 18)
        icon:SetPoint("CENTER", bg, "CENTER", 0, 0)
        icon:Hide()

        local rankFs = hudFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        rankFs:SetPoint("BOTTOMRIGHT", bg, "BOTTOMRIGHT", -1, 1)
        rankFs:SetText("")
        rankFs:Hide()

        passiveSlots[i] = { bg = bg, icon = icon, rankFs = rankFs }
    end

    local inst = {
        parentFrame = parentFrame,
        engine = engine,
        frame = hudFrame,
        xpBg = xpBg,
        xpBar = xpBar,
        xpText = xpText,
        timerText = timerText,
        killsText = killsText,
        goldText = goldText,
        hpBg = hpBg,
        hpBar = hpBar,
        hpText = hpText,
        heroText = heroText,
        pauseBtn = pauseBtn,
        modeBtn = modeBtn,
        soundBtn = soundBtn,
        closeBtn = closeBtn,
        weaponSlots = weaponSlots,
        passiveSlots = passiveSlots,
        _lastTimerSec = -1,
        _lastKills = -1,
        _lastGold = -1,
        _lastHp = -1,
        _lastMaxHp = -1,
        _lastXp = -1,
        _lastXpReq = -1,
        _lastLevel = -1,
        _lastHeroId = nil,
        _lastPhase = nil,
        _lastMode = nil,
        _lastSound = nil,
    }

    setmetatable(inst, HUDMeta)
    return inst
end

function HUDMethods:Update(snap)
    if type(snap) ~= "table" then
        return
    end

    local phase = snap.phase or "MENU"
    local p = type(snap.player) == "table" and snap.player or nil
    local hudData = type(snap.hud) == "table" and snap.hud or nil

    local inMenu = (phase == "MENU")
    if inMenu then
        self.xpBg:Hide()
        self.xpBar:Hide()
        self.xpText:Hide()
        self.timerText:Hide()
        self.killsText:Hide()
        self.hpBg:Hide()
        self.hpBar:Hide()
        self.hpText:Hide()
        self.heroText:Hide()
        self.pauseBtn:Hide()
        for i = 1, 6 do
            local ws = self.weaponSlots[i]
            ws.bg:Hide(); ws.icon:Hide(); ws.rankFs:Hide()
            local ps = self.passiveSlots[i]
            ps.bg:Hide(); ps.icon:Hide(); ps.rankFs:Hide()
        end
    else
        self.xpBg:Show()
        self.xpBar:Show()
        self.xpText:Show()
        self.timerText:Show()
        self.killsText:Show()
        self.hpBg:Show()
        self.hpBar:Show()
        self.hpText:Show()
        self.heroText:Show()
        self.pauseBtn:Show()
    end

    local gold = math_floor(sanitizeNum((hudData and hudData.gold) or (p and p.gold), 0))
    if gold ~= self._lastGold then
        self._lastGold = gold
        self.goldText:SetText(string_format("Legacy Gold: %d", gold))
    end

    local modeStr = "keyboard"
    if self.parentFrame and type(self.parentFrame.GetInputMode) == "function" then
        modeStr = self.parentFrame:GetInputMode()
    elseif self.engine and self.engine.db and self.engine.db.settings then
        modeStr = self.engine.db.settings.inputMode or "keyboard"
    end
    if modeStr ~= self._lastMode then
        self._lastMode = modeStr
        self.modeBtn:SetText(modeStr == "mouse" and "Mode: Mouse" or "Mode: Keys")
    end

    local soundOn = true
    if self.engine and type(self.engine.db) == "table" and type(self.engine.db.settings) == "table" then
        soundOn = (self.engine.db.settings.soundEnabled ~= false)
    end
    if soundOn ~= self._lastSound then
        self._lastSound = soundOn
        self.soundBtn:SetText(soundOn and "Sound: On" or "Sound: Off")
    end

    if phase ~= self._lastPhase then
        self._lastPhase = phase
        self.pauseBtn:SetText(phase == "PAUSED" and "Resume" or "Pause")
    end

    if inMenu then
        return
    end

    -- HP Bar (guard maxHp <= 0)
    local rawMaxHp = sanitizeNum(p and p.maxHp, 0)
    local rawHp = math_max(0, sanitizeNum(p and p.hp, 0))
    local safeMaxHp = rawMaxHp > 0 and rawMaxHp or 1
    local hpRatio = Compat.Clamp(rawHp / safeMaxHp, 0, 1)
    self.hpBar:SetMinMaxValues(0, 1)
    self.hpBar:SetValue(hpRatio)
    if hpRatio < 0.30 then
        self.hpBar:SetStatusBarColor(0.92, 0.20, 0.20, 1.0)
    elseif hpRatio < 0.60 then
        self.hpBar:SetStatusBarColor(0.94, 0.72, 0.18, 1.0)
    else
        self.hpBar:SetStatusBarColor(0.20, 0.82, 0.32, 1.0)
    end
    local dispHp = math_floor(rawHp + 0.5)
    local dispMaxHp = math_floor(rawMaxHp + 0.5)
    if dispHp ~= self._lastHp or dispMaxHp ~= self._lastMaxHp then
        self._lastHp = dispHp
        self._lastMaxHp = dispMaxHp
        self.hpText:SetText(string_format("%d / %d HP", dispHp, dispMaxHp))
    end

    -- XP Bar (guard xpToNext <= 0)
    local rawXpReq = sanitizeNum(p and p.xpToNext, 0)
    local rawXp = math_max(0, sanitizeNum(p and p.xp, 0))
    local safeXpReq = rawXpReq > 0 and rawXpReq or 1
    local xpRatio = Compat.Clamp(rawXp / safeXpReq, 0, 1)
    self.xpBar:SetMinMaxValues(0, 1)
    self.xpBar:SetValue(xpRatio)
    local lvl = math_floor(sanitizeNum((p and p.level) or (hudData and hudData.level), 1))
    local dispXp = math_floor(rawXp)
    local dispXpReq = math_floor(rawXpReq)
    if dispXp ~= self._lastXp or dispXpReq ~= self._lastXpReq or lvl ~= self._lastLevel then
        self._lastXp = dispXp
        self._lastXpReq = dispXpReq
        self._lastLevel = lvl
        self.xpText:SetText(string_format("Level %d  |  %d / %d XP", lvl, dispXp, dispXpReq))
    end

    -- Timer & Kills
    local elapsedSec = math_floor(math_max(0, sanitizeNum(hudData and hudData.elapsed, 0)))
    if elapsedSec ~= self._lastTimerSec then
        self._lastTimerSec = elapsedSec
        local mins = math_floor(elapsedSec / 60)
        local secs = elapsedSec % 60
        self.timerText:SetText(string_format("%02d:%02d", mins, secs))
    end

    local kills = math_floor(math_max(0, sanitizeNum(hudData and hudData.kills, 0)))
    if kills ~= self._lastKills then
        self._lastKills = kills
        self.killsText:SetText(string_format("Slain: %d", kills))
    end

    local heroId = snap.heroId or "windshaper"
    if heroId ~= self._lastHeroId then
        self._lastHeroId = heroId
        local hDef = NS.Data and NS.Data.Heroes and NS.Data.Heroes[heroId] or nil
        self.heroText:SetText((hDef and hDef.name) or "Azeroth Survivor")
    end

    -- Weapons (up to 6)
    local weapons = p and type(p.weapons) == "table" and p.weapons or nil
    local wCount = weapons and math_min(6, #weapons) or 0
    for i = 1, wCount do
        local w = weapons[i]
        local slot = self.weaponSlots[i]
        if type(w) == "table" then
            local wDef = NS.Data and NS.Data.Weapons and w.id and NS.Data.Weapons[w.id] or nil
            local evoDef = NS.Data and NS.Data.Evolutions and w.evolutionId and NS.Data.Evolutions[w.evolutionId] or nil
            local activeDef = evoDef or wDef
            local iconPath = w.icon or (activeDef and activeDef.icon)
            local col = w.color or (activeDef and activeDef.color)
            local cr, cg, cb = 0.78, 0.65, 0.25
            if type(col) == "table" then
                cr = col[1] or cr; cg = col[2] or cg; cb = col[3] or cb
            end
            local icon, r, g, b, a = Compat.IconOrColor(iconPath, cr, cg, cb, 1.0)
            if icon then
                slot.icon:SetTexture(icon)
                slot.icon:SetVertexColor(r, g, b, a)
            else
                slot.icon:SetColorTexture(r, g, b, a)
            end
            if w.evolved or w.isEvolved then
                slot.bg:SetColorTexture(0.55, 0.36, 0.08, 0.95)
                slot.rankFs:SetText("E")
            else
                slot.bg:SetColorTexture(0.10, 0.12, 0.18, 0.85)
                slot.rankFs:SetText(string_format("%d", math_floor(sanitizeNum(w.rank, 1))))
            end
            slot.bg:Show()
            slot.icon:Show()
            slot.rankFs:Show()
        else
            slot.bg:Hide(); slot.icon:Hide(); slot.rankFs:Hide()
        end
    end
    for i = wCount + 1, 6 do
        local slot = self.weaponSlots[i]
        slot.bg:Hide(); slot.icon:Hide(); slot.rankFs:Hide()
    end

    -- Passives (up to 6)
    local passives = p and type(p.passives) == "table" and p.passives or nil
    local pCount = passives and math_min(6, #passives) or 0
    for i = 1, pCount do
        local psItem = passives[i]
        local slot = self.passiveSlots[i]
        if type(psItem) == "table" then
            local pDef = NS.Data and NS.Data.Passives and psItem.id and NS.Data.Passives[psItem.id] or nil
            local iconPath = psItem.icon or (pDef and pDef.icon)
            local col = psItem.color or (pDef and pDef.color)
            local cr, cg, cb = 0.45, 0.75, 0.95
            if type(col) == "table" then
                cr = col[1] or cr; cg = col[2] or cg; cb = col[3] or cb
            end
            local icon, r, g, b, a = Compat.IconOrColor(iconPath, cr, cg, cb, 1.0)
            if icon then
                slot.icon:SetTexture(icon)
                slot.icon:SetVertexColor(r, g, b, a)
            else
                slot.icon:SetColorTexture(r, g, b, a)
            end
            slot.rankFs:SetText(string_format("%d", math_floor(sanitizeNum(psItem.rank, 1))))
            slot.bg:Show()
            slot.icon:Show()
            slot.rankFs:Show()
        else
            slot.bg:Hide(); slot.icon:Hide(); slot.rankFs:Hide()
        end
    end
    for i = pCount + 1, 6 do
        local slot = self.passiveSlots[i]
        slot.bg:Hide(); slot.icon:Hide(); slot.rankFs:Hide()
    end
end
