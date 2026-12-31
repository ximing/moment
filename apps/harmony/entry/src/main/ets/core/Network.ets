import { connection } from '@kit.NetworkKit'

type NetListener = () => void

interface ProbeResult {
  online: boolean
  netKey: string
}

class NetworkMonitor {
  private netConn?: connection.NetConnection
  private started: boolean = false
  private onlineState: boolean = true
  private activeNetKey: string = ''
  private reconnectListeners: Set<NetListener> = new Set()
  private handoffListeners: Set<NetListener> = new Set()

  isOnline(): boolean {
    return this.onlineState
  }

  onReconnect(listener: NetListener): () => void {
    this.reconnectListeners.add(listener)
    return () => { this.reconnectListeners.delete(listener) }
  }

  // Invoked when the default validated network switches (e.g. Wi-Fi <-> Cellular)
  // so pooled RCP sessions can retire stale sockets per @correctness/listen-default-network-change.
  onNetworkChange(listener: NetListener): () => void {
    this.handoffListeners.add(listener)
    return () => { this.handoffListeners.delete(listener) }
  }

  private probe(): ProbeResult {
    if (!canIUse('SystemCapability.Communication.NetManager.Core')) {
      return { online: true, netKey: '' }
    }
    try {
      const handle = connection.getDefaultNetSync()
      if (!handle || handle.netId < 100) return { online: false, netKey: '' }
      const caps = connection.getNetCapabilitiesSync(handle)
      const list = caps.networkCap
      if (!list || !list.length) return { online: false, netKey: '' }
      let validated = false
      for (const cap of list) {
        if (cap === connection.NetCap.NET_CAPABILITY_VALIDATED) {
          validated = true
          break
        }
      }
      if (!validated) return { online: false, netKey: '' }
      const bearers = (caps.bearerTypes || []).slice().sort((a: number, b: number) => a - b).join(',')
      return { online: true, netKey: String(handle.netId) + ':' + bearers }
    } catch {
      // Do not block requests if the device/previewer restricts NetManager queries.
      return { online: true, netKey: '' }
    }
  }

  private update(next: ProbeResult): void {
    const wasOnline = this.onlineState
    const prevKey = this.activeNetKey
    this.onlineState = next.online
    if (next.online && next.netKey) this.activeNetKey = next.netKey
    AppStorage.setOrCreate('online', next.online)
    if (!wasOnline && next.online) {
      this.reconnectListeners.forEach((fn: NetListener) => {
        try { fn() } catch {}
      })
    }
    if (next.online && prevKey && next.netKey && prevKey !== next.netKey) {
      this.handoffListeners.forEach((fn: NetListener) => {
        try { fn() } catch {}
      })
    }
  }

  start(): void {
    if (this.started) return
    this.started = true
    this.update(this.probe())
    if (!canIUse('SystemCapability.Communication.NetManager.Core')) return
    try {
      const conn = connection.createNetConnection()
      this.netConn = conn
      // Per @ohos.net.connection docs, subscribe to events before calling register().
      conn.on('netAvailable', () => { this.update(this.probe()) })
      conn.on('netCapabilitiesChange', () => { this.update(this.probe()) })
      conn.on('netConnectionPropertiesChange', () => { this.update(this.probe()) })
      conn.on('netUnavailable', () => { this.update({ online: false, netKey: '' }) })
      conn.on('netLost', () => { this.update(this.probe()) })
      conn.register(() => { this.update(this.probe()) })
    } catch {
      this.netConn = undefined
      this.update({ online: true, netKey: '' })
    }
  }

  stop(): void {
    this.started = false
    const conn = this.netConn
    this.netConn = undefined
    if (conn) {
      try { conn.unregister(() => {}) } catch {}
    }
  }
}

export const network = new NetworkMonitor()
