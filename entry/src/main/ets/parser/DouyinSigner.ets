/**
 * 抖音 Web 端簽名器（ArkTS 移植）。
 * 算法來源：Douyin_TikTok_Download_API（Evil0ctal，Apache-2.0），
 * 包含 a_bogus（bdms.js 逆向）與 x-secsdk-web-signature（secsdk 逆向）。
 */

const SALT: string = 'dhzx';
const FORTNIGHT_EPOCH_MS: number = 1721836800000;
const PAGE_ID: number = 6241;
const AID: number = 6383;
const PAYLOAD_KEY: number = 0xD3;
const ENV_FLAGS: number = 1;
const DETECT_FLAGS: number = 14;
const NR_FLAGS: number = 0x21;
const TRIPWIRE_LOCKED: number = 3;
const CALL_BUCKET: number = 6;
const HEADER_MAGIC: number[] = [3, 82];
const SDK_VERSION: number[] = [1, 0, 1, 0];
const NOISE_MASKS: number[] = [0x91, 0x42, 0x2C];
const DATA_MASKS: number[] = [0x6E, 0xBD, 0xD3];
const TRIPWIRE_SET: number = 0xB2;
const TRIPWIRE_FREE: number = 0x4D;

const ALPHABET_S3: string = 'ckdp1h4ZKsUB80/Mfvw36XIgR25+WQAlEi7NLboqYTOPuzmFjJnryx9HVGDaStCe';
const ALPHABET_S4: string = 'Dkdpgh2ZmsQB80/MfvV36XI1R45-WUAlEixNLwoqYTOPuzKFjJnry79HbGcaStCe';

// FIELD_ORDER：五十個純量欄位的固定排列
const FIELD_ORDER: string[] = [
  'L34', 'L44', 'L56', 'L61', 'L73', 'L29', 'L70', 'L45', 'L35', 'L49',
  'L38', 'L66', 'L51', 'L68', 'L28', 'L48', 'L64', 'L47', 'L30', 'L71',
  'L26', 'L55', 'L31', 'L69', 'L59', 'L40', 'L62', 'L63', 'L27', 'L72',
  'L41', 'L74', 'L57', 'L52', 'L42', 'L39', 'L33', 'L67', 'L53', 'L43',
  'L65', 'L46', 'L36', 'L24', 'L60', 'L32', 'L79', 'L80', 'L84', 'L85'
];

const WEBSIGN_SALT: string = 'A96D855A08C0A9707F8BEF0D9A527E4E';

const SM3_IV: number[] = [
  0x7380166F, 0x4914B2B9, 0x172442D7, 0xDA8A0600,
  0xA96F30BC, 0x163138AA, 0xE38DEE4D, 0xB0FB0E4E
];

function rotl(v: number, b: number): number {
  b = b % 32;
  return ((v << b) | (v >>> (32 - b))) >>> 0;
}

class Sm3 {
  static digestBytes(data: number[]): number[] {
    const bitLen: number = data.length * 8;
    const padded: number[] = data.slice();
    padded.push(0x80);
    while (padded.length % 64 !== 56) {
      padded.push(0);
    }
    // 長度 8 bytes big-endian（長度以 bit 計，JS number 足夠）
    const hi: number = Math.floor(bitLen / 0x100000000);
    const lo: number = bitLen >>> 0;
    padded.push((hi >>> 24) & 0xFF, (hi >>> 16) & 0xFF, (hi >>> 8) & 0xFF, hi & 0xFF);
    padded.push((lo >>> 24) & 0xFF, (lo >>> 16) & 0xFF, (lo >>> 8) & 0xFF, lo & 0xFF);

    let state: number[] = SM3_IV.slice();
    for (let off: number = 0; off < padded.length; off += 64) {
      state = Sm3.compress(state, padded.slice(off, off + 64));
    }
    const out: number[] = [];
    for (const word of state) {
      out.push((word >>> 24) & 0xFF, (word >>> 16) & 0xFF, (word >>> 8) & 0xFF, word & 0xFF);
    }
    return out;
  }

