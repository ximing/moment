// Offline device fixture only. Call install(root) immediately after seed(root, 'device').
// From the feed, start EntryAbility with --ps momentProbe share. Accept the prompt
// and check for MomentSharedProbe42. Use --ps momentProbe panel for a manual
// system share sheet instead. With the editor open, --ps momentProbe transfer
// exports the current draft in memory. Keep it on back, then open the pending
// import and confirm. This last probe does not exercise cross-device transport.
import assert from 'node:assert/strict'
import { readFileSync, realpathSync, writeFileSync } from 'node:fs'
import { basename, join } from 'node:path'

const imports = String.raw`import { systemShare } from '@kit.ShareKit'
import { uniformTypeDescriptor } from '@kit.ArkData'
`

const probe = String.raw`  private async probeShare(panel: boolean): Promise<void> {
    try {
      const data = new systemShare.SharedData({
        utd: uniformTypeDescriptor.UniformDataType.PLAIN_TEXT,
        content: 'MomentSharedProbe42'
      })
      if (!panel) {
        try {
          const share = await systemShare.getWant(data)
          if (receiveCompose(share)) {
            console.info('MomentProbe share received')
            return
          }
        } catch {
          console.info('MomentProbe getWant unavailable')
        }
      }
      console.info('MomentProbe opening share sheet')
      await new systemShare.ShareController(data).show(this.context, {})
    } catch {
      console.error('MomentProbe share unavailable')
    }
  }

  private probeTransfer(): void {
    // Never take a caller-supplied payload or claim a system continuation.
    // Source and receiver use the same offline fixture and account.
    const params: Record<string, Object> = {}
    if (!exportCompose(params)) {
      console.info('MomentProbe open a draft first')
      return
    }
    const local: Want = { parameters: params }
    if (receiveCompose(local, true)) console.info('MomentProbe draft queued')
  }

`

const dispatch = String.raw`    const probe = want.parameters?.['momentProbe']
    if (probe === 'share' || probe === 'panel') {
      this.probeShare(probe === 'panel')
      return
    }
    if (probe === 'transfer') {
      this.probeTransfer()
      return
    }
`

export function install(root) {
  const folder = realpathSync(root)
  assert.match(basename(folder), /^moment-preview-[a-zA-Z0-9_-]+$/)
  const path = file => {
    const target = join(folder, 'entry/src/main/ets', file)
    assert.equal(realpathSync(target), target)
    return target
  }
  assert.match(readFileSync(path('core/Core.ets'), 'utf8'), /new Session\(new DemoVault\(\),mock,/)
  assert.match(readFileSync(path('pages/Index.ets'), 'utf8'), /no provider registration in demo/)
  assert.doesNotMatch(readFileSync(path('compose/Compose.ets'), 'utf8'), /let previewFilled = false/)
  const target = path('entryability/EntryAbility.ets')
  const source = readFileSync(target, 'utf8')
  const hook = '  private receive(want: Want, launch: AbilityConstant.LaunchParam): void {\n'
  assert.ok(source.includes(hook))
  assert.ok(!source.includes('momentProbe'))
  writeFileSync(target, imports + source.replace(hook, probe + hook + dispatch))
}
