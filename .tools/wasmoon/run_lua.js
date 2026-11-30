'use strict';

const fs = require('fs');
const path = require('path');
const { spawnSync } = require('child_process');
const { Lua, LuaReturn, LuaType, LUA_MULTRET } = require('./node_modules/wasmoon-lua5.1');

const UTF8_BOM = Buffer.from([0xEF, 0xBB, 0xBF]);

function hasUtf8Bom(buf) {
    return buf.length >= 3 && buf[0] === UTF8_BOM[0] && buf[1] === UTF8_BOM[1] && buf[2] === UTF8_BOM[2];
}

function resolveHostPath(targetPath) {
    if (path.isAbsolute(targetPath)) {
        return path.normalize(targetPath);
    }
    return path.resolve(process.cwd(), targetPath);
}

function formatOsError(targetPath, err) {
    const code = err && err.code ? err.code : 'EIO';
    const msg = err && err.message ? err.message : String(err);
    return `${targetPath}: ${msg} (${code})`;
}

function writeBufferToWasm(api, buf) {
    if (!buf || buf.length === 0) {
        return 0;
    }
    const ptr = api.module._malloc(buf.length);
    if (!ptr) {
        throw new Error('WASM out of memory allocating buffer');
    }
    const heapU8 = new Uint8Array(api.module.HEAPU32.buffer);
    heapU8.set(buf, ptr);
    return ptr;
}

function pushBufferAsLuaString(api, L, buf) {
    if (!buf || buf.length === 0) {
        api.lua_pushlstring(L, '', 0);
        return;
    }
    const ptr = writeBufferToWasm(api, buf);
    try {
        api.lua_pushlstring(L, ptr, buf.length);
    } finally {
        api.module._free(ptr);
    }
}

function loadBufferAsLuaChunk(api, L, buf, chunkName) {
    const data = buf || Buffer.alloc(0);
    if (data.length === 0) {
        return api.luaL_loadbuffer(L, '', 0, chunkName);
    }
    const ptr = writeBufferToWasm(api, data);
    try {
        return api.luaL_loadbuffer(L, ptr, data.length, chunkName);
    } finally {
        api.module._free(ptr);
    }
}

