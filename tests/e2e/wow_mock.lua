-- tests/e2e/wow_mock.lua
-- Strict Lua 5.1 headless World of Warcraft Forever (16001) API & Frame Mock.
-- Compatible with both PUC Lua 5.1 and LuaJIT 2.1.

local WowMock = {}
WowMock.__index = WowMock

local function clamp(v, lo, hi)
  if v < lo then return lo end
  if v > hi then return hi end
  return v
end

local function strtrimImpl(s, chars)
  if type(s) ~= "string" then
    error("strtrim expected string, got " .. type(s), 2)
  end
  if chars == nil or chars == "" then
    return (s:gsub("^%s*(.-)%s*$", "%1"))
  end
  local escaped = chars:gsub("([%^%$%(%)%%%.%[%]%*%+%-%?])", "%%%1")
  local patStart = "^[" .. escaped .. "]*"
  local patEnd = "[" .. escaped .. "]*$"
  return (s:gsub(patStart, ""):gsub(patEnd, ""))
end

local function strsplitImpl(delim, str, pieces)
  if type(delim) ~= "string" or delim == "" then
    error("strsplit expected non-empty delimiter string", 2)
  end
  if type(str) ~= "string" then
    error("strsplit expected string subject, got " .. type(str), 2)
  end
  local results = {}
  local count = 0
  local startIdx = 1
  local maxPieces = pieces and tonumber(pieces) or nil
  local plain = true
  while true do
    if maxPieces and count >= (maxPieces - 1) then
      count = count + 1
      results[count] = str:sub(startIdx)
      break
    end
    local s, e = str:find(delim, startIdx, plain)
    if not s then
      count = count + 1
      results[count] = str:sub(startIdx)
      break
    end
    count = count + 1
    results[count] = str:sub(startIdx, s - 1)
    startIdx = e + 1
  end
  return unpack(results, 1, count)
end

local function strjoinImpl(delim, ...)
  local n = select("#", ...)
  local parts = {}
  for i = 1, n do
    parts[i] = tostring(select(i, ...))
  end
  return table.concat(parts, delim or "")
end

local function wipeImpl(t)
  if type(t) ~= "table" then
    error("wipe expected table, got " .. type(t), 2)
  end
  for k in pairs(t) do
    t[k] = nil
  end
  return t
end

local function copyTableImpl(t, shallow, seen)
  if type(t) ~= "table" then
    return t
  end
  seen = seen or {}
  if seen[t] then
    return seen[t]
  end
  local copy = {}
  seen[t] = copy
  for k, v in pairs(t) do
    if shallow then
      copy[k] = v
    else
      copy[copyTableImpl(k, false, seen)] = copyTableImpl(v, false, seen)
    end
  end
  return copy
end

local function mixinImpl(object, ...)
  local n = select("#", ...)
  for i = 1, n do
    local mixin = select(i, ...)
    if type(mixin) == "table" then
      for k, v in pairs(mixin) do
        object[k] = v
      end
    end
  end
  return object
end

local function createFromMixinsImpl(...)
  return mixinImpl({}, ...)
end

local function tContainsImpl(t, item)
  if type(t) ~= "table" then return false end
  for _, v in pairs(t) do
    if v == item then return true end
  end
  return false
end

-- Pure Lua 5.1 32-bit bit library fallback (when LuaJIT bit is absent)
local function buildBitLib()
  if type(_G.bit) == "table" and type(_G.bit.band) == "function" then
    local b = {}
    for k, v in pairs(_G.bit) do b[k] = v end
    return b
  end
  local MOD = 4294967296
  local function norm32(x)
    x = math.floor(x) % MOD
    if x < 0 then x = x + MOD end
    return x
  end
  local function bitOp(a, b, mode)
    a = norm32(a)
    b = norm32(b)
    local res = 0
    local bitVal = 1
    for _ = 1, 32 do
      local abit = a % 2
      local bbit = b % 2
      local out = 0
      if mode == 1 then
        out = (abit == 1 and bbit == 1) and 1 or 0
      elseif mode == 2 then
        out = (abit == 1 or bbit == 1) and 1 or 0
      elseif mode == 3 then
        out = (abit ~= bbit) and 1 or 0
      end
      if out == 1 then
        res = res + bitVal
      end
      a = math.floor(a / 2)
      b = math.floor(b / 2)
      bitVal = bitVal * 2
    end
    return res
  end
  return {
    band = function(a, b) return bitOp(a, b, 1) end,
    bor = function(a, b) return bitOp(a, b, 2) end,
    bxor = function(a, b) return bitOp(a, b, 3) end,
    bnot = function(a) return (MOD - 1) - norm32(a) end,
    lshift = function(a, n) return norm32(norm32(a) * (2 ^ (n % 32))) end,
    rshift = function(a, n) return math.floor(norm32(a) / (2 ^ (n % 32))) end,
    arshift = function(a, n)
      a = norm32(a)
      n = n % 32
      local shifted = math.floor(a / (2 ^ n))
      if a >= 2147483648 and n > 0 then
        local fill = (MOD - 1) - ((2 ^ (32 - n)) - 1)
        shifted = shifted + fill
      end
      return norm32(shifted)
    end,
  }
end

-- Deep-copy purely serializable SavedVariables (rejects functions/userdata/cycles)
local function cloneSavedData(val, path, active)
  local t = type(val)
  if t == "nil" or t == "boolean" or t == "number" or t == "string" then
    return val
  end
  if t ~= "table" then
    error("SavedVariables cannot store type '" .. t .. "' at " .. path, 2)
  end
  if active[val] then
    error("SavedVariables contains cyclic table reference at " .. path, 2)
  end
  active[val] = true
  local out = {}
  for k, v in pairs(val) do
    local kt = type(k)
    if kt ~= "string" and kt ~= "number" then
      error("SavedVariables key must be string or number at " .. path, 2)
    end
    out[k] = cloneSavedData(v, path .. "." .. tostring(k), active)
  end
  active[val] = nil
  return out
end

local FORBIDDEN_GLOBALS = {
  io = true,
  os = true,
  require = true,
  dofile = true,
  loadfile = true,
  package = true,
  module = true,
  setfenv = true,
  getfenv = true,
  debug = true,
  arg1 = true,
  this = true,
  GetSpellInfo = true,
  GetItemInfo = true,
  GetAddOnMetadata = true,
  C_Secrets = true,
  UnitHealth = true,
  UnitHealthMax = true,
  UnitPower = true,
  UnitPowerMax = true,
  UnitAura = true,
  UnitBuff = true,
  UnitDebuff = true,
  CombatLogGetCurrentEventInfo = true,
}

local SECRET_GLOBALS = {
  C_Secrets = true,
  UnitHealth = true,
  UnitHealthMax = true,
  UnitPower = true,
  UnitPowerMax = true,
  UnitAura = true,
  UnitBuff = true,
  UnitDebuff = true,
  CombatLogGetCurrentEventInfo = true,
}

-- BackdropTemplateMixin (9-slice support for CreateFrame(..., "BackdropTemplate"))
local BackdropTemplateMixin = {}

function BackdropTemplateMixin:OnBackdropLoaded()
  self._backdropApplied = true
end

function BackdropTemplateMixin:SetBackdrop(backdropInfo)
  if backdropInfo == nil then
    self._backdropInfo = nil
    self._backdropApplied = false
    return
  end
  if type(backdropInfo) ~= "table" then
    error("SetBackdrop expected table or nil", 2)
  end
  self._backdropInfo = copyTableImpl(backdropInfo, false)
  self._backdropApplied = true
end

function BackdropTemplateMixin:GetBackdrop()
  if not self._backdropInfo then return nil end
  return copyTableImpl(self._backdropInfo, false)
end

function BackdropTemplateMixin:SetBackdropColor(r, g, b, a)
  self._backdropColor = { r or 1, g or 1, b or 1, a == nil and 1 or a }
end

function BackdropTemplateMixin:GetBackdropColor()
  local c = self._backdropColor or { 1, 1, 1, 1 }
  return c[1], c[2], c[3], c[4]
end

function BackdropTemplateMixin:SetBackdropBorderColor(r, g, b, a)
  self._backdropBorderColor = { r or 1, g or 1, b or 1, a == nil and 1 or a }
end

function BackdropTemplateMixin:GetBackdropBorderColor()
  local c = self._backdropBorderColor or { 1, 1, 1, 1 }
  return c[1], c[2], c[3], c[4]
end

function BackdropTemplateMixin:ClearBackdrop()
  self._backdropInfo = nil
  self._backdropApplied = false
end

function BackdropTemplateMixin:ApplyBackdrop()
  self._backdropApplied = self._backdropInfo ~= nil
end

function BackdropTemplateMixin:HasBackdropInfo()
  return self._backdropInfo ~= nil
end

-- Helper to resolve point anchor rect
local function resolvePointFraction(point)
  point = tostring(point or "CENTER"):upper()
  local fx, fy = 0.5, 0.5
  if point:find("LEFT") then fx = 0.0
  elseif point:find("RIGHT") then fx = 1.0 end
  if point:find("BOTTOM") then fy = 0.0
  elseif point:find("TOP") then fy = 1.0 end
  return fx, fy
end

local function computeRegionRect(region, mock, visited)
  visited = visited or {}
  if visited[region] then
    return nil
  end
  visited[region] = true

  if region == mock._uiParent then
    return 0, 0, mock._screenWidth, mock._screenHeight
  end

  local points = region._points
  if not points or #points == 0 then
    return nil
  end

  local w = region._width
  local h = region._height

  -- Check if two opposing anchors define width/height (e.g. SetAllPoints)
  local leftEdge, rightEdge, bottomEdge, topEdge
  local cx, cy

  for i = 1, #points do
    local p = points[i]
    local rel = p.relTo or region._parent or mock._uiParent
    local rl, rb, rw, rh = computeRegionRect(rel, mock, visited)
    if rl == nil then
      rl, rb, rw, rh = 0, 0, mock._screenWidth, mock._screenHeight
    end
    local rfx, rfy = resolvePointFraction(p.relPoint or p.point)
    local ax = rl + rw * rfx + (p.x or 0)
    local ay = rb + rh * rfy + (p.y or 0)

    local fx, fy = resolvePointFraction(p.point)
    if fx == 0.0 then leftEdge = ax
    elseif fx == 1.0 then rightEdge = ax
    else cx = ax end

    if fy == 0.0 then bottomEdge = ay
    elseif fy == 1.0 then topEdge = ay
    else cy = ay end
  end

  if not w then
    if leftEdge and rightEdge then
      w = rightEdge - leftEdge
    else
      w = 0
    end
  end
  if not h then
    if bottomEdge and topEdge then
      h = topEdge - bottomEdge
    else
      h = 0
    end
  end

  local finalLeft = leftEdge
  if not finalLeft then
    if rightEdge then
      finalLeft = rightEdge - w
    elseif cx then
      finalLeft = cx - w * 0.5
    else
      finalLeft = 0
    end
  end

  local finalBottom = bottomEdge
  if not finalBottom then
    if topEdge then
      finalBottom = topEdge - h
    elseif cy then
      finalBottom = cy - h * 0.5
    else
      finalBottom = 0
    end
  end

  visited[region] = nil
  return finalLeft, finalBottom, w, h
end

