import test from 'node:test'
import { resolveMedia, preview } from '../entry/src/main/ets/timeline/TimelineModel.ts'
import { AsyncSemaphore, uploadParts, uploadQueue, PosterUpload, uploadPercent } from '../entry/src/main/ets/compose/Multipart.ts'
import assert from 'node:assert/strict'
import { chainChoices, matchesPerson, recordingItem, settleRecording, Draft, asWall, asLocal, coordinate,
  exifWall, setValue, fieldsFor, pickedPlaceName, needsGcj02Inverse, invertCoordinate } from '../entry/src/main/ets/compose/Draft.ts'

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
  assert.deepEqual(draft.chain.payload, { catalog_key: 'smile', custom_label: '旧值' })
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

test('catalog and custom labels are independent fields, with the catalog preferred only on a hit', () => {
  const draft = new Draft()
  draft.chainId = 'a'
  draft.chain.kind = 'career-event'
  draft.chain.payload = setValue({ catalog_key: 'join', note: '今天' }, 'custom_label', '第一次实习')
  const manifest = { milestoneCatalog: [{ key: 'join', label: '入职', icon: 'milestone-join' }] }
  assert.equal(draft.body(manifest, 0, false).content, '入职')
  assert.equal(draft.body({}, 0, false).content, '第一次实习')
  draft.chain.payload = setValue(draft.chain.payload, 'catalog_key')
  assert.deepEqual(draft.body(manifest, 0, false).payload, { custom_label: '第一次实习', note: '今天' })
})

test('edited drafts keep a viewer source and require a writable destination after membership refresh', () => {
  const draft = edited()
  const all = choices.map(c => ({ ...c, myRole: c.id === 'a' ? 'viewer' : 'editor' }))
  const visible = chainChoices(all, 'a')
  assert.equal(draft.accessIssue(visible), '')
  assert.deepEqual(chainChoices(all, '').map(c => c.id), ['b', 'c'])
  draft.switchChain('b', visible)
  assert.equal(draft.templateDropped, false)
  assert.match(draft.accessIssue(visible.filter(c => c.id !== 'b')), /重新选择/)
  assert.match(draft.accessIssue(visible.filter(c => c.id !== 'a')), /原时光链/)
  draft.switchChain('c', visible)
  assert.equal(draft.templateDropped, true)
  draft.content = ''
  assert.throws(() => draft.body({}, 0, false), /写一句/)
  draft.switchChain('a', visible)
  assert.equal(draft.templateDropped, false)
  assert.equal(draft.chain.payload.catalog_key, 'first-steps')
})

test('voice and photo slots keep independent percentages, with byte-weighted overall progress', async () => {
  const frames = []
  const items = [{ uri: 'audio', size: 75 }, { uri: 'photo', size: 25 }]
  const ids = await uploadQueue(items, [], async (item, order, progress) => {
    progress(15)
    progress(item.size)
    return item.uri + order
  }, (slots, percent) => frames.push([slots, percent]))
  assert.deepEqual(ids, ['audio0', 'photo1'])
  assert.deepEqual(frames[0], [{ audio: 0, photo: 0 }, 0])
  assert.deepEqual(frames.at(-2), [{ audio: 100, photo: 60 }, 90])
  assert.deepEqual(frames.at(-1), [{ audio: 100, photo: 100 }, 100])
})

test('a failed edit upload retains existing media and retries new items in order', async () => {
  const kept = ['original-audio', 'original-photo']
  const items = [{ uri: 'new1', size: 10 }, { uri: 'new2', size: 10 }]
  const send = async (item, order) => item.uri + '-' + order
  await assert.rejects(uploadQueue(items, kept, async (item, order) => {
    if (order === 3) throw new Error('offline')
    return send(item, order)
  }, () => {}), /offline/)
  assert.deepEqual(kept, ['original-audio', 'original-photo'])
  assert.deepEqual(await uploadQueue(items, kept, send, () => {}), [...kept, 'new1-2', 'new2-3'])
})

