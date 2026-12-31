# 时刻 · HarmonyOS

在 DevEco Studio 打开 `apps/harmony`。工程使用 ArkTS、ArkUI 和 Stage 模型，手机、平板与折叠屏共用一个 entry 模块。首次移植按 [RN 客户端](../app/) 的 `a8e659a` 核对功能。账号、数据、权限与媒体服务沿用 Moment，默认连接 `https://moment.aimo.plus`。

| 手机时刻流 | 展开后继续编辑 |
| --- | --- |
| ![手机时刻流](screens/phone.jpg) | ![左侧浏览，右侧保留未发布的文字](screens/editor.jpg) |

[竖向折痕](screens/fold.jpg) · [悬停上下布局](screens/hover.jpg) · [平板深色详情](screens/tablet.jpg) · [助手](screens/assistant.jpg) · [回答中的时刻引用](screens/citation.jpg) · [时光链](screens/chain.jpg)。截图来自 DevEco Previewer，数据仅存在于临时工程。

## 鸿蒙界面

时刻用 RN 版核对功能，界面独立设计。常用图标使用鸿蒙 `SymbolGlyph`，导航根据窗口在底部页签和侧栏之间切换。共享[标题栏](entry/src/main/ets/core/Core.ets)按[华为标题栏设计指南](https://developer.huawei.com/consumer/cn/doc/design-guides/titlebar-0000001929628982/)使用 56 vp 单行布局。时刻流顶栏的发布按钮可见直径 34 vp，点击区域 44 vp。

- 时刻流按所在栏宽度选择筛选方式。小于 480 vp 时将链名收进系统菜单，宽栏允许直接点选。内容区常用 16 vp 外边距，窄栏收至 12 vp。卡片间距 12 vp，正文 16 fp、行高 25 vp。
- 登录页在窄屏使用横向插画，宽屏并排显示插画和表单。折叠屏有可用折痕信息时将两部分排在折痕两侧。登录表单最宽 336 vp，键盘弹出时可滚动。
- 在 [appearance.mjs](scripts/appearance.mjs) 维护日夜配色，[illustrations.mjs](scripts/illustrations.mjs) 生成两种构图的湖景。执行 `node scripts/resources.mjs` 后运行 `node --test tests/appearance.test.mjs`，检查资源是否同步，以及正文、提示、选中状态与按钮文字的对比度。

[平板登录](screens/login.jpg) · [深色登录](screens/login-dark.jpg) · [折叠屏登录](screens/login-fold.jpg) · [注册](screens/register.jpg) · [新账号](screens/empty.jpg) · [大屏首页](screens/home.jpg) · [手机编辑](screens/compose.jpg) · [链设置](screens/settings.jpg) · [通知](screens/notifications.jpg) · [我的资料与偏好](screens/me.jpg)

## 窗口与状态

[页面栈](entry/src/main/ets/pages/Index.ets)以稳定的页面标识保留当前列表、详情和编辑实例。切换底部或侧栏的一级页面后，已访问的页面保留筛选、排序和浏览位置。退出账号会清空这些页面。窗口变化仅更新[各栏的可用尺寸](entry/src/main/ets/core/Model.ts)。从列表进入详情和编辑，再收起手机，返回顺序仍为编辑、详情、列表。窗口重排时继续使用同一编辑器。系统结束进程后，可以从时刻流或「我」恢复本机已保存的草稿。

| 可用空间 | 默认布局 |
| --- | --- |
| 小于 640 vp | 单栏，四个一级页面使用底部导航，详情独立返回 |
| 640–839 vp | 双栏与底栏，一级页面右侧展示快捷操作，打开内容时展示相邻两级页面 |
| 840–1199 vp | 紧凑侧栏和双栏内容 |
| 1200 vp 起 | 带文字的侧栏，限制正文宽度 |
| 系统提供竖向折痕 | 按窗口相对位置留出间隔，两侧各至少 320 vp。侧栏影响左侧可用空间时改用底栏 |
| 横向半折叠 | 折痕上下各有至少 264 vp 可用时分开显示上下两页，键盘出现或空间不足时恢复常规布局 |

[窗口监听](entry/src/main/ets/entryability/EntryAbility.ets)同时处理旋转、折叠状态、窗口移动和键盘。使用[华为的显示属性及折叠状态接口](https://developer.huawei.com/consumer/cn/doc/harmonyos-Guides/screenproperty-guideline/)，分屏或设备没有可用折痕坐标时按照当前窗口宽度布局。

## 与 RN 对照

| 入口 | 已接入的行为 |
| --- | --- |
| [账号和我](entry/src/main/ets/pages/Account.ets) | 统一账号登录、邮箱注册和登录、头像、昵称、修改密码、退出、跟随系统与浅深主题。发现新版后可选「稍后」，在「我」中再次查看。下载与安装交给[华为应用市场](https://developer.huawei.com/consumer/cn/doc/harmonyos-references/store-updatemanager/) |
| [时刻流与搜索](entry/src/main/ets/timeline/Timeline.ets) | 链、标签、人物和地点筛选，事件与发布时间排序，分页、刷新、自然语言搜索、那年今日与月度回顾。清除筛选保留排序，搜索翻页保留首屏摘要。同一筛选下刷新遇到临时故障时保留已加载内容并提供重试，切换条件或失去权限后清空旧结果 |
| [链和设置](entry/src/main/ets/chains/) | 选择官方模板、排序、外观、宝宝生日、行程、成员角色与转让、邀请、只读分享、标签、人物、处理任务、退出与删除。接受邀请后直接进入时光链。主理人可发送或吊销已过期的链接，发送不会延长有效期 |
| [模板视图](entry/src/main/ets/timeline/Views.ets) | 链首页显示协作者头像，搜索常驻，视图切换栏吸顶。支持成长曲线、里程碑、足迹地图、心情与行程分章。地图服务不可用时可通过位置列表进入详情 |
| [发布和编辑](entry/src/main/ets/compose/) | 文字、图片、视频、语音与附图，系统拍摄和选择器，图片压缩、视频封面、重录和试听、日期与地点、人物、标签、结构化字段、换链与失败重试。附件分别显示上传进度，大视频分片读取，编辑时兼容旧媒体地址 |
| [时刻详情](entry/src/main/ets/timeline/Detail.ets) | 原图查看、系统分享、相册或文件保存、语音暂停与进度定位、视频播放、转写、评论、表情与回应总数、作者编辑和删除菜单 |
| [通知](entry/src/main/ets/pages/Inbox.ets) | 前台每 30 秒轮询，未读数、分页、单条和全部已读、目标跳转。可在「我」中选择启用 [Push Kit 系统通知](PUSH.md)，站内消息仍独立工作 |
| [问问时刻](entry/src/main/ets/pages/Assistant.ets) | 上下文提问、历史记录、新对话、删除、流式回答、停止、引用和导航。引用卡显示作者和记录当地时间。发送推荐问题时保留输入框里未发送的文字。重新打开会刷新所选对话，正在生成的回答会继续。邀请页面不提供入口 |

[会话层](entry/src/main/ets/core/Session.ts)使用系统安全资产存储，会话失效时并发请求共用一次刷新。统一账号在系统浏览器认证。若未跳回时刻，可手动切回并在 90 秒内输入 8 位登录码。首次关联同邮箱的未验证账号需要输入原时刻密码。应用只将时刻的登录凭据交给 Moment 服务，媒体使用预签名地址。助手通过 [Network Kit 流式请求](https://developer.huawei.com/consumer/cn/doc/harmonyOS-references/js-apis-http/)接收 SSE。应用标志、历史表情和模板图标沿用共享资源。共享资源变更后运行 `node scripts/resources.mjs`，同步标志、历史表情映射、模板图标和 Markdown 解析器。

### 编辑时的数据保护

- 手填地名和地图选点优先。再次定位只更新坐标，较早返回的定位结果和照片位置不会覆盖已输入或已选定的名字。地图选点使用系统 Map Kit 地点选取控件，并在返回后按地区转换回 WGS84 坐标保存。
- 新建时刻只有选择时间或采用照片时间时才判断是否补记。停留在编辑器中超过 10 分钟不会自动变成补记。
- 重录成功后才替换旧录音。重录失败、取消或被打断时保留上一次录音。录音和上传期间会拦截页面跳转。
- 从其他页面返回编辑时重新检查时光链写入权限和标签。切换模板前会提示字段变化。切换时光链后，来自上一条链的定位结果失效。
- 发布失败后保留草稿和原有附件。重试会重新上传新增附件。服务端明确拒绝发布后，同一条链和同一段视频可以复用已上传的有效封面。超时、结果不确定或封面失效时重新上传。
- 从助手查看关联内容时保留编辑实例。即使助手打开正在编辑的同一条时刻，返回后仍能继续编辑。
- 服务端返回字段校验错误时，客户端按字段和已知错误码生成提示。分享原图时，接收方取得文件而非下载地址。应用在一小时后清理分享缓存，进程中断时在下次分享时补清。

## 鸿蒙系统功能

- **桌面服务卡片**提供 2×2 和 2×4 两种尺寸。可打开最近发布的时刻、那年今日，或直接开始记录。默认只显示记录类型和往年条数。在「我 → 桌面卡片正文」确认后才展示最多 48 个字符。应用回前台、数据变化和前台定时检查都会更新已添加卡片。跨天后卡片会丢弃过期摘要，下一次打开应用时载入当天内容。
- **分享接收**支持从系统相册和系统分享面板导入文字、单选或多选照片与视频（单条时刻最多 9 个，支持照片与视频混选）。发送给时刻后直接唤起新建时刻页面并导入所选媒体；若已有未发布草稿或正在编辑，会先提示追加或替换。导入只进入编辑，发布仍需用户确认。参考[华为 Share Kit](https://developer.huawei.com/consumer/cn/doc/harmonyos-faqs/share-kit-faq-0001/)。
- **接续**使用系统 [UIAbility.onContinue](https://developer.huawei.com/consumer/cn/doc/HarmonyOS-references/js-apis-app-ability-uiability/)。两端应登录同一时刻账号。仅导出当前编辑的文字、时间、选中字段及必要标识，不传会话、私有文件和签名媒体地址。新选的本地附件需要在目标设备重新选择。目标设备会重新读取权限。录音、上传或无法保存时拒绝迁移。
- **本机草稿**每个账号保留一份。输入后延迟 250 毫秒写入，在退到后台时补存，媒体保存在应用私有目录。系统强制终止前尚未完成的写入可能丢失。登录过期后，同一账号重新登录仍可恢复。确认放弃、发布成功、主动退出或主动修改密码会清理草稿。离线可继续已有草稿，发布需要联网。
- **系统推送**默认关闭。仅用户同意后登记当前设备，锁屏文案不含家庭正文。站内消息与推送使用同一目标权限检查。推送点击被录音或上传拦截时暂不标已读。服务端须部署配套数据库迁移、通知任务和项目凭证，详见 [PUSH.md](PUSH.md)。

## 构建与签名

应用包名为 `plus.aimo.moment`，版本 0.1.0，兼容 HarmonyOS 6.0.0（API 20），目标 6.0.2（API 22）。macOS 脚本默认使用 `/Applications/DevEco-Studio.app/Contents`，自定义目录可通过 `DEVECO_HOME` 指定。工程没有第三方运行时依赖。

在本目录运行以下命令。每次构建都会更新 `entry/build/default/outputs/default/` 下的包。脚本按构建模式在 `build/artifacts/` 分别保留两份未签名 HAP。

```bash
bash scripts/build.sh
node scripts/check-hap.mjs
BUILD_MODE=release bash scripts/build.sh
BUILD_MODE=release node scripts/check-hap.mjs
```

仓库未包含签名。未签名 HAP 无法直接安装。首次装机请在 DevEco Studio 的 Project Structure → Signing Configs 配置与包名、设备相匹配的[调试签名](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/ide-signing-auto/)。签名材料和本机路径只在本机维护。如需地图底图，核对应用在华为侧的 [Map Kit](https://developer.huawei.com/consumer/en/doc/harmonyOS-guides/map-presenting/) 配置。系统对 HTTPS 邀请链接的分发依赖域名关联，也支持粘贴邀请链接或通过 `moment://invites/<token>` 进入确认页。`moment://chains/<id>/settings` 和 `moment://chains/<id>/recaps/YYYY-MM` 分别打开链设置和月度回顾。录音或上传阻止跳转时，页面保留「打开」和「忽略」选项。

## GitHub 构建与发布

[Build HarmonyOS Release](https://github.com/ximing/moment/actions/workflows/harmony-release.yml) 使用 Ubuntu、JDK 17 和 API 22 的 [Command Line Tools](https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/ide-command-line-building-app/)。[工作流](../../.github/workflows/harmony-release.yml) 从固定版本的公开镜像获取工具包，每次解压前校验 SHA-256。构建任务只有仓库读取权限。发布任务在新的 runner 上下载已检查的构件，无需检出工程或接触签名材料。

- 在 GitHub 发布普通版本（例如 `v1.2.3`）时，从对应标签构建并将附件上传到同一 Release。主版本、次版本和补丁版本换算为 `major × 10000 + minor × 100 + patch`，次版本和补丁版本各为 0–99。版本号只在临时工程中修改。
- 在 Actions 里选择 Run workflow，默认仅构建并保留 14 天的构件。在 `main` 勾选 `prerelease` 可单独发布 `harmony-v<versionName>` 预发布版，使用 [AppScope/app.json5](AppScope/app.json5) 中的版本。它不改变最新正式版。已发布的同名标签必须指向本次提交，换提交时需先递增鸿蒙版本号和版本码。
- 附件包含未签名的 `.hap`、包含原始 `.app` 的 `.app.zip` 和 `.sha256`。HAP 从 APP 中提取，已检查包名、版本、设备类型、权限和测试入口。下载三个文件到同一目录，执行 `shasum -a 256 -c moment-harmony-*-unsigned.sha256`。未签名包需自行签名后安装。

本地可在本目录执行 `bash scripts/build-release.sh`，或附加正式标签以复现版本注入。默认使用 DevEco Studio，也可以将 `HARMONY_CLI_HOME` 指向含有 `bin/hvigorw` 和 `sdk` 的 command-line-tools 目录。产物保存在 `build/release/`。

## 测试与预览

本地脚本使用 Node 22.18 或更新版本。先在仓库根目录运行 `pnpm --filter '@moment/app^...' build` 生成共享包，再进入本目录。单独运行 `tests/*.test.mjs` 不需要编译共享包。

```bash
node --test tests/*.test.mjs tests/contracts.mjs
bash scripts/build.sh
node scripts/preview.mjs app /tmp/moment-login.jpg 360x780 1120x760
DARK=1 node scripts/preview.mjs app /tmp/moment-night.jpg 840x700
node scripts/preview.mjs loginFold /tmp/moment-login-fold.jpg 720x800
node scripts/preview.mjs register /tmp/moment-register.jpg 320x640
node scripts/preview.mjs empty /tmp/moment-empty.jpg 360x780
node scripts/preview.mjs feed /tmp/moment-feed.jpg 320x680 360x780 720x800
node scripts/preview.mjs fold /tmp/moment-fold.jpg 720x800
node scripts/preview.mjs hover /tmp/moment-hover.jpg 420x800
node scripts/preview.mjs resize /tmp/moment-resize.jpg
node scripts/preview.mjs related /tmp/moment-related.jpg 360x780 840x780
node scripts/preview.mjs tabs /tmp/moment-tabs.jpg 360x780 840x780
node scripts/preview.mjs timeline /tmp/moment-timeline.jpg
node scripts/preview.mjs me /tmp/moment-me.jpg 280x640 1280x800
node scripts/preview.mjs discard /tmp/moment-discard.jpg 360x780 840x780
node scripts/preview.mjs citation /tmp/moment-citation.jpg 320x680 840x780
node scripts/preview.mjs chain /tmp/moment-chain.jpg 320x680 720x800 1200x860
node scripts/preview.mjs search /tmp/moment-search.jpg 360x780
node scripts/preview.mjs update /tmp/moment-update.jpg 320x680 840x820
DARK=1 node scripts/preview.mjs detail /tmp/moment-tablet.jpg 1280x800
```

`app` 使用原入口。其他预览在新的临时目录注入离线数据并重新编译，支持 `chains`、`settings`、`notifications`、`assistant` 和 `me` 等场景。连续缩放预览只给第一个编辑实例写入示例文字，窗口依次为 360、840、600、360 vp。检查四帧都能看见「还没发布 · 今天沿河走了四公里」。窄窗右侧为空白预览画布。

`discard` 为草稿填入「河滨公园」，模拟第一次返回选择「取消」、第二次返回选择「放弃」。检查第二帧保留地点和文字，第三帧回到时刻流。

`tabs` 依次显示按发布时间排序的「周末散步」、通知、返回时刻流和模拟断网后的刷新提示。检查返回后筛选与排序仍生效，刷新失败时仍能看见同一条时刻。`citation` 展示助手回答中的引用卡片。

`related` 模拟助手返回一条跳转事件，依次截图编辑页、助手、关联时刻和返回后的编辑页。检查首尾文字一致，第三张为关联详情。该预览使用离线事件，真实流式连接仍需联网测试。

[时间线预览测试](tests/timeline-preview.mjs)在 280、320、360、720 vp 检查跨页权限、断网重试、并发刷新和 600 条模拟记录的分批渲染。DevEco Previewer 的文件接口不写盘，编辑场景在临时工程使用内存模拟。真实临时文件测试由 `tests/compose-storage.test.mjs` 执行。

### 真机离线联调

仅在专用调试设备上运行 `node scripts/preview.mjs device /private/tmp/moment-device-fixture.hap`。这会生成一个独立的未签名测试包，包含固定账号、示例数据及测试入口。使用时刻调试签名安装，测试后用相同签名的正常 Debug 包覆盖。测试包不可发版。普通包检查脚本会拒绝含有测试入口的产物。

- 在编辑器输入一段示例文字，确认保存成功。结束进程并重新打开，点「继续编辑」，检查文字仍在。依次验证取消、保留草稿、确认放弃。
- 从系统分享面板选「时刻」导入示例文字。测试入口和同机模拟接续说明见 [device-share.mjs](tests/device-share.mjs)。跨设备传输另需两台支持接续的真机。

### 真机验收

- 用测试账号登录，核对跨端新增、编辑、权限、邀请、评论与通知。检查断网重试、刷新过期、改密登出和账号切换。
- 拍照、录像、选图、录音、上传大视频和保存原图，检查系统授权与拒绝路径。重录时取消一次，再重录成功一次，确认试听与上传使用最新的有效录音。核对位置、地图底图、系统分享接收方能否打开原图、助手流式回答和应用市场更新。
- 打开指定时刻并输入未发布文字，在外屏、内屏、分屏、旋转和悬停间切换。检查键盘、输入焦点、折痕、播放暂停、返回顺序和未发布文字。

### 2026-12-26 验收记录

- 界面调整后在 MatePad 上保留数据覆盖安装，核对登录页分栏、注册入口和系统返回。登录后的界面使用 Previewer 离线样例检查，涵盖 280–1280 vp、深浅配色、折痕和悬停。连续切换 360、840、600、360 vp 时，编辑中的文字和本机草稿提示均保留。

- MatePad（API 24）使用独立离线测试包，验证了双栏、卡片入口路由、拒绝定位后继续编辑、强制结束进程后的草稿恢复、取消、保留和放弃。通过系统分享面板向时刻导入示例文字，编辑器保留了原文。同机模拟接续已验证导出、接收确认与正文恢复。
- 清理示例草稿后，用正常签名 Debug 包覆盖安装，确认登录页、空邮箱提示、注册页和系统返回。签名 Profile 仅绑定本次测试的 MatePad。
- Previewer 在 360 和 840 vp 复核取消退出和确认放弃。折痕与悬停布局使用模拟窗口验收。两台设备间的系统接续、实体折叠屏、实际添加桌面卡片、真实账号联网、媒体权限与上传、地图底图及系统推送送达仍需实测。
- 华为开发者中心已开通时刻基础推送。服务账号、数据库迁移与 HTTP 服务、worker 的部署步骤见 [推送接入说明](PUSH.md)。本次未部署生产服务。
