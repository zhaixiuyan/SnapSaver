import { http } from '@kit.NetworkKit';
import { ParsedMedia, MediaType, VideoRendition, AuthorPost, AuthorPostsPage } from '../model/ParsedMedia';
import { ParseError, ParseErrorCode } from './ParseError';
import LinkParser from './LinkParser';
import { extractUrls } from '../common/ShareTextUtil';
import { VisitorCredential } from '../common/CredentialStore';
import { buildSignedDetailUrl, buildSignedPostUrl, genFalseMsToken, SignedRequest } from './DouyinSigner';
import { WebViewFetcher } from '../common/WebViewFetcher';

interface HttpResult {
  status: number;
  headers: Record<string, string>;
  body: string;
  finalUrl: string;
}

/** 桌面 Chrome UA：抖音按 UA 下发 PC 版页面（PC 版才会铸造 UIFID_TEMP），
 * 也让 WebView 内发出的解析请求与 a_bogus 签名所用 UA 一致 */
export const UA_PC: string =
  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/135.0.0.0 Safari/537.36';
const UA_IOS: string =
  'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1';
const MAX_REDIRECT: number = 5;
/** 作者作品列表每页条数（抖音对过大值会静默截断） */
const POST_PAGE_SIZE: number = 20;

function asRecord(value: Object): Record<string, Object> | undefined {
  if (typeof value === 'object' && value !== null && !Array.isArray(value)) {
    return value as Record<string, Object>;
  }
  return undefined;
}

function firstHttpUrl(value: Object): string {
  if (typeof value === 'string') {
    const s = value as string;
    return s.startsWith('http') ? s : '';
  }
  if (Array.isArray(value)) {
    const arr = value as Object[];
    for (const item of arr) {
      const url = firstHttpUrl(item);
      if (url.length > 0) {
        return url;
      }
    }
  }
  return '';
}

export default class DouyinParser implements LinkParser {
  readonly platformName: string = '抖音';

  private static credential: VisitorCredential | null = null;
  private static fetcher: WebViewFetcher = new WebViewFetcher();

  setCredential(cred: VisitorCredential): void {
    DouyinParser.credential = cred;
  }

  setWebViewFetcher(fetcher: WebViewFetcher): void {
    DouyinParser.fetcher = fetcher;
  }

  canHandle(url: string): boolean {
    return url.indexOf('douyin.com') >= 0;
  }

  async parse(shareText: string): Promise<ParsedMedia> {
    const urls = extractUrls(shareText);
    if (urls.length === 0) {
      throw new ParseError(ParseErrorCode.LINK_NOT_FOUND);
    }
    const originalUrl = urls[0];
    let itemId = DouyinParser.extractItemId(originalUrl);

    if (!itemId || DouyinParser.isShortLink(originalUrl)) {
      const resolved = await this.resolveUrl(originalUrl);
      itemId = DouyinParser.extractItemId(resolved.finalUrl);
      if (!itemId) {
        itemId = DouyinParser.extractItemId(resolved.body);
      }
    }

    if (!itemId) {
      throw new ParseError(ParseErrorCode.ITEM_ID_NOT_FOUND, originalUrl);
    }

    return await this.parseByDetailApi(itemId, originalUrl);
  }

  private static isShortLink(url: string): boolean {
    return url.indexOf('v.douyin.com') >= 0;
  }

  private static extractItemId(text: string): string {
    const patterns: RegExp[] = [
      /\/video\/(\d{6,25})/,
      /\/note\/(\d{6,25})/,
      /[?&]item_ids=(\d{6,25})/,
      /[?&]modal_id=(\d{6,25})/,
      /\/share\/video\/(\d{6,25})/,
      /\/share\/note\/(\d{6,25})/
    ];
    for (const p of patterns) {
      const m = p.exec(text);
      if (m && m.length > 1) {
        return m[1];
      }
    }
    return '';
  }

  private static absoluteUrl(location: string, base: string): string {
    if (location.startsWith('http://') || location.startsWith('https://')) {
      return location;
    }
    if (location.startsWith('//')) {
      return 'https:' + location;
    }
    return base;
  }

  static safeJson(text: string): Record<string, Object> | undefined {
    try {
      return JSON.parse(text) as Record<string, Object>;
    } catch (e) {
      return undefined;
    }
  }