test('only a known unbound poster may be reused for the same chain and video', async () => {
  const poster = new PosterUpload()
  let count = 0
  const send = async () => String(++count)
  await assert.rejects(poster.get('a', 'frame1', async () => { throw new Error('offline') }))
  assert.equal(await poster.get('a', 'frame1', send), '1')
  poster.rejected(400, 'MOMENT_PAYLOAD_INVALID')
  assert.equal(await poster.get('a', 'frame1', send), '1')
  assert.equal(await poster.get('b', 'frame1', send), '2')
  assert.equal(await poster.get('b', 'frame2', send), '3')
  poster.rejected(400, 'MEDIA_INVALID')
  assert.equal(await poster.get('b', 'frame2', send), '4')
  poster.rejected(0, 'NETWORK_ERROR')
  assert.equal(await poster.get('b', 'frame2', send), '5')
})

test('removed tags can be identified after refreshing a retained draft without losing valid selections', () => {
  const draft = edited()
  draft.chain.tags.push('second')
  assert.deepEqual(draft.chain.unavailableTags([{ id: 'second' }]), ['tag'])
  assert.deepEqual(draft.chain.tags, ['tag', 'second'])
  draft.switchChain('c', choices)
  assert.deepEqual(draft.chain.unavailableTags([]), [])
  draft.switchChain('a', choices)
  assert.deepEqual(draft.chain.unavailableTags([{ id: 'second' }, { id: 'tag' }]), [])
})

test('editing a gallery prefers its derived row and never downloads video solely for a thumbnail', async () => {
  const rows = [
    { id: 'photo', mime: 'image/jpeg', derivedUrl: '/api/media/photo?variant=derived' },
    { id: 'video', mime: 'video/mp4', posterMediaId: 'cover' }
  ]
  const seen = []
  await resolveMedia(rows, false, async path => {
    seen.push(path)
    return 'https://media.test' + path
  })
  assert.deepEqual(seen, ['/api/media/photo?variant=derived', '/api/media/cover'])
  assert.equal(preview(rows[0]), 'https://media.test/api/media/photo?variant=derived')
  assert.equal(preview(rows[1]), 'https://media.test/api/media/cover')
})

test('map picker normalizes POI names, detects GCJ02 regions, and inverts coordinates accurately', () => {
  assert.equal(pickedPlaceName('朝阳公园', '北京市朝阳区朝阳公园南路1号'), '朝阳公园')
  assert.equal(pickedPlaceName('标记点', '北京市朝阳区朝阳公园南路1号'), '北京市朝阳区朝阳公园南路1号')
  assert.equal(pickedPlaceName('  ', '  '), '')
  assert.equal(pickedPlaceName('a'.repeat(300), '').length, 255)

  assert.equal(needsGcj02Inverse({ lat: 39.9, lng: 116.4 }, 'CN'), true)
  assert.equal(needsGcj02Inverse({ lat: 22.3, lng: 114.2 }, 'HK'), true)
  assert.equal(needsGcj02Inverse({ lat: 25.0, lng: 121.5 }, 'TW'), false)
  assert.equal(needsGcj02Inverse({ lat: 35.68, lng: 139.76 }, 'JP'), false)
  assert.equal(needsGcj02Inverse({ lat: 39.9, lng: 116.4 }), true)
  assert.equal(needsGcj02Inverse({ lat: 25.03, lng: 121.56 }), false)
  assert.equal(needsGcj02Inverse({ lat: 37.77, lng: -122.42 }), false)

  const forward = ({ lat, lng }) => ({
    lat: lat + 0.0014 + 0.0002 * Math.sin(lng * Math.PI / 180),
    lng: lng + 0.0062 + 0.0003 * Math.cos(lat * Math.PI / 180)
  })
  const wgs = { lat: 39.91804, lng: 116.39705 }
  const recovered = invertCoordinate(forward(wgs), forward)
  assert.ok(Math.abs(recovered.lat - wgs.lat) < 1e-8)
  assert.ok(Math.abs(recovered.lng - wgs.lng) < 1e-8)

  const overseas = { lat: 35.6812, lng: 139.7671 }
  assert.deepEqual(invertCoordinate(overseas, p => p), overseas)
})

