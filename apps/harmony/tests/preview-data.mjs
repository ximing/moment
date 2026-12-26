// This module only edits the short-lived project created by scripts/preview.mjs.
import assert from 'node:assert/strict'
import {readFileSync, writeFileSync} from 'node:fs'
import {join, basename} from 'node:path'

const user = {id: 'demo',nickname: '小满',email: 'preview@example.com',avatarUrl: null}
const auth = {user,tokens: {accessToken: 'local',refreshToken: 'local'}}
const chains = ['周末散步','一起长大','旅行手记'].map((name,i) => ({
  id: 'chain' + i, name, description: '把路上遇到的小事记下来。', myRole: 'owner', memberCount: 3,
  icon: ['🌱','🐾','🚲'][i], visibility: 'private', avatarUrl: null, coverUrl: null, color: 'mint', payload: null,
  template: 'daily', membersPreview: [], templateManifest: {views: [],momentFields: [],kinds: []}
}))
const moments = ['本来只是下楼买牛奶，结果沿河走了四公里。桥边的桂花开了。','第一回自己把整只风筝放上了天。','沿着海岸线慢慢骑，日落刚好落在灯塔后面。'].map((content,i) => ({
  id: 'item' + i,content,chainId: chains[i].id,author: i ? {...user,nickname:'阿舟',id:'two'} : user,
  happenedAt: '2026-10-' + (18-i) + 'T07:48:00.000Z', happenedTzOffset: -480,
  kind: 'standard', type: 'text', transcript: null, isBackfill: false, media: [], tags: [{id:'tag',name:['散步','第一次','看海'][i]}],
  persons: i ? [] : [{id:'p1',name:'阿舟'}], place: i ? null : {name:'河滨公园'}, commentCount: i ? 0 : 1,
  payload: null, reactions: [{emoji:'❤️', count:2}], myReaction: null
}))
const fixtures = {
  '/api/agent/threads': {threads:[]}, '/api/auth/me': user, '/api/chains': chains, '/api/feed': {moments,nextCursor:null},
  '/api/chains/chain0': {...chains[0],template:'travel',payload:{trips:[{name:'海边三日',start:'2026-10-14',end:'2026-10-16'}]}}, '/api/chains/chain0/moments': {moments:moments.slice(0,1),nextCursor:null},
  '/api/chains/chain0/members': [], '/api/chains/chain0/tags':{tags:moments[0].tags}, '/api/chains/chain0/persons': {persons: moments[0].persons},
  '/api/memories/today': {years:[{year:2024,moments:[moments[1]]}]}, '/api/chains/chain0/recaps': {recaps:[]},
  '/api/notifications':{notifications:[{id:'n1',type:'comment.created',payload:{title:'阿舟 留下了评论',body:'下周再走一回。',momentId:'item0'},readAt:null,createdAt:moments[0].happenedAt}]},
  '/api/moments/item0': moments[0],
  '/api/moments/item0/comments': {comments:[{id:'com',author:moments[1].author,content:'下周再走一回。',createdAt:moments[0].happenedAt}],nextCursor:null}
}

