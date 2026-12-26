import 'reflect-metadata';
import { jest } from '@jest/globals';
import { type UserProfile, registerPushTokenSchema } from '@moment/dto';
import { MySqlDialect } from 'drizzle-orm/mysql-core';
import type { SQL } from 'drizzle-orm';
import { harmonyPushTokens, notifications, outbox, pushTokens, type NewOutboxRow } from '../../src/db/schema.js';
import type { HarmonyTarget, PushMessage, PushService } from '../../src/push/push-service.js';

// Exercise the real controllers, query predicates and fanout. No real database, credentials or network.
const dialect = new MySqlDialect();
const selects = new Map<unknown, object[]>();
const writes: { table: unknown; row: unknown }[] = [];
const filters: unknown[][] = [];
const warnings: unknown[] = [];
const transport: PushService = { send: async () => ({ invalidTokens: [] }) };
const jobs: NewOutboxRow[] = [];
const fake = {
  transaction: async (task: (tx: unknown) => Promise<void>) => task(fake),
  select: () => ({
    from: (table: unknown) => ({
      where: (clause: SQL) => {
        const { params } = dialect.sqlToQuery(clause);
        filters.push(params);
        if (table === outbox) {
          const matches = params[0] === 'pending'
            ? jobs.filter((j) => j.status === 'pending' && !j.nextRetryAt)
            : jobs.filter((j) => params.includes(j.id));
          return Object.assign(matches, {
            for: () => matches,
            orderBy: () => ({ limit: (n: number) => ({ for: () => matches.slice(0, n) }) }),
          });
        }
        const rows = selects.get(table) ?? [];
        return Object.assign(rows, { limit: (n: number) => rows.slice(0, n) });
      },
    }),
  }),
  insert: (table: unknown) => ({
    values: (row: unknown) => {
      writes.push({ table, row });
      if (table === outbox) jobs.push({ attempts: 0, ...row as NewOutboxRow });
      return { onDuplicateKeyUpdate: ({ set }: { set: unknown }) => expect(set).toEqual(row) };
    },
  }),
  update: (table: unknown) => ({
    set: (changes: object) => ({
      where: (clause: SQL) => {
        if (table !== outbox) throw Error('unexpected write');
        const ids = dialect.sqlToQuery(clause).params;
        jobs.filter((j) => ids.includes(j.id)).forEach((job) => Object.assign(job, changes));
      },
    }),
  }),
  delete: () => ({ where: (clause: SQL) => filters.push(dialect.sqlToQuery(clause).params) }),
};

jest.unstable_mockModule('../../src/config.js', () => ({ config: { WORKER_BATCH_SIZE: 20 } }));
jest.unstable_mockModule('../../src/worker/handlers.js', () => ({ handlers: {} }));
jest.unstable_mockModule('../../src/db/index.js', () => ({ db: fake }));
jest.unstable_mockModule('../../src/push/factory.js', () => ({ getPushService: () => transport }));
jest.unstable_mockModule('../../src/utils/logger.js', () => ({
  logger: { warn: (message: string, data: unknown) => warnings.push({ message, data }), error: () => {} },
}));
const { runOutboxBatch } = await import('../../src/worker/processor.js');
const { pushHandlers } = await import('../../src/worker/push.js');
const { NotificationService } = await import('../../src/notifications/notification.service.js');
const { DevicesController } = await import('../../src/devices/devices.controller.js');
const user = { id: 'alice' } as UserProfile;
const body = { installationId: 'f19bc635-b14e-4dcf-89c9-5ad91b154ec1', token: 'Harmony-device-token' };
const service = new NotificationService();
const devices = new DevicesController();
const payload = { momentId: 'm', title: 'private', body: 'private-message', data: { momentId: 'm' } };
const args = { type: 'moment.created' as const, userIds: ['alice', 'bob'], payload, push: true };

beforeEach(() => {
  deletesAndWrites();
  selects.clear();
  jobs.length = 0;
  delete transport.harmony;
});

function deletesAndWrites(): void {
  writes.length = 0;
  filters.length = 0;
  warnings.length = 0;
}

it('does not accept Harmony as Expo or store an opt-in without a configured channel', async () => {
  expect(devices.harmonyAvailability()).toEqual({ enabled: false });
  await expect(devices.registerHarmony(body, user)).rejects.toThrow('HARMONY_PUSH_DISABLED');
  expect(registerPushTokenSchema.safeParse({ expoToken: body.token, platform: 'harmony' }).success).toBe(false);
  expect(writes).toEqual([]);
});

it('registers rotations as new bindings and scopes deregistration to the signed-in user', async () => {
  transport.harmony = { send: async () => ({ invalidTokens: [] }) };
  expect(devices.harmonyAvailability().enabled).toBe(true);
  await expect(devices.registerHarmony({ ...body, token: '' }, user)).rejects.toThrow();
  await devices.registerHarmony(body, user);
  const rotated = { ...body, token: body.token.toLowerCase() };
  await devices.registerHarmony(rotated, user);
  expect(writes[0].table).toBe(harmonyPushTokens);
  const [a, b] = writes.map((w) => w.row as typeof harmonyPushTokens.$inferInsert);
  expect(a).toMatchObject({ ...body, userId: user.id });
  expect(b).toMatchObject({ ...rotated, userId: user.id });
  expect(a.id).not.toBe(b.id);
  expect(a.tokenHash).not.toBe(b.tokenHash);
  expect(filters[1]).toEqual([body.installationId, b.tokenHash]);
  delete transport.harmony;
  await devices.unregisterHarmony(body.installationId, user);
  expect(filters.at(-1)).toEqual([body.installationId, user.id]);
});

