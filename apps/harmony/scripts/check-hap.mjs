import { execFileSync } from 'node:child_process'
import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import assert from 'node:assert/strict'

const root = fileURLToPath(new URL('../',import.meta.url))
const file = process.argv[2] || root + 'entry/build/default/outputs/default/entry-default-unsigned.hap'
const extract = path => execFileSync('unzip',['-p',file,path],{ maxBuffer: 16*1024*1024 })
const {app,module: entry} = JSON.parse(extract('module.json').toString())
const project = JSON.parse(readFileSync(root + 'AppScope/app.json5','utf8')).app
assert.equal(app.bundleName,project.bundleName)
assert.equal(app.versionCode,project.versionCode)
assert.equal(app.versionName,project.versionName)
assert.equal(app.buildMode,process.env.BUILD_MODE || 'debug')
assert.equal(app.minAPIVersion % 1000,20)
assert.equal(app.targetAPIVersion % 1000,22)
assert.equal(entry.mainElement,'EntryAbility')
assert.deepEqual(new Set(entry.deviceTypes),new Set(['phone','tablet']))
assert.deepEqual(new Set(entry.requestPermissions.map(p=>p.name.replace('ohos.permission.',''))),
  new Set(['INTERNET','GET_NETWORK_INFO','MICROPHONE','APPROXIMATELY_LOCATION','LOCATION']))
const links = entry.abilities.flatMap(a => a.skills).flatMap(s => s.uris || [])
assert.ok(links.some(u=>u.scheme==='moment' && u.host==='invites'))
const ability = entry.abilities.find(a=>a.name===entry.mainElement)
assert.ok(ability.continuable)
assert.equal(ability.orientation,'auto_rotation_restricted')
const actions=ability.skills.flatMap(skill=>skill.actions)
assert.ok(actions.includes('action.ohos.push.listener') && actions.includes('plus.aimo.moment.PUSH_OPEN'))
const shares=ability.skills.find(skill=>skill.actions.includes('ohos.want.action.sendData'))
assert.deepEqual(Object.fromEntries(shares.uris.map(u=>[u.utd,u.maxFileSupported])), {
  'general.image':9, 'general.video':9, 'general.plain-text':1
})
assert.ok((ability.metadata || []).some(m=>m.name==='ohos.ability.shortcuts'))
const shortcuts = JSON.parse(extract('resources/base/profile/shortcuts_config.json').toString()).shortcuts
assert.ok(Array.isArray(shortcuts) && shortcuts.length >= 4)
assert.ok(entry.extensionAbilities.some(a=>a.name==='TodayAbility' && a.type==='form'))
const quickShare = entry.extensionAbilities.find(a=>a.name==='QuickShareAbility' && a.type==='share')
assert.ok(quickShare)
const quickShareSkill = quickShare.skills.find(skill=>skill.actions.includes('ohos.want.action.sendData'))
assert.deepEqual(Object.fromEntries(quickShareSkill.uris.map(u=>[u.utd,u.maxFileSupported])), {
  'general.image':9, 'general.video':9, 'general.plain-text':1
})
const form = JSON.parse(extract('resources/base/profile/today_form.json').toString()).forms[0]
assert.equal(form.name,'MomentToday')
assert.deepEqual(form.supportDimensions,['2*2','2*4'])
assert.deepEqual(JSON.parse(extract('resources/base/profile/main_pages.json').toString()).src,['pages/Index','pages/QuickShare'])
const code = extract('ets/modules.abc')
assert.ok(code.length > 10000)
assert.ok(!code.includes('DemoVault'))
assert.ok(!code.includes('MomentSharedProbe42'))
assert.ok(!code.includes('momentProbe'))
assert.ok(!code.includes('preview@example.com'))
assert.ok(extract('resources/base/media/logo.png').length > 0)
console.log(app.bundleName,app.versionName,app.buildMode,'phone + tablet, packaged resources and permissions OK')
