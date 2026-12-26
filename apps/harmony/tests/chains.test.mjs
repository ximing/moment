import test from 'node:test'
import assert from 'node:assert/strict'
import { invitationToken, moveChain, sections, shareBody } from '../entry/src/main/ets/chains/ChainModel.ts'

test('only owners have sharing and jobs, only writers have people and tags', () => {
  for (const role of ['owner', 'editor', 'viewer', '']) {
    const allowed = sections(role)
    assert.ok(allowed.includes('members') && allowed.includes('profile'))
    assert.equal(allowed.includes('share'), role === 'owner')
    assert.equal(allowed.includes('jobs'), role === 'owner')
    assert.equal(allowed.includes('tags'), role === 'owner' || role === 'editor')
    assert.equal(allowed.includes('people'), role === 'owner' || role === 'editor')
  }
})

test('accept only complete invitations from the app, Web or pasted share messages', () => {
  // The server uses 48 bytes encoded as 64 base64url characters.
  const token = 'Aa-_19x2'.repeat(8)
  const url = 'https://moment.aimo.plus/invites/' + token
  for (const input of [token, url, 'moment://invites/' + token, 'moment:///invites/' + token,
    '邀请你加入家庭时光链 ' + url, '邀请你加入「家庭」时光链：' + url + '?via=share']) {
    assert.equal(invitationToken(input), token)
  }
  for (const input of ['https://other.app/invites/' + token, '../' + token, token + '2', token.slice(1),
    'https://moment.aimo.plus/share/' + token, url + '/bad', url + '%2Fbad', url + 'x']) {
    assert.equal(invitationToken(input), '')
  }
})

test('never-expiring share links omit expiresAt, 7 and 30 day links use exact UTC deadlines', () => {
  assert.deepEqual(shareBody(0, 0), {})
  assert.deepEqual(shareBody(7, 0), { expiresAt: '1970-01-08T00:00:00.000Z' })
  assert.deepEqual(shareBody(30, 0), { expiresAt: '1970-01-31T00:00:00.000Z' })
})

test('order edits keep the original list for cancel and preserve all memberships', () => {
  const items = [{ id: 'first' }, { id: 'second' }, { id: 'last' }]
  assert.deepEqual(moveChain(items, 0, 2).map(item => item.id), ['second', 'last', 'first'])
  assert.deepEqual(moveChain(items, 2, 1).map(item => item.id), ['first', 'last', 'second'])
  assert.deepEqual(items.map(item => item.id), ['first', 'second', 'last'])
  assert.equal(moveChain(items, -1, 0), items)
  assert.equal(moveChain(items, 0, 3), items)
})

test('birthday and trip dates require real calendar days including leap days', async () => {
  const {validDay} = await import('../entry/src/main/ets/chains/ChainModel.ts')
  assert.equal(validDay('2024-02-29'),true)
  for (const date of ['2025-02-29','2024-02-30','2026-01-1','2026-13-05','']) assert.equal(validDay(date),false)
})

test('owners can send or revoke expired links, which never regain access by being sent', async () => {
  const { canManageLink, linkStatus } = await import('../entry/src/main/ets/chains/ChainModel.ts')
  const now = Date.UTC(2026, 11, 26)
  const link = { expiresAt: new Date(now).toISOString(), revokedAt: null }
  for (const clock of [now, now + 1]) {
    assert.equal(canManageLink('owner', link), true)
    assert.match(linkStatus(link, clock), /已过期.*无法访问/)
  }
  assert.match(linkStatus(link, now - 1), /^至 /)
  assert.equal(linkStatus({ ...link, expiresAt: null }, now), '永不过期')
  for (const role of ['editor', 'viewer', '']) {
    assert.equal(canManageLink(role, link), false)
    assert.equal(canManageLink(role, { ...link, expiresAt: null }), false)
  }
  const revoked = { ...link, revokedAt: new Date(now).toISOString() }
  assert.equal(canManageLink('owner', revoked), false)
  assert.equal(linkStatus(revoked, now), '已吊销')
  assert.equal(linkStatus(revoked, now - 1), '已吊销')
})