test('map-picked locations replace previous places, survive EXIF, and leave drafts untouched on cancel', async () => {
  const draft = new Draft()
  draft.chainId = 'a'
  draft.setPlaceName('旧地点')
  draft.coords = { lat: 31.23, lng: 121.47 }

  assert.equal(await draft.pickPlace(async () => undefined), false)
  assert.equal(draft.placeName, '旧地点')
  assert.deepEqual(draft.coords, { lat: 31.23, lng: 121.47 })
  assert.equal(draft.positionBusy, false)

  let finishAuto
  const pendingAuto = draft.position('auto', () => new Promise(resolve => { finishAuto = resolve }), async () => '自动定位')
  const picked = await draft.pickPlace(async () => ({ coords: { lat: 39.94, lng: 116.48 }, name: '朝阳公园' }))
  assert.equal(picked, true)
  assert.equal(draft.placeName, '朝阳公园')
  assert.deepEqual(draft.coords, { lat: 39.94, lng: 116.48 })
  assert.equal(draft.placeTouched, true)

  if (finishAuto) finishAuto({ lat: 30, lng: 120 })
  await pendingAuto
  assert.equal(draft.placeName, '朝阳公园')
  assert.deepEqual(draft.coords, { lat: 39.94, lng: 116.48 })

  const photoApplied = await draft.position('photo', async () => ({ lat: 22.5, lng: 114.0 }), async () => '深圳')
  assert.equal(photoApplied, false)
  assert.equal(draft.placeName, '朝阳公园')

  const blank = new Draft()
  blank.chainId = 'a'
  assert.equal(await blank.pickPlace(
    async () => ({ coords: { lat: 39.9, lng: 116.4 }, name: '' }),
    async () => '天安门'
  ), true)
  assert.equal(blank.placeName, '天安门')
  assert.deepEqual(blank.coords, { lat: 39.9, lng: 116.4 })
})

test('concurrent uploadParts and uploadQueue run in parallel while preserving strict ascending order', async () => {
  const mb = 1024 * 1024
  let activeParts = 0
  let maxActiveParts = 0
  const parts = await uploadParts(
    { partSize: 8 * mb },
    40 * mb,
    async ({ partNumbers }) => ({ urls: partNumbers.map(partNumber => ({ partNumber, url: String(partNumber) })) }),
    async url => {
      activeParts++
      maxActiveParts = Math.max(maxActiveParts, activeParts)
      await new Promise(r => setTimeout(r, (6 - Number(url)) * 4))
      activeParts--
      return 'etag-' + url
    },
    3
  )
  assert.ok(maxActiveParts >= 2 && maxActiveParts <= 3)
  assert.deepEqual(parts.map(p => p.partNumber), [1, 2, 3, 4, 5])

  let activeFiles = 0
  let maxActiveFiles = 0
  const items = [
    { uri: 'a', size: 100 },
    { uri: 'b', size: 100 },
    { uri: 'c', size: 100 },
    { uri: 'd', size: 100 }
  ]
  const ids = await uploadQueue(items, ['kept'], async (item, order, progress) => {
    activeFiles++
    maxActiveFiles = Math.max(maxActiveFiles, activeFiles)
    progress(50)
    await new Promise(r => setTimeout(r, (5 - order) * 4))
    activeFiles--
    return item.uri + '-' + order
  }, () => {}, 3)
  assert.ok(maxActiveFiles >= 2 && maxActiveFiles <= 3)
  assert.deepEqual(ids, ['kept', 'a-1', 'b-2', 'c-3', 'd-4'])
})

test('AsyncSemaphore bounds nested file+part uploads and uploadQueue resumes from existingIds', async () => {
  const sem = new AsyncSemaphore(3)
  let active = 0
  let peak = 0
  await Promise.all(Array.from({ length: 9 }, () => sem.run(async () => {
    active++
    peak = Math.max(peak, active)
    await new Promise(r => setTimeout(r, 8))
    active--
  })))
  assert.equal(peak, 3)

  const sent = []
  const cached = {}
  const items = [
    { uri: 'f1', size: 100 },
    { uri: 'f2', size: 100 },
    { uri: 'f3', size: 100 }
  ]
  await assert.rejects(uploadQueue(items, [], async (item, order) => {
    sent.push(item.uri)
    if (item.uri === 'f3') throw new Error('NETWORK_ERROR')
    return 'id-' + item.uri + '-' + order
  }, () => {}, 1, cached, (uri, id) => { cached[uri] = id }), /NETWORK_ERROR/)
  assert.deepEqual(cached, { f1: 'id-f1-0', f2: 'id-f2-1' })

  sent.length = 0
  const resumed = await uploadQueue(items, [], async (item, order) => {
    sent.push(item.uri)
    return 'id-' + item.uri + '-' + order
  }, () => {}, 3, cached, (uri, id) => { cached[uri] = id })
  assert.deepEqual(sent, ['f3'])
  assert.deepEqual(resumed, ['id-f1-0', 'id-f2-1', 'id-f3-2'])
})
