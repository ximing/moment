export interface Ticket { mediaId: string; method: string; url?: string; partSize?: number }
export interface SignedPart { partNumber: number; url: string }
export interface PartBatch { urls: SignedPart[] }
export interface CompletedPart { partNumber: number; etag: string }
export interface PartRequest { partNumbers: number[] }

type SignBatch = (request: PartRequest) => Promise<PartBatch>
type SendChunk = (url: string, start: number, length: number) => Promise<string>

// Bounded concurrency limiter shared across nested file + multipart transfers so
// concurrent large videos never multiply in-flight chunk buffers beyond limit.
export class AsyncSemaphore {
  private readonly max: number
  private active: number = 0
  private waiters: Array<() => void> = []

  constructor(limit: number) {
    this.max = Math.max(1, Math.floor(limit) || 1)
  }

  async acquire(): Promise<void> {
    if (this.active < this.max) {
      this.active++
      return
    }
    await new Promise<void>((resolve) => {
      this.waiters.push(resolve)
    })
  }

  release(): void {
    const next = this.waiters.shift()
    if (next) {
      next()
    } else {
      this.active = Math.max(0, this.active - 1)
    }
  }

  async run<T>(work: () => Promise<T>): Promise<T> {
    await this.acquire()
    try {
      return await work()
    } finally {
      this.release()
    }
  }
}

async function runPool(total: number, limit: number, work: (index: number) => Promise<void>): Promise<void> {
  if (total <= 0) return
  const workers = Math.max(1, Math.min(Math.floor(limit) || 1, total))
  let next = 0
  let failed: Error | undefined = undefined
  const runner = async (): Promise<void> => {
    while (!failed) {
      const current = next++
      if (current >= total) return
      try {
        await work(current)
      } catch (e) {
        if (!failed) failed = e instanceof Error ? e : new Error(String(e))
        return
      }
    }
  }
  const tasks: Promise<void>[] = []
  for (let i = 0; i < workers; i++) tasks.push(runner())
  await Promise.all(tasks)
  if (failed) throw failed
}

// Match packages/api-client/src/upload.ts. Never reserve a whole video or all of
// its signed URLs, and always complete in ascending order even for concurrent or unordered responses.
export async function uploadParts(ticket: Ticket, size: number, sign: SignBatch, put: SendChunk,
  concurrency: number = 1): Promise<CompletedPart[]> {
  const partSize = ticket.partSize || 8 * 1024 * 1024
  if (partSize > 20 * 1024 * 1024 || partSize < 5 * 1024 * 1024) throw new Error('媒体分片大小无效')
  const total = Math.ceil(size / partSize)
  const result: CompletedPart[] = []
  for (let first = 1; first <= total; first += 10) {
    const batch: PartRequest = { partNumbers: [] }
    for (let n = first; n <= total && n < first + 10; n++) batch.partNumbers.push(n)
    const response = await sign(batch)
    const ordered: SignedPart[] = []
    for (const n of batch.partNumbers) {
      const part = response.urls.find((entry: SignedPart) => entry.partNumber === n)
      if (!part) throw new Error('缺少分片地址，请重试')
      ordered.push(part)
    }
    const completedBatch: CompletedPart[] = new Array<CompletedPart>(ordered.length)
    await runPool(ordered.length, concurrency, async (index: number): Promise<void> => {
      const part = ordered[index]
      const offset = (part.partNumber - 1) * partSize
      const etag = await put(part.url, offset, Math.min(partSize, size - offset))
      if (!etag) throw new Error('未收到分片校验标记，请稍后重试')
      completedBatch[index] = { partNumber: part.partNumber, etag: etag }
    })
    for (const item of completedBatch) result.push(item)
  }
  return result
}

export function uploadPercent(bytes: number, total: number): number {
  return total > 0 ? Math.min(100, Math.max(0, Math.floor(bytes * 100 / total))) : 0
}

interface TransferFile { uri: string; size: number }
export type Slots = Record<string, number>
type Transfer<T> = (item: T, order: number, progress: (bytes: number) => void) => Promise<string>

// Editing prepends the kept IDs. A failed attempt must not mutate these or
// reuse an unconfirmed attachment when the user tries again.
export async function uploadQueue<T extends TransferFile>(items: T[], kept: string[], send: Transfer<T>,
  update: (slots: Slots, percent: number) => void, concurrency: number = 1,
  existingIds?: Record<string, string>, onUploaded?: (uri: string, mediaId: string) => void): Promise<string[]> {
  if (!items.length) return kept.slice()
  const total = items.reduce((sum: number, item: T) => sum + item.size, 0)
  const uploaded: string[] = new Array<string>(items.length)
  const loadedBytes: number[] = new Array<number>(items.length).fill(0)
  let slots: Slots = {}
  let initialLoaded = 0
  for (let i = 0; i < items.length; i++) {
    const item = items[i]
    const reused = existingIds ? existingIds[item.uri] : undefined
    if (reused) {
      uploaded[i] = reused
      loadedBytes[i] = item.size
      initialLoaded += item.size
      slots[item.uri] = 100
    } else {
      slots[item.uri] = 0
    }
  }
  update(slots, uploadPercent(initialLoaded, total))
  await runPool(items.length, concurrency, async (index: number): Promise<void> => {
    const item = items[index]
    if (uploaded[index]) return
    const progress = (loaded: number): void => {
      const bytes = Math.min(item.size, Math.max(0, loaded))
      loadedBytes[index] = bytes
      const percent = uploadPercent(bytes, item.size)
      if (slots[item.uri] === percent) return
      const next: Slots = {}
      for (const other of items) next[other.uri] = slots[other.uri]
      next[item.uri] = percent
      slots = next
      let sum = 0
      for (const part of loadedBytes) sum += part
      update(next, uploadPercent(sum, total))
    }
    const id = await send(item, kept.length + index, progress)
    uploaded[index] = id
    onUploaded?.(item.uri, id)
    progress(item.size)
  })
  return kept.concat(uploaded)
}

// RN retains the optional poster after a rejected create. Its generated JPEG
// has a unique cache path even when the same picker video is selected twice.
export class PosterUpload {
  private chain: string = ''
  private path: string = ''
  private mediaId: string = ''

  async get(chain: string, path: string, send: () => Promise<string>): Promise<string> {
    if (this.mediaId && this.chain === chain && this.path === path) return this.mediaId
    this.mediaId = ''
    const id = await send()
    this.chain = chain
    this.path = path
    this.mediaId = id
    return id
  }

  rejected(status: number, code: string): void {
    // A timeout, ambiguous server result or stale ID may mean it is bound.
    if (status < 400 || status >= 500 || status === 408 || code === 'MEDIA_INVALID') this.mediaId = ''
  }
}

export async function retryTransfer(send: () => Promise<string>, active: () => boolean,
  status: (error: Error) => number = () => 0): Promise<string> {
  for (let attempt = 1; attempt <= 3; attempt++) {
    try {
      return await send()
    } catch (e) {
      const temporary = (e as Error).message === 'NETWORK_ERROR' || status(e as Error) >= 500
      if (!active() || attempt === 3 || !temporary) throw e as Error
    }
  }
  throw new Error('上传失败，请重试')
}
