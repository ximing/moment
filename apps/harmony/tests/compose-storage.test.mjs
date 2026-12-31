import assert from 'node:assert/strict'
import * as fs from 'node:fs'
import { randomUUID } from 'node:crypto'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import test from 'node:test'
import { pathToFileURL } from 'node:url'
import { stripTypeScriptTypes } from 'node:module'
import * as model from '../entry/src/main/ets/compose/Draft.ts'

// Run both non-UI ArkTS modules against private, real temporary files.
// Replace only kit imports. No production endpoints or platform permissions.
function loadModule(file, dependencies) {
  const source = fs.readFileSync(new URL('../entry/src/main/ets/compose/' + file + '.ets', import.meta.url), 'utf8')
  const names = Array.from(source.matchAll(/^export (?:async )?(?:function|class) (\w+)/gm), m => m[1])
  const body = source.replace(/^import .*$/gm, '').replace(/^export \{.*$/gm, '').replace(/^export /gm, '')
  const run = Function(...Object.keys(dependencies), stripTypeScriptTypes(body) + '\nreturn { ' + names.join(', ') + ' }')
  return run(...Object.values(dependencies))
}

function harness(t) {
  const dir = fs.mkdtempSync(join(tmpdir(), 'compose-test-'))
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }))
  const api = { userId: 'alice', epoch: 1 }
  const store = new Map()
  const AppStorage = { setOrCreate: (key, val) => store.set(key, val), get: key => store.get(key) }
  const fileIo = {
    OpenMode: { CREATE: 1, WRITE_ONLY: 2, TRUNC: 4, READ_ONLY: 0 },
    openSync: path => ({ fd: fs.openSync(path, 'w') }),
    writeSync: (fd, bytes) => fs.writeSync(fd, new Uint8Array(bytes)),
    fsyncSync: fs.fsyncSync, closeSync: file => fs.closeSync(file.fd),
    mkdirSync: (path, recursive) => fs.mkdirSync(path, { recursive }), rmdirSync: fs.rmdirSync,
    unlinkSync: fs.unlinkSync, renameSync: fs.renameSync, accessSync: fs.existsSync, statSync: fs.statSync,
    readTextSync: path => fs.readFileSync(path, 'utf8'), listFileSync: fs.readdirSync,
    open: async path => ({ fd: fs.openSync(path, 'r') }), close: async f => fs.closeSync(f.fd),
    copyFile: async (fd, path) => fs.writeFileSync(path, fs.readFileSync(fd))
  }
  const imports = {
    ...model, api, AppStorage, context: () => ({ filesDir: dir }), fileIo,
    fileUri: { getUriFromPath: path => pathToFileURL(path).href },
    util: { TextEncoder: class { encodeInto(value) { return new TextEncoder().encode(value) } }, generateRandomUUID: randomUUID },
    removeAsset: () => {}
  }
  const fresh = () => loadModule('Local', imports)
  const local = fresh()
  const notifications = []
  const Nav = { stack: [], open(page, id, extra) { this.stack.push({ page, id, extra }) } }
  let accepted = true
  let confirmCalls = 0
  const bridge = loadModule('Bridge', {
    ...imports, ...local, Nav,
    confirmAction: async () => { confirmCalls++; return accepted },
    errorText: e => e.message,
    toast: title => notifications.push(title),
    systemShare: { getSharedData: async want => ({ getRecords: () => want.records }) },
    uniformTypeDescriptor: {
      getTypeDescriptor: type => (type === 'unknown.vendor' ? null : { belongsTo: expected => type === expected }),
      UniformDataType: { PLAIN_TEXT: 'text', TEXT: 'general.text', HYPERLINK: 'general.hyperlink', IMAGE: 'image', VIDEO: 'video' }
    }
  })
  return {
    api, dir, store, fresh, local, bridge, Nav, notifications, fileIo,
    decline: () => { accepted = false },
    accept: () => { accepted = true },
    confirmCount: () => confirmCalls
  }
}

function snapshot(owner, files = []) {
  const draft = new model.Draft()
  draft.chainId = 'chain'
  draft.content = '朝辞白帝彩云间 🛶'
  draft.type = files.length ? 'media' : 'text'
  return draft.snapshot(owner, [], {}, files, 0)
}

