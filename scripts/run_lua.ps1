$ErrorActionPreference = 'Stop'

$Version = $false
$CheckSyntax = $false
$hasEval = $false
$e = ''
$RestArgs = @()

$parsingWrapper = $true
for ($i = 0; $i -lt $args.Count; $i++) {
    $a = [string]$args[$i]
    if ($parsingWrapper -and -not $CheckSyntax) {
        if ($a -eq '--') {
            $parsingWrapper = $false
            continue
        }
        if ($a -ieq '-Version' -or $a -ceq '-v' -or $a -ieq '--version') {
            $Version = $true
            continue
        }
        if ($a -ieq '-CheckSyntax' -or $a -ieq '--check-syntax') {
            $CheckSyntax = $true
            continue
        }
        if ($a -ceq '-e') {
            if ($i + 1 -ge $args.Count) {
                [Console]::Error.WriteLine("Option '-e' requires a Lua code argument")
                exit 2
            }
            $hasEval = $true
            $e = [string]$args[++$i]
            continue
        }
        if ($a.StartsWith('-e') -and $a.Length -gt 2) {
            $hasEval = $true
            $e = $a.Substring(2)
            continue
        }
        $parsingWrapper = $false
    }
    $RestArgs += $a
}

$CallerCwd = (Get-Location).Path
$RepoRoot = Split-Path -Parent $PSScriptRoot

function Resolve-CallerPath {
    param([string]$InputPath)
    if ([System.IO.Path]::IsPathRooted($InputPath)) {
        return [System.IO.Path]::GetFullPath($InputPath)
    }
    $fromCaller = [System.IO.Path]::GetFullPath((Join-Path $CallerCwd $InputPath))
    if (Test-Path $fromCaller) {
        return $fromCaller
    }
    return [System.IO.Path]::GetFullPath((Join-Path $RepoRoot $InputPath))
}

function Find-LuaRuntime {
    $wasmoonJs = Join-Path $RepoRoot '.tools\wasmoon\run_lua.js'
    if (Test-Path $wasmoonJs) {
        $nodeCandidates = @(
            'C:\Users\matrie26\AppData\Roaming\fnm\node-versions\v26.13.1\installation\node.exe'
        )
        $nodeCmd = Get-Command node -ErrorAction SilentlyContinue
        if ($nodeCmd) {
            $nodeCandidates += $nodeCmd.Source
        }
        foreach ($nodeExe in $nodeCandidates) {
            if ($nodeExe -and (Test-Path $nodeExe)) {
                return @{
                    Kind    = 'wasmoon'
                    LuaExe  = $null
                    LuacExe = $null
                    NodeExe = $nodeExe
                    JsEntry = $wasmoonJs
                }
            }
        }
    }

    $lua51 = Join-Path $RepoRoot '.tools\lua5.1\lua5.1.exe'
    $luac51 = Join-Path $RepoRoot '.tools\lua5.1\luac5.1.exe'
    if (Test-Path $lua51) {
        return @{
            Kind    = 'lua51'
            LuaExe  = $lua51
            LuacExe = if (Test-Path $luac51) { $luac51 } else { $null }
            NodeExe = $null
            JsEntry = $null
        }
    }

    $luajit = Join-Path $RepoRoot '.tools\luajit\luajit.exe'
    if (Test-Path $luajit) {
        return @{
            Kind    = 'luajit'
            LuaExe  = $luajit
            LuacExe = $null
            NodeExe = $null
            JsEntry = $null
        }
    }

    foreach ($cmdName in @('lua5.1', 'luajit', 'lua')) {
        $cmd = Get-Command $cmdName -ErrorAction SilentlyContinue
        if ($cmd) {
            $verText = (& $cmd.Source -v 2>&1) -join ' '
            if ($verText -match 'Lua 5\.1|LuaJIT') {
                $luacCmd = Get-Command 'luac5.1' -ErrorAction SilentlyContinue
                return @{
                    Kind    = 'system'
                    LuaExe  = $cmd.Source
                    LuacExe = if ($luacCmd) { $luacCmd.Source } else { $null }
                    NodeExe = $null
                    JsEntry = $null
                }
            }
        }
    }

    return $null
}

$Runtime = Find-LuaRuntime
if ($null -eq $Runtime) {
    [Console]::Error.WriteLine(
        "ERROR: No Lua 5.1 runtime found. Expected '.tools\wasmoon\run_lua.js' (with Node.js) or '.tools\lua5.1\lua5.1.exe' under '$RepoRoot'."
    )
    exit 2
}

