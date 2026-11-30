local addonName, NS = ...
if type(NS) ~= "table" then
    NS = {}
end
NS.UI = NS.UI or {}
NS.UI.ArenaFrame = {}
local ArenaFrame = NS.UI.ArenaFrame

local Compat = NS.Compat

local type = type
local tonumber = tonumber
local pcall = pcall
local math_floor = math.floor
local math_max = math.max
local string_upper = string.upper

local GRID_CELL = 80
local NUM_GRID_V = 14
local NUM_GRID_H = 10
local BORDER_WARN_DIST = 340

local function playEventSounds(engine, events)
    if type(events) ~= "table" or #events == 0 then
        return
    end
    local soundEnabled = true
    if engine and type(engine.db) == "table" and type(engine.db.settings) == "table" then
        soundEnabled = (engine.db.settings.soundEnabled ~= false)
    end
    if not soundEnabled then
        return
    end

    local playedLevel = false
    local playedChest = false
    local playedUpgrade = false
    local playedWave = false
    local playedEnd = false

    for i = 1, #events do
        local ev = events[i]
        if type(ev) == "table" then
            local k = ev.kind
            if k == "level_up" and not playedLevel then
                playedLevel = true
                Compat.SafePlaySound("LEVELUPSOUND")
            elseif (k == "chest_open" or k == "chest_claimed") and not playedChest then
                playedChest = true
                Compat.SafePlaySound("UI_EPICLOOT_TOAST")
            elseif k == "upgrade_selected" and not playedUpgrade then
                playedUpgrade = true
                Compat.SafePlaySound("IG_MAINMENU_OPTION_CHECKBOX_ON")
            elseif k == "wave_announce" and not playedWave then
                playedWave = true
                Compat.SafePlaySound("RAID_WARNING")
            elseif k == "victory" and not playedEnd then
                playedEnd = true
                Compat.SafePlaySound("ACHIEVEMENT_MENU_OPEN")
            elseif k == "game_over" and not playedEnd then
                playedEnd = true
                Compat.SafePlaySound("UI_GARRISON_MISSION_COMPLETE_ENCOUNTER_FAIL")
            end
        end
    end
end

