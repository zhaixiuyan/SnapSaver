import { webview } from '@kit.ArkWeb';
import { VisitorCredential } from '../common/CredentialStore';

const DOUYIN_HOME: string = 'https://www.douyin.com/';
const PAGE_TIMEOUT_MS: number = 45000;
const POLL_INTERVAL_MS: number = 2000;

/** SDK 可能使用的 uifid cookie 拼写，取第一个非空值 */
const UIFID_COOKIE_NAMES: string[] =
  ['UIFID_TEMP', 'uifid_temp', 'uifidtemp', 'UIFID', 'uifid', 'UIFIDTEMP'];

function parseCookieStr(cookieStr: string, name: string): string {
  const entries: string[] = cookieStr.split(';');
  for (let i: number = 0; i < entries.length; i++) {
    const trimmed: string = entries[i].trim();
    const eq: number = trimmed.indexOf('=');
    if (eq <= 0) {
      continue;
    }
    const key: string = trimmed.substring(0, eq).trim();
    if (key === name) {
      return trimmed.substring(eq + 1).trim();
    }
  }
  return '';
}

function pickUifid(cookieStr: string): string {
  for (const name of UIFID_COOKIE_NAMES) {
    const value: string = parseCookieStr(cookieStr, name);
    if (value.length > 0) {
      return value;
    }
  }
  return '';
}

@Component
export struct CredentialHarvester {
  controller: webview.WebviewController | null = null;
  onResult: (cred: VisitorCredential, error: string) => void = () => {};

  @State statusText: string = '正在获取访客凭据…';
  private finished: boolean = false;
  private timeoutId: number = -1;
  private pollId: number = -1;
  private pollCount: number = 0;

  aboutToAppear(): void {
    this.startHarvest();
  }

  aboutToDisappear(): void {
    this.clearTimers();
  }

  private clearTimers(): void {
    if (this.timeoutId >= 0) {
      clearTimeout(this.timeoutId);
      this.timeoutId = -1;
    }
    if (this.pollId >= 0) {
      clearTimeout(this.pollId);
      this.pollId = -1;
    }
  }

  private finish(cred: VisitorCredential, error: string): void {
    if (this.finished) {
      return;
    }
    this.finished = true;
    this.clearTimers();
    this.onResult(cred, error);
  }

  private startHarvest(): void {
    if (!this.controller) {
      this.finish(new VisitorCredential(), 'WebView 未就绪');
      return;
    }
    this.statusText = '正在加载抖音页面…';
    this.startTimeout();
    this.controller.loadUrl(DOUYIN_HOME);
    this.schedulePoll();
  }

  /**
   * 自轮询采集：页面加载后 ttwid（服务端下发）与 UIFID_TEMP（页面 SDK 铸造）
   * 出现的时机不确定，每 2 秒读一次 cookie jar，直到两者齐备或超时。
   */
  private schedulePoll(): void {
    this.pollId = setTimeout(() => {
      this.extractCookies();
    }, POLL_INTERVAL_MS);
  }

  private extractCookies(): void {
    if (this.finished) {
      return;
    }
    try {
      const cookieStr: string = webview.WebCookieManager.fetchCookieSync(DOUYIN_HOME);
      const ttwid: string = parseCookieStr(cookieStr, 'ttwid');
      const uifid: string = pickUifid(cookieStr);
      this.pollCount++;
      console.info(`[SnapSaver] harvest poll#${this.pollCount} ttwid=${ttwid.length} uifid=${uifid.length} cookies=${cookieStr.length}`);

      if (ttwid.length === 0 || uifid.length === 0) {
        this.statusText = ttwid.length === 0 ? '等待身份凭据下发…' : '等待访客标识铸造…';
        this.schedulePoll();
        return;
      }

      const cred: VisitorCredential = new VisitorCredential();
      cred.ttwid = ttwid;
      cred.uifid = uifid;
      cred.acNonce = parseCookieStr(cookieStr, '__ac_nonce');
      cred.acSignature = parseCookieStr(cookieStr, '__ac_signature');
      cred.sVWebId = parseCookieStr(cookieStr, 's_v_web_id');
      cred.obtainedAt = Date.now();

      this.statusText = '凭据获取成功';
      console.info(`[SnapSaver] harvest success uifid=${uifid.length} ttwid=${ttwid.length} sv=${cred.sVWebId.length}`);
      this.finish(cred, '');
    } catch (err) {
      this.finish(new VisitorCredential(), `Cookie 提取失败：${err}`);
    }
  }

  private startTimeout(): void {
    if (this.timeoutId >= 0) {
      clearTimeout(this.timeoutId);
    }
    this.timeoutId = setTimeout(() => {
      if (!this.finished) {
        this.finish(new VisitorCredential(), '页面加载超时，请检查网络');
      }
    }, PAGE_TIMEOUT_MS);
  }

  build() {
    Row({ space: 10 }) {
      LoadingProgress()
        .width(20)
        .height(20)
        .color('#00A88F')
      Text(this.statusText)
        .fontSize(13)
        .fontColor('#666666')
    }
    .width('100%')
  }
}