  private async httpGet(url: string, extraHeaders: Record<string, string>): Promise<HttpResult> {
    const request = http.createHttp();
    const headers: Record<string, string> = {
      'User-Agent': UA_PC,
      'Accept': 'application/json, text/plain, */*',
      'Accept-Language': 'zh-CN,zh;q=0.9',
      'Referer': 'https://www.douyin.com/'
    };
    for (const key of Object.keys(extraHeaders)) {
      headers[key] = extraHeaders[key];
    }
    try {
      const resp = await request.request(url, {
        method: http.RequestMethod.GET,
        header: headers,
        connectTimeout: 10000,
        readTimeout: 20000,
        expectDataType: http.HttpDataType.STRING
      });
      const rawHeaders = resp.header as Record<string, string>;
      const lowerHeaders: Record<string, string> = {};
      for (const key of Object.keys(rawHeaders)) {
        lowerHeaders[key.toLowerCase()] = rawHeaders[key];
      }
      const body = typeof resp.result === 'string' ? resp.result : '';
      return { status: resp.responseCode, headers: lowerHeaders, body: body, finalUrl: '' };
    } catch (err) {
      throw new ParseError(ParseErrorCode.NETWORK_ERROR, `HTTP 请求失败：${JSON.stringify(err)}`);
    } finally {
      request.destroy();
    }
  }

  private async resolveUrl(url: string): Promise<HttpResult> {
    let current = url;
    for (let i = 0; i < MAX_REDIRECT; i++) {
      const request = http.createHttp();
      try {
        const resp = await request.request(current, {
          method: http.RequestMethod.GET,
          header: {
            'User-Agent': UA_IOS,
            'Accept': 'text/html,application/xhtml+xml,*/*'
          },
          connectTimeout: 10000,
          readTimeout: 15000,
          expectDataType: http.HttpDataType.STRING
        });
        const rawHeaders = resp.header as Record<string, string>;
        const location = rawHeaders['location'] || rawHeaders['Location'] || '';
        if (resp.responseCode >= 300 && resp.responseCode < 400 && location.length > 0) {
          current = DouyinParser.absoluteUrl(location, current);
          request.destroy();
          continue;
        }
        const body = typeof resp.result === 'string' ? resp.result : '';
        const result: HttpResult = { status: resp.responseCode, headers: rawHeaders, body: body, finalUrl: current };
        request.destroy();
        return result;
      } catch (err) {
        request.destroy();
        throw new ParseError(ParseErrorCode.NETWORK_ERROR, `短链解析失败：${JSON.stringify(err)}`);
      }
    }
    throw new ParseError(ParseErrorCode.PARSE_RULE_FAILED, '短链跳转次数过多');
  }

  /** 取当前可用的 uifid：优先 cookie jar 里的最新值，回退已保存凭据 */
  private resolveUifid(): string {
    const cred = DouyinParser.credential;
    let uifid: string = DouyinParser.fetcher.fetchUifid();
    if (uifid.length === 0 && cred) {
      uifid = cred.uifid;
    }
    return uifid;
  }

  /** 构造带 Cookie 的请求头（cookie jar 内容 + 两层签名的头） */
  private buildHeaders(signed: SignedRequest, uifid: string, msToken: string): Record<string, string> {
    const cred = DouyinParser.credential;
    const cookieParts: string[] = [];
    if (cred && cred.ttwid) {
      cookieParts.push(`ttwid=${cred.ttwid}`);
    }
    cookieParts.push(`UIFID_TEMP=${uifid}`);
    if (cred && cred.acNonce) {
      cookieParts.push(`__ac_nonce=${cred.acNonce}`);
    }
    if (cred && cred.acSignature) {
      cookieParts.push(`__ac_signature=${cred.acSignature}`);
    }
    if (cred && cred.sVWebId) {
      cookieParts.push(`s_v_web_id=${cred.sVWebId}`);
    }
    cookieParts.push(`msToken=${msToken}`);

    const headers: Record<string, string> = { 'Cookie': cookieParts.join('; ') };
    for (const key of Object.keys(signed.headers)) {
      headers[key] = signed.headers[key];
    }
    return headers;
  }

