import { randomUUID } from 'node:crypto';
import { and, desc, eq, inArray, isNull, lt, or, type SQL } from 'drizzle-orm';
import type {
  MarkNotificationsReadInput,
  NotificationDto,
  NotificationListResponse,
} from '@moment/dto';
import { BadRequestError, NotFoundError } from 'routing-controllers';
import { Service } from 'typedi';
import { db } from '../db/index.js';
import { harmonyPushTokens, notifications, outbox, pushTokens, type Notification } from '../db/schema.js';
import { emitOutbox } from '../outbox/outbox.js';
import { OUTBOX_PUSH_EXPO, OUTBOX_PUSH_HARMONY } from '../outbox/types.js';
import type { PushService } from '../push/push-service.js';
import { NOTIFICATION_REACTION_CREATED, type NotificationType } from './types.js';

/** 通知游标：base64url(JSON {t: <createdAt epochMs>, i: <notificationId>})，降序「严格早于」语义 */
function encodeCursor(t: number, i: string): string {
  return Buffer.from(JSON.stringify({ t, i }), 'utf8').toString('base64url');
}

function decodeCursor(raw: string): { t: number; i: string } {
  let parsed: unknown;
  try {
    parsed = JSON.parse(Buffer.from(raw, 'base64url').toString('utf8'));
  } catch {
    throw new BadRequestError('INVALID_CURSOR');
  }
  const p = parsed as { t?: unknown; i?: unknown };
  if (typeof p.t !== 'number' || !Number.isSafeInteger(p.t) || typeof p.i !== 'string' || p.i.length === 0) {
    throw new BadRequestError('INVALID_CURSOR');
  }
  return { t: p.t, i: p.i };
}

@Service()
export class NotificationService {
  /** 通知列表（仅本人，降序新→旧；unread=true 只看未读）。 */
  async list(
    userId: string,
    query: { unread?: string; cursor?: string; limit?: string }
  ): Promise<NotificationListResponse> {
    let limit = 20;
    if (query.limit !== undefined) {
      limit = Number(query.limit);
      if (!Number.isInteger(limit) || limit < 1 || limit > 50) {
        throw new BadRequestError('INVALID_LIMIT');
      }
    }

    const conditions: SQL[] = [eq(notifications.userId, userId)];
    if (query.unread === 'true') conditions.push(isNull(notifications.readAt));
    if (query.cursor !== undefined && query.cursor !== '') {
      const cur = decodeCursor(query.cursor);
      const before = new Date(cur.t);
      conditions.push(
        or(lt(notifications.createdAt, before), and(eq(notifications.createdAt, before), lt(notifications.id, cur.i))) as SQL,
      );
    }

    const rows = await db
      .select()
      .from(notifications)
      .where(and(...conditions))
      .orderBy(desc(notifications.createdAt), desc(notifications.id))
      .limit(limit + 1);

    const hasMore = rows.length > limit;
    const page = hasMore ? rows.slice(0, limit) : rows;
    const last = page[page.length - 1];
    return {
      notifications: page.map((n) => this.toDto(n)),
      nextCursor: hasMore && last ? encodeCursor(last.createdAt.getTime(), last.id) : null,
    };
  }

  async getOne(userId: string, id: string): Promise<NotificationDto> {
    const [row] = await db.select().from(notifications)
      .where(and(eq(notifications.id, id), eq(notifications.userId, userId))).limit(1);
    if (!row) throw new NotFoundError('NOTIFICATION_NOT_FOUND');
    return this.toDto(row);
  }

  /** 标已读：仅本人的行生效，混入他人 id 静默忽略（不报错、不泄露他人通知存在性）。 */
  async markRead(userId: string, input: MarkNotificationsReadInput): Promise<void> {
    await db
      .update(notifications)
      .set({ readAt: new Date() })
      .where(and(eq(notifications.userId, userId), inArray(notifications.id, input.ids), isNull(notifications.readAt)));
  }