  private static compress(state: number[], block: number[]): number[] {
    const w: number[] = new Array<number>(68);
    for (let i: number = 0; i < 16; i++) {
      w[i] = (((block[i * 4] << 24) | (block[i * 4 + 1] << 16) | (block[i * 4 + 2] << 8) | block[i * 4 + 3])) >>> 0;
    }
    for (let i: number = 16; i < 68; i++) {
      let x: number = (w[i - 16] ^ w[i - 9] ^ rotl(w[i - 3], 15)) >>> 0;
      x = (x ^ rotl(x, 15) ^ rotl(x, 23)) >>> 0;
      w[i] = (x ^ rotl(w[i - 13], 7) ^ w[i - 6]) >>> 0;
    }
    const w1: number[] = new Array<number>(64);
    for (let i: number = 0; i < 64; i++) {
      w1[i] = (w[i] ^ w[i + 4]) >>> 0;
    }

    let a: number = state[0], b: number = state[1], c: number = state[2], d: number = state[3];
    let e: number = state[4], f: number = state[5], g: number = state[6], h: number = state[7];
    for (let j: number = 0; j < 64; j++) {
      const t: number = j < 16 ? 0x79CC4519 : 0x7A879D8A;
      const ss1: number = rotl((rotl(a, 12) + e + rotl(t, j)) >>> 0, 7);
      const ss2: number = (ss1 ^ rotl(a, 12)) >>> 0;
      const ff: number = j < 16 ? (a ^ b ^ c) >>> 0 : ((a & b) | (a & c) | (b & c)) >>> 0;
      const gg: number = j < 16 ? (e ^ f ^ g) >>> 0 : ((e & f) | ((~e >>> 0) & g)) >>> 0;
      const tt1: number = (ff + d + ss2 + w1[j]) >>> 0;
      const tt2: number = (gg + h + ss1 + w[j]) >>> 0;
      d = c;
      c = rotl(b, 9);
      b = a;
      a = tt1;
      h = g;
      g = rotl(f, 19);
      f = e;
      e = (tt2 ^ rotl(tt2, 9) ^ rotl(tt2, 17)) >>> 0;
    }
    const next: number[] = [a, b, c, d, e, f, g, h];
    const out: number[] = [];
    for (let i: number = 0; i < 8; i++) {
      out[i] = (state[i] ^ next[i]) >>> 0;
    }
    return out;
  }
}

function sm3Array(data: number[] | string): number[] {
  if (typeof data === 'string') {
    return Sm3.digestBytes(utf8Bytes(data));
  }
  return Sm3.digestBytes(data);
}

function digestOf(text: string): number[] {
  return sm3Array(sm3Array(text + SALT));
}

/** JS 字串轉 bytes：每個 UTF-16 code unit，<=0xFF 佔 1 byte，否則 big-endian 2 bytes */
function jsBytes(text: string): number[] {
  const out: number[] = [];
  for (let i: number = 0; i < text.length; i++) {
    const code: number = text.charCodeAt(i);
    if (code & 0xFF00) {
      out.push((code >>> 8) & 0xFF);
    }
    out.push(code & 0xFF);
  }
  return out;
}

function utf8Bytes(text: string): number[] {
  const out: number[] = [];
  for (let i: number = 0; i < text.length; i++) {
    let code: number = text.charCodeAt(i);
    if (code >= 0xD800 && code <= 0xDBFF && i + 1 < text.length) {
      const next: number = text.charCodeAt(i + 1);
      if (next >= 0xDC00 && next <= 0xDFFF) {
        code = 0x10000 + ((code - 0xD800) << 10) + (next - 0xDC00);
        i++;
      }
    }
    if (code < 0x80) {
      out.push(code);
    } else if (code < 0x800) {
      out.push(0xC0 | (code >>> 6), 0x80 | (code & 0x3F));
    } else if (code < 0x10000) {
      out.push(0xE0 | (code >>> 12), 0x80 | ((code >>> 6) & 0x3F), 0x80 | (code & 0x3F));
    } else {
      out.push(0xF0 | (code >>> 18), 0x80 | ((code >>> 12) & 0x3F), 0x80 | ((code >>> 6) & 0x3F), 0x80 | (code & 0x3F));
    }
  }
  return out;
}

