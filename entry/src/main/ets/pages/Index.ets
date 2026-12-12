import { pasteboard, request } from '@kit.BasicServicesKit';
import { router, window } from '@kit.ArkUI';
import { abilityAccessCtrl, Context, Permissions } from '@kit.AbilityKit';
import { webview } from '@kit.ArkWeb';
import { fileUri, fileIo as fs } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { ParsedMedia, MediaType, VideoRendition } from '../model/ParsedMedia';
import { ParseError, ParseErrorCode } from '../parser/ParseError';
import { parseShareText } from '../parser/ParserRegistry';
import { extractUrls } from '../common/ShareTextUtil';
import { VisitorCredential, CredentialStore } from '../common/CredentialStore';
import { WebViewFetcher } from '../common/WebViewFetcher';
import DouyinParser, { UA_PC } from '../parser/DouyinParser';
import { CredentialHarvester } from '../components/CredentialHarvester';
import {
  C_PRIMARY, C_PRIMARY_TINT, C_BG, C_CARD, C_FIELD, C_BORDER,
  C_TEXT, C_TEXT_2, C_TEXT_3, C_ERROR, C_ERROR_BG,
  platformName, platformAvailable, platformIcon, PageParams, supportsAuthorMode
} from '../common/Ui';

/** 保存流程状态机：'' → downloading → ready → saving → saved / error */
type SavePhase = '' | 'downloading' | 'ready' | 'saving' | 'saved' | 'error';

@Entry
@Component
struct Index {
  @State shareText: string = '';
  @State parsing: boolean = false;
  @State errorMsg: string = '';
  @State result: ParsedMedia | undefined = undefined;
  @State credential: VisitorCredential = new VisitorCredential();
  @State showHarvester: boolean = false;
  @State savePhase: SavePhase = '';
  @State saveProgress: number = 0;
  @State saveMsg: string = '';
  @State swiperIndex: number = 0;
  @State localVideoUri: string = '';
  @State currentVideoUrl: string = '';
  @State selectedResIndex: number = -1;
  @State topInset: number = 0;
  @State bottomInset: number = 0;
  @State appReady: boolean = false;
  @State platformId: string = 'douyin';

  private parser: DouyinParser = new DouyinParser();
  private engineController: webview.WebviewController = new webview.WebviewController();
  private fetcher: WebViewFetcher = new WebViewFetcher();
  private engineReady: boolean = false;
  private videoController: VideoController = new VideoController();
  private pendingFiles: string[] = [];

  aboutToAppear(): void {
    const params = router.getParams() as PageParams | undefined;
    const requested = params !== undefined && typeof params.platform === 'string' && params.platform.length > 0
      ? params.platform
      : 'douyin';
    this.platformId = requested;
    this.fetcher.setController(this.engineController);
    this.parser.setWebViewFetcher(this.fetcher);
    this.loadInsets();
    this.loadCredential();
  }

