local addonName, NS = ...
if type(NS) ~= "table" then
    NS = {}
end
NS.UI = NS.UI or {}
NS.UI.PoolRenderer = {}
local PoolRenderer = NS.UI.PoolRenderer

local Compat = NS.Compat

local type = type
local pairs = pairs
local ipairs = ipairs
local math_floor = math.floor
local math_min = math.min
local math_max = math.max
local math_abs = math.abs
local math_sqrt = math.sqrt
local math_atan2 = math.atan2
local tostring = tostring
local string_format = string.format

local DEFAULT_CAPS = {
    enemies = 140,
    projectiles = 160,
    zones = 32,
    pickups = 150,
    fct = 40,
    hitFlashes = 16,
    arcs = 16,
}

local function safeGetTime()
    if type(GetTime) == "function" then
        local ok, t = pcall(GetTime)
        if ok and type(t) == "number" then
            return t
        end
    end
    return nil
end

local function resolvePoolList(poolEntry)
    if type(poolEntry) ~= "table" then
        return nil, 0
    end
    if type(poolEntry.active) == "table" then
        local c = type(poolEntry.count) == "number" and poolEntry.count or #poolEntry.active
        return poolEntry.active, c
    end
    if type(poolEntry.items) == "table" then
        local c = type(poolEntry.count) == "number" and poolEntry.count or #poolEntry.items
        return poolEntry.items, c
    end
    return poolEntry, #poolEntry
end

local function applyEntityVisual(tex, iconPath, colorTbl, fallbackR, fallbackG, fallbackB, fallbackA)
    local cr, cg, cb, ca = fallbackR, fallbackG, fallbackB, fallbackA
    if type(colorTbl) == "table" then
        cr = colorTbl[1] or cr
        cg = colorTbl[2] or cg
        cb = colorTbl[3] or cb
        ca = colorTbl[4] or ca
    end
    local icon, r, g, b, a = Compat.IconOrColor(iconPath, cr, cg, cb, ca)
    if icon then
        tex:SetTexture(icon)
        tex:SetVertexColor(r, g, b, a)
    else
        tex:SetColorTexture(r, g, b, a)
    end
end

local PoolRendererMethods = {}
local PoolRendererMeta = { __index = PoolRendererMethods }