local function parseSetPointArgs(selfObj, mock, point, ...)
  if type(point) ~= "string" then
    error("SetPoint requires point string as 1st argument", 2)
  end
  local n = select("#", ...)
  local relTo, relPoint, x, y
  if n == 0 then
    relTo = selfObj._parent or mock._uiParent
    relPoint = point
    x, y = 0, 0
  elseif n == 1 then
    local a1 = select(1, ...)
    relTo = a1 or selfObj._parent or mock._uiParent
    relPoint = point
    x, y = 0, 0
  elseif n == 2 then
    local a1, a2 = select(1, ...)
    if type(a1) == "number" and type(a2) == "number" then
      relTo = selfObj._parent or mock._uiParent
      relPoint = point
      x, y = a1, a2
    elseif type(a1) == "table" and type(a2) == "string" then
      relTo = a1
      relPoint = a2
      x, y = 0, 0
    else
      error("SetPoint invalid 3-arg overload", 2)
    end
  elseif n == 3 then
    local a1, a2, a3 = select(1, ...)
    if type(a2) == "string" then
      relTo = a1 or selfObj._parent or mock._uiParent
      relPoint = a2
      x, y = tonumber(a3) or 0, 0
    else
      error("SetPoint invalid 4-arg overload (expected relPoint string)", 2)
    end
  else
    local a1, a2, a3, a4 = select(1, ...)
    relTo = a1 or selfObj._parent or mock._uiParent
    relPoint = type(a2) == "string" and a2 or point
    x = tonumber(a3) or 0
    y = tonumber(a4) or 0
  end
  return {
    point = point,
    relTo = relTo,
    relPoint = relPoint,
    x = x,
    y = y,
  }
end

