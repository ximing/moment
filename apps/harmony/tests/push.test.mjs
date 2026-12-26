import test from 'node:test'
import assert from 'node:assert/strict'
import { clickableId, notificationLink, PushQueue } from '../entry/src/main/ets/push/PushModel.ts'

const id = '811a7541-71d0-45c4-a3b9-40751f057aff'
test('the exported ability accepts only a notification ID, never a raw link or invitation', () => {
  for (const input of [undefined, {}, 42, 'moment://chains/untrusted', '../' + id, id + '/other', '']) {
    assert.equal(clickableId(input), '')
  }
  assert.equal(clickableId(id), id)
})

test('a verified notification can open an invitation, moment, chain or specific recap', () => {
  assert.equal(notificationLink('invite', 'a'.repeat(64), ''), 'moment://invites/' + 'a'.repeat(64))
  assert.equal(notificationLink('moment', 'm-1', ''), 'moment://moments/m-1')
  assert.equal(notificationLink('chain', 'c_2', '2026-01'), 'moment://chains/c_2/recaps/2026-01')
  assert.equal(notificationLink('chain', 'c', '2026-13'), 'moment://chains/c')
  assert.equal(notificationLink('moment', '../oops', ''), '')
  assert.equal(notificationLink('invite', 'bad', ''), '')
  assert.equal(notificationLink('compose', id, ''), '')
})

test('token callbacks, explicit opt-out and login switches never race requests or block after an error', async () => {
  const order = []
  const q = new PushQueue()
  const a = q.run(async () => {
    order.push('start')
    await new Promise(resolve => setTimeout(resolve, 10))
    order.push('finish')
    throw new Error('offline')
  })
  const b = q.run(async () => { order.push('remove') })
  const c = q.run(async () => { order.push('register') })
  await Promise.allSettled([a,b,c])
  assert.deepEqual(order, ['start', 'finish', 'remove', 'register'])
})

test('consent is tied to one account; interrupted unsubscribe is retried even for that same account', async () => {
  const { deviceAction } = await import('../entry/src/main/ets/push/PushModel.ts')
  assert.equal(deviceAction('', '', false), 'off')
  assert.equal(deviceAction('alice', '', false), 'off')
  assert.equal(deviceAction('alice', 'alice', false), 'renew')
  for (const userId of ['bob', '']) assert.equal(deviceAction(userId, 'alice', false), 'remove')
  for (const userId of ['alice', 'bob', '']) assert.equal(deviceAction(userId, 'alice', true), 'remove')
})

test('notification reads wait for confirmed navigation and cannot survive a dismissal or logout', async () => {
  const { PushNavigation } = await import('../entry/src/main/ets/push/PushModel.ts')
  const pending = new PushNavigation()
  const link = 'moment://moments/a'
  pending.track(link, id, 1)
  assert.equal(pending.settle(link, false, 1), '')
  assert.equal(pending.settle(link, true, 1), '')
  pending.track(link, id, 1)
  assert.equal(pending.settle(link, true, 2), '')
  pending.track(link, id, 2)
  pending.clear()
  assert.equal(pending.settle(link, true, 2), '')
  pending.track(link, id, 2)
  assert.equal(pending.settle(link, true, 2), id)
  assert.equal(pending.settle(link, true, 2), '')
})

test('a second push supersedes the first, including when both target the same route', async () => {
  const { PushNavigation } = await import('../entry/src/main/ets/push/PushModel.ts')
  const pending = new PushNavigation()
  pending.track('one', id, 7)
  pending.track('two', 'new', 7)
  assert.equal(pending.settle('one', true, 7), '')
  assert.equal(pending.settle('two', true, 7), 'new')
  pending.track('same', id, 7)
  pending.track('same', 'latest', 7)
  assert.equal(pending.settle('same', true, 7), 'latest')
})
