# 时刻的 HarmonyOS 系统通知

系统通知默认关闭。没有部署 Push Kit 时，登录、站内通知和现有 Expo 分发照常工作。用户在「我 → 系统通知」点「开启」后，应用会先确认服务器支持推送，再请求系统授权。未开通的设备不会主动上报推送标识。

## 部署

1. 在 AppGallery Connect 为时刻创建或选用匹配包名 `plus.aimo.moment` 的应用，核对签名、设备、项目 ID 和数据处理位置，按[开通推送服务与接入准备](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/push-config-setting/)启用 Push Kit。使用与该应用匹配的签名安装到手机或平板。
2. 在华为 API Console 给该项目创建有 Push Kit 权限的服务账号，按[服务账号鉴权说明](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/push-jwt-token/)下载 JSON 私钥。保留原始 `sub_account`、`key_id`、`private_key` 字段。通过密钥管理系统把文件只读挂载到服务端，限制读取权限。不要把文件放入源码、HAP、日志或镜像。
3. 构建更新后的 `@moment/dto` 和 `@moment/server`。通过原有迁移流程先应用 `apps/server/drizzle/0021_harmony_push_tokens.sql`，它单独创建设备绑定表，不改动已有 Expo 表。再部署 HTTP 服务和全部 outbox worker。确认所有 worker 都认识两个新任务后再启用推送配置，避免旧进程把新任务标成未知类型。
4. 给 HTTP 服务和 worker 都设置下列变量并重启。两进程均需能读取密钥文件。worker 还需允许到 `push-api.cloud.huawei.com` 的出站 HTTPS。保持系统时钟同步。

| 变量 | 取值 |
| --- | --- |
| `HARMONY_PUSH_PROJECT_ID` | AppGallery Connect 项目设置中的数字项目 ID |
| `HARMONY_PUSH_ACCOUNT_FILE` | 上述服务账号 JSON 在进程内的绝对路径 |

任一变量留空即关闭通道。启动时密钥文件不可读或格式不适用也会禁用通道。轮换密钥后重启两个进程。服务端只读取自己的配置，无需把密钥配置到客户端。

## 订阅和退出

- 系统通知偏好仅对本机当前账号生效。应用通过[获取 Push Token](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/push-get-token/)登记设备，并监听 `tokenUpdate`。冷启动、登录以及回到前台时重新检查。只有已选开启的账号会自动续订。
- `GET /api/devices/harmony-push` 返回服务是否配置。开启和轮换使用 `POST /api/devices/harmony-push` 提交随机安装标识和本机令牌。设备令牌保存在服务端专用表，客户端偏好只保存安装标识、订阅账号和清理状态。
- 关闭或退出登录时调用 `DELETE /api/devices/harmony-push/:installationId` 并请求 Push Kit 删除本机令牌。接口仅允许解除当前账号的绑定。离线时不会无限等待注销，应用保留待清理状态，后续启动或回到前台时重试。换账号后只撤销旧的本机令牌，新账号需另行开启。若服务器已解绑或提供商已删除令牌，原投递路径即失效。
- 若系统权限被拒绝，在「系统通知设置」允许通知后回到时刻，需要时再次点「开启」。关闭本机推送不会删除站内通知。

## 分发与隐私

只有现有 worker 标记为需要推送的通知才会尝试发送，补记继续静默。按[华为 V3 消息说明](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/push-send-alert/)发送通用提示，使用默认的 `MARKETING` 类别，实际送达量受华为的分类权益和频控限制。服务端用 PS256 签发有效期一小时的 JWT。单次请求只包含该通知所属用户的设备标识、通用文案和随机通知编号。时刻正文、昵称、邀请链接和访问凭据不会进入通知文案或点击参数。

冷启动、热启动都以 `momentNoticeId` 为索引，通过 `GET /api/notifications/:id` 校验当前用户并取回详情，再进入时刻、邀请、时光链或月度回顾，仅在页面确认打开后调用站内通知的已读接口。录音等操作阻止跳转、选择忽略或点击另一条通知时，尚未打开的通知仍为未读。账户不匹配的请求不能读取其他人的通知。切换账号或网络故障可能导致点击无法打开，仍可从原账号的通知页查看。

[华为返回码](https://developer.huawei.com/consumer/cn/doc/harmonyos-references/push-scenariozed-api-response/)中明确指出格式非法的令牌会被清除。项目权限异常不会批量注销设备。启用鸿蒙后，站内通知、原事件的分发标记和独立的 `push.expo`、`push.harmony` 任务一起写入数据库。两个渠道各自按 outbox 退避策略重试，错误码不含设备令牌。单个渠道失败不会重放成功渠道，也不会重新生成邀请或回顾。每次投递前会重新查询有效设备。和现有 outbox 一样，如果提供商已接收请求但进程在保存结果前中断，该渠道仍可能重复送达。

## 验证

在仓库根执行以下离线检查。测试使用临时生成的签名密钥、模拟 HTTP 请求和模拟数据层，不需要数据库或真实推送凭证。

```sh
pnpm --filter @moment/dto build
node --test apps/harmony/tests/push.test.mjs
SKIP_GLOBAL_MIGRATE=1 pnpm --filter @moment/server test --runTestsByPath tests/push/harmony.test.ts tests/push/harmony-flow.test.ts
pnpm --filter @moment/server typecheck
```

真实送达仍需已配置的测试环境、匹配签名、两位测试用户和授权设备。验收时检查前后台和冷启动点击、跨账号隔离、关闭通知、离线退出再联网、拒绝权限及补记静默。普通构建和上述单测不会向华为发消息。