  /** 适配安全区：状态栏与底部手势条高度随设备变化，不能写死 */
  private async loadInsets(): Promise<void> {
    const context = this.getUIContext().getHostContext() as Context;
    try {
      const win = await window.getLastWindow(context);
      const sys = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      const nav = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR);
      this.topInset = px2vp(sys.topRect.height);
      this.bottomInset = px2vp(nav.bottomRect.height);
    } catch (err) {
      // 取不到时保持 0，由固定内边距兜底
    }
  }

  private async loadCredential(): Promise<void> {
    const context = this.getUIContext().getHostContext() as Context;
    try {
      this.credential = await CredentialStore.load(context);
      this.parser.setCredential(this.credential);
    } finally {
      this.appReady = true;
    }
  }

  private async ensurePasteboardPermission(): Promise<boolean> {
    const perm: Permissions = 'ohos.permission.READ_PASTEBOARD';
    const atManager = abilityAccessCtrl.createAtManager();
    const context = this.getUIContext().getHostContext() as Context;
    try {
      const result = await atManager.requestPermissionsFromUser(context, [perm]);
      return result.authResults[0] === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
    } catch (err) {
      return false;
    }
  }

  private async pasteFromClipboard(): Promise<void> {
    const granted = await this.ensurePasteboardPermission();
    if (!granted) {
      this.errorMsg = '未授予剪贴板读取权限';
      return;
    }
    const system = pasteboard.getSystemPasteboard();
    if (!system.hasPasteData()) {
      this.errorMsg = '剪贴板为空';
      return;
    }
    try {
      const data = system.getDataSync();
      const text = data.getPrimaryText();
      if (text && text.length > 0) {
        this.shareText = text;
        this.errorMsg = '';
      } else {
        this.errorMsg = '剪贴板中没有文本内容';
      }
    } catch (err) {
      this.errorMsg = '读取剪贴板失败，请重试';
    }
  }

  private async startParse(): Promise<void> {
    if (this.parsing) {
      return;
    }
    // 凭据加载未完成时直接提示，避免误触发采集流程
    if (!this.appReady) {
      this.errorMsg = '正在初始化，请稍候…';
      return;
    }
    if (!this.credential.isValid()) {
      this.errorMsg = '请先获取访客凭据';
      this.showHarvester = true;
      return;
    }
    if (!this.engineReady) {
      this.errorMsg = '引擎未就绪，请先获取凭据';
      this.showHarvester = true;
      return;
    }
    const input = this.shareText.trim();
    if (input.length === 0) {
      this.errorMsg = '请先粘贴分享文案';
      return;
    }
    this.parsing = true;
    this.errorMsg = '';
    this.result = undefined;
    this.resetSaveState();
    try {
      this.parser.setCredential(this.credential);
      this.result = await parseShareText(input);
      this.prepareSave();
    } catch (err) {
      this.errorMsg = Index.toDisplayMessage(err);
      if (err instanceof ParseError && err.code === ParseErrorCode.PARSE_RULE_FAILED) {
        if (this.errorMsg.indexOf('403') >= 0 || this.errorMsg.indexOf('凭据') >= 0) {
          this.credential = new VisitorCredential();
          const context = this.getUIContext().getHostContext() as Context;
          await CredentialStore.clear(context);
        }
      }
    } finally {
      this.parsing = false;
    }
  }

  private static toDisplayMessage(err: Object): string {
    if (err instanceof ParseError) {
      switch (err.code) {
        case ParseErrorCode.LINK_NOT_FOUND:
          return '未识别到分享链接，请粘贴完整分享文案';
        case ParseErrorCode.UNSUPPORTED_PLATFORM:
          return '暂不支持该平台链接，目前仅支持抖音（小红书后续版本支持）';
        case ParseErrorCode.ITEM_ID_NOT_FOUND:
          return '未能获取作品 ID，请确认链接完整后重试';
        case ParseErrorCode.NETWORK_ERROR:
          return '网络请求失败，请检查网络后重试';
        case ParseErrorCode.PARSE_RULE_FAILED:
          return err.detail.length > 0 ? `解析失败：${err.detail}` : '解析规则可能已失效，请稍后重试';
        default:
          return '解析失败，请稍后重试';
      }
    }
    return '发生未知错误，请稍后重试';
  }

  // ------------------------------------------------------------------
  // 下载 + 保存到相册
  // ------------------------------------------------------------------

  private resetSaveState(): void {
    this.savePhase = '';
    this.saveProgress = 0;
    this.saveMsg = '';
    this.swiperIndex = 0;
    this.localVideoUri = '';
    this.currentVideoUrl = '';
    this.selectedResIndex = -1;
    this.pendingFiles = [];
  }

  private cacheFileName(media: ParsedMedia, index: number, label: string): string {
    const ext = media.type === MediaType.VIDEO ? 'mp4' : 'jpg';
    const suffix = media.type === MediaType.VIDEO ? (label.length > 0 ? `_${label}` : '') : `_${index}`;
    return `snapsaver_${media.itemId}${suffix}.${ext}`;
  }

  /** 解析成功后自动预下载到应用缓存；下载完成前 SaveButton 不可见（临时授权仅 10 秒，须先备好文件） */
  private async prepareSave(): Promise<void> {
    const media = this.result;
    if (!media) {
      return;
    }
    this.savePhase = 'downloading';
    this.saveProgress = 0;
    if (media.type === MediaType.VIDEO) {
      this.currentVideoUrl = media.videoUrl;
      this.selectedResIndex = 0;
      for (let i = 0; i < media.videoOptions.length; i++) {
        if (media.videoOptions[i].url === media.videoUrl) {
          this.selectedResIndex = i;
          break;
        }
      }
    }
    const context = this.getUIContext().getHostContext() as Context;
    const targets: string[] = [];
    try {
      if (media.type === MediaType.VIDEO) {
        targets.push(await this.ensureCached(context, media, 0, this.renditionLabel(media)));
      } else {
        for (let i = 0; i < media.imageUrls.length; i++) {
          targets.push(await this.ensureCached(context, media, i, ''));
          this.saveProgress = Math.floor((i + 1) * 100 / media.imageUrls.length);
        }
      }
      this.pendingFiles = targets;
      // 视频直接播本地缓存：抖音 CDN 对流播请求校验 UA/Referer，
      // Video 组件无法携带自定义头，直连会停在 00:00
      if (media.type === MediaType.VIDEO) {
        this.localVideoUri = `file://${targets[0]}`;
      }
      this.savePhase = 'ready';
      console.info(`[SnapSaver] download ready files=${targets.length}`);
    } catch (err) {
      console.error(`[SnapSaver] download failed ${JSON.stringify(err)}`);
      this.savePhase = 'error';
      this.saveMsg = err instanceof Error ? err.message : '下载失败，请重试';
    }
  }

  private renditionLabel(media: ParsedMedia): string {
    if (this.selectedResIndex >= 0 && this.selectedResIndex < media.videoOptions.length) {
      return media.videoOptions[this.selectedResIndex].label;
    }
    return '';
  }

  /** 切换清晰度：后台下载所选档位（旧档位继续播放），完成后无缝换源 */
  private async switchRendition(index: number): Promise<void> {
    const media = this.result;
    if (!media || media.type !== MediaType.VIDEO) {
      return;
    }
    if (index === this.selectedResIndex || index < 0 || index >= media.videoOptions.length) {
      return;
    }
    if (this.savePhase === 'downloading' || this.savePhase === 'saving') {
      return;
    }
    this.selectedResIndex = index;
    this.currentVideoUrl = media.videoOptions[index].url;
    this.savePhase = 'downloading';
    this.saveProgress = 0;
    const context = this.getUIContext().getHostContext() as Context;
    try {
      const path = await this.ensureCached(context, media, 0, media.videoOptions[index].label);
      this.pendingFiles = [path];
      this.localVideoUri = `file://${path}`;
      this.savePhase = 'ready';
      console.info(`[SnapSaver] rendition switch ready label=${media.videoOptions[index].label}`);
    } catch (err) {
      console.error(`[SnapSaver] rendition switch failed ${JSON.stringify(err)}`);
      this.savePhase = 'error';
      this.saveMsg = err instanceof Error ? err.message : '下载失败，请重试';
    }
  }

  /** 文件已在缓存则复用，否则经 request.agent 下载（带 UA/Referer，抖音 CDN 需要伪装 PC 浏览器） */
  private async ensureCached(context: Context, media: ParsedMedia, index: number, label: string): Promise<string> {
    const name = this.cacheFileName(media, index, label);
    const localPath = `${context.cacheDir}/${name}`;
    const url = media.type === MediaType.VIDEO ? this.currentVideoUrl : media.imageUrls[index];
    const exists: boolean = await fs.access(localPath);
    if (exists) {
      console.info(`[SnapSaver] cache hit ${name}`);
      return localPath;
    }
    return await this.downloadFile(url, name, localPath);
  }

  private downloadFile(url: string, name: string, localPath: string): Promise<string> {
    return new Promise<string>((resolve: (v: string) => void, reject: (e: Error) => void) => {
      const context = this.getUIContext().getHostContext() as Context;
      const cfg: request.agent.Config = {
        action: request.agent.Action.DOWNLOAD,
        url: url,
        method: 'GET',
        mode: request.agent.Mode.FOREGROUND,
        title: name,
        saveas: `internal://cache/${name}`,
        network: request.agent.Network.ANY,
        headers: {
          'User-Agent': UA_PC,
          'Referer': 'https://www.douyin.com/'
        }
      };
      request.agent.create(context, cfg).then((task: request.agent.Task) => {
        task.on('progress', (p: request.agent.Progress) => {
          const total = p.sizes.length > 0 ? p.sizes[0] : -1;
          if (total > 0) {
            this.saveProgress = Math.min(99, Math.floor(p.processed * 100 / total));
          }
        });
        task.on('completed', () => {
          console.info(`[SnapSaver] download completed ${name}`);
          resolve(localPath);
        });
        task.on('failed', () => {
          reject(new Error('下载失败，请检查网络后重试'));
        });
        task.start();
      }).catch((e: Object) => {
        reject(new Error(`创建下载任务失败：${JSON.stringify(e)}`));
      });
    });
  }

  /** SaveButton 点击回调内调用：安全控件授予约 10 秒临时写相册权限，文件已备好所以写入很快 */
  private async saveResultToGallery(): Promise<void> {
    const media = this.result;
    if (!media || this.pendingFiles.length === 0 || this.savePhase !== 'ready') {
      return;
    }
    this.savePhase = 'saving';
    try {
      const context = this.getUIContext().getHostContext() as Context;
      const helper = photoAccessHelper.getPhotoAccessHelper(context);
      for (const path of this.pendingFiles) {
        const assetUri = fileUri.getUriFromPath(path);
        const changeRequest = media.type === MediaType.VIDEO
          ? photoAccessHelper.MediaAssetChangeRequest.createVideoAssetRequest(context, assetUri)
          : photoAccessHelper.MediaAssetChangeRequest.createImageAssetRequest(context, assetUri);
        await helper.applyChanges(changeRequest);
      }
      this.savePhase = 'saved';
      console.info(`[SnapSaver] saved to gallery count=${this.pendingFiles.length}`);
      // 不删缓存：保存后仍可播放本地文件，重复解析同一作品也能秒级就绪
    } catch (err) {
      console.error(`[SnapSaver] save failed ${JSON.stringify(err)}`);
      this.savePhase = 'error';
      this.saveMsg = err instanceof Error ? err.message : '保存失败，请重试';
    }
  }

  private async onHarvestComplete(cred: VisitorCredential, error: string): Promise<void> {
    if (cred.isValid()) {
      this.credential = cred;
      this.parser.setCredential(cred);
      const context = this.getUIContext().getHostContext() as Context;
      await CredentialStore.save(context, cred);
      this.errorMsg = '';
    } else {
      this.errorMsg = error.length > 0 ? error : '获取访客凭据失败，请重试';
    }
    this.showHarvester = false;
  }

  @Builder
  SaveRow(media: ParsedMedia) {
    Row({ space: 10 }) {
      if (this.savePhase === 'downloading') {
        Progress({ value: this.saveProgress, total: 100, type: ProgressType.Linear })
          .width('55%')
          .color(C_PRIMARY)
        Text(`下载中 ${this.saveProgress}%`)
          .fontSize(13)
          .fontColor(C_TEXT_2)
      } else if (this.savePhase === 'ready' || this.savePhase === 'saving') {
        SaveButton({
          text: media.type === MediaType.VIDEO ? SaveDescription.SAVE : SaveDescription.SAVE_IMAGE,
          icon: SaveIconStyle.FULL_FILLED,
          buttonType: ButtonType.Capsule
        })
          .onClick((event: ClickEvent, result: SaveButtonOnClickResult) => {
            if (result === SaveButtonOnClickResult.SUCCESS) {
              this.saveResultToGallery();
            } else {
              this.saveMsg = '未获得保存授权';
              this.savePhase = 'error';
            }
          })
        Text(this.savePhase === 'saving'
          ? '正在写入相册…'
          : (media.type === MediaType.VIDEO ? `无水印 ${this.renditionLabel(media)}` : `共 ${media.imageUrls.length} 张`))
          .fontSize(13)
          .fontColor(C_TEXT_2)
      } else if (this.savePhase === 'saved') {
        Text('已保存到相册')
          .fontSize(13)
          .fontColor(C_PRIMARY)
      } else if (this.savePhase === 'error') {
        Text(this.saveMsg.length > 0 ? this.saveMsg : '保存失败，请重试')
          .fontSize(13)
          .fontColor(C_ERROR)
      }
    }
    .width('100%')
    .justifyContent(FlexAlign.Start)
  }

  @Builder
  ResultCard(media: ParsedMedia) {
    Column({ space: 10 }) {
      if (media.type === MediaType.VIDEO) {
        Video({
          src: this.localVideoUri.length > 0 ? this.localVideoUri : this.currentVideoUrl,
          previewUri: media.coverUrl.length > 0 ? media.coverUrl : undefined,
          controller: this.videoController
        })
          .width('100%')
          .aspectRatio(16 / 9)
          .borderRadius(12)
          .autoPlay(false)
          .controls(true)
          .objectFit(ImageFit.Contain)
          .backgroundColor('#000000')
        if (media.videoOptions.length > 1) {
          Row({ space: 8 }) {
            ForEach(media.videoOptions, (opt: VideoRendition, i: number) => {
              Text(opt.label)
                .fontSize(12)
                .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                .borderRadius(14)
                .backgroundColor(this.selectedResIndex === i ? C_PRIMARY : C_FIELD)
                .fontColor(this.selectedResIndex === i ? Color.White : C_TEXT_2)
                .onClick(() => {
                  this.switchRendition(i);
                })
            }, (opt: VideoRendition) => `${opt.label}_${opt.url}`)
          }
          .width('100%')
        }
      } else {
        Swiper() {
          ForEach(media.imageUrls, (u: string) => {
            Image(u)
              .width('100%')
              .aspectRatio(3 / 4)
              .objectFit(ImageFit.Contain)
              .backgroundColor('#000000')
          }, (u: string) => u)
        }
          .width('100%')
          .aspectRatio(3 / 4)
          .borderRadius(12)
          .indicator(true)
          .onChange((i: number) => {
            this.swiperIndex = i;
          })
      }
      Text(media.title)
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor(C_TEXT)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Row({ space: 8 }) {
        if (media.authorAvatar.length > 0) {
          Image(media.authorAvatar)
            .width(26)
            .height(26)
            .borderRadius(13)
            .objectFit(ImageFit.Cover)
        }
        Text(media.author.length > 0 ? media.author : '未知作者')
          .fontSize(13)
          .fontColor(C_TEXT_2)
        Text('·')
          .fontSize(13)
          .fontColor(C_TEXT_3)
        Text(media.platform)
          .fontSize(13)
          .fontColor(C_TEXT_3)
      }
      .width('100%')
      this.SaveRow(media)
    }
    .width('100%')
    .padding(14)
    .backgroundColor(C_CARD)
    .borderRadius(16)
    .border({ width: 1, color: C_BORDER })
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  CredentialStatus() {
    Row({ space: 10 }) {
      Circle({ width: 8, height: 8 })
        .fill(!this.appReady ? C_TEXT_3 : (this.credential.isValid() ? C_PRIMARY : C_ERROR))
      Text(!this.appReady
        ? '正在初始化…'
        : (this.credential.isValid() ? '访客凭据已就绪' : '未获取访客凭据'))
        .fontSize(14)
        .fontColor(this.credential.isValid() ? C_TEXT_2 : C_ERROR)
        .layoutWeight(1)
      Text(this.credential.isValid() ? '重新获取' : '获取凭据')
        .fontSize(13)
        .fontColor(C_PRIMARY)
        .padding({ left: 12, right: 12, top: 6, bottom: 6 })
        .borderRadius(16)
        .backgroundColor(C_PRIMARY_TINT)
    }
    .width('100%')
    .height(52)
    .padding({ left: 14, right: 8 })
    .backgroundColor(C_CARD)
    .borderRadius(14)
    .border({ width: 1, color: C_BORDER })
    .onClick(() => {
      this.showHarvester = true;
    })
  }

  build() {
    Stack() {
      Web({ src: '', controller: this.engineController })
        .width('100%')
        .height('100%')
        .javaScriptAccess(true)
        .domStorageAccess(true)
        .databaseAccess(true)
        .cacheMode(CacheMode.Default)
        .onControllerAttached(() => {
          this.engineController.setCustomUserAgent(UA_PC);
        })
        .onPageEnd(() => {
          this.engineReady = true;
        })

      Scroll() {
        Column({ space: 14 }) {
          // 头部：返回 + 平台名
          Row({ space: 12 }) {
            Row() {
              Text('‹')
                .fontSize(26)
                .fontWeight(FontWeight.Medium)
                .fontColor(C_TEXT)
            }
            .width(40)
            .height(40)
            .borderRadius(20)
            .backgroundColor(C_CARD)
            .border({ width: 1, color: C_BORDER })
            .alignItems(VerticalAlign.Center)
            .justifyContent(FlexAlign.Center)
            .onClick(() => {
              router.back();
            })

            Column({ space: 4 }) {
              Text(platformName(this.platformId))
                .fontSize(24)
                .fontWeight(FontWeight.Bold)
                .fontColor(C_TEXT)
              Text(platformAvailable(this.platformId)
                ? '粘贴分享文案，解析并保存视频 / 图集'
                : '该平台解析即将上线')
                .fontSize(14)
                .fontColor(C_TEXT_3)
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            if (supportsAuthorMode(this.platformId)) {
              Text('作者全部作品')
                .fontSize(12)
                .fontColor(C_PRIMARY)
                .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                .borderRadius(12)
                .backgroundColor(C_PRIMARY_TINT)
                .onClick(() => {
                  const params = new PageParams();
                  params.platform = this.platformId;
                  params.authorMode = true;
                  router.pushUrl({ url: 'pages/AuthorPosts', params: params });
                })
            }
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
          .margin({ top: this.topInset > 0 ? this.topInset : 24 })
          .backgroundColor(C_BG)

          if (platformAvailable(this.platformId)) {
            this.CredentialStatus()

            // 输入卡片
            Column({ space: 12 }) {
              TextArea({
                text: $$this.shareText,
                placeholder: '例如：8.46 复制打开抖音，看看【作者的作品】 https://v.douyin.com/xxxx/'
              })
                .width('100%')
                .height(96)
                .borderRadius(12)
                .backgroundColor(C_FIELD)
                .fontSize(14)
                .fontColor(C_TEXT)
                .placeholderColor(C_TEXT_3)

              Row({ space: 10 }) {
                Button('读取剪贴板')
                  .layoutWeight(1.15)
                  .height(46)
                  .fontSize(13)
                  .fontColor(C_TEXT_2)
                  .backgroundColor(C_FIELD)
                  .borderRadius(12)
                  .enabled(!this.parsing)
                  .onClick(() => {
                    this.pasteFromClipboard();
                  })
                Button() {
                  Row({ space: 8 }) {
                    if (this.parsing) {
                      LoadingProgress()
                        .width(18)
                        .height(18)
                        .color(Color.White)
                    }
                    Text(this.parsing ? '解析中…' : '开始解析')
                      .fontSize(15)
                      .fontColor(Color.White)
                      .fontWeight(FontWeight.Medium)
                  }
                }
                .layoutWeight(1.85)
                .height(46)
                .backgroundColor(C_PRIMARY)
                .borderRadius(12)
                .enabled(!this.parsing && this.shareText.trim().length > 0)
                .opacity(this.parsing || this.shareText.trim().length === 0 ? 0.5 : 1)
                .onClick(() => {
                  this.startParse();
                })
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)
            }
            .width('100%')
            .padding(14)
            .backgroundColor(C_CARD)
            .borderRadius(16)
            .border({ width: 1, color: C_BORDER })

            // 错误横幅：信息 + 恢复提示
            if (this.errorMsg.length > 0) {
              Row({ space: 10 }) {
                Text('!')
                  .width(20)
                  .height(20)
                  .fontSize(13)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(Color.White)
                  .textAlign(TextAlign.Center)
                  .borderRadius(10)
                  .backgroundColor(C_ERROR)
                Text(this.errorMsg)
                  .fontSize(13)
                  .fontColor(C_ERROR)
                  .layoutWeight(1)
                if (this.errorMsg.indexOf('凭据') >= 0) {
                  Text('重新获取')
                    .fontSize(13)
                    .fontColor(C_PRIMARY)
                    .fontWeight(FontWeight.Medium)
                    .onClick(() => {
                      this.errorMsg = '';
                      this.showHarvester = true;
                    })
                }
              }
              .width('100%')
              .padding(12)
              .backgroundColor(C_ERROR_BG)
              .borderRadius(12)
            }

            if (this.result) {
              this.ResultCard(this.result)
            }

            if (this.showHarvester) {
              Column({ space: 10 }) {
                Text('获取访客凭据')
                  .fontSize(15)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(C_TEXT)
                CredentialHarvester({
                  controller: this.engineController,
                  onResult: (cred: VisitorCredential, error: string) => {
                    this.onHarvestComplete(cred, error);
                  }
                })
                Row({ space: 12 }) {
                  Button('取消')
                    .height(40)
                    .fontSize(14)
                    .fontColor(C_TEXT_2)
                    .backgroundColor(C_FIELD)
                    .borderRadius(12)
                    .onClick(() => {
                      this.showHarvester = false;
                    })
                }
                .width('100%')
                .justifyContent(FlexAlign.End)
              }
              .width('100%')
              .padding(14)
              .backgroundColor(C_CARD)
              .borderRadius(16)
              .border({ width: 1, color: C_BORDER })
            }

            // 首次使用引导（无结果且无错误时）
            if (!this.result && this.errorMsg.length === 0 && !this.showHarvester) {
              Column({ space: 8 }) {
                Text('如何使用')
                  .fontSize(14)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(C_TEXT_2)
                this.GuideStep('1', '在抖音里点「分享 → 复制链接」')
                this.GuideStep('2', '回到这里点「读取剪贴板」，再点「开始解析」')
                this.GuideStep('3', '试看视频，一键保存无水印原片到相册')
              }
              .width('100%')
              .padding(14)
              .backgroundColor(C_CARD)
              .borderRadius(16)
              .border({ width: 1, color: C_BORDER })
              .alignItems(HorizontalAlign.Start)
            }
          } else {
            // 平台未接入：敬请期待
            Column({ space: 10 }) {
              Image(platformIcon(this.platformId))
                .width(72)
                .height(72)
                .borderRadius(18)
                .objectFit(ImageFit.Cover)
                .opacity(0.45)
              Text(`${platformName(this.platformId)} 解析`)
                .fontSize(17)
                .fontWeight(FontWeight.Medium)
                .fontColor(C_TEXT)
              Text('该平台的解析与保存功能正在开发中\n可以先去首页体验抖音解析')
                .fontSize(13)
                .fontColor(C_TEXT_2)
                .textAlign(TextAlign.Center)
              Button('返回选择平台')
                .width('100%')
                .height(46)
                .fontSize(14)
                .fontColor(C_TEXT_2)
                .backgroundColor(C_FIELD)
                .borderRadius(12)
                .onClick(() => {
                  router.back();
                })
            }
            .width('100%')
            .padding(24)
            .backgroundColor(C_CARD)
            .borderRadius(16)
            .border({ width: 1, color: C_BORDER })
            .alignItems(HorizontalAlign.Center)
          }

          // 底部安全区留白
          Blank().height(this.bottomInset + 12)
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 0 })
        .backgroundColor(C_BG)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .height('100%')
      .backgroundColor(C_BG)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
      .align(Alignment.Top)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(C_BG)
  }

  @Builder
  GuideStep(no: string, text: string) {
    Row({ space: 10 }) {
      Text(no)
        .width(20)
        .height(20)
        .fontSize(12)
        .fontWeight(FontWeight.Bold)
        .fontColor(C_PRIMARY)
        .textAlign(TextAlign.Center)
        .borderRadius(10)
        .backgroundColor(C_PRIMARY_TINT)
      Text(text)
        .fontSize(13)
        .fontColor(C_TEXT_2)
        .layoutWeight(1)
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
  }
}
