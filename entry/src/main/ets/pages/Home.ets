import { router, window } from '@kit.ArkUI';
import { Context } from '@kit.AbilityKit';
import { PLATFORMS, PlatformInfo, PageParams,
  C_PRIMARY, C_PRIMARY_TINT, C_BG, C_CARD, C_BORDER,
  C_TEXT, C_TEXT_2, C_TEXT_3 } from '../common/Ui';
@Entry
@Component
struct Home {
  @State topInset: number = 0;
  @State bottomInset: number = 0;

  aboutToAppear(): void {
    this.loadInsets();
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

  private openPlatform(p: PlatformInfo): void {
    const params = new PageParams();
    params.platform = p.id;
    router.pushUrl({
      url: 'pages/Index',
      params: params
    });
  }

  @Builder
  PlatformTile(p: PlatformInfo) {
    Column({ space: 10 }) {
      Image(p.icon)
        .width(56)
        .height(56)
        .borderRadius(14)
        .objectFit(ImageFit.Cover)
      Text(p.name)
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor(p.available ? C_TEXT : C_TEXT_3)
      Text(p.subtitle)
        .fontSize(12)
        .fontColor(p.available ? C_PRIMARY : C_TEXT_3)
        .padding({ left: 8, right: 8, top: 3, bottom: 3 })
        .borderRadius(10)
        .backgroundColor(p.available ? C_PRIMARY_TINT : '#F0F2F4')
    }
    .width('100%')
    .padding({ top: 18, bottom: 16 })
    .backgroundColor(C_CARD)
    .borderRadius(16)
    .border({ width: 1, color: C_BORDER })
    .onClick(() => {
      this.openPlatform(p);
    })
  }

  @Builder
  GhostTile() {
    Column({ space: 10 }) {
      Text('…')
        .width(56)
        .height(56)
        .fontSize(24)
        .fontWeight(FontWeight.Bold)
        .fontColor(C_TEXT_3)
        .textAlign(TextAlign.Center)
        .borderRadius(14)
        .backgroundColor('#F0F2F4')
      Text('更多平台')
        .fontSize(15)
        .fontColor(C_TEXT_3)
      Text('敬请期待')
        .fontSize(12)
        .fontColor(C_TEXT_3)
        .padding({ left: 8, right: 8, top: 3, bottom: 3 })
        .borderRadius(10)
        .backgroundColor('#F0F2F4')
    }
    .width('100%')
    .padding({ top: 18, bottom: 16 })
    .backgroundColor('transparent')
    .borderRadius(16)
    .border({ width: 1, color: C_BORDER, style: BorderStyle.Dashed })
  }

  build() {
    Scroll() {
      Column({ space: 16 }) {
        // 头部
        Column({ space: 4 }) {
          Text('SnapSaver')
            .fontSize(24)
            .fontWeight(FontWeight.Bold)
            .fontColor(C_TEXT)
          Text('选择平台，解析并保存无水印视频 / 图集')
            .fontSize(14)
            .fontColor(C_TEXT_3)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .margin({ top: this.topInset > 0 ? this.topInset + 12 : 32 })

        Text('选择平台')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(C_TEXT_2)
          .width('100%')

        Column({ space: 12 }) {
          Row({ space: 12 }) {
            Column() {
              this.PlatformTile(PLATFORMS[0])
            }.layoutWeight(1)
            Column() {
              this.PlatformTile(PLATFORMS[1])
            }.layoutWeight(1)
          }
          .width('100%')
          .alignItems(VerticalAlign.Top)

          Row({ space: 12 }) {
            Column() {
              this.PlatformTile(PLATFORMS[2])
            }.layoutWeight(1)
            Column() {
              this.GhostTile()
            }.layoutWeight(1)
          }
          .width('100%')
          .alignItems(VerticalAlign.Top)
        }
        .width('100%')

        // 作者全部作品：粘贴任意一条链接，拉取该作者的完整作品列表
        Row({ space: 12 }) {
          Column({ space: 3 }) {
            Text('作者全部作品')
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor(C_TEXT)
            Text('粘贴一条链接，列出该作者全部作品，可搜索批量下载')
              .fontSize(12)
              .fontColor(C_TEXT_3)
              .maxLines(2)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Text('去查看')
            .fontSize(12)
            .fontColor(Color.White)
            .padding({ left: 12, right: 12, top: 7, bottom: 7 })
            .borderRadius(14)
            .backgroundColor(C_PRIMARY)
        }
        .width('100%')
        .padding(14)
        .backgroundColor(C_CARD)
        .borderRadius(16)
        .border({ width: 1, color: C_BORDER })
        .onClick(() => {
          const params = new PageParams();
          params.platform = 'douyin';
          params.authorMode = true;
          router.pushUrl({ url: 'pages/AuthorPosts', params: params });
        })

        Column({ space: 6 }) {
          Text('粘贴分享文案即可解析，保存到系统相册')
            .fontSize(13)
            .fontColor(C_TEXT_3)
          Text('更多平台持续接入中')
            .fontSize(13)
            .fontColor(C_TEXT_3)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Center)
        .margin({ top: 8 })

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
}
