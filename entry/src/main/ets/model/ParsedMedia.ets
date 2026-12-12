export enum MediaType {
  VIDEO = 'video',
  IMAGE_SET = 'image_set'
}

/** 一档清晰度：label 如 "1080P"，url 为该档独立播放地址 */
export class VideoRendition {
  label: string = '';
  url: string = '';
}

export class ParsedMedia {
  platform: string = '';
  type: MediaType = MediaType.VIDEO;
  title: string = '';
  author: string = '';
  authorAvatar: string = '';
  /** 作者 sec_uid：作品列表接口（aweme/post）的入参，来自 detail 的 author.sec_uid */
  authorSecUid: string = '';
  coverUrl: string = '';
  itemId: string = '';
  sourceUrl: string = '';
  videoUrl: string = '';
  videoOptions: VideoRendition[] = [];
  imageUrls: string[] = [];
}

/** 作者作品列表中的一项（来自 aweme/post 接口，直接带下载地址，无需再调 detail） */
export class AuthorPost {
  itemId: string = '';
  title: string = '';
  coverUrl: string = '';
  type: MediaType = MediaType.VIDEO;
  /** 默认档播放地址（无水印流） */
  videoUrl: string = '';
  imageUrls: string[] = [];
  /** 时长（毫秒），图集为 0 */
  durationMs: number = 0;
  /** 发布时间（秒），用于列表展示 */
  createTime: number = 0;
}

/** 作品列表的一页 */
export class AuthorPostsPage {
  items: AuthorPost[] = [];
  hasMore: boolean = false;
  /** 下一页游标；hasMore 为 false 时无意义 */
  maxCursor: string = '0';
}
