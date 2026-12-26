import test from 'node:test'
import assert from 'node:assert/strict'
import { cardSnapshot, readCard, widgetLink, today } from '../entry/src/main/ets/widget/Today.ts'

const when = new Date(2026, 11, 26, 12, 5)
const stamp = today(when)
const secret = {id:'m-1', type:'image', content:'只给家人看\n记录', author:'小满', url:'https://media.test/'}
test('desktop cards do not expose family text or private fields by default',()=>{
  const card=cardSnapshot(stamp, [secret], [1,2], false)
  assert.equal(stamp,'2026-12-26')
  assert.match(card.memories,/3 条/)
  assert.match(card.latest,/照片/)
  assert.doesNotMatch(JSON.stringify(card),/只给家人看|小满|media.test|m-1/)
})
test('preview requires explicit opt-in, collapses whitespace and is bounded by Unicode characters',()=>{
  const card=cardSnapshot(stamp,[secret],[],true)
  assert.equal(card.latest,'只给家人看 记录')
  assert.equal(card.target,'m-1')
  assert.equal(readCard(JSON.stringify(card),stamp).latest,card.latest)
  assert.ok([...cardSnapshot(stamp,[{...secret,content:'🍊'.repeat(120)}],[],true).latest].length<=48)
  assert.equal(cardSnapshot(stamp,[{...secret,id:'../bad'}],[],true).target,'')
})
test('malformed, stale and cleared cards cannot restore private data or route to arbitrary content',()=>{
  const card=cardSnapshot(stamp,[secret],[2],true)
  for(const data of ['', 'bad', 'null', '{}',JSON.stringify({...card,latest:3}),JSON.stringify({...card,day:'2026-12-25'})]) {
    const safe=readCard(data,stamp)
    assert.equal(safe.target,'')
    assert.doesNotMatch(safe.latest,/只给家人看/)
  }
  assert.equal(widgetLink('memories',''),'moment://memories/today')
  assert.equal(widgetLink('latest','m-1'),'moment://moments/m-1')
  assert.equal(widgetLink('latest','../../x'),'moment://feed')
  assert.equal(widgetLink('compose',''),'moment://compose')
  assert.equal(widgetLink('https://example.com',''),'')
})
