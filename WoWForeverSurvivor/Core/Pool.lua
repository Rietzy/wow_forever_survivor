local addonName, NS = ...
if type(NS) ~= "table" then
    NS = {}
end
NS.Pool = NS.Pool or {}
local Pool = NS.Pool

local type = type
local error = error
local pcall = pcall
local math_floor = math.floor
local math_min = math.min
local math_huge = math.huge

local PoolMethods = {}
local PoolMeta = { __index = PoolMethods }

local function defaultFactory()
    return {}
end

local function defaultReset()
end

function Pool.New(capacity, factory, resetFn, preallocate)
    if type(capacity) ~= "number" or capacity ~= capacity or capacity >= math_huge or capacity < 1 then
        error("Pool.New requires finite capacity >= 1", 2)
    end
    local cap = math_floor(capacity)
    if factory ~= nil and type(factory) ~= "function" then
        error("Pool.New factory must be a function or nil", 2)
    end
    if resetFn ~= nil and type(resetFn) ~= "function" then
        error("Pool.New resetFn must be a function or nil", 2)
    end

    local instance = {
        _capacity = cap,
        _factory = factory or defaultFactory,
        _resetFn = resetFn or defaultReset,
        _active = {},
        _activeIndex = {},
        _free = {},
        _gen = {},
        _iterScratch = {},
        _iterGenScratch = {},
        _activeCount = 0,
        _freeCount = 0,
        _highWater = 0,
        _totalCreated = 0,
        _iterDepth = 0,
    }
    setmetatable(instance, PoolMeta)

    if preallocate == true then
        instance:Prewarm(cap)
    end

    return instance
end

function PoolMethods:Prewarm(count)
    local target = self._capacity
    if count ~= nil then
        if type(count) ~= "number" or count ~= count or count < 0 then
            return 0
        end
        if count >= math_huge then
            target = self._capacity
        else
            target = math_min(self._capacity, math_floor(count))
        end
    end
    local created = 0
    while self._totalCreated < target do
        local nextId = self._totalCreated + 1
        local obj = self._factory(nextId)
        if obj == nil then
            error("Pool factory returned nil during Prewarm", 2)
        end
        if self._activeIndex[obj] ~= nil then
            error("Pool factory returned an already active object", 2)
        end
        self._totalCreated = nextId
        self._gen[obj] = self._gen[obj] or 0
        self._freeCount = self._freeCount + 1
        self._free[self._freeCount] = obj
        created = created + 1
    end
    return created
end

function PoolMethods:Acquire()
    if self._activeCount >= self._capacity then
        return nil
    end

    local obj
    if self._freeCount > 0 then
        local freeIdx = self._freeCount
        obj = self._free[freeIdx]
        self._free[freeIdx] = nil
        self._freeCount = freeIdx - 1
    else
        local nextId = self._totalCreated + 1
        obj = self._factory(nextId)
        if obj == nil then
            error("Pool factory returned nil", 2)
        end
        if self._activeIndex[obj] ~= nil then
            error("Pool factory returned an already active object", 2)
        end
        self._totalCreated = nextId
        self._gen[obj] = self._gen[obj] or 0
    end

    local newCount = self._activeCount + 1
    self._activeCount = newCount
    self._active[newCount] = obj
    self._activeIndex[obj] = newCount

    if newCount > self._highWater then
        self._highWater = newCount
    end

    return obj
end

function PoolMethods:Release(obj)
    if obj == nil then
        return false
    end
    local idx = self._activeIndex[obj]
    if idx == nil then
        return false
    end

    local lastIdx = self._activeCount
    local lastObj = self._active[lastIdx]
    if idx ~= lastIdx then
        self._active[idx] = lastObj
        self._activeIndex[lastObj] = idx
    end
    self._active[lastIdx] = nil
    self._activeCount = lastIdx - 1
    self._activeIndex[obj] = nil
    self._gen[obj] = (self._gen[obj] or 0) + 1

    local freeIdx = self._freeCount + 1
    self._freeCount = freeIdx
    self._free[freeIdx] = obj

    self._resetFn(obj)
    return true
end

function PoolMethods:ReleaseAll()
    local n = self._activeCount
    if n == 0 then
        return 0
    end

    local active = self._active
    local activeIndex = self._activeIndex
    local free = self._free
    local gen = self._gen
    local freeCount = self._freeCount
    local resetFn = self._resetFn
    local toReset = nil
    local toResetCount = 0
    if resetFn ~= defaultReset then
        toReset = {}
    end

    self._activeCount = 0
    for i = 1, n do
        local obj = active[i]
        active[i] = nil
        if obj ~= nil then
            activeIndex[obj] = nil
            gen[obj] = (gen[obj] or 0) + 1
            freeCount = freeCount + 1
            free[freeCount] = obj
            if toReset ~= nil then
                toResetCount = toResetCount + 1
                toReset[toResetCount] = obj
            end
        end
    end
    self._freeCount = freeCount

    if toReset ~= nil then
        for i = 1, toResetCount do
            local obj = toReset[i]
            if activeIndex[obj] == nil then
                resetFn(obj)
            end
        end
    end
    return n
end

function PoolMethods:ForEachActive(fn)
    if type(fn) ~= "function" then
        error("Pool:ForEachActive requires a function", 2)
    end
    local n = self._activeCount
    if n == 0 then
        return
    end

    local snap
    local genSnap
    if self._iterDepth == 0 then
        snap = self._iterScratch
        genSnap = self._iterGenScratch
    else
        snap = {}
        genSnap = {}
    end

    local active = self._active
    local gen = self._gen
    for i = 1, n do
        local obj = active[i]
        snap[i] = obj
        genSnap[i] = gen[obj] or 0
    end

    self._iterDepth = self._iterDepth + 1
    local errObj = nil
    local activeIndex = self._activeIndex

    for i = 1, n do
        local obj = snap[i]
        local expectedGen = genSnap[i]
        snap[i] = nil
        genSnap[i] = nil
        if obj ~= nil and activeIndex[obj] ~= nil and (gen[obj] or 0) == expectedGen then
            local ok, res = pcall(fn, obj)
            if not ok then
                errObj = res
                for j = i + 1, n do
                    snap[j] = nil
                    genSnap[j] = nil
                end
                break
            end
            if res == false then
                for j = i + 1, n do
                    snap[j] = nil
                    genSnap[j] = nil
                end
                break
            end
        end
    end

    self._iterDepth = self._iterDepth - 1
    if errObj ~= nil then
        error(errObj, 0)
    end
end

function PoolMethods:GetStats()
    return {
        active = self._activeCount,
        capacity = self._capacity,
        highWater = self._highWater,
        totalCreated = self._totalCreated,
    }
end

function PoolMethods:GetActiveCount()
    return self._activeCount
end

function PoolMethods:GetCapacity()
    return self._capacity
end

function PoolMethods:IsFull()
    return self._activeCount >= self._capacity
end

function PoolMethods:IsActive(obj)
    if obj == nil then
        return false
    end
    return self._activeIndex[obj] ~= nil
end
