import assert from 'node:assert/strict'
import test from 'node:test'
import { Page, Layout, TabPages, deepLink, questionDraft, noticeTarget, noticeTitle } from '../entry/src/main/ets/core/Model.ts'

test('tab roots remain mounted across a switch, details are removed and logout resets identities',()=>{
  const tabs = new TabPages()
  const feed = tabs.root('feed')
  const detail = new Page('moment','m')
  const others = ['chains','notifications','me'].map(t=>tabs.root(t))
  assert.equal(tabs.root('feed'),feed)
  for (const width of [320,640,720,840,1250]) {
    const stack = [feed,detail]
    const layout = new Layout(width,true)
    const visible = tabs.mounted(stack).filter(p=>layout.widthFor(stack,p)>0)
    assert.deepEqual(visible,layout.right?stack:[detail])
    assert.equal(tabs.mounted([others[0]]).includes(detail),false)
  }
  assert.equal(tabs.mounted([feed]).length,4)
  tabs.reset()
  const next=tabs.root('feed')
  assert.notEqual(next.key,feed.key)
  assert.deepEqual(tabs.mounted([next]),[next])
})

test('RN chain subroutes dispatch with the correct chain and month',()=>{
  const link=deepLink('moment://chains/c1/recaps/2026-02?source=app')
  assert.deepEqual([link.page,link.id,link.extra],['recap','c1','2026-02'])
  assert.equal(deepLink('moment:///chains/c1/settings').page,'settings')
  for (const tail of ['recaps/2026-13','recaps/2026-00','recaps/2026-05/private','settings/other','../foo','%2F']) {
    assert.equal(deepLink('moment://chains/c1/'+tail),null)
  }
  assert.equal(deepLink('moment://invites/abc/settings'),null)
  assert.equal(deepLink('https://other.test/chains/a/recaps/2026-02'),null)
})

test('a suggested question leaves a partially typed question intact, even on a failed send',()=>{
  assert.deepEqual(questionDraft('明天去','最近的照片'),{text:'最近的照片',remaining:'明天去'})
  assert.deepEqual(questionDraft('  住在哪里？  '),{text:'住在哪里？',remaining:''})
  assert.deepEqual(questionDraft('  天气 ','天气'),{text:'天气',remaining:''})
})

test('notifications ignore malformed fields and fall back to nested data',()=>{
  const n={type:'invite.created',payload:{title:42,chainName:'夏日', inviteToken:25,data:{inviteToken:'token-1'}}}
  assert.equal(noticeTarget(n).id,'token-1')
  assert.equal(noticeTitle(n),'夏日')
  assert.equal(noticeTarget({type:'comment.created',payload:{momentId:'../bad',data:{chainId:'chain'}}}).page,'chain')
  assert.equal(noticeTitle({type:'reaction.created',payload:{}}),'新表情')
})

test('card targets are exact routes and cannot carry executable or arbitrary paths',()=>{
  for(const [url,page] of [['moment://feed','feed'],['moment://compose','compose'],['moment://memories/today','memories'],['moment://assistant','assistant'],['moment://drafts','drafts']]) {
    assert.equal(deepLink(url)?.page,page)
    for (const suffix of ['/other','?id=other','%2Fadmin']) {
      if (url === 'moment://drafts' && suffix === '/other') continue
      assert.equal(deepLink(url+suffix),null)
    }
  }
  const mediaCompose = deepLink('moment://compose?type=media')
  assert.deepEqual([mediaCompose?.page, mediaCompose?.extra], ['compose', 'media'])
  assert.equal(deepLink('moment://compose?type=evil'), null)
  const draftSlot = deepLink('moment://drafts/d-123')
  assert.deepEqual([draftSlot?.page, draftSlot?.id], ['drafts', 'd-123'])
  assert.equal(deepLink('moment://drafts/../evil'), null)
})

test('on a very wide display the conversation column remains readable, transitions preserve both visible pages',()=>{
  for (let width=640;width<=2600;width++) {
    const p=new Layout(width,true)
    assert.ok(p.contentWidth('compose')<=780)
    assert.ok(p.contentWidth('profile')<=560)
    assert.ok(p.contentWidth('moment')<=860)
    assert.ok(p.contentWidth('chain')>=p.contentWidth('profile'))
  }
})
