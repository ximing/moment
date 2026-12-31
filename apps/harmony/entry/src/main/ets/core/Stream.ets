import { http } from '@kit.NetworkKit'
import { util } from '@kit.ArkTS'
import { Events, Frame } from './Model'
import { api, WEB } from './Core'
import { network } from './Network'
import { RequestError } from './Session'

export class Turn {
  private handle?: http.HttpRequest
  private epoch: number = api.epoch
  private unblock: () => void = () => {}
  stopped: boolean = false

  private cleanup(): void {
    const req = this.handle
    this.handle = undefined
    if (!req) return
    try { req.off('dataReceive') } catch {}
    try { req.off('dataEnd') } catch {}
    try { req.destroy() } catch {}
  }

  cancel(): void {
    this.stopped = true
    this.unblock()
    this.cleanup()
  }

  async run(thread: string, body: Object, receive: (frame: Frame) => void): Promise<void> {
    if (!network.isOnline()) throw new Error('NETWORK_ERROR')
    let token = api.access
    for (let attempt = 0; attempt < 2; attempt++) {
      if (this.stopped || api.epoch !== this.epoch) return
      if (!network.isOnline()) throw new Error('NETWORK_ERROR')
      const frames = new Events()
      try {
        const req = http.createHttp()
        this.handle = req
        const decoder = util.TextDecoder.create('utf-8')
        let done = false
        const ended = new Promise<void>((resolve) => {
          this.unblock = () => resolve()
        })
        req.on('dataEnd', () => {
          if (!this.stopped && api.epoch === this.epoch) {
            // Flush any trailing multi-byte UTF-8 sequence and final SSE block at EOF.
            const tail = decoder.decodeToString(new Uint8Array(0), { stream: false })
            for (const frame of frames.push(tail + '\n\n')) {
              if (frame.event === 'done') done = true
              receive(frame)
            }
          }
          this.unblock()
        })
        req.on('dataReceive', (bytes: ArrayBuffer) => {
          if (this.stopped || api.epoch !== this.epoch) return
          const block = decoder.decodeToString(new Uint8Array(bytes), { stream: true })
          for (const frame of frames.push(block)) {
            if (frame.event === 'done') done = true
            receive(frame)
          }
        })
        const status = await req.requestInStream(WEB + '/api/agent/threads/' + thread + '/turns', {
          method: http.RequestMethod.POST, usingCache: false, connectTimeout: 12000, readTimeout: 180000,
          header: { 'Authorization': 'Bearer ' + token, 'Content-Type': 'application/json', 'Accept': 'text/event-stream' },
          extraData: JSON.stringify(body)
        })
        if (this.stopped || api.epoch !== this.epoch) return
        if (status === 401) {
          if (attempt === 0) { token = await api.recover(token, this.epoch); continue }
          if (token === api.access) api.clear()
        }
        if (status < 200 || status > 299) throw new RequestError(status, 'HTTP_' + status)
        if (!done) {
          const watchdog = setTimeout(this.unblock, 180000)
          await ended
          clearTimeout(watchdog)
        }
        if (this.stopped || api.epoch !== this.epoch) return
        if (!done) throw new Error('回答中断，请稍后重试')
        return
      } catch (e) {
        if (e instanceof RequestError || (e instanceof Error && e.message === '回答中断，请稍后重试')) throw e as Error
        throw new Error('NETWORK_ERROR')
      } finally {
        this.cleanup()
      }
    }
  }
}