local function attachCommonLayoutMethods(obj, mock)
  function obj:SetPoint(point, ...)
    local entry = parseSetPointArgs(self, mock, point, ...)
    for i = 1, #self._points do
      if self._points[i].point == entry.point then
        self._points[i] = entry
        return
      end
    end
    self._points[#self._points + 1] = entry
  end

  function obj:ClearAllPoints()
    self._points = {}
  end

  function obj:SetAllPoints(relTo)
    local target = relTo or self._parent or mock._uiParent
    self._points = {
      { point = "TOPLEFT", relTo = target, relPoint = "TOPLEFT", x = 0, y = 0 },
      { point = "BOTTOMRIGHT", relTo = target, relPoint = "BOTTOMRIGHT", x = 0, y = 0 },
    }
  end

  function obj:GetNumPoints()
    return #self._points
  end

  function obj:GetPoint(index)
    local p = self._points[index]
    if not p then return nil end
    return p.point, p.relTo, p.relPoint, p.x, p.y
  end

  function obj:SetSize(w, h)
    self._width = tonumber(w)
    self._height = tonumber(h)
  end

  function obj:GetSize()
    return self:GetWidth(), self:GetHeight()
  end

  function obj:SetWidth(w)
    self._width = tonumber(w)
  end

  function obj:GetWidth()
    if self._width ~= nil then
      return self._width
    end
    local _, _, w, _ = computeRegionRect(self, mock)
    return w or 0
  end

  function obj:SetHeight(h)
    self._height = tonumber(h)
  end

  function obj:GetHeight()
    if self._height ~= nil then
      return self._height
    end
    local _, _, _, h = computeRegionRect(self, mock)
    return h or 0
  end

  function obj:GetLeft()
    local l = computeRegionRect(self, mock)
    return l
  end

  function obj:GetBottom()
    local _, b = computeRegionRect(self, mock)
    return b
  end

  function obj:GetRight()
    local l, _, w = computeRegionRect(self, mock)
    if l == nil or w == nil then return nil end
    return l + w
  end

  function obj:GetTop()
    local _, b, _, h = computeRegionRect(self, mock)
    if b == nil or h == nil then return nil end
    return b + h
  end

  function obj:GetCenter()
    local l, b, w, h = computeRegionRect(self, mock)
    if l == nil or b == nil then return nil end
    return l + (w or 0) * 0.5, b + (h or 0) * 0.5
  end

  function obj:GetParent()
    return self._parent
  end

  function obj:GetName()
    return self._name
  end

  function obj:GetObjectType()
    return self._objectType
  end

  function obj:IsObjectType(t)
    return self._objectType == t
  end

  function obj:SetAlpha(a)
    self._alpha = clamp(tonumber(a) or 1, 0, 1)
  end

  function obj:GetAlpha()
    return self._alpha
  end

  function obj:GetEffectiveScale()
    local scale = self._scale or 1.0
    local p = self._parent
    while p do
      scale = scale * (p._scale or 1.0)
      p = p._parent
    end
    return scale
  end

  function obj:IsShown()
    return self._shown == true
  end

  function obj:IsVisible()
    local cur = self
    while cur do
      if not cur._shown then
        return false
      end
      cur = cur._parent
    end
    return true
  end
end

local function invokeScript(frame, scriptKind, ...)
  local fn = frame._scripts and frame._scripts[scriptKind]
  if fn then
    fn(frame, ...)
  end
  local hooks = frame._hooks and frame._hooks[scriptKind]
  if hooks then
    for i = 1, #hooks do
      hooks[i](frame, ...)
    end
  end
end

local function collectVisibleSubtree(frame, out)
  out[#out + 1] = frame
  if frame._children then
    for i = 1, #frame._children do
      local c = frame._children[i]
      if c._shown then
        collectVisibleSubtree(c, out)
      end
    end
  end
end

local function attachFrameVisibility(frame)
  function frame:Show()
    if self._shown then
      return
    end
    local parentVisible = (self._parent == nil) or self._parent:IsVisible()
    self._shown = true
    if parentVisible then
      local list = {}
      collectVisibleSubtree(self, list)
      for i = 1, #list do
        if list[i]:IsVisible() then
          invokeScript(list[i], "OnShow")
        end
      end
    end
  end

  function frame:Hide()
    if not self._shown then
      return
    end
    local wasVisible = self:IsVisible()
    local list = {}
    if wasVisible then
      collectVisibleSubtree(self, list)
    end
    self._shown = false
    if wasVisible then
      for i = 1, #list do
        invokeScript(list[i], "OnHide")
      end
    end
  end

  function frame:SetShown(b)
    if b then
      self:Show()
    else
      self:Hide()
    end
  end
end

local function attachRegionVisibility(region)
  function region:Show()
    self._shown = true
  end
  function region:Hide()
    self._shown = false
  end
  function region:SetShown(b)
    self._shown = not not b
  end
end

local function resolveGlobalName(name, parent, env)
  if type(name) ~= "string" or name == "" then
    return nil
  end
  local resolved = name
  if resolved:find("%$parent") then
    local parentName = (parent and parent._name) or ""
    resolved = resolved:gsub("%$parent", parentName)
  end
  if env then
    rawset(env, resolved, nil)
  end
  return resolved
end

local function newTexture(mock, parent, name, drawLayer, templateName, subLevel)
  local resolvedName = resolveGlobalName(name, parent, mock._env)
  local tex = {
    _objectType = "Texture",
    _name = resolvedName,
    _parent = parent,
    _drawLayer = drawLayer or "ARTWORK",
    _subLevel = tonumber(subLevel) or 0,
    _shown = true,
    _alpha = 1.0,
    _scale = 1.0,
    _points = {},
    _width = nil,
    _height = nil,
    _texture = nil,
    _colorTexture = nil,
    _vertexColor = { 1, 1, 1, 1 },
    _texCoord = { 0, 1, 0, 1 },
    _blendMode = "BLEND",
    _rotation = 0,
    _atlas = nil,
  }
  attachCommonLayoutMethods(tex, mock)
  attachRegionVisibility(tex)

  function tex:SetColorTexture(r, g, b, a)
    self._texture = nil
    self._atlas = nil
    self._colorTexture = { r or 0, g or 0, b or 0, a == nil and 1 or a }
  end
  function tex:GetColorTexture()
    if not self._colorTexture then return nil end
    return self._colorTexture[1], self._colorTexture[2], self._colorTexture[3], self._colorTexture[4]
  end
  function tex:SetTexture(asset)
    self._colorTexture = nil
    self._atlas = nil
    self._texture = asset
  end
  function tex:GetTexture()
    return self._texture
  end
  function tex:SetAtlas(atlas)
    self._atlas = atlas
    self._texture = atlas
  end
  function tex:GetAtlas()
    return self._atlas
  end
  function tex:SetTexCoord(...)
    local n = select("#", ...)
    local coords = {}
    for i = 1, n do
      coords[i] = select(i, ...)
    end
    self._texCoord = coords
  end
  function tex:GetTexCoord()
    return unpack(self._texCoord)
  end
  function tex:SetVertexColor(r, g, b, a)
    self._vertexColor = { r or 1, g or 1, b or 1, a == nil and 1 or a }
  end
  function tex:GetVertexColor()
    return self._vertexColor[1], self._vertexColor[2], self._vertexColor[3], self._vertexColor[4]
  end
  function tex:SetBlendMode(mode)
    self._blendMode = mode or "BLEND"
  end
  function tex:GetBlendMode()
    return self._blendMode
  end
  function tex:SetRotation(rad)
    self._rotation = tonumber(rad) or 0
  end
  function tex:GetRotation()
    return self._rotation
  end
  function tex:SetDrawLayer(layer, sub)
    self._drawLayer = layer or self._drawLayer
    if sub ~= nil then self._subLevel = sub end
  end
  function tex:GetDrawLayer()
    return self._drawLayer, self._subLevel
  end

  if resolvedName and mock._env then
    rawset(mock._env, resolvedName, tex)
  end
  mock._textures[#mock._textures + 1] = tex
  return tex
end

local function newFontString(mock, parent, name, drawLayer, templateName)
  local resolvedName = resolveGlobalName(name, parent, mock._env)
  local fontObj = nil
  if type(templateName) == "string" and mock._env then
    fontObj = rawget(mock._env, templateName)
  elseif type(templateName) == "table" then
    fontObj = templateName
  end
  local fs = {
    _objectType = "FontString",
    _name = resolvedName,
    _parent = parent,
    _drawLayer = drawLayer or "ARTWORK",
    _subLevel = 0,
    _shown = true,
    _alpha = 1.0,
    _scale = 1.0,
    _points = {},
    _width = nil,
    _height = nil,
    _text = nil,
    _textColor = { 1, 1, 1, 1 },
    _fontObject = fontObj,
    _fontPath = fontObj and fontObj._fontPath or "Fonts\\FRIZQT__.TTF",
    _fontSize = fontObj and fontObj._fontSize or 12,
    _fontFlags = fontObj and fontObj._fontFlags or "",
    _justifyH = "CENTER",
    _justifyV = "MIDDLE",
    _wordWrap = true,
    _nonSpaceWrap = false,
    _shadowOffset = { 0, 0 },
    _shadowColor = { 0, 0, 0, 1 },
  }
  attachCommonLayoutMethods(fs, mock)
  attachRegionVisibility(fs)

  function fs:SetFontObject(obj)
    if type(obj) == "string" and mock._env then
      obj = rawget(mock._env, obj)
    end
    self._fontObject = obj
    if type(obj) == "table" and obj.GetFont then
      local p, s, fl = obj:GetFont()
      self._fontPath, self._fontSize, self._fontFlags = p, s, fl
    end
  end
  function fs:GetFontObject()
    return self._fontObject
  end
  function fs:SetFont(path, size, flags)
    self._fontPath = path
    self._fontSize = tonumber(size) or 12
    self._fontFlags = flags or ""
  end
  function fs:GetFont()
    return self._fontPath, self._fontSize, self._fontFlags
  end
  function fs:SetText(txt)
    if txt == nil then
      self._text = nil
    else
      self._text = tostring(txt)
    end
  end
  function fs:SetFormattedText(fmt, ...)
    self._text = string.format(fmt, ...)
  end
  function fs:GetText()
    return self._text
  end
  function fs:SetTextColor(r, g, b, a)
    self._textColor = { r or 1, g or 1, b or 1, a == nil and 1 or a }
  end
  function fs:GetTextColor()
    return self._textColor[1], self._textColor[2], self._textColor[3], self._textColor[4]
  end
  function fs:SetJustifyH(h) self._justifyH = h end
  function fs:GetJustifyH() return self._justifyH end
  function fs:SetJustifyV(v) self._justifyV = v end
  function fs:GetJustifyV() return self._justifyV end
  function fs:SetWordWrap(b) self._wordWrap = not not b end
  function fs:CanWordWrap() return self._wordWrap end
  function fs:SetNonSpaceWrap(b) self._nonSpaceWrap = not not b end
  function fs:SetShadowOffset(x, y) self._shadowOffset = { x or 0, y or 0 } end
  function fs:SetShadowColor(r, g, b, a) self._shadowColor = { r or 0, g or 0, b or 0, a == nil and 1 or a } end
  function fs:GetStringWidth()
    if not self._text then return 0 end
    return #self._text * (self._fontSize or 12) * 0.55
  end
  function fs:GetStringHeight()
    if not self._text or self._text == "" then return 0 end
    return (self._fontSize or 12) * 1.2
  end
  function fs:SetDrawLayer(layer, sub)
    self._drawLayer = layer or self._drawLayer
    if sub ~= nil then self._subLevel = sub end
  end
  function fs:GetDrawLayer()
    return self._drawLayer, self._subLevel
  end

  if resolvedName and mock._env then
    rawset(mock._env, resolvedName, fs)
  end
  mock._fontStrings[#mock._fontStrings + 1] = fs
  return fs
end

local function newFrame(mock, frameType, name, parent, template, isRootUIParent)
  if type(frameType) ~= "string" then
    error("CreateFrame requires frameType string, got " .. type(frameType), 2)
  end
  local resolvedName = resolveGlobalName(name, parent, mock._env)
  local frame = {
    _objectType = frameType,
    _name = resolvedName,
    _parent = parent,
    _template = template,
    _shown = true,
    _alpha = 1.0,
    _scale = 1.0,
    _points = {},
    _width = nil,
    _height = nil,
    _clipsChildren = false,
    _keyboardEnabled = false,
    _propagateKeyboardInput = false,
    _mouseEnabled = false,
    _movable = false,
    _clampedToScreen = false,
    _dragButtons = {},
    _frameStrata = parent and parent._frameStrata or "MEDIUM",
    _frameLevel = parent and ((parent._frameLevel or 1) + 1) or 1,
    _scripts = {},
    _hooks = {},
    _registeredEvents = {},
    _children = {},
    _regions = {},
    _enabled = true,
  }

  attachCommonLayoutMethods(frame, mock)
  attachFrameVisibility(frame)

  function frame:SetScript(kind, fn)
    if fn ~= nil and type(fn) ~= "function" then
      error("SetScript expected function or nil, got " .. type(fn), 2)
    end
    self._scripts[kind] = fn
    self._hooks[kind] = nil
  end

  function frame:GetScript(kind)
    return self._scripts[kind]
  end

  function frame:HookScript(kind, fn)
    if type(fn) ~= "function" then
      error("HookScript expected function, got " .. type(fn), 2)
    end
    if not self._scripts[kind] then
      self._scripts[kind] = fn
      return
    end
    self._hooks[kind] = self._hooks[kind] or {}
    local list = self._hooks[kind]
    list[#list + 1] = fn
  end

  function frame:HasScript(kind)
    return true
  end

  function frame:RegisterEvent(ev)
    if type(ev) == "string" then
      self._registeredEvents[ev] = true
    end
  end

  function frame:UnregisterEvent(ev)
    self._registeredEvents[ev] = nil
  end

  function frame:UnregisterAllEvents()
    self._registeredEvents = {}
  end

  function frame:IsEventRegistered(ev)
    return self._registeredEvents[ev] == true
  end

  function frame:CreateTexture(texName, drawLayer, texTemplate, subLevel)
    local tex = newTexture(mock, self, texName, drawLayer, texTemplate, subLevel)
    self._regions[#self._regions + 1] = tex
    return tex
  end

  function frame:CreateFontString(fsName, drawLayer, fsTemplate)
    local fs = newFontString(mock, self, fsName, drawLayer, fsTemplate)
    self._regions[#self._regions + 1] = fs
    return fs
  end

  function frame:SetClipsChildren(b)
    self._clipsChildren = not not b
  end

  function frame:DoesClipChildren()
    return self._clipsChildren
  end

  function frame:SetScale(s)
    local n = tonumber(s)
    if not n or n <= 0 then
      error("SetScale requires positive number", 2)
    end
    self._scale = n
  end

  function frame:GetScale()
    return self._scale
  end

  function frame:EnableKeyboard(b)
    self._keyboardEnabled = not not b
  end

  function frame:IsKeyboardEnabled()
    return self._keyboardEnabled
  end

  function frame:SetPropagateKeyboardInput(b)
    if mock._inCombat then
      error("ADDON_ACTION_BLOCKED: SetPropagateKeyboardInput forbidden during InCombatLockdown()", 2)
    end
    self._propagateKeyboardInput = not not b
  end

  function frame:GetPropagateKeyboardInput()
    return self._propagateKeyboardInput
  end

  function frame:EnableMouse(b)
    self._mouseEnabled = not not b
  end

  function frame:IsMouseEnabled()
    return self._mouseEnabled
  end

  function frame:SetMovable(b)
    self._movable = not not b
  end

  function frame:IsMovable()
    return self._movable
  end

  function frame:RegisterForDrag(...)
    local btns = {}
    local n = select("#", ...)
    for i = 1, n do
      btns[i] = select(i, ...)
    end
    self._dragButtons = btns
  end

  function frame:StartMoving()
    if self._movable then
      self._moving = true
    end
  end

  function frame:StopMovingOrSizing()
    self._moving = false
  end

  function frame:SetClampedToScreen(b)
    self._clampedToScreen = not not b
  end

  function frame:IsClampedToScreen()
    return self._clampedToScreen
  end

  function frame:SetFrameStrata(s)
    self._frameStrata = s or "MEDIUM"
  end

  function frame:GetFrameStrata()
    return self._frameStrata
  end

  function frame:SetFrameLevel(l)
    self._frameLevel = math.max(0, math.floor(tonumber(l) or 0))
  end

  function frame:GetFrameLevel()
    return self._frameLevel
  end

  function frame:SetParent(p)
    if p == self then
      error("SetParent cannot parent frame to itself", 2)
    end
    if self._parent == p then
      return
    end
    local wasVisible = self:IsVisible()
    local hideList = nil
    if wasVisible then
      hideList = {}
      collectVisibleSubtree(self, hideList)
    end
    if self._parent and self._parent._children then
      local ch = self._parent._children
      for i = #ch, 1, -1 do
        if ch[i] == self then
          table.remove(ch, i)
          break
        end
      end
    end
    self._parent = p
    if p and p._children then
      p._children[#p._children + 1] = self
    end
    local nowVisible = self:IsVisible()
    if wasVisible and not nowVisible and hideList then
      for i = 1, #hideList do
        invokeScript(hideList[i], "OnHide")
      end
    elseif not wasVisible and nowVisible then
      local showList = {}
      collectVisibleSubtree(self, showList)
      for i = 1, #showList do
        if showList[i]:IsVisible() then
          invokeScript(showList[i], "OnShow")
        end
      end
    end
  end

  function frame:GetChildren()
    return unpack(self._children)
  end

  function frame:GetNumChildren()
    return #self._children
  end

  function frame:GetRegions()
    return unpack(self._regions)
  end

  function frame:GetNumRegions()
    return #self._regions
  end

  -- Widget-specific extensions
  local upperType = frameType:upper()
  if upperType == "BUTTON" or upperType == "CHECKBUTTON" then
    frame._registeredClicks = { LeftButtonUp = true }
    frame._fontString = nil
    frame._normalTex = nil
    frame._highlightTex = nil
    frame._pushedTex = nil
    frame._disabledTex = nil
    frame._checked = false

    function frame:Enable() self._enabled = true end
    function frame:Disable() self._enabled = false end
    function frame:SetEnabled(b) self._enabled = not not b end
    function frame:IsEnabled() return self._enabled end
    function frame:RegisterForClicks(...)
      self._registeredClicks = {}
      for i = 1, select("#", ...) do
        local c = select(i, ...)
        if c then self._registeredClicks[c] = true end
      end
    end
    function frame:SetText(txt)
      if not self._fontString then
        self._fontString = self:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        self._fontString:SetAllPoints(self)
      end
      self._fontString:SetText(txt)
    end
    function frame:GetText()
      if not self._fontString then return nil end
      return self._fontString:GetText()
    end
    function frame:GetFontString()
      return self._fontString
    end
    function frame:SetFontString(fs)
      self._fontString = fs
    end
    function frame:SetNormalFontObject(obj)
      if not self._fontString then
        self._fontString = self:CreateFontString(nil, "OVERLAY", obj)
      else
        self._fontString:SetFontObject(obj)
      end
    end
    function frame:SetHighlightFontObject(_) end
    function frame:SetDisabledFontObject(_) end
    function frame:SetNormalTexture(asset)
      if type(asset) == "table" then
        self._normalTex = asset
      else
        self._normalTex = self._normalTex or self:CreateTexture(nil, "ARTWORK")
        self._normalTex:SetTexture(asset)
      end
    end
    function frame:GetNormalTexture() return self._normalTex end
    function frame:SetHighlightTexture(asset)
      if type(asset) == "table" then
        self._highlightTex = asset
      else
        self._highlightTex = self._highlightTex or self:CreateTexture(nil, "HIGHLIGHT")
        self._highlightTex:SetTexture(asset)
      end
    end
    function frame:GetHighlightTexture() return self._highlightTex end
    function frame:SetPushedTexture(asset)
      if type(asset) == "table" then
        self._pushedTex = asset
      else
        self._pushedTex = self._pushedTex or self:CreateTexture(nil, "ARTWORK")
        self._pushedTex:SetTexture(asset)
      end
    end
    function frame:GetPushedTexture() return self._pushedTex end
    function frame:SetDisabledTexture(asset)
      if type(asset) == "table" then
        self._disabledTex = asset
      else
        self._disabledTex = self._disabledTex or self:CreateTexture(nil, "ARTWORK")
        self._disabledTex:SetTexture(asset)
      end
    end
    function frame:GetDisabledTexture() return self._disabledTex end
    function frame:Click(btn, down)
      if not self._enabled then return end
      invokeScript(self, "PreClick", btn or "LeftButton", down)
      invokeScript(self, "OnClick", btn or "LeftButton", down)
      invokeScript(self, "PostClick", btn or "LeftButton", down)
    end
    if upperType == "CHECKBUTTON" then
      function frame:SetChecked(b) self._checked = not not b end
      function frame:GetChecked() return self._checked end
    end
  elseif upperType == "STATUSBAR" then
    frame._minVal = 0
    frame._maxVal = 1
    frame._curVal = 0
    frame._sbTexture = nil
    frame._sbColor = { 1, 1, 1, 1 }

    function frame:SetMinMaxValues(minV, maxV)
      self._minVal = tonumber(minV) or 0
      self._maxVal = tonumber(maxV) or 1
      if self._maxVal < self._minVal then self._maxVal = self._minVal end
      self._curVal = clamp(self._curVal, self._minVal, self._maxVal)
    end
    function frame:GetMinMaxValues()
      return self._minVal, self._maxVal
    end
    function frame:SetValue(val)
      local v = tonumber(val) or self._minVal
      self._curVal = clamp(v, self._minVal, self._maxVal)
    end
    function frame:GetValue()
      return self._curVal
    end
    function frame:SetStatusBarTexture(asset, layer, subLevel)
      if type(asset) == "table" then
        self._sbTexture = asset
      else
        if not self._sbTexture then
          self._sbTexture = self:CreateTexture(nil, layer or "ARTWORK", nil, subLevel)
        end
        self._sbTexture:SetTexture(asset)
      end
    end
    function frame:GetStatusBarTexture()
      return self._sbTexture
    end
    function frame:SetStatusBarColor(r, g, b, a)
      self._sbColor = { r or 1, g or 1, b or 1, a == nil and 1 or a }
      if self._sbTexture then
        self._sbTexture:SetVertexColor(r, g, b, a)
      end
    end
    function frame:GetStatusBarColor()
      return self._sbColor[1], self._sbColor[2], self._sbColor[3], self._sbColor[4]
    end
  elseif upperType == "EDITBOX" then
    frame._editText = ""
    frame._hasFocus = false
    function frame:SetText(txt) self._editText = txt and tostring(txt) or "" end
    function frame:GetText() return self._editText end
    function frame:SetFocus() self._hasFocus = true end
    function frame:ClearFocus() self._hasFocus = false end
    function frame:HasFocus() return self._hasFocus end
  elseif upperType == "SLIDER" then
    frame._minVal = 0
    frame._maxVal = 1
    frame._curVal = 0
    frame._valueStep = 1
    function frame:SetMinMaxValues(minV, maxV)
      self._minVal = tonumber(minV) or 0
      self._maxVal = tonumber(maxV) or 1
      self._curVal = clamp(self._curVal, self._minVal, self._maxVal)
    end
    function frame:GetMinMaxValues() return self._minVal, self._maxVal end
    function frame:SetValue(v) self._curVal = clamp(tonumber(v) or 0, self._minVal, self._maxVal) end
    function frame:GetValue() return self._curVal end
    function frame:SetValueStep(s) self._valueStep = tonumber(s) or 1 end
  end

  -- Apply templates strictly (BackdropTemplate required for SetBackdrop)
  if type(template) == "string" and template ~= "" then
    for part in template:gmatch("[^,]+") do
      local tname = strtrimImpl(part)
      if tname == "BackdropTemplate" then
        mixinImpl(frame, BackdropTemplateMixin)
      end
    end
  end

  if parent and parent._children then
    parent._children[#parent._children + 1] = frame
  end

  if not isRootUIParent then
    if resolvedName and mock._env then
      rawset(mock._env, resolvedName, frame)
    end
    mock._frames[#mock._frames + 1] = frame
  end

  return frame
end

local function makeFontObject(name, path, size, flags)
  local fo = {
    _name = name,
    _fontPath = path or "Fonts\\FRIZQT__.TTF",
    _fontSize = size or 12,
    _fontFlags = flags or "",
  }
  function fo:GetName() return self._name end
  function fo:GetFont() return self._fontPath, self._fontSize, self._fontFlags end
  function fo:SetFont(p, s, f)
    self._fontPath = p or self._fontPath
    self._fontSize = s or self._fontSize
    self._fontFlags = f or self._fontFlags
  end
  return fo
end

function WowMock.New(opts)
  opts = opts or {}
  local mock = setmetatable({
    _time = opts.initialTime or 100.0,
    _inCombat = false,
    _cursorX = 0,
    _cursorY = 0,
    _chatActive = nil,
    _screenWidth = opts.screenWidth or 1920,
    _screenHeight = opts.screenHeight or 1080,
    _uiScale = opts.uiScale or 1.0,
    _frames = {},
    _textures = {},
    _fontStrings = {},
    _timers = {},
    _soundLog = {},
    _secretAccessLog = {},
    _secretTrapEnabled = true,
    _savedVarNames = {},
    _addonMetadata = {},
    _env = nil,
    _uiParent = nil,
  }, WowMock)

  mock:CreateSandboxEnv()
  return mock
end

function WowMock:CreateSandboxEnv()
  local mock = self
  local env = {}

  -- Standard safe Lua 5.1 globals
  env._VERSION = _VERSION
  env.assert = assert
  env.error = error
  env.ipairs = ipairs
  env.next = next
  env.pairs = pairs
  env.pcall = pcall
  env.xpcall = xpcall
  env.select = select
  env.tonumber = tonumber
  env.tostring = tostring
  env.type = type
  env.unpack = unpack
  env.print = print
  env.getmetatable = getmetatable
  env.setmetatable = setmetatable
  env.rawequal = rawequal
  env.rawget = rawget
  env.rawset = rawset
  env._G = env

  -- Proxied table library (traps table.getn / table.setn)
  local tableProxy = {
    insert = table.insert,
    remove = table.remove,
    concat = table.concat,
    sort = table.sort,
    wipe = wipeImpl,
  }
  if table.maxn then tableProxy.maxn = table.maxn end
  setmetatable(tableProxy, {
    __index = function(_, k)
      if k == "getn" or k == "setn" then
        error("WoW 16001 Sandbox Violation: table." .. tostring(k) .. " is removed in Lua 5.1", 2)
      end
      return nil
    end,
  })
  env.table = tableProxy

  -- Proxied math library (traps math.mod)
  local mathProxy = {}
  for k, v in pairs(math) do
    mathProxy[k] = v
  end
  mathProxy.mod = nil
  setmetatable(mathProxy, {
    __index = function(_, k)
      if k == "mod" then
        error("WoW 16001 Sandbox Violation: math.mod is removed in Lua 5.1 (use % or math.fmod)", 2)
      end
      return nil
    end,
  })
  env.math = mathProxy

  -- Safe string library (without string.dump)
  local stringProxy = {}
  for k, v in pairs(string) do
    if k ~= "dump" then
      stringProxy[k] = v
    end
  end
  env.string = stringProxy

  env.bit = buildBitLib()

  -- WoW global helpers
  env.wipe = wipeImpl
  env.tinsert = table.insert
  env.tremove = table.remove
  env.tContains = tContainsImpl
  env.CopyTable = copyTableImpl
  env.Mixin = mixinImpl
  env.CreateFromMixins = createFromMixinsImpl
  env.format = string.format
  env.strtrim = strtrimImpl
  env.strsplit = strsplitImpl
  env.strjoin = strjoinImpl
  env.Round = function(v)
    if v >= 0 then return math.floor(v + 0.5) end
    return math.ceil(v - 0.5)
  end
  env.Clamp = clamp
  env.Lerp = function(a, b, t) return a + (b - a) * t end

  -- Font objects
  local fonts = {
    GameFontNormal = makeFontObject("GameFontNormal", "Fonts\\FRIZQT__.TTF", 12),
    GameFontNormalSmall = makeFontObject("GameFontNormalSmall", "Fonts\\FRIZQT__.TTF", 10),
    GameFontNormalLarge = makeFontObject("GameFontNormalLarge", "Fonts\\FRIZQT__.TTF", 16),
    GameFontNormalHuge = makeFontObject("GameFontNormalHuge", "Fonts\\FRIZQT__.TTF", 20),
    GameFontHighlight = makeFontObject("GameFontHighlight", "Fonts\\FRIZQT__.TTF", 12),
    GameFontHighlightSmall = makeFontObject("GameFontHighlightSmall", "Fonts\\FRIZQT__.TTF", 10),
    GameFontHighlightLarge = makeFontObject("GameFontHighlightLarge", "Fonts\\FRIZQT__.TTF", 16),
    GameFontDisable = makeFontObject("GameFontDisable", "Fonts\\FRIZQT__.TTF", 12),
    GameFontWhite = makeFontObject("GameFontWhite", "Fonts\\FRIZQT__.TTF", 12),
    ChatFontNormal = makeFontObject("ChatFontNormal", "Fonts\\ARIALN.TTF", 14),
    NumberFontNormal = makeFontObject("NumberFontNormal", "Fonts\\ARIALN.TTF", 14, "OUTLINE"),
    NumberFontNormalLarge = makeFontObject("NumberFontNormalLarge", "Fonts\\ARIALN.TTF", 16, "OUTLINE"),
  }
  for k, v in pairs(fonts) do
    env[k] = v
  end

  env.BackdropTemplateMixin = BackdropTemplateMixin
  env.SlashCmdList = {}

  env.SOUNDKIT = {
    IG_MAINMENU_OPEN = 850,
    IG_MAINMENU_CLOSE = 851,
    IG_MAINMENU_OPTION = 852,
    IG_MAINMENU_OPTION_CHECKBOX_ON = 856,
    IG_MAINMENU_OPTION_CHECKBOX_OFF = 857,
    IG_ABILITY_PAGE_TURN = 836,
    IG_QUEST_LIST_OPEN = 875,
    IG_QUEST_LIST_COMPLETE = 878,
    LEVELUPSOUND = 888,
    READY_CHECK = 8960,
    RAID_WARNING = 8959,
    UI_EPICLOOT_TOAST = 31578,
    ACHIEVEMENT_MENU_OPEN = 13832,
    UI_GARRISON_MISSION_COMPLETE_ENCOUNTER_FAIL = 47503,
    GS_TITLE_OPTION_OK = 798,
  }

  env.PlaySound = function(soundKitID, channel, forceNoDuplicates)
    if soundKitID == nil then
      return false, nil
    end
    mock._soundLog[#mock._soundLog + 1] = {
      id = soundKitID,
      channel = channel or "SFX",
      force = forceNoDuplicates,
      time = mock._time,
    }
    return true, #mock._soundLog
  end

  env.GetTime = function()
    return mock._time
  end

  env.InCombatLockdown = function()
    return mock._inCombat
  end

  env.GetCursorPosition = function()
    return mock._cursorX, mock._cursorY
  end

  env.ChatEdit_GetActiveWindow = function()
    return mock._chatActive
  end

  env.GetBuildInfo = function()
    return "1.60.1", "70938", "Nov 2026", 16001
  end

  -- C_Timer
  local function createTimerEntry(delay, cb, isTicker, iterations)
    local interval = math.max(0, tonumber(delay) or 0)
    local handle = {
      _cancelled = false,
      _cb = cb,
      _isTicker = isTicker == true,
      _interval = interval,
      _fireAt = mock._time + interval,
      _remaining = iterations,
    }
    function handle:Cancel()
      self._cancelled = true
    end
    function handle:IsCancelled()
      return self._cancelled
    end
    mock._timers[#mock._timers + 1] = handle
    return handle
  end

  env.C_Timer = {
    After = function(seconds, callback)
      if type(callback) ~= "function" then
        error("C_Timer.After expected function callback", 2)
      end
      createTimerEntry(seconds, callback, false, 1)
    end,
    NewTimer = function(seconds, callback)
      if type(callback) ~= "function" then
        error("C_Timer.NewTimer expected function callback", 2)
      end
      return createTimerEntry(seconds, callback, false, 1)
    end,
    NewTicker = function(seconds, callback, iterations)
      if type(callback) ~= "function" then
        error("C_Timer.NewTicker expected function callback", 2)
      end
      return createTimerEntry(seconds, callback, true, iterations)
    end,
  }

  -- Modern 16001 Read-only stubs
  env.C_Spell = {
    GetSpellInfo = function(spellIdOrName)
      if spellIdOrName == nil then return nil end
      return {
        name = tostring(spellIdOrName),
        iconID = 134400,
        spellID = tonumber(spellIdOrName) or 0,
      }
    end,
  }

  env.C_Item = {
    GetItemInfo = function(itemIdOrName)
      if itemIdOrName == nil then return nil end
      return tostring(itemIdOrName), nil, 1, 1, 1, "Consumable", "Other", 1, "", 134400
    end,
  }

  env.C_AddOns = {
    GetAddOnMetadata = function(addon, field)
      local meta = mock._addonMetadata[addon]
      if meta then
        return meta[field]
      end
      return nil
    end,
  }

  mock._env = env

  -- Pre-create root UIParent (excluded from AddOn _frames telemetry)
  local uiParent = newFrame(mock, "Frame", "UIParent", nil, nil, true)
  uiParent._width = mock._screenWidth
  uiParent._height = mock._screenHeight
  uiParent._scale = mock._uiScale
  uiParent._frameStrata = "BACKGROUND"
  uiParent._frameLevel = 0
  uiParent._points = {
    { point = "BOTTOMLEFT", relTo = nil, relPoint = "BOTTOMLEFT", x = 0, y = 0 },
  }
  rawset(env, "UIParent", uiParent)
  mock._uiParent = uiParent

  env.CreateFrame = function(frameType, name, parent, template)
    return newFrame(mock, frameType, name, parent, template, false)
  end

  -- Forbidden global & C_Secrets runtime trap
  setmetatable(env, {
    __index = function(_, k)
      if SECRET_GLOBALS[k] and mock._secretTrapEnabled then
        mock._secretAccessLog[#mock._secretAccessLog + 1] = tostring(k)
        error("WoW 16001 C_Secrets / Taint Violation: forbidden live combat API '" .. tostring(k) .. "'", 2)
      end
      if FORBIDDEN_GLOBALS[k] then
        error("WoW 16001 Sandbox Violation: forbidden global '" .. tostring(k) .. "'", 2)
      end
      return nil
    end,
  })

  return env
end

-- Telemetry & Inspection
function WowMock:GetTotalCreatedFrames()
  return #self._frames
end

function WowMock:GetTotalCreatedTextures()
  return #self._textures
end

function WowMock:GetTotalCreatedFontStrings()
  return #self._fontStrings
end

function WowMock:GetActiveFrameCount()
  local count = 0
  for i = 1, #self._frames do
    if self._frames[i]._shown then
      count = count + 1
    end
  end
  return count
end

function WowMock:GetActiveFrames()
  return self:GetActiveFrameCount()
end

function WowMock:GetVisibleFrameCount()
  local count = 0
  for i = 1, #self._frames do
    if self._frames[i]:IsVisible() then
      count = count + 1
    end
  end
  return count
end

function WowMock:GetActiveTextureCount()
  local count = 0
  for i = 1, #self._textures do
    if self._textures[i]:IsVisible() then
      count = count + 1
    end
  end
  return count
end

function WowMock:GetActiveFontStringCount()
  local count = 0
  for i = 1, #self._fontStrings do
    if self._fontStrings[i]:IsVisible() then
      count = count + 1
    end
  end
  return count
end

function WowMock:GetFrameByName(name)
  if not self._env or type(name) ~= "string" then return nil end
  return rawget(self._env, name)
end

function WowMock:GetAllFrames()
  local copy = {}
  for i = 1, #self._frames do
    copy[i] = self._frames[i]
  end
  return copy
end

function WowMock:GetAllFontStrings()
  local copy = {}
  for i = 1, #self._fontStrings do
    copy[i] = self._fontStrings[i]
  end
  return copy
end

function WowMock:GetSoundLog()
  return self._soundLog
end

function WowMock:GetSecretAccessLog()
  return self._secretAccessLog
end

function WowMock:GetCreatedSlashCommands()
  local result = {}
  if not self._env then return result end
  for k, v in pairs(self._env) do
    if type(k) == "string" and type(v) == "string" then
      local key = k:match("^SLASH_(.+)%d+$")
      if key then
        result[v:lower()] = {
          key = key,
          command = v,
          handler = self._env.SlashCmdList and self._env.SlashCmdList[key] or nil,
        }
      end
    end
  end
  return result
end

function WowMock:SnapshotTelemetry()
  return {
    totalFrames = self:GetTotalCreatedFrames(),
    totalTextures = self:GetTotalCreatedTextures(),
    totalFontStrings = self:GetTotalCreatedFontStrings(),
    activeFrames = self:GetActiveFrameCount(),
    visibleFrames = self:GetVisibleFrameCount(),
    activeTextures = self:GetActiveTextureCount(),
    activeFontStrings = self:GetActiveFontStringCount(),
    luaMemoryKB = collectgarbage("count"),
    time = self._time,
  }
end

function WowMock:ResetTelemetry()
  self._frames = {}
  self._textures = {}
  self._fontStrings = {}
  self._soundLog = {}
end

-- Simulation & Input Drivers
function WowMock:StepTime(dt)
  if type(dt) ~= "number" or dt < 0 then
    error("StepTime expected non-negative number dt", 2)
  end
  self._time = self._time + dt

  -- Process due C_Timers
  local timers = {}
  for i = 1, #self._timers do
    timers[i] = self._timers[i]
  end
  local activeTimers = {}
  for i = 1, #timers do
    local t = timers[i]
    if not t._cancelled then
      if t._isTicker then
        while not t._cancelled and t._fireAt <= self._time + 1e-9 do
          if t._remaining ~= nil then
            if t._remaining <= 0 then
              t._cancelled = true
              break
            end
            t._remaining = t._remaining - 1
          end
          t._fireAt = t._fireAt + math.max(t._interval, 1e-6)
          t._cb(t)
          if t._remaining ~= nil and t._remaining <= 0 then
            t._cancelled = true
            break
          end
        end
        if not t._cancelled then
          activeTimers[#activeTimers + 1] = t
        end
      else
        if t._fireAt <= self._time + 1e-9 then
          t._cancelled = true
          t._cb(t)
        else
          activeTimers[#activeTimers + 1] = t
        end
      end
    end
  end
  self._timers = activeTimers

  -- Snapshot visible frames with OnUpdate scripts
  local toUpdate = {}
  for i = 1, #self._frames do
    local f = self._frames[i]
    if f:IsVisible() and (f._scripts.OnUpdate or (f._hooks.OnUpdate and #f._hooks.OnUpdate > 0)) then
      toUpdate[#toUpdate + 1] = f
    end
  end
  for i = 1, #toUpdate do
    local f = toUpdate[i]
    if f:IsVisible() then
      invokeScript(f, "OnUpdate", dt)
    end
  end
end

function WowMock:Tick(dt)
  return self:StepTime(dt)
end

function WowMock:RunTicks(count, dt)
  for _ = 1, count do
    self:StepTime(dt)
  end
end

function WowMock:FireEvent(event, ...)
  local argc = select("#", ...)
  local args = {}
  for i = 1, argc do
    args[i] = select(i, ...)
  end
  local listeners = {}
  for i = 1, #self._frames do
    local f = self._frames[i]
    if f._registeredEvents[event] then
      listeners[#listeners + 1] = f
    end
  end
  for i = 1, #listeners do
    local f = listeners[i]
    if f._registeredEvents[event] then
      invokeScript(f, "OnEvent", event, unpack(args, 1, argc))
    end
  end
end

function WowMock:SetInCombatLockdown(inCombat, fireRegenEvent)
  local nextState = not not inCombat
  local changed = (self._inCombat ~= nextState)
  self._inCombat = nextState
  if changed and fireRegenEvent ~= false then
    self:FireEvent(nextState and "PLAYER_REGEN_DISABLED" or "PLAYER_REGEN_ENABLED")
  end
end

function WowMock:SetCombatLockdown(inCombat, fireRegenEvent)
  return self:SetInCombatLockdown(inCombat, fireRegenEvent)
end

function WowMock:SetCursorPosition(x, y)
  self._cursorX = tonumber(x) or 0
  self._cursorY = tonumber(y) or 0
end

function WowMock:SetChatActive(active)
  if active == true then
    self._chatActive = {
      GetText = function() return "" end,
      HasFocus = function() return true end,
    }
  elseif not active then
    self._chatActive = nil
  else
    self._chatActive = active
  end
end

function WowMock:SendKeyDown(key, targetFrame)
  if targetFrame then
    if targetFrame:IsVisible() and targetFrame:IsKeyboardEnabled() then
      invokeScript(targetFrame, "OnKeyDown", key)
    end
    return
  end
  for i = #self._frames, 1, -1 do
    local f = self._frames[i]
    if f:IsVisible() and f:IsKeyboardEnabled() and (f._scripts.OnKeyDown or (f._hooks.OnKeyDown and #f._hooks.OnKeyDown > 0)) then
      invokeScript(f, "OnKeyDown", key)
    end
  end
end

function WowMock:SendKeyUp(key, targetFrame)
  if targetFrame then
    if targetFrame:IsVisible() and targetFrame:IsKeyboardEnabled() and not targetFrame._propagateKeyboardInput then
      invokeScript(targetFrame, "OnKeyUp", key)
    end
    return
  end
  for i = #self._frames, 1, -1 do
    local f = self._frames[i]
    if f:IsVisible() and f:IsKeyboardEnabled() and not f._propagateKeyboardInput
      and (f._scripts.OnKeyUp or (f._hooks.OnKeyUp and #f._hooks.OnKeyUp > 0)) then
      invokeScript(f, "OnKeyUp", key)
    end
  end
end

function WowMock:SendKey(frame, key, isDown)
  if isDown then
    return self:SendKeyDown(key, frame)
  else
    return self:SendKeyUp(key, frame)
  end
end

function WowMock:ClickFrame(buttonFrame, button, down)
  if not buttonFrame then
    error("ClickFrame expected valid button frame", 2)
  end
  if not buttonFrame:IsVisible() then
    error("ClickFrame target is not visible", 2)
  end
  if buttonFrame.IsEnabled and not buttonFrame:IsEnabled() then
    error("ClickFrame target is disabled", 2)
  end
  local btn = button or "LeftButton"
  invokeScript(buttonFrame, "PreClick", btn, down)
  invokeScript(buttonFrame, "OnClick", btn, down)
  invokeScript(buttonFrame, "PostClick", btn, down)
end

function WowMock:Click(buttonFrame, button, down)
  return self:ClickFrame(buttonFrame, button, down)
end

function WowMock:InvokeSlashCommand(rawText)
  if type(rawText) ~= "string" then
    error("InvokeSlashCommand expected string", 2)
  end
  local cmd, msg = rawText:match("^%s*(%S+)%s*(.*)$")
  if not cmd then
    error("InvokeSlashCommand empty command", 2)
  end
  local lowerCmd = cmd:lower()
  local matchedKey = nil
  for k, v in pairs(self._env) do
    if type(k) == "string" and type(v) == "string" then
      local key = k:match("^SLASH_(.+)%d+$")
      if key and v:lower() == lowerCmd then
        matchedKey = key
        break
      end
    end
  end
  if not matchedKey then
    error("Slash command not registered: " .. tostring(cmd), 2)
  end
  local handler = self._env.SlashCmdList and self._env.SlashCmdList[matchedKey]
  if type(handler) ~= "function" then
    error("SlashCmdList handler missing for key: " .. tostring(matchedKey), 2)
  end
  handler(msg or "", { GetText = function() return rawText end })
end

-- Pure Lua 5.1 tokenizer for static sandbox & syntax restriction scanning
-- Strips comments and string literals before inspecting identifiers and operators.
function WowMock:ScanSourceRestrictions(sourceText, filePath)
  if type(sourceText) ~= "string" then
    return true, {}
  end
  local violations = {}
  local len = #sourceText
  local i = 1
  local line = 1
  local tokens = {}

  local function addViolation(msg, ln)
    violations[#violations + 1] = string.format("%s:%d: %s", tostring(filePath or "<chunk>"), ln or line, msg)
  end

  local function readLongBracket(startPos)
    if sourceText:sub(startPos, startPos) ~= "[" then return nil end
    local j = startPos + 1
    while j <= len and sourceText:sub(j, j) == "=" do
      j = j + 1
    end
    if j <= len and sourceText:sub(j, j) == "[" then
      local eqCount = j - startPos - 1
      local closePat = "]" .. string.rep("=", eqCount) .. "]"
      local closeStart, closeEnd = sourceText:find(closePat, j + 1, true)
      if closeStart then
        for k = startPos, closeEnd do
          if sourceText:sub(k, k) == "\n" then line = line + 1 end
        end
        return closeEnd + 1
      else
        for k = startPos, len do
          if sourceText:sub(k, k) == "\n" then line = line + 1 end
        end
        return len + 1
      end
    end
    return nil
  end

  while i <= len do
    local ch = sourceText:sub(i, i)
    if ch == "\n" then
      line = line + 1
      i = i + 1
    elseif ch == " " or ch == "\t" or ch == "\r" or ch == "\f" or ch == "\v" then
      i = i + 1
    elseif ch == "-" and sourceText:sub(i, i + 1) == "--" then
      local nextPos = readLongBracket(i + 2)
      if nextPos then
        i = nextPos
      else
        local nl = sourceText:find("\n", i + 2, true)
        if nl then
          i = nl
        else
          i = len + 1
        end
      end
    elseif ch == "[" then
      local nextPos = readLongBracket(i)
      if nextPos then
        tokens[#tokens + 1] = { kind = "STR", val = "", line = line }
        i = nextPos
      else
        tokens[#tokens + 1] = { kind = "SYM", val = "[", line = line }
        i = i + 1
      end
    elseif ch == "\"" or ch == "'" then
      local quote = ch
      local j = i + 1
      while j <= len do
        local c = sourceText:sub(j, j)
        if c == "\\" then
          if sourceText:sub(j + 1, j + 1) == "\n" then line = line + 1 end
          j = j + 2
        elseif c == quote then
          j = j + 1
          break
        else
          if c == "\n" then line = line + 1 end
          j = j + 1
        end
      end
      tokens[#tokens + 1] = { kind = "STR", val = "", line = line }
      i = j
    else
      local two = sourceText:sub(i, i + 1)
      if two == "//" then
        addViolation("Lua 5.3 integer division '//' is forbidden in Lua 5.1", line)
        i = i + 2
      elseif two == "::" then
        addViolation("Lua 5.2 label syntax '::' is forbidden in Lua 5.1", line)
        i = i + 2
      elseif sourceText:sub(i, i + 2) == "..." then
        tokens[#tokens + 1] = { kind = "SYM", val = "...", line = line }
        i = i + 3
      elseif two == "==" or two == "~=" or two == "<=" or two == ">=" or two == ".." then
        tokens[#tokens + 1] = { kind = "SYM", val = two, line = line }
        i = i + 2
      elseif ch == "&" or ch == "|" then
        addViolation("Lua 5.3 bitwise operator '" .. ch .. "' is forbidden in Lua 5.1", line)
        i = i + 1
      elseif ch:match("[%a_]") then
        local s, e = sourceText:find("^[%a_][%w_]*", i)
        local ident = sourceText:sub(s, e)
        tokens[#tokens + 1] = { kind = "ID", val = ident, line = line }
        i = e + 1
      elseif ch:match("%d") then
        local s, e = sourceText:find("^%d+%.?%d*", i)
        tokens[#tokens + 1] = { kind = "NUM", val = sourceText:sub(s, e), line = line }
        i = e + 1
      else
        tokens[#tokens + 1] = { kind = "SYM", val = ch, line = line }
        i = i + 1
      end
    end
  end

  local HARD_FORBIDDEN_CALLS = {
    io = true,
    os = true,
    require = true,
    dofile = true,
    loadfile = true,
    package = true,
    module = true,
    setfenv = true,
    getfenv = true,
    debug = true,
    GetSpellInfo = true,
    GetItemInfo = true,
    GetAddOnMetadata = true,
    C_Secrets = true,
    UnitHealth = true,
    UnitHealthMax = true,
    UnitPower = true,
    UnitPowerMax = true,
    UnitAura = true,
    UnitBuff = true,
    UnitDebuff = true,
    CombatLogGetCurrentEventInfo = true,
  }

  local BINARY_SYM_OPS = {
    ["+"] = true, ["-"] = true, ["*"] = true, ["/"] = true, ["%"] = true, ["^"] = true,
    [".."] = true, ["<"] = true, ["<="] = true, [">"] = true, [">="] = true,
    ["=="] = true, ["~="] = true,
  }
  local UNARY_SYM_OPS = { ["-"] = true, ["#"] = true }

  local scopes = { { kind = "root", locals = {} } }
  local function pushScope(kind, initialLocals)
    local loc = {}
    if initialLocals then
      for i = 1, #initialLocals do
        loc[initialLocals[i]] = true
      end
    end
    scopes[#scopes + 1] = { kind = kind, locals = loc }
  end
  local function popScope()
    if #scopes > 1 then
      scopes[#scopes] = nil
    end
  end
  local function declareLocal(name)
    scopes[#scopes].locals[name] = true
  end
  local function isDeclaredLocal(name)
    for s = #scopes, 1, -1 do
      if scopes[s].locals[name] then
        return true
      end
    end
    return false
  end

  local mode = nil
  local pendingLocalNames = nil
  local pendingFuncParams = nil
  local funcParenDepth = 0

  -- Advances an active trailing expression tracker (pendingLocalInit / pendingUntilClose).
  -- Returns true if tok continues the expression, false if the expression ended before tok.
  local function stepExprTracker(tr, tok, isFieldAccess, isTableKeyAssign, allowComma)
    if tr.parenDepth > 0 then
      if tok.kind == "SYM" then
        if tok.val == "(" or tok.val == "[" or tok.val == "{" then
          tr.parenDepth = tr.parenDepth + 1
          tr.expectOperand = true
        elseif tok.val == ")" or tok.val == "]" or tok.val == "}" then
          tr.parenDepth = tr.parenDepth - 1
          tr.expectOperand = false
        end
      end
      return true
    end

    if tr.expectOperand then
      if tok.kind == "SYM" then
        if tok.val == "(" or tok.val == "[" or tok.val == "{" then
          tr.parenDepth = tr.parenDepth + 1
          tr.expectOperand = true
          return true
        elseif UNARY_SYM_OPS[tok.val] then
          tr.expectOperand = true
          return true
        elseif tok.val == "..." then
          tr.expectOperand = false
          return true
        end
      elseif tok.kind == "ID" then
        if tok.val == "not" and not isFieldAccess and not isTableKeyAssign then
          tr.expectOperand = true
          return true
        elseif tok.val == "function" and not isFieldAccess and not isTableKeyAssign then
          tr.expectOperand = false
          return true
        else
          tr.expectOperand = false
          return true
        end
      elseif tok.kind == "NUM" or tok.kind == "STR" then
        tr.expectOperand = false
        return true
      end
      return false
    else
      if tok.kind == "SYM" then
        if tok.val == "(" or tok.val == "[" or tok.val == "{" then
          tr.parenDepth = tr.parenDepth + 1
          tr.expectOperand = true
          return true
        elseif tok.val == "." or tok.val == ":" then
          tr.expectOperand = true
          return true
        elseif BINARY_SYM_OPS[tok.val] or (allowComma and tok.val == ",") then
          tr.expectOperand = true
          return true
        end
      elseif tok.kind == "STR" then
        tr.expectOperand = false
        return true
      elseif tok.kind == "ID" and not isFieldAccess and not isTableKeyAssign and (tok.val == "and" or tok.val == "or") then
        tr.expectOperand = true
        return true
      end
      return false
    end
  end

  for idx = 1, #tokens do
    local tok = tokens[idx]
    local prev = tokens[idx - 1]
    local nxt = tokens[idx + 1]
    local nxt2 = tokens[idx + 2]

    local isFieldAccess = prev and (prev.val == "." or prev.val == ":")
    local isTableKeyAssign = nxt and nxt.val == "=" and prev and (prev.val == "{" or prev.val == "," or prev.val == ";")

    -- Finalize `local v` without initializer if statement ended
    if mode == "LOCAL_AFTER_VAR" then
      if tok.kind == "SYM" and tok.val == "," then
        mode = "LOCAL_NEXT_VAR"
      elseif tok.kind == "SYM" and tok.val == "=" then
        scopes[#scopes].pendingLocalInit = { names = pendingLocalNames, parenDepth = 0, expectOperand = true }
        pendingLocalNames = nil
        mode = nil
        tok = nil
      else
        for i = 1, #pendingLocalNames do
          declareLocal(pendingLocalNames[i])
        end
        pendingLocalNames = nil
        mode = nil
      end
    end

    if tok then
      local curScope = scopes[#scopes]
      if curScope.pendingLocalInit then
        if not stepExprTracker(curScope.pendingLocalInit, tok, isFieldAccess, isTableKeyAssign, true) then
          local names = curScope.pendingLocalInit.names
          curScope.pendingLocalInit = nil
          for i = 1, #names do
            declareLocal(names[i])
          end
        end
      end
      if curScope.pendingUntilClose then
        if not stepExprTracker(curScope.pendingUntilClose, tok, isFieldAccess, isTableKeyAssign, false) then
          curScope.pendingUntilClose = nil
          popScope()
        end
      end

      local skipIdentChecks = false

      if mode == "LOCAL_START" then
        if tok.kind == "ID" and tok.val == "function" then
          mode = "LOCAL_FUNC_NAME"
          skipIdentChecks = true
        elseif tok.kind == "ID" then
          pendingLocalNames = { tok.val }
          mode = "LOCAL_AFTER_VAR"
          skipIdentChecks = true
        else
          mode = nil
        end
      elseif mode == "LOCAL_NEXT_VAR" then
        if tok.kind == "ID" then
          pendingLocalNames[#pendingLocalNames + 1] = tok.val
          mode = "LOCAL_AFTER_VAR"
          skipIdentChecks = true
        else
          for i = 1, #pendingLocalNames do
            declareLocal(pendingLocalNames[i])
          end
          pendingLocalNames = nil
          mode = nil
        end
      elseif mode == "LOCAL_FUNC_NAME" then
        if tok.kind == "ID" then
          declareLocal(tok.val)
          mode = "FUNC_HEADER"
          skipIdentChecks = true
        else
          mode = nil
        end
      elseif mode == "FUNC_HEADER" then
        if tok.kind == "SYM" and tok.val == "(" then
          mode = "FUNC_PARAMS"
          pendingFuncParams = {}
          funcParenDepth = 1
        end
      elseif mode == "FUNC_PARAMS" then
        if tok.kind == "SYM" and tok.val == "(" then
          funcParenDepth = funcParenDepth + 1
        elseif tok.kind == "SYM" and tok.val == ")" then
          funcParenDepth = funcParenDepth - 1
          if funcParenDepth <= 0 then
            pushScope("function", pendingFuncParams)
            pendingFuncParams = nil
            mode = nil
          end
        elseif tok.kind == "ID" and funcParenDepth == 1 then
          pendingFuncParams[#pendingFuncParams + 1] = tok.val
          skipIdentChecks = true
        end
      elseif mode == "FOR_VARS" then
        if tok.kind == "ID" and tok.val == "in" then
          mode = nil
        elseif tok.kind == "SYM" and tok.val == "=" then
          mode = nil
        elseif tok.kind == "ID" then
          local sc = scopes[#scopes]
          sc.pendingForVars = sc.pendingForVars or {}
          sc.pendingForVars[#sc.pendingForVars + 1] = tok.val
          skipIdentChecks = true
        end
      else
        if tok.kind == "ID" and not isFieldAccess and not isTableKeyAssign then
          if tok.val == "local" then
            mode = "LOCAL_START"
          elseif tok.val == "function" then
            mode = "FUNC_HEADER"
          elseif tok.val == "for" then
            scopes[#scopes].pendingForVars = {}
            mode = "FOR_VARS"
          elseif tok.val == "do" then
            local forVars = scopes[#scopes].pendingForVars
            scopes[#scopes].pendingForVars = nil
            pushScope("do", forVars)
          elseif tok.val == "then" then
            pushScope("if")
          elseif tok.val == "elseif" then
            if scopes[#scopes].kind == "if" then popScope() end
          elseif tok.val == "else" then
            if scopes[#scopes].kind == "if" then popScope() end
            pushScope("else")
          elseif tok.val == "repeat" then
            pushScope("repeat")
          elseif tok.val == "until" then
            scopes[#scopes].pendingUntilClose = { parenDepth = 0, expectOperand = true }
          elseif tok.val == "end" then
            popScope()
          end
        end
      end

      if tok.kind == "ID" and not skipIdentChecks then
        if tok.val == "goto" and nxt and nxt.kind == "ID" and not isFieldAccess then
          addViolation("Lua 5.2+ 'goto' statement is forbidden in Lua 5.1", tok.line)
        end

        if not isFieldAccess and not isTableKeyAssign then
          if HARD_FORBIDDEN_CALLS[tok.val] then
            addViolation("Forbidden Lua 5.1 / 16001 global '" .. tok.val .. "'", tok.line)
          elseif tok.val == "table" and nxt and nxt.val == "." and nxt2 and (nxt2.val == "getn" or nxt2.val == "setn") then
            addViolation("Removed Lua 5.0 API 'table." .. nxt2.val .. "'", tok.line)
          elseif tok.val == "table" and nxt and nxt.val == "." and nxt2 and nxt2.val == "pack" then
            addViolation("Lua 5.2+ API 'table.pack' is unavailable in Lua 5.1", tok.line)
          elseif tok.val == "math" and nxt and nxt.val == "." and nxt2 and nxt2.val == "mod" then
            addViolation("Removed Lua 5.0 API 'math.mod' (use % or math.fmod)", tok.line)
          elseif (tok.val == "arg1" or tok.val == "this") then
            if not isDeclaredLocal(tok.val) then
              addViolation("Removed Lua 5.0 / Classic global '" .. tok.val .. "'", tok.line)
            end
          end
        end
      end
    end
  end

  return #violations == 0, violations
end

function WowMock:LoadChunkInSandbox(sourceOrPath, isCode, chunkName, addonName, NS, skipStaticScan)
  local sourceText = nil
  local chunkFn, loadErr
  if isCode then
    sourceText = sourceOrPath
    chunkFn, loadErr = loadstring(sourceOrPath, chunkName or "@chunk")
  else
    local fh = io.open(sourceOrPath, "rb")
    if not fh then
      return false, "Cannot open file: " .. tostring(sourceOrPath)
    end
    sourceText = fh:read("*a")
    fh:close()
    -- Strip UTF-8 BOM if present
    if sourceText:sub(1, 3) == "\239\187\191" then
      sourceText = sourceText:sub(4)
    end
    chunkFn, loadErr = loadstring(sourceText, "@" .. tostring(chunkName or sourceOrPath))
  end

  if not chunkFn then
    return false, "Syntax error: " .. tostring(loadErr)
  end

  if not skipStaticScan and sourceText then
    local okScan, violations = self:ScanSourceRestrictions(sourceText, chunkName or sourceOrPath)
    if not okScan then
      return false, "Sandbox restriction violation:\n" .. table.concat(violations, "\n")
    end
  end

  if setfenv then
    setfenv(chunkFn, self._env)
  else
    error("Lua 5.1 setfenv is required for sandbox isolation", 2)
  end

  local okExec, resOrErr = xpcall(function()
    return chunkFn(addonName, NS)
  end, debug.traceback)

  if not okExec then
    return false, resOrErr
  end
  return true, resOrErr
end

function WowMock:SnapshotSavedVariables(varNames)
  local names = varNames or self._savedVarNames or {}
  local snap = {}
  for i = 1, #names do
    local name = names[i]
    local val = rawget(self._env, name)
    if val ~= nil then
      snap[name] = cloneSavedData(val, name, {})
    end
  end
  return snap
end

function WowMock:Reload(tocPath, tocLoader, opts)
  opts = opts or {}
  local varNames = opts.savedVariables or self._savedVarNames
  local savedSnapshot = self:SnapshotSavedVariables(varNames)

  self._frames = {}
  self._textures = {}
  self._fontStrings = {}
  self._timers = {}
  self._soundLog = {}
  self._secretAccessLog = {}
  self._inCombat = false
  self._chatActive = nil
  self._addonMetadata = {}

  self:CreateSandboxEnv()

  for name, val in pairs(savedSnapshot) do
    rawset(self._env, name, cloneSavedData(val, name, {}))
  end

  local loadOpts = {}
  for k, v in pairs(opts) do
    loadOpts[k] = v
  end
  loadOpts.fireEvents = false

  local loadRes = tocLoader.Load(tocPath, self, loadOpts)
  if loadRes.ok and opts.fireEvents ~= false then
    self:FireEvent("ADDON_LOADED", loadRes.addonName)
    self:FireEvent("PLAYER_LOGIN")
  end
  return loadRes, savedSnapshot
end

function WowMock:Reset()
  self._time = 100.0
  self._inCombat = false
  self._cursorX = 0
  self._cursorY = 0
  self._chatActive = nil
  self._frames = {}
  self._textures = {}
  self._fontStrings = {}
  self._timers = {}
  self._soundLog = {}
  self._secretAccessLog = {}
  self._savedVarNames = {}
  self._addonMetadata = {}
  self:CreateSandboxEnv()
end

-- Built-in Self-Test covering all WoW 16001 mock contracts & edge cases
function WowMock.SelfTest()
  local results = {}
  local passed = 0
  local failed = 0

  local function check(name, fn)
    local ok, err = xpcall(fn, debug.traceback)
    if ok then
      passed = passed + 1
      results[#results + 1] = { name = name, passed = true }
    else
      failed = failed + 1
      results[#results + 1] = { name = name, passed = false, err = err }
    end
  end

  -- 1. BackdropTemplate enforcement
  check("WowMock: BackdropTemplate required for SetBackdrop", function()
    local m = WowMock.New()
    local plain = m._env.CreateFrame("Frame", nil, m._env.UIParent)
    assert(plain.SetBackdrop == nil, "plain Frame must not have SetBackdrop")
    local okCall = pcall(function() plain:SetBackdrop({}) end)
    assert(not okCall, "SetBackdrop on plain Frame must error")

    local templated = m._env.CreateFrame("Frame", nil, m._env.UIParent, "BackdropTemplate")
    assert(type(templated.SetBackdrop) == "function", "BackdropTemplate Frame must have SetBackdrop")
    templated:SetBackdrop({ bgFile = "test" })
    templated:SetBackdropColor(0.1, 0.2, 0.3, 0.8)
    local r, g, b, a = templated:GetBackdropColor()
    assert(math.abs(r - 0.1) < 1e-6 and math.abs(a - 0.8) < 1e-6)
  end)

  -- 2. InCombatLockdown SetPropagateKeyboardInput restriction + OnKeyUp suppression
  check("WowMock: InCombatLockdown blocks SetPropagateKeyboardInput and propagation suppresses OnKeyUp", function()
    local m = WowMock.New()
    local f = m._env.CreateFrame("Frame", nil, m._env.UIParent)
    f:EnableKeyboard(true)
    local keyDowns, keyUps = 0, 0
    f:SetScript("OnKeyDown", function() keyDowns = keyDowns + 1 end)
    f:SetScript("OnKeyUp", function() keyUps = keyUps + 1 end)

    f:SetPropagateKeyboardInput(false)
    m:SendKeyDown("W", f)
    m:SendKeyUp("W", f)
    assert(keyDowns == 1 and keyUps == 1)

    f:SetPropagateKeyboardInput(true)
    m:SendKeyDown("W", f)
    m:SendKeyUp("W", f)
    assert(keyDowns == 2 and keyUps == 1, "propagating true must suppress OnKeyUp")

    m:SetInCombatLockdown(true)
    local okCombat, errCombat = pcall(function() f:SetPropagateKeyboardInput(false) end)
    assert(not okCombat and tostring(errCombat):find("ADDON_ACTION_BLOCKED"), "combat lockdown must throw ADDON_ACTION_BLOCKED")
  end)

  -- 3. Visibility parent-chain IsVisible vs IsShown & non-duplicate OnShow/OnHide
  check("WowMock: Visibility parent-chain & OnShow/OnHide transitions", function()
    local m = WowMock.New()
    local parent = m._env.CreateFrame("Frame", nil, m._env.UIParent)
    local child = m._env.CreateFrame("Frame", nil, parent)
    local pShow, pHide, cShow, cHide = 0, 0, 0, 0
    parent:SetScript("OnShow", function() pShow = pShow + 1 end)
    parent:SetScript("OnHide", function() pHide = pHide + 1 end)
    child:SetScript("OnShow", function() cShow = cShow + 1 end)
    child:SetScript("OnHide", function() cHide = cHide + 1 end)

    parent:Show() -- already shown -> no-op
    assert(pShow == 0)
    parent:Hide()
    assert(pHide == 1 and cHide == 1 and not child:IsVisible() and child:IsShown())
    child:Hide()
    child:Show() -- parent hidden -> deferred
    assert(child:IsShown() and not child:IsVisible() and cShow == 0)
    parent:Show() -- parent shown -> child OnShow fires
    assert(pShow == 1 and cShow == 1 and child:IsVisible())

    -- Parent OnShow hiding child must prevent child OnShow from firing
    parent:Hide()
    parent:SetScript("OnShow", function() pShow = pShow + 1; child:Hide() end)
    parent:Show()
    assert(pShow == 2 and cShow == 1 and not child:IsVisible())

    -- SetParent visibility transitions emit OnShow / OnHide
    local hiddenRoot = m._env.CreateFrame("Frame", nil, m._env.UIParent)
    hiddenRoot:Hide()
    local orphan = m._env.CreateFrame("Frame", nil, hiddenRoot)
    local oShow, oHide = 0, 0
    orphan:SetScript("OnShow", function() oShow = oShow + 1 end)
    orphan:SetScript("OnHide", function() oHide = oHide + 1 end)
    orphan:SetParent(m._env.UIParent)
    assert(oShow == 1 and oHide == 0 and orphan:IsVisible())
    orphan:SetParent(hiddenRoot)
    assert(oShow == 1 and oHide == 1 and not orphan:IsVisible())
  end)

  -- 4. Layout geometry, SetPoint overloads, ClearAllPoints, GetCursorPosition / GetEffectiveScale
  check("WowMock: SetPoint, ClearAllPoints, GetCursorPosition, GetEffectiveScale", function()
    local m = WowMock.New({ screenWidth = 1920, screenHeight = 1080, uiScale = 0.8 })
    local f = m._env.CreateFrame("Frame", "TestArena", m._env.UIParent)
    f:SetSize(800, 600)
    f:SetPoint("BOTTOMLEFT", 100, 50)
    assert(math.abs(f:GetLeft() - 100) < 1e-6)
    assert(math.abs(f:GetBottom() - 50) < 1e-6)
    assert(math.abs(f:GetWidth() - 800) < 1e-6)
    assert(math.abs(f:GetHeight() - 600) < 1e-6)
    assert(math.abs(f:GetEffectiveScale() - 0.8) < 1e-6)

    m:SetCursorPosition(960, 540)
    local cx, cy = m._env.GetCursorPosition()
    assert(cx == 960 and cy == 540)
    assert(math.abs((cx / f:GetEffectiveScale()) - 1200) < 1e-6)

    f:ClearAllPoints()
    assert(f:GetLeft() == nil and f:GetBottom() == nil)
  end)

  -- 5. C_Timer, SlashCmdList, HookScript, Button, StatusBar
  check("WowMock: C_Timer, SlashCmdList, HookScript, Button, StatusBar", function()
    local m = WowMock.New()
    local firedAfter, cancelledFired, tickCount = 0, 0, 0
    m._env.C_Timer.After(0.5, function() firedAfter = firedAfter + 1 end)
    local t = m._env.C_Timer.NewTimer(0.5, function() cancelledFired = cancelledFired + 1 end)
    t:Cancel()
    assert(t:IsCancelled())
    m._env.C_Timer.NewTicker(0.25, function() tickCount = tickCount + 1 end, 3)
    m:RunTicks(10, 0.1)
    assert(firedAfter == 1 and cancelledFired == 0 and tickCount == 3)

    local log = {}
    local f = m._env.CreateFrame("Button", "TestBtn", m._env.UIParent)
    f:SetScript("OnClick", function() log[#log + 1] = "base" end)
    f:HookScript("OnClick", function() log[#log + 1] = "hook" end)
    m:ClickFrame(f)
    assert(log[1] == "base" and log[2] == "hook")

    local sb = m._env.CreateFrame("StatusBar", nil, m._env.UIParent)
    sb:SetMinMaxValues(0, 100)
    sb:SetValue(150)
    assert(sb:GetValue() == 100)

    local slashMsg = nil
    m._env.SLASH_WFS1 = "/wfs"
    m._env.SLASH_WFS2 = "/survivor"
    m._env.SlashCmdList.WFS = function(msg) slashMsg = msg end
    m:InvokeSlashCommand("/SURVIVOR start skyborne")
    assert(slashMsg == "start skyborne")
  end)

  -- 6. Lua 5.1 sandbox & C_Secrets traps + Telemetry
  check("WowMock: Lua 5.1 sandbox, C_Secrets traps, and telemetry", function()
    local m = WowMock.New()
    local okIo = m:LoadChunkInSandbox("local f = io.open('x')", true, "bad_io", "A", {})
    assert(not okIo, "io.open must be blocked")
    local okGetn = m:LoadChunkInSandbox("return table.getn({})", true, "bad_getn", "A", {})
    assert(not okGetn, "table.getn must be blocked")
    local okSec = m:LoadChunkInSandbox("return UnitHealth('player')", true, "bad_sec", "A", {})
    assert(not okSec, "UnitHealth C_Secrets trap must block")
    local okDynamic = m:LoadChunkInSandbox("local x = _G['io']", true, "dyn", "A", {})
    assert(not okDynamic, "runtime _G['io'] access must error")
    local okGood, val = m:LoadChunkInSandbox([[
      local addon, ns = ...
      -- comment mentioning io and this should not fail
      local f = CreateFrame("Frame", "MyFrame", UIParent, "BackdropTemplate")
      f:CreateTexture()
      f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
      ns.ok = true
      return addon
    ]], true, "good", "WoWForeverSurvivor", {})
    assert(okGood and val == "WoWForeverSurvivor")
    assert(m:GetTotalCreatedFrames() == 1)
    assert(m:GetTotalCreatedTextures() == 1)
    assert(m:GetTotalCreatedFontStrings() == 1)
    assert(m:GetActiveFrameCount() == 1)
  end)

  -- 7. Static scanner lexical scope tracking for local this/arg1 vs bare globals & module
  check("WowMock: ScanSourceRestrictions lexical scope (local this vs print(this) & module)", function()
    local m = WowMock.New()
    local okLocal1, err1 = m:LoadChunkInSandbox([[
      local addon, NS = ...
      local this = { x = 42 }
      return this.x
    ]], true, "ok_local_this_1", "A", {})
    assert(okLocal1 and err1 == 42, "local this = {}; return this.x must pass: " .. tostring(err1))

    local okLocal2, err2 = m:LoadChunkInSandbox([[
      local this = 10
      local y = this + 1
      return y
    ]], true, "ok_local_this_2", "A", {})
    assert(okLocal2 and err2 == 11, "y = this + 1 with local this must pass: " .. tostring(err2))

    local okParam, err3 = m:LoadChunkInSandbox([[
      local function sum(this, arg1)
        return this + arg1
      end
      for this = 1, 2 do
        local _ = this
      end
      return sum(3, 4)
    ]], true, "ok_param_this", "A", {})
    assert(okParam and err3 == 7, "function params & for-var this/arg1 must pass: " .. tostring(err3))

    local okBareThis = m:LoadChunkInSandbox("print(this)", true, "bad_print_this", "A", {})
    assert(not okBareThis, "bare print(this) must be rejected")

    local okBareArg1 = m:LoadChunkInSandbox("print(arg1)", true, "bad_print_arg1", "A", {})
    assert(not okBareArg1, "bare print(arg1) must be rejected")

    local okOutOfScope = m:LoadChunkInSandbox("do local this = 1 end\nreturn this", true, "bad_scope", "A", {})
    assert(not okOutOfScope, "this used after do..end must be rejected")

    local okSelfInit = m:LoadChunkInSandbox("local this = this", true, "bad_self_init", "A", {})
    assert(not okSelfInit, "RHS global this in 'local this = this' must be rejected")

    local okModule = m:LoadChunkInSandbox("module('bad')", true, "bad_module", "A", {})
    assert(not okModule, "module() must be rejected by HARD_FORBIDDEN_CALLS")
  end)

  -- 8. Reload({ fireEvents = true }) fires ADDON_LOADED & PLAYER_LOGIN exactly once
  check("WowMock: Reload({ fireEvents = true }) single-event guarantee & SavedVariables", function()
    local m = WowMock.New()
    m._savedVarNames = { "TestSavedDB" }
    rawset(m._env, "TestSavedDB", { gold = 77 })

    local loadedCount, loginCount = 0, 0
    local fakeLoader = {
      Load = function(tocPath, mock, loadOpts)
        local ok = mock:LoadChunkInSandbox([[
          local addon, NS = ...
          local f = CreateFrame("Frame")
          f:RegisterEvent("ADDON_LOADED")
          f:RegisterEvent("PLAYER_LOGIN")
          f:SetScript("OnEvent", function(_, ev)
            if ev == "ADDON_LOADED" then
              NS.loaded = (NS.loaded or 0) + 1
            elseif ev == "PLAYER_LOGIN" then
              NS.login = (NS.login or 0) + 1
            end
          end)
          NS.getCounts = function() return NS.loaded or 0, NS.login or 0 end
        ]], true, "reload_probe.lua", "TestAddon", mock._reloadNS)
        assert(ok)
        if loadOpts and loadOpts.fireEvents == true then
          mock:FireEvent("ADDON_LOADED", "TestAddon")
          mock:FireEvent("PLAYER_LOGIN")
        end
        return { ok = true, addonName = "TestAddon", NS = mock._reloadNS }
      end,
    }
    m._reloadNS = {}
    local res1 = m:Reload("dummy.toc", fakeLoader, { fireEvents = true })
    assert(res1.ok)
    loadedCount, loginCount = res1.NS.getCounts()
    assert(loadedCount == 1, "ADDON_LOADED must fire exactly once, got " .. tostring(loadedCount))
    assert(loginCount == 1, "PLAYER_LOGIN must fire exactly once, got " .. tostring(loginCount))
    assert(rawget(m._env, "TestSavedDB").gold == 77, "SavedVariables must persist across Reload")

    m._reloadNS = {}
    local res2 = m:Reload("dummy.toc", fakeLoader, { fireEvents = false })
    loadedCount, loginCount = res2.NS.getCounts()
    assert(loadedCount == 0 and loginCount == 0, "fireEvents = false must suppress lifecycle events")
  end)

  local lines = {}
  for i = 1, #results do
    local r = results[i]
    if r.passed then
      lines[#lines + 1] = "[PASS] " .. r.name
    else
      lines[#lines + 1] = "[FAIL] " .. r.name .. "\n  " .. tostring(r.err)
    end
  end
  lines[#lines + 1] = string.format("WowMock SelfTest: %d passed, %d failed", passed, failed)
  return failed == 0, table.concat(lines, "\n")
end

-- CLI Guard when invoked directly
if arg and type(arg[0]) == "string" and arg[0]:match("wow_mock%.lua$") then
  for i = 1, #arg do
    if arg[i] == "--self-test" then
      local ok, report = WowMock.SelfTest()
      print(report)
      os.exit(ok and 0 or 1)
    end
  end
end

return WowMock
