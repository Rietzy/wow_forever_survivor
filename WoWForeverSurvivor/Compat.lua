local addonName, NS = ...
if type(NS) ~= "table" then
    NS = {}
end
NS.Compat = NS.Compat or {}
local Compat = NS.Compat

local math_floor = math.floor
local math_abs = math.abs
local math_sqrt = math.sqrt
local math_huge = math.huge
local type = type
local tonumber = tonumber
local pairs = pairs
local pcall = pcall

local function isFiniteNumber(v)
    return type(v) == "number" and v == v and v < math_huge and v > -math_huge
end

local function getGlobals()
    if type(_G) == "table" then
        return _G
    end
    return nil
end

function Compat.Clamp(val, minVal, maxVal)
    if type(minVal) ~= "number" or minVal ~= minVal then
        minVal = 0
    end
    if type(maxVal) ~= "number" or maxVal ~= maxVal then
        maxVal = minVal
    end
    if minVal > maxVal then
        minVal, maxVal = maxVal, minVal
    end
    if type(val) ~= "number" or val ~= val then
        return minVal
    end
    if val < minVal then
        return minVal
    end
    if val > maxVal then
        return maxVal
    end
    return val
end

function Compat.DistSq(x1, y1, x2, y2)
    local ax1 = isFiniteNumber(x1) and x1 or 0
    local ay1 = isFiniteNumber(y1) and y1 or 0
    local ax2 = isFiniteNumber(x2) and x2 or 0
    local ay2 = isFiniteNumber(y2) and y2 or 0
    local dx = ax2 - ax1
    local dy = ay2 - ay1
    return dx * dx + dy * dy
end

function Compat.Normalize(dx, dy)
    dx = dx or 0
    dy = dy or 0
    if type(dx) ~= "number" or type(dy) ~= "number" or dx ~= dx or dy ~= dy then
        return 0, 0, 0
    end
    local ax = math_abs(dx)
    local ay = math_abs(dy)
    if ax >= math_huge or ay >= math_huge then
        local sx = (ax >= math_huge) and (dx > 0 and 1 or -1) or 0
        local sy = (ay >= math_huge) and (dy > 0 and 1 or -1) or 0
        if sx ~= 0 and sy ~= 0 then
            local inv = 0.7071067811865475
            return sx * inv, sy * inv, math_huge
        end
        return sx, sy, math_huge
    end
    local lenSq = dx * dx + dy * dy
    if lenSq <= 1e-12 then
        return 0, 0, 0
    end
    if lenSq >= math_huge then
        local m = ax > ay and ax or ay
        local sx = dx / m
        local sy = dy / m
        local scaledLen = math_sqrt(sx * sx + sy * sy)
        return sx / scaledLen, sy / scaledLen, m * scaledLen
    end
    local len = math_sqrt(lenSq)
    return dx / len, dy / len, len
end

local LCG_MOD = 2147483647
local LCG_MUL = 48271
local LCG_DIV = 2147483646

function Compat.NewRNG(seed)
    local n = tonumber(seed)
    local state = 123456789
    if isFiniteNumber(n) then
        state = math_floor(math_abs(n)) % LCG_DIV
    end
    if state <= 0 or state ~= state then
        state = 123456789
    end

    -- Warmup steps so small adjacent seeds diverge immediately.
    for _ = 1, 4 do
        state = (state * LCG_MUL) % LCG_MOD
    end

    local rng = {}

    function rng.NextFloat()
        state = (state * LCG_MUL) % LCG_MOD
        return (state - 1) / LCG_DIV
    end

    rng.Next = rng.NextFloat

    function rng.NextInt(minVal, maxVal)
        if maxVal == nil then
            maxVal = minVal
            minVal = 1
        end
        local minNum = tonumber(minVal)
        if not isFiniteNumber(minNum) then
            minNum = 1
        end
        minVal = math_floor(minNum)

        local maxNum = tonumber(maxVal)
        if not isFiniteNumber(maxNum) then
            maxNum = minVal
        end
        maxVal = math_floor(maxNum)

        if minVal >= maxVal then
            return minVal
        end
        local span = maxVal - minVal + 1
        if not isFiniteNumber(span) or span <= 0 then
            return minVal
        end
        local idx = math_floor(rng.NextFloat() * span)
        if idx >= span then
            idx = span - 1
        end
        return minVal + idx
    end

    function rng.Range(minVal, maxVal)
        local minNum = tonumber(minVal)
        if not isFiniteNumber(minNum) then
            minNum = 0
        end
        local maxNum = tonumber(maxVal)
        if not isFiniteNumber(maxNum) then
            maxNum = minNum
        end
        if minNum >= maxNum then
            return minNum
        end
        local diff = maxNum - minNum
        if not isFiniteNumber(diff) then
            return minNum
        end
        return minNum + rng.NextFloat() * diff
    end

    function rng.Pick(list)
        if type(list) ~= "table" then
            return nil
        end
        local nItems = #list
        if nItems <= 0 then
            return nil
        end
        return list[rng.NextInt(1, nItems)]
    end

    function rng.GetState()
        return state
    end

    return rng
end

function Compat.Wipe(tbl)
    if type(tbl) ~= "table" then
        return tbl
    end
    local g = getGlobals()
    if g and type(g.wipe) == "function" then
        g.wipe(tbl)
        return tbl
    end
    for k in pairs(tbl) do
        tbl[k] = nil
    end
    return tbl
end

function Compat.SafePlaySound(soundKitKeyOrId, channel)
    local g = getGlobals()
    if not g or type(g.PlaySound) ~= "function" then
        return false
    end
    local soundId = soundKitKeyOrId
    if type(soundId) == "string" then
        local kit = g.SOUNDKIT
        if type(kit) == "table" then
            soundId = kit[soundId]
        else
            soundId = nil
        end
    end
    if not isFiniteNumber(soundId) then
        return false
    end
    local ok = pcall(g.PlaySound, soundId, channel or "SFX")
    return ok and true or false
end

function Compat.HasBackdropTemplate()
    local g = getGlobals()
    return g ~= nil and type(g.BackdropTemplateMixin) == "table"
end

function Compat.SafeSetPropagateKeyboard(frame, propagate)
    local t = type(frame)
    if t ~= "table" and t ~= "userdata" then
        return false
    end
    if type(frame.SetPropagateKeyboardInput) ~= "function" then
        return false
    end
    local g = getGlobals()
    if g and type(g.InCombatLockdown) == "function" then
        local okCombat, inCombat = pcall(g.InCombatLockdown)
        if okCombat and inCombat then
            return false
        end
    end
    local ok = pcall(frame.SetPropagateKeyboardInput, frame, propagate and true or false)
    return ok and true or false
end

function Compat.IsChatActive()
    local g = getGlobals()
    if not g or type(g.ChatEdit_GetActiveWindow) ~= "function" then
        return false
    end
    local ok, win = pcall(g.ChatEdit_GetActiveWindow)
    return ok and win ~= nil and win ~= false
end

function Compat.IconOrColor(iconPath, r, g, b, a)
    local icon = nil
    if type(iconPath) == "string" and iconPath ~= "" then
        icon = iconPath
    elseif isFiniteNumber(iconPath) and iconPath > 0 then
        icon = iconPath
    end
    local cr = Compat.Clamp(type(r) == "number" and r or 1, 0, 1)
    local cg = Compat.Clamp(type(g) == "number" and g or 1, 0, 1)
    local cb = Compat.Clamp(type(b) == "number" and b or 1, 0, 1)
    local ca = Compat.Clamp(type(a) == "number" and a or 1, 0, 1)
    return icon, cr, cg, cb, ca
end
