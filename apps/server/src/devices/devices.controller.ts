import { harmonyInstallationId, registerHarmonyPushSchema, registerPushTokenSchema, type UserProfile } from '@moment/dto';
import { createHash, randomUUID } from 'node:crypto';
import { and, eq, ne } from 'drizzle-orm';
import {
  Authorized, Body, CurrentUser, Delete, Get, HttpCode, HttpError, JsonController, OnUndefined, Param, Post,
} from 'routing-controllers';
import { Service } from 'typedi';
import { db } from '../db/index.js';
import { getPushService } from '../push/factory.js';
import { harmonyPushTokens, pushTokens } from '../db/schema.js';

@JsonController('/devices')
@Service()
export class DevicesController {
  /**
   * 注册/心跳：expo_token 全局唯一 upsert（同 token 换账号=重新绑定），每次刷新 last_seen_at。
   * 一条 INSERT ... ON DUPLICATE KEY UPDATE——先查后写在并发/双击重复注册时会撞唯一索引（500）。
   */
  @Post('/push-token')
  @Authorized()
  @HttpCode(204)
  @OnUndefined(204)
  async register(@Body() body: unknown, @CurrentUser() user: UserProfile): Promise<void> {
    const input = registerPushTokenSchema.parse(body);
    await db
      .insert(pushTokens)
      .values({
        id: randomUUID(),
        userId: user.id,
        expoToken: input.expoToken,
        platform: input.platform,
        lastSeenAt: new Date(),
        invalidatedAt: null,
      })
      .onDuplicateKeyUpdate({
        set: { userId: user.id, platform: input.platform, lastSeenAt: new Date(), invalidatedAt: null },
      });
  }

  @Get('/harmony-push')
  @Authorized()
  harmonyAvailability(): { enabled: boolean } {
    return { enabled: !!getPushService().harmony };
  }

  @Post('/harmony-push')
  @Authorized()
  @HttpCode(204)
  @OnUndefined(204)
  async registerHarmony(@Body() body: unknown, @CurrentUser() user: UserProfile): Promise<void> {
    if (!getPushService().harmony) throw new HttpError(503, 'HARMONY_PUSH_DISABLED');
    const { installationId, token } = registerHarmonyPushSchema.parse(body);
    const tokenHash = createHash('sha256').update(token).digest('hex');
    const row = { id: randomUUID(), userId: user.id, installationId, tokenHash, token, lastSeenAt: new Date() };
    try {
      await db.transaction(async (tx) => {
        // Rotations replace the previous token. A sign-in on the same device rebinds it.
        await tx.delete(harmonyPushTokens).where(and(
          eq(harmonyPushTokens.installationId, installationId), ne(harmonyPushTokens.tokenHash, tokenHash),
        ));
        await tx.insert(harmonyPushTokens).values(row).onDuplicateKeyUpdate({ set: row });
      });
    } catch {
      // Drizzle errors may include query parameters. Keep the token out of logs.
      throw new HttpError(503, 'HARMONY_PUSH_UNAVAILABLE');
    }
  }

  @Delete('/harmony-push/:installationId')
  @Authorized()
  @HttpCode(204)
  @OnUndefined(204)
  async unregisterHarmony(@Param('installationId') id: string, @CurrentUser() user: UserProfile): Promise<void> {
    // Allow opt-out even if credentials have since been removed from this server.
    const installation = harmonyInstallationId.parse(id);
    await db.delete(harmonyPushTokens).where(and(
      eq(harmonyPushTokens.installationId, installation), eq(harmonyPushTokens.userId, user.id),
    ));
  }
}