Push-Location $RepoRoot
try {
    if ($Version) {
        $prevEAP = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            if ($Runtime.Kind -eq 'wasmoon') {
                & $Runtime.NodeExe $Runtime.JsEntry --version
            } else {
                & $Runtime.LuaExe -v
            }
            $code = $LASTEXITCODE
        } finally {
            $ErrorActionPreference = $prevEAP
        }
        if ($null -eq $code) { $code = 0 }
        exit $code
    }

    if ($CheckSyntax) {
        $targets = @()
        if ($RestArgs -and $RestArgs.Count -gt 0) {
            foreach ($argPath in $RestArgs) {
                $targets += (Resolve-CallerPath $argPath)
            }
        } else {
            foreach ($defaultDir in @('WoWForeverSurvivor', 'tests')) {
                $fullDir = Join-Path $RepoRoot $defaultDir
                if (Test-Path $fullDir) {
                    $targets += $fullDir
                }
            }
        }

        $luaFiles = @()
        foreach ($target in $targets) {
            if (-not (Test-Path $target)) {
                [Console]::Error.WriteLine("Syntax check target not found: $target")
                exit 1
            }
            $item = Get-Item $target
            if ($item.PSIsContainer) {
                $found = Get-ChildItem -Path $target -Filter '*.lua' -Recurse -File | Sort-Object FullName
                foreach ($f in $found) { $luaFiles += $f.FullName }
            } else {
                $luaFiles += $item.FullName
            }
        }

        $luaFiles = @($luaFiles | Select-Object -Unique)
        if ($luaFiles.Count -eq 0) {
            [Console]::Error.WriteLine('No .lua files found to check.')
            exit 1
        }

        $failures = @()
        $cleanFiles = @()
        foreach ($filePath in $luaFiles) {
            $bytes = [System.IO.File]::ReadAllBytes($filePath)
            if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
                $failures += "${filePath}: UTF-8 BOM detected (Lua 5.1 rejects BOMs)"
            } else {
                $cleanFiles += $filePath
            }
        }

        if ($cleanFiles.Count -gt 0) {
            if ($Runtime.Kind -eq 'wasmoon') {
                $prevEAP = $ErrorActionPreference
                $ErrorActionPreference = 'Continue'
                try {
                    $errOut = & $Runtime.NodeExe $Runtime.JsEntry --check-syntax @cleanFiles 2>&1
                    $rc = $LASTEXITCODE
                } finally {
                    $ErrorActionPreference = $prevEAP
                }
                if ($rc -ne 0) {
                    $lines = @($errOut | ForEach-Object { $_.ToString().TrimEnd() } | Where-Object { $_ -ne '' })
                    if ($lines.Count -gt 0) {
                        foreach ($line in $lines) {
                            $failures += $line
                        }
                    } else {
                        $failures += "Syntax check failed (exit $rc)"
                    }
                }
            } else {
                foreach ($filePath in $cleanFiles) {
                    $prevEAP = $ErrorActionPreference
                    $ErrorActionPreference = 'Continue'
                    try {
                        if ($Runtime.LuacExe) {
                            $errOut = & $Runtime.LuacExe -p $filePath 2>&1
                            $rc = $LASTEXITCODE
                        } else {
                            $errOut = & $Runtime.LuaExe -e "local fn, err = loadfile(arg[1]); if not fn then io.stderr:write(tostring(err) .. '\n'); os.exit(1) end" $filePath 2>&1
                            $rc = $LASTEXITCODE
                        }
                    } finally {
                        $ErrorActionPreference = $prevEAP
                    }

                    if ($rc -ne 0) {
                        $msg = ($errOut | Out-String).Trim()
                        if (-not $msg) { $msg = "Syntax check failed (exit $rc)" }
                        $failures += "${filePath}: $msg"
                    }
                }
            }
        }

        if ($failures.Count -gt 0) {
            foreach ($fail in $failures) {
                [Console]::Error.WriteLine("FAIL: $fail")
            }
            [Console]::Error.WriteLine("Syntax FAIL: $($failures.Count) of $($luaFiles.Count) files failed.")
            exit 1
        }

        Write-Output "Syntax OK: $($luaFiles.Count) files checked"
        exit 0
    }

    if (-not $hasEval -and (-not $RestArgs -or $RestArgs.Count -eq 0)) {
        [Console]::Error.WriteLine('Usage: run_lua.ps1 <script.lua> [args...] | -e "<code>" [script.lua args...] | -CheckSyntax [paths...] | -Version')
        exit 2
    }

    $scriptPath = $null
    $scriptArgs = @()
    if ($RestArgs -and $RestArgs.Count -gt 0) {
        $scriptPath = Resolve-CallerPath $RestArgs[0]
        if (-not (Test-Path $scriptPath)) {
            [Console]::Error.WriteLine("Script not found: $scriptPath")
            exit 2
        }
        if ($RestArgs.Count -gt 1) {
            $scriptArgs = $RestArgs[1..($RestArgs.Count - 1)]
        }
    }

    $prevEAP = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        if ($Runtime.Kind -eq 'wasmoon') {
            $nodeArgs = @($Runtime.JsEntry)
            if ($hasEval) {
                $nodeArgs += @('-e', $e)
            }
            if ($scriptPath) {
                $nodeArgs += $scriptPath
                if ($scriptArgs.Count -gt 0) {
                    $nodeArgs += $scriptArgs
                }
            }
            & $Runtime.NodeExe @nodeArgs
        } else {
            $luaArgs = @()
            if ($hasEval) {
                $luaArgs += @('-e', $e)
            }
            if ($scriptPath) {
                $luaArgs += $scriptPath
                if ($scriptArgs.Count -gt 0) {
                    $luaArgs += $scriptArgs
                }
            }
            & $Runtime.LuaExe @luaArgs
        }
        $exitCode = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prevEAP
    }
    if ($null -eq $exitCode) { $exitCode = 0 }
    exit $exitCode
} finally {
    Pop-Location
}
