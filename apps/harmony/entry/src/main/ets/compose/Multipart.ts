export interface Ticket { mediaId: string; method: string; url?: string; partSize?: number }
export interface SignedPart { partNumber: number; url: string }
export interface PartBatch { urls: SignedPart[] }
export interface CompletedPart { partNumber: number; etag: string }
export interface PartRequest { partNumbers: number[] }

type SignBatch = (request: PartRequest) => Promise<PartBatch>
type SendChunk = (url: string, start: number, length: number) => Promise<string>

// Match packages/api-client/src/upload.ts. Never reserve a whole video or all of
// its signed URLs, and always complete in ascending order even for unordered responses.
export async function uploadParts(ticket: Ticket, size: number, sign: SignBatch, put: SendChunk): Promise<CompletedPart[]> {
  const partSize = ticket.partSize || 8 * 1024 * 1024
  if (partSize > 20 * 1024 * 1024 || partSize < 5 * 1024 * 1024) throw new Error('媒体分片大小无效')
  const total = Math.ceil(size / partSize)
  const result: CompletedPart[] = []
  for (let first = 1; first <= total; first += 10) {
    const batch: PartRequest = { partNumbers: [] }
    for (let n = first; n <= total && n < first + 10; n++) batch.partNumbers.push(n)
    const response = await sign(batch)
    for (const n of batch.partNumbers) {
      const part = response.urls.find((entry: SignedPart) => entry.partNumber === n)
      if (!part) throw new Error('缺少分片地址，请重试')
      const offset = (n - 1) * partSize
      const etag = await put(part.url, offset, Math.min(partSize, size - offset))
      if (!etag) throw new Error('未收到分片校验标记，请稍后重试')
      result.push({ partNumber: n, etag: etag })
    }
  }
  return result
}
