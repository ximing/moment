import test from 'node:test'
import { transientFailure, RequestError } from '../entry/src/main/ets/core/Session.ts'
import assert from 'node:assert/strict'
import {
  audioLength, audioPosition, Filter, babyAge, describeSearch, EMOJIS, gallery, groupTrips, preview, reactionLabel,
  recapLabel, resolveMedia, searchSummary, summary, templatePlace, visuals, wallTime,
  photoRatio, timeLabel, reactionTotal, canEditMoment, commentRows, summaryIcon, memoryDate, matchesRecap,
  retainContent, previousResults, TimelineRows, writableChain, compactPane, mediaColumns, headerCompose, MemoryIndex,
  groupMediaWall, buildMediaWallRows, chunkMedia, momentReuseId, mapBoundsOf, sanitizeCachedMoments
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

test('clear removes every feed filter and cursor without changing the selected order', () => {
  for (const published of [false, true]) {
    const f = Object.assign(new Filter(), { published, chainId: 'a', tagId: 'b', personId: 'c', place: '地铁站', cursor: 'old' })
    f.clear(false)
    assert.equal(f.listPath(false), '/api/feed?limit=20&order=' + (published ? 'created_at' : 'happened_at'))
    f.chainId = 'aa'
    f.clear(true)
    assert.equal(f.chainId, 'aa')
  }
})

test('search keeps the submitted interpretation even when subsequent pages omit or change parsed', () => {
  const first = searchSummary('', false, {personNames:['妈妈'],place:'北京',time:null,text:'郊游'})
  assert.equal(first, '找到：妈妈 · 北京 · 郊游')
  assert.equal(searchSummary(first, true), first)
  assert.equal(searchSummary(first, true, {personNames:[],text:'其他'}), first)
  assert.equal(searchSummary(first, false, {personNames:[], text:''}), '搜索结果')
  assert.equal(searchSummary(first, false), '')
})

test('search groups names and ranges using the RN summary labels', () => {
  const range = { kind: 'range', from: '2026-06-01T00:00:00Z', to: '2026-08-31T23:59:59Z' }
  assert.equal(searchSummary('', false, { personNames: ['妈妈', '爸爸'], time: range, place: '长城', text: '' }),
    '找到：妈妈、爸爸 · 长城 · 2026-06-01 – 2026-08-31')
})

test('template location and filterable place can coexist, identical text is not duplicated', () => {
  const post = { place:{name:'苏州'}, payload:{geo:{place_name:'拙政园'}} }
  assert.equal(templatePlace(post),'拙政园')
  post.place.name = '拙政园'
  assert.equal(templatePlace(post),'')
  assert.equal(templatePlace({...post, place:null}),'拙政园')
})

test('recap entrance only shows the latest completed month and flags a degraded recap', () => {
  assert.equal(recapLabel({period:'2026-04',status:'degraded'}),'4 月回顾（简版）')
  assert.equal(recapLabel({period:'2026-12',status:'ready'}),'12 月回顾')
  assert.equal(recapLabel({period:'2026-06',status:'generating'}),'')
  assert.equal(recapLabel(undefined),'')
})

test('voice seeks use seconds before preparation and clamp to the actual player duration', () => {
  assert.equal(audioLength(0, 45), 45000)
  assert.equal(audioLength(-1, null), 0)
  assert.equal(audioLength(44321, 45), 44321)
  assert.equal(audioPosition(23456.75, 45000), 23457)
  assert.equal(audioPosition(45000, 44321), 44320)
  assert.equal(audioPosition(-1, 0), 0)
})

test('detail media uses source dimensions if metadata is incomplete', () => {
  assert.equal(photoRatio({width: 600, height: 800}, 320, 240), 0.75)
  assert.equal(photoRatio({width: 600, height: null}), 1)
  assert.equal(photoRatio({width: 600, height: null}, 500, 2000), 0.25)
  assert.equal(photoRatio({width: 0, height: -1}, 1200, 600), 2)
  assert.equal(photoRatio({width: null, height: null}, 0, 0), 1)
})

test('card time keeps backfill and birthdate alongside short wall time, trips keep the full year', () => {
  const post = { happenedAt:'2025-04-30T16:05:00Z', happenedTzOffset:-480, isBackfill:true }
  assert.equal(timeLabel(post, '昨天 00:05', {payload:{birthdate:'2024-05-01'}}), '昨天 00:05 · 补发 · 1 岁')
  assert.equal(timeLabel({...post,isBackfill:false},'昨天 00:05'), '昨天 00:05')
  assert.equal(wallTime(post), '2025-05-01 00:05')
})

test('card includes every reaction in the total, and author actions require a signed-in author', () => {
  const post = { author:{id:'alice'}, reactions:[{emoji:'👏',count:4},{emoji:'❤️',count:3}] }
  assert.equal(reactionTotal(post), 7)
  assert.equal(reactionTotal({...post,reactions:[]}), 0)
  assert.equal(canEditMoment(post, 'alice'), true)
  assert.equal(canEditMoment(post, 'bob'), false)
  assert.equal(canEditMoment(undefined, 'alice'), false)
  assert.equal(canEditMoment({author:{id:''}}, ''), false)
})

test('catalog milestones include their icon only with a distinct summary', () => {
  const chain = {templateManifest:{milestoneCatalog:[
    {key:'join',label:'入职',icon:'milestone-join'}, {key:'smile',label:'第一次微笑',icon:'😊'}
  ]}}
  const post = {kind:'career-event',content:'新旅程',payload:{catalog_key:'join'}}
  assert.equal(summaryIcon(post,chain), 'milestone-join')
  assert.equal(summaryIcon({...post,payload:{catalog_key:'smile'}},chain), '😊')
  assert.equal(summaryIcon({...post,payload:{custom_label:'新工作'}},chain), '')
  assert.equal(summaryIcon({...post,content:' 入职 '},chain), '')
  assert.equal(summaryIcon({...post,kind:'standard'},chain), '')
})

test('memory detail keeps the entry date across midnight, recap responses are scoped to chain and period', () => {
  assert.equal(memoryDate('2026-12-31','2027-01-01'), '2026-12-31')
  assert.equal(memoryDate('','2027-01-01'), '2027-01-01')
  assert.equal(memoryDate('not-a-date','2027-01-01'), '2027-01-01')
  const recap = {chainId:'one',period:'2026-10'}
  assert.equal(matchesRecap(recap,'one','2026-10'), true)
  assert.equal(matchesRecap(recap,'two','2026-10'), false)
  assert.equal(matchesRecap(recap,'one','2026-11'), false)
})

test('a comment refresh replaces stale rows, while paged and just-created comments appear once', () => {
  const before = [{id:'removed'}, {id:'kept'}]
  const created = {id:'created'}
  const first = commentRows(before,[{id:'kept'}, created],false)
  assert.deepEqual(first,[{id:'kept'}, created])
  assert.deepEqual(commentRows(first,[created],true),first)
  assert.deepEqual(commentRows(first,[created,{id:'new'}],true),[...first,{id:'new'}])
  assert.deepEqual(before,[{id:'removed'}, {id:'kept'}])
})

test('internal milestone identifiers never leak to global cards or details', () => {
  const post = {kind:'milestone',content:'第一次走路',payload:{catalog_key:'first-steps'}}
  assert.equal(summary(post), '')
  assert.equal(summary(post, {templateManifest:{milestoneCatalog:[]}}), '')
  assert.equal(summary({...post,payload:{catalog_key:'old-label',custom_label:'骑车'}}), '骑车')
})

test('only a transient failure inside the same scope can retain content', () => {
  for (const status of [401,403,404,410]) {
    assert.equal(retainContent(transientFailure(new RequestError(status,'denied')), 'a','a'), false)
  }
  for (const status of [408,429,503]) {
    assert.equal(retainContent(transientFailure(new RequestError(status,'retry')), 'a','a'), true)
  }
  assert.equal(retainContent(true, 'a', 'b'), false)
  assert.equal(retainContent(true, undefined, 'a'), false)
  assert.match(previousResults('杭州', true), /搜索中.*上次.*杭州/)
  assert.match(previousResults('杭州', false), /失败.*上次.*杭州.*重试/)
  assert.doesNotMatch(previousResults('湖'.repeat(500), false), /湖{30}/)
})

test('pagination and other IDs do not cancel a card refresh, but newer writes to that ID win', () => {
  const list = new TimelineRows()
  const a = {id:'a',chainId:'one',commentCount:0}
  const b = {id:'b',chainId:'two',commentCount:0}
  list.replace([a,b])
  const oldA = list.begin('a')
  const currentA = list.begin('a')
  const requestB = list.begin('b')
  const keyA = list.key('a')
  list.append([b, {id:'c',chainId:'one'}])
  assert.equal(list.items.length, 3)
  assert.equal(list.complete('b', requestB, {...b,commentCount:5}), 1)
  assert.equal(list.key('a'), keyA)
  assert.equal(list.complete('a', currentA, {...a,commentCount:2}), 0)
  assert.notEqual(list.key('a'), keyA)
  assert.equal(list.complete('a', oldA, {...a,commentCount:1}), -1)
  assert.equal(list.items[0].commentCount, 2)
  assert.equal(list.items[1].commentCount, 5)
  assert.equal(list.begin('absent'), -1)
  const beforeFilter = list.begin('a')
  list.replace([a])
  assert.equal(list.complete('a', beforeFilter, {...a,commentCount:3}), -1)
})

test('membership and permission changes discard only inaccessible posts and never resurrect stale rows', () => {
  const list = new TimelineRows()
  const a = {id:'a',chainId:'one'}
  const b = {id:'b',chainId:'two'}
  list.replace([a,b])
  const ticket = list.begin('a')
  const key = list.key('b')
  const chains = [{id:'one',name:'新名称',myRole:'viewer'}, {id:'two',myRole:'editor'}]
  assert.equal(writableChain(chains[0]),false)
  assert.equal(writableChain(chains[1]),true)
  assert.equal(list.restrictTo(chains),false)
  assert.equal(list.key('b'),key)
  assert.equal(list.restrictTo(chains.slice(1)),true)
  assert.deepEqual(list.items,[b])
  assert.equal(list.key('b'),key)
  assert.equal(list.complete('a',ticket,a),-1)
  assert.equal(list.complete('b',list.begin('b'),undefined),0)
  assert.deepEqual(list.items,[])
})

test('a response started before access loss cannot reinsert a withdrawn moment', () => {
  const list = new TimelineRows()
  const a = {id:'a',chainId:'one'}
  const b = {id:'b',chainId:'two'}
  list.replace([a])
  list.startPage()
  list.complete('a',list.begin('a'))
  list.append([a,b])
  assert.deepEqual(list.items,[b])
  list.startPage()
  list.withdraw('a')
  list.replace([a,b])
  assert.deepEqual(list.items,[b])
  list.startPage()
  list.replace([a,b])
  assert.deepEqual(list.items,[a,b])
})

test('leaving a chain while offline filters loaded posts, old pages, pending counts and anniversaries', () => {
  const list = new TimelineRows()
  const memories = new MemoryIndex()
  const first = {id:'a',chainId:'one'}
  const other = {id:'b',chainId:'two'}
  list.replace([first,other])
  const old = list.begin('a')
  const current = list.begin('b')
  const key = list.key('b')
  memories.update([{year:2025,moments:[first]}, {year:2024,moments:[other]}])
  memories.removeChain('one')
  assert.equal(memories.label('2026-12-26'), '2 年前的今天有 1 条时刻')
  assert.equal(list.removeChain('one'), true)
  assert.equal(list.removeChain('one'), false)
  list.append([{id:'late',chainId:'one'}])
  assert.deepEqual(list.items,[other])
  assert.equal(list.key('b'),key)
  assert.equal(list.complete('a',old,first),-1)
  assert.equal(list.complete('b',current,other),0)
  list.startPage()
  list.replace([first,other])
  assert.deepEqual(list.items,[first,other])
})

test('narrow, tabletop and wide panes use local bounds for controls and media', () => {
  assert.equal(compactPane(280,720),true)
  assert.equal(compactPane(320,700),true)
  assert.equal(compactPane(420,310),true)
  assert.equal(compactPane(420,840),false)
  assert.equal(mediaColumns(6,280),3)
  assert.equal(mediaColumns(8,688),4)
  assert.equal(mediaColumns(4,320),2)
  assert.equal(mediaColumns(2,760),2)
})

test('the anniversary badge drops removed chains without keeping their moments or misreporting the nearest year', () => {
  const memory = new MemoryIndex()
  memory.update([{year:2025,moments:[{chainId:'a'}]}, {year:2024,moments:[{chainId:'b'}, {chainId:'a'}]}])
  assert.equal(memory.label('2026-12-26'), '1 年前的今天有 3 条时刻')
  assert.equal(memory.label('2026-12-26', new Set(['b'])), '2 年前的今天有 1 条时刻')
  assert.equal(memory.label('2026-12-26', new Set()), '')
  memory.update([])
  assert.equal(memory.label('2026-12-26'), '')
})

test('feed keeps the write action clear of cards at every width and in short tabletop panes', () => {
  assert.equal(headerCompose('feed',280,620), true)
  assert.equal(headerCompose('feed',420,335), true)
  assert.equal(headerCompose('chain',420,335), true)
  assert.equal(headerCompose('chain',280,620), false)
  assert.equal(headerCompose('feed',360,780), true)
  assert.equal(headerCompose('feed',720,840), true)
  assert.equal(headerCompose('feed',540,900), true)
  assert.equal(headerCompose('search',360,780), false)
})

test('media wall groups photos and videos by month, excludes audio, and map bounds span multiple pins', () => {
  const moments = [
    {
      id: 'm1', happenedAt: '2026-12-20T04:00:00Z', happenedTzOffset: -480,
      media: [
        { id: 'img1', mime: 'image/jpeg', url: 'https://a.test/1.jpg' },
        { id: 'aud1', mime: 'audio/mp4', url: 'https://a.test/a.m4a' }
      ]
    },
    {
      id: 'm2', happenedAt: '2026-11-05T04:00:00Z', happenedTzOffset: -480,
      media: [{ id: 'vid1', mime: 'video/mp4', url: 'https://a.test/v.mp4', duration: 12 }]
    },
    {
      id: 'm3', happenedAt: '2026-12-01T04:00:00Z', happenedTzOffset: -480,
      media: [{ id: 'img2', mime: 'image/png', url: 'https://a.test/2.png' }]
    }
  ]
  const wall = groupMediaWall(moments)
  assert.deepEqual(wall.map(g => g.key), ['2026-12', '2026-11'])
  assert.equal(wall[0].label, '2026年12月')
  assert.deepEqual(wall[0].items.map(i => i.media.id), ['img1', 'img2'])
  assert.deepEqual(wall[1].items.map(i => i.media.id), ['vid1'])

  assert.equal(mapBoundsOf([{ lat: 39.9, lng: 116.4 }]), undefined)
  assert.equal(mapBoundsOf([{ lat: 39.9, lng: 116.4 }, { lat: 39.9001, lng: 116.4001 }]), undefined)
  assert.deepEqual(mapBoundsOf([
    { lat: 39.9, lng: 116.4 },
    { lat: 31.2, lng: 121.5 },
    { lat: 35.6, lng: 139.7 }
  ]), { swLat: 31.2, swLng: 116.4, neLat: 39.9, neLng: 139.7 })

  assert.equal(sanitizeCachedMoments(Array(50).fill(moments[0])).length, 40)

  const wallRows = buildMediaWallRows(moments, 2)
  assert.deepEqual(wallRows.map(r => r.kind), ['header', 'row', 'header', 'row'])
  assert.equal(wallRows[0].label, '2026年12月')
  assert.equal(wallRows[1].items.length, 2)
  assert.equal(wallRows[3].items.length, 1)

  assert.equal(momentReuseId({ author: { id: 'u1' }, media: [] }, 'u1'), 'e-0-n')
  assert.equal(momentReuseId({ author: { id: 'u2' }, media: [{ mime: 'image/jpeg' }] }, 'u1'), 'r-1-n')
  assert.equal(momentReuseId({ author: { id: 'u1' }, media: [{ mime: 'audio/mp4' }, { mime: 'image/jpeg' }, { mime: 'video/mp4' }] }, 'u1'), 'e-n-a')

  const chunks = chunkMedia([{ id: '1' }, { id: '2' }, { id: '3' }, { id: '4' }, { id: '5' }], 3)
  assert.deepEqual(chunks.map(r => r.map(x => x.id)), [['1', '2', '3'], ['4', '5']])
})
