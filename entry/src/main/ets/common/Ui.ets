/** 全局设计令牌：品牌青绿 + 中性灰阶，4/8dp 间距节奏 */
export const C_PRIMARY: string = '#00A88F';
export const C_PRIMARY_TINT: string = '#E0F4F0';
export const C_BG: string = '#F5F7F8';
export const C_CARD: string = '#FFFFFF';
export const C_FIELD: string = '#F3F5F7';
export const C_BORDER: string = '#ECF0F1';
export const C_TEXT: string = '#1F2429';
export const C_TEXT_2: string = '#5C6773';
export const C_TEXT_3: string = '#98A2AB';
export const C_ERROR: string = '#D93843';
export const C_ERROR_BG: string = '#FCEDEE';

/** 平台定义：首页宫格与解析页共用 */
export class PlatformInfo {
  id: string = '';
  name: string = '';
  icon: ResourceStr = '';
  available: boolean = false;
  subtitle: string = '';
  /** 该平台是否支持"作者作品列表"模式 */
  authorMode: boolean = false;
}

export const PLATFORMS: PlatformInfo[] = createPlatforms();

/** 是否支持"作者作品列表"模式（目前仅抖音） */
export function supportsAuthorMode(id: string): boolean {
  return id === 'douyin';
}

function createPlatforms(): PlatformInfo[] {
  const douyin = new PlatformInfo();
  douyin.id = 'douyin';
  douyin.name = '抖音';
  douyin.icon = $r('app.media.ic_douyin');
  douyin.available = true;
  douyin.subtitle = '支持解析与保存';
  douyin.authorMode = true;

  const xigua = new PlatformInfo();
  xigua.id = 'xigua';
  xigua.name = '西瓜视频';
  xigua.icon = $r('app.media.ic_xigua');
  xigua.available = false;
  xigua.subtitle = '即将上线';

  const bilibili = new PlatformInfo();
  bilibili.id = 'bilibili';
  bilibili.name = '哔哩哔哩';
  bilibili.icon = $r('app.media.ic_bilibili');
  bilibili.available = false;
  bilibili.subtitle = '即将上线';

  return [douyin, xigua, bilibili];
}

export function platformName(id: string): string {
  for (const p of PLATFORMS) {
    if (p.id === id) {
      return p.name;
    }
  }
  return '抖音';
}

export function platformAvailable(id: string): boolean {
  for (const p of PLATFORMS) {
    if (p.id === id) {
      return p.available;
    }
  }
  return false;
}

export function platformIcon(id: string): ResourceStr {
  for (const p of PLATFORMS) {
    if (p.id === id) {
      return p.icon;
    }
  }
  return PLATFORMS[0].icon;
}

/** 首页 → 解析页的路由参数 */
export class PageParams {
  platform: string = 'douyin';
  /** 为 true 时解析页直接进入"作者作品列表"模式（粘贴链接后拉取该链接作者的全部作品） */
  authorMode: boolean = false;
}
