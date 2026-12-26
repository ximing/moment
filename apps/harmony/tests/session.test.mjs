import test from 'node:test'
import assert from 'node:assert/strict'
import { Session, RequestError, response } from '../entry/src/main/ets/core/Session.ts'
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