function bytesToString(bytes: number[]): string {
  const CHUNK: number = 4096;
  let out: string = '';
  for (let i: number = 0; i < bytes.length; i += CHUNK) {
    const slice: number[] = bytes.slice(i, i + CHUNK);
    out += String.fromCharCode(...slice);
  }
  return out;
}

/** 抖音魔改 RC4：S-box 降序初始化、金鑰排程含乘法 */
function dyRc4(key: number[], data: number[]): number[] {
  const box: number[] = new Array<number>(256);
  for (let i: number = 0; i < 256; i++) {
    box[255 - i] = i;
  }
  let j: number = 0;
  for (let i: number = 0; i < 256; i++) {
    j = (j * box[i] + j + key[i % key.length]) % 256;
    const tmp: number = box[i];
    box[i] = box[j];
    box[j] = tmp;
  }
  const out: number[] = new Array<number>(data.length);
  let i2: number = 0, j2: number = 0;
  for (let n: number = 0; n < data.length; n++) {
    i2 = (i2 + 1) % 256;
    j2 = (j2 + box[i2]) % 256;
    const tmp: number = box[i2];
    box[i2] = box[j2];
    box[j2] = tmp;
    out[n] = data[n] ^ box[(box[i2] + box[j2]) % 256];
  }
  return out;
}

function dyBase64(data: number[], table: string): string {
  let out: string = '';
  for (let off: number = 0; off < data.length; off += 3) {
    const chunk: number[] = data.slice(off, off + 3);
    let block: number = 0;
    for (let k: number = 0; k < 3; k++) {
      block = (block << 8) | (k < chunk.length ? chunk[k] : 0);
    }
    const digits: number[] = [(block >>> 18) & 0x3F, (block >>> 12) & 0x3F, (block >>> 6) & 0x3F, block & 0x3F];
    const take: number = chunk.length + 1;
    for (let k: number = 0; k < take; k++) {
      out += table.charAt(digits[k]);
    }
  }
  while (out.length % 4 !== 0) {
    out += '=';
  }
  return out;
}

function leBytes(value: number, count: number): number[] {
  const out: number[] = [];
  for (let i: number = 0; i < count; i++) {
    out.push(Math.floor(value / Math.pow(256, i)) & 0xFF);
  }
  return out;
}

function canary(digest: number[], offset: number, sentinel: number, fallback: number): number {
  for (let i: number = offset; i < digest.length; i++) {
    if (digest[i] !== sentinel) {
      return digest[i];
    }
  }
  return fallback;
}

function familyOf(ua: string): number {
  const lower: string = ua.toLowerCase();
  if (lower.indexOf('edg') >= 0) {
    return 125;
  }
  if (lower.indexOf('huawei') >= 0) {
    return 170;
  }
  if (lower.indexOf('firefox') >= 0) {
    return 40;
  }
  if (lower.indexOf('chrome') >= 0) {
    return 0;
  }
  if (lower.indexOf('safari') >= 0) {
    return 81;
  }
  return 210;
}

function maskPair(pair: number[], low?: number, high?: number): number[] {
  const noise: number = (Math.random() * 65535) >>> 0;
  const lowB: number = (low === undefined ? (noise & 0xFF) : (low & 0xFF)) >>> 0;
  const highB: number = (high === undefined ? ((noise >>> 8) & 0xFF) : (high & 0xFF)) >>> 0;
  return [
    ((lowB & 0xAA) | (pair[0] & 0x55)) >>> 0,
    ((lowB & 0x55) | (pair[0] & 0xAA)) >>> 0,
    ((highB & 0xAA) | (pair[1] & 0x55)) >>> 0,
    ((highB & 0x55) | (pair[1] & 0xAA)) >>> 0
  ];
}

function probeNoise(): number {
  const v: number = (Math.random() * 240) >>> 0;
  return v > 109 ? v + (v % 2) + 1 : v;
}

