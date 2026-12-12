import { pasteboard, request } from '@kit.BasicServicesKit';
import { router, window } from '@kit.ArkUI';
import { abilityAccessCtrl, Context, Permissions } from '@kit.AbilityKit';
import { webview } from '@kit.ArkWeb';
import { fileUri, fileIo as fs } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { AuthorPost, AuthorPostsPage, MediaType } from '../model/ParsedMedia';
import { ParseError, ParseErrorCode } from '../parser/ParseError';
import { VisitorCredential, CredentialStore } from '../common/CredentialStore';
import { WebViewFetcher } from '../common/WebViewFetcher';
import DouyinParser, { UA_PC } from '../parser/DouyinParser';
import { CredentialHarvester } from '../components/CredentialHarvester';
import {
  C_PRIMARY, C_PRIMARY_TINT, C_BG, C_CARD, C_FIELD, C_BORDER,
  C_TEXT, C_TEXT_2, C_TEXT_3, C_ERROR, C_ERROR_BG, PageParams
} from '../common/Ui';

const PAGE_SIZE: number = 20;

/** 单个作品的下载状态 */
class PostState {
  itemId: string = '';
  /** '' | queued | downloading | saved | failed */
  phase: string = '';
  progress: number = 0;
  msg: string = '';
}

@Entry
@Component
struct AuthorPosts {
  @State shareText: string = '';
  @State loading: boolean = false;
  @State loadingMore: boolean = false;
  @State errorMsg: string = '';
  @State posts: AuthorPost[] = [];
  @State filtered: AuthorPost[] = [];
  @State keyword: string = '';
  @State authorName: string = '';
  @State authorAvatar: string = '';
  @State secUserId: string = '';
  @State hasMore: boolean = false;
  @State maxCursor: string = '0';
  @State selectedIds: string[] = [];
  @State selectMode: boolean = false;
  @State batchRunning: boolean = false;
  @State saveAllRunning: boolean = false;
  @State batchDone: number = 0;
  @State batchTotal: number = 0;
  @State credential: VisitorCredential = new VisitorCredential();
  @State appReady: boolean = false;
  @State topInset: number = 0;
  @State bottomInset: number = 0;
  @State showHarvester: boolean = false;
  @State states: PostState[] = [];

  private parser: DouyinParser = new DouyinParser();
  private engineController: webview.WebviewController = new webview.WebviewController();
  private fetcher: WebViewFetcher = new WebViewFetcher();
  private engineReady: boolean = false;
  private platformId: string = 'douyin';

  aboutToAppear(): void {
    const params = router.getParams() as PageParams | undefined;
    this.platformId = params !== undefined && params.platform ? params.platform : 'douyin';
    this.fetcher.setController(this.engineController);
    this.parser.setWebViewFetcher(this.fetcher);
    this.loadInsets();
    this.loadCredential();
  }

  private async loadInsets(): Promise<void> {
    const context = this.getUIContext().getHostContext() as Context;
    try {
      const win = await window.getLastWindow(context);
      const sys = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      const nav = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR);
      this.topInset = px2vp(sys.topRect.height);
      this.bottomInset = px2vp(nav.bottomRect.height);
    } catch (err) {
      // 取不到时保持 0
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

  /** 第一步：解析粘贴的链接，拿到作者 sec_uid，再拉该作者的作品列表 */
  private async startFetch(): Promise<void> {
    if (this.loading) {
      return;
    }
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
      this.errorMsg = '请先粘贴任意一条该作者的抖音分享链接';
      return;
    }

    this.loading = true;
    this.errorMsg = '';
    this.posts = [];
    this.filtered = [];
    this.states = [];
    this.selectedIds = [];
    this.selectMode = false;
    try {
      this.parser.setCredential(this.credential);
      const media = await this.parser.parse(input);
      if (!media.authorSecUid || media.authorSecUid.length === 0) {
        throw new ParseError(ParseErrorCode.PARSE_RULE_FAILED, '未取到作者信息，请换一条该作者的链接重试');
      }
      this.secUserId = media.authorSecUid;
      this.authorName = media.author;
      this.authorAvatar = media.authorAvatar;
      await this.loadPage('0', true);
    } catch (err) {
      this.errorMsg = AuthorPosts.toDisplayMessage(err);
    } finally {
      this.loading = false;
    }
  }

