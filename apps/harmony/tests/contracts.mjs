// Optional monorepo integration tests. Run after building @moment/dto.
import test from 'node:test'
import assert from 'node:assert/strict'
import { Draft, fieldsFor } from '../entry/src/main/ets/compose/Draft.ts'
import { Filter, EMOJIS } from '../entry/src/main/ets/timeline/TimelineModel.ts'
import { shareBody, COLORS, ICONS } from '../entry/src/main/ets/chains/ChainModel.ts'
import * as dto from '../../../packages/dto/dist/index.js'
const id = 'fae1c47d-539a-4f2e-b19f-4c86eef615fc'

test('wire requests for the four creation modes parse against shipped DTOs',()=>{
  for (const type of ['text','media','voice','video']) {
    const d = new Draft()
    d.chainId=id
    d.type=type
    d.content='周末散步'
    d.chain.people=[{id,name:'家人'}]
    d.chain.tags=[id]
    d.coords={lat:31,lng:121}
    const body=d.body({},type==='media'?1:0,['voice','video'].includes(type))
    body.mediaIds=type==='text'?[]:[id]
    const result=dto.createMomentInputSchema.parse(body)
    assert.deepEqual(result,body)
    d.load({...body,id,chainId:id,media:body.mediaIds.map(id=>({id,mime:type==='voice'?'audio/mp4':'image/jpeg'})),
      persons:d.chain.people,tags:[{id,name:'旅行'}]})
    d.content='周末散步回来'
    const patch=d.body({},type==='media'?1:0,false)
    assert.deepEqual(dto.patchMomentInputSchema.parse(patch),patch)
    assert.equal(Object.hasOwn(patch,'type'),false)
  }
})
test('timeline, chain pagination and search filters conform to DTOs',()=>{
  const f = new Filter()
  Object.assign(f,{chainId:id,tagId:id,personId:id,place:'河畔 & 溪边',cursor:'A/C=='})
  for(const [single,schema] of [[true,dto.listMomentsQuerySchema],[false,dto.feedQuerySchema]]) {
    const url = new URL(f.listPath(single),'https://example.test')
    const query = Object.fromEntries(url.searchParams)
    const value = schema.parse(query)
    assert.deepEqual(Object.keys(value).sort(),Object.keys(query).sort())
    assert.equal(value.place,f.place)
    assert.equal(value.cursor,f.cursor)
  }
  const body = f.searchBody('散步')
  assert.deepEqual(dto.searchInputSchema.parse(body),body)
})
test('role-independent visual choices, templates and sharing match the shared vocabulary',()=>{
  assert.deepEqual(EMOJIS,dto.REACTION_EMOJIS)
  assert.deepEqual(COLORS,dto.CHAIN_COLORS)
  assert.deepEqual(ICONS,dto.CHAIN_ICONS)
  for (const template of dto.OFFICIAL_TEMPLATES) {
    const m=template.manifest
    const chain={name:'家庭',description:null,visibility:'private',template:template.key}
    assert.deepEqual(dto.createChainInputSchema.parse(chain),chain)
    assert.deepEqual(fieldsFor(m,'standard'),m.momentFields ?? [])
    for (const kind of m.kinds ?? []) {
      assert.deepEqual(fieldsFor(m,kind.key).map(f=>f.key).sort(),Object.keys(kind.payloadSchema.properties).sort())
    }
  }
  for (const days of [0,7,30]) dto.createShareLinkInputSchema.parse(shareBody(days,Date.now()))
})
