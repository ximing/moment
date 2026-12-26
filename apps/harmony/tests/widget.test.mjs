import test from 'node:test'
import assert from 'node:assert/strict'
import {
  cardMediaInfo,
  cardMediaUrl,
  cardSnapshot,
  readCard,
  today,
  widgetLink,
  widgetLinkFromWant
} from '../entry/src/main/ets/widget/Today.ts'

const when = new Date(2026, 11, 26, 12, 5)
const stamp = today(when)
const photoPost = {
  id: 'm-1',
  type: 'media',
  content: '周末带娃去公园\n晒太阳',
  happenedAt: '2026-12-26T01:30:00.000Z',
  happenedTzOffset: -480,
  author: { nickname: '席铭' },
  place: { name: '河滨公园' },
  media: [
    {
      mime: 'image/jpeg',
      url: 'https://cdn.example/full.jpg',
      derivedUrl: 'https://cdn.example/thumb.jpg'
    },
    {
      mime: 'image/jpeg',
      url: 'https://cdn.example/second.jpg',
      derivedUrl: null
    }
  ]
}

test('desktop cards show content, cover image key, metadata and direct detail target by default', () => {
  const card = cardSnapshot(stamp, [photoPost], [1, 2], true, 'cover_1')
  assert.equal(stamp, '2026-12-26')
  assert.equal(card.memories, '那年今日 · 3 条')
  assert.equal(card.latest, '周末带娃去公园 晒太阳')
  assert.equal(card.meta, '今天 09:30 · 河滨公园')
  assert.equal(card.target, 'm-1')
  assert.equal(card.imageKey, 'cover_1')
  assert.equal(card.mediaKind, 'image')
  assert.equal(card.mediaCount, 2)
  assert.equal(cardMediaUrl(photoPost), 'https://cdn.example/thumb.jpg')

  const roundtrip = readCard(JSON.stringify(card), stamp)
  assert.deepEqual(roundtrip, card)
  assert.ok([...cardSnapshot(stamp, [{ ...photoPost, content: '🍊'.repeat(120) }], [], true).latest].length <= 72)
  assert.equal(cardSnapshot(stamp, [{ ...photoPost, id: '../bad' }], [], true).target, '')
})

test('photo-only, video poster and voice transcript moments produce tailored previews', () => {
  const photoOnly = cardSnapshot(stamp, [{ ...photoPost, content: '   ' }], [], true, 'cover_2')
  assert.equal(photoOnly.latest, '')
  assert.equal(photoOnly.imageKey, 'cover_2')
  assert.equal(photoOnly.target, 'm-1')

  const videoPost = {
    id: 'm-2',
    type: 'video',
    content: '',
    happenedAt: '2026-12-25T10:00:00.000Z',
    happenedTzOffset: -480,
    author: { nickname: '小满' },
    media: [{
      mime: 'video/mp4',
      url: 'https://cdn.example/clip.mp4',
      posterDerivedUrl: 'https://cdn.example/poster-thumb.jpg',
      posterUrl: 'https://cdn.example/poster.jpg'
    }]
  }
  assert.deepEqual(cardMediaInfo(videoPost), {
    kind: 'video',
    count: 1,
    url: 'https://cdn.example/poster-thumb.jpg'
  })
  const videoCard = cardSnapshot(stamp, [videoPost], [], true, 'cover_v')
  assert.equal(videoCard.mediaKind, 'video')
  assert.equal(videoCard.meta, '12/25 · 小满')
  assert.equal(videoCard.target, 'm-2')

  const voicePost = {
    id: 'm-3',
    type: 'voice',
    content: '',
    transcript: '今天学会叫妈妈了',
    happenedAt: '2026-12-26T08:00:00.000Z'
  }
  const voiceCard = cardSnapshot(stamp, [voicePost], [], true, 'cover_ignored')
  assert.equal(voiceCard.latest, '今天学会叫妈妈了')
  assert.equal(voiceCard.mediaKind, 'voice')
  assert.equal(voiceCard.imageKey, '')
  assert.equal(voiceCard.target, 'm-3')
})

test('explicit privacy hide mode omits text, photo, metadata and target id', () => {
  const card = cardSnapshot(stamp, [photoPost], [1, 2], false, 'cover_1')
  assert.match(card.memories, /3 条/)
  assert.match(card.latest, /照片/)
  assert.equal(card.imageKey, '')
  assert.equal(card.target, '')
  assert.doesNotMatch(JSON.stringify(card), /周末带娃|席铭|河滨公园|cdn\.example|m-1|cover_1/)
})

test('postCardAction JSON params and direct params both route straight to the moment detail page', () => {
  assert.equal(
    widgetLinkFromWant({ params: JSON.stringify({ momentCard: 'latest', recordId: 'm-1' }) }),
    'moment://moments/m-1'
  )
  assert.equal(
    widgetLinkFromWant({ params: { momentCard: 'memories', recordId: '' } }),
    'moment://memories/today'
  )
  assert.equal(
    widgetLinkFromWant({ momentCard: 'compose', recordId: '' }),
    'moment://compose'
  )
  assert.equal(
    widgetLinkFromWant({ params: JSON.stringify({ momentCard: 'latest', recordId: '../evil' }) }),
    'moment://feed'
  )
  assert.equal(widgetLinkFromWant({ params: 'not-json' }), '')
})

test('malformed, stale and cleared cards cannot restore private data or route to arbitrary content', () => {
  const card = cardSnapshot(stamp, [photoPost], [2], true, 'cover_1')
  for (const data of [
    '',
    'bad',
    'null',
    '{}',
    JSON.stringify({ ...card, latest: 3 }),
    JSON.stringify({ ...card, day: '2026-12-25' })
  ]) {
    const safe = readCard(data, stamp)
    assert.equal(safe.target, '')
    assert.equal(safe.imageKey, '')
    assert.doesNotMatch(safe.latest, /周末带娃/)
  }
  assert.equal(widgetLink('memories', ''), 'moment://memories/today')
  assert.equal(widgetLink('latest', 'm-1'), 'moment://moments/m-1')
  assert.equal(widgetLink('latest', '../../x'), 'moment://feed')
  assert.equal(widgetLink('compose', ''), 'moment://compose')
  assert.equal(widgetLink('https://example.com', ''), '')
})
