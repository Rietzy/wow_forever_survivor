local totalPassed = 0
local totalFailed = 0
local currentSection = ""

local function section(name)
    currentSection = name
    io.write("\n=== " .. name .. " ===\n")
end

local function check(cond, msg)
    if cond then
        totalPassed = totalPassed + 1
    else
        totalFailed = totalFailed + 1
        io.stderr:write(string.format("FAIL [%s]: %s\n", currentSection, tostring(msg)))
    end
end

local function checkNear(actual, expected, eps, msg)
    eps = eps or 1e-6
    local ok = type(actual) == "number" and actual == actual and math.abs(actual - expected) <= eps
    if not ok then
        check(false, string.format("%s (expected %s, got %s)", tostring(msg), tostring(expected), tostring(actual)))
    else
        totalPassed = totalPassed + 1
    end
end

local function readAll(path)
    local f, err = io.open(path, "rb")
    if not f then
        return nil, err
    end
    local data = f:read("*a")
    f:close()
    return data
end

local function normalizePath(p)
    return (p:gsub("\\", "/"))
end

local function stripCommentsAndStrings(src)
    local out = {}
    local i = 1
    local len = #src
    while i <= len do
        local c = src:sub(i, i)
        if c == "-" and src:sub(i, i + 1) == "--" then
            if src:sub(i, i + 3) == "--[[" then
                local closeIdx = src:find("]]", i + 4, true)
                if closeIdx then
                    out[#out + 1] = " "
                    i = closeIdx + 2
                else
                    break
                end
            else
                local nl = src:find("\n", i + 2, true)
                if nl then
                    out[#out + 1] = "\n"
                    i = nl + 1
                else
                    break
                end
            end
        elseif c == "\"" or c == "'" then
            local quote = c
            i = i + 1
            while i <= len do
                local ch = src:sub(i, i)
                if ch == "\\" then
                    i = i + 2
                elseif ch == quote then
                    i = i + 1
                    break
                else
                    i = i + 1
                end
            end
            out[#out + 1] = " \"\" "
        elseif c == "[" then
            local slice = src:sub(i, math.min(i + 16, len))
            local eqs = slice:match("^%[(=*)%[")
            if eqs then
                local openLen = #eqs + 2
                local closePat = "]" .. eqs .. "]"
                local closeIdx = src:find(closePat, i + openLen, true)
                if closeIdx then
                    out[#out + 1] = " \"\" "
                    i = closeIdx + openLen
                else
                    out[#out + 1] = c
                    i = i + 1
                end
            else
                out[#out + 1] = c
                i = i + 1
            end
        else
            out[#out + 1] = c
            i = i + 1
        end
    end
    return table.concat(out)
end

-- ============================================================================
-- Section 1: .toc Manifest & Disk Integrity
-- ============================================================================
section("1. .toc Manifest & Disk Integrity")

local tocPath = "WoWForeverSurvivor/WoWForeverSurvivor.toc"
local tocRaw, tocErr = readAll(tocPath)
check(tocRaw ~= nil, "Able to read " .. tocPath .. ": " .. tostring(tocErr))

local tocFiles = {}
if tocRaw then
    check(tocRaw:sub(1, 3) ~= "\239\187\191", ".toc must not start with UTF-8 BOM")
    local hasInterface = false
    local hasAllowGameType = false
    local hasSavedVars = false
    for line in tocRaw:gmatch("[^\r\n]+") do
        local trimmed = line:match("^%s*(.-)%s*$")
        if trimmed:sub(1, 2) == "##" then
            local key, val = trimmed:match("^##%s*([^:]+):%s*(.*)$")
            if key == "Interface" and val == "16001" then
                hasInterface = true
            elseif key == "AllowLoadGameType" then
                if val:find("standard", 1, true) and val:find("camelot", 1, true) then
                    hasAllowGameType = true
                end
            elseif key == "SavedVariables" and val == "WoWForeverSurvivorDB" then
                hasSavedVars = true
            end
        elseif trimmed ~= "" and trimmed:sub(1, 1) ~= "#" then
            tocFiles[#tocFiles + 1] = normalizePath(trimmed)
        end
    end
    check(hasInterface, ".toc declares ## Interface: 16001")
    check(hasAllowGameType, ".toc declares ## AllowLoadGameType including standard and camelot")
    check(hasSavedVars, ".toc declares ## SavedVariables: WoWForeverSurvivorDB")
    check(#tocFiles >= 8, "M1+ .toc lists at least 8 files (got " .. tostring(#tocFiles) .. ")")
end

local tocFileSet = {}
for _, rel in ipairs(tocFiles) do
    local fullPath = "WoWForeverSurvivor/" .. rel
    tocFileSet[fullPath] = true
    local bytes = readAll(fullPath)
    check(bytes ~= nil, "Referenced .toc file exists on disk: " .. fullPath)
    if bytes then
        check(bytes:sub(1, 3) ~= "\239\187\191", "File has no UTF-8 BOM: " .. fullPath)
    end
end

local diskLuaFiles = {}
local pipe = io.popen('dir /b /s "WoWForeverSurvivor\\*.lua"')
if pipe then
    for line in pipe:lines() do
        local norm = normalizePath(line)
        local rel = norm:match("(WoWForeverSurvivor/.*)$")
        if rel then
            diskLuaFiles[#diskLuaFiles + 1] = rel
        end
    end
    pipe:close()
end
check(#diskLuaFiles > 0, "Discovered .lua files under WoWForeverSurvivor/")
for _, rel in ipairs(diskLuaFiles) do
    check(tocFileSet[rel] == true, "Disk .lua file is listed in .toc (no extra files): " .. rel)
end

-- ============================================================================
-- Section 2: Lua 5.1 Syntax & Sandbox Static Scan
-- ============================================================================
section("2. Lua 5.1 Syntax & Sandbox Static Scan")

local forbiddenCodePatterns = {
    { pat = "table%.getn", name = "table.getn" },
    { pat = "table%.setn", name = "table.setn" },
    { pat = "math%.mod", name = "math.mod" },
    { pat = "table%.foreach", name = "table.foreach" },
    { pat = "table%.foreachi", name = "table.foreachi" },
    { pat = "string%.gfind", name = "string.gfind" },
    { pat = "%f[%a_]arg[1-9]%f[^%a%d_]", name = "implicit arg1..9" },
    { pat = "%f[%a_]this%f[^%a%d_]", name = "implicit this" },
    { pat = "%f[%a_]io%s*%.", name = "io.*" },
    { pat = "%f[%a_]os%s*%.", name = "os.*" },
    { pat = "%f[%a_]package%s*%.", name = "package.*" },
    { pat = "%f[%a_]debug%s*%.", name = "debug.*" },
    { pat = "%f[%a_]require%s*%(", name = "require()" },
    { pat = "%f[%a_]dofile%s*%(", name = "dofile()" },
    { pat = "%f[%a_]loadfile%s*%(", name = "loadfile()" },
    { pat = "%f[%a_]goto%s+[%a_]", name = "Lua 5.2 goto" },
    { pat = "::[%a_][%w_]*::", name = "Lua 5.2 label" },
    { pat = "%f[%a_]_ENV%f[^%a%d_]", name = "Lua 5.2 _ENV" },
    { pat = "table%.unpack", name = "table.unpack" },
    { pat = "table%.pack", name = "table.pack" },
    { pat = "%f[%a_]bit32%f[^%a%d_]", name = "Lua 5.2 bit32" },
    { pat = "%f[%a_]utf8%s*%.", name = "Lua 5.3 utf8" },
    { pat = "//", name = "Lua 5.3 floor division //" },
    { pat = "%f[%a_]UnitHealth%f[^%a%d_]", name = "Secret-tainted UnitHealth" },
    { pat = "%f[%a_]UnitHealthMax%f[^%a%d_]", name = "Secret-tainted UnitHealthMax" },
    { pat = "%f[%a_]UnitPower%f[^%a%d_]", name = "Secret-tainted UnitPower" },
    { pat = "COMBAT_LOG_EVENT_UNFILTERED", name = "Secret-tainted CLEU" },
    { pat = "%f[%a_]GetSpellInfo%f[^%a%d_]", name = "Deprecated GetSpellInfo" },
    { pat = "%f[%a_]GetItemInfo%f[^%a%d_]", name = "Deprecated GetItemInfo" },
    { pat = "%f[%a_]GetAddOnMetadata%f[^%a%d_]", name = "Deprecated GetAddOnMetadata" },
}

local coreDataForbiddenPatterns = {
    { pat = "%f[%a_]CreateFrame%f[^%a%d_]", name = "CreateFrame in Data/Core" },
    { pat = "%f[%a_]UIParent%f[^%a%d_]", name = "UIParent in Data/Core" },
    { pat = "%f[%a_]GetTime%f[^%a%d_]", name = "GetTime in Data/Core" },
    { pat = "%f[%a_]C_Timer%f[^%a%d_]", name = "C_Timer in Data/Core" },
    { pat = "%f[%a_]PlaySound%f[^%a%d_]", name = "PlaySound in Data/Core" },
    { pat = "%f[%a_]SOUNDKIT%f[^%a%d_]", name = "SOUNDKIT in Data/Core" },
    { pat = "%f[%a_]InCombatLockdown%f[^%a%d_]", name = "InCombatLockdown in Data/Core" },
    { pat = "%f[%a_]ChatEdit_GetActiveWindow%f[^%a%d_]", name = "ChatEdit_GetActiveWindow in Data/Core" },
}

for _, rel in ipairs(tocFiles) do
    local fullPath = "WoWForeverSurvivor/" .. rel
    local fn, loadErr = loadfile(fullPath)
    check(fn ~= nil, "loadfile succeeds on " .. fullPath .. ": " .. tostring(loadErr))

    local src = readAll(fullPath) or ""
    local firstLine = src:match("^([^\r\n]+)") or ""
    check(firstLine:find("local%s+addonName%s*,%s*NS%s*=%s*%.%.%.") ~= nil,
        "First line binds local addonName, NS = ... in " .. rel)

    local stripped = stripCommentsAndStrings(src)
    for _, rule in ipairs(forbiddenCodePatterns) do
        check(stripped:find(rule.pat) == nil, rel .. " must not use " .. rule.name)
    end
    if rel:sub(1, 5) == "Data/" or rel:sub(1, 5) == "Core/" then
        for _, rule in ipairs(coreDataForbiddenPatterns) do
            check(stripped:find(rule.pat) == nil, rel .. " must not reference " .. rule.name)
        end
    end
end

-- ============================================================================
-- Section 3: Sandboxed .toc Loader
-- ============================================================================
section("3. Sandboxed .toc Loader")

local sandboxEnv = {
    type = type,
    pairs = pairs,
    ipairs = ipairs,
    next = next,
    select = select,
    unpack = unpack,
    tonumber = tonumber,
    tostring = tostring,
    error = error,
    pcall = pcall,
    xpcall = xpcall,
    assert = assert,
    setmetatable = setmetatable,
    getmetatable = getmetatable,
    rawget = rawget,
    rawset = rawset,
    math = {
        abs = math.abs,
        floor = math.floor,
        ceil = math.ceil,
        min = math.min,
        max = math.max,
        sqrt = math.sqrt,
        huge = math.huge,
        sin = math.sin,
        cos = math.cos,
        atan2 = math.atan2,
        pi = math.pi,
    },
    string = {
        format = string.format,
        sub = string.sub,
        find = string.find,
        match = string.match,
        gsub = string.gsub,
        lower = string.lower,
        upper = string.upper,
        len = string.len,
    },
    table = {
        insert = table.insert,
        remove = table.remove,
        concat = table.concat,
        sort = table.sort,
    },
}
sandboxEnv._G = sandboxEnv

local snapshotKeysBefore = {}
for k in pairs(sandboxEnv) do
    snapshotKeysBefore[k] = true
end

local NS = {}
for _, rel in ipairs(tocFiles) do
    local fullPath = "WoWForeverSurvivor/" .. rel
    local chunk, err = loadfile(fullPath)
    check(chunk ~= nil, "Sandbox loadfile " .. rel .. ": " .. tostring(err))
    if chunk then
        if type(setfenv) == "function" then
            setfenv(chunk, sandboxEnv)
        end
        local ok, runErr = pcall(chunk, "WoWForeverSurvivor", NS)
        check(ok, "Sandbox execute " .. rel .. ": " .. tostring(runErr))
    end
end

local leakedGlobals = {}
for k in pairs(sandboxEnv) do
    if not snapshotKeysBefore[k] then
        leakedGlobals[#leakedGlobals + 1] = tostring(k)
    end
end
check(#leakedGlobals == 0, "Zero global leaks into sandboxEnv (found: " .. table.concat(leakedGlobals, ", ") .. ")")
check(type(NS.Compat) == "table", "NS.Compat exported")
check(type(NS.Data) == "table", "NS.Data exported")
check(type(NS.Pool) == "table", "NS.Pool exported")
check(type(NS.State) == "table", "NS.State exported")

-- ============================================================================
-- Section 4: NS.Compat Tests
-- ============================================================================
section("4. NS.Compat Tests")

local Compat = NS.Compat

check(Compat.Clamp(5, 1, 10) == 5, "Clamp inside range")
check(Compat.Clamp(-3, 1, 10) == 1, "Clamp below min")
check(Compat.Clamp(25, 1, 10) == 10, "Clamp above max")
check(Compat.Clamp(5, 10, 1) == 5, "Clamp swapped bounds")
check(Compat.Clamp(0 / 0, 2, 8) == 2, "Clamp NaN returns minVal")

check(Compat.DistSq(0, 0, 0, 0) == 0, "DistSq zero")
check(Compat.DistSq(0, 0, 3, 4) == 25, "DistSq 3-4-5")
check(Compat.DistSq(-2, -3, 1, 1) == 25, "DistSq negative coordinates")

local nx, ny, len = Compat.Normalize(3, 4)
checkNear(nx, 0.6, 1e-6, "Normalize(3,4) x")
checkNear(ny, 0.8, 1e-6, "Normalize(3,4) y")
checkNear(len, 5.0, 1e-6, "Normalize(3,4) len")

local zx, zy, zlen = Compat.Normalize(0, 0)
check(zx == 0 and zy == 0 and zlen == 0, "Normalize(0,0) returns 0,0,0 without NaN")

local cx, cy, clen = Compat.Normalize(-5, 0)
checkNear(cx, -1, 1e-6, "Normalize(-5,0) x")
checkNear(cy, 0, 1e-6, "Normalize(-5,0) y")
checkNear(clen, 5, 1e-6, "Normalize(-5,0) len")

local rngA = Compat.NewRNG(42)
local rngB = Compat.NewRNG(42)
local allSame = true
for _ = 1, 120 do
    if rngA.NextFloat() ~= rngB.NextFloat() then
        allSame = false
        break
    end
end
check(allSame, "NewRNG(42) is deterministic across 120 calls")

local rng1 = Compat.NewRNG(1)
local rng2 = Compat.NewRNG(2)
check(rng1.NextFloat() ~= rng2.NextFloat(), "NewRNG(1) and NewRNG(2) diverge on first draw")

local rngZero = Compat.NewRNG(0)
local rngNil = Compat.NewRNG(nil)
local fz = rngZero.NextFloat()
local fnil = rngNil.NextFloat()
check(fz >= 0 and fz < 1, "NewRNG(0) produces valid [0,1) float")
check(fnil >= 0 and fnil < 1, "NewRNG(nil) produces valid [0,1) float")

local intBoundsOk = true
for _ = 1, 1000 do
    local v = rngA.NextInt(3, 7)
    if v < 3 or v > 7 or math.floor(v) ~= v then
        intBoundsOk = false
        break
    end
end
check(intBoundsOk, "NextInt(3, 7) stays within [3, 7] over 1000 samples")
check(rngA.Pick({}) == nil, "Pick({}) returns nil")
local picked = rngA.Pick({ "a", "b", "c" })
check(picked == "a" or picked == "b" or picked == "c", "Pick returns valid list element")

local tblWipe = { a = 1, b = 2, [3] = "x" }
local wipedRef = Compat.Wipe(tblWipe)
check(wipedRef == tblWipe and next(tblWipe) == nil, "Wipe clears table in-place without _G.wipe")

local wipeDelegated = false
sandboxEnv.wipe = function(t)
    wipeDelegated = true
    for k in pairs(t) do t[k] = nil end
    return t
end
local tblWipe2 = { k = 9 }
Compat.Wipe(tblWipe2)
check(wipeDelegated and next(tblWipe2) == nil, "Wipe delegates to _G.wipe when present")
sandboxEnv.wipe = nil

check(Compat.SafePlaySound("IG_MAINMENU_OPEN") == false, "SafePlaySound returns false when PlaySound missing")
local playedId, playedChan
sandboxEnv.SOUNDKIT = { IG_MAINMENU_OPEN = 850 }
sandboxEnv.PlaySound = function(id, chan)
    playedId = id
    playedChan = chan
end
check(Compat.SafePlaySound("IG_MAINMENU_OPEN", "SFX") == true and playedId == 850 and playedChan == "SFX",
    "SafePlaySound resolves SOUNDKIT and invokes PlaySound")
check(Compat.SafePlaySound("NONEXISTENT_KEY") == false, "SafePlaySound returns false for missing SOUNDKIT key")
sandboxEnv.SOUNDKIT = nil
sandboxEnv.PlaySound = nil

check(Compat.HasBackdropTemplate() == false, "HasBackdropTemplate false when BackdropTemplateMixin nil")
sandboxEnv.BackdropTemplateMixin = {}
check(Compat.HasBackdropTemplate() == true, "HasBackdropTemplate true when BackdropTemplateMixin present")
sandboxEnv.BackdropTemplateMixin = nil

local propCalled = 0
local mockFrame = {
    SetPropagateKeyboardInput = function(self, val)
        propCalled = propCalled + 1
    end,
}
sandboxEnv.InCombatLockdown = function() return false end
check(Compat.SafeSetPropagateKeyboard(mockFrame, false) == true and propCalled == 1,
    "SafeSetPropagateKeyboard invokes method out of combat")
sandboxEnv.InCombatLockdown = function() return true end
check(Compat.SafeSetPropagateKeyboard(mockFrame, true) == false and propCalled == 1,
    "SafeSetPropagateKeyboard skips call during InCombatLockdown")
check(Compat.SafeSetPropagateKeyboard(nil, true) == false, "SafeSetPropagateKeyboard nil-safe")
sandboxEnv.InCombatLockdown = nil

check(Compat.IsChatActive() == false, "IsChatActive false when ChatEdit_GetActiveWindow absent")
sandboxEnv.ChatEdit_GetActiveWindow = function() return nil end
check(Compat.IsChatActive() == false, "IsChatActive false when no active editbox")
sandboxEnv.ChatEdit_GetActiveWindow = function() return {} end
check(Compat.IsChatActive() == true, "IsChatActive true when editbox active")
sandboxEnv.ChatEdit_GetActiveWindow = nil

local ic1, r1, g1, b1, a1 = Compat.IconOrColor("Interface\\Icons\\Spell_Nature_Cyclone", 0.5, 2.0, -1, 0.8)
check(ic1 == "Interface\\Icons\\Spell_Nature_Cyclone" and r1 == 0.5 and g1 == 1 and b1 == 0 and a1 == 0.8,
    "IconOrColor preserves valid string and clamps RGBA")
local ic2, r2, g2, b2, a2 = Compat.IconOrColor("", nil, 0.3, 0.4, nil)
check(ic2 == nil and r2 == 1 and g2 == 0.3 and b2 == 0.4 and a2 == 1,
    "IconOrColor normalizes empty string to nil and defaults RGBA")
local ic3 = Compat.IconOrColor(135724, 1, 1, 1, 1)
check(ic3 == 135724, "IconOrColor accepts numeric FileDataID")
local icInf = Compat.IconOrColor(1 / 0, 1, 1, 1, 1)
check(icInf == nil, "IconOrColor normalizes +inf FileDataID to nil")
local icNegInf = Compat.IconOrColor(-1 / 0, 1, 1, 1, 1)
check(icNegInf == nil, "IconOrColor normalizes -inf FileDataID to nil")
local icNaN = Compat.IconOrColor(0 / 0, 1, 1, 1, 1)
check(icNaN == nil, "IconOrColor normalizes NaN FileDataID to nil")

-- Iteration 2 Compat edge-case hardening checks
local rngPosInf = Compat.NewRNG(1 / 0)
local rngNegInf = Compat.NewRNG(-1 / 0)
local fPosInf = rngPosInf.NextFloat()
local fNegInf = rngNegInf.NextFloat()
check(type(fPosInf) == "number" and fPosInf == fPosInf and fPosInf >= 0 and fPosInf < 1,
    "NewRNG(1/0) falls back to valid finite [0,1) float")
check(type(fNegInf) == "number" and fNegInf == fNegInf and fNegInf >= 0 and fNegInf < 1,
    "NewRNG(-1/0) falls back to valid finite [0,1) float")

local niNaN = rngPosInf.NextInt(0 / 0, 5)
local niInf = rngPosInf.NextInt(-1 / 0, 1 / 0)
local niHugeSpan = rngPosInf.NextInt(-1e308, 1e308)
check(niNaN == niNaN and niNaN >= 1 and niNaN <= 5 and math.floor(niNaN) == niNaN,
    "NextInt(0/0, 5) returns finite integer without NaN")
check(niInf == niInf and niInf == 1, "NextInt(-1/0, 1/0) returns finite integer without NaN")
check(niHugeSpan == niHugeSpan, "NextInt(-1e308, 1e308) does not produce NaN")

local rgNaN = rngPosInf.Range(0 / 0, 5)
local rgInf = rngPosInf.Range(2, 1 / 0)
local rgHuge = rngPosInf.Range(-1e308, 1e308)
check(rgNaN == rgNaN and rgNaN >= 0 and rgNaN <= 5, "Range(0/0, 5) returns finite number")
check(rgInf == rgInf and rgInf == 2, "Range(2, 1/0) returns finite number")
check(rgHuge == rgHuge, "Range(-1e308, 1e308) does not produce NaN")

local exNx, exNy, exLen = Compat.Normalize(1e200, 1e200)
check(exNx == exNx and exNy == exNy and exLen == exLen, "Normalize(1e200, 1e200) produces no NaN")
checkNear(exNx, 0.70710678, 1e-6, "Normalize(1e200, 1e200) x")
checkNear(exNy, 0.70710678, 1e-6, "Normalize(1e200, 1e200) y")

local infNx, infNy, infLen = Compat.Normalize(1 / 0, 0)
check(infNx == 1 and infNy == 0 and infLen == infLen, "Normalize(1/0, 0) yields (1, 0) without NaN")
local inf2Nx, inf2Ny = Compat.Normalize(-1 / 0, 1 / 0)
check(inf2Nx == inf2Nx and inf2Ny == inf2Ny, "Normalize(-1/0, 1/0) yields finite unit vector without NaN")
checkNear(inf2Nx, -0.70710678, 1e-6, "Normalize(-1/0, 1/0) x")
checkNear(inf2Ny, 0.70710678, 1e-6, "Normalize(-1/0, 1/0) y")
local nanNx, nanNy, nanLen = Compat.Normalize(0 / 0, 5)
check(nanNx == 0 and nanNy == 0 and nanLen == 0, "Normalize(0/0, 5) returns 0,0,0")

check(Compat.SafeSetPropagateKeyboard(123, true) == false, "SafeSetPropagateKeyboard(123) returns false")
check(Compat.SafeSetPropagateKeyboard(true, false) == false, "SafeSetPropagateKeyboard(true) returns false")
check(Compat.SafeSetPropagateKeyboard("frame", true) == false, "SafeSetPropagateKeyboard(string) returns false")

-- M4.2 defensive hardening checks for Compat.DistSq and Compat.SafePlaySound
check(Compat.DistSq("abc", {}, nil, true) == 0, "DistSq guards non-numeric arguments without error")
check(Compat.DistSq(0 / 0, 1 / 0, -1 / 0, 3) == 9, "DistSq guards NaN/Inf arguments cleanly")
check(Compat.DistSq(3, 4, nil, nil) == 25, "DistSq preserves nil-as-0 fallback")

local hugeSoundCalled = 0
sandboxEnv.SOUNDKIT = { BAD_INF = 1 / 0, GOOD_ID = 850 }
sandboxEnv.PlaySound = function(id)
    hugeSoundCalled = hugeSoundCalled + 1
end
check(Compat.SafePlaySound(1 / 0) == false and hugeSoundCalled == 0, "SafePlaySound rejects +math.huge")
check(Compat.SafePlaySound(-1 / 0) == false and hugeSoundCalled == 0, "SafePlaySound rejects -math.huge")
check(Compat.SafePlaySound(0 / 0) == false and hugeSoundCalled == 0, "SafePlaySound rejects NaN")
check(Compat.SafePlaySound("BAD_INF") == false and hugeSoundCalled == 0, "SafePlaySound rejects Inf in SOUNDKIT")
check(Compat.SafePlaySound("GOOD_ID") == true and hugeSoundCalled == 1, "SafePlaySound still accepts valid finite SOUNDKIT ID")
sandboxEnv.SOUNDKIT = nil
sandboxEnv.PlaySound = nil

-- ============================================================================
-- Section 5: NS.Data Tests
-- ============================================================================
section("5. NS.Data Tests")

local Data = NS.Data
check(#Data.HeroOrder >= 4 and #Data.HeroOrder == 6, "HeroOrder lists 6 heroes")
for _, heroId in ipairs(Data.HeroOrder) do
    local h = Data.Heroes[heroId]
    check(type(h) == "table", "Hero exists: " .. heroId)
    if h then
        check(Data.Weapons[h.startingWeapon] ~= nil, "Hero startingWeapon valid: " .. heroId)
        check(type(h.stats) == "table" and h.stats.maxHp > 0 and h.stats.moveSpeed > 0, "Hero stats valid: " .. heroId)
        check(type(h.icon) == "string" and h.icon ~= "", "Hero icon valid: " .. heroId)
        check(type(h.color) == "table" and #h.color == 4, "Hero color RGBA valid: " .. heroId)
    end
end

check(#Data.BlessingOrder >= 6, "BlessingOrder has >= 6 blessings")
for _, bId in ipairs(Data.BlessingOrder) do
    local b = Data.Blessings[bId]
    check(type(b) == "table" and b.maxRank >= 1 and b.baseCost > 0 and type(b.stat) == "string",
        "Blessing valid: " .. bId)
end

check(#Data.WeaponOrder == 6, "Exactly 6 base weapons")
check(#Data.EvolutionOrder == 6, "Exactly 6 evolutions")
check(#Data.PassiveOrder == 6, "Exactly 6 passives")

local seenPassives = {}
local seenEvolutions = {}
for _, wId in ipairs(Data.WeaponOrder) do
    local w = Data.Weapons[wId]
    check(type(w) == "table" and w.maxRank == 5 and type(w.ranks) == "table" and #w.ranks == 5,
        "Weapon has 5 ranks: " .. wId)
    local p = Data.Passives[w.requiredPassive]
    local e = Data.Evolutions[w.evolvesTo]
    check(p ~= nil, "Weapon requiredPassive exists: " .. wId)
    check(e ~= nil, "Weapon evolvesTo exists: " .. wId)
    if p and e then
        check(p.evolvesWeapon == w.id, "1-to-1 bijection Passive.evolvesWeapon == weapon.id for " .. wId)
        check(e.baseWeapon == w.id and e.requiredPassive == p.id,
            "1-to-1 bijection Evolution links back to weapon & passive for " .. wId)
        check(not seenPassives[p.id], "Passive pairing distinct: " .. p.id)
        check(not seenEvolutions[e.id], "Evolution pairing distinct: " .. e.id)
        seenPassives[p.id] = true
        seenEvolutions[e.id] = true
    end
end

check(#Data.EnemyOrder >= 8, "At least 8 enemy types (got " .. tostring(#Data.EnemyOrder) .. ")")
local hasElite, hasMiniBoss, hasFinalBoss = false, false, false
for _, eId in ipairs(Data.EnemyOrder) do
    local e = Data.Enemies[eId]
    check(type(e) == "table" and e.hp > 0 and e.speed > 0 and e.radius > 0, "Enemy valid: " .. eId)
    if e then
        if e.isElite and not e.isBoss then hasElite = true end
        if e.role == "miniboss" and e.isBoss then hasMiniBoss = true end
        if e.role == "boss" and e.isBoss then hasFinalBoss = true end
    end
end
check(hasElite and hasMiniBoss and hasFinalBoss, "Enemies include elites, mini-boss, and final boss")

local Waves = Data.Waves
check(Waves.VictoryTime == 300, "Waves.VictoryTime == 300")
check(Waves.MaxActiveEnemies == 140, "Waves.MaxActiveEnemies == 140")
check(#Waves.Stages >= 10, "Waves.Stages covers progression windows")
for i, stage in ipairs(Waves.Stages) do
    check(stage.spawnInterval > 0 and stage.hpScale > 0 and #stage.enemies > 0,
        "Wave stage valid: " .. tostring(stage.id or i))
    for _, entry in ipairs(stage.enemies) do
        check(Data.Enemies[entry.id] ~= nil and entry.weight > 0,
            "Wave stage enemy exists: " .. tostring(entry.id))
    end
end

local foundMiniBossEvent, foundFinalBossEvent = false, false
for _, ev in ipairs(Waves.Events) do
    check(Data.Enemies[ev.enemyId] ~= nil, "Wave event enemy exists: " .. tostring(ev.enemyId))
    if ev.time == 150 and ev.kind == "miniboss" then foundMiniBossEvent = true end
    if ev.time == 300 and ev.kind == "boss" and ev.triggersVictory == true then foundFinalBossEvent = true end
end
check(foundMiniBossEvent, "2:30 (150s) Mini-Boss event configured")
check(foundFinalBossEvent, "5:00 (300s) Final Boss victory event configured")

local forbiddenLoreTokens = { "todo", "tbd", "placeholder", "lorem", "ipsum", "test hero", "fixme" }
local function scanStrings(val, pathStr)
    local t = type(val)
    if t == "string" then
        local lower = string.lower(val)
        for _, tok in ipairs(forbiddenLoreTokens) do
            check(lower:find(tok, 1, true) == nil,
                "No placeholder token '" .. tok .. "' at " .. pathStr .. " (" .. val .. ")")
        end
    elseif t == "table" then
        for k, v in pairs(val) do
            scanStrings(v, pathStr .. "." .. tostring(k))
        end
    end
end
scanStrings(Data, "NS.Data")

-- ============================================================================
-- Section 6: NS.Pool Tests
-- ============================================================================
section("6. NS.Pool Tests")

local Pool = NS.Pool
local resetCount = 0
local p1 = Pool.New(4, function(id) return { tag = id } end, function(obj)
    resetCount = resetCount + 1
    obj.val = nil
end)

local a1 = p1:Acquire()
local a2 = p1:Acquire()
local a3 = p1:Acquire()
local a4 = p1:Acquire()
local a5 = p1:Acquire()
check(a1 ~= nil and a2 ~= nil and a3 ~= nil and a4 ~= nil, "Pool acquires up to capacity 4")
check(a5 == nil, "Pool returns nil at capacity")

local stats1 = p1:GetStats()
check(stats1.active == 4 and stats1.capacity == 4 and stats1.highWater == 4 and stats1.totalCreated == 4,
    "Pool stats accurate at full capacity")

check(p1:Release(a2) == true, "Release active object returns true")
check(p1:Release(a2) == false, "Double-release returns false")
check(p1:Release(nil) == false, "Release(nil) returns false")
check(p1:Release({}) == false, "Release foreign object returns false")
check(p1:GetActiveCount() == 3, "Active count == 3 after single release")

local reused = p1:Acquire()
check(reused == a2, "Pool reuses released object")
check(p1:GetStats().totalCreated == 4, "totalCreated does not increase on reuse")

local releasedAllCount = p1:ReleaseAll()
check(releasedAllCount == 4 and p1:GetActiveCount() == 0, "ReleaseAll frees all active objects")
check(p1:GetStats().highWater == 4, "highWater stays monotonic after ReleaseAll")

-- Iteration-safe release test (self-release and releasing another active object)
local iterPool = Pool.New(5, function(id) return { id = id } end, function() end)
local objs = {}
for i = 1, 5 do
    objs[i] = iterPool:Acquire()
end
local visited = {}
local visitCount = 0
iterPool:ForEachActive(function(obj)
    visitCount = visitCount + 1
    visited[obj.id] = (visited[obj.id] or 0) + 1
    if obj.id == 1 then
        iterPool:Release(obj) -- self-release
        iterPool:Release(objs[4]) -- release another active element
    end
end)
check(visited[1] == 1 and visited[2] == 1 and visited[3] == 1 and visited[5] == 1,
    "ForEachActive visits every surviving object exactly once")
check(visited[4] == nil, "ForEachActive skips object released earlier in pass")
check(visitCount == 4 and iterPool:GetActiveCount() == 3, "ForEachActive final count matches")

-- 1,000-cycle churn test
local churnPool = Pool.New(10)
for cycle = 1, 1000 do
    local x = churnPool:Acquire()
    local y = churnPool:Acquire()
    if x then churnPool:Release(x) end
    if y and (cycle % 2 == 0) then churnPool:Release(y) end
    if churnPool:IsFull() then
        churnPool:ReleaseAll()
    end
end
check(churnPool:GetStats().totalCreated <= 10, "1000-cycle churn keeps totalCreated <= capacity")

-- Iteration 2 Pool hardening checks: non-finite capacities, Prewarm bounds, ABA reuse, ReleaseAll re-entrancy
local okPosInf = pcall(Pool.New, 1 / 0)
local okNegInf = pcall(Pool.New, -1 / 0)
local okNaNCap = pcall(Pool.New, 0 / 0)
local okZeroCap = pcall(Pool.New, 0)
check(okPosInf == false, "Pool.New(1/0) rejects +inf capacity")
check(okNegInf == false, "Pool.New(-1/0) rejects -inf capacity")
check(okNaNCap == false, "Pool.New(0/0) rejects NaN capacity")
check(okZeroCap == false, "Pool.New(0) rejects capacity < 1")

local prewarmPool = Pool.New(3)
check(prewarmPool:Prewarm(-5) == 0, "Prewarm(-5) creates 0")
check(prewarmPool:Prewarm(0 / 0) == 0, "Prewarm(0/0) creates 0")
check(prewarmPool:Prewarm(1 / 0) == 3 and prewarmPool:GetStats().totalCreated == 3,
    "Prewarm(1/0) clamps cleanly to finite capacity 3")

-- ForEachActive ABA reuse: Release(b) + immediate Acquire() re-pops b; newly acquired object must NOT be visited in same pass
local abaPool = Pool.New(2, nil, function(t)
    for k in pairs(t) do
        t[k] = nil
    end
end)
local abaA = abaPool:Acquire()
abaA.tag = "A"
local abaB = abaPool:Acquire()
abaB.tag = "B"
local abaVisited = {}
local abaReacquired = nil
abaPool:ForEachActive(function(o)
    abaVisited[#abaVisited + 1] = o.tag
    if o == abaA then
        abaPool:Release(abaB)
        abaReacquired = abaPool:Acquire()
        abaReacquired.tag = "NEW_C"
    end
end)
check(#abaVisited == 1 and abaVisited[1] == "A",
    "ForEachActive ABA reuse does not visit newly re-acquired object in same pass")
check(abaReacquired == abaB and abaPool:GetActiveCount() == 2,
    "ForEachActive ABA test actually reused released slot and kept 2 active")
local abaSecondPass = {}
abaPool:ForEachActive(function(o)
    abaSecondPass[#abaSecondPass + 1] = o.tag
end)
check(#abaSecondPass == 2, "Subsequent ForEachActive visits both surviving objects")

-- ReleaseAll() with re-entrant resetFn calling Acquire()
local reentrantPool
local didReacquire = true
local reacquiredObj = nil
reentrantPool = Pool.New(3, function(id) return { id = id } end, function(obj)
    obj.cleared = true
    if not didReacquire then
        didReacquire = true
        reacquiredObj = reentrantPool:Acquire()
        if reacquiredObj then
            reacquiredObj.tag = "reacquired"
        end
    end
end)
local ra1 = reentrantPool:Acquire()
local ra2 = reentrantPool:Acquire()
local ra3 = reentrantPool:Acquire()
reentrantPool:Release(ra3) -- _freeCount == 1 before ReleaseAll()
didReacquire = false
reacquiredObj = nil
local raReleased = reentrantPool:ReleaseAll()
check(raReleased == 2, "ReleaseAll returns count of objects active at entry (2)")
check(reacquiredObj ~= nil and reentrantPool:IsActive(reacquiredObj),
    "Re-entrant Acquire inside ReleaseAll resetFn returns valid active object")
check(reacquiredObj.tag == "reacquired",
    "Re-acquired object is not clobbered by remaining ReleaseAll resetFn loop")
check(reentrantPool:GetActiveCount() == 1, "Active count == 1 after re-entrant Acquire in ReleaseAll")
local raExtra1 = reentrantPool:Acquire()
local raExtra2 = reentrantPool:Acquire()
local raExtra3 = reentrantPool:Acquire()
check(raExtra1 ~= nil and raExtra2 ~= nil and raExtra3 == nil,
    "Pool still hands out remaining 2 distinct slots and caps at 3")
check(raExtra1 ~= reacquiredObj and raExtra2 ~= reacquiredObj and raExtra1 ~= raExtra2,
    "Re-entrant ReleaseAll never pops duplicate objects")
check(reentrantPool:GetStats().totalCreated <= 3,
    "Re-entrant ReleaseAll keeps totalCreated <= capacity")

-- ============================================================================
-- Section 7: NS.State Tests
-- ============================================================================
section("7. NS.State Tests")

local State = NS.State
local db1 = State.DefaultDB()
local db2 = State.DefaultDB()
db1.gold = 999
db1.blessings.legacy_might = 3
db1.bestRun.kills = 500
check(db2.gold == 0 and db2.blessings.legacy_might == 0 and db2.bestRun.kills == 0,
    "DefaultDB returns independent fresh tables")

local mergedNil = State.MergeDB(nil)
check(mergedNil.version == 1 and mergedNil.gold == 0 and mergedNil.selectedHero == "windshaper",
    "MergeDB(nil) returns clean defaults")

local mergedPartial = State.MergeDB({ gold = 120, victories = 2, settings = { inputMode = "mouse" } })
check(mergedPartial.gold == 120 and mergedPartial.victories == 2 and mergedPartial.settings.inputMode == "mouse",
    "MergeDB preserves valid partial fields")
check(mergedPartial.settings.soundEnabled == true and mergedPartial.settings.scale == 1.0,
    "MergeDB fills missing defaults")

local mergedCorrupt = State.MergeDB({
    version = 0,
    gold = -5,
    victories = 3,
    selectedHero = "nonexistent_hero",
    blessings = {
        legacy_might = 0 / 0,
        legacy_vitality = 2,
        legacy_armor = 99,
    },
    settings = {
        inputMode = "bad",
        scale = 99,
        soundEnabled = "yes",
    },
})
check(mergedCorrupt.version == 1, "MergeDB upgrades version to 1")
check(mergedCorrupt.gold == 0, "MergeDB resets negative gold to 0")
check(mergedCorrupt.victories == 3, "MergeDB preserves valid sibling victories=3")
check(mergedCorrupt.selectedHero == "windshaper", "MergeDB falls back on unknown hero")
check(mergedCorrupt.blessings.legacy_might == 0, "MergeDB repairs NaN blessing rank")
check(mergedCorrupt.blessings.legacy_vitality == 2, "MergeDB preserves valid blessing rank")
check(mergedCorrupt.blessings.legacy_armor == 4, "MergeDB clamps blessing rank to maxRank")
check(mergedCorrupt.settings.inputMode == "keyboard", "MergeDB repairs invalid inputMode")
check(mergedCorrupt.settings.scale == 2.0, "MergeDB clamps excessive UI scale to 2.0")
check(mergedCorrupt.settings.soundEnabled == true, "MergeDB repairs non-boolean soundEnabled")

local run = State.NewRunState("darkspear_warlock", mergedPartial, Compat.NewRNG(77))
check(run.phase == "PLAYING", "NewRunState phase is PLAYING")
check(run.player.x == 0 and run.player.y == 0 and run.player.facingX == 1 and run.player.facingY == 0,
    "NewRunState initializes player at (0,0) facing (1,0)")
check(#run.weapons == 1 and run.weapons[1].id == "shadow_volley" and run.weapons[1].rank == 1,
    "NewRunState initializes hero starting weapon at rank 1")
check(#run.passives == 0, "NewRunState initializes empty passives")
check(run.pools.enemies:GetCapacity() == 140, "Enemies pool cap == 140")
check(run.pools.projectiles:GetCapacity() == 160, "Projectiles pool cap == 160")
check(run.pools.zones:GetCapacity() == 32, "Zones pool cap == 32")
check(run.pools.pickups:GetCapacity() == 150, "Pickups pool cap == 150")
check(run.player.hp == run.stats.maxHp and run.stats.maxHp == 95, "NewRunState player.hp == stats.maxHp (95)")
check(run.stats.projectileBonus == 1 and run.stats.amountBonus == 1,
    "Harmonized projectileBonus and amountBonus synced")
check(run.stats.moveSpeed == run.stats.speed, "Harmonized moveSpeed and speed synced")

local fallbackRun = State.NewRunState("unknown_hero_id", nil, nil)
check(fallbackRun.heroId == "windshaper", "NewRunState falls back to first hero on unknown heroId")

-- Stat aggregation & cooldown floor + alive-only HP scaling
local testDb = State.DefaultDB()
testDb.blessings.legacy_might = 5        -- +0.40
testDb.blessings.legacy_vitality = 2     -- +30 maxHp
testDb.blessings.legacy_haste = 5        -- -0.25 cooldownMult
testDb.blessings.legacy_revival = 1      -- +1 revival
local aggRun = State.NewRunState("forsaken_paladin", testDb, Compat.NewRNG(10))
check(aggRun.stats.maxHp == 165, "Hero (135) + legacy_vitality*2 (+30) == 165 maxHp")
check(aggRun.stats.revivals == 1 and aggRun.player.revivalsRemaining == 1, "Revivals blessing applied")

aggRun.passives[1] = { id = "arcane_tome", rank = 5 } -- -0.35 cooldownMult -> 1.00 - 0.25 - 0.35 = 0.40
aggRun.passives[2] = { id = "forgemaster_whetstone", rank = 5 } -- +0.60 might
aggRun.player.hp = 100
State.RecomputeStats(aggRun)
checkNear(aggRun.stats.might, 1.05 + 0.40 + 0.60, 1e-6, "Might aggregates hero + blessing + passive")
checkNear(aggRun.stats.cooldownMult, 0.40, 1e-6, "CooldownMult aggregates blessings and passives")

-- Extreme cooldown reduction hits 0.25 floor
aggRun.passives[3] = { id = "arcane_tome", rank = 5 }
State.RecomputeStats(aggRun)
checkNear(aggRun.stats.cooldownMult, 0.25, 1e-6, "CooldownMult clamped at 0.25 floor")

-- Alive HP delta on maxHp increase
aggRun.db.blessings.legacy_vitality = 3 -- +15 maxHp -> 180
State.RecomputeStats(aggRun)
check(aggRun.stats.maxHp == 180 and aggRun.player.hp == 115, "Alive player gains maxHp delta cleanly")

-- Dead player (hp == 0) is not revived by RecomputeStats
aggRun.player.hp = 0
aggRun.db.blessings.legacy_vitality = 5
State.RecomputeStats(aggRun)
check(aggRun.player.hp == 0, "Dead player hp stays 0 across RecomputeStats")

-- M4.2 defensive hardening: NewRunState guards non-table db
local badDbRun1 = State.NewRunState("windshaper", "corrupt_db", Compat.NewRNG(5))
local badDbRun2 = State.NewRunState("windshaper", 12345, Compat.NewRNG(5))
check(type(badDbRun1.db) == "table" and badDbRun1.phase == "PLAYING",
    "NewRunState falls back to DefaultDB when db is string")
check(type(badDbRun2.db) == "table" and badDbRun2.phase == "PLAYING",
    "NewRunState falls back to DefaultDB when db is number")

io.write(string.format("\nSummary: %d passed, %d failed\n", totalPassed, totalFailed))
if totalFailed > 0 then
    os.exit(1)
end
os.exit(0)
