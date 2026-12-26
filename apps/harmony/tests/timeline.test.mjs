import test from 'node:test'
import assert from 'node:assert/strict'
import {
  Filter, babyAge, describeSearch, EMOJIS, gallery, groupTrips, preview, reactionLabel, resolveMedia, summary, visuals, wallTime
} from '../entry/src/main/ets/timeline/TimelineModel.ts'

test('feed and chain URLs use snake_case and encode the location and opaque cursor once', () => {
  const f = new Filter()
  assert.equal(f.listPath(false), '/api/feed?limit=20&order=happened_at')
  Object.assign(f, {
    chainId: 'chain1', tagId: 'tag1', personId: 'p1', place: '海边 & A+B', cursor: 'A/B?==', published: true
  })
  const common = '&place=%E6%B5%B7%E8%BE%B9%20%26%20A%2BB&person_id=p1&cursor=A%2FB%3F%3D%3D'
  assert.equal(f.listPath(true), '/api/chains/chain1/moments?limit=20' + common)
  assert.equal(f.listPath(false), '/api/feed?limit=20&order=created_at&chain_ids=chain1&tag_id=tag1' + common)
})

test('POST search uses camelCase and preserves all active filters on the next page', () => {
  const f = new Filter()
  const base = { limit: 20, tzOffset: new Date().getTimezoneOffset() }
  assert.deepEqual(f.searchBody('  海边  '), { ...base, q: '海边' })
  Object.assign(f, { chainId: 'a', tagId: 'b', personId: 'c', place: '上海', cursor: 'next' })
  assert.deepEqual(f.searchBody('记'.repeat(510)), {
    ...base, q: '记'.repeat(500), chainIds: ['a'], tagId: 'b', personId: 'c', place: '上海', cursor: 'next'
  })
  assert.equal(describeSearch({ personNames: ['小明'], place: '上海',
    time: { kind: 'wall_date', year: 2024, month: 7, day: 8 }, text: '日出' }), '小明 · 上海 · 2024年7月8日 · 日出')
})

test('age and inclusive trip grouping use the original wall day across time zones', () => {
  const east = { id: 'a', happenedAt: '2025-04-30T16:05:00Z', happenedTzOffset: -480 }
  const west = { ...east, id: 'b', happenedTzOffset: 420 }
  assert.equal(wallTime(east),'2025-05-01 00:05')
  assert.equal(wallTime(west),'2025-04-30 09:05')
  assert.equal(babyAge('2024-05-01',wallTime(east)), '1 岁')
  assert.equal(babyAge('2024-05-01',wallTime(west)), '11 个月')
  assert.equal(babyAge('2026-05-01',wallTime(east)), '')
  const sections = groupTrips([
    { name: '早', start: '2025-04-30', end: '2025-05-03' },
    { name: '晚', start: '2025-05-01', end: '2025-05-01' }
  ], [east, west, { ...east, id: 'c', happenedAt: '2026-01-01T00:00:00Z' }])
  assert.deepEqual(sections.map(s => [s.trip.name, s.moments[0].id]), [['晚','a'],['早','b'],['行程之外','c']])
})

test('structured summaries resolve catalog keys and avoid duplicating fallback content', () => {
  const item = { content: '第一颗乳牙', payload: {catalog_key:'tooth'}, kind:'milestone' }
  const chain = { templateManifest:{milestoneCatalog:[{key:'tooth',label:'长牙'}]} }
  assert.equal(summary(item,chain), '长牙')
  assert.equal(summary({...item,content:' 长牙 '}, chain), '')
  assert.equal(summary({...item,payload:{metric:'height',value:74.5,unit:'cm'}}), '身高 74.5cm')
})

test('media grid uses derived previews, gallery excludes audio and videos, reactions match DTO', () => {
  const image = { mime:'image/jpeg', url:'original', derivedUrl:'small' }
  const movie = { mime:'video/mp4', url:'movie', posterDerivedUrl:'small poster', posterUrl:'poster' }
  const post = { media:[image, movie, {mime:'audio/mp4'}], reactions:[{emoji:'👏', count:4}] }
  assert.deepEqual(visuals(post),[image,movie])
  assert.deepEqual(gallery(post),[image])
  assert.equal(preview(image),'small')
  assert.equal(preview(movie),'small poster')
  assert.equal(reactionLabel(post,'👏'),'👏 4')
  assert.equal(reactionLabel(post,'👍'),'👍')
  assert.deepEqual(EMOJIS,['👍','❤️','😂','😮','😢','🎉','🥰','👏','💪','🙏'])
})

test('media keeps signed URLs and only requests legacy references by trusted media ID', async () => {
  const calls = []
  const lookup = async path => {
    calls.push(path)
    if (path === '/api/media/i?variant=derived') throw Error('DERIVED_NOT_AVAILABLE')
    if (path === '/api/media/bad') return 'file:///private'
    return 'https://cdn.example.test' + path
  }
  const direct = { id: 'ok', mime: 'image/jpeg', url: 'https://cdn.example.test/original', derivedUrl: 'https://cdn.example.test/small' }
  await resolveMedia([direct], false, lookup)
  await resolveMedia([direct], true, lookup)
  assert.deepEqual(calls, [])
  assert.equal(preview(direct),'https://cdn.example.test/small')
  const photo = { id: 'i', mime: 'image/jpeg', url: '/image', derivedUrl: '/small' }
  const video = { id: 'v', mime: 'video/mp4', url: '/movie', posterMediaId: 'p', posterDerivedUrl: '/smallposter' }
  const audio = { id:'a', mime:'audio/mp4', url:'local:anything' }
  await resolveMedia([photo,video,audio], false, lookup)
  assert.equal(preview(photo),'https://cdn.example.test/api/media/i')
  assert.equal(preview(video),'https://cdn.example.test/api/media/p?variant=derived')
  assert.equal(audio.url,'https://cdn.example.test/api/media/a')
  assert.deepEqual(calls,['/api/media/i?variant=derived','/api/media/i','/api/media/p?variant=derived','/api/media/a'])
  calls.length = 0
  const detail = { id: 'd', mime: 'image/jpeg', url: '/original', derivedUrl: 'https://cdn.example.test/small' }
  const invalid = { id: '../other', mime: 'image/jpeg', url: '/outside' }
  const unsafe = { id: 'bad', mime: 'image/jpeg', url: '/outside' }
  await resolveMedia([detail,video,invalid,unsafe], true, lookup)
  assert.deepEqual(calls,['/api/media/d','/api/media/v','/api/media/bad'])
  assert.equal(detail.url,'https://cdn.example.test/api/media/d')
  assert.equal(video.url,'https://cdn.example.test/api/media/v')
  assert.equal(invalid.url,'')
  assert.equal(unsafe.url,'')
})