function PoolRenderer.New(arenaFrame, caps)
    local stateCaps = NS.State and NS.State.CAPS or nil
    local c = type(caps) == "table" and caps or {}
    local capEnemies = c.enemies or (stateCaps and stateCaps.ENEMIES) or DEFAULT_CAPS.enemies
    local capProjectiles = c.projectiles or (stateCaps and stateCaps.PROJECTILES) or DEFAULT_CAPS.projectiles
    local capZones = c.zones or (stateCaps and stateCaps.ZONES) or DEFAULT_CAPS.zones
    local capPickups = c.pickups or (stateCaps and stateCaps.PICKUPS) or DEFAULT_CAPS.pickups
    local capFct = c.fct or (stateCaps and stateCaps.FCT) or DEFAULT_CAPS.fct
    local capFlashes = c.hitFlashes or DEFAULT_CAPS.hitFlashes
    local capArcs = c.arcs or DEFAULT_CAPS.arcs

    local playerTex = arenaFrame:CreateTexture(nil, "ARTWORK")
    playerTex:SetSize(28, 28)
    playerTex:SetColorTexture(0.35, 0.78, 0.95, 1.0)
    playerTex:Hide()

    local playerAuraTex = arenaFrame:CreateTexture(nil, "ARTWORK")
    playerAuraTex:SetSize(38, 38)
    playerAuraTex:SetColorTexture(0.95, 0.88, 0.35, 0.38)
    playerAuraTex:SetBlendMode("ADD")
    playerAuraTex:Hide()

    local zonePool = {}
    for i = 1, capZones do
        local tex = arenaFrame:CreateTexture(nil, "BACKGROUND")
        tex:SetSize(48, 48)
        tex:SetBlendMode("ADD")
        tex:Hide()
        zonePool[i] = tex
    end

    local pickupPool = {}
    for i = 1, capPickups do
        local tex = arenaFrame:CreateTexture(nil, "ARTWORK")
        tex:SetSize(14, 14)
        tex:Hide()
        pickupPool[i] = tex
    end

    local enemyPool = {}
    for i = 1, capEnemies do
        local tex = arenaFrame:CreateTexture(nil, "ARTWORK")
        tex:SetSize(24, 24)
        tex:Hide()

        local hpBg = arenaFrame:CreateTexture(nil, "OVERLAY")
        hpBg:SetSize(24, 4)
        hpBg:SetColorTexture(0.08, 0.08, 0.08, 0.85)
        hpBg:Hide()

        local hpFill = arenaFrame:CreateTexture(nil, "OVERLAY")
        hpFill:SetSize(22, 2)
        hpFill:SetColorTexture(0.88, 0.18, 0.18, 0.95)
        hpFill:Hide()

        enemyPool[i] = {
            tex = tex,
            hpBg = hpBg,
            hpFill = hpFill,
        }
    end

    local projPool = {}
    for i = 1, capProjectiles do
        local tex = arenaFrame:CreateTexture(nil, "OVERLAY")
        tex:SetSize(12, 12)
        tex:Hide()
        projPool[i] = tex
    end

    local hitFlashPool = {}
    for i = 1, capFlashes do
        local tex = arenaFrame:CreateTexture(nil, "OVERLAY")
        tex:SetSize(26, 26)
        tex:SetColorTexture(1.0, 0.92, 0.65, 0.70)
        tex:SetBlendMode("ADD")
        tex:Hide()
        hitFlashPool[i] = {
            tex = tex,
            active = false,
            age = 0,
            duration = 0.12,
            worldX = 0,
            worldY = 0,
        }
    end

    local arcPool = {}
    for i = 1, capArcs do
        local tex = arenaFrame:CreateTexture(nil, "OVERLAY")
        tex:SetSize(40, 3)
        tex:SetColorTexture(0.45, 0.85, 1.0, 0.90)
        tex:SetBlendMode("ADD")
        tex:Hide()
        arcPool[i] = {
            tex = tex,
            active = false,
            age = 0,
            duration = 0.14,
            x1 = 0,
            y1 = 0,
            x2 = 0,
            y2 = 0,
            r = 0.45,
            g = 0.85,
            b = 1.0,
        }
    end

    local fctPool = {}
    for i = 1, capFct do
        local fs = arenaFrame:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
        fs:SetText("")
        fs:SetTextColor(1.0, 0.92, 0.45, 1.0)
        fs:Hide()
        fctPool[i] = {
            fs = fs,
            active = false,
            age = 0,
            duration = 0.70,
            worldX = 0,
            worldY = 0,
        }
    end

    local inst = {
        arenaFrame = arenaFrame,
        caps = {
            enemies = capEnemies,
            projectiles = capProjectiles,
            zones = capZones,
            pickups = capPickups,
            fct = capFct,
            hitFlashes = capFlashes,
            arcs = capArcs,
        },
        playerTex = playerTex,
        playerAuraTex = playerAuraTex,
        zonePool = zonePool,
        pickupPool = pickupPool,
        enemyPool = enemyPool,
        projPool = projPool,
        hitFlashPool = hitFlashPool,
        arcPool = arcPool,
        fctPool = fctPool,
        _prevZones = 0,
        _prevPickups = 0,
        _prevEnemies = 0,
        _prevProjs = 0,
        _fctCursor = 1,
        _flashCursor = 1,
        _arcCursor = 1,
        _lastRenderTime = safeGetTime(),
    }

    setmetatable(inst, PoolRendererMeta)
    return inst
end