function ArenaFrame.New(engine)
    local template = Compat.HasBackdropTemplate() and "BackdropTemplate" or nil
    local frame = CreateFrame("Frame", "WoWForeverSurvivorFrame", UIParent, template)
    frame:SetSize(860, 620)
    frame:SetFrameStrata("HIGH")
    frame:SetClipsChildren(true)
    frame:SetMovable(true)
    frame:SetClampedToScreen(true)
    frame:EnableMouse(true)
    frame:EnableKeyboard(true)
    Compat.SafeSetPropagateKeyboard(frame, false)

    local dbSettings = engine and type(engine.db) == "table" and type(engine.db.settings) == "table" and engine.db.settings or nil
    local scale = dbSettings and type(dbSettings.scale) == "number" and Compat.Clamp(dbSettings.scale, 0.5, 2.0) or 1.0
    frame:SetScale(scale)

    local winPos = dbSettings and type(dbSettings.windowPos) == "table" and dbSettings.windowPos or nil
    if winPos and type(winPos.x) == "number" and type(winPos.y) == "number" then
        frame:SetPoint(
            type(winPos.point) == "string" and winPos.point or "CENTER",
            UIParent,
            type(winPos.relPoint) == "string" and winPos.relPoint or "CENTER",
            winPos.x,
            winPos.y
        )
    else
        frame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
    end

    if type(frame.SetBackdrop) == "function" then
        frame:SetBackdrop({
            bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
            edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
            tile = true, tileSize = 32, edgeSize = 16,
            insets = { left = 4, right = 4, top = 4, bottom = 4 },
        })
        frame:SetBackdropColor(0.05, 0.06, 0.09, 0.94)
        frame:SetBackdropBorderColor(0.78, 0.62, 0.24, 1.0)
    end

    -- Scrolling arena background grid lines
    local gridV = {}
    for i = 1, NUM_GRID_V do
        local line = frame:CreateTexture(nil, "BACKGROUND")
        line:SetSize(1, 640)
        line:SetColorTexture(0.20, 0.25, 0.34, 0.26)
        gridV[i] = line
    end

    local gridH = {}
    for i = 1, NUM_GRID_H do
        local line = frame:CreateTexture(nil, "BACKGROUND")
        line:SetSize(880, 1)
        line:SetColorTexture(0.20, 0.25, 0.34, 0.26)
        gridH[i] = line
    end

    -- Arena boundary warning glow bars near +-1200
    local warnLeft = frame:CreateTexture(nil, "BACKGROUND")
    warnLeft:SetSize(8, 620)
    warnLeft:SetPoint("LEFT", frame, "LEFT", 4, 0)
    warnLeft:SetColorTexture(0.95, 0.22, 0.18, 0.50)
    warnLeft:Hide()

    local warnRight = frame:CreateTexture(nil, "BACKGROUND")
    warnRight:SetSize(8, 620)
    warnRight:SetPoint("RIGHT", frame, "RIGHT", -4, 0)
    warnRight:SetColorTexture(0.95, 0.22, 0.18, 0.50)
    warnRight:Hide()

    local warnTop = frame:CreateTexture(nil, "BACKGROUND")
    warnTop:SetSize(860, 8)
    warnTop:SetPoint("TOP", frame, "TOP", 0, -4)
    warnTop:SetColorTexture(0.95, 0.22, 0.18, 0.50)
    warnTop:Hide()

    local warnBottom = frame:CreateTexture(nil, "BACKGROUND")
    warnBottom:SetSize(860, 8)
    warnBottom:SetPoint("BOTTOM", frame, "BOTTOM", 0, 4)
    warnBottom:SetColorTexture(0.95, 0.22, 0.18, 0.50)
    warnBottom:Hide()

    local poolRenderer = NS.UI.PoolRenderer.New(frame)
    local hud = NS.UI.HUD.New(frame, engine)
    local overlays = NS.UI.Overlays.New(frame, engine)

    local heldKeys = {}
    local inputTbl = {
        moveX = 0,
        moveY = 0,
        mouseActive = false,
        targetX = 0,
        targetY = 0,
    }

    frame._engine = engine
    frame._poolRenderer = poolRenderer
    frame._hud = hud
    frame._overlays = overlays
    frame._inputMode = (dbSettings and dbSettings.inputMode == "mouse") and "mouse" or "keyboard"

    local function updateScrollingGrid(px, py, arenaWidth, arenaHeight)
        local offX = -(px % GRID_CELL)
        local offY = -(py % GRID_CELL)
        local halfV = math_floor(NUM_GRID_V * 0.5)
        for i = 1, NUM_GRID_V do
            local x = (i - halfV - 0.5) * GRID_CELL + offX
            local line = gridV[i]
            line:ClearAllPoints()
            line:SetPoint("CENTER", frame, "CENTER", x, 0)
        end
        local halfH = math_floor(NUM_GRID_H * 0.5)
        for i = 1, NUM_GRID_H do
            local y = (i - halfH - 0.5) * GRID_CELL + offY
            local line = gridH[i]
            line:ClearAllPoints()
            line:SetPoint("CENTER", frame, "CENTER", 0, y)
        end

        local halfArenaW = (arenaWidth or 2400) * 0.5
        local halfArenaH = (arenaHeight or 2400) * 0.5
        local distLeft = halfArenaW + px
        local distRight = halfArenaW - px
        local distBottom = halfArenaH + py
        local distTop = halfArenaH - py

        if distLeft < BORDER_WARN_DIST then
            warnLeft:SetAlpha(Compat.Clamp((BORDER_WARN_DIST - distLeft) / BORDER_WARN_DIST, 0.15, 0.85))
            warnLeft:Show()
        else
            warnLeft:Hide()
        end
        if distRight < BORDER_WARN_DIST then
            warnRight:SetAlpha(Compat.Clamp((BORDER_WARN_DIST - distRight) / BORDER_WARN_DIST, 0.15, 0.85))
            warnRight:Show()
        else
            warnRight:Hide()
        end
        if distTop < BORDER_WARN_DIST then
            warnTop:SetAlpha(Compat.Clamp((BORDER_WARN_DIST - distTop) / BORDER_WARN_DIST, 0.15, 0.85))
            warnTop:Show()
        else
            warnTop:Hide()
        end
        if distBottom < BORDER_WARN_DIST then
            warnBottom:SetAlpha(Compat.Clamp((BORDER_WARN_DIST - distBottom) / BORDER_WARN_DIST, 0.15, 0.85))
            warnBottom:Show()
        else
            warnBottom:Hide()
        end
    end

    function frame:SetInputMode(mode)
        local m = type(mode) == "string" and mode:lower() or "keyboard"
        if m ~= "mouse" then
            m = "keyboard"
        end
        self._inputMode = m
        if engine and type(engine.db) == "table" and type(engine.db.settings) == "table" then
            engine.db.settings.inputMode = m
        end
    end

    function frame:GetInputMode()
        return self._inputMode or "keyboard"
    end

    function frame:Toggle()
        if self:IsShown() then
            self:Hide()
        else
            self:Show()
        end
    end

    function frame:ClearHeldKeys()
        Compat.Wipe(heldKeys)
    end

    function frame:RefreshUI()
        if not engine then
            return
        end
        local events = engine:ConsumeEvents()
        local snap = engine:GetSnapshot()
        if type(snap) ~= "table" then
            return
        end
        local p = snap.player
        local ar = snap.arena
        updateScrollingGrid(p and p.x or 0, p and p.y or 0, ar and ar.width or 2400, ar and ar.height or 2400)

        if snap.phase == "MENU" then
            poolRenderer:Reset()
        else
            poolRenderer:Render(snap, events)
        end
        hud:Update(snap)
        overlays:Update(snap)
        playEventSounds(engine, events)
    end

    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", function(self)
        if self:IsMovable() then
            self:StartMoving()
        end
    end)
    frame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        if engine and type(engine.db) == "table" and type(engine.db.settings) == "table" and type(self.GetPoint) == "function" then
            local pt, _, relPt, x, y = self:GetPoint(1)
            if type(x) == "number" and type(y) == "number" then
                engine.db.settings.windowPos = {
                    point = type(pt) == "string" and pt or "CENTER",
                    relPoint = type(relPt) == "string" and relPt or "CENTER",
                    x = x,
                    y = y,
                }
            end
        end
    end)

    frame:SetScript("OnKeyDown", function(self, key)
        if Compat.IsChatActive() then
            return
        end
        Compat.SafeSetPropagateKeyboard(self, false)
        local k = type(key) == "string" and string_upper(key) or ""
        if k == "" then
            return
        end

        local snap = engine and engine:GetSnapshot() or nil
        local phase = snap and snap.phase or "MENU"

        if phase == "LEVEL_UP" and (k == "1" or k == "2" or k == "3") then
            engine:SelectUpgrade(tonumber(k))
            self:RefreshUI()
            return
        end

        if phase == "CHEST" and (k == "SPACE" or k == "ENTER") then
            engine:ClaimChest()
            self:RefreshUI()
            return
        end

        if k == "ESCAPE" then
            if phase == "PLAYING" or phase == "PAUSED" then
                engine:TogglePause()
                self:RefreshUI()
            elseif phase == "MENU" then
                self:Hide()
            end
            return
        end

        if k == "W" or k == "A" or k == "S" or k == "D"
            or k == "UP" or k == "DOWN" or k == "LEFT" or k == "RIGHT" then
            local isPropagating = false
            if type(self.GetPropagateKeyboardInput) == "function" then
                local okProp, propVal = pcall(self.GetPropagateKeyboardInput, self)
                if okProp and propVal then
                    isPropagating = true
                end
            end
            if not isPropagating then
                heldKeys[k] = true
            end
        end
    end)

    frame:SetScript("OnKeyUp", function(self, key)
        local k = type(key) == "string" and string_upper(key) or ""
        if k ~= "" then
            heldKeys[k] = nil
        end
    end)

    frame:SetScript("OnShow", function(self)
        Compat.SafeSetPropagateKeyboard(self, false)
        self:RefreshUI()
    end)

    frame:SetScript("OnHide", function(self)
        Compat.Wipe(heldKeys)
    end)

    frame:SetScript("OnUpdate", function(self, elapsed)
        if not self:IsVisible() then
            return
        end

        if type(elapsed) == "number" and elapsed > 0 then
            local dt = Compat.Clamp(elapsed, 0, 0.05)
            local mx, my = 0, 0
            local mouseActive = false
            local tx, ty = 0, 0

            if not Compat.IsChatActive() then
                if heldKeys["W"] or heldKeys["UP"] then my = my + 1 end
                if heldKeys["S"] or heldKeys["DOWN"] then my = my - 1 end
                if heldKeys["D"] or heldKeys["RIGHT"] then mx = mx + 1 end
                if heldKeys["A"] or heldKeys["LEFT"] then mx = mx - 1 end

                if mx == 0 and my == 0 and self._inputMode == "mouse" and type(GetCursorPosition) == "function" then
                    local curX, curY = GetCursorPosition()
                    local es = (type(self.GetEffectiveScale) == "function" and self:GetEffectiveScale()) or 1
                    if type(es) ~= "number" or es <= 0 then
                        es = 1
                    end
                    local cx, cy = self:GetCenter()
                    cx = cx or 960
                    cy = cy or 540
                    local preSnap = engine:GetSnapshot()
                    local px = preSnap and preSnap.player and preSnap.player.x or 0
                    local py = preSnap and preSnap.player and preSnap.player.y or 0
                    tx = px + ((curX or 0) / es - cx)
                    ty = py + ((curY or 0) / es - cy)
                    mouseActive = true
                end
            else
                Compat.Wipe(heldKeys)
            end

            inputTbl.moveX = mx
            inputTbl.moveY = my
            inputTbl.mouseActive = mouseActive
            inputTbl.targetX = tx
            inputTbl.targetY = ty

            engine:Step(dt, inputTbl)
        end

        self:RefreshUI()
    end)

    frame:RefreshUI()
    return frame
end