test('persist a private photo, reload in a fresh instance, survive torn writes and remove discarded media', async t => {
  const { local, fresh, dir, fileIo } = harness(t)
  const path = join(dir, 'moment-' + randomUUID() + '.jpg')
  fs.writeFileSync(path, 'photo')
  const item = await local.persistAsset('alice', 1, { kind: 'image', size: 5, path, mime: 'image/jpeg' })
  const data = snapshot('alice', [local.descriptor('alice', item)])
  local.writeDraft(data, true)
  const second = fresh()
  const saved = second.readDraft('alice')
  assert.equal(saved.content, data.content)
  assert.equal(second.reopen('alice', saved.files[0]).path, item.path)
  assert.ok(!fs.existsSync(path))
  assert.ok(fs.existsSync(item.path))
  const write = fileIo.writeSync
  fileIo.writeSync = () => 0
  assert.throws(() => local.writeDraft(snapshot('alice'), true))
  assert.equal(second.readDraft('alice').files.length, 1)
  assert.ok(fs.existsSync(item.path))
  fileIo.writeSync = write
  local.writeDraft(snapshot('alice'), true)
  assert.ok(!fs.existsSync(item.path))
  assert.equal(second.readDraft('alice').files.length, 0)
})

test('video is copied from a borrowed location; a logout never deletes the picker original or another account', async t => {
  const { bridge, api, dir, local } = harness(t)
  const path = join(dir, 'camera.mp4')
  fs.writeFileSync(path, 'movie')
  const video = await local.persistAsset('alice', 1, { kind: 'video', size: 5, seconds: 1, path, mime: 'video/mp4' })
  const data = snapshot('alice', [local.descriptor('alice', video)])
  data.type = 'video'
  local.writeDraft(data, true)
  assert.notEqual(video.path, path)
  assert.equal(fs.readFileSync(video.path, 'utf8'), 'movie')
  api.userId = 'bob'
  api.epoch++
  assert.ok(!local.hasDraft())
  assert.equal(local.readDraft('alice'), undefined)
  assert.equal(local.reopen('alice', data.files[0]), undefined)
  assert.throws(() => local.writeDraft(data, true))
  local.writeDraft(snapshot('bob'), true)
  bridge.clearDraft('alice')
  assert.ok(!fs.existsSync(video.path))
  assert.ok(fs.existsSync(path))
  assert.ok(local.hasDraft())
  bridge.clearDraft('bob')
  assert.ok(!local.hasDraft())
})

test('only trusted continuation can restore metadata, and only for the signed-in account', async t => {
  const { api, Nav, bridge, local, notifications } = harness(t)
  const data = snapshot('alice')
  local.writeDraft(data, true)
  const parameters = {}
  Nav.open('compose', 'chain', '')
  assert.equal(bridge.exportCompose(parameters), false)
  bridge.ComposeLifecycle.flush = () => true
  assert.ok(bridge.exportCompose(parameters))
  Nav.stack = []
  assert.equal(bridge.receiveCompose({ parameters }), false)
  api.userId = 'bob'
  assert.ok(bridge.receiveCompose({ parameters }, true))
  assert.ok(await bridge.deliverCompose())
  assert.equal(bridge.takeLaunch(), undefined)
  assert.match(notifications.at(-1), /账号/)
  api.userId = 'alice'
  assert.ok(bridge.receiveCompose({ parameters }, true))
  assert.ok(await bridge.deliverCompose())
  assert.equal(bridge.takeLaunch().resume.content, data.content)
  assert.equal(bridge.takeLaunch(), undefined)
})

