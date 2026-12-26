import test from 'node:test'
import assert from 'node:assert/strict'
import { Draft, decodeDraft, exportDraft, importSelection, firstExif } from '../entry/src/main/ets/compose/Draft.ts'
import { retryTransfer } from '../entry/src/main/ets/compose/Multipart.ts'

const choices = [{ id: 'a', myRole: 'owner', name: '相册', template: 'baby' },
  { id: 'b', myRole: 'editor', name: '旅行', template: 'travel' }]
const photo = { name: 'moment-061fe4f2-5734-43ca-9591-e48eb2837610.jpg', size: 18, kind: 'image', mime: 'image/jpeg' }
const encode = d => JSON.stringify(d.snapshot('alice', choices, { momentFields: [] }, [photo], 0))

function edit() {
  const d = new Draft()
  d.load({ id: 'edit', chainId: 'a', type: 'media', content: '', kind: 'milestone', payload: { custom_label: '开始' },
    happenedAt: '2026-01-01T04:33:22.810Z', happenedTzOffset: -345, isBackfill: true, place: null, tags: [{ id: 't' }],
    persons: [{ id: 'p', source: 'ai', name: '人' }], media: [{ id: 'old', mime: 'image/jpeg', url: 'https://secret.test/signed' }] })
  d.content = '回忆'
  d.mediaTouched = true
  return d
}

test('offline snapshot restores edit identity, attachments, chain-specific fields and PATCH dirtiness', () => {
  const d = edit()
  d.switchChain('b', choices)
  d.chain.tags = ['second']
  d.setPlaceName('窗前')
  const raw = JSON.stringify(d.snapshot('alice', choices, {}, [photo], 0, [{ id: 'second', name: '散步' }]))
  assert.ok(!raw.includes('secret.test'))
  const data = decodeDraft(raw, 'alice')
  const local = new Draft()
  local.restore(data)
  assert.equal(local.original.id, 'edit')
  assert.equal(data.tags[0].name, '散步')
  assert.equal(local.chainId, 'b')
  assert.deepEqual(local.retained.map(row => row.id), ['old'])
  assert.deepEqual(local.body({}, 2, false), d.body({}, 2, false))
  local.switchChain('a', choices)
  assert.deepEqual(local.chain.tags, ['t'])
  assert.equal(local.chain.payload.custom_label, '开始')
  assert.equal(local.body({}, 2, false).personIds, undefined)
  assert.equal(local.body({}, 2, false).happenedAt, undefined)
  assert.equal(local.mediaTouched, true)
  assert.deepEqual(data.files, [photo])
})

test('reject cross-account, corrupt and out-of-sandbox snapshots and inbound attachment references', () => {
  const raw = encode(edit())
  assert.throws(() => decodeDraft(raw, 'bob'))
  assert.throws(() => decodeDraft(raw, ''))
  assert.throws(() => decodeDraft('{', 'alice'))
  assert.throws(() => decodeDraft(raw.replace(photo.name, '../bob/some.jpg'), 'alice'))
  assert.throws(() => decodeDraft(raw.replace('"edit"', '"../evil"'), 'alice'))
  assert.throws(() => decodeDraft(raw, 'alice', true))
  assert.throws(() => exportDraft(raw, 'bob'))
})

test('continuation retains content, manual coordinates and time, but never local files or signed media URLs', async () => {
  const draft = new Draft()
  draft.switchChain('a', choices)
  draft.content = '端午'
  draft.type = 'media'
  draft.setPlaceName('老家')
  await draft.position('tap', async () => ({ lat: 12, lng: 3 }), async () => null)
  draft.setWall(Date.UTC(2020, 5, 9), true)
  const raw = exportDraft(encode(draft), 'alice')
  assert.ok(!raw.includes(photo.name))
  const data = decodeDraft(raw, 'alice', true)
  assert.deepEqual(data.files, [])
  assert.equal(data.missing, 1)
  const restored = new Draft()
  restored.restore(data)
  restored.setWall(Date.UTC(2021, 5, 15), false)
  assert.equal(restored.wall, draft.wall)
  assert.deepEqual(restored.body({}, 1, false), draft.body({}, 1, false))
})