function tripwireNoise(): number {
  return (((Math.random() * 255) >>> 0) & TRIPWIRE_FREE) | TRIPWIRE_SET;
}

function headerNoise(ua: string): number {
  return (familyOf(ua) + ((Math.random() * 40) >>> 0)) & 0xFF;
}

/** 三個 body bytes + 一個噪聲 byte → 四個 carrier bytes */
function expandNoise(body: number[]): number[] {
  const out: number[] = [];
  for (let off: number = 0; off < body.length; off += 3) {
    const g0: number = body[off];
    const g1: number = body[off + 1];
    const g2: number = body[off + 2];
    if (g1 === undefined || g2 === undefined) {
      out.push(g0);
      if (g1 !== undefined && g1 !== 0) {
        out.push(g1);
      }
      continue;
    }
    const noise: number = ((Math.random() * 1000) >>> 0) & 0xFF;
    out.push(((noise & NOISE_MASKS[0]) | (g0 & DATA_MASKS[0])) >>> 0);
    out.push(((noise & NOISE_MASKS[1]) | (g1 & DATA_MASKS[1])) >>> 0);
    out.push(((noise & NOISE_MASKS[2]) | (g2 & DATA_MASKS[2])) >>> 0);
    out.push(((g0 & NOISE_MASKS[0]) | (g1 & NOISE_MASKS[1]) | (g2 & NOISE_MASKS[2])) >>> 0);
  }
  return out;
}

export class ABogus {
  private userAgent: string;
  private browserInfo: string;

  constructor(userAgent: string, browserInfo: string) {
    this.userAgent = userAgent;
    this.browserInfo = browserInfo;
  }

  /** 計算 a_bogus；query 為「即將發送的 query string（不含 a_bogus 自身）」 */
  getValue(query: string, body: string, nowMs: number): string {
    const now: number = nowMs;
    const ink: number = now - 1;
    const fortnights: number = Math.floor((now - FORTNIGHT_EPOCH_MS) / (1000 * 60 * 60 * 24 * 14));
    const infoBytes: number[] = jsBytes(this.browserInfo);
    const tailBytes: number[] = jsBytes(((now + 3) & 0xFF).toString() + ',');

    const fields: Map<string, number> = new Map<string, number>();
    fields.set('L24', 41);
    fields.set('L26', fortnights);
    fields.set('L27', CALL_BUCKET);
    fields.set('L28', 3);
    fields.set('L35', ENV_FLAGS & 0xFF);
    fields.set('L36', (ENV_FLAGS >>> 8) & 0xFF);
    fields.set('L38', NR_FLAGS & 0xFF);
    fields.set('L39', (NR_FLAGS >>> 8) & 0xFF);
    fields.set('L66', TRIPWIRE_LOCKED);
    fields.set('L79', infoBytes.length & 0xFF);
    fields.set('L80', (infoBytes.length >>> 8) & 0xFF);
    fields.set('L84', tailBytes.length & 0xFF);
    fields.set('L85', (tailBytes.length >>> 8) & 0xFF);
    leBytes(now, 6).forEach((v: number, i: number) => fields.set('L' + (29 + i), v));
    leBytes(DETECT_FLAGS, 4).forEach((v: number, i: number) => fields.set('L' + (44 + i), v));
    [0, 0, 0, 0].forEach((v: number, i: number) => fields.set('L' + (40 + i), v));
    leBytes(ink, 6).forEach((v: number, i: number) => fields.set('L' + (60 + i), v));
    leBytes(PAGE_ID, 4).forEach((v: number, i: number) => fields.set('L' + (67 + i), v));
    leBytes(AID, 4).forEach((v: number, i: number) => fields.set('L' + (71 + i), v));

    const queryDigest: number[] = digestOf(query);
    const bodyDigest: number[] = digestOf(body);
    const uaDigest: number[] = this.userAgentDigest();

    // query: (9,18) → L48,L49,L51；canary (3,11,12)
    fields.set('L48', queryDigest[9]);
    fields.set('L49', queryDigest[18]);
    fields.set('L51', canary(queryDigest, 3, 11, 12));
    // body: (10,19) → L52,L53,L55；canary (4,8,9)
    fields.set('L52', bodyDigest[10]);
    fields.set('L53', bodyDigest[19]);
    fields.set('L55', canary(bodyDigest, 4, 8, 9));
    // user_agent: (11,21) → L56,L57,L59；canary (5,12,13)
    fields.set('L56', uaDigest[11]);
    fields.set('L57', uaDigest[21]);
    fields.set('L59', canary(uaDigest, 5, 12, 13));

    const version: number[] = maskPair([SDK_VERSION[0], SDK_VERSION[1]])
      .concat(maskPair([SDK_VERSION[2], SDK_VERSION[3]], probeNoise(), tripwireNoise()));

    let checksum: number = 0;
    for (const b of version) {
      checksum = (checksum ^ b) >>> 0;
    }
    for (const name of FIELD_ORDER) {
      checksum = (checksum ^ (fields.get(name) ?? 0)) >>> 0;
    }

    const bodyBytes: number[] = [];
    for (const name of FIELD_ORDER) {
      bodyBytes.push(fields.get(name) ?? 0);
    }
    bodyBytes.push(...infoBytes);
    bodyBytes.push(...tailBytes);
    bodyBytes.push(checksum);

    const header: number[] = maskPair([HEADER_MAGIC[0], HEADER_MAGIC[1]], undefined, headerNoise(this.userAgent));
    const frame: number[] = expandNoise(bodyBytes);
    const sealed: number[] = dyRc4([PAYLOAD_KEY], version.concat(frame));
    return dyBase64(header.concat(sealed), ALPHABET_S4);
  }

