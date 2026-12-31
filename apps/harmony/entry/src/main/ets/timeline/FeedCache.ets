import { util } from '@kit.ArkTS'
import { fileIo } from '@kit.CoreFileKit'
import { api, baseContext } from '../core/Core'
import { Chain, Moment, sanitizeCachedMoments } from './TimelineModel'

interface MomentCacheFile {
  version: number
  owner: string
  savedAt: number
  items: Moment[]
}

interface ChainCacheFile {
  version: number
  owner: string
  savedAt: number
  items: Chain[]
}

const VALID_ID = /^[a-zA-Z0-9_-]{1,128}$/
let writeQueue: Promise<void> = Promise.resolve()

function cacheDir(owner: string): string {
  return baseContext().filesDir + '/feed-cache-v1/' + owner
}

function safeKey(key: string): string {
  return VALID_ID.test(key) ? key : ''
}

function readJson<T>(owner: string, name: string): T | undefined {
  if (!VALID_ID.test(owner) || api.userId !== owner || !safeKey(name)) return undefined
  try {
    const path = cacheDir(owner) + '/' + name + '.json'
    if (!fileIo.accessSync(path)) return undefined
    const raw = fileIo.readTextSync(path)
    return JSON.parse(raw) as T
  } catch {
    return undefined
  }
}

function enqueueWrite(owner: string, name: string, payload: string): void {
  if (!VALID_ID.test(owner) || !safeKey(name)) return
  writeQueue = writeQueue.then(async (): Promise<void> => {
    if (api.userId !== owner) return
    let file: fileIo.File | undefined = undefined
    try {
      const dir = cacheDir(owner)
      if (!fileIo.accessSync(dir)) fileIo.mkdirSync(dir, true)
      const tmp = dir + '/' + name + '.tmp'
      const target = dir + '/' + name + '.json'
      const bytes = new util.TextEncoder().encodeInto(payload)
      file = await fileIo.open(tmp, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC)
      await fileIo.write(file.fd, bytes.buffer)
      await fileIo.close(file)
      file = undefined
      if (api.userId !== owner) {
        await fileIo.unlink(tmp).catch(() => {})
        return
      }
      await fileIo.rename(tmp, target)
    } catch {
      // Cache writes are best-effort and must never fail UI flows.
    } finally {
      if (file) await fileIo.close(file).catch(() => {})
    }
  }).catch(() => {})
}

async function readJsonAsync<T>(owner: string, name: string): Promise<T | undefined> {
  if (!VALID_ID.test(owner) || api.userId !== owner || !safeKey(name)) return undefined
  try {
    const path = cacheDir(owner) + '/' + name + '.json'
    if (!await fileIo.access(path)) return undefined
    const raw = await fileIo.readText(path)
    if (api.userId !== owner) return undefined
    return JSON.parse(raw) as T
  } catch {
    return undefined
  }
}

export function readCachedMoments(owner: string, scopeKey: string): Moment[] {
  const data = readJson<MomentCacheFile>(owner, scopeKey)
  if (!data || data.version !== 1 || data.owner !== owner || !Array.isArray(data.items)) return []
  return data.items
}

export async function readCachedMomentsAsync(owner: string, scopeKey: string): Promise<Moment[]> {
  const data = await readJsonAsync<MomentCacheFile>(owner, scopeKey)
  if (!data || data.version !== 1 || data.owner !== owner || !Array.isArray(data.items)) return []
  return data.items
}

export function writeCachedMoments(owner: string, scopeKey: string, items: Moment[]): void {
  const data: MomentCacheFile = {
    version: 1,
    owner: owner,
    savedAt: Date.now(),
    items: sanitizeCachedMoments(items)
  }
  enqueueWrite(owner, scopeKey, JSON.stringify(data))
}

export function readCachedChains(owner: string): Chain[] {
  const data = readJson<ChainCacheFile>(owner, 'chains')
  if (!data || data.version !== 1 || data.owner !== owner || !Array.isArray(data.items)) return []
  return data.items
}

export async function readCachedChainsAsync(owner: string): Promise<Chain[]> {
  const data = await readJsonAsync<ChainCacheFile>(owner, 'chains')
  if (!data || data.version !== 1 || data.owner !== owner || !Array.isArray(data.items)) return []
  return data.items
}

export function writeCachedChains(owner: string, chains: Chain[]): void {
  const data: ChainCacheFile = {
    version: 1,
    owner: owner,
    savedAt: Date.now(),
    items: chains
  }
  enqueueWrite(owner, 'chains', JSON.stringify(data))
}

export function clearFeedCache(owner: string): void {
  if (!VALID_ID.test(owner)) return
  try {
    const dir = cacheDir(owner)
    if (!fileIo.accessSync(dir)) return
    for (const name of fileIo.listFileSync(dir)) {
      try { fileIo.unlinkSync(dir + '/' + name) } catch {}
    }
    fileIo.rmdirSync(dir)
  } catch {}
}
