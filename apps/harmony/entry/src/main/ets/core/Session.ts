export interface Profile {
  id: string
  email: string
  nickname: string
  avatarUrl: string | null
}

interface Tokens {
  accessToken: string
  refreshToken: string
}
export interface Auth {
  user: Profile
  tokens: Tokens
}
export interface Vault {
  read(): string
  write(secret: string): void
  clear(): void
}
export type Send = (method: string, path: string, token: string, body?: Object) => Promise<string>
export class RequestError extends Error {
  status: number
  details?: Object
  constructor(status: number, code: string, details?: Object) {
    super(code)
    this.status = status
    if (code === 'VALIDATION_ERROR') this.details = details
  }
}

export function transientFailure(e: Error): boolean {
  if (e instanceof RequestError) return e.status === 408 || e.status === 429 || e.status >= 500
  return e.message === 'NETWORK_ERROR'
}

interface ErrorPayload {
  error?: { code?: string; details?: Object }
}

export function response(status: number, result: string): string {
  if (status >= 200 && status < 300) return result
  let payload: ErrorPayload = {}
  try { payload = JSON.parse(result) as ErrorPayload } catch {}
  const code = payload?.error?.code
  throw new RequestError(status,typeof code === 'string' && code ? code : 'HTTP_' + status,payload?.error?.details)
}

function normalizeProfile(user: Profile): Profile {
  return {
    id: user.id,
    email: user.email,
    nickname: user.nickname,
    avatarUrl: typeof user.avatarUrl === 'string' && user.avatarUrl ? user.avatarUrl : null
  }
}

function persistedAuth(auth: Auth): string {
  // HarmonyOS Asset Store caps each SECRET at 1024 bytes. Do not persist
  // expiring presigned avatar URLs or extra server fields in secure storage;
  // /api/auth/me refreshes the avatar on startup.
  const compact: Auth = {
    user: {
      id: auth.user.id,
      email: auth.user.email,
      nickname: auth.user.nickname,
      avatarUrl: null
    },
    tokens: {
      accessToken: auth.tokens.accessToken,
      refreshToken: auth.tokens.refreshToken
    }
  }
  return JSON.stringify(compact)
}

export class Session {
  beforeClear?: (owner: string, explicit: boolean) => void
  private auth: Auth | null = null
  private refreshing: Promise<string> | null = null
  private generation: number = 0
  private store: Vault
  private send: Send
  private publish: (profile: Profile | null) => void

  constructor(store: Vault, send: Send, publish: (profile: Profile | null) => void) {
    this.store = store
    this.send = send
    this.publish = publish
  }

  get userId(): string { return this.auth?.user.id || '' }
  get access(): string { return this.auth?.tokens.accessToken || '' }
  get epoch(): number { return this.generation }

  restore(): void {
    const secret = this.store.read()
    if (!secret) return
    const parsed = JSON.parse(secret) as Auth
    if (!parsed || !parsed.user || !parsed.user.id || !parsed.tokens || !parsed.tokens.accessToken || !parsed.tokens.refreshToken) {
      return
    }
    this.auth = {
      user: normalizeProfile(parsed.user),
      tokens: {
        accessToken: parsed.tokens.accessToken,
        refreshToken: parsed.tokens.refreshToken
      }
    }
    this.publish(this.auth.user)
    const initial = this.auth
    this.get<Profile>('/api/auth/me').then((user: Profile) => {
      if (this.auth === initial) this.update(user)
    }).catch(() => { /* Keep the cached identity offline. */ })
  }

  update(user: Profile): void {
    if (!this.auth || this.userId !== user.id) return
    const next = normalizeProfile(user)
    const updated: Auth = { user: next, tokens: this.auth.tokens }
    if (next.email !== this.auth.user.email || next.nickname !== this.auth.user.nickname) {
      this.store.write(persistedAuth(updated))
    }
    this.auth = updated
    this.publish(next)
  }

  private save(auth: Auth): void {
    if (!auth.user || !auth.user.id || !auth.tokens || !auth.tokens.accessToken || !auth.tokens.refreshToken) {
      throw new Error('INVALID_SESSION')
    }
    const clean: Auth = {
      user: normalizeProfile(auth.user),
      tokens: {
        accessToken: auth.tokens.accessToken,
        refreshToken: auth.tokens.refreshToken
      }
    }
    this.store.write(persistedAuth(clean))
    this.auth = clean
    this.publish(clean.user)
  }

  async exchangeSignIn(code: string, verifier: string, localPassword: string): Promise<void> {
    const body: Record<string, string> = { code: code, verifier: verifier }
    if (localPassword) body.localPassword = localPassword
    const version = ++this.generation
    const raw = await this.send('POST', '/api/auth/oidc/mobile-exchange', '', body)
    if (version === this.generation) this.save(JSON.parse(raw) as Auth)
  }