it('notification details are never looked up without the current user', async () => {
  await expect(service.getOne(user.id, 'wrong-account')).rejects.toThrow('NOTIFICATION_NOT_FOUND');
  expect(filters.at(-1)).toEqual(['wrong-account', user.id]);
});

it('a retry reuses prior notification IDs and sends only opaque IDs to the right devices', async () => {
  const sent: HarmonyTarget[] = [];
  const expo: PushMessage[] = [];
  selects.set(notifications, [{ id: 'previous', userId: 'alice', type: args.type, payload }]);
  selects.set(harmonyPushTokens, [
    { id: 'old', token: 'a', userId: 'alice' }, { id: 'current', token: 'b', userId: 'bob' },
  ]);
  selects.set(pushTokens, [{ expoToken: 'legacy' }]);
  const push: PushService = {
    send: async (messages) => { expo.push(...messages); return { invalidTokens: [] }; },
    harmony: { send: async (messages) => { sent.push(...messages); return { invalidTokens: ['a'] }; } },
  };
  await service.fanoutNotifications({ push }, args);
  expect(sent).toEqual([]);
  expect(expo).toEqual([]);
  expect(await runOutboxBatch({ push, handlers: pushHandlers })).toMatchObject({ done: 2 });
  const rows = writes[0].row as typeof notifications.$inferInsert[];
  expect(rows).toHaveLength(1);
  expect(rows[0].userId).toBe('bob');
  expect(sent).toEqual([{ token: 'a', noticeId: 'previous' }, { token: 'b', noticeId: rows[0].id }]);
  expect(filters).toContainEqual(['old']);
  expect(expo).toEqual([{ to: 'legacy', title: payload.title, body: payload.body, data: { type: args.type, momentId: 'm' } }]);
});

it('backfills remain silent; unconfigured deployments retain immediate Expo delivery', async () => {
  const expo: PushMessage[] = [];
  selects.set(pushTokens, [{ expoToken: 'legacy' }]);
  const push: PushService = {
    send: async (messages) => { expo.push(...messages); return { invalidTokens: [] }; },
    harmony: { send: async () => { throw Error('unexpected') } },
  };
  await service.fanoutNotifications({ push }, { ...args, push: false });
  expect(expo).toEqual([]);
  delete push.harmony;
  await service.fanoutNotifications({ push }, args);
  expect(writes).toHaveLength(2);
  expect(expo).toHaveLength(1);
  expect(jobs).toEqual([]);
});

it.each(['harmony', 'expo'] as const)('only retries the failed %s job, even after a parent lease replay', async (failed) => {
  const calls = { harmony: 0, expo: 0 };
  const send = async (channel: keyof typeof calls) => {
    if (++calls[channel] === 1 && channel === failed) throw Error('never-log-this');
    return { invalidTokens: [] };
  };
  const push: PushService = { send: () => send('expo'), harmony: { send: () => send('harmony') } };
  selects.set(harmonyPushTokens, [{ id: 'binding', userId: 'alice', token: 'never-log-this' }]);
  selects.set(pushTokens, [{ expoToken: 'legacy' }]);
  const parent = { id: 'source', status: 'pending' as const, type: 'invite.created', payload: { inviteId: 'invite' } };
  jobs.push(parent);
  const deps = {
    push,
    handlers: {
      ...pushHandlers,
      'invite.created': async (_payload: object, context: { push: PushService }) =>
        service.fanoutNotifications(context, {
          type: 'invite.created', payload: { inviteToken: 'private' }, userIds: ['alice'], push: true,
        }),
    },
  };
  expect(await runOutboxBatch(deps)).toMatchObject({ done: 1 });
  expect(jobs).toHaveLength(3);
  expect(calls).toEqual({ harmony: 0, expo: 0 });
  expect(JSON.stringify(jobs.find((j) => j.type === 'push.harmony')?.payload)).not.toContain('private');
  // Simulate a crash after committing fanout but before the parent is marked done.
  parent.status = 'pending';
  expect(await runOutboxBatch(deps)).toEqual({ claimed: 3, done: 2, retried: 1, failed: 0 });
  expect(calls).toEqual({ harmony: 1, expo: 1 });
  const retry = jobs.find((j) => j.type === 'push.' + failed)!;
  expect(retry).toMatchObject({ status: 'pending', attempts: 1 });
  expect(retry.nextRetryAt).toBeInstanceOf(Date);
  expect(retry.lastError).not.toContain('never-log-this');
  expect(JSON.stringify(warnings)).not.toContain('never-log-this');
  retry.nextRetryAt = null; // advance the test clock
  expect(await runOutboxBatch(deps)).toEqual({ claimed: 1, done: 1, retried: 0, failed: 0 });
  expect(calls).toEqual({ harmony: 1, expo: 1, [failed]: 2 });
  expect(jobs).toHaveLength(3);
  expect(writes.filter((w) => w.table === notifications)).toHaveLength(1);
});
