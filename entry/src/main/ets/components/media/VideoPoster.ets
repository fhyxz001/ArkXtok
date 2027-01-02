import { localVideos } from '../../service/LocalVideos';
import { nasFiles } from '../../service/NasFiles';
import { posters } from '../../service/Posters';
import { videoKey, VideoItem, VideoOrigin } from '../../model/Video';
import { DUR_NORMAL, EASE_OUT } from '../motion/Motion';
import { COLOR_WHITE_68, VIDEO_PLACEHOLDER } from '../Theme';

/** 已经显示过的封面 */
interface ShownPoster {
  address: string;
  /** 宽 / 高 */
  ratio: number;
}

/** 共享元素过渡和播放器首帧前的画面要用，只在内存里 */
const shownPosters: Map<string, ShownPoster> = new Map<string, ShownPoster>();

/** 封面的真实宽高比；0 表示还没加载过 */
export function posterRatio(video: VideoItem): number {
  const poster: ShownPoster | undefined = shownPosters.get(videoKey(video));
  return poster === undefined ? 0 : poster.ratio;
}

/** 最近一次成功显示的封面地址，包括为本地与 NAS 文件现截的封面；没有则为空字符串 */
export function posterAddress(video: VideoItem): string {
  const poster: ShownPoster | undefined = shownPosters.get(videoKey(video));
  return poster === undefined ? '' : poster.address;
}

/**
 * 视频封面，铺满外层给出的尺寸。没有封面的本地与 NAS 文件会自动截取一帧。
 * 加载完成前显示深色占位，出图后淡入，列表快速滚动时不会闪白。
 */
@ComponentV2
export struct VideoPoster {
  @Param @Require video: VideoItem;
  /** 占位图标大小；很小的封面传 0 不显示 */
  @Param markSize: number = 28;
  /** 封面的宽高比，瀑布流据此决定卡片高度 */
  @Event onRatio: (ratio: number) => void = () => {
  };
  @Local private thumb: string = '';
  @Local private shown: boolean = false;

  aboutToAppear(): void {
    this.loadThumb();
  }

  @Monitor('video')
  onVideoChange(): void {
    if (this.address().length === 0) {
      this.shown = false;
    }
    this.loadThumb();
  }

  /** 可以直接交给 Image 的地址 */
  private address(): string {
    return this.video.poster.length > 0 && !posters.needsFetch(this.video.poster) ? this.video.poster : this.thumb;
  }

  /** 现截或经代理取来的封面；不需要时返回空字符串 */
  private async prepare(video: VideoItem): Promise<string> {
    if (video.poster.length > 0) {
      return posters.needsFetch(video.poster) ? await posters.load(video.poster) : '';
    }
    if (video.origin === VideoOrigin.LOCAL) {
      return await localVideos.thumbnail(video);
    }
    return video.origin === VideoOrigin.NAS_FILE ? await nasFiles.thumbnail(video) : '';
  }

  private async loadThumb(): Promise<void> {
    const video: VideoItem = this.video;
    try {
      const uri: string = await this.prepare(video);
      // 等待期间可能已经换成另一条视频。
      if (videoKey(video) === videoKey(this.video)) {
        this.thumb = uri;
      }
    } catch (e) {
      // 取不到封面时保留占位。
    }
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      if (this.markSize > 0 && !this.shown) {
        Image($r('app.media.ic_play_line'))
          .width(this.markSize)
          .height(this.markSize)
          .fillColor(COLOR_WHITE_68)
          .opacity(0.5)
      }
      if (this.address().length > 0) {
        Image(this.address())
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
          .autoResize(true)
          .draggable(false)
          .opacity(this.shown ? 1 : 0)
          .animation({ duration: DUR_NORMAL, curve: EASE_OUT })
          .onComplete((event) => {
            this.shown = true;
            if (event !== undefined && event.width > 0 && event.height > 0) {
              shownPosters.set(videoKey(this.video), {
                address: this.address(),
                ratio: event.width / event.height
              });
              this.onRatio(event.width / event.height);
            }
          })
          .onError(() => {
            this.shown = false;
          })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(VIDEO_PLACEHOLDER)
  }
}