  async login(email: string, password: string, nickname?: string): Promise<void> {
    const body: Record<string,string> = { email: email.trim().toLowerCase(), password: password }
    if (nickname !== undefined) body.nickname = nickname.trim()
    const version = ++this.generation
    const raw = await this.send('POST',nickname !== undefined ? '/api/auth/register' : '/api/auth/login','',body)
    if (version === this.generation) this.save(JSON.parse(raw) as Auth)
  }

  clear(explicit: boolean = false): void {
    if (this.userId) {
      try { this.beforeClear?.(this.userId,explicit) } catch { /* Logout must always revoke the session. */ }
    }
    this.generation++
    this.auth = null
    this.refreshing = null
    this.publish(null)
    this.store.clear()
  }

  logout(): void {
    const current = this.auth
    this.clear(true)
    if (current) {
      const body: Record<string,string> = { refreshToken: current.tokens.refreshToken }
      this.send('POST','/api/auth/logout',current.tokens.accessToken,body).catch(() => {})
    }
  }

  // Re-read the shared Asset Store to see whether a sibling process
  // (e.g. ShareExtensionAbility) already rotated the access/refresh tokens.
  private syncFromStore(expectedUserId: string): Auth | null {
    try {
      const raw = this.store.read()
      if (!raw) return null
      const parsed = JSON.parse(raw) as Auth
      if (!parsed?.user?.id || parsed.user.id !== expectedUserId ||
        !parsed.tokens?.accessToken || !parsed.tokens?.refreshToken) return null
      const currentAvatar = this.auth?.user.id === expectedUserId ? this.auth.user.avatarUrl : null
      const merged: Auth = {
        user: normalizeProfile({
          id: parsed.user.id,
          email: parsed.user.email,
          nickname: parsed.user.nickname,
          avatarUrl: parsed.user.avatarUrl || currentAvatar
        }),
        tokens: {
          accessToken: parsed.tokens.accessToken,
          refreshToken: parsed.tokens.refreshToken
        }
      }
      return merged
    } catch {
      return null
    }
  }

  // One refresh for all concurrent JSON and event-stream requests. A late 401
  // from the preceding access token reuses the replacement instead of rotating it again.
  async recover(previous: string, version: number): Promise<string> {
    if (this.generation !== version || !this.auth) throw new Error('UNAUTHORIZED')
    if (this.access !== previous) return this.access
    if (!this.refreshing) {
      const current = this.auth
      const stored = this.syncFromStore(current.user.id)
      if (stored && stored.tokens.accessToken !== previous) {
        this.auth = stored
        return this.access
      }
      const refreshToken = stored && stored.tokens.refreshToken !== current.tokens.refreshToken
        ? stored.tokens.refreshToken
        : current.tokens.refreshToken
      this.refreshing = this.rotate(refreshToken, version, current.user.id).finally(() => {
        if (this.generation === version) this.refreshing = null
      })
    }
    return this.refreshing
  }

  private async rotate(token: string, version: number, expectedUserId: string): Promise<string> {
    const body: Record<string,string> = { refreshToken: token }
    try {
      const raw = await this.send('POST','/api/auth/refresh','',body)
      if (version !== this.generation) throw new Error('UNAUTHORIZED')
      this.save(JSON.parse(raw) as Auth)
      return this.access
    } catch (e) {
      if (version === this.generation && e instanceof RequestError && e.status === 401) {
        // Another process may have rotated the refresh token while our call was in flight.
        const latest = this.syncFromStore(expectedUserId)
        if (latest && latest.tokens.refreshToken !== token) {
          this.auth = latest
          return this.access
        }
        this.clear()
      }
      throw e
    }
  }

  private async request<T>(method: string, path: string, body?: Object): Promise<T> {
    if (!this.auth || !path.startsWith('/api/')) throw new Error('UNAUTHORIZED')
    const version = this.generation
    let token = this.access
    for (let attempt = 0; attempt < 2; attempt++) {
      try {
        const raw = await this.send(method,path,token,body)
        if (this.generation !== version) throw new Error('UNAUTHORIZED')
        return (raw ? JSON.parse(raw) : undefined) as T
      } catch (e) {
        if (this.generation !== version || !(e instanceof RequestError) || e.status !== 401) throw e
        if (attempt > 0) {
          if (this.access === token) this.clear()
          throw e
        }
        token = await this.recover(token,version)
        if (this.generation !== version) throw new Error('UNAUTHORIZED')
      }
    }
    throw new Error('UNAUTHORIZED')
  }

  get<T>(path: string): Promise<T> { return this.request<T>('GET',path) }
  patch<T>(path: string, body?: Object): Promise<T> { return this.request<T>('PATCH',path,body) }
  post<T>(path: string, body?: Object): Promise<T> { return this.request<T>('POST',path,body) }
  put<T>(path: string, body?: Object): Promise<T> { return this.request<T>('PUT',path,body) }
  delete<T>(path: string): Promise<T> { return this.request<T>('DELETE',path) }
}
