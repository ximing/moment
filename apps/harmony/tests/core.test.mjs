import test from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { Layout, Crease, deepLink, NoticeList, Events, Page, pushPage } from '../entry/src/main/ets/core/Model.ts'

test('entry ability respects the system rotation lock switch', () => {
  const manifest = JSON.parse(readFileSync(new URL('../entry/src/main/module.json5', import.meta.url), 'utf8')).module
  const ability = manifest.abilities.find(a => a.name === manifest.mainElement)
  assert.equal(ability.orientation, 'auto_rotation_restricted')
})

test('rotating or folding changes only widths, keeping an editing page and its parent', () => {
  const stack = [new Page('feed'), new Page('moment','1'), new Page('compose','c','1')]
  for (let w = 280; w <= 2200; w++) {
    const p = new Layout(w, true)
    assert.equal(p.rail+p.left+p.gap+p.right,w)
    assert.equal(p.right > 0,w >= 640)
    assert.ok(p.left >= Math.min(w,320))
    if (p.right) assert.ok(p.right >= 320)
    assert.equal(p.widthFor(stack,stack[2]), p.right || w)
    assert.equal(p.widthFor(stack,stack[1]), p.right ? p.left : 0)
    assert.equal(p.widthFor(stack,stack[0]),0)
  }
  assert.equal(stack[2].extra,'1')
})
test('physical crease is window relative, stale coordinates ignored', () => {
  const crease = new Crease(400,16,848)
  const p = new Layout(848,true,crease)
  assert.ok(p.rail + p.left < 400 && 848-p.right > 416)
  assert.equal(new Layout(640,true,crease).gap,0)
  assert.equal(new Layout(840,true,new Crease(230,10,840)).gap,1)
})
test('tabletop separates the two panes at the hinge and ignores stale heights after rotation', () => {
  const horizontal = new Crease(365,20,420,true)
  const p = new Layout(420,true,horizontal,800)
  assert.equal(p.upper + p.gap + p.lower + 64,800)
  assert.equal(p.left,420)
  assert.equal(p.right,420)
  assert.ok(p.upper < 365 && p.upper + p.gap > 385)
  assert.equal(new Layout(420,true,horizontal,580).right,0)
  assert.equal(new Layout(820,true,horizontal,420).upper,0)
})
test('choosing another item replaces the right-hand sibling, back retains previous filters', () => {
  const feed = new Page('feed')
  const search = new Page('search')
  const stack = [feed,search,new Page('moment','1')]
  const next = pushPage(stack,new Page('moment','2'))
  assert.deepEqual(next.slice(0,2),[feed,search])
  assert.equal(next.length,3)
  assert.equal(next[2].id,'2')
  assert.equal(pushPage(next,new Page('search'))[1],search)
})
test('deep links restrict the source, path and token alphabet', () => {
  assert.equal(deepLink('moment://invites/in_v-1')?.page,'invite')
  assert.equal(deepLink('https://moment.aimo.plus/invites/t1')?.id,'t1')
  for (const path of ['https://bad.test/invites/t','moment://invites/..','moment://invites/%2Fadmin','moment://moments/','moment://invites/t/extra']) assert.equal(deepLink(path),null)
})
test('notification poll merges without dropping older pages or cursor', () => {
  const list = new NoticeList()
  list.merge({notifications:[{id:'a',readAt:null}],nextCursor:'c1'},'first')
  list.merge({notifications:[{id:'a',readAt:null},{id:'b',readAt:null}],nextCursor:'c2'},'more')
  list.merge({notifications:[{id:'c',readAt:null},{id:'a',readAt:'yesterday'}],nextCursor:'c3'},'poll')
  assert.deepEqual(list.items.map(n=>n.id),['c','a','b'])
  assert.equal(list.unread(),2)
  assert.equal(list.cursor,'c2')
})
test('SSE dispatches once even at CRLF and multi-line boundaries', () => {
  const text = ':ping\r\n\r\nevent: token\r\ndata: {"text":\r\ndata: "今天"}\r\n\r\nevent: typo\ndata: {}\n\nevent: done\ndata: {}\n\n'
  for (let i = 1; i < text.length; i++) {
    const parser = new Events()
    const all = [...parser.push(text.slice(0,i)), ...parser.push(text.slice(i))]
    assert.deepEqual(all.map(v=>v.event),['token','done'])
    assert.equal(all[0].data.text,'今天')
  }
})

test('following a reference cannot pop an editor even if its parent was the target', () => {
  const chain = new Page('chain','c')
  const moment = new Page('moment','m')
  const editor = new Page('compose','c','m')
  const stack = [new Page('feed'),chain,moment,editor]
  const related = pushPage(stack,new Page('moment','m'))
  assert.equal(related.length,5)
  assert.deepEqual(related.slice(0,-1),stack)
  assert.notEqual(related.at(-1).key,moment.key)
  const visit = pushPage(related,new Page('chain','c'))
  assert.equal(visit.at(-1).page,'chain')
  assert.equal(visit[3],editor)
  assert.deepEqual(pushPage(visit,new Page('moment','m')), related)
  for (const width of [320,360,720,1280]) {
    const layout = new Layout(width,true)
    assert.equal(layout.widthFor(related,editor),layout.right ? layout.left : 0)
    assert.equal(layout.widthFor(related.slice(0,-1),editor),layout.right || width)
  }
})

test('reopening refreshes the current thread, including a deletion on another device', async () => {
  const { readConversation } = await import('../entry/src/main/ets/core/Model.ts')
  const rows = [{id:'t',title:'最近'}]
  const messages = [{id:'m',role:'user',content:'今天',moments:[]}]
  const loaded = await readConversation('t',async()=>rows,async id=>{
    assert.equal(id,'t')
    return messages
  },()=>true)
  assert.deepEqual(loaded,{threads:rows,selected:'t',messages})
  for (const selected of ['','removed']) {
    assert.deepEqual(await readConversation(selected,async()=>rows,assert.fail,()=>true),
      {threads:rows,selected:'',messages:[]})
  }
})

test('late history responses cannot overwrite newer selections or a streaming answer', async () => {
  const { readConversation } = await import('../entry/src/main/ets/core/Model.ts')
  const rows = [{id:'t',title:'最近'}]
  let active = false
  assert.equal(await readConversation('t',async()=>rows,assert.fail,()=>active),undefined)
  active = true
  assert.equal(await readConversation('t',async()=>rows,async()=>{
    active = false
    return []
  },()=>active),undefined)
})
