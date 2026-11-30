local addonName, NS = ...
if type(NS) ~= "table" then
    NS = {}
end
NS.UI = NS.UI or {}
NS.UI.Overlays = {}
local Overlays = NS.UI.Overlays

local Compat = NS.Compat

local type = type
local ipairs = ipairs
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

local function formatMMSS(secVal)
    local total = math_floor(math_max(0, sanitizeNum(secVal, 0)))
    local m = math_floor(total / 60)
    local s = total % 60
    return string_format("%02d:%02d", m, s)
end

local function applyBackdrop(frame, bgR, bgG, bgB, bgA, brR, brG, brB, brA)
    if type(frame.SetBackdrop) == "function" then
        frame:SetBackdrop({
            bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
            edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
            tile = true, tileSize = 32, edgeSize = 14,
            insets = { left = 4, right = 4, top = 4, bottom = 4 },
        })
        frame:SetBackdropColor(bgR or 0.06, bgG or 0.07, bgB or 0.11, bgA or 0.94)
        frame:SetBackdropBorderColor(brR or 0.78, brG or 0.62, brB or 0.24, brA or 1.0)
    end
end

local function createStyledButton(parent, width, height, text, fontObj)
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
        btn:SetBackdropColor(0.16, 0.20, 0.28, 0.96)
        btn:SetBackdropBorderColor(0.82, 0.66, 0.25, 1.0)
    end
    btn:SetText(text)
    local fs = btn:GetFontString()
    if fs then
        fs:SetFontObject(fontObj or "GameFontHighlight")
        fs:SetTextColor(1.0, 0.92, 0.68, 1.0)
    end
    return btn
end

local function refreshParent(parentFrame, overlaysObj, engine)
    if parentFrame and type(parentFrame.RefreshUI) == "function" then
        parentFrame:RefreshUI()
    elseif overlaysObj and engine and type(engine.GetSnapshot) == "function" then
        overlaysObj:Update(engine:GetSnapshot())
    end
end

local OverlaysMethods = {}
local OverlaysMeta = { __index = OverlaysMethods }