test('gallery import accepts plain text, one video or nine photos, rejects mixed and private paths', () => {
  const photo = { kind: 'image', value: 'file://media/Photo/243/IMG_0001.jpg' }
  const video = { kind: 'video', value: 'file://media/Photo/251/movie.mp4' }
  const text = { kind: 'text', value: '附言' }
  assert.deepEqual(importSelection([text, photo]), { content: '附言', type: 'media', uris: [photo.value] })
  assert.equal(importSelection([video]).type, 'video')
  assert.equal(importSelection([text]).type, 'text')
  assert.throws(() => importSelection([video, photo]))
  assert.throws(() => importSelection(Array(10).fill(photo)))
  for (const value of ['file:///data/private/key', 'file://media/../vault', 'file://media/%2e%2E/a', 'https://remote', 'file://other/c']) {
    assert.throws(() => importSelection([{ kind: 'image', value }]))
  }
})

test('EXIF from original selection survives JPEG rejection and resolves first date and point independently', () => {
  const coords = { lat: 20, lng: 39 }
  assert.deepEqual(firstExif([{ wall: 20 }, { wall: 32, coords }, { coords: { lat: 1, lng: 1 } }]), { wall: 20, coords })
})

test('retry only transient upload failures, stop when session changes, at most three fresh tickets', async () => {
  let tries = 0
  const attempt = async () => {
    tries++
    if (tries < 3) throw new Error('NETWORK_ERROR')
    return 'done'
  }
  assert.equal(await retryTransfer(attempt, () => true), 'done')
  assert.equal(tries, 3)
  tries = 0
  await assert.rejects(retryTransfer(attempt, () => false))
  assert.equal(tries, 1)
  tries = 0
  await assert.rejects(retryTransfer(async () => { tries++; throw new Error('MEDIA_INVALID') }, () => true))
  assert.equal(tries, 1)
  tries = 0
  await assert.rejects(retryTransfer(async () => { tries++; throw new Error('NETWORK_ERROR') }, () => true))
  assert.equal(tries, 3)
})

test('reject invalid numeric and coordinate metadata before displaying a transferred draft', () => {
  const transfer = JSON.parse(exportDraft(encode(edit()), 'alice'))
  transfer.coords = { lat: '45', lng: '17' }
  assert.throws(() => decodeDraft(JSON.stringify(transfer), 'alice', true))
  delete transfer.coords
  transfer.original.happenedTzOffset = '99'
  assert.throws(() => decodeDraft(JSON.stringify(transfer), 'alice', true))
})

test('a 503 receives a fresh upload attempt, a 403 does not', async () => {
  let tries = 0
  const send = async () => {
    if (++tries < 3) throw new Error('UPLOAD_FAILED')
    return 'ok'
  }
  assert.equal(await retryTransfer(send, () => true, () => 503), 'ok')
  tries = 0
  await assert.rejects(retryTransfer(send, () => true, () => 403))
  assert.equal(tries, 1)
})

test('handoff projects only the active edit and omits roles, unrelated selections, private URL fields and credentials', () => {
  const d = edit()
  const data = JSON.parse(encode(d))
  data.accessToken = 'demo-access'
  data.fields.people[0].avatarUrl = 'https://secret.example/test?X-Amz-Signature=demo'
  data.retained[0].url = 'file:///private/row'
  data.tags = [{ id: 't', name: '保留' }, { id: 'unused', name: '隐藏' }]
  data.original.privateNotes = 'private-notes'
  data.other = [{ id: 'b', fields: { ...data.fields, payload: { note: '未选择' } } }]
  const raw = exportDraft(JSON.stringify(data), 'alice')
  assert.doesNotMatch(raw, /myRole|secret.example|file:\/\/|permissions|隐藏|旅行|demo-access|private-notes|未选择/)
  const resumed = decodeDraft(raw, 'alice', true)
  assert.equal(resumed.original.id, 'edit')
  assert.equal(resumed.fields.payload.custom_label, '开始')
  assert.equal(resumed.tags[0].name, '保留')
  for (const content of ['file:///private/foo', 'https://store.test/object?X-Amz-Signature=some-signature']) {
    assert.throws(() => exportDraft(JSON.stringify({ ...data, content }), 'alice'))
    assert.throws(() => decodeDraft(JSON.stringify({ ...resumed, content }), 'alice', true))
  }
})
