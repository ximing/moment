import test from 'node:test'
import assert from 'node:assert/strict'
import { Session, RequestError, response } from '../entry/src/main/ets/core/Session.ts'
import {
  ASSET_SECRET_LIMIT,
  chunkAlias,
  clearVaultValue,
  readVaultValue,
  writeVaultValue
} from '../entry/src/main/ets/core/VaultCodec.ts'
import { noticeTarget } from '../entry/src/main/ets/core/Model.ts'
import { readFileSync } from 'node:fs'

const make = user => JSON.stringify({user:{id:user,nickname:user,email:'demo@example.com',avatarUrl:null},
  tokens:{accessToken:'access' + user,refreshToken:'refresh' + user}})

function setup(handler) {
  const state = { cache:'', log:[], changes:[] }
  const store = {
    read:()=>state.cache,
    write:(s)=>{state.cache=s},
    clear:()=>{state.cache=''}
  }
  const api = new Session(store, async(method,path,token,body) => {
    state.log.push({method,path,token,body})
    if (path === '/api/auth/login') return make('A')
    return handler(method,path,token,body)
  }, user=>{
    if (user) assert.equal(JSON.parse(state.cache).user.id,user.id)
    state.changes.push(user?.id)
  })
  return {api,state,store}
}
const rejected = () => { throw new RequestError(401,'UNAUTHORIZED') }

test('registration trims the name, lowercases the email and stores before publishing',async()=>{
  const {api,state} = setup(()=>make('A'))
  await api.login(' A@B.CN ','12345678','  A  ')
  assert.deepEqual(state.log[0],{method:'POST',path:'/api/auth/register',token:'',
    body:{email:'a@b.cn',password:'12345678',nickname:'A'}})
  assert.equal(state.changes[0],'A')
  api.logout()
  assert.equal(state.cache,'')
  assert.equal(api.userId,'')
  assert.equal(state.log[1].body.refreshToken,'refreshA')
})
test('concurrent expired requests refresh once and replay their original PATCH bodies',async()=>{
  const {api,state} = setup(async(method,path,token,body)=>{
    if (path.endsWith('refresh')) {
      assert.deepEqual(body,{refreshToken:'refreshA'})
      assert.equal(token,'')
      await new Promise(r=>setTimeout(r,2))
      return make('B')
    }
    if (token==='accessA') rejected()
    return JSON.stringify(body)
  })
  await api.login('a','p')
  const jobs = Array.from({length:12},(_,i)=>api.patch('/api/moments/'+i,{id:i}))
  const result = await Promise.all(jobs)
  assert.deepEqual(result.map(row=>row.id),Array.from({length:12},(_,i)=>i))
  assert.equal(state.log.filter(item=>item.path.endsWith('refresh')).length,1)
  assert.equal(await api.recover('accessA',api.epoch),'accessB')
})
test('a late refresh after logout cannot resurrect credentials or replay writes',async()=>{
  const waiting=Promise.withResolvers()
  const {api,state}=setup((method,path)=> path.endsWith('refresh') ? waiting.promise : rejected())
  await api.login('a','p')
  const pending=api.post('/api/chains',{})
  await new Promise(r=>setImmediate(r))
  api.clear()
  waiting.resolve(make('B'))
  await assert.rejects(pending)
  assert.equal(state.cache,'')
  assert.equal(state.log.filter(row=>row.path==='/api/chains').length,1)
})
test('transient and forbidden responses preserve the session, invalid refresh and repeated 401 clear it',async()=>{
  for (const scenario of ['403','offline','stale','second']) {
    const {api,state}=setup((method,path)=>{
      if (scenario==='403') throw new RequestError(403,'CHAIN_ROLE_INSUFFICIENT')
      if (path.endsWith('refresh')) {
        if (scenario==='offline') throw new Error('NETWORK_ERROR')
        if (scenario==='second') return make('B')
      }
      rejected()
    })
    await api.login('a','p')
    await assert.rejects(api.get('/api/feed'))
    assert.equal(!!state.cache,['403','offline'].includes(scenario))
  }
})
test('auth API does not send tokens to foreign hosts, empty 204 and error envelopes are handled',async()=>{
  const {api,state}=setup(()=>response(204,''))
  await api.login('a','p')
  await assert.rejects(api.get('https://example.test/'))
  assert.equal(state.log.length,1)
  assert.equal(await api.delete('/api/agent/threads/one'),undefined)
  assert.throws(()=>response(409,'{"error":{"code":"TAG_EXISTS"}}'),/TAG_EXISTS/)
  assert.throws(()=>response(502,'bad gateway'),/HTTP_502/)
})
test('notification targets understand nested and legacy payloads, invite requires acceptance',()=>{
  assert.equal(noticeTarget({type:'invite.created',payload:{data:{inviteToken:'abc'},chainId:'one'}}).page,'invite')
  assert.equal(noticeTarget({payload:{momentId:'two',chainId:'one'}}).id,'two')
  assert.equal(noticeTarget({payload:{data:{chainId:'one'}}}).page,'chain')
  assert.equal(noticeTarget({payload:{}}),null)
})
test('bundled assistant Markdown parser matches RN and never promotes script URIs',async()=>{
  const rn=readFileSync(new URL('../../app/src/agent/markdown.ts',import.meta.url),'utf8')
  assert.equal(readFileSync(new URL('../entry/src/main/ets/core/Markdown.ts',import.meta.url),'utf8'),rn)
  const {parseAgentMarkdown}=await import('../entry/src/main/ets/core/Markdown.ts')
  const [parsed]=parseAgentMarkdown('javascript:bad **内容** moment:12345678-abcd-abcd-abcd-123456789012')
  assert.deepEqual(parsed.inlines.filter(v=>v.type==='link').map(v=>v.kind),['moment'])
})