function wireLua51HostEnvironment(lua, cFnPointers, cleanupFns) {
    const api = lua.luaApi;
    const rootL = lua.global.address;

    function regGlobalCFn(name, fn) {
        const ptr = api.module.addFunction(fn, 'ii');
        cFnPointers.push(ptr);
        api.lua_pushcfunction(rootL, ptr);
        api.lua_setglobal(rootL, name);
    }

    // Manage host file handles in JS keyed by numeric handle ID
    // Reserve IDs 0, 1, 2 for standard streams (stdin, stdout, stderr)
    let nextHandleId = 3;
    const handles = new Map();

    // Standard handles (reserved IDs 0, 1, 2)
    handles.set(0, { kind: 'std', std: 'stdin', closed: false, binary: false });
    handles.set(1, { kind: 'std', std: 'stdout', closed: false, binary: false });
    handles.set(2, { kind: 'std', std: 'stderr', closed: false, binary: false });

    cleanupFns.push(() => {
        for (const [id, h] of handles.entries()) {
            if (h.kind === 'fd' && !h.closed && typeof h.fd === 'number') {
                try {
                    fs.closeSync(h.fd);
                } catch (_) {
                    // ignore on teardown
                }
                h.closed = true;
            }
            handles.delete(id);
        }
    });

    function parseOpenMode(modeStr) {
        const raw = (modeStr || 'r').trim();
        const binary = raw.includes('b');
        const plus = raw.includes('+');
        const base = raw.replace(/[b+]/g, '');
        if (!['r', 'w', 'a'].includes(base)) {
            return null;
        }
        return { base, binary, plus, raw };
    }

    function readBytesFromFileHandle(h, count) {
        if (h.kind === 'fd') {
            const buf = Buffer.allocUnsafe(count);
            const n = fs.readSync(h.fd, buf, 0, count, h.pos);
            h.pos += n;
            return buf.subarray(0, n);
        }
        if (h.kind === 'buffer') {
            const avail = Math.max(0, h.data.length - h.pos);
            const take = Math.min(avail, count);
            const slice = h.data.subarray(h.pos, h.pos + take);
            h.pos += take;
            return slice;
        }
        if (h.kind === 'std' && h.std === 'stdin') {
            const buf = Buffer.allocUnsafe(count);
            let n = 0;
            try {
                n = fs.readSync(0, buf, 0, count, null);
            } catch (_) {
                n = 0;
            }
            return buf.subarray(0, n);
        }
        return Buffer.alloc(0);
    }

    function readOneByte(h) {
        if (h.kind === 'fd') {
            const b = Buffer.allocUnsafe(1);
            const n = fs.readSync(h.fd, b, 0, 1, h.pos);
            if (n === 0) return -1;
            h.pos += 1;
            return b[0];
        }
        if (h.kind === 'buffer') {
            if (h.pos >= h.data.length) return -1;
            return h.data[h.pos++];
        }
        if (h.kind === 'std' && h.std === 'stdin') {
            const b = Buffer.allocUnsafe(1);
            try {
                const n = fs.readSync(0, b, 0, 1, null);
                return n === 0 ? -1 : b[0];
            } catch (_) {
                return -1;
            }
        }
        return -1;
    }

    function unreadOneByte(h) {
        if ((h.kind === 'fd' || h.kind === 'buffer') && h.pos > 0) {
            h.pos -= 1;
        }
    }

    function normalizeTextNewlines(buf, binary) {
        if (binary || buf.length === 0) {
            return buf;
        }
        const out = [];
        for (let i = 0; i < buf.length; i++) {
            if (buf[i] === 0x0D && i + 1 < buf.length && buf[i + 1] === 0x0A) {
                continue;
            }
            out.push(buf[i]);
        }
        return Buffer.from(out);
    }

    function readAll(h) {
        if (h.kind === 'buffer') {
            const slice = h.data.subarray(h.pos);
            h.pos = h.data.length;
            return normalizeTextNewlines(slice, h.binary);
        }
        if (h.kind === 'fd') {
            const stat = fs.fstatSync(h.fd);
            const remaining = Math.max(0, stat.size - h.pos);
            const chunks = [];
            if (remaining > 0) {
                const buf = Buffer.allocUnsafe(remaining);
                const n = fs.readSync(h.fd, buf, 0, remaining, h.pos);
                h.pos += n;
                chunks.push(buf.subarray(0, n));
            }
            // Read any extra bytes if file grew
            while (true) {
                const extra = Buffer.allocUnsafe(8192);
                const n = fs.readSync(h.fd, extra, 0, extra.length, h.pos);
                if (n === 0) break;
                h.pos += n;
                chunks.push(extra.subarray(0, n));
            }
            return normalizeTextNewlines(Buffer.concat(chunks), h.binary);
        }
        if (h.kind === 'std' && h.std === 'stdin') {
            const chunks = [];
            while (true) {
                const buf = Buffer.allocUnsafe(4096);
                let n = 0;
                try {
                    n = fs.readSync(0, buf, 0, buf.length, null);
                } catch (_) {
                    n = 0;
                }
                if (n === 0) break;
                chunks.push(buf.subarray(0, n));
            }
            return normalizeTextNewlines(Buffer.concat(chunks), h.binary);
        }
        return Buffer.alloc(0);
    }

    function readLine(h) {
        const bytes = [];
        let sawAny = false;
        while (true) {
            const b = readOneByte(h);
            if (b === -1) {
                break;
            }
            sawAny = true;
            if (b === 0x0A) {
                break;
            }
            bytes.push(b);
        }
        if (!sawAny) {
            return null;
        }
        if (!h.binary && bytes.length > 0 && bytes[bytes.length - 1] === 0x0D) {
            bytes.pop();
        }
        return Buffer.from(bytes);
    }

    function readNumber(h) {
        const chars = [];
        let b = readOneByte(h);
        while (b !== -1 && (b === 0x20 || b === 0x09 || b === 0x0A || b === 0x0D || b === 0x0B || b === 0x0C)) {
            b = readOneByte(h);
        }
        if (b === -1) return null;
        while (b !== -1 && !(b === 0x20 || b === 0x09 || b === 0x0A || b === 0x0D || b === 0x0B || b === 0x0C)) {
            chars.push(String.fromCharCode(b));
            b = readOneByte(h);
        }
        if (b !== -1) {
            unreadOneByte(h);
        }
        const token = chars.join('');
        if (!token) return null;
        const num = Number(token);
        if (Number.isNaN(num)) {
            return null;
        }
        return num;
    }

    function readNBytes(h, n) {
        if (n === 0) {
            const peek = readOneByte(h);
            if (peek === -1) return null;
            unreadOneByte(h);
            return Buffer.alloc(0);
        }
        const raw = readBytesFromFileHandle(h, n);
        if (raw.length === 0) return null;
        return normalizeTextNewlines(raw, h.binary);
    }

    // _host_io_open(filename, mode) -> id | nil, err, errno
    regGlobalCFn('__wfs_io_open', (L) => {
        const filename = api.lua_tostring(L, 1);
        const modeStr = api.lua_gettop(L) >= 2 && api.lua_type(L, 2) !== LuaType.Nil
            ? api.lua_tostring(L, 2)
            : 'r';

        const parsed = parseOpenMode(modeStr);
        if (!parsed) {
            api.lua_pushstring(L, `bad argument #2 to 'open' (invalid mode '${modeStr}')`);
            api.lua_error(L);
            return 0;
        }

        const resolved = resolveHostPath(filename);
        let flags;
        if (parsed.base === 'r') flags = parsed.plus ? 'r+' : 'r';
        else if (parsed.base === 'w') flags = parsed.plus ? 'w+' : 'w';
        else flags = parsed.plus ? 'a+' : 'a';

        try {
            const fd = fs.openSync(resolved, flags);
            const stat = fs.fstatSync(fd);
            if (stat.isDirectory()) {
                fs.closeSync(fd);
                api.lua_pushnil(L);
                api.lua_pushstring(L, `${filename}: Is a directory`);
                api.lua_pushinteger(L, 21);
                return 3;
            }
            const id = nextHandleId++;
            const pos = parsed.base === 'a' ? stat.size : 0;
            handles.set(id, {
                kind: 'fd',
                fd,
                pos,
                mode: parsed,
                binary: parsed.binary,
                closed: false,
                path: resolved,
            });
            api.lua_pushinteger(L, id);
            return 1;
        } catch (err) {
            api.lua_pushnil(L);
            api.lua_pushstring(L, formatOsError(filename, err));
            api.lua_pushinteger(L, err && typeof err.errno === 'number' ? err.errno : -1);
            return 3;
        }
    });

    // _host_io_popen(prog, mode) -> id | nil, err
    regGlobalCFn('__wfs_io_popen', (L) => {
        const prog = api.lua_tostring(L, 1);
        const modeStr = api.lua_gettop(L) >= 2 && api.lua_type(L, 2) !== LuaType.Nil
            ? api.lua_tostring(L, 2)
            : 'r';
        const parsed = parseOpenMode(modeStr);
        if (!parsed || (parsed.base !== 'r' && parsed.base !== 'w') || parsed.plus) {
            api.lua_pushstring(L, `bad argument #2 to 'popen' (invalid mode '${modeStr}')`);
            api.lua_error(L);
            return 0;
        }

        if (parsed.base === 'r') {
            const res = spawnSync(prog, {
                shell: true,
                cwd: process.cwd(),
                encoding: null,
                maxBuffer: 64 * 1024 * 1024,
                windowsHide: true,
            });
            if (res.error) {
                api.lua_pushnil(L);
                api.lua_pushstring(L, formatOsError(prog, res.error));
                return 2;
            }
            const id = nextHandleId++;
            handles.set(id, {
                kind: 'buffer',
                data: res.stdout || Buffer.alloc(0),
                pos: 0,
                binary: parsed.binary,
                isPipe: true,
                pipeMode: 'r',
                exitStatus: typeof res.status === 'number' ? res.status : 0,
                closed: false,
            });
            api.lua_pushinteger(L, id);
            return 1;
        } else {
            const id = nextHandleId++;
            handles.set(id, {
                kind: 'pipe_write',
                prog,
                chunks: [],
                binary: parsed.binary,
                isPipe: true,
                pipeMode: 'w',
                closed: false,
            });
            api.lua_pushinteger(L, id);
            return 1;
        }
    });

    // __wfs_io_read(id, ...)
    regGlobalCFn('__wfs_io_read', (L) => {
        const top = api.lua_gettop(L);
        const id = api.lua_tointeger(L, 1);
        const h = handles.get(id);
        if (!h || h.closed) {
            api.lua_pushstring(L, 'attempt to use a closed file');
            api.lua_error(L);
            return 0;
        }
        if (h.kind === 'pipe_write' || (h.kind === 'std' && h.std !== 'stdin')) {
            api.lua_pushnil(L);
            api.lua_pushstring(L, 'Bad file descriptor');
            return 2;
        }

        const nargs = top - 1;
        if (nargs === 0) {
            const line = readLine(h);
            if (line === null) api.lua_pushnil(L);
            else pushBufferAsLuaString(api, L, line);
            return 1;
        }

        let pushed = 0;
        for (let i = 2; i <= top; i++) {
            const t = api.lua_type(L, i);
            let val = null;
            let isNum = false;
            if (t === LuaType.Number) {
                const count = Math.floor(api.lua_tonumber(L, i));
                if (count < 0) {
                    api.lua_pushstring(L, "bad argument to 'read' (invalid format)");
                    api.lua_error(L);
                    return 0;
                }
                val = readNBytes(h, count);
            } else {
                const fmt = api.lua_tostring(L, i);
                if (fmt === '*a' || fmt === '*all' || fmt === 'a') {
                    val = readAll(h);
                } else if (fmt === '*l' || fmt === 'l') {
                    val = readLine(h);
                } else if (fmt === '*n' || fmt === 'n') {
                    isNum = true;
                    val = readNumber(h);
                } else {
                    api.lua_pushstring(L, `bad argument to 'read' (invalid option '${fmt}')`);
                    api.lua_error(L);
                    return 0;
                }
            }
            pushed++;
            if (val === null) {
                api.lua_pushnil(L);
                break;
            } else if (isNum) {
                api.lua_pushnumber(L, val);
            } else {
                pushBufferAsLuaString(api, L, val);
            }
        }
        return pushed;
    });

    // __wfs_io_write(id, ...) -> true | nil, err
    regGlobalCFn('__wfs_io_write', (L) => {
        const top = api.lua_gettop(L);
        const id = api.lua_tointeger(L, 1);
        const h = handles.get(id);
        if (!h || h.closed) {
            api.lua_pushstring(L, 'attempt to use a closed file');
            api.lua_error(L);
            return 0;
        }

        const chunks = [];
        for (let i = 2; i <= top; i++) {
            const t = api.lua_type(L, i);
            if (t !== LuaType.String && t !== LuaType.Number) {
                api.lua_pushstring(L, `bad argument #${i - 1} to 'write' (string expected)`);
                api.lua_error(L);
                return 0;
            }
            const s = api.lua_tostring(L, i);
            chunks.push(Buffer.from(s, 'utf8'));
        }
        const data = Buffer.concat(chunks);

        try {
            if (h.kind === 'std') {
                if (h.std === 'stdout') {
                    process.stdout.write(data);
                } else if (h.std === 'stderr') {
                    process.stderr.write(data);
                } else {
                    api.lua_pushnil(L);
                    api.lua_pushstring(L, 'Bad file descriptor');
                    return 2;
                }
                api.lua_pushboolean(L, 1);
                return 1;
            }
            if (h.kind === 'pipe_write') {
                h.chunks.push(data);
                api.lua_pushboolean(L, 1);
                return 1;
            }
            if (h.kind === 'fd') {
                let offset = 0;
                const writePos = h.mode && h.mode.base === 'a' ? fs.fstatSync(h.fd).size : h.pos;
                let curPos = writePos;
                while (offset < data.length) {
                    const written = fs.writeSync(h.fd, data, offset, data.length - offset, curPos);
                    offset += written;
                    curPos += written;
                }
                h.pos = curPos;
                api.lua_pushboolean(L, 1);
                return 1;
            }
            api.lua_pushnil(L);
            api.lua_pushstring(L, 'Bad file descriptor');
            return 2;
        } catch (err) {
            api.lua_pushnil(L);
            api.lua_pushstring(L, err && err.message ? err.message : String(err));
            return 2;
        }
    });

    // __wfs_io_seek(id, whence, offset) -> pos | nil, err
    regGlobalCFn('__wfs_io_seek', (L) => {
        const top = api.lua_gettop(L);
        const id = api.lua_tointeger(L, 1);
        const h = handles.get(id);
        if (!h || h.closed) {
            api.lua_pushstring(L, 'attempt to use a closed file');
            api.lua_error(L);
            return 0;
        }
        const whence = top >= 2 && api.lua_type(L, 2) !== LuaType.Nil ? api.lua_tostring(L, 2) : 'cur';
        const offset = top >= 3 && api.lua_type(L, 3) !== LuaType.Nil ? Math.trunc(api.lua_tonumber(L, 3)) : 0;

        if (h.kind === 'fd') {
            const stat = fs.fstatSync(h.fd);
            let nextPos = h.pos;
            if (whence === 'set') nextPos = offset;
            else if (whence === 'cur') nextPos = h.pos + offset;
            else if (whence === 'end') nextPos = stat.size + offset;
            else {
                api.lua_pushstring(L, `bad argument #1 to 'seek' (invalid option '${whence}')`);
                api.lua_error(L);
                return 0;
            }
            if (nextPos < 0) {
                api.lua_pushnil(L);
                api.lua_pushstring(L, 'Invalid argument');
                return 2;
            }
            h.pos = nextPos;
            api.lua_pushnumber(L, h.pos);
            return 1;
        }
        if (h.kind === 'buffer') {
            let nextPos = h.pos;
            if (whence === 'set') nextPos = offset;
            else if (whence === 'cur') nextPos = h.pos + offset;
            else if (whence === 'end') nextPos = h.data.length + offset;
            if (nextPos < 0) {
                api.lua_pushnil(L);
                api.lua_pushstring(L, 'Invalid argument');
                return 2;
            }
            h.pos = nextPos;
            api.lua_pushnumber(L, h.pos);
            return 1;
        }
        api.lua_pushnil(L);
        api.lua_pushstring(L, 'Illegal seek');
        return 2;
    });

    // __wfs_io_close(id) -> true | nil, err
    regGlobalCFn('__wfs_io_close', (L) => {
        const id = api.lua_tointeger(L, 1);
        const h = handles.get(id);
        if (!h || h.closed) {
            api.lua_pushstring(L, 'attempt to use a closed file');
            api.lua_error(L);
            return 0;
        }
        if (h.kind === 'std') {
            api.lua_pushnil(L);
            api.lua_pushstring(L, 'cannot close standard file');
            return 2;
        }
        h.closed = true;
        handles.delete(id);
        if (h.kind === 'fd') {
            try {
                fs.closeSync(h.fd);
            } catch (err) {
                api.lua_pushnil(L);
                api.lua_pushstring(L, err && err.message ? err.message : String(err));
                return 2;
            }
            api.lua_pushboolean(L, 1);
            return 1;
        }
        if (h.kind === 'pipe_write') {
            const res = spawnSync(h.prog, {
                shell: true,
                cwd: process.cwd(),
                input: Buffer.concat(h.chunks),
                stdio: ['pipe', 'inherit', 'inherit'],
                windowsHide: true,
            });
            const status = typeof res.status === 'number' ? res.status : (res.error ? 1 : 0);
            if (status === 0) {
                api.lua_pushboolean(L, 1);
                api.lua_pushstring(L, 'exit');
                api.lua_pushinteger(L, 0);
                return 3;
            }
            api.lua_pushnil(L);
            api.lua_pushstring(L, 'exit');
            api.lua_pushinteger(L, status);
            return 3;
        }
        if (h.isPipe) {
            if (h.exitStatus === 0) {
                api.lua_pushboolean(L, 1);
                api.lua_pushstring(L, 'exit');
                api.lua_pushinteger(L, 0);
                return 3;
            }
            api.lua_pushnil(L);
            api.lua_pushstring(L, 'exit');
            api.lua_pushinteger(L, h.exitStatus);
            return 3;
        }
        api.lua_pushboolean(L, 1);
        return 1;
    });

    regGlobalCFn('__wfs_io_is_closed', (L) => {
        const id = api.lua_tointeger(L, 1);
        const h = handles.get(id);
        api.lua_pushboolean(L, (!h || h.closed) ? 1 : 0);
        return 1;
    });

    // _G.loadfile(filename) -> fn | nil, err
    regGlobalCFn('loadfile', (L) => {
        const top = api.lua_gettop(L);
        let data;
        let chunkName;
        if (top === 0 || api.lua_type(L, 1) === LuaType.Nil) {
            try {
                data = fs.readFileSync(0);
            } catch (err) {
                api.lua_pushnil(L);
                api.lua_pushstring(L, `cannot open stdin: ${err.message}`);
                return 2;
            }
            chunkName = '=stdin';
        } else {
            if (api.lua_type(L, 1) !== LuaType.String && api.lua_type(L, 1) !== LuaType.Number) {
                api.lua_pushstring(L, "bad argument #1 to 'loadfile' (string expected)");
                api.lua_error(L);
                return 0;
            }
            const filename = api.lua_tostring(L, 1);
            const resolved = resolveHostPath(filename);
            try {
                data = fs.readFileSync(resolved);
            } catch (err) {
                api.lua_pushnil(L);
                api.lua_pushstring(L, `cannot open ${filename}: ${err.message}`);
                return 2;
            }
            chunkName = `@${filename}`;
        }

        const rc = loadBufferAsLuaChunk(api, L, data, chunkName);
        if (rc === LuaReturn.Ok) {
            return 1;
        }
        // Error message is already pushed on stack by luaL_loadbuffer
        api.lua_pushnil(L);
        api.lua_insert(L, -2);
        return 2;
    });

    // _G.dofile(filename)
    regGlobalCFn('dofile', (L) => {
        const top = api.lua_gettop(L);
        api.lua_getglobal(L, 'loadfile');
        if (top >= 1) {
            api.lua_pushvalue(L, 1);
            api.lua_call(L, 1, 2);
        } else {
            api.lua_call(L, 0, 2);
        }
        if (api.lua_type(L, -2) === LuaType.Nil) {
            // top has [..., nil, err] -> leave err and throw
            api.lua_error(L);
            return 0;
        }
        api.lua_pop(L, 1); // pop nil second return -> chunk is on top
        api.lua_call(L, 0, LUA_MULTRET);
        return api.lua_gettop(L) - top;
    });

    // os.exit / os.getenv / os.execute / os.remove / os.rename
    regGlobalCFn('__wfs_os_exit', (L) => {
        let exitCode = 0;
        if (api.lua_gettop(L) >= 1) {
            const t = api.lua_type(L, 1);
            if (t === LuaType.Boolean) {
                exitCode = api.lua_toboolean(L, 1) ? 0 : 1;
            } else if (t === LuaType.Number) {
                exitCode = Math.trunc(api.lua_tonumber(L, 1));
            }
        }
        for (const fn of cleanupFns) {
            try { fn(); } catch (_) {}
        }
        try {
            lua.global.close();
        } catch (_) {}
        process.exit(exitCode);
        return 0;
    });

    regGlobalCFn('__wfs_os_getenv', (L) => {
        const name = api.lua_tostring(L, 1);
        const val = Object.prototype.hasOwnProperty.call(process.env, name) ? process.env[name] : undefined;
        if (val === undefined) {
            api.lua_pushnil(L);
        } else {
            api.lua_pushstring(L, String(val));
        }
        return 1;
    });

    regGlobalCFn('__wfs_os_execute', (L) => {
        if (api.lua_gettop(L) === 0 || api.lua_type(L, 1) === LuaType.Nil) {
            api.lua_pushinteger(L, 1);
            return 1;
        }
        const cmd = api.lua_tostring(L, 1);
        const res = spawnSync(cmd, {
            shell: true,
            cwd: process.cwd(),
            stdio: 'inherit',
            windowsHide: true,
        });
        api.lua_pushinteger(L, typeof res.status === 'number' ? res.status : (res.error ? 1 : 0));
        return 1;
    });

    regGlobalCFn('__wfs_os_remove', (L) => {
        const target = api.lua_tostring(L, 1);
        try {
            const resolved = resolveHostPath(target);
            const stat = fs.lstatSync(resolved);
            if (stat.isDirectory()) {
                fs.rmdirSync(resolved);
            } else {
                fs.unlinkSync(resolved);
            }
            api.lua_pushboolean(L, 1);
            return 1;
        } catch (err) {
            api.lua_pushnil(L);
            api.lua_pushstring(L, formatOsError(target, err));
            api.lua_pushinteger(L, err && typeof err.errno === 'number' ? err.errno : -1);
            return 3;
        }
    });

    regGlobalCFn('__wfs_os_rename', (L) => {
        const oldName = api.lua_tostring(L, 1);
        const newName = api.lua_tostring(L, 2);
        try {
            fs.renameSync(resolveHostPath(oldName), resolveHostPath(newName));
            api.lua_pushboolean(L, 1);
            return 1;
        } catch (err) {
            api.lua_pushnil(L);
            api.lua_pushstring(L, formatOsError(oldName, err));
            api.lua_pushinteger(L, err && typeof err.errno === 'number' ? err.errno : -1);
            return 3;
        }
    });

    // Wire Lua-side io, os, print, and package.loaders[2] using the host C primitives
    const bootstrapLua = String.raw`
do
    local openHost = __wfs_io_open
    local popenHost = __wfs_io_popen
    local readHost = __wfs_io_read
    local writeHost = __wfs_io_write
    local seekHost = __wfs_io_seek
    local closeHost = __wfs_io_close
    local isClosedHost = __wfs_io_is_closed
    local osExitHost = __wfs_os_exit
    local osGetenvHost = __wfs_os_getenv
    local osExecuteHost = __wfs_os_execute
    local osRemoveHost = __wfs_os_remove
    local osRenameHost = __wfs_os_rename

    __wfs_io_open = nil
    __wfs_io_popen = nil
    __wfs_io_read = nil
    __wfs_io_write = nil
    __wfs_io_seek = nil
    __wfs_io_close = nil
    __wfs_io_is_closed = nil
    __wfs_os_exit = nil
    __wfs_os_getenv = nil
    __wfs_os_execute = nil
    __wfs_os_remove = nil
    __wfs_os_rename = nil

    local FileMT = {}
    FileMT.__index = FileMT

    local function checkHandle(f, fnName)
        if type(f) ~= "table" or getmetatable(f) ~= FileMT then
            error("bad argument #1 to '" .. fnName .. "' (FILE* expected)", 3)
        end
        if isClosedHost(f._id) then
            error("attempt to use a closed file", 3)
        end
        return f._id
    end

    function FileMT:read(...)
        local id = checkHandle(self, "read")
        return readHost(id, ...)
    end

    function FileMT:write(...)
        local id = checkHandle(self, "write")
        local ok, err = writeHost(id, ...)
        if ok then
            return self
        end
        return nil, err
    end

    function FileMT:flush()
        checkHandle(self, "flush")
        return true
    end

    function FileMT:setvbuf()
        checkHandle(self, "setvbuf")
        return true
    end

    function FileMT:seek(whence, offset)
        local id = checkHandle(self, "seek")
        return seekHost(id, whence, offset)
    end

    function FileMT:lines()
        local id = checkHandle(self, "lines")
        return function()
            if isClosedHost(id) then
                error("file is already closed", 2)
            end
            return readHost(id, "*l")
        end
    end

    function FileMT:close()
        if type(self) ~= "table" or getmetatable(self) ~= FileMT then
            error("bad argument #1 to 'close' (FILE* expected)", 2)
        end
        if isClosedHost(self._id) then
            error("attempt to use a closed file", 2)
        end
        return closeHost(self._id)
    end

    function FileMT:__tostring()
        if isClosedHost(self._id) then
            return "file (closed)"
        end
        return "file (" .. tostring(self._id) .. ")"
    end

    local function wrapHandle(id)
        return setmetatable({ _id = id }, FileMT)
    end

    local stdinHandle = wrapHandle(0)
    local stdoutHandle = wrapHandle(1)
    local stderrHandle = wrapHandle(2)
    local defaultIn = stdinHandle
    local defaultOut = stdoutHandle

    io.stdin = stdinHandle
    io.stdout = stdoutHandle
    io.stderr = stderrHandle

    function io.open(filename, mode)
        local id, err, errno = openHost(filename, mode)
        if not id then
            return nil, err, errno
        end
        return wrapHandle(id)
    end

    function io.popen(prog, mode)
        local id, err = popenHost(prog, mode)
        if not id then
            return nil, err
        end
        return wrapHandle(id)
    end

    function io.input(file)
        if file == nil then
            return defaultIn
        elseif type(file) == "string" then
            local f, err = io.open(file, "r")
            if not f then error(err, 2) end
            defaultIn = f
            return defaultIn
        elseif type(file) == "table" and getmetatable(file) == FileMT then
            defaultIn = file
            return defaultIn
        else
            error("bad argument #1 to 'input' (FILE* or string expected)", 2)
        end
    end

    function io.output(file)
        if file == nil then
            return defaultOut
        elseif type(file) == "string" then
            local f, err = io.open(file, "w")
            if not f then error(err, 2) end
            defaultOut = f
            return defaultOut
        elseif type(file) == "table" and getmetatable(file) == FileMT then
            defaultOut = file
            return defaultOut
        else
            error("bad argument #1 to 'output' (FILE* or string expected)", 2)
        end
    end

    function io.read(...)
        return defaultIn:read(...)
    end

    function io.write(...)
        return defaultOut:write(...)
    end

    function io.flush()
        return defaultOut:flush()
    end

    function io.close(file)
        if file == nil then
            return defaultOut:close()
        end
        return file:close()
    end

    function io.type(obj)
        if type(obj) ~= "table" or getmetatable(obj) ~= FileMT then
            return nil
        end
        if isClosedHost(obj._id) then
            return "closed file"
        end
        return "file"
    end

    function io.lines(filename)
        if filename == nil then
            return defaultIn:lines()
        end
        local f, err = io.open(filename, "r")
        if not f then
            error(err, 2)
        end
        return function()
            local line = f:read("*l")
            if line == nil then
                if not isClosedHost(f._id) then
                    f:close()
                end
                return nil
            end
            return line
        end
    end

    function print(...)
        local n = select("#", ...)
        local parts = {}
        for i = 1, n do
            parts[i] = tostring(select(i, ...))
        end
        defaultOut:write(table.concat(parts, "\t") .. "\n")
    end

    os.exit = osExitHost
    os.getenv = osGetenvHost
    os.execute = osExecuteHost
    os.remove = osRemoveHost
    os.rename = osRenameHost

    if package and type(package.loaders) == "table" then
        package.path = "./?.lua;./?/init.lua;?.lua;?/init.lua"
        package.loaders[2] = function(name)
            local modPath = tostring(name):gsub("%.", "/")
            local errs = {}
            for template in (package.path .. ";"):gmatch("([^;]*);") do
                if template ~= "" then
                    local filename = template:gsub("%?", modPath)
                    local f = io.open(filename, "r")
                    if f then
                        f:close()
                        local chunk, loadErr = loadfile(filename)
                        if chunk then
                            return chunk
                        end
                        error(string.format("error loading module '%s' from file '%s':\n\t%s", name, filename, tostring(loadErr)), 2)
                    else
                        errs[#errs + 1] = "\n\tno file '" .. filename .. "'"
                    end
                end
            end
            return table.concat(errs)
        end
    end
end
`;
    lua.doStringSync(bootstrapLua);
}

