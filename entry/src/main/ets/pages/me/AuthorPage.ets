import { IdParam } from '../../common/AppNav';
import { appUi } from '../../common/AppUi';
import { AuthorRecord, AuthorRelation, VideoItem, videoKey } from '../../model/Video';
import { nasServer } from '../../service/NasServer';
import { PlayQueue } from '../../service/PlayQueue';
import { records } from '../../service/Records';
import { SearchHit, SearchScope, SearchSession } from '../../service/Search';
import { systemBridge } from '../../service/SystemBridge';
import { bulkToNas, bulkToPhone } from '../../components/media/BulkActions';
import { CoverWall, WallSelection } from '../../components/media/CoverWall';
import { openPlayerFrom } from '../../components/media/OpenPlayer';
import { WallSkeleton } from '../../components/media/Skeletons';
import { Haptics } from '../../components/motion/Haptics';
import {
  COLOR_BG,
  COLOR_FILL,
  COLOR_INK,
  COLOR_MUTED,
  FONT_HEADLINE,
  FONT_LABEL,
  FONT_TITLE_LARGE,
  PAGE_GUTTER
} from '../../components/Theme';
import { PlainButton, PrimaryButton, ToolButton } from '../../components/ui/Buttons';
import { EmptyView } from '../../components/ui/EmptyView';
import { SubHeader } from '../../components/ui/Headers';
import { BarAction, SELECTION_BAR_HEIGHT, SelectionBar } from '../../components/ui/SelectionBar';

@Builder
export function AuthorBuilder(_name: string, param: Object) {
  AuthorPage({ handle: (param as IdParam).id })
}

/** 作者：本机收录过的视频 */
@ComponentV2
struct AuthorPage {
  @Param handle: string = '';
  @Local private session: SearchSession = new SearchSession();
  @Local private selection: WallSelection = new WallSelection(false);
  @Local private started: boolean = false;
  @Local private sending: boolean = false;

  aboutToAppear(): void {
    this.session.search(`@${this.handle}`, SearchScope.AUTHOR, []);
    this.started = true;
  }

  @Computed
  get videos(): VideoItem[] {
    return this.session.hits.map((hit: SearchHit): VideoItem => hit.video);
  }

  private followed(): boolean {
    return records.relation(this.handle) === AuthorRelation.FOLLOW;
  }

  /** 保留作者原来的大小写；没有记录时用传入的账号 */
  private displayName(): string {
    const key: string = this.handle.toLowerCase();
    const known: AuthorRecord | undefined =
      records.follows.concat(records.blocks).find((item: AuthorRecord): boolean => item.handle === key);
    return known === undefined ? this.handle : known.displayHandle;
  }

  private async toNas(): Promise<void> {
    this.sending = true;
    if (await bulkToNas(this.selection.pick(this.videos))) {
      this.selection.leave();
    }
    this.sending = false;
  }

  @Builder
  profile() {
    Row({ space: 14 }) {
      Text(this.displayName().substring(0, 1).toUpperCase())
        .width(64)
        .height(64)
        .borderRadius(32)
        .fontSize(FONT_HEADLINE)
        .fontWeight(FontWeight.Bold)
        .fontColor(COLOR_INK)
        .textAlign(TextAlign.Center)
        .maxFontScale(1.3)
        .backgroundColor(COLOR_FILL)
      Column({ space: 4 }) {
        Text(`@${this.displayName()}`)
          .fontSize(FONT_TITLE_LARGE)
          .fontWeight(FontWeight.Bold)
          .fontColor(COLOR_INK)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.session.searching ? '正在查找收录的视频' : `本机收录 ${this.videos.length} 个视频`)
          .fontSize(FONT_LABEL)
          .fontColor(COLOR_MUTED)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
    .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER, top: 8 })

    Row({ space: 10 }) {
      Column() {
        if (this.followed()) {
          PlainButton({
            label: '已关注',
            onTap: () => {
              records.setRelation(this.handle, AuthorRelation.NONE);
            }
          })
        } else {
          PrimaryButton({
            label: '关注',
            onTap: () => {
              Haptics.pop();
              records.setRelation(this.handle, AuthorRelation.FOLLOW);
            }
          })
        }
      }
      .layoutWeight(1)

      Column() {
        PlainButton({
          label: '作者主页',
          onTap: () => {
            systemBridge.openLink(`https://x.com/${encodeURIComponent(this.displayName())}`);
          }
        })
      }
      .layoutWeight(1)
    }
    .width('100%')
    .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER, top: 16, bottom: 14 })
  }

  @Builder
  content() {
    if (this.videos.length > 0) {
      CoverWall({
        videos: this.videos,
        list: 'author',
        selection: this.selection,
        gap: appUi.bottomInset + (this.selection.active ? SELECTION_BAR_HEIGHT : 0),
        onPlay: (video: VideoItem, transitionId: string) => {
          const key: string = videoKey(video);
          const index: number = this.videos.findIndex((item: VideoItem): boolean => videoKey(item) === key);
          openPlayerFrom(PlayQueue.ofVideos(`@${this.displayName()}`, this.videos, Math.max(0, index)), transitionId);
        }
      })
    } else if (this.session.searching || !this.started) {
      WallSkeleton()
    } else {
      EmptyView({
        icon: $r('app.media.ic_film'),
        title: '还没有收录这位作者的视频',
        message: '在发现页浏览到的视频会自动收录，之后就能在这里看到。'
      })
    }
  }

  build() {
    NavDestination() {
      Stack({ alignContent: Alignment.Bottom }) {
        Column() {
          SubHeader({ title: '作者' }) {
            if (this.videos.length > 0 && !this.selection.active) {
              ToolButton({
                icon: $r('app.media.ic_select'),
                label: '批量选择',
                onTap: () => {
                  this.selection.enter('');
                }
              })
            }
          }
          this.profile()
          Column() {
            this.content()
          }
          .width('100%')
          .layoutWeight(1)
        }
        .width('100%')
        .height('100%')
        .padding({ top: appUi.topInset })

        if (this.selection.active) {
          SelectionBar({
            count: this.selection.keys.length,
            allChosen: this.selection.allOf(this.videos),
            onClose: () => {
              this.selection.leave();
            },
            onToggleAll: () => {
              this.selection.toggleAll(this.videos);
            }
          }) {
            if (nasServer.paired) {
              BarAction({
                icon: $r('app.media.ic_cloud_down'),
                label: '到 NAS',
                busy: this.sending,
                usable: this.selection.keys.length > 0 && !this.sending,
                onTap: () => {
                  this.toNas();
                }
              })
                .layoutWeight(1)
            }
            BarAction({
              icon: $r('app.media.ic_download'),
              label: '到手机',
              strong: true,
              usable: this.selection.keys.length > 0,
              onTap: () => {
                const videos: VideoItem[] = this.selection.pick(this.videos);
                this.selection.leave();
                bulkToPhone(videos);
              }
            })
              .layoutWeight(1)
          }
        }
      }
      .width('100%')
      .height('100%')
    }
    .hideTitleBar(true)
    .backgroundColor(COLOR_BG)
    .onBackPressed(() => {
      if (this.selection.active) {
        this.selection.leave();
        return true;
      }
      return false;
    })
  }
}
