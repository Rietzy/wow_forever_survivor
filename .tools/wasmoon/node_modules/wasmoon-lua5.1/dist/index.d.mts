//#region src/utils/map-transform.d.ts
export declare enum DictType {
  Array = 0,
  Object = 1,
  Map = 2
}
export declare interface MapTransformOptions {
  refs?: Map<any, any>;
  dictType?: DictType;
}
export declare const mapTransform: (map: Map<any, any>, options?: MapTransformOptions) => Record<string, any> | any[] | Map<any, any>;
//#endregion
//#region src/definitions.d.ts
export declare const PointerSize = 4;
export declare const LUA_MULTRET = -1;
export declare const LUA_REGISTRYINDEX = -10000;
export declare const LUA_ENVIRONINDEX = -10001;
export declare const LUA_GLOBALSINDEX = -10002;
export declare const LUA_IDSIZE = 60;
export declare enum LuaReturn {
  Ok = 0,
  Yield = 1,
  ErrorRun = 2,
  ErrorSyntax = 3,
  ErrorMem = 4,
  ErrorErr = 5,
  ErrorFile = 6
}
export declare enum LuaType {
  None = -1,
  Nil = 0,
  Boolean = 1,
  LightUserdata = 2,
  Number = 3,
  String = 4,
  Table = 5,
  Function = 6,
  Userdata = 7,
  Thread = 8
}
export declare enum LuaEventCodes {
  Call = 0,
  Ret = 1,
  Line = 2,
  Count = 3,
  TailCall = 4
}
export declare enum LuaEventMasks {
  Call = 1,
  Ret = 2,
  Line = 4,
  Count = 8
}
export declare enum LuaLibraries {
  Base = "_G",
  Coroutine = "coroutine",
  Table = "table",
  IO = "io",
  OS = "os",
  String = "string",
  UTF8 = "utf8",
  Math = "math",
  Debug = "debug",
  Package = "package"
}
export declare class LuaTimeoutError extends Error {}
//#endregion
//#region src/types.d.ts
export type EnvironmentVariables = Record<string, string | undefined>;
export type CType = 'number' | 'string' | 'array' | 'boolean';
export type CValue = number | string | any[] | boolean;
export interface LuaEmscriptenModule {
  HEAPU32: Uint32Array;
  ENV: EnvironmentVariables;
  FS: {
    mkdir(path: string, mode?: number): void;
    writeFile(path: string, data: string | ArrayBufferView): void;
    readFile(path: string, options?: {
      encoding?: 'binary';
    }): Uint8Array;
    readFile(path: string, options: {
      encoding: 'utf8';
    }): string;
    readdir(path: string): string[];
    unlink(path: string): void;
  };
  ccall(name: string, result: CType | null, types: CType[], args: CValue[]): any;
  addFunction(callback: (...args: any[]) => any, signature?: string): number;
  removeFunction(pointer: number): void;
  getValue(pointer: number, type: string): number;
  setValue(pointer: number, value: number, type: string): void;
  stringToNewUTF8(value: string): number;
  lengthBytesUTF8(value: string): number;
  stringToUTF8(value: string, pointer: number, size: number): void;
  UTF8ToString(pointer: number, size?: number): string;
  _malloc(size: number): number;
  _realloc(pointer: number, size: number): number;
  _free(pointer: number): void;
}
export interface ReferenceMetadata {
  index: number;
  refCount: number;
}
export type LuaState = number;
export interface LuaCreateOptions {
  customWasmUri?: string;
  environmentVariables?: EnvironmentVariables;
  openStandardLibs?: boolean | undefined;
  traceAllocations?: boolean;
}
export interface LuaResumeResult {
  result: LuaReturn;
  resultCount: number;
}
export interface LuaThreadRunOptions {
  timeout?: number;
}
export interface LuaContext {
  [key: string]: any;
}
export interface PushValueOptions {
  refs?: Map<any, number>;
  metatable?: Record<string, any>;
}
export interface GetValueOptions {
  refs?: Map<number, any>;
  type?: LuaType;
  dictType?: DictType;
}
export interface LuaMemoryStats {
  memoryUsed: number;
  memoryMax?: number;
}
//#endregion
//#region src/js-type-bind.d.ts
declare type CheckTypeFunction = (value: any) => boolean;
declare interface PushParams {
  options?: PushValueOptions;
  thread: LuaThread;
  target: any;
  type?: JsType;
}
export declare class JsType {
  static create(name: string, is: CheckTypeFunction): JsType;
  static decorate(target: any): JsType;
  match: CheckTypeFunction | undefined;
  _priority: number;
  _push?: (params: PushParams) => void;
  value?: any;
  _name: string | null;
  _gc?: number;
  _call?: number;
  _metatable?: number | string;
  _tostring?: number | string | ((...args: any[]) => any);
  _add?: number | ((...args: any[]) => any);
  _sub?: number | ((...args: any[]) => any);
  _mul?: number | ((...args: any[]) => any);
  _div?: number | ((...args: any[]) => any);
  _mod?: number | ((...args: any[]) => any);
  _pow?: number | ((...args: any[]) => any);
  _unm?: number | ((...args: any[]) => any);
  _concat?: number | ((...args: any[]) => any);
  _len?: number | ((...args: any[]) => any);
  _eq?: number | ((...args: any[]) => any);
  _lt?: number | ((...args: any[]) => any);
  _le?: number | ((...args: any[]) => any);
  _index?: number | Record<any, any> | ((...args: any[]) => any);
  _newindex?: number | Record<any, any> | ((...args: any[]) => any);
  [key: string]: any;
  constructor(name?: string, is?: CheckTypeFunction);
  _pushMetaTable(thread: LuaThread): void;
  bind(thread: LuaThread): void;
  push(pushMethod: (params: PushParams) => void): JsType;
  priority(priority: number): JsType;
  name(name: string): JsType;
  gc(funcPointer: number): JsType;
  call(funcPointer: number): JsType;
  metatable(value: number | string): JsType;
  tostring(value: number | string | ((...args: any[]) => any)): JsType;
  index(funcPointer: number | Record<any, any> | ((...args: any[]) => any)): JsType;
  newindex(funcPointer: number | Record<any, any>): JsType;
  operation(op: string, func: number | ((...args: any[]) => any)): JsType;
}
//#endregion
//#region src/table.d.ts
export declare class LuaTable {
  private thread;
  private ref;
  private pointer;
  private alive;
  [key: string]: any;
  [key: symbol]: any;
  constructor(thread: LuaThread, ref: number, pointer: number);
  $get(key: any): any;
  $set(key: any, value: any): boolean;
  $istable(): true;
  $getRef(): number;
  $detach(dictType?: DictType.Map): Map<any, any>;
  $detach(dictType: DictType.Object): Record<string, any>;
  $detach(dictType: DictType.Array): any[];
  $detach(dictType: DictType): Map<any, any> | Record<string, any> | any[];
  $isAlive(): boolean;
  $destroy(): void;
  toString(): string;
  private getTableValue;
  private setTableValue;
  private detachTable;
}
//#endregion
//#region src/multireturn.d.ts
declare class MultiReturn extends Array {}
//#endregion
//#region src/api.d.ts
declare class LuaApi {
  static initialize(customWasmFileLocation?: string, environmentVariables?: EnvironmentVariables): Promise<LuaApi>;
  module: LuaEmscriptenModule;
  luaL_error: (L: LuaState, fmt: string) => void;
  luaL_argerror: (L: LuaState, arg: number, extramsg: string | null) => number;
  luaL_typerror: (L: LuaState, arg: number, tname: string | null) => number;
  luaL_addlstring: (B: number | null, s: string | null, l: number) => void;
  luaL_addstring: (B: number | null, s: string | null) => void;
  luaL_addvalue: (B: number | null) => void;
  luaL_checkany: (L: LuaState, arg: number) => void;
  luaL_checkinteger: (L: LuaState, arg: number) => number;
  luaL_checklstring: (L: LuaState, arg: number, l: number | null) => string;
  luaL_checknumber: (L: LuaState, arg: number) => number;
  luaL_checkstack: (L: LuaState, sz: number, msg: string | null) => void;
  luaL_checktype: (L: LuaState, arg: number, t: number) => void;
  luaL_checkudata: (L: LuaState, ud: number, tname: string | null) => number;
  luaL_loadbuffer: (L: LuaState, buff: string | number | null, sz: number, name: string | number | null) => LuaReturn;
  luaL_loadfile: (L: LuaState, filename: string | null) => LuaReturn;
  luaL_loadfilex: (L: LuaState, filename: string | null, mode: string | null) => LuaReturn;
  luaL_loadstring: (L: LuaState, s: string | null) => LuaReturn;
  luaL_buffinit: (L: LuaState, B: number | null) => void;
  luaL_callmeta: (L: LuaState, obj: number, e: string | null) => number;
  luaL_getmetafield: (L: LuaState, obj: number, e: string | null) => LuaType;
  luaL_gsub: (L: LuaState, s: string | null, p: string | null, r: string | null) => string;
  luaL_newmetatable: (L: LuaState, tname: string | null) => number;
  luaL_newstate: () => LuaState;
  luaL_openlibs: (L: LuaState) => void;
  luaL_optinteger: (L: LuaState, arg: number, def: number) => number;
  luaL_optlstring: (L: LuaState, arg: number, def: string | null, l: number | null) => string;
  luaL_optnumber: (L: LuaState, arg: number, def: number) => number;
  luaL_prepbuffer: (B: number | null, sz: number) => string;
  luaL_pushresult: (B: number | null) => void;
  luaL_pushresultsize: (B: number | null, sz: number) => void;
  luaL_register: (L: LuaState, libname: string | null, l: unknown[]) => void;
  luaL_ref: (L: LuaState, t: number) => number;
  luaL_unref: (L: LuaState, t: number, ref: number) => void;
  luaL_where: (L: LuaState, lvl: number) => void;
  lua_atpanic: (L: LuaState, panicf: number) => number;
  lua_call: (L: LuaState, nargs: number, nresults: number) => void;
  lua_checkstack: (L: LuaState, n: number) => number;
  lua_close: (L: LuaState) => void;
  lua_concat: (L: LuaState, n: number) => void;
  lua_createtable: (L: LuaState, narr: number, nrec: number) => void;
  lua_dump: (L: LuaState, writer: number | null, data: number | null, strip: number) => number;
  lua_equal: (L: LuaState, idx1: number, idx2: number) => number;
  lua_error: (L: LuaState) => number;
  lua_gc: (L: LuaState, what: number, data: number) => number;
  lua_getallocf: (L: LuaState, ud: number | null) => number;
  lua_getfenv: (L: LuaState, idx: number) => void;
  lua_getfield: (L: LuaState, idx: number, k: string | null) => void;
  lua_gethook: (L: LuaState) => number;
  lua_gethookcount: (L: LuaState) => number;
  lua_gethookmask: (L: LuaState) => number;
  lua_getinfo: (L: LuaState, what: string | null, ar: number | null) => number;
  lua_getlocal: (L: LuaState, ar: number | null, n: number) => string;
  lua_getmetatable: (L: LuaState, objindex: number) => number;
  lua_getstack: (L: LuaState, level: number, ar: number | null) => number;
  lua_gettable: (L: LuaState, idx: number) => LuaType;
  lua_gettop: (L: LuaState) => number;
  lua_getupvalue: (L: LuaState, funcindex: number, n: number) => string;
  lua_insert: (L: LuaState, idx: number) => void;
  lua_lessthan: (L: LuaState, idx1: number, idx2: number) => number;
  lua_load: (L: LuaState, reader: number | null, data: number | null, chunkname: string | null, mode: string | null) => number;
  lua_newstate: (f: number | null, ud: number | null) => LuaState;
  lua_newthread: (L: LuaState) => LuaState;
  lua_newuserdata: (L: LuaState, sz: number) => number;
  lua_next: (L: LuaState, idx: number) => number;
  lua_objlen: (L: LuaState, idx: number) => number;
  lua_pcall: (L: LuaState, nargs: number, nresults: number, errfunc: number) => number;
  lua_iscfunction: (L: LuaState, idx: number) => number;
  lua_isnumber: (L: LuaState, idx: number) => number;
  lua_isstring: (L: LuaState, idx: number) => number;
  lua_isuserdata: (L: LuaState, idx: number) => number;
  lua_pushboolean: (L: LuaState, b: number) => void;
  lua_pushcclosure: (L: LuaState, fn: number, n: number) => void;
  lua_pushcfunction: (L: LuaState, f: number) => void;
  lua_pushfstring: (L: LuaState, fmt: string | null, ...args: any[]) => string;
  lua_pushinteger: (L: LuaState, n: number) => void;
  lua_pushlightuserdata: (L: LuaState, p: number) => void;
  lua_pushlstring: (L: LuaState, s: string | null, l: number) => void;
  lua_pushnil: (L: LuaState) => void;
  lua_pushnumber: (L: LuaState, n: number) => void;
  lua_pushstring: (L: LuaState, s: string | null) => void;
  lua_pushthread: (L: LuaState) => number;
  lua_pushvalue: (L: LuaState, idx: number) => void;
  lua_pushvfstring: (L: LuaState, fmt: string | null, argp: number | null) => string;
  lua_toboolean: (L: LuaState, idx: number) => number;
  lua_tocfunction: (L: LuaState, idx: number) => number;
  lua_tointeger: (L: LuaState, idx: number) => number;
  lua_tolstring: (L: LuaState, idx: number, len: number | null) => string;
  lua_tostring: (L: LuaState, idx: number) => string;
  lua_tonumber: (L: LuaState, idx: number) => number;
  lua_topointer: (L: LuaState, idx: number) => number;
  lua_tothread: (L: LuaState, idx: number) => LuaState;
  lua_touserdata: (L: LuaState, idx: number) => number;
  lua_rawequal: (L: LuaState, idx1: number, idx2: number) => number;
  lua_rawget: (L: LuaState, idx: number) => LuaType;
  lua_rawgeti: (L: LuaState, idx: number, n: number) => LuaType;
  lua_rawset: (L: LuaState, idx: number) => void;
  lua_rawseti: (L: LuaState, idx: number, n: number) => void;
  lua_remove: (L: LuaState, idx: number) => void;
  lua_replace: (L: LuaState, idx: number) => void;
  lua_resume: (L: LuaState, nargs: number) => LuaReturn;
  lua_setallocf: (L: LuaState, f: number, ud: number) => void;
  lua_setfenv: (L: LuaState, idx: number) => number;
  lua_setfield: (L: LuaState, idx: number, k: string | null) => void;
  lua_sethook: (L: LuaState, func: number | null, mask: number, count: number) => void;
  lua_setlocal: (L: LuaState, ar: number | null, n: number) => string;
  lua_setmetatable: (L: LuaState, objindex: number) => number;
  lua_settable: (L: LuaState, idx: number) => void;
  lua_settop: (L: LuaState, idx: number) => void;
  lua_setupvalue: (L: LuaState, funcindex: number, n: number) => string;
  lua_status: (L: LuaState) => number;
  lua_type: (L: LuaState, idx: number) => LuaType;
  lua_typename: (L: LuaState, tp: number) => string;
  lua_xmove: (from: LuaState, to: LuaState, n: number) => void;
  lua_yield: (L: LuaState, nresults: number) => number;
  luaopen_base: (L: LuaState) => number;
  luaopen_table: (L: LuaState) => number;
  luaopen_io: (L: LuaState) => number;
  luaopen_os: (L: LuaState) => number;
  luaopen_string: (L: LuaState) => number;
  luaopen_math: (L: LuaState) => number;
  luaopen_debug: (L: LuaState) => number;
  luaopen_package: (L: LuaState) => number;
  pointerRefs: Map<number, any>;
  referenceTracker: WeakMap<any, ReferenceMetadata>;
  referenceMap: Map<number, any>;
  availableReferences: number[];
  lastRefIndex?: number;
  constructor(module: LuaEmscriptenModule);
  lua_absindex(L: LuaState, idx: number): number;
  lua_setglobal(L: LuaState, name: string | null): void;
  lua_getglobal(L: LuaState, name: string | null): LuaType;
  lua_pop(L: LuaState, n: number): void;
  luaL_getmetatable(L: LuaState, tname: string | null): LuaType;
  luaL_typename(L: LuaState, idx: number): string;
  luaL_tolstring(L: LuaState, idx: number): string;
  lua_upvalueindex(index: number): number;
  ref(data: unknown): number;
  unref(index: number): void;
  getRef(index: number): any | undefined;
  getLastRefIndex(): number | undefined;
  printRefs(): void;
  private cwrap;
}
//#endregion
//#region src/thread.d.ts
declare class LuaThread {
  readonly address: LuaState;
  luaApi: LuaApi;
  private closed;
  private hookFunctionPointer;
  private timeout?;
  private parent?;
  private types;
  constructor(luaApi: LuaApi, address: LuaState, parent?: LuaThread);
  newThread(): LuaThread;
  bindType(type: JsType): void;
  getTop(): number;
  setTop(index: number): void;
  remove(index: number): void;
  getType(index: number): LuaType;
  isBasicValue(index: number): boolean;
  pushBasicValue(target: unknown, options: PushValueOptions): boolean;
  pushValue(target: unknown, options?: PushValueOptions): void;
  pushTable(object: Record<string | number, any>, options?: PushValueOptions): void;
  getValue(index: number, options?: GetValueOptions): any;
  getFunction(index: number): (...args: any[]) => any;
  getTable(index: number): LuaTable;
  getRootThread(): LuaThread;
  stateToThread(L: LuaState): LuaThread;
  pop(count?: number): void;
  loadString(luaCode: string, name?: string): void;
  loadFile(filename: string): void;
  call(name: string, ...args: any[]): MultiReturn;
  getStackValues(start?: number): MultiReturn;
  run(argCount?: number, options?: Partial<LuaThreadRunOptions>): Promise<MultiReturn>;
  runSync(argCount?: number): MultiReturn;
  isClosed(): boolean;
  close(): void;
  resetThread(): void;
  resume(argCount?: number): LuaResumeResult;
  setTimeout(timeout: number | undefined): void;
  getTimeout(): number | undefined;
  assertOk(result: LuaReturn): void;
  getGlobalPointer(name: string): number;
  getPointer(index: number): number;
  indexToString(index: number): string;
  dumpStack(log?: {
    (...data: any[]): void;
    (message?: any, ...optionalParams: any[]): void;
  }): void;
  dumpTypes(log?: {
    (...data: any[]): void;
    (message?: any, ...optionalParams: any[]): void;
  }): void;
}
//#endregion
//#region src/global.d.ts
declare class LuaGlobal extends LuaThread {
  private memoryStats;
  private allocatorFunctionPointer;
  constructor(cmodule: LuaApi, shouldTraceAllocations: boolean | undefined);
  close(): void;
  loadLibrary(library: LuaLibraries): void;
  get(name: string): any;
  set(name: string, value: unknown, options?: PushValueOptions): void;
  getMemoryUsed(): number;
  getMemoryMax(): number | undefined;
  setMemoryMax(max: number | undefined): void;
  private getMemoryStatsRef;
}
//#endregion
//#region src/func-manager.d.ts
declare class FuncManager {
  readonly luaApi: LuaApi;
  readonly pointerRedirect: Map<number, number>;
  readonly indexMap: Map<number, any>;
  private gc;
  private call;
  private func_call;
  private index;
  private new_index;
  private to_string;
  constructor(luaApi: LuaApi);
  registerGcFunction(thread: LuaThread): number;
  registerCallFunction(thread: LuaThread): number;
  registerFuncCallFunction(thread: LuaThread): number;
  registerIndexFunction(thread: LuaThread): number;
  registerNewIndexFunction(thread: LuaThread): number;
  registerToStringFunction(thread: LuaThread): number;
  addIndexRedirect(pointer: number, target: any): void;
  removeIndexRedirect(pointer: number): void;
}
//#endregion
//#region src/lua.d.ts
declare class Lua {
  static create(options?: LuaCreateOptions): Promise<Lua>;
  global: LuaGlobal;
  ctx: LuaContext;
  luaApi: LuaApi;
  funcManager: FuncManager;
  constructor(luaApi: LuaApi, options: LuaCreateOptions);
  mountFile(path: string, content: string | ArrayBufferView): void;
  unmountFile(path: string): void;
  doString(script: string): Promise<any>;
  bindAsync<Args extends unknown[]>(name: string, callback: (...args: Args) => unknown): void;
  doFile(filename: string): Promise<any>;
  doStringSync(script: string): any;
  doFileSync(filename: string): any;
  private initTypeBindings;
  private callByteCode;
}
//#endregion
export { Lua, LuaApi, LuaGlobal, MultiReturn as LuaMultiReturn, LuaThread };