import { connection } from '@kit.NetworkKit'

type ReconnectListener = () => void

class NetworkMonitor {
  private netConn?: connection.NetConnection
  private started: boolean = false
  private onlineState: boolean = true
  private listeners: Set<ReconnectListener> = new Set()

  isOnline(): boolean {
    return this.onlineState
  }

  onReconnect(listener: ReconnectListener): () => void {
    this.listeners.add(listener)
    return () => { this.listeners.delete(listener) }
  }

  private probe(): boolean {
    if (!canIUse('SystemCapability.Communication.NetManager.Core')) return true
    try {
      const handle = connection.getDefaultNetSync()
      if (!handle || handle.netId < 100) return false
      const caps = connection.getNetCapabilitiesSync(handle)
      const list = caps.networkCap
      if (!list || !list.length) return false
      for (const cap of list) {
        if (cap === connection.NetCap.NET_CAPABILITY_VALIDATED) return true
      }
      return false
    } catch {
      // Do not block requests if the device/previewer restricts NetManager queries.
      return true
    }
  }

  private update(next: boolean): void {
    const wasOnline = this.onlineState
    this.onlineState = next
    AppStorage.setOrCreate('online', next)
    if (!wasOnline && next) {
      this.listeners.forEach((fn: ReconnectListener) => {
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
      conn.on('netUnavailable', () => { this.update(false) })
      conn.on('netLost', () => { this.update(this.probe()) })
      conn.register(() => { this.update(this.probe()) })
    } catch {
      this.netConn = undefined
      this.update(true)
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