  /** 拉取一页作品；append 为 false 时表示重新拉第一页 */
  private async loadPage(cursor: string, replace: boolean): Promise<void> {
    if (this.secUserId.length === 0) {
      return;
    }
    this.loadingMore = true;
    try {
      const page: AuthorPostsPage = await this.parser.fetchAuthorPosts(this.secUserId, cursor);
      const incoming: AuthorPost[] = page.items;
      const merged: AuthorPost[] = replace ? incoming : this.posts.concat(incoming);
      // 去重：翻页边界可能重复返回同一条
      const seen: Set<string> = new Set<string>();
      const deduped: AuthorPost[] = [];
      for (const p of merged) {
        if (!seen.has(p.itemId)) {
          seen.add(p.itemId);
          deduped.push(p);
        }
      }
      this.posts = deduped;
      const states: PostState[] = [];
      for (const p of deduped) {
        const st = new PostState();
        st.itemId = p.itemId;
        states.push(st);
      }
      this.states = states;
      this.hasMore = page.hasMore;
      this.maxCursor = page.maxCursor;
      this.applyFilter();
      console.info(`[SnapSaver] author posts loaded total=${this.posts.length} hasMore=${page.hasMore}`);
    } catch (err) {
      this.errorMsg = AuthorPosts.toDisplayMessage(err);
    } finally {
      this.loadingMore = false;
    }
  }

  private applyFilter(): void {
    const kw = this.keyword.trim().toLowerCase();
    if (kw.length === 0) {
      this.filtered = this.posts;
      return;
    }
    const out: AuthorPost[] = [];
    for (const p of this.posts) {
      if (p.title.toLowerCase().indexOf(kw) >= 0) {
        out.push(p);
      }
    }
    this.filtered = out;
  }

  private stateOf(itemId: string): PostState {
    for (const s of this.states) {
      if (s.itemId === itemId) {
        return s;
      }
    }
    const st = new PostState();
    st.itemId = itemId;
    return st;
  }

  private setState(itemId: string, phase: string, progress: number, msg: string): void {
    const next: PostState[] = [];
    let found: boolean = false;
    for (const s of this.states) {
      if (s.itemId === itemId) {
        const updated = new PostState();
        updated.itemId = itemId;
        updated.phase = phase;
        updated.progress = progress;
        updated.msg = msg;
        next.push(updated);
        found = true;
      } else {
        next.push(s);
      }
    }
    if (!found) {
      const st = new PostState();
      st.itemId = itemId;
      st.phase = phase;
      st.progress = progress;
      st.msg = msg;
      next.push(st);
    }
    this.states = next;
  }

  private toggleSelect(itemId: string): void {
    const idx = this.selectedIds.indexOf(itemId);
    const next = this.selectedIds.slice();
    if (idx >= 0) {
      next.splice(idx, 1);
    } else {
      next.push(itemId);
    }
    this.selectedIds = next;
  }

  private isSelected(itemId: string): boolean {
    return this.selectedIds.indexOf(itemId) >= 0;
  }

  private postIds(): string[] {
    const ids: string[] = [];
    for (const p of this.filtered) {
      ids.push(p.itemId);
    }
    return ids;
  }

  private toggleSelectAll(): void {
    if (this.selectedIds.length === this.filtered.length && this.filtered.length > 0) {
      this.selectedIds = [];
    } else {
      this.selectedIds = this.postIds();
    }
  }

  private cacheName(post: AuthorPost): string {
    const ext = post.type === MediaType.VIDEO ? 'mp4' : 'jpg';
    const suffix = post.type === MediaType.VIDEO ? '' : '_0';
    return `snapsaver_${post.itemId}${suffix}.${ext}`;
  }

  private cachePath(context: Context, post: AuthorPost): string {
    return `${context.cacheDir}/${this.cacheName(post)}`;
  }

  private async downloadOne(post: AuthorPost): Promise<boolean> {
    const context = this.getUIContext().getHostContext() as Context;
    const url = post.type === MediaType.VIDEO ? post.videoUrl : post.imageUrls[0];
    if (!url || url.length === 0) {
      this.setState(post.itemId, 'failed', 0, '无下载地址');
      return false;
    }
    const path = this.cachePath(context, post);
    const cached: boolean = await fs.access(path);
    if (cached) {
      this.setState(post.itemId, 'cached', 100, '已缓存，可保存');
      return true;
    }
    this.setState(post.itemId, 'downloading', 0, '');
    try {
      await this.downloadFile(url, this.cacheName(post), path, post.itemId);
      this.setState(post.itemId, 'cached', 100, '已缓存，可保存');
      return true;
    } catch (err) {
      this.setState(post.itemId, 'failed', 0, '下载失败');
      return false;
    }
  }

