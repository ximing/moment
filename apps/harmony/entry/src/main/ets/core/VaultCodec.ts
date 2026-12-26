export const ASSET_SECRET_LIMIT: number = 1024
export const ASSET_CHUNK_SIZE: number = 960
const CHUNK_PREFIX: string = '__moment_chunks__:1:'
const MAX_CHUNKS: number = 32

export interface SecretSlot {
  get(alias: string): Uint8Array | null
  put(alias: string, value: Uint8Array): void
  remove(alias: string): void
}

export interface TextCodec {
  encode(text: string): Uint8Array
  decode(bytes: Uint8Array): string
}

export function chunkAlias(base: string, index: number): string {
  return base + '.p' + String(index)
}

function parseChunkCount(text: string): number {
  if (!text.startsWith(CHUNK_PREFIX)) return 0
  const count = Number(text.slice(CHUNK_PREFIX.length))
  if (!Number.isInteger(count) || count < 1 || count > MAX_CHUNKS) return 0
  return count
}

function removeRange(slot: SecretSlot, base: string, start: number, end: number): void {
  for (let i = start; i < end; i++) {
    try { slot.remove(chunkAlias(base, i)) } catch {}
  }
}

function previousCount(slot: SecretSlot, codec: TextCodec, base: string): number {
  try {
    const existing = slot.get(base)
    if (!existing) return 0
    return parseChunkCount(codec.decode(existing))
  } catch {
    return 0
  }
}

export function readVaultValue(slot: SecretSlot, codec: TextCodec, base: string): string {
  const head = slot.get(base)
  if (!head) return ''
  const text = codec.decode(head)
  const count = parseChunkCount(text)
  if (!count) return text
  const parts: Uint8Array[] = []
  let total = 0
  for (let i = 0; i < count; i++) {
    const part = slot.get(chunkAlias(base, i))
    if (!part) return ''
    parts.push(part)
    total += part.byteLength
  }
  const merged = new Uint8Array(total)
  let offset = 0
  for (let i = 0; i < parts.length; i++) {
    merged.set(parts[i], offset)
    offset += parts[i].byteLength
  }
  return codec.decode(merged)
}

export function writeVaultValue(slot: SecretSlot, codec: TextCodec, base: string, value: string): void {
  const raw = codec.encode(value)
  if (raw.byteLength === 0) {
    clearVaultValue(slot, codec, base)
    return
  }
  const oldCount = previousCount(slot, codec, base)
  if (raw.byteLength <= ASSET_SECRET_LIMIT && !value.startsWith(CHUNK_PREFIX)) {
    slot.put(base, raw)
    if (oldCount > 0) removeRange(slot, base, 0, oldCount)
    return
  }
  const count = Math.ceil(raw.byteLength / ASSET_CHUNK_SIZE)
  if (count > MAX_CHUNKS) throw new Error('未能安全保存登录信息，数据过大')
  for (let i = 0; i < count; i++) {
    const start = i * ASSET_CHUNK_SIZE
    const end = Math.min(start + ASSET_CHUNK_SIZE, raw.byteLength)
    slot.put(chunkAlias(base, i), raw.slice(start, end))
  }
  slot.put(base, codec.encode(CHUNK_PREFIX + String(count)))
  if (oldCount > count) removeRange(slot, base, count, oldCount)
}

export function clearVaultValue(slot: SecretSlot, codec: TextCodec, base: string): void {
  const oldCount = previousCount(slot, codec, base)
  slot.remove(base)
  if (oldCount > 0) removeRange(slot, base, 0, oldCount)
}