export function seed(root,screen) {
  assert.match(basename(root),/^moment-preview-/)
  const edits = (file,pairs) => {
    const path = join(root,'entry/src/main/ets',file)
    let text = readFileSync(path,'utf8')
    for (const [from,to] of pairs) {
      assert.ok(text.includes(from),from)
      text = text.replace(from,to)
    }
    writeFileSync(path,text)
  }
  const route = {feed:'',empty:'',register:'this.registering = true',loginFold:'this.crease = new Crease(340,22,720)',device:'',tabs:'',discard:"Nav.open('compose','chain0')",citation:"Nav.open('assistant')",update:"AppStorage.setOrCreate('updateState','available')",chain:"Nav.open('chain','chain0')",search:"Nav.open('search','chain0')",
    related:"Nav.open('moment','item0'); Nav.open('compose','chain0')",hover:"Nav.open('moment','item0')",assistant:"Nav.open('assistant')",settings:"Nav.home('chains'); Nav.open('settings','chain0','profile')",chains:"Nav.home('chains')", detail:"Nav.open('moment','item0')", fold:"Nav.open('moment','item0')",
    compose:"Nav.open('compose','chain0')", resize:"Nav.open('compose','chain0')", me:"Nav.home('me')", notifications:"Nav.home('notifications')"}[screen]
  assert.notEqual(route,undefined)
  const mock = Object.fromEntries(Object.entries(fixtures).map(([key,val]) => [key,JSON.stringify(val)]))
  if (screen === 'empty') {
    mock['/api/feed'] = JSON.stringify({moments:[],nextCursor:null})
    mock['/api/chains'] = '[]'
    mock['/api/memories/today'] = JSON.stringify({years:[]})
  }
  if (screen === 'discard') {
    edits('compose/Compose.ets',[["const choice = await this.choose('还没完成编辑', '草稿仅保存在本机，退出账号时清除。', '保留草稿', '放弃')",'const choice: number = 2']])
    // Cancel once, then confirm. A third prompt would trap the edited location.
    edits('core/Core.ets',[
      ['export async function confirmAction(', 'let prompts = 0\nexport async function confirmAction('],
      ['    const answer = await ui.getPromptAction().showDialog({', `    if (action === '放弃') return ++prompts === 2
    const answer = await ui.getPromptAction().showDialog({`]
    ])
  }
  if (screen === 'citation') {
    const thread={id:'conversation',title:'周末在河边'}
    mock['/api/agent/threads']=JSON.stringify({threads:[thread]})
    mock['/api/agent/threads/conversation']=JSON.stringify({thread,messages:[
      {id:'request',role:'user',content:'周末去了哪里？',moments:[]},
      {id:'answer',role:'assistant',content:'在河滨公园走了四公里，路上闻到了桂花香。',moments:[moments[0]]}
    ]})
    edits('pages/Assistant.ets',[["  @State selected: string = ''","  @State selected: string = 'conversation'"]])
  }
  if (screen === 'tabs') {
    edits('timeline/Timeline.ets',[
      ['@Component\nstruct Timeline {','let seeded = false\n@Component\nstruct Timeline {'],
      ['    this.criteria.chainId = this.routeId', `    this.criteria.chainId = this.routeId
    if (this.mode === 'feed' && !seeded) {
      seeded = true
      this.criteria.chainId = 'chain0'
      this.criteria.published = true
    }`]
    ])
  }
  if (screen === 'chain') {
    mock['/api/chains/chain0'] = JSON.stringify({
      ...fixtures['/api/chains/chain0'],
      membersPreview:['小满','阿舟','小雨'].map((nickname,i)=>({userId:'m'+i,nickname,role:i?'editor':'owner',avatarUrl:null})),
      templateManifest:{views:[{type:'timeline',groupBy:'trips',label:'行程'},{type:'map',label:'足迹地图'}]}
    })
    mock['/api/chains/chain0/recaps'] = JSON.stringify({recaps:[{period:'2026-10',status:'degraded'}]})
  }
  edits('core/Core.ets',[
    ['export const api: Session = new Session(new SecureStore(),send,',`
class DemoVault {
  read(): string { return '${['register','loginFold'].includes(screen) ? '' : JSON.stringify(auth)}' }
  write(secret: string): void {}
  clear(): void {}
}
async function mock(method: string,path: string,token: string,body?: Object): Promise<string> {
  ${screen === 'tabs' ? "if (path.startsWith('/api/feed') && AppStorage.get<boolean>('previewOffline')) throw new Error('NETWORK_ERROR')" : ''}
  const data: Record<string,string> = ${JSON.stringify(mock)}
  if (path.startsWith('/api/feed?') && path.includes('chain_ids=chain0')) return data['/api/chains/chain0/moments']
  return data[path.split('?')[0]] || '{}'
}
export const api: Session = new Session(new DemoVault(),mock,`]
  ])
  edits('pages/Index.ets',[
    ['    checkUpdate(false)','    // offline preview'],
    ['    push.sync()', '    // no provider registration in demo'],
    ['    cards.refresh(true)', '    // no widget writes in demo'],
    ['    this.start()',`    this.start()
    ${route}
    ${screen === 'fold' ? 'this.crease = new Crease(340,22,720)' : screen === 'hover' ? 'this.crease = new Crease(365,20,420,true)' : ''}
    `],
    // Start after initial layout. On a cold Previewer the first paint can lag
    // aboutToAppear by over one second, so startup timers can skip a frame.
    ...(['related','resize','tabs','discard'].includes(screen) ? [
      ['  private heightVp:', '  private previewStarted: boolean = false\n  private heightVp:'],
      ['        this.heightVp = Number(area.height)',`        this.heightVp = Number(area.height)
        if (!this.previewStarted && this.heightVp > 0) {
          this.previewStarted = true
          ${screen === 'related' ? `setTimeout(() => { Nav.open('assistant') },2500)` :
          screen === 'discard' ? `setTimeout(() => { Nav.back() },2500)
          setTimeout(() => { Nav.back() },5000)` :
          screen === 'tabs' ? `setTimeout(() => { Nav.home('notifications') },2500)
          setTimeout(() => { Nav.home('feed') },5000)
          setTimeout(() => { AppStorage.setOrCreate('previewOffline',true); Nav.changed() },7500)` :
          `setTimeout(() => { this.previewWidth = 840 },2500)
          setTimeout(() => { this.previewWidth = 600 },5000)
          setTimeout(() => { this.previewWidth = 360 },7500)`}
        }`]
    ] : []),
    ...(screen === 'resize' ? [
      ['  private widthVp:', '  @State previewWidth: number = 360\n  private widthVp:'],
      ["    }.width('100%').height('100%').backgroundColor(C.bg)\n      .onAreaChange", "    }.width(this.previewWidth).height('100%').backgroundColor(C.bg)\n      .onAreaChange"]
    ] : [])
  ])
  if (screen === 'related') {
    edits('pages/Assistant.ets',[
      ['aboutToAppear(): void { this.reopen() }',`aboutToAppear(): void {
        this.reopen()
        setTimeout(() => {
          this.applyFrame({event:'navigate',data:{target:'moment',momentId:'item0'}})
          setTimeout(() => { Nav.back() },2500)
        },2500)
      }`]
    ])
  }
  if (screen === 'device') return
  // DevEco Previewer's fileIo mock neither writes nor reads data. Only these
  // non-device scenarios replace the storage calls. Device tests use fileIo.
  if (['compose','resize','related','discard'].includes(screen)) {
    edits('compose/Local.ets',[
      ['export function hasDraft(): boolean {', `let memoryDraft: string = ''
export function hasDraft(): boolean {
  if (api.userId === 'demo') return !!memoryDraft`],
      ['export function readDraft(owner: string): Snapshot | undefined {',`export function readDraft(owner: string): Snapshot | undefined {
  if (owner === 'demo') return memoryDraft ? decodeDraft(memoryDraft,owner) : undefined`],
      ['export function writeDraft(data: Snapshot, prune: boolean): void {',`export function writeDraft(data: Snapshot, prune: boolean): void {
  if (data.owner === 'demo') { memoryDraft = JSON.stringify(data); changed(); return }`],
      ['export function removeDraft(owner: string): void {',`export function removeDraft(owner: string): void {
  if (owner === 'demo') { memoryDraft = ''; changed(); return }`]
    ])
  }
  edits('compose/Compose.ets',[
    ['if (!edit) this.devicePlace(false)',`if (!edit && !previewFilled) {
        previewFilled = true
        this.draft.content = '还没发布 · 今天沿河走了四公里。'
        ${screen === 'discard' ? "this.draft.setPlaceName('河滨公园')" : ''}
        this.mark()
      }`],
    ['@Component\nexport struct ComposePage', 'let previewFilled = false\n@Component\nexport struct ComposePage']
  ])
}