test('validation issues produce unique actionable hints and never leak service text',async()=>{
  const { validationHint } = await import('../entry/src/main/ets/core/Errors.ts')
  function hint(details) {
    try {
      response(400,JSON.stringify({error:{code:'VALIDATION_ERROR',details}}))
      assert.fail('expected a validation error')
    } catch (err) {
      assert.equal(err.message,'VALIDATION_ERROR')
      return validationHint(err.details)
    }
  }
  assert.equal(hint([{path:['mediaIds',0]},{path:['mediaIds',1]},{path:['place','name']}]),
    '图片或视频需要重新选；地点需要改一下')
  assert.equal(hint([{code:'unrecognized_keys',keys:['chainId']}]),'换链这一步线上服务还没更新，时刻先留在原来的链上')
  assert.equal(hint([{message:'CONTENT_REQUIRED',path:['content']}]),'先写一句此刻吧')
  for (const bad of [undefined,null,{},[null,{},'x',{message:'internal details',path:['constructor']},{message:'toString'}]]) {
    assert.equal(hint(bad),'有些内容需要改一改')
  }
})

test('only transient failures may retain a previously authorized page',async()=>{
  const { transientFailure } = await import('../entry/src/main/ets/core/Session.ts')
  for(const code of [408,429,500,502,503]) assert.equal(transientFailure(new RequestError(code,'HTTP_'+code)),true)
  assert.equal(transientFailure(new Error('NETWORK_ERROR')),true)
  for(const code of [400,401,403,404,410]) assert.equal(transientFailure(new RequestError(code,'HTTP_'+code)),false)
  assert.equal(transientFailure(new Error('UNAUTHORIZED')),false)
})

test('expired credentials flush drafts under the previous identity, only voluntary logout requests deletion',async()=>{
  const {api}=setup(rejected)
  const seen=[]
  api.beforeClear=(owner,explicit)=>seen.push([owner,explicit,api.userId,api.epoch])
  await api.login('a@b.cn','password')
  const epoch=api.epoch
  await assert.rejects(api.get('/api/chains'))
  assert.deepEqual(seen,[['A',false,'A',epoch]])
  await api.login('a@b.cn','password')
  api.logout()
  assert.equal(seen[1][1],true)
  assert.equal(api.userId,'')
})
test('a failed best-effort draft flush cannot block clearing credentials',async()=>{
  const {api,state}=setup(rejected)
  await api.login('a@b.cn','password')
  api.beforeClear=()=>{ throw new Error('storage unavailable') }
  api.logout()
  assert.equal(state.cache,'')
  assert.equal(api.userId,'')
})

