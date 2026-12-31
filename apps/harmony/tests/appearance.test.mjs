import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'
import { paper, night } from '../scripts/appearance.mjs'
import { lake } from '../scripts/illustrations.mjs'

const ability = readFileSync(new URL('../entry/src/main/ets/entryability/EntryAbility.ets', import.meta.url), 'utf8')

test('status bar follows the page background in both color modes', () => {
  assert.match(ability, /getColorByNameSync\('bg'\)/)
  assert.match(ability, /getColorByNameSync\('ink'\)/)
  assert.match(ability, /statusBarColor: this\.argb\(bg\)/)
  assert.match(ability, /onConfigurationUpdate/)
})

function luminance(hex) {
  const [r,g,b] = [1,3,5].map(start => parseInt(hex.slice(start,start + 2),16) / 255)
    .map(x => x <= 0.04045 ? x / 12.92 : ((x + 0.055) / 1.055) ** 2.4)
  return 0.2126 * r + 0.7152 * g + 0.0722 * b
}

for (const [folder, palette] of [['base',paper], ['dark',night]]) {
  const read = name => readFileSync(new URL('../entry/src/main/resources/' + folder + '/' + name, import.meta.url), 'utf8')

  test(folder + ' has the complete native palette and both generated illustrations', () => {
    assert.deepEqual(Object.keys(palette).sort(), Object.keys(paper).sort())
    const list = JSON.parse(read('element/color.json')).color
    assert.deepEqual(Object.fromEntries(list.map(({name,value}) => [name,value])),palette)
    assert.equal(read('media/landscape.svg'), lake(palette.wash,folder === 'dark',true))
    assert.equal(read('media/cover_lake.svg'), lake(palette.wash,folder === 'dark',false))
  })

  test(folder + ' keeps body text, form hints, selected labels and buttons legible', () => {
    const pairs = [
      ['ink','bg'], ['ink','surface'], ['muted','fieldBg'], ['muted','surface'], ['muted','quiet'],
      ['accent','bg'], ['accent','wash'], ['accent','surface'], ['actionFg','action'], ['tag','surface'],
      ['danger','surface'], ['danger','dangerSoft'], ['subtle','surface',3]
    ]
    for (const [fg,bg,min = 4.5] of pairs) {
      const a = luminance(palette[fg]), b = luminance(palette[bg])
      const ratio = (Math.max(a,b) + .05) / (Math.min(a,b) + .05)
      assert.ok(ratio >= min, fg + ' on ' + bg + ' contrast was ' + ratio)
    }
  })
}
