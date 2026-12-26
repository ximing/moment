import test from 'node:test'
import { resolveMedia, preview } from '../entry/src/main/ets/timeline/TimelineModel.ts'
import { uploadParts } from '../entry/src/main/ets/compose/Multipart.ts'
import assert from 'node:assert/strict'
import { matchesPerson, recordingItem, settleRecording, uploadPercent, Draft, asWall, asLocal, coordinate,
  exifWall, setValue, fieldsFor } from '../entry/src/main/ets/compose/Draft.ts'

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

const position = async () => ({ lat: 40, lng: 116 })
const photoPosition = async () => ({ lat: 31, lng: 121 })

test('locating adds coordinates without replacing typed text and EXIF leaves both alone', async () => {
  const draft = new Draft()
  draft.setPlaceName(' 家里的花园 ')
  await draft.position('tap', position, async () => '路口')
  await draft.position('photo', photoPosition, async () => '上海')
  assert.deepEqual(draft.place(), { name: '家里的花园', lat: 40, lng: 116 })
  draft.removeCoords()
  await draft.position('photo', photoPosition, async () => '上海')
  assert.deepEqual(draft.place(), { name: '家里的花园' })
  const previous = edited()
  await previous.position('tap', position, async () => '新地名')
  assert.deepEqual(previous.body({}, 0, false).place, { name: '家', lat: 40, lng: 116 })
})

test('EXIF supersedes automatic device location, but a late response never replaces manual edits', async () => {
  const draft = new Draft()
  let resolve
  const pending = new Promise(r => { resolve = r })
  const request = draft.position('auto', position, async () => pending)
  await Promise.resolve()
  await draft.position('photo', photoPosition, async () => '上海')
  resolve('旧地名')
  await request
  assert.deepEqual(draft.place(), { name: '上海', lat: 31, lng: 121 })
  const late = draft.position('tap', position, async () => '地址')
  await Promise.resolve()
  draft.setPlaceName('小区')
  await late
  assert.deepEqual(draft.place(), { name: '小区', lat: 40, lng: 116 })
  assert.equal(draft.positionBusy, false)
})

test('a new draft stays current after 10 minutes unless a picker or EXIF changed its time', t => {
  const now = Date.parse('2026-07-20T12:00:00Z')
  t.mock.timers.enable({ apis: ['Date'], now })
  const draft = new Draft()
  draft.content = '日常'
  draft.chainId = 'a'
  t.mock.timers.tick(1200000)
  assert.equal(draft.body({}, 0, false).isBackfill, false)
  draft.setWall(asWall(new Date(now)), false)
  assert.equal(draft.body({}, 0, false).isBackfill, true)
  const tenMinutesAgo = asWall(new Date(Date.now() - 600000))
  draft.setWall(tenMinutesAgo, true)
  t.mock.timers.tick(60000)
  draft.setWall(asWall(new Date(now)), false)
  assert.equal(draft.wall, tenMinutesAgo)
  assert.equal(draft.body({}, 0, false).isBackfill, false)
  draft.setWall(tenMinutesAgo, true)
  assert.equal(draft.body({}, 0, false).isBackfill, true)
  const edit = edited()
  const original = edit.wall
  edit.setWall(tenMinutesAgo, false)
  assert.equal(edit.wall, original)
})

test('English members and dictionary names match mixed-case substrings', () => {
  assert.ok(matchesPerson('Alice Wang', '  LiCE  '))
  assert.ok(matchesPerson('Alice 王', 'E 王'))
  assert.ok(!matchesPerson('Alice', 'Alicia'))
})

test('recording replacement preserves prior take on failure or cancellation and never deletes both files', () => {
  const old = { path: '/old', uri: 'file:///old', seconds: 33, mime: 'audio/mp4' }
  const fresh = { path: '/fresh' }
  const discarded = []
  const discard = item => discarded.push(item.path)
  assert.equal(settleRecording(old, undefined, true, discard), old)
  assert.deepEqual(discarded, [])
  assert.equal(settleRecording(old, fresh, false, discard), old)
  assert.deepEqual(discarded, ['/fresh'])
  assert.equal(settleRecording(old, fresh, true, discard), fresh)
  assert.deepEqual(discarded, ['/fresh', '/old'])
  const row = recordingItem(old.uri, old.mime, old.seconds)
  assert.equal(row.duration, 33)
  assert.equal(row.url, old.uri)
})

test('single audio and video uploads clamp byte progress independently of photos', () => {
  assert.equal(uploadPercent(0, 100), 0)
  assert.equal(uploadPercent(120, 200), 60)
  assert.equal(uploadPercent(120, 2000), 6)
  assert.equal(uploadPercent(210, 200), 100)
  assert.equal(uploadPercent(100, 0), 0)
})

test('legacy edit rows resolve audio, video, posters and pictures without changing retained IDs', async () => {
  const draft = edited()
  const rows = [
    { id: 'photo', mime: 'image/jpeg', url: '/api/media/photo' },
    { id: 'voice', mime: 'audio/mp4', url: '' },
    { id: 'video', mime: 'video/mp4', posterMediaId: 'poster', posterUrl: '/api/media/poster' }
  ]
  const calls = []
  await resolveMedia(rows, true, async path => {
    calls.push(path)
    return 'https://media.test' + path
  })
  draft.load({ ...draft.original, type: 'voice', media: rows.slice(0, 2) })
  assert.deepEqual(draft.retained.map(m => m.id), ['voice', 'photo'])
  assert.equal(draft.retained[0].url, 'https://media.test/api/media/voice')
  assert.equal(preview(draft.retained[1]), 'https://media.test/api/media/photo')
  assert.equal(rows[2].url, 'https://media.test/api/media/video')
  assert.equal(preview(rows[2]), 'https://media.test/api/media/poster')
  assert.equal(calls.length, 4)
  assert.equal(draft.body({}, 1, false).mediaIds, undefined)
})
