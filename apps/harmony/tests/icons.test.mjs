import test from 'node:test'
import assert from 'node:assert/strict'
import { existsSync } from 'node:fs'
import { ICON_MANIFEST } from '../../../packages/icons/src/manifest.ts'
import { EMOJI_TO_ICON } from '../../../packages/dto/src/icons.ts'
import { iconFile, iconLabel } from '../entry/src/main/ets/core/Icons.ts'

test('Harmony uses the same official and legacy icon labels and files as RN',()=>{
  for (const input of [...Object.keys(ICON_MANIFEST), ...Object.keys(EMOJI_TO_ICON)]) {
    const icon=ICON_MANIFEST[EMOJI_TO_ICON[input] ?? input]
    assert.equal(iconFile(input),icon.file)
    assert.equal(iconLabel(input),icon.label)
    assert.ok(existsSync(new URL('../entry/src/main/resources/rawfile/icons/'+icon.file,import.meta.url)))
  }
  for (const input of ['未知','custom','../unknown','🪐']) {
    assert.equal(iconFile(input),'')
    assert.equal(iconLabel(input),input)
  }
})