test('persisted session strips presigned avatar URLs and extra server fields while keeping avatar in memory',async()=>{
  const signedAvatar = 'https://moment-bucket.oss-cn-beijing.aliyuncs.com/uploads/users/' +
    '11111111-2222-3333-4444-555555555555/avatar/66666666-7777-8888-9999-aaaaaaaaaaaa.jpg?' +
    'X-Amz-Algorithm=AWS4-HMAC-SHA256&X-Amz-Content-Sha256=UNSIGNED-PAYLOAD&' +
    'X-Amz-Credential=LTAI5tDemoAccessKeyId%2F20261226%2Foss-cn-beijing%2Fs3%2Faws4_request&' +
    'X-Amz-Date=20261226T164000Z&X-Amz-Expires=518400&' +
    'X-Amz-Signature=' + 'a'.repeat(64) + '&X-Amz-SignedHeaders=host&response-content-type=image%2Fjpeg&x-id=GetObject'
  const rawLogin = JSON.stringify({
    user: {
      id: '11111111-2222-3333-4444-555555555555',
      email: 'morningxm@hotmail.com',
      nickname: '席铭',
      avatarColor: 'sage',
      avatarIcon: 'sun',
      avatarUrl: signedAvatar,
      avatarExpiresAt: '2027-01-01T16:40:00.000Z',
      createdAt: '2026-05-01T00:00:00.000Z'
    },
    tokens: {
      accessToken: 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.' + 'x'.repeat(120) + '.' + 'y'.repeat(43),
      refreshToken: 'r'.repeat(64),
      expiresIn: 900
    }
  })
  assert.ok(Buffer.byteLength(rawLogin, 'utf8') > ASSET_SECRET_LIMIT)

  let writes = 0
  let saved = ''
  const published = []
  const store = {
    read: () => saved,
    write: s => {
      assert.ok(Buffer.byteLength(s, 'utf8') <= ASSET_SECRET_LIMIT)
      writes++
      saved = s
    },
    clear: () => { saved = '' }
  }
  const api = new Session(store, async (_method, path) => {
    if (path === '/api/auth/login') return rawLogin
    if (path === '/api/auth/me') return JSON.stringify({
      id: '11111111-2222-3333-4444-555555555555',
      email: 'morningxm@hotmail.com',
      nickname: '席铭',
      avatarUrl: signedAvatar + '&v=2'
    })
    throw new Error('unexpected ' + path)
  }, user => published.push(user))

  await api.login('morningxm@hotmail.com', 'secret')
  assert.equal(writes, 1)
  assert.equal(published.at(-1).avatarUrl, signedAvatar)
  const stored = JSON.parse(saved)
  assert.equal(stored.user.avatarUrl, null)
  assert.equal(Object.hasOwn(stored.user, 'avatarExpiresAt'), false)
  assert.equal(Object.hasOwn(stored.tokens, 'expiresIn'), false)

  // Updating only avatarUrl refreshes memory without rewriting secure storage.
  api.update({
    id: '11111111-2222-3333-4444-555555555555',
    email: 'morningxm@hotmail.com',
    nickname: '席铭',
    avatarUrl: signedAvatar + '&v=avatar'
  })
  assert.equal(writes, 1)
  assert.equal(published.at(-1).avatarUrl, signedAvatar + '&v=avatar')

  // Updating nickname persists compactly and preserves avatarUrl in memory.
  api.update({
    id: '11111111-2222-3333-4444-555555555555',
    email: 'morningxm@hotmail.com',
    nickname: '席铭新昵称',
    avatarUrl: signedAvatar + '&v=nick'
  })
  assert.equal(writes, 2)
  assert.equal(JSON.parse(saved).user.nickname, '席铭新昵称')
  assert.equal(JSON.parse(saved).user.avatarUrl, null)
  assert.equal(published.at(-1).avatarUrl, signedAvatar + '&v=nick')

  // Cold restore loads compact session and refreshes avatarUrl via /api/auth/me.
  const restored = new Session(store, async (_method, path) => {
    assert.equal(path, '/api/auth/me')
    return JSON.stringify({
      id: '11111111-2222-3333-4444-555555555555',
      email: 'morningxm@hotmail.com',
      nickname: '席铭新昵称',
      avatarUrl: signedAvatar + '&v=restored'
    })
  }, user => published.push(user))
  restored.restore()
  assert.equal(published.at(-1).avatarUrl, null)
  await new Promise(r => setImmediate(r))
  assert.equal(published.at(-1).avatarUrl, signedAvatar + '&v=restored')
})