test('sharing opens compose directly when no draft exists, prompts before replacing an existing draft, and rejects private or stale shares', async t => {
  const { api, Nav, bridge, local, decline, accept, confirmCount } = harness(t)
  const action = 'ohos.want.action.sendData'
  const records = [
    { utd: 'image', uri: 'file://media/Photo/123/photo.jpg' },
    { utd: 'video', uri: 'file://media/Photo/124/clip.mp4' }
  ]
  assert.ok(bridge.receiveCompose({ action, records }))
  assert.equal(bridge.isDirectSharePending(), true)
  Nav.guard = () => true
  assert.equal(await bridge.deliverCompose(), false)
  Nav.guard = undefined
  assert.ok(await bridge.deliverCompose())
  assert.equal(confirmCount(), 0)
  const first = bridge.takeLaunch()
  assert.equal(first.share.type, 'media')
  assert.deepEqual(first.share.uris, [records[0].uri, records[1].uri])
  assert.equal(Nav.stack.at(-1).page, 'compose')

  // When ComposePage is already open, live share delivers directly to ComposeLifecycle.receiveShare.
  let liveReceived = null
  bridge.ComposeLifecycle.receiveShare = async sel => { liveReceived = sel; return true }
  assert.ok(bridge.receiveCompose({ action: '', records: [{ utd: 'unknown.vendor', uri: 'file://media/Photo/125/pic.heic' }] }, false, true))
  assert.ok(await bridge.deliverCompose())
  assert.deepEqual(liveReceived.media, [{ kind: 'image', uri: 'file://media/Photo/125/pic.heic' }])
  bridge.ComposeLifecycle.receiveShare = undefined
  Nav.stack = []

  // Reject private path.
  bridge.receiveCompose({ action, records: [{ utd: 'image', uri: 'file:///data/private' }] })
  assert.ok(await bridge.deliverCompose())
  assert.equal(bridge.takeLaunch(), undefined)

  // Reject cross-account share.
  bridge.receiveCompose({ action, records })
  api.userId = 'bob'
  assert.ok(await bridge.deliverCompose())
  assert.equal(bridge.takeLaunch(), undefined)

  // Existing local draft requires user confirmation before replacing.
  api.userId = 'alice'
  local.writeDraft(snapshot('alice'), true)
  decline()
  bridge.receiveCompose({ action, records })
  assert.ok(await bridge.deliverCompose())
  assert.equal(confirmCount(), 1)
  assert.equal(bridge.takeLaunch(), undefined)
  assert.deepEqual(Nav.stack, [])

  accept()
  bridge.receiveCompose({ action, records })
  assert.ok(await bridge.deliverCompose())
  assert.equal(confirmCount(), 2)
  assert.equal(bridge.takeLaunch().share.uris.length, 2)
  assert.equal(Nav.stack.at(-1).page, 'compose')
})

test('do not claim an editor was saved when an unavailable file service silently drops a rename', t => {
  const { local, fileIo } = harness(t)
  fileIo.renameSync = () => {}
  assert.throws(() => local.writeDraft(snapshot('alice'), true))
  assert.equal(local.hasDraft(), false)
})

test('a delayed share cannot open after a session switch, dismissal or unsupported continuation', async t => {
  const { api, bridge, Nav } = harness(t)
  const want = { action: 'ohos.want.action.sendData', records: [{ utd: 'text', content: '旧消息' }] }
  assert.equal(bridge.receiveCompose({}, true), false)
  bridge.receiveCompose(want)
  const first = bridge.deliverCompose()
  bridge.dismissCompose()
  assert.equal(await first, false)
  bridge.receiveCompose(want)
  const second = bridge.deliverCompose()
  api.epoch++
  api.userId = 'bob'
  assert.equal(await second, false)
  assert.ok(await bridge.deliverCompose())
  assert.equal(bridge.takeLaunch(), undefined)
  assert.deepEqual(Nav.stack, [])
})

// Supplemental on-device offline check for the unmocked Share Kit entry.
// Use an already signed-in test profile, enable airplane mode, then share two
// non-sensitive photos from Gallery to Moment. Cancel the first import and
// confirm the old draft is still readable. Repeat and accept. Keep the draft,
// stop the app and reopen it from the launcher. Check both previews and the
// chain selection before discarding. Repeat with one video. Signing out should
// clear the draft without deleting anything from Gallery. No publish required.

test('aborting a partial gallery import releases staged files and preserves the previous draft', async t => {
  const { local, dir } = harness(t)
  local.writeDraft(snapshot('alice'), true)
  const path = join(dir, 'moment-' + randomUUID() + '.jpg')
  fs.writeFileSync(path, 'test')
  const item = await local.persistAsset('alice', 1, { kind: 'image', size: 4, path, mime: 'image/jpeg' })
  local.discardStaged('alice', item)
  assert.ok(!fs.existsSync(item.path))
  assert.equal(local.readDraft('alice').content, snapshot('alice').content)
})