  /** 拉取作者作品列表的一页（maxCursor 传 '0' 取第一页） */
  async fetchAuthorPosts(secUserId: string, maxCursor: string): Promise<AuthorPostsPage> {
    const cred = DouyinParser.credential;
    if (!cred || !cred.isValid()) {
      throw new ParseError(ParseErrorCode.PARSE_RULE_FAILED, '访客凭据缺失，请先获取凭据');
    }
    const uifid = this.resolveUifid();
    if (uifid.length === 0) {
      throw new ParseError(ParseErrorCode.PARSE_RULE_FAILED, '访客凭据已失效，请重新获取');
    }

    const msToken = genFalseMsToken();
    const signed = buildSignedPostUrl(secUserId, maxCursor, POST_PAGE_SIZE, msToken, uifid, UA_PC, 1920, 1080, 'Win32');
    const result = await this.httpGet(signed.url, this.buildHeaders(signed, uifid, msToken));
    console.info(`[SnapSaver] post list HTTP ${result.status} body=${result.body.length} cursor=${maxCursor}`);

    if (result.status === 403) {
      if (result.body.indexOf('Uifid') >= 0 || result.body.indexOf('Validate Error') >= 0) {
        throw new ParseError(ParseErrorCode.PARSE_RULE_FAILED, '访客凭据已失效，请重新获取');
      }
      throw new ParseError(ParseErrorCode.PARSE_RULE_FAILED, '被反爬拦截（HTTP 403）');
    }
    if (result.status !== 200 || result.body.length === 0) {
      throw new ParseError(ParseErrorCode.PARSE_RULE_FAILED, `接口异常（HTTP ${result.status}）`);
    }

    const json = DouyinParser.safeJson(result.body);
    if (!json) {
      throw new ParseError(ParseErrorCode.PARSE_RULE_FAILED, '返回内容不是有效 JSON');
    }
    const code = json['status_code'];
    if (typeof code === 'number' && code !== 0) {
      throw new ParseError(ParseErrorCode.PARSE_RULE_FAILED, `接口返回状态码 ${code}`);
    }

    const page = new AuthorPostsPage();
    const list = json['aweme_list'] as Object[];
    if (list && list.length > 0) {
      for (const raw of list) {
        const rec = asRecord(raw);
        if (!rec) {
          continue;
        }
        const post = DouyinParser.mapPost(rec);
        if (post) {
          page.items.push(post);
        }
      }
    }
    const more = json['has_more'];
    page.hasMore = typeof more === 'number' ? (more as number) === 1 : false;
    const cursor = json['max_cursor'];
    page.maxCursor = typeof cursor === 'number' ? (cursor as number).toString() : '0';
    return page;
  }

  /** 列表项映射：只取列表已带的数据，不再逐条请求 detail */
  private static mapPost(item: Record<string, Object>): AuthorPost | undefined {
    const id = item['aweme_id'] as string;
    if (!id) {
      return undefined;
    }
    const post = new AuthorPost();
    post.itemId = id;
    const desc = item['desc'] as string;
    post.title = desc ? desc : '';

    const createTime = item['create_time'];
    post.createTime = typeof createTime === 'number' ? createTime as number : 0;

    const images = item['images'] as Object[];
    if (images && images.length > 0) {
      post.type = MediaType.IMAGE_SET;
      for (const img of images) {
        const rec = asRecord(img);
        if (rec) {
          let url = firstHttpUrl(rec['url_list']);
          if (url.length === 0) {
            url = firstHttpUrl(rec['download_url_list']);
          }
          if (url.length > 0) {
            post.imageUrls.push(url);
          }
        }
      }
      if (post.imageUrls.length === 0) {
        return undefined;
      }
      post.coverUrl = post.imageUrls[0];
      return post;
    }

    post.type = MediaType.VIDEO;
    const video = asRecord(item['video']);
    if (!video) {
      return undefined;
    }
    const playAddr = asRecord(video['play_addr']);
    if (playAddr) {
      post.videoUrl = firstHttpUrl(playAddr['url_list']).replace('playwm', 'play');
      const cover = asRecord(video['cover']);
      if (cover) {
        post.coverUrl = firstHttpUrl(cover['url_list']);
      }
    }
    if (post.videoUrl.length === 0) {
      // 列表偶尔只给 uri：拼官方播放端点
      const bitRate = item['bit_rate'] as Object[];
      if (bitRate && bitRate.length > 0) {
        const first = asRecord(bitRate[0]);
        const inner = first ? asRecord(first['play_addr']) : undefined;
        const uri = inner ? inner['uri'] as string : '';
        if (uri && uri.length > 0) {
          post.videoUrl = `https://www.douyin.com/aweme/v1/play/?video_id=${uri}`;
        }
      }
    }
    const duration = video['duration'];
    post.durationMs = typeof duration === 'number' ? duration as number : 0;
    return post.videoUrl.length > 0 ? post : undefined;
  }