function PoolRendererMethods:SpawnFCT(worldX, worldY, text, r, g, b)
    local cap = self.caps.fct
    if cap <= 0 then
        return
    end
    local pool = self.fctPool
    local chosen = nil
    for i = 1, cap do
        local idx = ((self._fctCursor + i - 2) % cap) + 1
        if not pool[idx].active then
            chosen = pool[idx]
            self._fctCursor = (idx % cap) + 1
            break
        end
    end
    if not chosen then
        local idx = self._fctCursor
        chosen = pool[idx]
        self._fctCursor = (idx % cap) + 1
    end
    chosen.active = true
    chosen.age = 0
    chosen.duration = 0.70
    chosen.worldX = worldX or 0
    chosen.worldY = worldY or 0
    chosen.fs:SetText(text)
    chosen.fs:SetTextColor(r or 1.0, g or 0.92, b or 0.45, 1.0)
end

function PoolRendererMethods:SpawnHitFlash(worldX, worldY)
    local cap = self.caps.hitFlashes
    if cap <= 0 then
        return
    end
    local pool = self.hitFlashPool
    local idx = self._flashCursor
    self._flashCursor = (idx % cap) + 1
    local slot = pool[idx]
    slot.active = true
    slot.age = 0
    slot.duration = 0.12
    slot.worldX = worldX or 0
    slot.worldY = worldY or 0
end

function PoolRendererMethods:SpawnChainArc(x1, y1, x2, y2, colorTbl)
    local cap = self.caps.arcs
    if cap <= 0 then
        return
    end
    local pool = self.arcPool
    local idx = self._arcCursor
    self._arcCursor = (idx % cap) + 1
    local slot = pool[idx]
    slot.active = true
    slot.age = 0
    slot.duration = 0.14
    slot.x1 = x1 or 0
    slot.y1 = y1 or 0
    slot.x2 = x2 or 0
    slot.y2 = y2 or 0
    if type(colorTbl) == "table" then
        slot.r = colorTbl[1] or 0.45
        slot.g = colorTbl[2] or 0.85
        slot.b = colorTbl[3] or 1.0
    else
        slot.r, slot.g, slot.b = 0.45, 0.85, 1.0
    end
end

