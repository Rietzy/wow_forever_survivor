-- tests/e2e/toc_loader.lua
-- Strict Lua 5.1 .toc Manifest Parser, Validator & Sandbox AddOn Loader.
-- Compatible with PUC Lua 5.1 and LuaJIT 2.1.

local TocLoader = {}

local function trim(s)
  return (tostring(s or ""):gsub("^%s*(.-)%s*$", "%1"))
end

function TocLoader.NormalizePath(path)
  if type(path) ~= "string" then
    return ""
  end
  local norm = path:gsub("\\", "/")
  norm = norm:gsub("/+", "/")
  norm = norm:gsub("^%./", "")
  norm = trim(norm)
  return norm
end

local function defaultFS()
  return {
    fileExists = function(path)
      local f = io.open(path, "rb")
      if f then
        f:close()
        return true
      end
      return false
    end,
    readFile = function(path)
      local f, err = io.open(path, "rb")
      if not f then
        return nil, err
      end
      local data = f:read("*a")
      f:close()
      return data
    end,
  }
end

local function splitCSV(val)
  local items = {}
  if type(val) ~= "string" then
    return items
  end
  for part in val:gmatch("[^,]+") do
    local t = trim(part)
    if t ~= "" then
      items[#items + 1] = t
    end
  end
  return items
end

local function dirname(path)
  local norm = TocLoader.NormalizePath(path)
  local dir = norm:match("^(.*)/[^/]+$")
  return dir or "."
end

local function stemName(path)
  local norm = TocLoader.NormalizePath(path)
  local base = norm:match("([^/]+)$") or norm
  return (base:gsub("%.toc$", ""))
end

function TocLoader.Parse(tocPath, opts)
  opts = opts or {}
  local targetPath = TocLoader.NormalizePath(tocPath or ((opts.addonDir or "WoWForeverSurvivor") .. "/WoWForeverSurvivor.toc"))
  local fs = opts.fs or defaultFS()

  if not fs.fileExists(targetPath) then
    return {
      ok = false,
      reason = "ADDON_NOT_FOUND",
      message = "TOC not found: " .. targetPath,
      tocPath = targetPath,
      errors = { "TOC not found: " .. targetPath },
    }
  end

  local raw, readErr = fs.readFile(targetPath)
  if not raw then
    return {
      ok = false,
      reason = "READ_ERROR",
      message = "Unable to read TOC: " .. tostring(readErr),
      tocPath = targetPath,
      errors = { "Unable to read TOC: " .. tostring(readErr) },
    }
  end

  -- Strip UTF-8 BOM if present
  if raw:sub(1, 3) == "\239\187\191" then
    raw = raw:sub(4)
  end

  local headers = {}
  local files = {}
  local seenFiles = {}
  local errors = {}
  local warnings = {}
  local baseDir = dirname(targetPath)

  local lineNo = 0
  for rawLine in (raw .. "\n"):gmatch("([^\n]*)\n") do
    lineNo = lineNo + 1
    local line = trim(rawLine:gsub("\r", ""))
    if line == "" then
      -- blank line
    elseif line:sub(1, 2) == "##" then
      local key, val = line:match("^##%s*([^:%s]+)%s*:%s*(.*)$")
      if key then
        headers[key] = trim(val)
      else
        warnings[#warnings + 1] = string.format("Line %d: malformed directive '%s'", lineNo, line)
      end
    elseif line:sub(1, 1) == "#" then
      -- comment line
    else
      local normFile = TocLoader.NormalizePath(line)
      if normFile == "" then
        errors[#errors + 1] = string.format("Line %d: empty file path", lineNo)
      elseif normFile:find("%.%.") then
        errors[#errors + 1] = string.format("Line %d: path traversal '..' forbidden in '%s'", lineNo, line)
      elseif not normFile:lower():match("%.lua$") then
        warnings[#warnings + 1] = string.format("Line %d: non-Lua file listed '%s'", lineNo, normFile)
        if not opts.allowNonLua then
          errors[#errors + 1] = string.format("Line %d: expected .lua file, got '%s'", lineNo, normFile)
        end
      elseif seenFiles[normFile:lower()] then
        errors[#errors + 1] = string.format("Line %d: duplicate file entry '%s'", lineNo, normFile)
      else
        seenFiles[normFile:lower()] = true
        local fullPath = (baseDir == "." and normFile) or (baseDir .. "/" .. normFile)
        files[#files + 1] = {
          relPath = normFile,
          rawLine = line,
          fullPath = fullPath,
          line = lineNo,
        }
      end
    end
  end

  -- Validate required WoW Forever 16001 headers
  local ifaceList = splitCSV(headers.Interface)
  local has16001 = false
  for i = 1, #ifaceList do
    if ifaceList[i] == "16001" then
      has16001 = true
      break
    end
  end
  if not has16001 then
    errors[#errors + 1] = "Invalid or missing ## Interface: expected 16001, got '" .. tostring(headers.Interface) .. "'"
  end

  if not headers.Title or headers.Title == "" then
    errors[#errors + 1] = "Missing required ## Title header"
  end

  local savedVars = splitCSV(headers.SavedVariables)
  if #savedVars == 0 then
    errors[#errors + 1] = "Missing required ## SavedVariables header"
  end

  local gameTypes = splitCSV(headers.AllowLoadGameType)
  local hasCamelot = false
  for i = 1, #gameTypes do
    if gameTypes[i]:lower() == "camelot" then
      hasCamelot = true
      break
    end
  end
  if not hasCamelot then
    errors[#errors + 1] = "Missing or invalid ## AllowLoadGameType: must include 'camelot', got '" .. tostring(headers.AllowLoadGameType) .. "'"
  end

  if #files == 0 then
    errors[#errors + 1] = "TOC lists zero source files"
  end

  local manifest = {
    tocPath = targetPath,
    baseDir = baseDir,
    addonName = opts.addonName or stemName(targetPath),
    headers = headers,
    savedVariables = savedVars,
    gameTypes = gameTypes,
    files = files,
  }

  if #errors > 0 then
    return {
      ok = false,
      reason = "INVALID_TOC",
      message = table.concat(errors, "; "),
      errors = errors,
      warnings = warnings,
      manifest = manifest,
    }
  end

  return {
    ok = true,
    manifest = manifest,
    warnings = warnings,
  }
end

TocLoader.ParseTOC = TocLoader.Parse

function TocLoader.Load(tocPath, mock, opts)
  opts = opts or {}
  local fs = opts.fs or defaultFS()
  local parsed = TocLoader.Parse(tocPath, opts)
  if not parsed.ok then
    if opts.throwOnMissing and parsed.reason == "ADDON_NOT_FOUND" then
      error(parsed.message, 2)
    end
    return parsed
  end

  if not mock then
    local WowMock = require("wow_mock")
    mock = WowMock.New(opts.mockOpts)
  end

  local manifest = parsed.manifest
  local addonName = opts.addonName or manifest.addonName

  -- Register metadata & SavedVariables on mock
  mock._savedVarNames = manifest.savedVariables
  mock._addonMetadata[addonName] = manifest.headers

  -- Verify all listed files exist & read source
  local sources = {}
  local loadErrors = {}
  for i = 1, #manifest.files do
    local f = manifest.files[i]
    if not fs.fileExists(f.fullPath) then
      loadErrors[#loadErrors + 1] = "Missing listed file: " .. f.fullPath
    else
      local code, err = fs.readFile(f.fullPath)
      if not code then
        loadErrors[#loadErrors + 1] = "Cannot read file " .. f.fullPath .. ": " .. tostring(err)
      else
        if code:sub(1, 3) == "\239\187\191" then
          code = code:sub(4)
        end
        sources[i] = code
      end
    end
  end

  if #loadErrors > 0 then
    return {
      ok = false,
      reason = "MISSING_FILES",
      message = table.concat(loadErrors, "; "),
      errors = loadErrors,
      manifest = manifest,
    }
  end

  -- Compile + static sandbox scan all files before executing any
  local compiled = {}
  for i = 1, #manifest.files do
    local f = manifest.files[i]
    local fn, synErr = loadstring(sources[i], "@" .. f.fullPath)
    if not fn then
      loadErrors[#loadErrors + 1] = "Syntax error in " .. f.fullPath .. ": " .. tostring(synErr)
    elseif not opts.skipStaticScan then
      local okScan, violations = mock:ScanSourceRestrictions(sources[i], f.fullPath)
      if not okScan then
        for v = 1, #violations do
          loadErrors[#loadErrors + 1] = violations[v]
        end
      end
    end
    compiled[i] = fn
  end

  if #loadErrors > 0 then
    return {
      ok = false,
      reason = "COMPILE_OR_SANDBOX_ERROR",
      message = table.concat(loadErrors, "\n"),
      errors = loadErrors,
      manifest = manifest,
    }
  end

  -- Execute sequentially in exact .toc order passing (addonName, NS)
  local NS = {}
  local filesLoaded = {}
  for i = 1, #manifest.files do
    local f = manifest.files[i]
    local fn = compiled[i]
    if setfenv then
      setfenv(fn, mock._env)
    else
      error("Lua 5.1 setfenv required", 2)
    end
    local okRun, runErr = xpcall(function()
      return fn(addonName, NS)
    end, debug.traceback)
    if not okRun then
      return {
        ok = false,
        reason = "RUNTIME_ERROR",
        message = "Runtime error in " .. f.fullPath .. ": " .. tostring(runErr),
        errors = { tostring(runErr) },
        manifest = manifest,
        filesLoaded = filesLoaded,
        NS = NS,
      }
    end
    filesLoaded[#filesLoaded + 1] = f.relPath
  end

  if opts.fireEvents == true then
    mock:FireEvent("ADDON_LOADED", addonName)
    mock:FireEvent("PLAYER_LOGIN")
  end

  return {
    ok = true,
    addonName = addonName,
    NS = NS,
    manifest = manifest,
    filesLoaded = filesLoaded,
    env = mock._env,
    mock = mock,
    warnings = parsed.warnings,
  }
end

TocLoader.LoadAddon = TocLoader.Load

function TocLoader.BootAddon(tocPath, mock, opts)
  local merged = {}
  if opts then
    for k, v in pairs(opts) do merged[k] = v end
  end
  merged.fireEvents = true
  return TocLoader.Load(tocPath, mock, merged)
end

-- Virtual-FS SelfTest (requires zero files on disk)
function TocLoader.SelfTest()
  local WowMock = require("wow_mock")
  local results = {}
  local passed = 0
  local failed = 0

  local function makeVFS(files)
    return {
      fileExists = function(p)
        return files[TocLoader.NormalizePath(p)] ~= nil
      end,
      readFile = function(p)
        local key = TocLoader.NormalizePath(p)
        if files[key] == nil then
          return nil, "ENOENT: " .. key
        end
        return files[key]
      end,
    }
  end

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

  check("TocLoader: Valid .toc with mixed / and \\ paths & ordered (addonName, NS)", function()
    local vfs = makeVFS({
      ["Addon/WoWForeverSurvivor.toc"] = "\239\187\191## Interface: 16001\r\n## Title: WoW Forever Survivor\r\n## SavedVariables: WoWForeverSurvivorDB\r\n## AllowLoadGameType: standard, camelot\r\n# comment\r\n\r\nData\\Heroes.lua\r\nCore/Engine.lua\r\n",
      ["Addon/Data/Heroes.lua"] = "local name, NS = ...\nNS.order = { 'Heroes' }\nNS.addonName = name\n",
      ["Addon/Core/Engine.lua"] = "local name, NS = ...\nNS.order[#NS.order + 1] = 'Engine'\nassert(NS.addonName == name)\n",
    })
    local mock = WowMock.New()
    local res = TocLoader.Load("Addon/WoWForeverSurvivor.toc", mock, { fs = vfs })
    assert(res.ok, tostring(res.message))
    assert(res.NS.order[1] == "Heroes" and res.NS.order[2] == "Engine")
    assert(#res.filesLoaded == 2)
  end)

  check("TocLoader: Missing .toc returns ADDON_NOT_FOUND cleanly", function()
    local vfs = makeVFS({})
    local res = TocLoader.Load("Missing/WoWForeverSurvivor.toc", WowMock.New(), { fs = vfs })
    assert(not res.ok and res.reason == "ADDON_NOT_FOUND")
  end)

  check("TocLoader: Rejects wrong Interface, missing Title/SavedVariables/camelot", function()
    local badToc = "## Interface: 11500\n## AllowLoadGameType: standard\nCompat.lua\n"
    local vfs = makeVFS({
      ["A/WoWForeverSurvivor.toc"] = badToc,
      ["A/Compat.lua"] = "local a, ns = ...",
    })
    local res = TocLoader.Parse("A/WoWForeverSurvivor.toc", { fs = vfs })
    assert(not res.ok and res.reason == "INVALID_TOC")
    assert(#res.errors >= 4, "expected all 4 header errors")
  end)

  check("TocLoader: Missing listed .lua file caught with exact path", function()
    local vfs = makeVFS({
      ["A/WoWForeverSurvivor.toc"] = "## Interface: 16001\n## Title: T\n## SavedVariables: DB\n## AllowLoadGameType: camelot\nMissingFile.lua\n",
    })
    local res = TocLoader.Load("A/WoWForeverSurvivor.toc", WowMock.New(), { fs = vfs })
    assert(not res.ok and res.reason == "MISSING_FILES")
    assert(res.message:find("A/MissingFile.lua", 1, true))
  end)

  check("TocLoader: Lua syntax error caught cleanly", function()
    local vfs = makeVFS({
      ["A/WoWForeverSurvivor.toc"] = "## Interface: 16001\n## Title: T\n## SavedVariables: DB\n## AllowLoadGameType: camelot\nBad.lua\n",
      ["A/Bad.lua"] = "local x = (",
    })
    local res = TocLoader.Load("A/WoWForeverSurvivor.toc", WowMock.New(), { fs = vfs })
    assert(not res.ok and res.reason == "COMPILE_OR_SANDBOX_ERROR")
  end)

  check("TocLoader: Sandbox violation (io / table.getn / C_Secrets) rejected", function()
    local vfs = makeVFS({
      ["A/WoWForeverSurvivor.toc"] = "## Interface: 16001\n## Title: T\n## SavedVariables: DB\n## AllowLoadGameType: camelot\nBadSandbox.lua\n",
      ["A/BadSandbox.lua"] = "local n = table.getn({1,2})\nlocal hp = UnitHealth('player')\n",
    })
    local res = TocLoader.Load("A/WoWForeverSurvivor.toc", WowMock.New(), { fs = vfs })
    assert(not res.ok and res.reason == "COMPILE_OR_SANDBOX_ERROR")
    assert(res.message:find("table.getn", 1, true))
    assert(res.message:find("UnitHealth", 1, true))
  end)

  check("TocLoader: WowMock:Reload with fireEvents = true fires lifecycle events once", function()
    local vfs = makeVFS({
      ["A/WoWForeverSurvivor.toc"] = "## Interface: 16001\n## Title: T\n## SavedVariables: TestDB\n## AllowLoadGameType: camelot\nMain.lua\n",
      ["A/Main.lua"] = [[
        local name, NS = ...
        local f = CreateFrame("Frame")
        f:RegisterEvent("ADDON_LOADED")
        f:RegisterEvent("PLAYER_LOGIN")
        _G.__eventCounts = { loaded = 0, login = 0 }
        f:SetScript("OnEvent", function(_, ev)
          if ev == "ADDON_LOADED" then _G.__eventCounts.loaded = _G.__eventCounts.loaded + 1
          elseif ev == "PLAYER_LOGIN" then _G.__eventCounts.login = _G.__eventCounts.login + 1 end
        end)
      ]],
    })
    local mock = WowMock.New()
    local boot = TocLoader.BootAddon("A/WoWForeverSurvivor.toc", mock, { fs = vfs })
    assert(boot.ok)
    rawset(mock._env, "TestDB", { runs = 3 })
    local rel = mock:Reload("A/WoWForeverSurvivor.toc", TocLoader, { fs = vfs, fireEvents = true })
    assert(rel.ok)
    local counts = rawget(mock._env, "__eventCounts")
    assert(counts.loaded == 1 and counts.login == 1, "expected 1 ADDON_LOADED and 1 PLAYER_LOGIN")
    assert(rawget(mock._env, "TestDB").runs == 3)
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
  lines[#lines + 1] = string.format("TocLoader SelfTest: %d passed, %d failed", passed, failed)
  return failed == 0, table.concat(lines, "\n")
end

return TocLoader
