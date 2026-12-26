import test from 'node:test'
import assert from 'node:assert/strict'
import { StoreUpdate } from '../entry/src/main/ets/core/Update.ts'

test('a deferred update is reachable from settings without a second prompt or check',async()=>{
  const phases = []
  let checks=0, visits=0
  const update = new StoreUpdate(async()=>{checks++;return true},async()=>{visits++;return true},s=>phases.push(s))
  await update.check(false)
  assert.deepEqual(phases,['checking','available'])
  assert.equal(visits,0)
  update.later()
  assert.equal(update.phase,'deferred')
  await update.check(false)
  assert.equal(phases.length,3)
  await update.check(true)
  assert.equal(checks,1)
  assert.equal(visits,1)
  assert.equal(update.phase,'deferred')
})

test('concurrent checks open the market only once and a failed dialog can be retried',async()=>{
  const request=Promise.withResolvers()
  let visits=0
  const update = new StoreUpdate(()=>request.promise,async()=>++visits>1,()=>{})
  const pending=update.check(true)
  await update.check(true)
  assert.equal(visits,0)
  request.resolve(true)
  await assert.rejects(pending)
  assert.equal(update.phase,'deferred')
  await update.check(true)
  assert.equal(visits,2)
})

test('temporary market failures leave the manual check available',async()=>{
  let calls=0
  const update=new StoreUpdate(async()=>{if(!calls++) throw Error('offline');return false},assert.fail,()=>{})
  await assert.rejects(update.check(false))
  assert.equal(update.phase,'idle')
  await update.check(true)
  assert.equal(update.phase,'idle')
  assert.equal(calls,2)
})
