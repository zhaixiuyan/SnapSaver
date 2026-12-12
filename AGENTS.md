# AGENTS.md

面向 AI 编码代理的项目说明。**改代码前先读完本文件**；改完必须按「验证闭环」上机验证后才能交付。

## 项目概览

SnapSaver（`com.snapsaver.app`）——HarmonyOS (ArkTS/ArkUI) 应用：粘贴抖音分享文案 → 解析视频/图集（多档清晰度）→ 本地试播 → 保存无水印视频/图片到系统相册。

- 入口页 `pages/Home.ets`：平台分类宫格（抖音可用；西瓜/哔哩哔哩为"敬请期待"占位，解析器未实现）。
- 解析页 `pages/Index.ets`：接收路由参数 `PageParams{platform}`，按平台渲染（非抖音平台显示"敬请期待"）。
- 仓库：`github.com/zhaixiuyan/SnapSaver`（私有，SSH），master 分支。
- 设备要求：API 26+（`compatibleSdkVersion: "26.0.0"`）。降级前先和用户确认。

## 构建与安装

命令行构建**必须**设置环境（Windows / Git Bash）：

```bash
export JAVA_HOME="C:\Program Files\Huawei\DevEco Studio\jbr"
export PATH="$JAVA_HOME/bin:$PATH"        # 系统无 java，PackageHap 需要
export DEVECO_SDK_HOME="C:\Program Files\Huawei\DevEco Studio\sdk"
"C:\Program Files\Huawei\DevEco Studio\tools\hvigor\bin\hvigorw.bat" \
  --mode module -p product=default assembleHap --no-daemon
```

产出：`entry/build/default/outputs/default/entry-default-signed.hap`（签名配置已在 IDE 自动签名生成，勿动）。

安装：
- 模拟器（`127.0.0.1:5555`，不校验签名）：`hdc install -r <hap>`，未签名包也可装。
- 真机（序列号 `7GL0226304061486`，**必须装签名包**）：`hdc -t <序列号> install -r ...`。
- 多设备并存时 hdc 命令必须带 `-t <target>`。
- Git Bash 下设备路径用 `MSYS_NO_PATHCONV=1` 防止 `/data/...` 被改写。

## 验证闭环（硬性要求）

**改完代码必须上机验证，UI 改动必须截图确认后才能交付**（曾因跳过截图把 Stack 居中布局 bug 带上真机）：

1. 构建 → `hdc install -r <signed.hap>` → `hdc shell aa start -a EntryAbility -b com.snapsaver.app`。
2. UI 驱动：`hdc shell uitest dumpLayout -p /data/local/tmp/layout.json` 拿坐标（file recv 回来解析）；
   `uitest uiInput click <x> <y>` / `uiInput inputText <x> <y> '<文本>'`。
3. 日志：应用内 `console.info('[SnapSaver] …')` 出现在 hilog 标签 `A03d00/JSAPP`；`hdc shell hilog > file` 后台抓取。
4. 截图：`hdc shell snapshot_display -f /data/local/tmp/x.jpeg` + `hdc file recv`。

注意：应用刚启动时点「开始解析」若引擎/凭据未就绪会自动触发采集（约 3-5 秒），需再点一次；
软键盘打开时首次点击会先收起键盘（不透传），自动化测试要补第二次点击。

## 架构与数据流

```
pages/Home.ets        启动页：平台宫格，router.pushUrl(PageParams{platform})
pages/Index.ets       解析页：凭据状态卡 / 输入卡 / 错误横幅 / 结果卡 / 采集卡 / 使用引导
parser/ParserRegistry 按链接域名路由到 DouyinParser（小红书/西瓜/哔哩哔哩待接入）
parser/DouyinParser   detail 接口解析 + 多档清晰度(bit_rate) + 无水印地址
parser/DouyinSigner   a_bogus(SM3/RC4) + x-secsdk-web-signature(md5) 双层签名，纯 JS 移植
components/CredentialHarvester  WebView 加载 douyin.com，自轮询采集 ttwid + UIFID_TEMP
common/WebViewFetcher  引擎 WebView 封装：fetchUifid()（cookie jar 读取）
common/CredentialStore preferences 持久化凭据（ttwid/uifid/acNonce/acSignature/sVWebId）
common/Ui.ets         设计令牌（C_* 常量）+ 平台注册表（PLATFORMS/PageParams）
model/ParsedMedia     解析结果模型（含 VideoRendition[]）
```

