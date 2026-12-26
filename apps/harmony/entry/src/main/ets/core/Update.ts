// StoreKit owns the download and installation. An automatic check only offers
// the update. A manual check or a tap on that offer may open the system dialog.
export class StoreUpdate {
  phase: string = 'idle'
  private lastChecked: number = 0
  private query: () => Promise<boolean>
  private show: () => Promise<boolean>
  private publish: (state: string) => void

  constructor(query: () => Promise<boolean>, show: () => Promise<boolean>, publish: (state: string) => void) {
    this.query = query
    this.show = show
    this.publish = publish
  }

  private setPhase(next: string): void {
    this.phase = next
    this.publish(next)
  }

  later(): void {
    if (this.phase === 'available') this.setPhase('deferred')
  }

  async check(manual: boolean): Promise<void> {
    if (this.phase === 'checking' || this.phase === 'opening') return
    const fresh = this.lastChecked > 0 && Date.now() - this.lastChecked < 6 * 3600000
    if (!manual && fresh) return
    if (!fresh || this.phase === 'idle') {
      this.lastChecked = Date.now()
      this.setPhase('checking')
      try {
        if (!await this.query()) {
          this.setPhase('idle')
          return
        }
      } catch (e) {
        this.setPhase('idle')
        throw e as Error
      }
    }
    if (!manual) {
      this.setPhase('available')
      return
    }
    this.setPhase('opening')
    try {
      if (!await this.show()) throw new Error('无法打开应用市场')
    } finally {
      this.setPhase('deferred')
    }
  }
}