  /** 第三條雜湊鏈：RC4(User-Agent) → s3 base64 → 一次 SM3 */
  private userAgentDigest(): number[] {
    const key: number[] = [Math.floor(ENV_FLAGS / 256) & 0xFF, ENV_FLAGS % 256, DETECT_FLAGS % 256];
    const uaBytes: number[] = jsBytes(this.userAgent.trim()).map((b: number) => b & 0xFF);
    const sealed: number[] = dyRc4(key, uaBytes);
    const encoded: string = dyBase64(sealed, ALPHABET_S3);
    return sm3Array(encoded);
  }
}

// ---------------- MD5（RFC 1321） ----------------

const MD5_S: number[] = [
  7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22,
  5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20,
  4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23,
  6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21
];

const MD5_K: number[] = (() => {
  const k: number[] = [];
  for (let i: number = 0; i < 64; i++) {
    k.push(Math.floor(Math.abs(Math.sin(i + 1)) * 4294967296) >>> 0);
  }
  return k;
})();

function md5Hex(input: string): string {
  const bytes: number[] = utf8Bytes(input);
  const bitLen: number = bytes.length * 8;
  bytes.push(0x80);
  while (bytes.length % 64 !== 56) {
    bytes.push(0);
  }
  const hi: number = Math.floor(bitLen / 0x100000000) >>> 0;
  const lo: number = bitLen >>> 0;
  bytes.push(lo & 0xFF, (lo >>> 8) & 0xFF, (lo >>> 16) & 0xFF, (lo >>> 24) & 0xFF);
  bytes.push(hi & 0xFF, (hi >>> 8) & 0xFF, (hi >>> 16) & 0xFF, (hi >>> 24) & 0xFF);

  let a0: number = 0x67452301, b0: number = 0xEFCDAB89, c0: number = 0x98BADCFE, d0: number = 0x10325476;

  for (let off: number = 0; off < bytes.length; off += 64) {
    const m: number[] = [];
    for (let i: number = 0; i < 16; i++) {
      const p: number = off + i * 4;
      m.push((bytes[p] | (bytes[p + 1] << 8) | (bytes[p + 2] << 16) | (bytes[p + 3] << 24)) >>> 0);
    }
    let a: number = a0, b: number = b0, c: number = c0, d: number = d0;
    for (let i: number = 0; i < 64; i++) {
      let f: number = 0;
      let g: number = 0;
      if (i < 16) {
        f = ((b & c) | (~b & d)) >>> 0;
        g = i;
      } else if (i < 32) {
        f = ((d & b) | (~d & c)) >>> 0;
        g = (5 * i + 1) % 16;
      } else if (i < 48) {
        f = (b ^ c ^ d) >>> 0;
        g = (3 * i + 5) % 16;
      } else {
        f = (c ^ (b | ~d)) >>> 0;
        g = (7 * i) % 16;
      }
      const tmp: number = d;
      d = c;
      c = b;
      const sum: number = (a + f + MD5_K[i] + m[g]) >>> 0;
      b = (b + ((sum << MD5_S[i]) | (sum >>> (32 - MD5_S[i])))) >>> 0;
      a = tmp;
    }
    a0 = (a0 + a) >>> 0;
    b0 = (b0 + b) >>> 0;
    c0 = (c0 + c) >>> 0;
    d0 = (d0 + d) >>> 0;
  }

  const words: number[] = [a0, b0, c0, d0];
  let hex: string = '';
  for (const w of words) {
    for (let i: number = 0; i < 4; i++) {
      const byte: number = (w >>> (i * 8)) & 0xFF;
      hex += byte.toString(16).padStart(2, '0');
    }
  }
  return hex;
}

