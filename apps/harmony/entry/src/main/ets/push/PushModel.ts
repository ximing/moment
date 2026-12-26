// A push is only a hint. A session-bound GET must resolve its notification before routing.
export function clickableId(value?: Object): string {
  return typeof value === 'string' && /^[\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12}$/i.test(value) ? value : ''
}

export function notificationLink(page: string, id: string, period: string): string {
  if (!/^[a-zA-Z0-9_-]{1,256}$/.test(id)) return ''
  if (page === 'invite' && id.length === 64) return 'moment://invites/' + id
  if (page === 'moment') return 'moment://moments/' + id
  if (page !== 'chain') return ''
  const recap = /^\d{4}-(?:0[1-9]|1[0-2])$/.test(period) ? '/recaps/' + period : ''
  return 'moment://chains/' + id + recap
}

// Serialize rotations, revocations and account transitions. One failed operation
// should never prevent the next foreground reconciliation.
export class PushQueue {
  private pending: Promise<void> = Promise.resolve()

  run(task: () => Promise<void>): Promise<void> {
    const current = this.pending.then(task)
    this.pending = current.catch(() => {})
    return current
  }
}

export function deviceAction(userId: string, owner: string, pendingDelete: boolean): string {
  if (pendingDelete || (owner && userId !== owner)) return 'remove'
  return owner ? 'renew' : 'off'
}

// Assign before publishing incoming: an ArkUI watcher can finish navigation synchronously.
export class PushNavigation {
  private link: string = ''
  private notice: string = ''
  private epoch: number = -1

  track(link: string, notice: string, epoch: number): void {
    this.link = link
    this.notice = notice
    this.epoch = epoch
  }

  clear(): void {
    this.track('', '', -1)
  }

  settle(link: string, opened: boolean, epoch: number): string {
    if (!link || link !== this.link) return ''
    const notice = opened && this.epoch === epoch ? this.notice : ''
    this.clear()
    return notice
  }
}