  private async parseByDetailApi(itemId: string, sourceUrl: string): Promise<ParsedMedia> {
    const cred = DouyinParser.credential;
    if (!cred || !cred.isValid()) {
      throw new ParseError(ParseErrorCode.PARSE_RULE_FAILED, '访客凭据缺失，请先获取凭据');
    }

    // uifid 必须是页面 SDK 铸造的真实值（本地随机生成会被网关以
    // "Validate Error" 拒绝），优先读 cookie jar 里的最新值
    const uifid: string = this.resolveUifid();
    if (uifid.length === 0) {
      throw new ParseError(ParseErrorCode.PARSE_RULE_FAILED, '访客凭据已失效，请重新获取');
    }

    const msToken = genFalseMsToken();
    const signed = buildSignedDetailUrl(
      itemId,
      msToken,
      uifid,
      UA_PC,
      1920,
      1080,
      'Win32'
    );
    const headers = this.buildHeaders(signed, uifid, msToken);

    // 走原生 http：WebView 页面里的 fetch 会被抖音自己的 Service Worker /
    // bdms 钩子改写（实测返回 status 0），而签名所需的 Cookie/UA 头在
    // 原生请求里可以显式传递（Node 实测该形态可拿回完整数据）
    const result = await this.httpGet(signed.url, headers);
    console.info(`[SnapSaver] detail HTTP ${result.status} body=${result.body.length}`);

    if (result.status === 403) {
      if (result.body.indexOf('Uifid') >= 0 || result.body.indexOf('Validate Error') >= 0) {
        throw new ParseError(ParseErrorCode.PARSE_RULE_FAILED, '访客凭据已失效，请重新获取');
      }
      throw new ParseError(ParseErrorCode.PARSE_RULE_FAILED, `被反爬拦截（HTTP 403）`);
    }
    if (result.status !== 200 || result.body.length === 0) {
      throw new ParseError(ParseErrorCode.PARSE_RULE_FAILED, `接口异常（HTTP ${result.status}）`);
    }

    const json = DouyinParser.safeJson(result.body);
    if (!json) {
      throw new ParseError(ParseErrorCode.PARSE_RULE_FAILED, '返回内容不是有效 JSON');
    }

    const detail = asRecord(json['aweme_detail']);
    if (!detail) {
      const sc = json['status_code'];
      if (typeof sc === 'number' && sc !== 0) {
        throw new ParseError(ParseErrorCode.PARSE_RULE_FAILED, `接口返回状态码 ${sc}`);
      }
      throw new ParseError(ParseErrorCode.PARSE_RULE_FAILED, '未返回作品数据');
    }

    return DouyinParser.mapDetail(detail, itemId, sourceUrl);
  }