function setLuaArgTable(lua, exeName, scriptName, scriptArgs) {
    const api = lua.luaApi;
    const L = lua.global.address;
    const top = api.lua_gettop(L);
    try {
        api.lua_createtable(L, scriptArgs.length, 2);
        api.lua_pushinteger(L, -1);
        api.lua_pushstring(L, exeName);
        api.lua_settable(L, -3);

        api.lua_pushinteger(L, 0);
        api.lua_pushstring(L, scriptName);
        api.lua_settable(L, -3);

        for (let i = 0; i < scriptArgs.length; i++) {
            api.lua_pushinteger(L, i + 1);
            api.lua_pushstring(L, String(scriptArgs[i]));
            api.lua_settable(L, -3);
        }
        api.lua_setglobal(L, 'arg');
    } finally {
        api.lua_settop(L, top);
    }
}

function runLuaChunkWithTraceback(lua, chunkFnPush) {
    const api = lua.luaApi;
    const L = lua.global.address;
    const top = api.lua_gettop(L);

    try {
        // Push debug.traceback as error handler
        api.lua_getglobal(L, 'debug');
        api.lua_getfield(L, -1, 'traceback');
        api.lua_remove(L, -2); // remove debug table, traceback is at top + 1
        const errFuncIdx = api.lua_gettop(L);

        const loadRc = chunkFnPush(L);
        if (loadRc !== LuaReturn.Ok) {
            const errMsg = api.lua_tostring(L, -1);
            throw new Error(errMsg || `Lua load error (${loadRc})`);
        }

        const callRc = api.lua_pcall(L, 0, 0, errFuncIdx);
        if (callRc !== LuaReturn.Ok) {
            const errMsg = api.lua_tostring(L, -1);
            throw new Error(errMsg || `Lua runtime error (${callRc})`);
        }
    } finally {
        api.lua_settop(L, top);
    }
}