解析请求走**原生 http**（不走 WebView fetch——抖音页面的 Service Worker 和 bdms 钩子会劫持，返回 status 0）；
播放走**本地缓存文件**（`file://`，CDN 直连流播被拒：抖音校验流播请求的 UA/Referer，Video 组件带不了自定义头）。

## 关键领域知识（实测踩坑，勿凭直觉推翻）

- **凭据链**：`uifid` 参数必须是抖音 SDK 铸造的真实 `UIFID_TEMP` cookie 值（本地随机生成必被网关 403
  "Validate Error"）；该 cookie 只在**抖音 PC 版页面**铸造——引擎 WebView 必须在 `onControllerAttached` 里
  `setCustomUserAgent(UA_PC)`（移动版页面永远不铸）。参考实现：Evil0ctal/Douyin_TikTok_Download_API。
- **fetch 禁用头**：Cookie/Referer/User-Agent 在 WebView `fetch()` 中会被丢弃，靠同源 + cookie jar 自动携带；
  因此显式传头的需求必须用原生 `http.createHttp()`。
- **平台水印已去除**（play_addr 无水印流 + `playwm`→`play`）。创作者角标（如"晚晚解说"）是烧录在像素里的，
  当前**未去除**——需端侧 demux→decode→区域修复→encode 管线（AVCodec Kit），是已排期的大功能。
- **ArkTS/SDK 陷阱**：
  - Stack 默认把所有子组件居中；底部控制条等必须显式锚定（alignContent/position）。
  - ArkTS 禁止裸对象字面量做路由参数——用 `common/Ui.ets` 的 `PageParams` 类。
  - `@kit.CoreFileKit` 导出名是 `fileIo`（别名 fs）；`fs.access` 返回 `Promise<boolean>`（不存在时 resolve false，不 reject）。
  - `VideoController` 方法是 `start()/pause()/stop()/setCurrentTime/requestFullscreen`（没有 requestPlay/requestPause）。
  - `request.agent.Config` 必填 `action: request.agent.Action.DOWNLOAD`；`saveas: 'internal://cache/<名>'` 落到 cacheDir。

## git 约定

- 提交身份为仓库级占位（`xy_zh / xy_zh@users.noreply.github.com`）；提交信息用中文。
- 推送走 SSH（`origin = git@github.com:zhaixiuyan/SnapSaver.git`）。本机网络：github.com 主站 HTTP 被阻断
  （浏览器操作 GitHub 只能由用户完成），但 SSH 22 端口、`ssh.github.com:443`、`api.github.com` 均可达。
- **`build-profile.json5` 被 skip-worktree**：仓库版本 `signingConfigs: []`，本地磁盘版本含真实签名（IDE 自动签名）。
  需修改该文件本身时：先 `git update-index --no-skip-worktree build-profile.json5`，提交后再重新 skip。
  严禁把签名材料（证书路径/密码 blob）提交进仓库。
- 模拟器验证可用未签名包直装；真机只能装签名包。

## 约定与风格

- 设计令牌统一用 `common/Ui.ets` 的 C_* 常量；间距 4/8dp 节奏；圆角 12/14/16；触控目标 ≥44vp。
- 日志统一 `[SnapSaver]` 前缀；代码注释用中文，写"约束/原因"而非复述代码。
- 明确不做：emoji 当图标；未经上机验证就交付 UI 改动。

## 已知待办

- 创作者角标去除（端侧视频处理管线，用户已提出）。
- 西瓜视频 / 哔哩哔哩解析器接入（Home 宫格已留位）。
- 暗色模式、横屏/平板断点。
- **作者作品列表（2026-12-12 已实现，尚未上机验证）**：`pages/AuthorPosts.ets` 粘贴任意一条链接 →
  `aweme/post` 接口分页拉该作者全部作品 → 网格 + 关键词搜索 + 单条/批量下载（先缓存，再用 SaveButton 一次写入相册）。
  待验证点：①`aweme/post` 签名参数（`buildSignedPostUrl`，参数集参照参考项目）是否被网关接受；
  ②分页 `max_cursor`/`has_more` 字段名；③列表项 `play_addr` 是否直接可用（部分账号可能只给 uri）；
  ④批量 SaveButton 授权窗口（约 10 秒）内写入多条是否稳定。
