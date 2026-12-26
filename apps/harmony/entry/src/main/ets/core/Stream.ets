import { http } from '@kit.NetworkKit'
import { util } from '@kit.ArkTS'
import { Events, Frame } from './Model'
import { api, WEB } from './Core'
import { RequestError } from './Session'

export class Turn {
  private handle?: http.HttpRequest
  private epoch: number = api.epoch
  private unblock: () => void = () => {}
  stopped: boolean = false

  cancel(): void {
    this.stopped = true
    this.unblock()
    try { this.handle?.destroy() } catch {}
    this.handle = undefined
  }

  async run(thread: string, body: Object, receive: (frame: Frame) => void): Promise<void> {
    let token = api.access
    for (let attempt = 0; attempt < 2; attempt++) {
      if (this.stopped || api.epoch !== this.epoch) return
      const frames = new Events()
      try {
        const req = http.createHttp()
        this.handle = req
        const decoder = util.TextDecoder.create('utf-8')
        let done = false
        const ended = new Promise<void>((resolve) => {
          this.unblock = () => resolve()
        })
        req.on('dataEnd',this.unblock)
        req.on('dataReceive',(bytes: ArrayBuffer) => {
          if (this.stopped || api.epoch !== this.epoch) return
          const block = decoder.decodeToString(new Uint8Array(bytes),{stream: true})
          for (const frame of frames.push(block)) {
            if (frame.event === 'done') done = true
            receive(frame)
          }
        })
        const status = await req.requestInStream(WEB + '/api/agent/threads/' + thread + '/turns',{
          method: http.RequestMethod.POST, usingCache: false, connectTimeout: 12000, readTimeout: 180000,
          header: { 'Authorization': 'Bearer ' + token, 'Content-Type': 'application/json', 'Accept': 'text/event-stream' },
          extraData: JSON.stringify(body)
        })
        if (this.stopped || api.epoch !== this.epoch) return
        if (status === 401) {
          if (attempt === 0) { token = await api.recover(token,this.epoch); continue }
          if (token === api.access) api.clear()
        }
        if (status < 200 || status > 299) throw new RequestError(status,'HTTP_' + status)
        if (!done) {
          const watchdog = setTimeout(this.unblock,180000)
          await ended
          clearTimeout(watchdog)
        }
        if (this.stopped || api.epoch !== this.epoch) return
        if (!done) throw new Error('回答中断，请稍后重试')
        return
      } catch (e) {
        if (e instanceof RequestError || e instanceof Error && e.message === '回答中断，请稍后重试') throw e as Error
        throw new Error('NETWORK_ERROR')
      } finally {
        try { this.handle?.destroy() } catch {}
        this.handle = undefined
      }
    }
  }
}
