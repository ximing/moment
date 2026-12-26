import assert from 'node:assert/strict'
import test from 'node:test'
import { shortTime,relativeTime } from '../entry/src/main/ets/core/Time.ts'

test('moment cards use the recorded time zone at midnight, including the year boundary',()=>{
  const now=Date.parse('2026-12-31T16:03:00Z')
  assert.equal(shortTime('2026-12-31T16:01:00Z',-480,now),'今天 00:01')
  assert.equal(shortTime('2026-12-31T15:59:00Z',-480,now),'昨天 23:59')
  assert.equal(shortTime('2026-12-01T03:01:00Z',0,now),'12月1日 03:01')
  assert.equal(shortTime('2026-12-01T03:01:00Z',-480,now),'2026年12月1日')
  assert.equal(shortTime('bogus',0,now),'')
})
test('notification and comment timestamps use RN relative thresholds and local dates',()=>{
  const now=Date.now()
  for (const [seconds, label] of [[59,'刚刚'],[60,'1 分钟前'],[3600,'1 小时前'],[86400,'1 天前'],[604799,'6 天前']]) {
    assert.equal(relativeTime(new Date(now-seconds*1000).toISOString(),now),label)
  }
  assert.equal(relativeTime(new Date(2021,0,2,12).toISOString(),now),'2021-01-02')
  assert.equal(relativeTime('bogus',now),'')
})