function PoolRendererMethods:Render(snapshot, events)
    if type(snapshot) ~= "table" then
        self:Reset()
        return
    end

    local arenaFrame = self.arenaFrame
    local player = type(snapshot.player) == "table" and snapshot.player or nil
    local px = player and player.x or 0
    local py = player and player.y or 0

    local arenaTbl = (type(snapshot.arena) == "table") and snapshot.arena or nil
    local viewW = (arenaFrame.GetWidth and arenaFrame:GetWidth()) or (arenaTbl and type(arenaTbl.width) == "number" and arenaTbl.width) or 800
    local viewH = (arenaFrame.GetHeight and arenaFrame:GetHeight()) or (arenaTbl and type(arenaTbl.height) == "number" and arenaTbl.height) or 600
    local halfW = viewW * 0.5 + 80
    local halfH = viewH * 0.5 + 80

    -- Player sprite & optional invulnerability aura
    if player then
        local heroDef = snapshot.heroId and NS.Data and NS.Data.Heroes and NS.Data.Heroes[snapshot.heroId] or nil
        local pColor = heroDef and heroDef.color or nil
        local pIcon = heroDef and heroDef.icon or nil
        local pSize = (player.radius or 14) * 2
        self.playerTex:SetSize(pSize, pSize)
        applyEntityVisual(self.playerTex, pIcon, pColor, 0.35, 0.78, 0.95, 1.0)
        self.playerTex:ClearAllPoints()
        self.playerTex:SetPoint("CENTER", arenaFrame, "CENTER", 0, 0)
        self.playerTex:Show()

        if (player.invincibleTimer or 0) > 0 then
            self.playerAuraTex:SetSize(pSize + 10, pSize + 10)
            self.playerAuraTex:ClearAllPoints()
            self.playerAuraTex:SetPoint("CENTER", arenaFrame, "CENTER", 0, 0)
            self.playerAuraTex:Show()
        else
            self.playerAuraTex:ClearAllPoints()
            self.playerAuraTex:Hide()
        end
    else
        self.playerTex:ClearAllPoints()
        self.playerTex:Hide()
        self.playerAuraTex:ClearAllPoints()
        self.playerAuraTex:Hide()
    end

    local pools = type(snapshot.pools) == "table" and snapshot.pools or nil

    -- 1. AoE Zones
    local zoneList, zoneCount = resolvePoolList(pools and pools.zones)
    local shownZones = 0
    if zoneList and zoneCount > 0 then
        local limit = math_min(zoneCount, self.caps.zones)
        local zPool = self.zonePool
        for i = 1, limit do
            local z = zoneList[i]
            if type(z) == "table" then
                local sx = (z.x or 0) - px
                local sy = (z.y or 0) - py
                local rad = z.radius or 30
                if math_abs(sx) <= halfW + rad and math_abs(sy) <= halfH + rad then
                    shownZones = shownZones + 1
                    local tex = zPool[shownZones]
                    local diam = math_max(16, rad * 2)
                    tex:SetSize(diam, diam)
                    applyEntityVisual(tex, z.icon, z.color, 0.95, 0.78, 0.25, 0.35)
                    tex:ClearAllPoints()
                    tex:SetPoint("CENTER", arenaFrame, "CENTER", sx, sy)
                    tex:Show()
                end
            end
        end
    end
    for i = shownZones + 1, self._prevZones do
        local tex = self.zonePool[i]
        tex:ClearAllPoints()
        tex:Hide()
    end
    self._prevZones = shownZones

    -- 2. Pickups
    local pickupList, pickupCount = resolvePoolList(pools and pools.pickups)
    local shownPickups = 0
    if pickupList and pickupCount > 0 then
        local limit = math_min(pickupCount, self.caps.pickups)
        local pkPool = self.pickupPool
        for i = 1, limit do
            local pk = pickupList[i]
            if type(pk) == "table" then
                local sx = (pk.x or 0) - px
                local sy = (pk.y or 0) - py
                if math_abs(sx) <= halfW and math_abs(sy) <= halfH then
                    shownPickups = shownPickups + 1
                    local tex = pkPool[shownPickups]
                    local size = (pk.kind == "chest") and 22 or ((pk.radius or 8) * 1.8)
                    tex:SetSize(size, size)
                    local def = NS.Data and NS.Data.Pickups and NS.Data.Pickups[pk.pickupId or pk.kind] or nil
                    local icon = pk.icon or (def and def.icon)
                    local color = pk.color or (def and def.color)
                    applyEntityVisual(tex, icon, color, 0.28, 0.72, 1.0, 1.0)
                    tex:ClearAllPoints()
                    tex:SetPoint("CENTER", arenaFrame, "CENTER", sx, sy)
                    tex:Show()
                end
            end
        end
    end
    for i = shownPickups + 1, self._prevPickups do
        local tex = self.pickupPool[i]
        tex:ClearAllPoints()
        tex:Hide()
    end
    self._prevPickups = shownPickups

    -- 3. Enemies
    local enemyList, enemyCount = resolvePoolList(pools and pools.enemies)
    local shownEnemies = 0
    if enemyList and enemyCount > 0 then
        local limit = math_min(enemyCount, self.caps.enemies)
        local ePool = self.enemyPool
        for i = 1, limit do
            local e = enemyList[i]
            if type(e) == "table" then
                local sx = (e.x or 0) - px
                local sy = (e.y or 0) - py
                local rad = e.radius or (e.isBoss and 26 or (e.isElite and 18 or 13))
                if math_abs(sx) <= halfW + rad and math_abs(sy) <= halfH + rad then
                    shownEnemies = shownEnemies + 1
                    local slot = ePool[shownEnemies]
                    local size = math_max(16, rad * 2)
                    slot.tex:SetSize(size, size)
                    local def = NS.Data and NS.Data.Enemies and NS.Data.Enemies[e.enemyId or e.kind] or nil
                    local icon = e.icon or (def and def.icon)
                    local color = e.color or (def and def.color)
                    local fr, fg, fb = 0.85, 0.25, 0.25
                    if e.isBoss then
                        fr, fg, fb = 0.92, 0.15, 0.62
                    elseif e.isElite then
                        fr, fg, fb = 0.95, 0.62, 0.18
                    end
                    applyEntityVisual(slot.tex, icon, color, fr, fg, fb, 1.0)
                    slot.tex:ClearAllPoints()
                    slot.tex:SetPoint("CENTER", arenaFrame, "CENTER", sx, sy)
                    slot.tex:Show()

                    local maxHp = e.maxHp or 0
                    local hp = e.hp or 0
                    if (e.isBoss or e.isElite or (maxHp > 0 and hp < maxHp)) and maxHp > 0 then
                        local barW = math_max(20, size)
                        local pct = Compat.Clamp(hp / maxHp, 0, 1)
                        local fillW = math_max(1, math_floor((barW - 2) * pct))
                        slot.hpBg:SetSize(barW, 4)
                        slot.hpBg:ClearAllPoints()
                        slot.hpBg:SetPoint("BOTTOM", slot.tex, "TOP", 0, 2)
                        slot.hpBg:Show()

                        slot.hpFill:SetSize(fillW, 2)
                        if e.isBoss then
                            slot.hpFill:SetColorTexture(0.95, 0.20, 0.65, 1.0)
                        elseif e.isElite then
                            slot.hpFill:SetColorTexture(1.0, 0.65, 0.15, 1.0)
                        else
                            slot.hpFill:SetColorTexture(0.90, 0.20, 0.20, 1.0)
                        end
                        slot.hpFill:ClearAllPoints()
                        slot.hpFill:SetPoint("LEFT", slot.hpBg, "LEFT", 1, 0)
                        slot.hpFill:Show()
                    else
                        slot.hpBg:ClearAllPoints()
                        slot.hpBg:Hide()
                        slot.hpFill:ClearAllPoints()
                        slot.hpFill:Hide()
                    end
                end
            end
        end
    end
    for i = shownEnemies + 1, self._prevEnemies do
        local slot = self.enemyPool[i]
        slot.tex:ClearAllPoints()
        slot.tex:Hide()
        slot.hpBg:ClearAllPoints()
        slot.hpBg:Hide()
        slot.hpFill:ClearAllPoints()
        slot.hpFill:Hide()
    end
    self._prevEnemies = shownEnemies

    -- 4. Projectiles
    local projList, projCount = resolvePoolList(pools and pools.projectiles)
    local shownProjs = 0
    if projList and projCount > 0 then
        local limit = math_min(projCount, self.caps.projectiles)
        local pPool = self.projPool
        for i = 1, limit do
            local p = projList[i]
            if type(p) == "table" then
                local sx = (p.x or 0) - px
                local sy = (p.y or 0) - py
                if math_abs(sx) <= halfW and math_abs(sy) <= halfH then
                    shownProjs = shownProjs + 1
                    local tex = pPool[shownProjs]
                    local size = math_max(8, (p.radius or 6) * 2)
                    tex:SetSize(size, size)
                    local fr, fg, fb = 0.45, 0.88, 1.0
                    if p.isEnemy then
                        fr, fg, fb = 0.95, 0.25, 0.35
                    end
                    applyEntityVisual(tex, p.icon, p.color, fr, fg, fb, 1.0)
                    tex:ClearAllPoints()
                    tex:SetPoint("CENTER", arenaFrame, "CENTER", sx, sy)
                    tex:Show()
                end
            end
        end
    end
    for i = shownProjs + 1, self._prevProjs do
        local tex = self.projPool[i]
        tex:ClearAllPoints()
        tex:Hide()
    end
    self._prevProjs = shownProjs

    -- 5. Advance transient FCT / HitFlash / ChainArc timers
    local now = safeGetTime()
    local dt = 0.016
    if now and self._lastRenderTime then
        dt = Compat.Clamp(now - self._lastRenderTime, 0, 0.1)
    end
    self._lastRenderTime = now

    local fctPool = self.fctPool
    for i = 1, self.caps.fct do
        local f = fctPool[i]
        if f.active then
            f.age = f.age + dt
            if f.age >= f.duration then
                f.active = false
                f.fs:ClearAllPoints()
                f.fs:Hide()
            end
        end
    end

    local flashPool = self.hitFlashPool
    for i = 1, self.caps.hitFlashes do
        local fl = flashPool[i]
        if fl.active then
            fl.age = fl.age + dt
            if fl.age >= fl.duration then
                fl.active = false
                fl.tex:ClearAllPoints()
                fl.tex:Hide()
            end
        end
    end

    local arcPool = self.arcPool
    for i = 1, self.caps.arcs do
        local ac = arcPool[i]
        if ac.active then
            ac.age = ac.age + dt
            if ac.age >= ac.duration then
                ac.active = false
                ac.tex:ClearAllPoints()
                ac.tex:Hide()
            end
        end
    end

    -- 6. Process transient events (nil-safe; never activates FCT if events == nil)
    if type(events) == "table" then
        local nEvents = #events
        local spawnedFctThisFrame = 0
        local maxFct = self.caps.fct
        for i = 1, nEvents do
            local ev = events[i]
            if type(ev) == "table" then
                local kind = ev.kind
                if kind == "damage" and spawnedFctThisFrame < maxFct then
                    local amt = math_floor((ev.amount or 0) + 0.5)
                    if amt > 0 then
                        spawnedFctThisFrame = spawnedFctThisFrame + 1
                        self:SpawnFCT(ev.x or px, ev.y or py, tostring(amt), 1.0, 0.92, 0.40)
                        self:SpawnHitFlash(ev.x or px, ev.y or py)
                    end
                elseif kind == "player_hit" and spawnedFctThisFrame < maxFct then
                    local amt = math_floor((ev.amount or 0) + 0.5)
                    if amt > 0 then
                        spawnedFctThisFrame = spawnedFctThisFrame + 1
                        self:SpawnFCT(ev.x or px, (ev.y or py) + 12, string_format("-%d", amt), 1.0, 0.25, 0.25)
                    end
                elseif kind == "heal" and spawnedFctThisFrame < maxFct then
                    local amt = math_floor((ev.amount or 0) + 0.5)
                    if amt > 0 then
                        spawnedFctThisFrame = spawnedFctThisFrame + 1
                        self:SpawnFCT(px, py + 14, string_format("+%d", amt), 0.30, 0.95, 0.40)
                    end
                elseif kind == "gold" and spawnedFctThisFrame < maxFct then
                    local amt = math_floor((ev.amount or 0) + 0.5)
                    if amt > 0 then
                        spawnedFctThisFrame = spawnedFctThisFrame + 1
                        self:SpawnFCT(px, py + 18, string_format("+%dg", amt), 1.0, 0.84, 0.20)
                    end
                elseif kind == "revive" and spawnedFctThisFrame < maxFct then
                    spawnedFctThisFrame = spawnedFctThisFrame + 1
                    self:SpawnFCT(ev.x or px, (ev.y or py) + 20, "Second Wind!", 1.0, 0.96, 0.65)
                elseif kind == "chain_arc" then
                    self:SpawnChainArc(ev.x1, ev.y1, ev.x2, ev.y2, ev.color)
                end
            end
        end
    end

    -- 7. Position & show active FCT / HitFlashes / ChainArcs
    for i = 1, self.caps.fct do
        local f = fctPool[i]
        if f.active then
            local progress = f.age / f.duration
            local sx = f.worldX - px
            local sy = (f.worldY - py) + 10 + progress * 26
            if math_abs(sx) <= halfW and math_abs(sy) <= halfH then
                f.fs:SetAlpha(1.0 - progress * 0.75)
                f.fs:ClearAllPoints()
                f.fs:SetPoint("CENTER", arenaFrame, "CENTER", sx, sy)
                f.fs:Show()
            else
                f.fs:ClearAllPoints()
                f.fs:Hide()
            end
        end
    end

    for i = 1, self.caps.hitFlashes do
        local fl = flashPool[i]
        if fl.active then
            local sx = fl.worldX - px
            local sy = fl.worldY - py
            if math_abs(sx) <= halfW and math_abs(sy) <= halfH then
                fl.tex:SetAlpha(0.75 * (1.0 - fl.age / fl.duration))
                fl.tex:ClearAllPoints()
                fl.tex:SetPoint("CENTER", arenaFrame, "CENTER", sx, sy)
                fl.tex:Show()
            else
                fl.tex:ClearAllPoints()
                fl.tex:Hide()
            end
        end
    end

    for i = 1, self.caps.arcs do
        local ac = arcPool[i]
        if ac.active then
            local mx = (ac.x1 + ac.x2) * 0.5 - px
            local my = (ac.y1 + ac.y2) * 0.5 - py
            local dx = ac.x2 - ac.x1
            local dy = ac.y2 - ac.y1
            local len = math_sqrt(dx * dx + dy * dy)
            if len > 1 and math_abs(mx) <= halfW + len and math_abs(my) <= halfH + len then
                ac.tex:SetSize(len, 3)
                ac.tex:SetColorTexture(ac.r, ac.g, ac.b, 0.90 * (1.0 - ac.age / ac.duration))
                if ac.tex.SetRotation then
                    ac.tex:SetRotation(math_atan2(dy, dx))
                end
                ac.tex:ClearAllPoints()
                ac.tex:SetPoint("CENTER", arenaFrame, "CENTER", mx, my)
                ac.tex:Show()
            else
                ac.tex:ClearAllPoints()
                ac.tex:Hide()
            end
        end
    end