  private downloadFile(url: string, name: string, localPath: string, itemId: string): Promise<string> {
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
            this.setState(itemId, 'downloading', Math.min(99, Math.floor(p.processed * 100 / total)), '');
          }
        });
        task.on('completed', () => {
          console.info(`[SnapSaver] batch download completed ${name}`);
          resolve(localPath);
        });
        task.on('failed', () => {
          reject(new Error('下载失败'));
        });
        task.start();
      }).catch((e: Object) => {
        reject(new Error(`创建下载任务失败：${JSON.stringify(e)}`));
      });
    });
  }

  /** 批量下载选中项（串行，避免同时开太多下载任务被 CDN 限速） */
  private async downloadSelected(): Promise<void> {
    if (this.batchRunning) {
      return;
    }
    const targets: AuthorPost[] = [];
    for (const p of this.posts) {
      if (this.isSelected(p.itemId)) {
        targets.push(p);
      }
    }
    if (targets.length === 0) {
      this.errorMsg = '请先选择要下载的作品';
      return;
    }
    this.batchRunning = true;
    this.batchTotal = targets.length;
    this.batchDone = 0;
    this.errorMsg = '';
    try {
      for (const p of targets) {
        await this.downloadOne(p);
        this.batchDone++;
      }
      console.info(`[SnapSaver] batch download done ${this.batchDone}/${this.batchTotal}`);
    } finally {
      this.batchRunning = false;
    }
  }

  /** 把单个已缓存文件写入相册（必须在 SaveButton 点击回调的授权窗口内执行） */
  private async saveCachedOne(post: AuthorPost): Promise<void> {
    const context = this.getUIContext().getHostContext() as Context;
    const path = this.cachePath(context, post);
    try {
      const helper = photoAccessHelper.getPhotoAccessHelper(context);
      const uri = fileUri.getUriFromPath(path);
      const change = post.type === MediaType.VIDEO
        ? photoAccessHelper.MediaAssetChangeRequest.createVideoAssetRequest(context, uri)
        : photoAccessHelper.MediaAssetChangeRequest.createImageAssetRequest(context, uri);
      await helper.applyChanges(change);
      this.setState(post.itemId, 'saved', 100, '已保存到相册');
      console.info(`[SnapSaver] saved post ${post.itemId} to gallery`);
    } catch (err) {
      console.error(`[SnapSaver] save post failed ${JSON.stringify(err)}`);
      this.setState(post.itemId, 'failed', 0, '保存失败');
    }
  }

  /** 批量保存：把当前所有"已缓存"的选中项在一次授权窗口内写入相册 */
  private async saveAllCached(): Promise<void> {
    const targets: AuthorPost[] = [];
    for (const p of this.posts) {
      if (this.isSelected(p.itemId) && this.stateOf(p.itemId).phase === 'cached') {
        targets.push(p);
      }
    }
    if (targets.length === 0) {
      return;
    }
    this.saveAllRunning = true;
    try {
      for (const p of targets) {
        await this.saveCachedOne(p);
      }
      console.info(`[SnapSaver] batch save done ${targets.length}`);
    } finally {
      this.saveAllRunning = false;
    }
  }

  private cachedSelectedCount(): number {
    let n: number = 0;
    for (const p of this.posts) {
      if (this.isSelected(p.itemId) && this.stateOf(p.itemId).phase === 'cached') {
        n++;
      }
    }
    return n;
  }

  private formatDate(sec: number): string {
    if (sec <= 0) {
      return '';
    }
    const d = new Date(sec * 1000);
    const m = d.getMonth() + 1;
    const day = d.getDate();
    return `${m < 10 ? '0' + m : m}-${day < 10 ? '0' + day : day}`;
  }

  private formatDuration(ms: number): string {
    const total = Math.floor(ms / 1000);
    const m = Math.floor(total / 60);
    const s = total % 60;
    return `${m}:${s < 10 ? '0' + s : s}`;
  }

  private static toDisplayMessage(err: Object): string {
    if (err instanceof ParseError) {
      switch (err.code) {
        case ParseErrorCode.LINK_NOT_FOUND:
          return '未识别到分享链接，请粘贴完整分享文案';
        case ParseErrorCode.ITEM_ID_NOT_FOUND:
          return '未能获取作品 ID，请确认链接完整后重试';
        case ParseErrorCode.NETWORK_ERROR:
          return '网络请求失败，请检查网络后重试';
        case ParseErrorCode.PARSE_RULE_FAILED:
          return err.detail.length > 0 ? `获取失败：${err.detail}` : '获取失败，请稍后重试';
        default:
          return '获取失败，请稍后重试';
      }
    }
    return '发生未知错误，请稍后重试';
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
  PostCard(post: AuthorPost) {
    Column({ space: 6 }) {
      Stack({ alignContent: Alignment.TopStart }) {
        Image(post.coverUrl)
          .width('100%')
          .aspectRatio(3 / 4)
          .borderRadius(10)
          .objectFit(ImageFit.Cover)
          .backgroundColor('#E9EDEF')
        if (post.type === MediaType.VIDEO) {
          Text(this.formatDuration(post.durationMs))
            .fontSize(10)
            .fontColor(Color.White)
            .padding({ left: 5, right: 5, top: 1, bottom: 1 })
            .borderRadius(4)
            .backgroundColor('#99000000')
            .position({ right: 6, bottom: 6 })
        } else {
          Text('图集')
            .fontSize(10)
            .fontColor(Color.White)
            .padding({ left: 5, right: 5, top: 1, bottom: 1 })
            .borderRadius(4)
            .backgroundColor('#99000000')
            .position({ right: 6, bottom: 6 })
        }
        if (this.selectMode) {
          Text(this.isSelected(post.itemId) ? '✓' : '')
            .fontSize(13)
            .fontWeight(FontWeight.Bold)
            .fontColor(Color.White)
            .width(22)
            .height(22)
            .textAlign(TextAlign.Center)
            .borderRadius(11)
            .backgroundColor(this.isSelected(post.itemId) ? C_PRIMARY : '#66000000')
            .border({ width: 1, color: Color.White })
            .position({ left: 6, top: 6 })
        }
      }
      .width('100%')
      .aspectRatio(3 / 4)

      Text(post.title.length > 0 ? post.title : '无标题')
        .fontSize(12)
        .fontColor(C_TEXT)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .height(34)
        .width('100%')

      if (this.stateOf(post.itemId).phase === 'downloading') {
        Progress({ value: this.stateOf(post.itemId).progress, total: 100, type: ProgressType.Linear })
          .width('100%')
          .height(3)
          .color(C_PRIMARY)
      } else if (this.stateOf(post.itemId).phase === 'cached') {
        Row({ space: 6 }) {
          SaveButton({
            text: SaveDescription.SAVE,
            icon: SaveIconStyle.FULL_FILLED,
            buttonType: ButtonType.Capsule
          })
            .height(26)
            .fontSize(11)
            .onClick((event: ClickEvent, result: SaveButtonOnClickResult) => {
              if (result === SaveButtonOnClickResult.SUCCESS) {
                this.saveCachedOne(post);
              } else {
                this.setState(post.itemId, 'failed', 0, '未授权');
              }
            })
        }
        .width('100%')
      } else if (this.stateOf(post.itemId).phase === 'saved') {
        Text(this.stateOf(post.itemId).msg.length > 0 ? this.stateOf(post.itemId).msg : '已保存')
          .fontSize(10)
          .fontColor(C_PRIMARY)
          .width('100%')
      } else if (this.stateOf(post.itemId).phase === 'failed') {
        Text(this.stateOf(post.itemId).msg.length > 0 ? this.stateOf(post.itemId).msg : '失败')
          .fontSize(10)
          .fontColor(C_ERROR)
          .width('100%')
      } else {
        Text(this.formatDate(post.createTime))
          .fontSize(10)
          .fontColor(C_TEXT_3)
          .width('100%')
      }
    }
    .width('100%')
    .padding(8)
    .backgroundColor(C_CARD)
    .borderRadius(12)
    .border({ width: this.isSelected(post.itemId) ? 2 : 1, color: this.isSelected(post.itemId) ? C_PRIMARY : C_BORDER })
    .onClick(() => {
      if (this.selectMode) {
        this.toggleSelect(post.itemId);
      } else {
        this.downloadOne(post);
      }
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

      Column() {
        // 顶部栏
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

          Column({ space: 2 }) {
            Text('作者全部作品')
              .fontSize(20)
              .fontWeight(FontWeight.Bold)
              .fontColor(C_TEXT)
            Text(this.posts.length > 0 ? `已加载 ${this.posts.length} 条` : '粘贴链接后拉取该作者的全部作品')
              .fontSize(12)
              .fontColor(C_TEXT_3)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: this.topInset + 12, bottom: 12 })
        .backgroundColor(C_BG)

        // 输入 + 操作
        Column({ space: 10 }) {
          TextArea({ text: $$this.shareText, placeholder: '粘贴该作者的任意一条抖音分享链接' })
            .width('100%')
            .height(72)
            .borderRadius(12)
            .backgroundColor(C_FIELD)
            .fontSize(13)
            .fontColor(C_TEXT)
            .placeholderColor(C_TEXT_3)

          Row({ space: 10 }) {
            Button('读取剪贴板')
              .layoutWeight(1.15)
              .height(44)
              .fontSize(13)
              .fontColor(C_TEXT_2)
              .backgroundColor(C_FIELD)
              .borderRadius(12)
              .enabled(!this.loading)
              .onClick(() => {
                this.pasteFromClipboard();
              })
            Button() {
              Row({ space: 8 }) {
                if (this.loading) {
                  LoadingProgress().width(16).height(16).color(Color.White)
                }
                Text(this.loading ? '获取中…' : '获取全部作品')
                  .fontSize(15)
                  .fontColor(Color.White)
                  .fontWeight(FontWeight.Medium)
              }
            }
            .layoutWeight(1.85)
            .height(44)
            .backgroundColor(C_PRIMARY)
            .borderRadius(12)
            .enabled(!this.loading && this.shareText.trim().length > 0)
            .opacity(this.loading || this.shareText.trim().length === 0 ? 0.5 : 1)
            .onClick(() => {
              this.startFetch();
            })
          }
          .width('100%')
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 10 })
        .backgroundColor(C_BG)

        if (this.errorMsg.length > 0) {
          Row({ space: 8 }) {
            Text('!')
              .width(18).height(18).fontSize(12).fontWeight(FontWeight.Bold)
              .fontColor(Color.White).textAlign(TextAlign.Center)
              .borderRadius(9).backgroundColor(C_ERROR)
            Text(this.errorMsg)
              .fontSize(12)
              .fontColor(C_ERROR)
              .layoutWeight(1)
          }
          .width('100%')
          .padding(10)
          .margin({ left: 16, right: 16, bottom: 8 })
          .backgroundColor(C_ERROR_BG)
          .borderRadius(10)
        }

        // 作者信息 + 搜索 + 选择模式
        if (this.posts.length > 0) {
          Row({ space: 8 }) {
            if (this.authorAvatar.length > 0) {
              Image(this.authorAvatar).width(28).height(28).borderRadius(14).objectFit(ImageFit.Cover)
            }
            Text(this.authorName.length > 0 ? this.authorName : '该作者')
              .fontSize(13).fontColor(C_TEXT).layoutWeight(1)
            Text(this.selectMode ? '退出多选' : '批量下载')
              .fontSize(12)
              .fontColor(C_PRIMARY)
              .padding({ left: 10, right: 10, top: 5, bottom: 5 })
              .borderRadius(12)
              .backgroundColor(C_PRIMARY_TINT)
              .onClick(() => {
                this.selectMode = !this.selectMode;
                if (!this.selectMode) {
                  this.selectedIds = [];
                }
              })
          }
          .width('100%')
          .padding({ left: 16, right: 16, bottom: 8 })

          Row({ space: 8 }) {
            Search({ value: this.keyword, placeholder: '搜索标题关键词' })
              .width('100%')
              .height(38)
              .backgroundColor(C_CARD)
              .placeholderColor(C_TEXT_3)
              .onChange((v: string) => {
                this.keyword = v;
                this.applyFilter();
              })
          }
          .width('100%')
          .padding({ left: 16, right: 16, bottom: 8 })

          if (this.selectMode) {
            Row({ space: 10 }) {
              Text(this.selectedIds.length === this.filtered.length && this.filtered.length > 0 ? '取消全选' : '全选')
                .fontSize(12)
                .fontColor(C_TEXT_2)
                .onClick(() => {
                  this.toggleSelectAll();
                })
              Text(`已选 ${this.selectedIds.length}`)
                .fontSize(12)
                .fontColor(C_TEXT_3)
                .layoutWeight(1)
              Button(this.batchRunning ? `下载中 ${this.batchDone}/${this.batchTotal}` : '下载选中')
                .height(36)
                .fontSize(13)
                .fontColor(Color.White)
                .backgroundColor(this.batchRunning ? C_TEXT_3 : C_PRIMARY)
                .borderRadius(10)
                .enabled(!this.batchRunning && this.selectedIds.length > 0)
                .onClick(() => {
                  this.downloadSelected();
                })
            }
            .width('100%')
            .padding({ left: 16, right: 16, bottom: 8 })

            if (this.cachedSelectedCount() > 0) {
              Row({ space: 10 }) {
                SaveButton({
                  text: SaveDescription.SAVE,
                  icon: SaveIconStyle.FULL_FILLED,
                  buttonType: ButtonType.Capsule
                })
                  .height(34)
                  .fontSize(12)
                  .onClick((event: ClickEvent, result: SaveButtonOnClickResult) => {
                    if (result === SaveButtonOnClickResult.SUCCESS) {
                      this.saveAllCached();
                    } else {
                      this.errorMsg = '未获得保存授权';
                    }
                  })
                Text(this.saveAllRunning
                  ? '正在写入相册…'
                  : `已缓存 ${this.cachedSelectedCount()} 条，点击保存全部`)
                  .fontSize(12)
                  .fontColor(C_TEXT_2)
                  .layoutWeight(1)
              }
              .width('100%')
              .padding({ left: 16, right: 16, bottom: 8 })
            }
          }
        }

        // 作品列表
        if (this.filtered.length > 0) {
          Grid() {
            ForEach(this.filtered, (post: AuthorPost) => {
              GridItem() {
                this.PostCard(post)
              }
            }, (post: AuthorPost) => `${post.itemId}_${this.stateOf(post.itemId).phase}_${this.stateOf(post.itemId).progress}`)
          }
          .columnsTemplate('1fr 1fr')
          .columnsGap(10)
          .rowsGap(10)
          .width('100%')
          .layoutWeight(1)
          .padding({ left: 16, right: 16 })
          .scrollBar(BarState.Off)
        } else {
          Column({ space: 8 }) {
            if (this.posts.length > 0) {
              Text('没有匹配的作品')
                .fontSize(13)
                .fontColor(C_TEXT_3)
              Text('试试其他关键词')
                .fontSize(12)
                .fontColor(C_TEXT_3)
            } else {
              Text('粘贴任意一条该作者的链接')
                .fontSize(14)
                .fontColor(C_TEXT_2)
              Text('App 会自动识别作者并列出其全部作品')
                .fontSize(12)
                .fontColor(C_TEXT_3)
              Text('支持关键词搜索、单条下载与批量下载')
                .fontSize(12)
                .fontColor(C_TEXT_3)
            }
          }
          .width('100%')
          .layoutWeight(1)
          .padding(24)
          .alignItems(HorizontalAlign.Center)
          .justifyContent(FlexAlign.Center)
        }

        // 加载更多
        if (this.posts.length > 0) {
          Row() {
            if (this.loadingMore) {
              LoadingProgress().width(18).height(18).color(C_PRIMARY)
              Text('加载中…').fontSize(12).fontColor(C_TEXT_3).margin({ left: 8 })
            } else if (this.hasMore) {
              Text('加载更多')
                .fontSize(13)
                .fontColor(C_PRIMARY)
                .padding({ top: 10, bottom: 10 })
                .onClick(() => {
                  if (!this.loadingMore) {
                    this.loadPage(this.maxCursor, false);
                  }
                })
            } else {
              Text('已加载全部')
                .fontSize(12)
                .fontColor(C_TEXT_3)
                .padding({ top: 10, bottom: 10 })
            }
          }
          .width('100%')
          .justifyContent(FlexAlign.Center)
        }

        // 采集器（内联在上层，作为弹层）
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
            Button('取消')
              .height(38)
              .fontSize(13)
              .fontColor(C_TEXT_2)
              .backgroundColor(C_FIELD)
              .borderRadius(10)
              .onClick(() => {
                this.showHarvester = false;
              })
          }
          .width('100%')
          .padding(16)
          .backgroundColor(C_CARD)
          .borderRadius(14)
          .border({ width: 1, color: C_BORDER })
          .margin({ left: 16, right: 16, bottom: 12 })
        }

        Blank().height(this.bottomInset + 8)
      }
      .width('100%')
      .height('100%')
      .backgroundColor(C_BG)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(C_BG)
  }
}