  /**
   * 扇出（仅 worker 调用，请求路径禁用——spec §5.4）：
   * 1) 批量插 notifications 行——幂等防御：已存在同去重键行的用户跳过插行（防 worker 崩溃租约重投导致重复通知）。
   *    去重键按类型区分（Global Constraints）：`reaction.created` = (userId, type, momentId, emoji)
   *    （换表情 = 新通知），其余 = (userId, type, momentId)；payload 无 momentId 时跳过去重直接插行
   *    （drizzle 的 json 列不可直接做 eq 条件，取出后应用层比对；type 为 varchar，
   *    已在 SQL 层 `eq(notifications.type, args.type)` 收窄，长链/老用户下不取回全量历史通知）；
   * 2) push=true 时全量 userIds 参与分发。启用鸿蒙时与站内通知同事务创建独立的渠道任务，
   *    分别退避重试，避免重放已成功的渠道。未启用时保留原有 Expo 路径。
   * 3) send 返回的 invalidTokens 置 invalidated_at（spec §3 push_tokens）。
   */
  async fanoutNotifications(
    deps: { push: PushService; outboxId?: string },
    args: { userIds: string[]; type: NotificationType; payload: Record<string, unknown>; push: boolean }
  ): Promise<void> {
    if (args.userIds.length === 0) return;
    const momentId = typeof args.payload.momentId === 'string' ? args.payload.momentId : null;
    const emoji = typeof args.payload.emoji === 'string' ? args.payload.emoji : null;

    const existingRows = await db
      .select({ id: notifications.id, userId: notifications.userId, type: notifications.type, payload: notifications.payload })
      .from(notifications)
      .where(and(inArray(notifications.userId, args.userIds), eq(notifications.type, args.type)));
    // 无 momentId 的类型不做去重（避免与所有历史无 momentId 通知误判）
    const noticeIds =
      momentId === null
        ? new Map<string, string>()
        : new Map(
            existingRows
              .filter((r) => {
                const p = r.payload as { momentId?: unknown; emoji?: unknown };
                if (r.type !== args.type || p.momentId !== momentId) return false;
                // reaction.created 去重键含 emoji：换表情 = 新通知（Global Constraints）
                if (args.type === NOTIFICATION_REACTION_CREATED) return p.emoji === emoji;
                return true;
              })
              .map((r) => [r.userId, r.id] as const)
          );

    const inserts = args.userIds.filter((uid) => !noticeIds.has(uid)).map((userId) => {
      const id = randomUUID();
      noticeIds.set(userId, id);
      return { id, userId, type: args.type, payload: args.payload };
    });
    if (args.push && deps.push.harmony) {
      await db.transaction(async (tx) => {
        if (deps.outboxId) {
          // Serialize against an overlapping lease. This marker and the two tasks commit together.
          const [source] = await tx.select({ payload: outbox.payload }).from(outbox)
            .where(eq(outbox.id, deps.outboxId)).for('update');
          if (!source) throw new Error('PUSH_SOURCE_MISSING');
          const original = source.payload as Record<string, unknown>;
          if (original._pushJobsQueued === deps.outboxId) return;
          await tx.update(outbox).set({ payload: { ...original, _pushJobsQueued: deps.outboxId } })
            .where(eq(outbox.id, deps.outboxId));
        }
        if (inserts.length) await tx.insert(notifications).values(inserts);
        // Keep the current event's Expo snapshot even when a prior comment shares its inbox id.
        const { title, body, data } = args.payload;
        await emitOutbox(tx, OUTBOX_PUSH_EXPO, {
          userIds: args.userIds, type: args.type, payload: { title, body, data },
        });
        // Re-resolve device bindings at delivery time. No token or private content enters this job.
        await emitOutbox(tx, OUTBOX_PUSH_HARMONY, { notices: [...noticeIds] });
      });
      return;
    }
    if (inserts.length) await db.insert(notifications).values(inserts);
    if (args.push) await this.sendExpo(deps.push, args);
  }

  async sendHarmony(push: PushService, noticeIds: Map<string, string>): Promise<void> {
    const delivery = push.harmony;
    if (!delivery) throw new Error('HARMONY_PUSH_DISABLED');
    try {
      const rows = await db.select().from(harmonyPushTokens)
        .where(inArray(harmonyPushTokens.userId, [...noticeIds.keys()]));
      if (!rows.length) return;
      const outcome = await delivery.send(rows.map((row) => ({
        token: row.token, noticeId: noticeIds.get(row.userId)!,
      })));
      const invalid = new Set(outcome.invalidTokens);
      // Re-registration allocates a fresh row id, so a late reply cannot evict a new binding.
      const ids = rows.filter((row) => invalid.has(row.token)).map((row) => row.id);
      if (ids.length) await db.delete(harmonyPushTokens).where(inArray(harmonyPushTokens.id, ids));
    } catch (err) {
      // Outbox persists errors. Discard provider messages, URLs and any device identifiers.
      const code = err instanceof Error && /^HARMONY_PUSH_(?:TRANSPORT|REJECTED|[0-9]{8})$/.test(err.message)
        ? err.message : 'HARMONY_PUSH_FAILED';
      throw new Error(code);
    }
  }

  async sendExpo(
    push: PushService,
    args: { userIds: string[]; type: NotificationType; payload: Record<string, unknown> }
  ): Promise<void> {
    const tokenRows = await db
      .select()
      .from(pushTokens)
      .where(and(inArray(pushTokens.userId, args.userIds), isNull(pushTokens.invalidatedAt)));
    if (tokenRows.length === 0) return;

    const title = typeof args.payload.title === 'string' ? args.payload.title : '时刻';
    const body = typeof args.payload.body === 'string' ? args.payload.body : '你有新的动态';
    const outcome = await push.send(
      tokenRows.map((t) => ({
        to: t.expoToken,
        title,
        body,
        data: { type: args.type, ...(args.payload.data as Record<string, unknown> | undefined) },
      }))
    );
    if (outcome.invalidTokens.length > 0) {
      await db
        .update(pushTokens)
        .set({ invalidatedAt: new Date() })
        .where(inArray(pushTokens.expoToken, outcome.invalidTokens));
    }
  }

  private toDto(n: Notification): NotificationDto {
    return {
      id: n.id,
      type: n.type,
      payload: n.payload as Record<string, unknown>,
      readAt: n.readAt ? n.readAt.toISOString() : null,
      createdAt: n.createdAt.toISOString(),
    };
  }
}