end

function PoolRendererMethods:Reset()
    self.playerTex:ClearAllPoints()
    self.playerTex:Hide()
    self.playerAuraTex:ClearAllPoints()
    self.playerAuraTex:Hide()

    for i = 1, self.caps.zones do
        local tex = self.zonePool[i]
        tex:ClearAllPoints()
        tex:Hide()
    end
    self._prevZones = 0

    for i = 1, self.caps.pickups do
        local tex = self.pickupPool[i]
        tex:ClearAllPoints()
        tex:Hide()
    end
    self._prevPickups = 0

    for i = 1, self.caps.enemies do
        local slot = self.enemyPool[i]
        slot.tex:ClearAllPoints()
        slot.tex:Hide()
        slot.hpBg:ClearAllPoints()
        slot.hpBg:Hide()
        slot.hpFill:ClearAllPoints()
        slot.hpFill:Hide()
    end
    self._prevEnemies = 0

    for i = 1, self.caps.projectiles do
        local tex = self.projPool[i]
        tex:ClearAllPoints()
        tex:Hide()
    end
    self._prevProjs = 0

    for i = 1, self.caps.hitFlashes do
        local fl = self.hitFlashPool[i]
        fl.active = false
        fl.age = 0
        fl.tex:ClearAllPoints()
        fl.tex:Hide()
    end

    for i = 1, self.caps.arcs do
        local ac = self.arcPool[i]
        ac.active = false
        ac.age = 0
        ac.tex:ClearAllPoints()
        ac.tex:Hide()
    end

    for i = 1, self.caps.fct do
        local f = self.fctPool[i]
        f.active = false
        f.age = 0
        f.fs:SetText("")
        f.fs:ClearAllPoints()
        f.fs:Hide()
    end
end
