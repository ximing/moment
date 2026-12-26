import { readFileSync } from 'node:fs';
import { createPrivateKey } from 'node:crypto';
import jwt from 'jsonwebtoken';
import { z } from 'zod';
import type { HarmonyDelivery, HarmonyTarget, PushSendOutcome } from './push-service.js';

const credentials = z.object({
  private_key: z.string().min(1),
  key_id: z.string().min(1),
  sub_account: z.string().min(1),
});
type Account = z.infer<typeof credentials>;
type Transport = (request: Request) => Promise<Response>;
interface Reply { code: string; msg?: string }

export function createHarmonyClient(projectId: string, file: string): HarmonyClient | undefined {
  if (!projectId || !file) return undefined;
  try {
    return new HarmonyClient(projectId, credentials.parse(JSON.parse(readFileSync(file, 'utf8'))));
  } catch {
    // A missing/malformed key must never disable the inbox or the legacy delivery service.
    console.warn('HARMONY_PUSH_ACCOUNT_UNAVAILABLE');
    return undefined;
  }
}

export function invalidHarmonyTokens(reply: Reply, sent: string[]): string[] {
  if (!['80100000', '80300007'].includes(reply.code) || !reply.msg) return [];
  try {
    const rejected: unknown = JSON.parse(reply.msg)?.illegalTokens?.tokenFormatError;
    return Array.isArray(rejected) ? sent.filter((token) => rejected.includes(token)) : [];
  } catch {
    return [];
  }
}

export class HarmonyClient implements HarmonyDelivery {
  private readonly key;
  private readonly url: string;
  private readonly issuer: string;
  private readonly keyId: string;
  private cached = '';
  private renewAt = 0;

  constructor(projectId: string, account: Account, private readonly transport: Transport = fetch) {
    if (!/^\d{1,32}$/.test(projectId)) throw new Error('HARMONY_PUSH_PROJECT');
    this.url = 'https://push-api.cloud.huawei.com/v3/' + projectId + '/messages:send';
    this.key = createPrivateKey(account.private_key);
    if (this.key.asymmetricKeyType !== 'rsa' || (this.key.asymmetricKeyDetails?.modulusLength ?? 0) < 2048) {
      throw new Error('HARMONY_PUSH_KEY');
    }
    this.issuer = account.sub_account;
    this.keyId = account.key_id;
  }

  private authorization(): string {
    const now = Math.floor(Date.now() / 1000);
    if (now >= this.renewAt) {
      this.cached = jwt.sign({ iat: now }, this.key, {
        keyid: this.keyId, algorithm: 'PS256', issuer: this.issuer,
        audience: 'https://oauth-login.cloud.huawei.com/oauth2/v3/token', expiresIn: 3600,
      });
      this.renewAt = now + 3300;
    }
    return 'Bearer ' + this.cached;
  }

  private async sendBatch(noticeId: string, tokens: string[]): Promise<string[]> {
    // Payload deliberately excludes private content, names and bearer-like invitation links.
    const notification = {
      category: 'MARKETING',
      title: '时刻',
      body: '你有一条新通知，点按查看',
      clickAction: {
        actionType: 1, action: 'plus.aimo.moment.PUSH_OPEN', data: { momentNoticeId: noticeId },
      },
    };
    const body = JSON.stringify({ payload: { notification }, target: { token: tokens } });
    let result: Reply;
    try {
      const response = await this.transport(new Request(this.url, {
        method: 'POST', redirect: 'error', signal: AbortSignal.timeout(8000),
        headers: { 'content-type': 'application/json', 'push-type': '0', authorization: this.authorization() },
        body,
      }));
      if (!response.ok) throw new Error();
      result = await response.json() as Reply;
      if (typeof result.code !== 'string') throw new Error();
    } catch {
      throw new Error('HARMONY_PUSH_TRANSPORT');
    }
    if (result.code === '80000000') return [];
    const invalid = invalidHarmonyTokens(result, tokens);
    if (result.code === '80100000' || invalid.length === tokens.length) return invalid;
    if (result.code === '80200005') this.renewAt = 0;
    // Never propagate a provider message, as it may contain an entire device token.
    throw new Error('HARMONY_PUSH_' + (/^\d{8}$/.test(result.code) ? result.code : 'REJECTED'));
  }

  async send(messages: HarmonyTarget[]): Promise<PushSendOutcome> {
    const grouped = new Map<string, string[]>();
    for (const { token, noticeId } of messages) {
      const tokens = grouped.get(noticeId) ?? [];
      tokens.push(token);
      grouped.set(noticeId, tokens);
    }
    const batches: Array<{ noticeId: string; tokens: string[] }> = [];
    for (const [noticeId, tokens] of grouped) {
      for (let i = 0; i < tokens.length; i += 1000) {
        batches.push({ noticeId, tokens: tokens.slice(i, i + 1000) });
      }
    }
    const invalidTokens: string[] = [];
    let error: Error | undefined;
    let cursor = 0;
    const worker = async (): Promise<void> => {
      while (cursor < batches.length) {
        const batch = batches[cursor++];
        try {
          invalidTokens.push(...await this.sendBatch(batch.noticeId, batch.tokens));
        } catch (e) {
          error = e as Error;
        }
      }
    };
    await Promise.all(Array.from({ length: Math.min(batches.length, 6) }, worker));
    if (error) throw error;
    return { invalidTokens };
  }
}
