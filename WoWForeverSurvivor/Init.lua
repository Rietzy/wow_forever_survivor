local addonName, NS = ...
if type(NS) ~= "table" then
    NS = {}
end
NS.Init = NS.Init or {}
local Init = NS.Init

local type = type
local math_floor = math.floor
local tostring = tostring
local print = print

local engine = nil
local mainFrame = nil
local launcherBtn = nil
local eventFrame = nil
local slashRegistered = false

local function computeSeed()
    if type(GetTime) == "function" then
        local ok, t = pcall(GetTime)
        if ok and type(t) == "number" then
            return math_floor(t * 1000) + 17
        end
    end
    return 16001
end

local function registerSlashCommands()
    if slashRegistered then
        return
    end
    if type(SlashCmdList) == "table" then
        slashRegistered = true
        SLASH_WOWFOREVERSURVIVOR1 = "/wfs"
        SLASH_WOWFOREVERSURVIVOR2 = "/survivor"
        SlashCmdList["WOWFOREVERSURVIVOR"] = function(msg)
            Init.HandleSlashCommand(msg)
        end
    end
end

local function ensureEngine()
    if engine then
        return engine
    end
    local existing = WoWForeverSurvivorDB
    local savedMinimapPos = type(existing) == "table" and existing.minimapPos or nil
    local merged = NS.State.MergeDB(existing)
    if savedMinimapPos ~= nil and type(savedMinimapPos) ~= "function" then
        merged.minimapPos = savedMinimapPos
    end
    WoWForeverSurvivorDB = merged
    engine = NS.Engine.New(WoWForeverSurvivorDB, computeSeed())
    return engine
end

local function ensureUI()
    local eng = ensureEngine()
    if type(CreateFrame) ~= "function" then
        return nil
    end

    if not mainFrame and NS.UI and NS.UI.ArenaFrame and type(NS.UI.ArenaFrame.New) == "function" then
        mainFrame = NS.UI.ArenaFrame.New(eng)
        mainFrame:Hide()
    end

    if not launcherBtn then
        local g = type(_G) == "table" and _G or nil
        local parent = (g and g.Minimap) or UIParent
        local template = NS.Compat and NS.Compat.HasBackdropTemplate() and "BackdropTemplate" or nil
        launcherBtn = CreateFrame("Button", "WoWForeverSurvivorLauncherButton", parent, template)
        launcherBtn:SetSize(48, 22)
        if g and g.Minimap and parent == g.Minimap then
            launcherBtn:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", -6, -6)
        else
            launcherBtn:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -18, -18)
        end
        if type(launcherBtn.SetBackdrop) == "function" then
            launcherBtn:SetBackdrop({
                bgFile = "Interface\\Buttons\\WHITE8x8",
                edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
                tile = true, tileSize = 8, edgeSize = 10,
                insets = { left = 2, right = 2, top = 2, bottom = 2 },
            })
            launcherBtn:SetBackdropColor(0.12, 0.14, 0.22, 0.94)
            launcherBtn:SetBackdropBorderColor(0.85, 0.68, 0.24, 1.0)
        end
        launcherBtn:SetText("WFS")
        local fs = launcherBtn:GetFontString()
        if fs then
            fs:SetFontObject("GameFontNormalSmall")
            fs:SetTextColor(1.0, 0.88, 0.35, 1.0)
        end
        launcherBtn:SetScript("OnClick", function()
            if mainFrame then
                mainFrame:Toggle()
            end
        end)
        launcherBtn:Show()
    end

    return mainFrame
end

local function saveWindowPosition()
    if mainFrame and engine and type(engine.db) == "table" and type(engine.db.settings) == "table" then
        if type(mainFrame.GetPoint) == "function" then
            local pt, _, relPt, x, y = mainFrame:GetPoint(1)
            if type(x) == "number" and type(y) == "number" then
                engine.db.settings.windowPos = {
                    point = type(pt) == "string" and pt or "CENTER",
                    relPoint = type(relPt) == "string" and relPt or "CENTER",
                    x = x,
                    y = y,
                }
            end
        end
    end
end

function Init.GetEngine()
    return engine
end

function Init.GetMainFrame()
    return mainFrame
end

function Init.HandleSlashCommand(msg)
    ensureEngine()
    ensureUI()

    local cmd = ""
    if type(msg) == "string" then
        cmd = msg:match("^%s*(.-)%s*$"):lower()
    end

    if cmd == "" or cmd == "toggle" then
        if mainFrame then
            mainFrame:Toggle()
        end
    elseif cmd == "show" or cmd == "open" then
        if mainFrame then
            mainFrame:Show()
        end
    elseif cmd == "hide" or cmd == "close" then
        if mainFrame then
            mainFrame:Hide()
        end
    elseif cmd == "menu" then
        if engine then
            engine:ReturnToMenu()
        end
        if mainFrame then
            mainFrame:Show()
            mainFrame:RefreshUI()
        end
    elseif cmd == "reset" then
        if engine and type(engine.db) == "table" and type(engine.db.settings) == "table" then
            engine.db.settings.windowPos = nil
        end
        if mainFrame then
            mainFrame:ClearAllPoints()
            mainFrame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
            mainFrame:Show()
            mainFrame:RefreshUI()
        end
    elseif cmd == "help" then
        print("WoW Forever Survivor: /wfs or /survivor (toggle), 'show', 'hide', 'menu', 'reset', 'help'.")
    else
        print("WoW Forever Survivor: Unknown command '" .. tostring(cmd) .. "'. Try /wfs help.")
    end
end

if type(CreateFrame) == "function" then
    eventFrame = CreateFrame("Frame")
    eventFrame:RegisterEvent("ADDON_LOADED")
    eventFrame:RegisterEvent("PLAYER_LOGIN")
    eventFrame:RegisterEvent("PLAYER_REGEN_DISABLED")
    eventFrame:RegisterEvent("PLAYER_LOGOUT")
    eventFrame:SetScript("OnEvent", function(_, event, loadedName)
        if event == "ADDON_LOADED" then
            if loadedName == addonName then
                ensureEngine()
                registerSlashCommands()
            end
        elseif event == "PLAYER_LOGIN" then
            ensureEngine()
            registerSlashCommands()
            ensureUI()
        elseif event == "PLAYER_REGEN_DISABLED" then
            if mainFrame and type(mainFrame.ClearHeldKeys) == "function" then
                mainFrame:ClearHeldKeys()
            end
        elseif event == "PLAYER_LOGOUT" then
            saveWindowPosition()
        end
    end)
end
