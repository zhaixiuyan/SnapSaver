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
  coverUrl: string = '';
  itemId: string = '';
  sourceUrl: string = '';
  videoUrl: string = '';
  videoOptions: VideoRendition[] = [];
  imageUrls: string[] = [];
}
