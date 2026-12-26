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
  new Set(['INTERNET','MICROPHONE','APPROXIMATELY_LOCATION','LOCATION']))
const links = entry.abilities.flatMap(a => a.skills).flatMap(s => s.uris || [])
assert.ok(links.some(u=>u.scheme==='moment' && u.host==='invites'))
assert.deepEqual(JSON.parse(extract('resources/base/profile/main_pages.json').toString()).src,['pages/Index'])
const code = extract('ets/modules.abc')
assert.ok(code.length > 10000)
assert.ok(!code.includes('DemoVault'))
assert.ok(!code.includes('preview@example.com'))
assert.ok(extract('resources/base/media/logo.png').length > 0)
console.log(app.bundleName,app.versionName,app.buildMode,'phone + tablet, packaged resources and permissions OK')
