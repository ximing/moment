// node scripts/preview.mjs timeline /tmp/timeline.jpg [360x780]
// Runs after preview-data.mjs has installed its offline session in a temporary app.
import assert from 'node:assert/strict'
import {readFileSync, writeFileSync} from 'node:fs'
import {basename, join} from 'node:path'
import {setTimeout as sleep} from 'node:timers/promises'

export const sizes = ['280x620', '320x700', '360x780', '720x800']
const scenes = {
  280: ['owner', 'viewer', 'left'],
  320: ['detail', 'offline', 'denied'],
  360: ['first', 'expanded', 'withdrawn'],
  720: ['original', 'previous', 'recovered']
}

// Use a signal from ArkUI for each assertion, so a slow startup cannot count
// the same initial paint as every subsequent state.
export async function capture(vp, log, image, file) {
  assert.ok(scenes[vp], 'Choose a timeline fixture width from ' + sizes)
  let last
  for (const step of scenes[vp]) {
    const marker = 'TIMELINE_' + step + '='
    const deadline = Date.now() + 15000
    while (!log().includes(marker) && Date.now() < deadline) await sleep(80)
    assert.ok(log().includes(marker + 'true'), vp + 'vp: state check failed or timed out at ' + step)
    // The state callback precedes rasterization. A busy Previewer can take
    // longer than 350 ms to deliver its next JPEG over the local socket.
    await sleep(350)
    const paintBy = Date.now() + 1100
    while (last && image()?.equals(last) && Date.now() < paintBy) await sleep(60)
    const frame = image()
    assert.ok(frame && !frame.equals(last ?? Buffer.alloc(0)), 'Unchanged frame at ' + step)
    last = frame
    const dest = file.replace(/\.jpg$/, '-' + step + '.jpg')
    writeFileSync(dest, frame)
    console.log('Passed', vp, step, dest)
  }
  if (vp === 360) {
    const mounts = log().split('TIMELINE_CARD').length - 1
    assert.ok(mounts > 0 && mounts < 60, 'Expected a lazy viewport, mounted ' + mounts + ' cards for 600 rows')
    console.log('Card mounts for 600 rows:', mounts)
  }
}

const probes = `
function pause(ms: number): Promise<void> {
  return new Promise<void>((resolve) => setTimeout(resolve,ms))
}
async function check(name: string, condition: () => boolean): Promise<void> {
  for (let i = 0; i < 40 && !condition(); i++) await pause(100)
  console.info('TIMELINE_' + name + '=' + condition())
  await pause(1800)
}
`

const timeline = `
  private async previewFlow(): Promise<void> {
    const vp = AppStorage.get<number>('previewWidth')
    if (this.mode === 'search') {
      this.draft = '海边'
      this.search()
      await check('original', () => this.displayedQuery === '海边' && this.rowCount === 3)
      AppStorage.setOrCreate('offline', true)
      this.draft = '今年秋天'
      this.search()
      await check('previous', () => !!this.error && this.displayedQuery === '海边' && this.rowCount === 3 && !this.cursor)
      AppStorage.setOrCreate('offline', false)
      this.reload()
      await check('recovered', () => !this.error && this.displayedQuery === '今年秋天' && this.rowCount === 1)
    } else if (vp === 280) {
      await check('owner', () => this.rowCount === 3 && !!this.memoryLabel && this.canWrite() && this.writeInHeader)
      const key = this.rows.key('item0')
      const reader: Chain = JSON.parse(JSON.stringify(this.chains[0])) as Chain
      reader.name = '新名称 · 只读'
      reader.myRole = 'viewer'
      reader.icon = '🌳'
      AppStorage.setOrCreate('chainList', [reader])
      await check('viewer', () => this.chains[0]?.name === reader.name && !this.canWrite() &&
        this.rowCount === 1 && this.rows.key('item0') === key && !this.memoryLabel)
      AppStorage.setOrCreate('offline', true)
      AppStorage.setOrCreate('removedChain', reader.id + ':' + Date.now())
      this.reload()
      await check('left', () => !!this.error && !this.rowCount && !this.chains.length && !this.canWrite())
    } else if (vp === 360) {
      AppStorage.setOrCreate('largeFeed', true)
      await this.loadPage()
      await check('first', () => this.rowCount === 300 && !!this.cursor)
      AppStorage.setOrCreate('timelineTouched', 'item0:1')
      await pause(40)
      AppStorage.setOrCreate('timelineTouched', 'item1:2')
      await this.loadPage(true)
      await check('expanded', () => this.rowCount === 600 && this.rows.items[0].commentCount === 14 &&
        this.rows.items[1].commentCount === 27)
      AppStorage.setOrCreate('denied', true)
      AppStorage.setOrCreate('timelineTouched', 'item1:3')
      await check('withdrawn', () => this.rowCount === 599 && this.rows.items[1].id === 'item2')
    }
  }
`

