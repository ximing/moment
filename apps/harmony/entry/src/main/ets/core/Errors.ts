export const COPY: Record<string, string> = {
  INVALID_CREDENTIALS: '邮箱或密码不对',
  INVALID_OLD_PASSWORD: '旧密码不对',
  EMAIL_ALREADY_REGISTERED: '该邮箱已注册',
  UNAUTHORIZED: '登录过期了，请重新登录',
  CHAIN_NOT_FOUND: '看不到这条链，或它已经不在了',
  CHAIN_ROLE_INSUFFICIENT: '没有权限做这件事',
  SHARE_NOT_FOUND: '这本相册的分享已关闭',
  SHARE_LINK_NOT_FOUND: '这条分享链接不存在',
  MEDIA_NOT_FOUND: '看不到这张图或视频',
  MEDIA_TOO_LARGE: '文件太大',
  VALIDATION_ERROR: '有些内容需要改一改',
  RATE_LIMITED: '操作太频繁，请稍后再试',
  OWNER_MUST_TRANSFER: '创建者离开前需要先把链交给别人',
  CANNOT_TRANSFER_TO_SELF: '不能转让给自己',
  CANNOT_CHANGE_OWN_ROLE: '不能改自己的角色',
  MEMBER_NOT_FOUND: '这个人已经不在链里',
  TAG_NOT_IN_CHAIN: '这个标签不属于这条链',
  TAG_EXISTS: '标签已存在',
  TAG_LIMIT_REACHED: '标签已达上限 100 个',
  PERSON_NOT_IN_CHAIN: '这个人物不属于这条链',
  PERSON_NAME_CONFLICT: '已经有同名的人物了',
  PERSON_NOT_FOUND: '这个人已经不在了',
  PERSON_USER_NOT_IN_CHAIN: '这位家人不在链里',
  INVITE_NOT_FOUND: '邀请不存在或已被吊销',
  INVITE_EXPIRED: '邀请已过期',
  INVITE_ALREADY_ACCEPTED: '邀请已被使用',
  INVITE_EMAIL_MISMATCH: '该邀请限定了其他邮箱',
  MOMENT_NOT_FOUND: '该时刻可能已被删除',
  MOMENT_DELETED: '该时刻可能已被删除',
  NETWORK_ERROR: '网络不太好，请重试',
  EMPTY_PATCH: '没有要保存的修改',
  CONTENT_REQUIRED: '先写一句此刻吧',
  MEDIA_COUNT_INVALID: '图片或视频数量不对',
  MEDIA_INVALID: '这些图片不能用，请重新选择',
  MEDIA_NOT_ALLOWED: '这种时刻不能改媒体',
  MOMENT_PAYLOAD_INVALID: '结构化内容和这条链的模板对不上',
};

const FIELD_HINT: Record<string, string> = {
  content: '正文需要改一下',
  tagIds: '标签需要重新选',
  personIds: '人物需要重新选',
  place: '地点需要改一下',
  kind: '结构化内容需要改一下',
  payload: '结构化内容需要改一下',
  happenedAt: '发生时间不对',
  happenedTzOffset: '发生时间不对',
  isBackfill: '发生时间不对',
  mediaIds: '图片或视频需要重新选',
  posterMediaId: '封面需要重新选',
  chainId: '要换去的链不对'
}

interface Issue {
  code?: string
  message?: string
  path?: (string | number)[]
  keys?: string[]
}

export function validationHint(details?: Object): string {
  if (!Array.isArray(details)) return COPY.VALIDATION_ERROR
  const hints: string[] = []
  for (const issue of details as Issue[]) {
    if (!issue || typeof issue !== 'object') continue
    const field = Array.isArray(issue.path) ? issue.path[0] : undefined
    const mapped = typeof issue.message === 'string' ? COPY[issue.message] : undefined
    let hint = ''
    if (issue.code === 'unrecognized_keys' && Array.isArray(issue.keys) && issue.keys.includes('chainId')) {
      hint = '换链这一步线上服务还没更新，时刻先留在原来的链上'
    } else if (typeof mapped === 'string') {
      hint = mapped
    } else if (typeof field === 'string' && typeof FIELD_HINT[field] === 'string') {
      hint = FIELD_HINT[field]
    }
    if (hint && !hints.includes(hint)) hints.push(hint)
  }
  return hints.join('；') || COPY.VALIDATION_ERROR
}