  private static mapDetail(item: Record<string, Object>, itemId: string, sourceUrl: string): ParsedMedia {
    const media = new ParsedMedia();
    media.platform = '抖音';
    media.itemId = itemId;
    media.sourceUrl = sourceUrl;

    const desc = item['desc'] as string;
    media.title = desc ? desc : '';

    const author = asRecord(item['author']);
    if (author) {
      const nickname = author['nickname'] as string;
      media.author = nickname ? nickname : '';
      const secUid = author['sec_uid'] as string;
      media.authorSecUid = secUid ? secUid : '';
      const avatar = asRecord(author['avatar_thumb']);
      if (avatar) {
        media.authorAvatar = firstHttpUrl(avatar['url_list']);
      }
    }

    const awemeType = item['aweme_type'];
    const images = item['images'] as Object[];

    if (images && images.length > 0) {
      media.type = MediaType.IMAGE_SET;
      for (const img of images) {
        const rec = asRecord(img);
        if (rec) {
          let url = firstHttpUrl(rec['url_list']);
          if (url.length === 0) {
            url = firstHttpUrl(rec['download_url_list']);
          }
          if (url.length > 0) {
            media.imageUrls.push(url);
          }
        }
      }
      if (media.imageUrls.length === 0) {
        throw new ParseError(ParseErrorCode.PARSE_RULE_FAILED, '图集数据为空');
      }
      media.coverUrl = media.imageUrls[0];
    } else {
      media.type = MediaType.VIDEO;
      const video = asRecord(item['video']);
      if (video) {
        const playAddr = asRecord(video['play_addr']);
        if (playAddr) {
          const playUrl = firstHttpUrl(playAddr['url_list']);
          media.videoUrl = playUrl.replace('playwm', 'play');
        }
        const cover = asRecord(video['cover']);
        if (cover) {
          media.coverUrl = firstHttpUrl(cover['url_list']);
        }
        media.videoOptions = DouyinParser.extractRenditions(video, media.videoUrl);
      }
      if (media.videoUrl.length === 0) {
        const bitRate = item['bit_rate'] as Object[];
        if (bitRate && bitRate.length > 0) {
          const first = asRecord(bitRate[0]);
          if (first) {
            const innerPlay = asRecord(first['play_addr']);
            if (innerPlay) {
              const uri = innerPlay['uri'] as string;
              if (uri && uri.length > 0) {
                media.videoUrl = `https://www.douyin.com/aweme/v1/play/?video_id=${uri}`;
              }
            }
          }
        }
      }
      if (media.videoUrl.length === 0) {
        throw new ParseError(ParseErrorCode.PARSE_RULE_FAILED, '未获取到视频播放地址');
      }
    }

    return media;
  }

  /** 从 bit_rate 提取多档清晰度；label 取 gear_name 数字（adapt_720_1 → 720P），无档位时回退默认地址 */
  private static extractRenditions(video: Record<string, Object>, defaultUrl: string): VideoRendition[] {
    const options: VideoRendition[] = [];
    const seen: Set<string> = new Set<string>();
    const bitRate = video['bit_rate'] as Object[];
    if (bitRate && bitRate.length > 0) {
      for (const gear of bitRate) {
        const g = asRecord(gear);
        if (!g) {
          continue;
        }
        const addr = asRecord(g['play_addr']);
        if (!addr) {
          continue;
        }
        const url = firstHttpUrl(addr['url_list']).replace('playwm', 'play');
        if (url.length === 0) {
          continue;
        }
        const label = DouyinParser.renditionLabel(g, addr, video);
        if (label.length === 0 || seen.has(label)) {
          continue;
        }
        seen.add(label);
        const opt = new VideoRendition();
        opt.label = label;
        opt.url = url;
        options.push(opt);
      }
    }
    if (options.length === 0 && defaultUrl.length > 0) {
      const opt = new VideoRendition();
      opt.label = '默认';
      opt.url = defaultUrl;
      options.push(opt);
    }
    // 默认播放地址排最前（若在其中），其余按清晰度从高到低
    options.sort((a: VideoRendition, b: VideoRendition) => {
      const pa = DouyinParser.pNumber(a.label);
      const pb = DouyinParser.pNumber(b.label);
      return pb - pa;
    });
    for (let i = 0; i < options.length; i++) {
      if (options[i].url === defaultUrl) {
        const chosen = options[i];
        options.splice(i, 1);
        options.unshift(chosen);
        break;
      }
    }
    if (options.length > 0 && options[0].url !== defaultUrl && defaultUrl.length > 0) {
      const opt = new VideoRendition();
      opt.label = '默认';
      opt.url = defaultUrl;
      options.unshift(opt);
    }
    return options;
  }

  private static renditionLabel(gear: Record<string, Object>, addr: Record<string, Object>, video: Record<string, Object>): string {
    const gearName = gear['gear_name'] as string;
    if (typeof gearName === 'string' && gearName.length > 0) {
      const m = gearName.match(/(\d{3,4})/);
      if (m && m.length > 1) {
        return `${m[1]}P`;
      }
    }
    const h = DouyinParser.intValue(addr['height']) || DouyinParser.intValue(video['height']);
    const w = DouyinParser.intValue(addr['width']) || DouyinParser.intValue(video['width']);
    const short = Math.min(h || w || 0, w || h || 0);
    return short > 0 ? `${short}P` : '';
  }

  private static intValue(v: Object): number {
    return typeof v === 'number' ? v as number : 0;
  }

  private static pNumber(label: string): number {
    const m = label.match(/(\d+)/);
    return m && m.length > 1 ? parseInt(m[1]) : 0;
  }
}
