import { generateKeyPairSync } from 'node:crypto';
import jwt from 'jsonwebtoken';
import { HarmonyClient, createHarmonyClient, invalidHarmonyTokens } from '../../src/push/harmony.js';

const { privateKey, publicKey } = generateKeyPairSync('rsa', { modulusLength: 2048 });
const account = {
  private_key: privateKey.export({ format: 'pem', type: 'pkcs8' }).toString(),
  key_id: 'test-key', sub_account: 'test-issuer',
};
const noticeId = '811a7541-71d0-45c4-a3b9-40751f057aff';
const device = { token: 'test-harmony-token', noticeId };
const ok = () => new Response(JSON.stringify({ code: '80000000' }));

it('disables Harmony independently without both project ID and an account key', () => {
  expect(createHarmonyClient('', '')).toBeUndefined();
  expect(createHarmonyClient('123', '')).toBeUndefined();
  expect(createHarmonyClient('', '/must-not-read')).toBeUndefined();
});

it('authenticates V3 alert delivery and shares only a notification identifier with the OS', async () => {
  const sent: Request[] = [];
  const client = new HarmonyClient('123', account, async (request: Request) => {
    sent.push(request);
    return ok();
  });
  const result = await client.send([device, { ...device, token: 'another' }, { token: 't3', noticeId: 'notice-b' }]);
  expect(result).toEqual({ invalidTokens: [] });
  expect(sent).toHaveLength(2);
  const first = sent[0];
  expect(first.url).toBe('https://push-api.cloud.huawei.com/v3/123/messages:send');
  expect(first.method).toBe('POST');
  expect(first.redirect).toBe('error');
  expect(first.headers.get('push-type')).toBe('0');
  const bearer = first.headers.get('authorization')!.slice('Bearer '.length);
  const token = jwt.verify(bearer, publicKey, {
    algorithms: ['PS256'], issuer: account.sub_account, complete: true,
    audience: 'https://oauth-login.cloud.huawei.com/oauth2/v3/token',
  });
  expect(token.header.kid).toBe(account.key_id);
  const claims = token.payload as jwt.JwtPayload;
  expect(claims.exp! - claims.iat!).toBe(3600);
  const body = await first.json() as {
    target: { token: string[] };
    payload: { notification: { title: string; clickAction: object } };
    pushOptions?: { testMessage: boolean };
  };
  expect(body.target.token).toEqual([device.token, 'another']);
  expect(body.payload.notification.clickAction).toEqual({
    actionType: 1, action: 'plus.aimo.moment.PUSH_OPEN', data: { momentNoticeId: noticeId },
  });
  expect(body.payload.notification.title).toBe('时刻');
  expect(body.pushOptions?.testMessage).not.toBe(true);
  expect(await sent[1].json()).toMatchObject({ target: { token: ['t3'] } });
});

it('retires only explicitly rejected tokens belonging to this batch, not a project-wide permission error', () => {
  const msg = JSON.stringify({ illegalTokens: { tokenFormatError: ['bad', 'outside'], noRight: ['good'] } });
  for (const code of ['80100000', '80300007']) {
    expect(invalidHarmonyTokens({ code, msg }, ['good', 'bad'])).toEqual(['bad']);
  }
  expect(invalidHarmonyTokens({ code: '80300007', msg: 'invalid' }, ['keep'])).toEqual([]);
});

it('fails closed on authentication, malformed replies and network failures without logging secrets', async () => {
  for (const fake of [
    async () => new Response('not-json'),
    async () => new Response('service unavailable', { status: 503 }),
    async () => new Response(JSON.stringify({ code: '80200005', msg: device.token })),
    async () => { throw Error(device.token) },
  ]) {
    const service = new HarmonyClient('123', account, fake);
    await expect(service.send([device])).rejects.toThrow(/^HARMONY_PUSH_[A-Z0-9_]+$/);
  }
});