function parseCliArgs(argv) {
    const opts = {
        showVersion: false,
        checkSyntax: false,
        evals: [],
        files: [],
        script: null,
        scriptArgs: [],
    };

    let stopOptions = false;
    for (let i = 0; i < argv.length; i++) {
        const arg = argv[i];
        if (!stopOptions && !opts.script) {
            if (arg === '--') {
                stopOptions = true;
                continue;
            }
            if (arg === '-v' || arg === '--version') {
                opts.showVersion = true;
                continue;
            }
            if (arg === '--check-syntax' || arg === '--check') {
                opts.checkSyntax = true;
                continue;
            }
            if (arg === '-e') {
                if (i + 1 >= argv.length) {
                    throw new Error("Option '-e' requires a Lua code argument");
                }
                opts.evals.push(argv[++i]);
                continue;
            }
            if (arg.startsWith('-e') && arg.length > 2) {
                opts.evals.push(arg.slice(2));
                continue;
            }
            if (arg.startsWith('-') && arg !== '-') {
                throw new Error(`Unknown option: ${arg}`);
            }
        }

        if (opts.checkSyntax) {
            opts.files.push(arg);
        } else if (!opts.script) {
            opts.script = arg;
        } else {
            opts.scriptArgs.push(arg);
        }
    }

    return opts;
}