test('vault codec enforces the 1024-byte AssetStore secret cap via transparent UTF-8 chunking',()=>{
  const entries = new Map()
  const encoder = new TextEncoder()
  const decoder = new TextDecoder()
  const codec = {
    encode: text => encoder.encode(text),
    decode: bytes => decoder.decode(bytes)
  }
  const slot = {
    get: alias => entries.get(alias) ?? null,
    put: (alias, value) => {
      assert.ok(value.byteLength >= 1 && value.byteLength <= ASSET_SECRET_LIMIT,
        `secret ${alias} exceeded AssetStore limit: ${value.byteLength}`)
      entries.set(alias, new Uint8Array(value))
    },
    remove: alias => { entries.delete(alias) }
  }
  const base = 'moment.session.v1'

  // Compact payload stays in a single entry for backwards compatibility.
  writeVaultValue(slot, codec, base, '{"ok":true}')
  assert.deepEqual([...entries.keys()], [base])
  assert.equal(readVaultValue(slot, codec, base), '{"ok":true}')

  // Oversized multi-byte UTF-8 payload splits cleanly across <=1024B entries and round-trips.
  const large = JSON.stringify({ note: '时刻🌟'.repeat(320) })
  assert.ok(encoder.encode(large).byteLength > ASSET_SECRET_LIMIT * 2)
  writeVaultValue(slot, codec, base, large)
  assert.ok(entries.has(chunkAlias(base, 0)))
  assert.ok(entries.has(chunkAlias(base, 1)))
  assert.equal(readVaultValue(slot, codec, base), large)

  // Shrinking back to a single-slot payload removes obsolete chunks.
  writeVaultValue(slot, codec, base, '{"small":1}')
  assert.deepEqual([...entries.keys()], [base])
  assert.equal(readVaultValue(slot, codec, base), '{"small":1}')

  // Clear removes both manifest and all chunks.
  writeVaultValue(slot, codec, base, large)
  clearVaultValue(slot, codec, base)
  assert.equal(entries.size, 0)
  assert.equal(readVaultValue(slot, codec, base), '')
})

test('a local password is only submitted after explicit confirmation of linking', async () => {
  const {api,state} = setup(async (method,path,token,body) => {
    assert.equal(path,'/api/auth/oidc/mobile-exchange')
    assert.equal(token,'')
    if (!body.localPassword) throw new RequestError(409,'OIDC_LINK_REQUIRED')
    return make('A')
  })
  await assert.rejects(api.exchangeSignIn('01234567','v',''),/OIDC_LINK_REQUIRED/)
  assert.equal(api.userId,'')
  assert.deepEqual(state.log[0].body,{code:'01234567',verifier:'v'})
  await api.exchangeSignIn('01234567','v','password')
  assert.equal(api.userId,'A')
  assert.equal(state.log[1].body.localPassword,'password')
})

test('cross-process token rotation in AssetStore is adopted without logging out the main process', async () => {
  // Case 1: Sibling ShareExtensionAbility rotated tokens before main process hit 401.
  const rotatedByExtension = JSON.stringify({
    user: { id: 'A', nickname: 'A', email: 'demo@example.com', avatarUrl: null },
    tokens: { accessToken: 'accessExt1', refreshToken: 'refreshExt1' }
  })
  const { api, state, store } = setup(async (_method, path, token) => {
    if (path === '/api/auth/refresh') throw new Error('should not call refresh when store already rotated')
    if (token === 'accessA') rejected()
    if (token === 'accessExt1') return JSON.stringify({ ok: true })
    rejected()
  })
  await api.login('a', 'p')
  store.write(rotatedByExtension)
  assert.deepEqual(await api.get('/api/feed'), { ok: true })
  assert.equal(api.userId, 'A')
  assert.equal(api.access, 'accessExt1')
  assert.equal(state.log.filter(row => row.path === '/api/auth/refresh').length, 0)

  // Case 2: Sibling rotated tokens while main process /api/auth/refresh was in flight and got 401.
  const rotatedDuringRefresh = JSON.stringify({
    user: { id: 'A', nickname: 'A', email: 'demo@example.com', avatarUrl: null },
    tokens: { accessToken: 'accessExt2', refreshToken: 'refreshExt2' }
  })
  const second = setup(async (_method, path, token) => {
    if (path === '/api/auth/refresh') {
      second.store.write(rotatedDuringRefresh)
      rejected()
    }
    if (token === 'accessA') rejected()
    if (token === 'accessExt2') return JSON.stringify({ recovered: true })
    rejected()
  })
  await second.api.login('a', 'p')
  assert.deepEqual(await second.api.get('/api/feed'), { recovered: true })
  assert.equal(second.api.userId, 'A')
  assert.equal(second.api.access, 'accessExt2')
})