function Overlays.New(parentFrame, engine)
    local data = NS.Data or {}
    local heroOrder = data.HeroOrder or {}
    local heroes = data.Heroes or {}
    local blessingOrder = data.BlessingOrder or {}
    local blessings = data.Blessings or {}

    local overlayRoot = CreateFrame("Frame", nil, parentFrame)
    overlayRoot:SetAllPoints(parentFrame)
    overlayRoot:SetFrameLevel((parentFrame.GetFrameLevel and parentFrame:GetFrameLevel() or 1) + 10)

    local template = Compat.HasBackdropTemplate() and "BackdropTemplate" or nil
    local initialHero = (engine and engine.db and engine.db.selectedHero) or heroOrder[1] or "windshaper"

    local inst = {
        parentFrame = parentFrame,
        engine = engine,
        root = overlayRoot,
        selectedHeroId = initialHero,
        _lastPhase = nil,
        _lastMenuGold = -1,
        _lastMenuHero = nil,
    }

    -- ========================================================================
    -- 1. MENU PANEL (Hero Select + Legacy Meta-Shop + High Scores + Start)
    -- ========================================================================
    local menuPanel = CreateFrame("Frame", nil, overlayRoot, template)
    menuPanel:SetPoint("TOPLEFT", overlayRoot, "TOPLEFT", 18, -36)
    menuPanel:SetPoint("BOTTOMRIGHT", overlayRoot, "BOTTOMRIGHT", -18, 18)
    applyBackdrop(menuPanel, 0.05, 0.06, 0.10, 0.95, 0.80, 0.64, 0.22, 1.0)

    local menuTitle = menuPanel:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
    menuTitle:SetPoint("TOP", menuPanel, "TOP", 0, -14)
    menuTitle:SetTextColor(1.0, 0.84, 0.28, 1.0)
    menuTitle:SetText("WoW Forever Survivor")

    local menuSubtitle = menuPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    menuSubtitle:SetPoint("TOP", menuTitle, "BOTTOM", 0, -4)
    menuSubtitle:SetText("Select your Azeroth Hero, invest in Legacy Blessings, and survive the Burning Legion.")

    local menuStatsFs = menuPanel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    menuStatsFs:SetPoint("TOP", menuSubtitle, "BOTTOM", 0, -6)
    menuStatsFs:SetTextColor(0.95, 0.88, 0.55, 1.0)
    menuStatsFs:SetText("Legacy Gold: 0  |  Best Run: 00:00 (0 Slain)")

    local heroSectionTitle = menuPanel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    heroSectionTitle:SetPoint("TOPLEFT", menuPanel, "TOPLEFT", 18, -74)
    heroSectionTitle:SetText("Select Hero")

    local heroCards = {}
    local maxHeroCards = math_max(6, #heroOrder)
    for i = 1, maxHeroCards do
        local hid = heroOrder[i]
        local hDef = hid and heroes[hid] or nil
        local colIdx = (i - 1) % 2
        local rowIdx = math_floor((i - 1) / 2)

        local btn = createStyledButton(menuPanel, 184, 62, (hDef and hDef.name) or "Azeroth Hero", "GameFontNormalSmall")
        btn:SetPoint("TOPLEFT", heroSectionTitle, "BOTTOMLEFT", colIdx * 192, -8 - rowIdx * 68)
        local btnFs = btn:GetFontString()
        if btnFs then
            btnFs:ClearAllPoints()
            btnFs:SetPoint("TOPLEFT", btn, "TOPLEFT", 42, -8)
            btnFs:SetPoint("RIGHT", btn, "RIGHT", -6, 0)
            btnFs:SetJustifyH("LEFT")
        end

        local iconTex = btn:CreateTexture(nil, "ARTWORK")
        iconTex:SetSize(28, 28)
        iconTex:SetPoint("TOPLEFT", btn, "TOPLEFT", 8, -8)
        if hDef then
            local col = hDef.color or {}
            local icon, r, g, b, a = Compat.IconOrColor(hDef.icon, col[1], col[2], col[3], col[4])
            if icon then
                iconTex:SetTexture(icon)
                iconTex:SetVertexColor(r, g, b, a)
            else
                iconTex:SetColorTexture(r, g, b, a)
            end
        else
            iconTex:SetColorTexture(0.35, 0.78, 0.95, 1.0)
        end

        local subFs = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        subFs:SetPoint("TOPLEFT", btn, "TOPLEFT", 42, -24)
        subFs:SetPoint("RIGHT", btn, "RIGHT", -6, 0)
        subFs:SetJustifyH("LEFT")
        subFs:SetText((hDef and hDef.perkName) or "Class Trait")

        local facFs = btn:CreateFontString(nil, "OVERLAY", "GameFontDisable")
        facFs:SetPoint("TOPLEFT", btn, "TOPLEFT", 42, -40)
        facFs:SetText((hDef and hDef.faction) or "Azeroth")

        if not hDef then
            btn:Hide()
        else
            btn:SetScript("OnClick", function()
                inst.selectedHeroId = hid
                if engine and type(engine.db) == "table" then
                    engine.db.selectedHero = hid
                end
                refreshParent(parentFrame, inst, engine)
            end)
        end

        heroCards[i] = {
            heroId = hid,
            btn = btn,
            subFs = subFs,
            facFs = facFs,
        }
    end

    local heroDetailTitle = menuPanel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    heroDetailTitle:SetPoint("TOPLEFT", heroSectionTitle, "BOTTOMLEFT", 0, -220)
    heroDetailTitle:SetTextColor(1.0, 0.88, 0.45, 1.0)
    heroDetailTitle:SetText("Kaelen Windshaper - Zephras Isle")

    local heroDetailDesc = menuPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    heroDetailDesc:SetPoint("TOPLEFT", heroDetailTitle, "BOTTOMLEFT", 0, -4)
    heroDetailDesc:SetWidth(376)
    heroDetailDesc:SetJustifyH("LEFT")
    heroDetailDesc:SetText("Tempest Surge: +12% attack cadence and high Zephras gale agility.")

    local startBtn = createStyledButton(menuPanel, 220, 38, "Start Survival Run", "GameFontNormalLarge")
    startBtn:SetPoint("BOTTOMLEFT", menuPanel, "BOTTOMLEFT", 90, 16)
    if type(startBtn.SetBackdropColor) == "function" then
        startBtn:SetBackdropColor(0.16, 0.42, 0.22, 0.98)
        startBtn:SetBackdropBorderColor(0.92, 0.78, 0.28, 1.0)
    end
    startBtn:SetScript("OnClick", function()
        if engine and type(engine.StartRun) == "function" then
            engine:StartRun(inst.selectedHeroId)
        end
        refreshParent(parentFrame, inst, engine)
    end)

    -- Legacy Meta-Shop (Right column)
    local shopTitle = menuPanel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    shopTitle:SetPoint("TOPRIGHT", menuPanel, "TOPRIGHT", -220, -74)
    shopTitle:SetTextColor(1.0, 0.84, 0.30, 1.0)
    shopTitle:SetText("Legacy System Blessings")

    local blessingRows = {}
    local maxBlessings = math_max(8, #blessingOrder)
    for i = 1, maxBlessings do
        local bid = blessingOrder[i]
        local bDef = bid and blessings[bid] or nil

        local rowFrame = CreateFrame("Frame", nil, menuPanel, template)
        rowFrame:SetSize(380, 44)
        rowFrame:SetPoint("TOPRIGHT", menuPanel, "TOPRIGHT", -18, -96 - (i - 1) * 48)
        applyBackdrop(rowFrame, 0.09, 0.11, 0.16, 0.92, 0.45, 0.38, 0.20, 0.85)

        local bIcon = rowFrame:CreateTexture(nil, "ARTWORK")
        bIcon:SetSize(24, 24)
        bIcon:SetPoint("LEFT", rowFrame, "LEFT", 8, 0)
        if bDef then
            local col = bDef.color or {}
            local icon, r, g, b, a = Compat.IconOrColor(bDef.icon, col[1], col[2], col[3], col[4])
            if icon then
                bIcon:SetTexture(icon)
                bIcon:SetVertexColor(r, g, b, a)
            else
                bIcon:SetColorTexture(r, g, b, a)
            end
        end

        local nameFs = rowFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        nameFs:SetPoint("TOPLEFT", rowFrame, "TOPLEFT", 38, -6)
        nameFs:SetText((bDef and bDef.name) or "Legacy Blessing")

        local descFs = rowFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        descFs:SetPoint("BOTTOMLEFT", rowFrame, "BOTTOMLEFT", 38, 6)
        descFs:SetWidth(240)
        descFs:SetJustifyH("LEFT")
        descFs:SetText((bDef and bDef.description) or "Legacy empowerment")

        local buyBtn = createStyledButton(rowFrame, 84, 28, "Rank 0", "GameFontHighlightSmall")
        buyBtn:SetPoint("RIGHT", rowFrame, "RIGHT", -8, 0)

        if not bDef then
            rowFrame:Hide()
        else
            buyBtn:SetScript("OnClick", function()
                if engine and type(engine.PurchaseBlessing) == "function" then
                    engine:PurchaseBlessing(bid)
                end
                inst._lastMenuGold = -1
                refreshParent(parentFrame, inst, engine)
            end)
        end

        blessingRows[i] = {
            blessingId = bid,
            frame = rowFrame,
            nameFs = nameFs,
            descFs = descFs,
            buyBtn = buyBtn,
        }
    end
    menuPanel:Hide()

    -- ========================================================================
    -- 2. LEVEL_UP DRAFT PANEL
    -- ========================================================================
    local levelUpPanel = CreateFrame("Frame", nil, overlayRoot, template)
    levelUpPanel:SetSize(660, 320)
    levelUpPanel:SetPoint("CENTER", overlayRoot, "CENTER", 0, 0)
    applyBackdrop(levelUpPanel, 0.05, 0.07, 0.12, 0.96, 0.90, 0.72, 0.25, 1.0)

    local luTitle = levelUpPanel:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
    luTitle:SetPoint("TOP", levelUpPanel, "TOP", 0, -16)
    luTitle:SetTextColor(1.0, 0.88, 0.32, 1.0)
    luTitle:SetText("Level Up - Choose Your Blessing")

    local luSub = levelUpPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    luSub:SetPoint("TOP", luTitle, "BOTTOM", 0, -4)
    luSub:SetText("Click a card or press [1], [2], or [3] to claim your upgrade.")

    local choiceCards = {}
    for i = 1, 3 do
        local btn = createStyledButton(levelUpPanel, 196, 210, string_format("Upgrade %d", i), "GameFontNormal")
        btn:SetPoint("TOPLEFT", levelUpPanel, "TOPLEFT", 24 + (i - 1) * 208, -76)
        local btnFs = btn:GetFontString()
        if btnFs then
            btnFs:ClearAllPoints()
            btnFs:SetPoint("TOP", btn, "TOP", 0, -68)
            btnFs:SetWidth(176)
        end

        local hotkeyFs = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
        hotkeyFs:SetPoint("TOPLEFT", btn, "TOPLEFT", 10, -10)
        hotkeyFs:SetTextColor(1.0, 0.85, 0.30, 1.0)
        hotkeyFs:SetText(string_format("[%d]", i))

        local cIcon = btn:CreateTexture(nil, "ARTWORK")
        cIcon:SetSize(40, 40)
        cIcon:SetPoint("TOP", btn, "TOP", 0, -18)
        cIcon:SetColorTexture(0.35, 0.75, 0.95, 1.0)

        local kindFs = btn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        kindFs:SetPoint("TOP", btn, "TOP", 0, -98)
        kindFs:SetTextColor(0.55, 0.88, 1.0, 1.0)
        kindFs:SetText("Blessing")

        local cDesc = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        cDesc:SetPoint("TOP", kindFs, "BOTTOM", 0, -10)
        cDesc:SetWidth(172)
        cDesc:SetJustifyH("CENTER")
        cDesc:SetText("Enhances your Azeroth arsenal.")

        btn:SetScript("OnClick", function()
            if engine and type(engine.SelectUpgrade) == "function" then
                engine:SelectUpgrade(i)
            end
            refreshParent(parentFrame, inst, engine)
        end)

        choiceCards[i] = {
            btn = btn,
            hotkeyFs = hotkeyFs,
            icon = cIcon,
            kindFs = kindFs,
            descFs = cDesc,
        }
    end
    levelUpPanel:Hide()

    -- ========================================================================
    -- 3. CHEST MODAL PANEL
    -- ========================================================================
    local chestPanel = CreateFrame("Frame", nil, overlayRoot, template)
    chestPanel:SetSize(420, 230)
    chestPanel:SetPoint("CENTER", overlayRoot, "CENTER", 0, 0)
    applyBackdrop(chestPanel, 0.08, 0.06, 0.04, 0.96, 0.95, 0.76, 0.25, 1.0)

    local chestTitle = chestPanel:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
    chestTitle:SetPoint("TOP", chestPanel, "TOP", 0, -18)
    chestTitle:SetTextColor(1.0, 0.84, 0.26, 1.0)
    chestTitle:SetText("Stronghold Supply Chest")

    local chestIcon = chestPanel:CreateTexture(nil, "ARTWORK")
    chestIcon:SetSize(44, 44)
    chestIcon:SetPoint("TOP", chestTitle, "BOTTOM", 0, -12)
    chestIcon:SetTexture("Interface\\Icons\\INV_Box_02")

    local chestDesc = chestPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    chestDesc:SetPoint("TOP", chestIcon, "BOTTOM", 0, -12)
    chestDesc:SetWidth(360)
    chestDesc:SetText("An elite champion dropped a Stronghold Supply Chest! Claim your evolution or Legacy Gold.")

    local chestClaimBtn = createStyledButton(chestPanel, 190, 34, "Claim Supply Chest", "GameFontNormal")
    chestClaimBtn:SetPoint("BOTTOM", chestPanel, "BOTTOM", 0, 18)
    chestClaimBtn:SetScript("OnClick", function()
        if engine and type(engine.ClaimChest) == "function" then
            engine:ClaimChest()
        end
        refreshParent(parentFrame, inst, engine)
    end)
    chestPanel:Hide()

    -- ========================================================================
    -- 4. PAUSE PANEL
    -- ========================================================================
    local pausePanel = CreateFrame("Frame", nil, overlayRoot, template)
    pausePanel:SetSize(320, 250)
    pausePanel:SetPoint("CENTER", overlayRoot, "CENTER", 0, 0)
    applyBackdrop(pausePanel, 0.05, 0.06, 0.10, 0.96, 0.78, 0.64, 0.24, 1.0)

    local pauseTitle = pausePanel:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
    pauseTitle:SetPoint("TOP", pausePanel, "TOP", 0, -18)
    pauseTitle:SetTextColor(1.0, 0.86, 0.35, 1.0)
    pauseTitle:SetText("Game Paused")

    local resumeBtn = createStyledButton(pausePanel, 210, 32, "Resume Run", "GameFontNormal")
    resumeBtn:SetPoint("TOP", pauseTitle, "BOTTOM", 0, -22)
    resumeBtn:SetScript("OnClick", function()
        if engine and type(engine.TogglePause) == "function" then
            engine:TogglePause()
        end
        refreshParent(parentFrame, inst, engine)
    end)

    local pauseModeBtn = createStyledButton(pausePanel, 210, 32, "Input: Keyboard", "GameFontNormal")
    pauseModeBtn:SetPoint("TOP", resumeBtn, "BOTTOM", 0, -10)
    pauseModeBtn:SetScript("OnClick", function()
        if parentFrame and type(parentFrame.GetInputMode) == "function" and type(parentFrame.SetInputMode) == "function" then
            local cur = parentFrame:GetInputMode()
            parentFrame:SetInputMode(cur == "mouse" and "keyboard" or "mouse")
        end
        refreshParent(parentFrame, inst, engine)
    end)

    local pauseRestartBtn = createStyledButton(pausePanel, 210, 32, "Restart Run", "GameFontNormal")
    pauseRestartBtn:SetPoint("TOP", pauseModeBtn, "BOTTOM", 0, -10)
    pauseRestartBtn:SetScript("OnClick", function()
        if engine and type(engine.RestartRun) == "function" then
            engine:RestartRun()
        end
        refreshParent(parentFrame, inst, engine)
    end)

    local pauseMenuBtn = createStyledButton(pausePanel, 210, 32, "Hero Select", "GameFontNormal")
    pauseMenuBtn:SetPoint("TOP", pauseRestartBtn, "BOTTOM", 0, -10)
    pauseMenuBtn:SetScript("OnClick", function()
        if engine and type(engine.ReturnToMenu) == "function" then
            engine:ReturnToMenu()
        end
        refreshParent(parentFrame, inst, engine)
    end)
    pausePanel:Hide()

    -- ========================================================================
    -- 5. VICTORY / GAME_OVER PANEL
    -- ========================================================================
    local endPanel = CreateFrame("Frame", nil, overlayRoot, template)
    endPanel:SetSize(460, 340)
    endPanel:SetPoint("CENTER", overlayRoot, "CENTER", 0, 0)
    applyBackdrop(endPanel, 0.06, 0.06, 0.10, 0.96, 0.85, 0.65, 0.25, 1.0)

    local endTitle = endPanel:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
    endTitle:SetPoint("TOP", endPanel, "TOP", 0, -18)
    endTitle:SetText("Defeat - Fallen in Azeroth")

    local endSummaryFs = endPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    endSummaryFs:SetPoint("TOP", endTitle, "BOTTOM", 0, -12)
    endSummaryFs:SetWidth(420)
    endSummaryFs:SetText("Survived 00:00  |  Level 1  |  0 Slain  |  +0 Legacy Gold")

    local endDamageHeader = endPanel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    endDamageHeader:SetPoint("TOP", endSummaryFs, "BOTTOM", 0, -14)
    endDamageHeader:SetText("Arsenal Damage Breakdown")

    local endWeaponLines = {}
    for i = 1, 6 do
        local fs = endPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        fs:SetPoint("TOP", endDamageHeader, "BOTTOM", 0, -6 - (i - 1) * 18)
        fs:SetText("")
        fs:Hide()
        endWeaponLines[i] = fs
    end

    local playAgainBtn = createStyledButton(endPanel, 160, 34, "Play Again", "GameFontNormal")
    playAgainBtn:SetPoint("BOTTOMLEFT", endPanel, "BOTTOMLEFT", 48, 20)
    playAgainBtn:SetScript("OnClick", function()
        if engine and type(engine.RestartRun) == "function" then
            engine:RestartRun()
        end
        refreshParent(parentFrame, inst, engine)
    end)

    local endMenuBtn = createStyledButton(endPanel, 160, 34, "Hero Select", "GameFontNormal")
    endMenuBtn:SetPoint("BOTTOMRIGHT", endPanel, "BOTTOMRIGHT", -48, 20)
    endMenuBtn:SetScript("OnClick", function()
        if engine and type(engine.ReturnToMenu) == "function" then
            engine:ReturnToMenu()
        end
        refreshParent(parentFrame, inst, engine)
    end)
    endPanel:Hide()

    inst.menuPanel = menuPanel
    inst.menuStatsFs = menuStatsFs
    inst.heroCards = heroCards
    inst.heroDetailTitle = heroDetailTitle
    inst.heroDetailDesc = heroDetailDesc
    inst.blessingRows = blessingRows
    inst.levelUpPanel = levelUpPanel
    inst.choiceCards = choiceCards
    inst.chestPanel = chestPanel
    inst.chestDesc = chestDesc
    inst.pausePanel = pausePanel
    inst.pauseModeBtn = pauseModeBtn
    inst.endPanel = endPanel
    inst.endTitle = endTitle
    inst.endSummaryFs = endSummaryFs
    inst.endWeaponLines = endWeaponLines

    setmetatable(inst, OverlaysMeta)
    return inst
end

function OverlaysMethods:_updateMenu(snap)
    local data = NS.Data or {}
    local heroes = data.Heroes or {}
    local blessings = data.Blessings or {}
    local db = self.engine and type(self.engine.db) == "table" and self.engine.db or nil

    local gold = math_floor(sanitizeNum((db and db.gold) or (snap.player and snap.player.gold), 0))
    if db and type(db.selectedHero) == "string" and heroes[db.selectedHero] then
        self.selectedHeroId = db.selectedHero
    end

    local best = db and type(db.bestRun) == "table" and db.bestRun or nil
    local bestTime = best and best.time or 0
    local bestKills = math_floor(sanitizeNum(best and best.kills, 0))

    self.menuStatsFs:SetText(string_format(
        "Legacy Gold: %d  |  Best Run: %s (%d Slain)",
        gold,
        formatMMSS(bestTime),
        bestKills
    ))

    for i = 1, #self.heroCards do
        local card = self.heroCards[i]
        local hDef = card.heroId and heroes[card.heroId] or nil
        if hDef then
            local selected = (card.heroId == self.selectedHeroId)
            if type(card.btn.SetBackdropColor) == "function" then
                if selected then
                    card.btn:SetBackdropColor(0.24, 0.28, 0.16, 0.98)
                    card.btn:SetBackdropBorderColor(1.0, 0.84, 0.25, 1.0)
                else
                    card.btn:SetBackdropColor(0.12, 0.14, 0.20, 0.92)
                    card.btn:SetBackdropBorderColor(0.48, 0.44, 0.30, 0.85)
                end
            end
        end
    end

    local selHero = heroes[self.selectedHeroId]
    if selHero then
        local wName = (data.Weapons and selHero.startingWeapon and data.Weapons[selHero.startingWeapon] and data.Weapons[selHero.startingWeapon].name)
            or selHero.startingWeapon or "Class Armament"
        self.heroDetailTitle:SetText(string_format("%s - %s", selHero.name, selHero.title or "Azeroth"))
        self.heroDetailDesc:SetText(string_format(
            "Weapon: %s  |  %s: %s\n%s",
            wName,
            selHero.perkName or "Heroic Perk",
            selHero.perkDesc or "",
            selHero.lore or ""
        ))
    end

    local dbBlessings = db and type(db.blessings) == "table" and db.blessings or nil
    for i = 1, #self.blessingRows do
        local row = self.blessingRows[i]
        local bDef = row.blessingId and blessings[row.blessingId] or nil
        if bDef then
            local rank = math_floor(sanitizeNum(dbBlessings and dbBlessings[row.blessingId], 0))
            local maxRank = math_floor(sanitizeNum(bDef.maxRank, 5))
            row.nameFs:SetText(string_format("%s (%d/%d)", bDef.name, rank, maxRank))
            if rank >= maxRank then
                row.buyBtn:SetText("Maxed")
                row.buyBtn:Disable()
            else
                local cost = (bDef.baseCost or 0) + (bDef.costStep or 0) * rank
                row.buyBtn:SetText(string_format("%d Gold", cost))
                if gold >= cost then
                    row.buyBtn:Enable()
                else
                    row.buyBtn:Disable()
                end
            end
        end
    end
end

function OverlaysMethods:_updateLevelUp(snap)
    local choices = type(snap.choices) == "table" and snap.choices or {}
    for i = 1, 3 do
        local card = self.choiceCards[i]
        local ch = choices[i]
        if type(ch) == "table" then
            local name = type(ch.name) == "string" and ch.name ~= "" and ch.name or "Azeroth Blessing"
            local desc = type(ch.description) == "string" and ch.description ~= "" and ch.description or "Empowers your survival arsenal."
            local kind = type(ch.kind) == "string" and ch.kind or "upgrade"
            local rankLabel = "Blessing"
            if kind == "evolution" then
                rankLabel = "Evolution"
            elseif kind == "weapon" then
                rankLabel = string_format("Weapon Rank %d", math_floor(sanitizeNum(ch.rank, 1)))
            elseif kind == "passive" then
                rankLabel = string_format("Passive Rank %d", math_floor(sanitizeNum(ch.rank, 1)))
            elseif kind == "gold" then
                rankLabel = "Legacy Gold"
            elseif kind == "heal" then
                rankLabel = "Restoration"
            end
            card.btn:SetText(name)
            card.kindFs:SetText(rankLabel)
            card.descFs:SetText(desc)

            local col = ch.color
            local cr, cg, cb = 0.45, 0.78, 1.0
            if type(col) == "table" then
                cr = col[1] or cr; cg = col[2] or cg; cb = col[3] or cb
            end
            local icon, r, g, b, a = Compat.IconOrColor(ch.icon, cr, cg, cb, 1.0)
            if icon then
                card.icon:SetTexture(icon)
                card.icon:SetVertexColor(r, g, b, a)
            else
                card.icon:SetColorTexture(r, g, b, a)
            end
            card.btn:Show()
        else
            card.btn:Hide()
        end
    end
end

function OverlaysMethods:_updateChest(snap)
    local reward = type(snap.chestReward) == "table" and snap.chestReward or nil
    if reward and type(reward.name) == "string" then
        self.chestDesc:SetText(string_format(
            "Stronghold Spoils Ready: %s\n%s",
            reward.name,
            type(reward.description) == "string" and reward.description or "Click below to claim your Stronghold Supply Chest."
        ))
    else
        self.chestDesc:SetText("An elite champion dropped a Stronghold Supply Chest! Claim your weapon evolution, upgrade, or Legacy Gold.")
    end
end

function OverlaysMethods:_updatePause()
    local mode = "keyboard"
    if self.parentFrame and type(self.parentFrame.GetInputMode) == "function" then
        mode = self.parentFrame:GetInputMode()
    end
    self.pauseModeBtn:SetText(mode == "mouse" and "Input: Mouse-Follow" or "Input: Keyboard")
end

function OverlaysMethods:_updateEnd(snap, isVictory)
    if isVictory then
        self.endTitle:SetTextColor(1.0, 0.86, 0.25, 1.0)
        self.endTitle:SetText("Victory at Hyjal Summit!")
    else
        self.endTitle:SetTextColor(0.95, 0.30, 0.30, 1.0)
        self.endTitle:SetText("Defeat - Fallen in Azeroth")
    end

    local summary = type(snap.summary) == "table" and snap.summary or nil
    local hudData = type(snap.hud) == "table" and snap.hud or nil
    local p = type(snap.player) == "table" and snap.player or nil

    local elapsed = (summary and summary.elapsed) or (hudData and hudData.elapsed) or 0
    local kills = math_floor(sanitizeNum((summary and summary.kills) or (hudData and hudData.kills), 0))
    local level = math_floor(sanitizeNum((summary and summary.level) or (p and p.level) or (hudData and hudData.level), 1))
    local goldEarned = math_floor(sanitizeNum((summary and summary.goldEarned) or (hudData and hudData.goldEarned), 0))

    self.endSummaryFs:SetText(string_format(
        "Survived %s  |  Level %d  |  %d Slain  |  +%d Legacy Gold",
        formatMMSS(elapsed),
        level,
        kills,
        goldEarned
    ))

    local weapons = p and type(p.weapons) == "table" and p.weapons or nil
    local wCount = weapons and math_min(6, #weapons) or 0
    for i = 1, wCount do
        local w = weapons[i]
        local fs = self.endWeaponLines[i]
        if type(w) == "table" then
            local wName = type(w.name) == "string" and w.name ~= "" and w.name or (type(w.id) == "string" and w.id or "Weapon")
            local dmg = math_floor(sanitizeNum(w.totalDamage, 0))
            fs:SetText(string_format("%s (Rank %d): %d damage", wName, math_floor(sanitizeNum(w.rank, 1)), dmg))
            fs:Show()
        else
            fs:SetText("")
            fs:Hide()
        end
    end
    for i = wCount + 1, 6 do
        local fs = self.endWeaponLines[i]
        fs:SetText("")
        fs:Hide()
    end
end

function OverlaysMethods:Update(snap)
    if type(snap) ~= "table" then
        return
    end

    local phase = snap.phase or "MENU"

    if phase == "PLAYING" then
        if self._lastPhase ~= "PLAYING" then
            self._lastPhase = "PLAYING"
            self.menuPanel:Hide()
            self.levelUpPanel:Hide()
            self.chestPanel:Hide()
            self.pausePanel:Hide()
            self.endPanel:Hide()
        end
        return
    end

    if phase ~= self._lastPhase then
        self.menuPanel:Hide()
        self.levelUpPanel:Hide()
        self.chestPanel:Hide()
        self.pausePanel:Hide()
        self.endPanel:Hide()
    end

    if phase == "MENU" then
        local db = self.engine and type(self.engine.db) == "table" and self.engine.db or nil
        local gold = math_floor(sanitizeNum((db and db.gold) or (snap.player and snap.player.gold), 0))
        local curHero = (db and db.selectedHero) or self.selectedHeroId
        if self._lastPhase ~= "MENU" or gold ~= self._lastMenuGold or curHero ~= self._lastMenuHero then
            self._lastMenuGold = gold
            self._lastMenuHero = curHero
            self:_updateMenu(snap)
        end
        self.menuPanel:Show()
    elseif phase == "LEVEL_UP" then
        self:_updateLevelUp(snap)
        self.levelUpPanel:Show()
    elseif phase == "CHEST" then
        self:_updateChest(snap)
        self.chestPanel:Show()
    elseif phase == "PAUSED" then
        self:_updatePause()
        self.pausePanel:Show()
    elseif phase == "VICTORY" or phase == "GAME_OVER" then
        if self._lastPhase ~= phase then
            self:_updateEnd(snap, phase == "VICTORY")
        end
        self.endPanel:Show()
    end

    self._lastPhase = phase
end
