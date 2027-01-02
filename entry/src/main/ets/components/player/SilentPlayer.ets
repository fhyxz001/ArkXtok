import { VideoFit } from '../../model/Prefs';
import { PlayableSource } from '../../service/Playback';
import { BoxSize, fitBox } from './logic/PlayerLayout';
import { EngineListener, SurfaceController, VideoEngine } from './VideoEngine';

/** 预览只关心首帧与失败 */
class PreviewListener implements EngineListener {
  private readonly frame: () => void;
  private readonly fail: () => void;

  constructor(frame: () => void, fail: () => void) {
    this.frame = frame;
    this.fail = fail;
  }

  onReady(): void {
  }

  onFrame(): void {
    this.frame();
  }

  onFailed(_code: number): void {
    this.fail();
  }

  onInterrupted(): void {
    this.fail();
  }

  onTime(_positionMs: number): void {
  }

  onDuration(_durationMs: number): void {
  }

  onBuffered(_bufferedMs: number): void {
  }

  onSeeked(_positionMs: number): void {
  }

  onBuffering(_active: boolean): void {
  }

  onLooped(): void {
  }

  onEnded(): void {
  }

  onResumeAllowed(): void {
  }
}

/**
 * 封面动态预览用的最小播放器：静音、循环、裁剪填满，出现即播放，消失时释放。
 * source 交给它之后由它负责关闭，调用方不需要再 release()（重复调用也没有副作用）。
 * 换片请换一个 key 重新创建组件。
 */
@ComponentV2
export struct SilentPlayer {
  @Param @Require source: PlayableSource;
  /** 0 ~ 1，变化时定位到对应比例；-1 表示不动 */
  @Param seekTo: number = -1;
  @Event onFirstFrame: () => void = () => {
  };
  @Event onFailed: () => void = () => {
  };
  @Local private engine: VideoEngine = new VideoEngine();
  @Local private boxWidth: number = 0;
  @Local private boxHeight: number = 0;
  private controller: SurfaceController = new SurfaceController((surfaceId: string) => {
    this.engine.setSurface(surfaceId);
  }, (surfaceId: string) => {
    this.engine.clearSurface(surfaceId);
  });

  aboutToAppear(): void {
    this.engine.listener = new PreviewListener(() => {
      this.onFirstFrame();
    }, () => {
      this.onFailed();
    });
    this.engine.setMuted(true);
    this.engine.setLoop(true);
    this.engine.setPlaying(true);
    this.engine.load(this.source, 0);
  }

  aboutToDisappear(): void {
    this.engine.release();
  }

  @Monitor('seekTo')
  onSeek(): void {
    if (this.seekTo >= 0 && this.engine.durationMs > 0) {
      this.engine.seek(Math.floor(Math.min(1, this.seekTo) * this.engine.durationMs));
    }
  }

  private picture(): BoxSize {
    return fitBox(VideoFit.CROP, this.boxWidth, this.boxHeight, this.engine.videoWidth, this.engine.videoHeight);
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      if (this.boxWidth > 0) {
        XComponent({ type: XComponentType.SURFACE, controller: this.controller })
          .width(this.picture().width)
          .height(this.picture().height)
      }
    }
    .width('100%')
    .height('100%')
    .clip(true)
    .hitTestBehavior(HitTestMode.None)
    .accessibilityLevel('no-hide-descendants')
    .onSizeChange((_before: SizeOptions, after: SizeOptions) => {
      this.boxWidth = Number(after.width);
      this.boxHeight = Number(after.height);
    })
  }
}
