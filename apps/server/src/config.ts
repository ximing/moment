import { config as loadEnv } from 'dotenv';
import { z } from 'zod';

loadEnv({ path: [`.env.${process.env.NODE_ENV ?? 'development'}`, '.env'] });

export const envSchema = z.object({
  NODE_ENV: z.enum(['development', 'test', 'production']).default('development'),
  PORT: z.coerce.number().default(3000),
  MYSQL_HOST: z.string(),
  MYSQL_PORT: z.coerce.number().default(3306),
  MYSQL_USER: z.string(),
  MYSQL_PASSWORD: z.string(),
  MYSQL_DATABASE: z.string(),
  OIDC_ISSUER: z.string().trim().default(''),
  OIDC_CLIENT_ID: z.string().trim().default(''),
  OIDC_CLIENT_SECRET: z.string().trim().default(''),
  OIDC_AUDIENCE: z.string().trim().default(''),
  OIDC_REDIRECT_URI: z.string().trim().default(''),
  JWT_SECRET: z.string().min(32),
  ACCESS_TOKEN_TTL_SECONDS: z.coerce.number().default(900),
  REFRESH_TOKEN_TTL_DAYS: z.coerce.number().default(30),
  INVITE_TTL_DAYS: z.coerce.number().default(7),
  ATTACHMENT_S3_BUCKET: z.string().min(1),
  ATTACHMENT_S3_PREFIX: z.string().default('dev/attachments'),
  ATTACHMENT_S3_ENDPOINT: z.string().optional(),
  ATTACHMENT_S3_REGION: z.string().default('us-east-1'),
  ATTACHMENT_S3_ACCESS_KEY_ID: z.string().min(1),
  ATTACHMENT_S3_SECRET_ACCESS_KEY: z.string().min(1),
  // 注意：z.coerce.boolean() 会把字符串 'false' 判为 true，必须用 enum + transform。
  // MVP 仅支持私有桶（spec §5.3）：公有桶分支是保留的死代码路径，config 层直接拒绝开启。
  ATTACHMENT_S3_IS_PUBLIC: z
    .enum(['true', 'false'])
    .default('false')
    .refine((v) => v === 'false', { message: 'PUBLIC_BUCKET_UNSUPPORTED: MVP 仅支持私有桶（spec §5.3）' })
    .transform((v) => (v as string) === 'true'),
  // 媒体 GET 预签名：默认 6 小时。alignedGetPresign 的 expiresIn = TTL + 3600，保证整点窗内剩余 ≥ TTL。
  // 上限 7 天（S3 SigV4 IAM 用户上限）。
  PRESIGN_GET_TTL_SECONDS: z.coerce.number().int().min(1).max(7 * 24 * 3600).default(6 * 3600),
  PRESIGN_PUT_TTL_SECONDS: z.coerce.number().int().min(1).default(900),
  /** 头像预签名 GET：默认 6 天。S3 SigV4 IAM 用户上限 7 天。 */
  AVATAR_PRESIGN_TTL_SECONDS: z.coerce.number().int().min(60).max(7 * 24 * 3600).default(6 * 24 * 3600),
  HARMONY_PUSH_PROJECT_ID: z.string().trim().default(''),
  HARMONY_PUSH_ACCOUNT_FILE: z.string().trim().default(''),
  EXPO_ACCESS_TOKEN: z.string().default(''),
  WORKER_POLL_INTERVAL_MS: z.coerce.number().default(2000),
  WORKER_BATCH_SIZE: z.coerce.number().int().min(1).max(100).default(20),
  // Sweeper（worker 进程；spec §5.5 防孤儿）
  SWEEPER_INTERVAL_MS: z.coerce.number().int().min(60_000).default(3_600_000),
  // dry-run 先行：true 时只打日志不删行/对象（生产首轮观察用）
  SWEEPER_DRY_RUN: z
    .enum(['true', 'false'])
    .default('false')
    .transform((v) => v === 'true'),
  MEDIA_UPLOADING_TTL_HOURS: z.coerce.number().int().min(1).default(24),
  MOMENT_SOFT_DELETE_RETENTION_DAYS: z.coerce.number().int().min(1).default(30),
  // E2E 视觉回归（plan Task 14）：默认关闭；=1 时 fixture CLI/seed 才被守卫放行，
  // 且仍要求 NODE_ENV=test + MYSQL_DATABASE=moment_e2e + 私有 loopback 桶。
  MOMENT_E2E: z.enum(['0', '1']).default('0'),
  // E2E fixture 账号凭据：空串视为未配置；真实值只在 ignored 的 .env.e2e / CI 非生产 secret。
  MOMENT_E2E_OWNER_EMAIL: z.preprocess(
    (v) => (v === '' ? undefined : v),
    z.string().email().optional(),
  ),
  // 与注册（dto auth registerSchema）同一最小长度 8。
  MOMENT_E2E_OWNER_PASSWORD: z.preprocess(
    (v) => (v === '' ? undefined : v),
    z.string().min(8).max(72).optional(),
  ),
  MOMENT_E2E_VIEWER_EMAIL: z.preprocess(
    (v) => (v === '' ? undefined : v),
    z.string().email().optional(),
  ),
  MOMENT_E2E_VIEWER_PASSWORD: z.preprocess(
    (v) => (v === '' ? undefined : v),
    z.string().min(8).max(72).optional(),
  ),
  // ---------- AI 月度回顾 LLM（spec §3） ----------
  // OpenAI 兼容端点（DeepSeek/通义/Moonshot 同一协议，环境变量切换）
  LLM_BASE_URL: z.string().url().default('https://api.deepseek.com/v1'),
  // 凭据；空串 = recap 管线整体停用（本地开发默认不配置，扫描照常但跳过派发，spec §3/§8）
  LLM_API_KEY: z.string().default(''),
  // 模型名
  LLM_MODEL: z.string().default('deepseek-chat'),
  // 全局月度 token 预算，默认 0 = 不限；超限走降级（spec §5）
  LLM_MONTHLY_TOKEN_BUDGET: z.coerce.number().int().min(0).default(0),
  // 生成调度时区，默认 Asia/Shanghai（spec §1）
  LLM_RECAP_TZ: z.string().default('Asia/Shanghai'),
  // 输入截断护栏（spec §4）
  LLM_RECAP_MAX_MOMENTS: z.coerce.number().int().min(1).default(100),
  LLM_RECAP_MAX_CHARS: z.coerce.number().int().min(1).default(8000),
  // ---------- 语音转写 ASR（spec voice-moment §4.2；与 LLM_* 完全独立，可单独停用） ----------
  // 阿里云百炼 DashScope fun-asr 异步任务 API
  ASR_BASE_URL: z.string().url().default('https://dashscope.aliyuncs.com/api/v1'),
  // 凭据；空串 = 转写整体停用（语音录制/播放不受影响，停用期发布的 voice 由 handler 落 failed）
  ASR_API_KEY: z.string().default(''),
  // 模型名
  ASR_MODEL: z.string().default('fun-asr'),
  // ---------- 逆地理编码 geocode（spec people-place §4；高德 Web 服务 v3 regeo） ----------
  // 高德 Web 服务 key；空串 = geocode 停用（坐标照存、place_name 留空、outbox 消费即跳过，spec §4/§8）。
  // 隐私：配置后 worker 会把时刻坐标（GCJ-02 换算后）发送到高德（spec §8）。
  AMAP_WEB_KEY: z.string().default(''),
  // ---------- fused retrieval Lance / BA（spec §4.1 / §11 P4）----------
  // server 独占目录；worker 禁止 connect。默认相对 cwd（jest 在 apps/server 下即 apps/server/lancedb_data）。
  LANCEDB_PATH: z.string().min(1).default('./lancedb_data'),
  // 空串 = 内部口一律 401 BA_NOT_CONFIGURED（不区分有没有 Authorization，防探测）。
  BA_AUTH_TOKEN: z.string().default(''),
  // 写入 config（两进程同 schema）；仅 worker embed handler 读它（P5）。server 忽略。
  INTERNAL_API_BASE_URL: z.string().url().default('http://127.0.0.1:3000'),
  // ensure 时按此维建 FixedSizeList；BA vector.length 必须相等。换维必须换目录或删表。
  // 须 ∈ {2560,2048,1536,1024,768,512,256}，否则进程启动 zod 失败。
  MULTIMODAL_EMBEDDING_DIMENSION: z.coerce
    .number()
    .int()
    .refine((n) => [2560, 2048, 1536, 1024, 768, 512, 256].includes(n), {
      message: 'MULTIMODAL_EMBEDDING_DIMENSION must be one of 2560,2048,1536,1024,768,512,256',
    })
    .default(2560),
  // ---------- fused retrieval DashScope embedding（spec §4.1 / §11 P5）----------
  // 禁止 z.coerce.boolean()：字符串 'false' 会被判 true。
  MULTIMODAL_EMBEDDING_ENABLED: z
    .enum(['true', 'false'])
    .default('true')
    .transform((v) => v === 'true'),
  MULTIMODAL_EMBEDDING_MODEL: z.string().min(1).default('qwen3-vl-embedding'),
  // 空串 = 停用向量路。不回退 ASR_API_KEY（运维可填同一值，但 config 层不自动借用）。
  DASHSCOPE_API_KEY: z.string().default(''),
  DASHSCOPE_BASE_URL: z.string().url().default('https://dashscope.aliyuncs.com/api/v1'),
  MULTIMODAL_EMBEDDING_OUTPUT_TYPE: z.string().min(1).default('dense'),
});

export const config = envSchema.parse(process.env);
export type Config = z.infer<typeof envSchema>;