async function main() {
    let opts;
    try {
        opts = parseCliArgs(process.argv.slice(2));
    } catch (err) {
        process.stderr.write(`ERROR: ${err.message}\n`);
        process.exit(2);
    }

    const lua = await Lua.create();
    const cFnPointers = [];
    const cleanupFns = [];

    try {
        wireLua51HostEnvironment(lua, cFnPointers, cleanupFns);

        if (opts.showVersion) {
            const ver = lua.doStringSync('return _VERSION') || 'Lua 5.1';
            process.stdout.write(`${ver}.5  Copyright (C) 1994-2012 Lua.org, PUC-Rio (wasmoon-lua5.1)\n`);
            if (!opts.checkSyntax && opts.evals.length === 0 && !opts.script) {
                return 0;
            }
        }

        if (opts.checkSyntax) {
            if (opts.files.length === 0) {
                process.stderr.write('ERROR: --check-syntax requires at least one file path.\n');
                return 2;
            }
            const api = lua.luaApi;
            const L = lua.global.address;
            let failedCount = 0;

            for (let idx = 0; idx < opts.files.length; idx++) {
                const filePath = opts.files[idx];
                const resolved = resolveHostPath(filePath);
                let rawBytes;
                try {
                    rawBytes = fs.readFileSync(resolved);
                } catch (err) {
                    process.stderr.write(`${filePath}: ${err.message}\n`);
                    failedCount++;
                    continue;
                }

                if (hasUtf8Bom(rawBytes)) {
                    process.stderr.write(`${filePath}: UTF-8 BOM detected (Lua 5.1 rejects BOMs)\n`);
                    failedCount++;
                    continue;
                }

                const memPath = `/__check/${idx}_${path.basename(resolved)}`;
                const top = api.lua_gettop(L);
                try {
                    lua.mountFile(memPath, rawBytes);
                    const rc = api.luaL_loadfile(L, memPath);
                    if (rc !== LuaReturn.Ok) {
                        const rawErr = api.lua_tostring(L, -1) || `Syntax check failed (${rc})`;
                        const cleanErr = rawErr.replace(memPath, filePath);
                        process.stderr.write(`${cleanErr}\n`);
                        failedCount++;
                    }
                } finally {
                    api.lua_settop(L, top);
                    try {
                        lua.unmountFile(memPath);
                    } catch (_) {}
                }
            }

            return failedCount > 0 ? 1 : 0;
        }

        if (opts.evals.length === 0 && !opts.script) {
            process.stderr.write('Usage: run_lua.js [-v|--version] [-e "<code>"] [--check-syntax <files...>] [<script.lua> [args...]]\n');
            return 2;
        }

        const scriptName = opts.script ? opts.script : '-e';
        setLuaArgTable(lua, process.execPath, scriptName, opts.scriptArgs);

        for (const code of opts.evals) {
            runLuaChunkWithTraceback(lua, (L) => {
                const buf = Buffer.from(code, 'utf8');
                return loadBufferAsLuaChunk(lua.luaApi, L, buf, '=(command line)');
            });
        }

        if (opts.script) {
            const resolvedScript = resolveHostPath(opts.script);
            let scriptBytes;
            try {
                scriptBytes = fs.readFileSync(resolvedScript);
            } catch (err) {
                process.stderr.write(`cannot open ${opts.script}: ${err.message}\n`);
                return 1;
            }
            if (hasUtf8Bom(scriptBytes)) {
                process.stderr.write(`${opts.script}: UTF-8 BOM detected (Lua 5.1 rejects BOMs)\n`);
                return 1;
            }
            runLuaChunkWithTraceback(lua, (L) => {
                return loadBufferAsLuaChunk(lua.luaApi, L, scriptBytes, `@${opts.script}`);
            });
        }

        return 0;
    } finally {
        for (const fn of cleanupFns) {
            try { fn(); } catch (_) {}
        }
        for (const ptr of cFnPointers) {
            try { lua.luaApi.module.removeFunction(ptr); } catch (_) {}
        }
        try {
            lua.global.close();
        } catch (_) {}
    }
}

main()
    .then((code) => {
        process.exit(typeof code === 'number' ? code : 0);
    })
    .catch((err) => {
        const msg = err && err.message ? err.message : String(err);
        process.stderr.write(`${msg}\n`);
        process.exit(1);
    });