// ---------------- 編碼工具 ----------------

/** Python urllib.parse.quote_plus（safe=''）：保留 A-Za-z0-9_.-~，空格→'+' */
function quotePlus(text: string): string {
  return encodeURIComponent(text).replace(/%20/g, '+');
}

/** quote(safe='*-._')：保留 A-Za-z0-9_.-~*-._，其餘 %XX（含空格→%20） */
function quoteWeb(text: string): string {
  return encodeURIComponent(text)
    .replace(/!/g, '%21')
    .replace(/'/g, '%27')
    .replace(/\(/g, '%28')
    .replace(/\)/g, '%29')
    .replace(/\*/g, '%2A')
    .replace(/~/g, '%7E');
}

function unquote(text: string): string {
  try {
    return decodeURIComponent(text);
  } catch (e) {
    return text;
  }
}

export interface SignedRequest {
  url: string;
  headers: Record<string, string>;
}

/** 由 1920x1080 螢幕推導九段幾何字串（inner|outer|avail|screen|platform） */
export function browserInfoFromScreen(width: number, height: number, platform: string): string {
  const availH: number = Math.max(height - 48, 1);
  const innerH: number = Math.max(availH - 85, 1);
  return [width, innerH, width, availH, width, availH, width, height, platform].join('|');
}

export function buildBrowserInfo(width: number, height: number, platform: string): string {
  return browserInfoFromScreen(width, height, platform);
}

/** 每個 web 接口共用的基礎參數（順序即簽名順序，勿隨意調整） */
function baseParams(screenWidth: number, screenHeight: number): [string, string][] {
  return [
    ['device_platform', 'webapp'],
    ['aid', '6383'],
    ['channel', 'channel_pc_web'],
    ['pc_client_type', '1'],
    ['version_code', '290100'],
    ['version_name', '29.1.0'],
    ['cookie_enabled', 'true'],
    ['screen_width', screenWidth.toString()],
    ['screen_height', screenHeight.toString()],
    ['browser_language', 'zh-CN'],
    ['browser_platform', 'Win32'],
    ['browser_name', 'Chrome'],
    ['browser_version', '135.0.0.0'],
    ['browser_online', 'true'],
    ['engine_name', 'Blink'],
    ['engine_version', '135.0.0.0'],
    ['os_name', 'Windows'],
    ['os_version', '10'],
    ['cpu_core_num', '20'],
    ['device_memory', '8'],
    ['platform', 'PC'],
    ['downlink', '10'],
    ['effective_type', '4g'],
    ['round_trip_time', '0'],
    ['update_version_code', '170400']
  ];
}

/** 對任意 web 接口參數做兩層簽名，拼出最終 URL 與請求頭
 * apiPath 形如 'aweme/detail'，最終 URL 為 /aweme/v1/web/<apiPath>/ */
function signWebQuery(
  params: [string, string][],
  apiPath: string,
  uifid: string,
  userAgent: string,
  screenWidth: number,
  screenHeight: number,
  platformName: string
): SignedRequest {
  // 第一層：a_bogus（對 quote_plus 後的完整 query 簽名）
  const queryParts: string[] = params.map((p: [string, string]) => `${p[0]}=${quotePlus(p[1])}`);
  const query: string = queryParts.join('&');
  const browserInfo: string = browserInfoFromScreen(screenWidth, screenHeight, platformName);
  const bogus: string = new ABogus(userAgent, browserInfo).getValue(query, '', Date.now());
  const withAbogus: string = `${query}&a_bogus=${encodeURIComponent(bogus)}`;

  // 第二層：x-secsdk-web-signature（對重新序列化的 pairs 做 md5）
  const pairs: [string, string][] = [];
  for (const part of withAbogus.split('&')) {
    if (part.length === 0) {
      continue;
    }
    const idx: number = part.indexOf('=');
    if (idx < 0) {
      pairs.push([unquote(part), '']);
    } else {
      pairs.push([unquote(part.slice(0, idx)), unquote(part.slice(idx + 1))]);
    }
  }
  pairs.push(['uifid', uifid]);
  const stamp: string = Math.floor(Date.now() / 1000).toString();
  pairs.push(['timestamp', stamp]);

  const wsQuery: string = pairs.map((p: [string, string]) => `${quoteWeb(p[0])}=${quoteWeb(p[1])}`).join('&');
  const signature: string = md5Hex(`${uifid}_${stamp}_${WEBSIGN_SALT}_${wsQuery}`);
  const finalQuery: string = `${wsQuery}&x-secsdk-web-signature=${signature}`;

  return {
    url: `https://www.douyin.com/aweme/v1/web/${apiPath}/?${finalQuery}`,
    headers: {
      'uifid': uifid,
      'x-secsdk-web-signature': signature,
      'x-secsdk-web-expire': stamp
    }
  };
}

/** 構造 detail 接口完整帶簽名 URL 與請求頭 */
export function buildSignedDetailUrl(
  itemId: string,
  msToken: string,
  uifid: string,
  userAgent: string,
  screenWidth: number,
  screenHeight: number,
  platformName: string
): SignedRequest {
  const params: [string, string][] = baseParams(screenWidth, screenHeight);
  params.push(['aweme_id', itemId]);
  params.push(['msToken', msToken]);
  return signWebQuery(params, 'aweme/detail', uifid, userAgent, screenWidth, screenHeight, platformName);
}

/** 構造「作者作品列表」接口（/aweme/v1/web/aweme/post/）的簽名 URL
 * maxCursor 為上一頁返回的 max_cursor（首頁傳 '0'） */
export function buildSignedPostUrl(
  secUserId: string,
  maxCursor: string,
  count: number,
  msToken: string,
  uifid: string,
  userAgent: string,
  screenWidth: number,
  screenHeight: number,
  platformName: string
): SignedRequest {
  const params: [string, string][] = baseParams(screenWidth, screenHeight);
  params.push(['sec_user_id', secUserId]);
  params.push(['max_cursor', maxCursor]);
  params.push(['count', count.toString()]);
  params.push(['publish_video_strategy_type', '2']);
  params.push(['from_user_page', '1']);
  params.push(['locate_query', 'false']);
  params.push(['need_time_list', '1']);
  params.push(['show_live_replay_strategy', '1']);
  params.push(['time_list_query', '0']);
  params.push(['pc_libra_divert', 'Windows']);
  params.push(['whale_cut_token', '']);
  params.push(['msToken', msToken]);
  return signWebQuery(params, 'aweme/post', uifid, userAgent, screenWidth, screenHeight, platformName);
}

/** 生成 fake msToken（126 位隨機 + "=="） */
export function genFalseMsToken(): string {
  const alphabet: string = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+-';
  let token: string = '';
  for (let i: number = 0; i < 126; i++) {
    token += alphabet.charAt((Math.random() * alphabet.length) >>> 0);
  }
  return token + '==';
}