const detail = `
  private async previewFlow(): Promise<void> {
    await check('detail', () => !!this.post && this.comments.length === 1)
    AppStorage.setOrCreate('offline', true)
    this.reload()
    await check('offline', () => !!this.error && this.post?.id === 'item0' && this.comments.length === 1)
    AppStorage.setOrCreate('denied', true)
    this.reload()
    await check('denied', () => !!this.error && !this.post && !this.comments.length && !this.galleryOpen)
  }
`

const mock = `
  const page = JSON.parse(data['/api/feed']) as MomentList
  const rows = page.moments!
  if (AppStorage.get<boolean>('offline') && (path.startsWith('/api/feed') || path === '/api/chains')) {
    throw new Error('NETWORK_ERROR')
  }
  if (path.startsWith('/api/feed') && AppStorage.get<boolean>('largeFeed')) {
    for (let i = rows.length; i < 300; i++) {
      const post = JSON.parse(data['/api/moments/item0']) as Moment
      post.id = 'extra' + i
      rows.push(post)
    }
    if (path.includes('cursor=')) {
      rows.forEach((m: Moment) => { m.id = 'more' + m.id })
    } else page.nextCursor = 'next'
    return JSON.stringify(page)
  }
  if (path === '/api/search' || path === '/api/moments/item0' || path === '/api/moments/item1') {
    if (AppStorage.get<boolean>('denied')) throw new RequestError(403,'CHAIN_ROLE_INSUFFICIENT')
    if (AppStorage.get<boolean>('offline')) throw new Error('NETWORK_ERROR')
    if (path === '/api/search') {
      if ((body as SearchBody).q === '今年秋天') {
        rows[0].content = '网络恢复后的新搜索结果'
        page.moments = [rows[0]]
      } else page.nextCursor = 'previous'
      return JSON.stringify(page)
    }
    if (AppStorage.get<boolean>('largeFeed')) {
      const first = path.endsWith('0')
      const item = rows[first ? 0 : 1]
      item.commentCount = first ? 14 : 27
      if (first) await new Promise<void>((resolve) => setTimeout(resolve,400))
      return JSON.stringify(item)
    }
  }
`

export function install(root) {
  assert.match(basename(root), /^moment-preview-/)
  function insert(file, anchor, code) {
    const path = join(root, 'entry/src/main/ets', file + '.ets')
    const text = readFileSync(path, 'utf8')
    assert.equal(text.split(anchor).length, 2, 'Expected one fixture anchor in ' + file + ': ' + anchor)
    writeFileSync(path, text.replace(anchor, () => code + '\n' + anchor))
  }
  insert('core/Core', 'import { common }', "import type { MomentList, Moment, SearchBody } from '../timeline/TimelineModel'")
  insert('core/Core', "  return data[path.split('?')[0]] || '{}'", mock)
  insert('pages/Index', '        this.widthVp = Number(area.width)', `
        if (!AppStorage.get<number>('previewWidth') && Number(area.width) > 0) {
          const width = Number(area.width)
          AppStorage.setOrCreate('previewWidth', width)
          if (width === 320) setTimeout(() => Nav.open('moment','item0'), 150)
          if (width === 720) {
            this.crease = new Crease(340,22,720)
            setTimeout(() => Nav.open('search'), 150)
          }
        }`)
  for (const [file, flow] of [['timeline/Timeline', timeline], ['timeline/Detail', detail]]) {
    insert(file, '  private reload(): void {', flow)
  }
  insert('timeline/Timeline', '@Component\nstruct Timeline {', probes)
  insert('timeline/Detail', '@Component\nexport struct MomentPage {', probes)
  insert('timeline/Timeline', '    this.criteria.chainId = this.routeId', '    setTimeout(() => this.previewFlow(), 600)')
  insert('timeline/Detail', '    this.reload()\n  }\n\n  aboutToDisappear()', '    setTimeout(() => this.previewFlow(), 600)')
  insert('timeline/Cards', '  @Prop post: Moment', "  aboutToAppear(): void { console.info('TIMELINE_CARD') }")
}
