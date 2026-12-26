import { Container } from 'typedi';
import { NotificationService } from '../notifications/notification.service.js';
import { OUTBOX_PUSH_EXPO, OUTBOX_PUSH_HARMONY } from '../outbox/types.js';
import type { OutboxHandler } from './handlers.js';

/** Each job has its own attempt counter and only executes one transport. */
export const pushHandlers: Record<string, OutboxHandler> = {
  [OUTBOX_PUSH_EXPO]: async (job, { push }) => {
    const args = job as Parameters<NotificationService['sendExpo']>[1];
    try {
      await Container.get(NotificationService).sendExpo(push, args);
    } catch {
      // Third-party error text may contain a device token. Only persist a stable error code.
      throw new Error('EXPO_PUSH_FAILED');
    }
  },
  [OUTBOX_PUSH_HARMONY]: async (job, { push }) => {
    const ids = new Map(job.notices as [string, string][]);
    await Container.get(NotificationService).sendHarmony(push, ids);
  },
};
