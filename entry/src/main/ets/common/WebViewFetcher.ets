import { webview } from '@kit.ArkWeb';

export class WebViewFetchResult {
  status: number = 0;
  body: string = '';
  error: string = '';
}

const POLL_INTERVAL_MS: number = 200;
const MAX_POLLS: number = 60;
const DOUYIN_HOME: string = 'https://www.douyin.com/';

/** SDK 可能使用的 uifid cookie 拼写，与采集端保持一致 */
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
    if (trimmed.substring(0, eq).trim() === name) {
      return trimmed.substring(eq + 1).trim();
    }
  }
  return '';
}

export class WebViewFetcher {
  private controller: webview.WebviewController | null = null;

  setController(controller: webview.WebviewController): void {
    this.controller = controller;
  }

  /** 读取 cookie jar 里抖音 SDK 铸造的访客标识（UIFID_TEMP 及其变体拼写） */
  fetchUifid(): string {
    try {
      const cookieStr: string = webview.WebCookieManager.fetchCookieSync(DOUYIN_HOME);
      for (const name of UIFID_COOKIE_NAMES) {
        const value: string = parseCookieStr(cookieStr, name);
        if (value.length > 0) {
          return value;
        }
      }
    } catch (err) {
      // WebView 未初始化或页面未加载时取不到，返回空由调用方回退
    }
    return '';
  }

  async fetch(url: string, headers: Record<string, string>): Promise<WebViewFetchResult> {
    const ctrl: webview.WebviewController | null = this.controller;
    if (!ctrl) {
      const r: WebViewFetchResult = new WebViewFetchResult();
      r.error = 'WebView not ready';
      return r;
    }

    ctrl.runJavaScript('window.__snapapi_result = null');

    const urlJson: string = JSON.stringify(url);
    const hdrJson: string = JSON.stringify(headers);
    const setup: string = `window.__snapapi_url = ${urlJson}; window.__snapapi_headers = ${hdrJson};`;
    ctrl.runJavaScript(setup);

    const fetchScript: string =
      '(async()=>{' +
      'try{' +
      'const r=await fetch(window.__snapapi_url,{headers:window.__snapapi_headers,credentials:"include"});' +
      'const b=await r.text();' +
      'window.__snapapi_result=JSON.stringify({s:r.status,b:b})' +
      '}catch(e){' +
      'window.__snapapi_result=JSON.stringify({s:0,b:"",e:e.message})' +
      '}' +
      '})()';
    ctrl.runJavaScript(fetchScript);

    return new Promise<WebViewFetchResult>((resolve: (value: WebViewFetchResult) => void) => {
      let polls: number = 0;
      const poll = (): void => {
        polls++;
        if (polls > MAX_POLLS) {
          const result: WebViewFetchResult = new WebViewFetchResult();
          result.error = 'WebView fetch timeout';
          resolve(result);
          return;
        }
        ctrl.runJavaScript(
          'window.__snapapi_result === null ? "" : String(window.__snapapi_result)',
          (err: Object, val: Object) => {
            const str: string = typeof val === 'string' ? val as string : '';
            if (str.length > 0) {
              const result: WebViewFetchResult = new WebViewFetchResult();
              try {
                const parsed: Record<string, Object> = JSON.parse(str) as Record<string, Object>;
                const s: Object | undefined = parsed['s'];
                const b: Object | undefined = parsed['b'];
                const e: Object | undefined = parsed['e'];
                result.status = typeof s === 'number' ? s : 0;
                result.body = typeof b === 'string' ? b : '';
                result.error = typeof e === 'string' ? e : '';
              } catch (ex) {
                result.error = 'Failed to parse WebView result';
              }
              resolve(result);
            } else {
              setTimeout(poll, POLL_INTERVAL_MS);
            }
          }
        );
      };
      setTimeout(poll, POLL_INTERVAL_MS);
    });
  }
}
