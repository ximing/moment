import test from 'node:test'
import { uploadParts } from '../entry/src/main/ets/compose/Multipart.ts'
import assert from 'node:assert/strict'
import { Draft, asWall, asLocal, coordinate, exifWall, setValue, fieldsFor } from '../entry/src/main/ets/compose/Draft.ts'

const choices = [
  { id: 'a', template: 'baby' },
  { id: 'b', template: 'baby' },
  { id: 'c', template: 'travel' }
]

function edited() {
  const draft = new Draft()
  draft.load({
    id: 'one', chainId: 'a', type: 'text', kind: 'milestone', content: '第一步',
    payload: { catalog_key: 'first-steps' }, media: [],
    persons: [{ id: 'p', source: 'ai', name: '小满' }], tags: [{ id: 'tag' }],
    place: { name: '家', lat: 39, lng: 116, source: 'exif' },
    happenedAt: '2026-08-18T19:00:03.250Z', happenedTzOffset: -345, isBackfill: false
  })
  return draft
}

test('editing text does not silently promote AI and EXIF sources to manual or rewrite media and time', () => {
  const draft = edited()
  draft.content = ''
  assert.equal(draft.body({}, 0, false).content, '')
  assert.equal(draft.backfill(), false)
  draft.content = '新的内容'
  assert.deepEqual(draft.body({}, 0, false), {
    content: '新的内容', tagIds: ['tag'], kind: 'milestone', payload: { catalog_key: 'first-steps' }
  })
  draft.chain.peopleTouched = true
  draft.placeTouched = true
  assert.deepEqual(draft.body({}, 0, false).personIds, ['p'])
  assert.deepEqual(draft.body({}, 0, false).place, { name: '家', lat: 39, lng: 116 })
  draft.placeName = ''
  draft.coords = undefined
  assert.equal(draft.body({}, 0, false).place, null)
})

test('chain moves clear scoped IDs, keep only compatible fields, and restore original draft on return', () => {
  const draft = edited()
  draft.switchChain('b', choices)
  assert.deepEqual(draft.body({}, 0, false), {
    chainId: 'b', content: '第一步', kind: 'milestone', payload: { catalog_key: 'first-steps' }, tagIds: [], personIds: []
  })
  draft.chain.payload = setValue(draft.chain.payload, 'custom_label', '出发')
  draft.switchChain('c', choices)
  assert.equal(draft.chain.kind, 'standard')
  assert.equal(draft.body({}, 0, false).payload, null)
  draft.switchChain('a', choices)
  assert.deepEqual(draft.chain.tags, ['tag'])
  assert.equal(draft.chain.people[0].source, 'ai')
  assert.equal(draft.chain.payload.catalog_key, 'first-steps')
})

test('the picker restores the original wall clock, retaining fractional-hour offsets and seconds', () => {
  const draft = edited()
  assert.equal(new Date(draft.wall).toISOString(), '2026-08-19T00:45:03.250Z')
  assert.equal(asWall(asLocal(draft.wall)), draft.wall)
  draft.wall += 3600000
  assert.equal(draft.body({}, 0, false).happenedAt, '2026-08-18T20:00:03.250Z')
  assert.equal(draft.body({}, 0, false).happenedTzOffset, undefined)
})

test('read decimal and rational EXIF coordinates and reject impossible EXIF times', () => {
  assert.equal(coordinate('120/1, 30/1, 0/1', 'W'), -120.5)
  assert.equal(coordinate('38.6', 'N'), 38.6)
  assert.ok(Number.isNaN(coordinate('40,60,0', 'S')))
  assert.ok(Number.isNaN(coordinate('', '')))
  assert.equal(exifWall('2026:02:30 16:45'), undefined)
  assert.equal(exifWall('2024:02:29 16:45:32'), Date.UTC(2024, 1, 29, 16, 45))
})

test('template inputs follow manifest properties and can supply the body without typed text', () => {
  const draft = new Draft()
  draft.chainId = 'a'
  draft.chain.kind = 'milestone'
  draft.chain.payload = setValue({ custom_label: '旧值' }, 'catalog_key', 'smile')
  const manifest = {
    kinds: [{ key: 'milestone', payloadSchema: { properties: { catalog_key: { type: 'string' } } } }],
    milestoneCatalog: [{ key: 'smile', label: '第一次笑' }]
  }
  assert.equal(fieldsFor(manifest, 'milestone')[0].type, 'catalog')
  assert.deepEqual(draft.chain.payload, { catalog_key: 'smile' })
  assert.equal(draft.body(manifest, 0, false).content, '第一次笑')
  draft.chain.kind = 'metric'
  draft.chain.payload = { metric: 'height', value: 102.5, unit: 'cm' }
  assert.equal(draft.body({}, 0, false).content, '身高 102.5cm')
})

test('refuse missing or excessive media before requesting upload URLs', () => {
  const draft = new Draft()
  draft.chainId = 'a'
  draft.type = 'media'
  assert.throws(() => draft.body({}, 0, false), /至少/)
  assert.throws(() => draft.body({}, 10, false), /超出/)
  assert.equal(draft.body({}, 9, false).type, 'media')
  draft.type = 'voice'
  assert.throws(() => draft.body({}, 8, false), /录音/)
  assert.throws(() => draft.body({}, 9, true), /超出/)
  assert.equal(draft.body({}, 8, true).type, 'voice')
  draft.type = 'video'
  assert.throws(() => draft.body({}, 0, false), /视频/)
})

test('500 MB video is transferred in ordered bounded ranges, one at a time, ten URLs per batch', async () => {
  const mb = 1024 * 1024
  let offset = 0
  const batches = []
  const parts = await uploadParts({ partSize: 8 * mb }, 500 * mb, async ({ partNumbers }) => {
    batches.push(partNumbers.length)
    return { urls: partNumbers.map(partNumber => ({ partNumber, url: String(partNumber) })).reverse() }
  }, async (url, start, length) => {
    assert.equal(start, offset)
    assert.equal(Number(url), Math.floor(start / (8 * mb)) + 1)
    assert.ok(length <= 8 * mb)
    offset += length
    return 'etag-' + url
  })
  assert.deepEqual(batches, [10, 10, 10, 10, 10, 10, 3])
  assert.equal(offset, 500 * mb)
  assert.deepEqual(parts[62], { partNumber: 63, etag: 'etag-63' })
})

test('missing ETag or missing part URL aborts before completing the object', async () => {
  const sign = async () => ({ urls: [{ partNumber: 1, url: 'part-1' }] })
  await assert.rejects(uploadParts({}, 1024, sign, async () => ''), /校验/)
  await assert.rejects(uploadParts({}, 9 * 1024 * 1024, sign, async () => 'etag'), /地址/)
})
