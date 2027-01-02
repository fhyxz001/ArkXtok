import { IdParam } from '../../common/AppNav';
import { appUi } from '../../common/AppUi';
import { formatRelativeSeconds } from '../../common/Format';
import { AuthorRecord, AuthorRelation, VideoRecord } from '../../model/Video';
import { PlayQueue } from '../../service/PlayQueue';
import { Records, records } from '../../service/Records';
import { openPlayerFrom } from '../../components/media/OpenPlayer';
import { ListSkeleton } from '../../components/media/Skeletons';
import { coverId } from '../../components/media/VideoCard';
import { VideoRow } from '../../components/media/VideoRow';
import { staggerRise } from '../../components/motion/Motion';
import { SlideTabs } from '../../components/motion/SlideTabs';
import { COLOR_BG, PAGE_GUTTER } from '../../components/Theme';
import { PrimaryButton, TextAction } from '../../components/ui/Buttons';
import { EmptyView } from '../../components/ui/EmptyView';
import { FormField } from '../../components/ui/Fields';
import { SubHeader } from '../../components/ui/Headers';
import { Cell, CellSource } from '../../components/ui/CellSource';
import { AuthorRow } from './MePanels';

const TABS: string[] = ['不感兴趣', '屏蔽的作者'];
const TAB_BLOCKED: number = 1;

@Builder
export function RecordsBuilder(_name: string, param: Object) {
  RecordsPage({ kind: (param as IdParam).id })
}

/** 被隐藏的视频与屏蔽的作者，都可以随时恢复 */
@ComponentV2
struct RecordsPage {
  /** 'blocked' 直接打开屏蔽列表，其余打开不感兴趣 */
  @Param kind: string = '';
  @Local private store: Records = records;
  @Local private tab: number = 0;
  @Local private handle: string = '';
  @Local private error: string = '';
  private source: CellSource<VideoRecord> =
    new CellSource<VideoRecord>((record: VideoRecord): string => record.video.id);

  aboutToAppear(): void {
    this.tab = this.kind === 'blocked' ? TAB_BLOCKED : 0;
    this.onIgnored();
  }

  @Monitor('store.ignored')
  onIgnored(): void {
    this.source.update(this.store.ignored);
  }

  private block(): void {
    const text: string = this.handle.trim();
    const name: string = text.startsWith('@') ? text.substring(1) : text;
    if (!new RegExp('^[A-Za-z0-9_.-]{1,40}$').test(name)) {
      this.error = '账号只能包含字母、数字和下划线';
      return;
    }
    records.setRelation(name, AuthorRelation.BLOCK);
    this.handle = '';
    this.getUIContext().getFocusController().clearFocus();
  }

  @Builder
  ignoredList() {
    List({ space: 8 }) {
      LazyForEach(this.source, (cell: Cell<VideoRecord>, index: number) => {
        ListItem() {
          VideoRow({
            video: cell.value.video,
            list: 'ignored',
            caption: `隐藏于 ${formatRelativeSeconds(cell.value.updatedAt, Date.now())}`,
            onPlay: () => {
              openPlayerFrom(PlayQueue.ofVideos('不感兴趣', [cell.value.video], 0), coverId('ignored', cell.value.video));
            }
          }) {
            TextAction({
              label: '恢复',
              hint: '恢复显示这个视频',
              onTap: () => {
                records.restoreIgnored(cell.value.video);
              }
            })
          }
        }
        .transition(index < 8 ? staggerRise(index) : TransitionEffect.IDENTITY)
      }, (cell: Cell<VideoRecord>) => cell.key)
    }
    .width('100%')
    .height('100%')
    .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER, top: 8 })
    .contentEndOffset(appUi.bottomInset + 16)
    .scrollBar(BarState.Off)
    .cachedCount(4)
  }

  @Builder
  blockedList() {
    Row({ space: 10 }) {
      Column() {
        FormField({
          label: '',
          value: this.handle,
          placeholder: '输入要屏蔽的作者账号',
          error: this.error,
          limit: 41,
          onInput: (value: string) => {
            this.handle = value;
            this.error = '';
          },
          onDone: () => {
            this.block();
          }
        })
      }
      .layoutWeight(1)

      Column() {
        PrimaryButton({
          label: '屏蔽',
          wide: false,
          usable: this.handle.trim().length > 0,
          onTap: () => {
            this.block();
          }
        })
      }
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER, top: 10, bottom: 6 })

    Column() {
      if (this.store.blocks.length > 0) {
        List() {
          ForEach(this.store.blocks, (author: AuthorRecord, index: number) => {
            ListItem() {
              AuthorRow({ author: author })
            }
            .transition(staggerRise(index))
          }, (author: AuthorRecord) => `${author.handle}:${author.updatedAt}`)
        }
        .width('100%')
        .height('100%')
        .contentEndOffset(appUi.bottomInset + 16)
        .scrollBar(BarState.Off)
      } else {
        EmptyView({
          icon: $r('app.media.ic_people'),
          title: '没有屏蔽的作者',
          message: '屏蔽后，这位作者的视频不会再出现在列表里。'
        })
      }
    }
    .width('100%')
    .layoutWeight(1)
  }

  build() {
    NavDestination() {
      Column() {
        SubHeader({ title: '隐藏与屏蔽' })
        SlideTabs({
          labels: TABS,
          active: this.tab,
          centered: true,
          onPick: (index: number) => {
            this.tab = index;
          }
        })
        Column() {
          if (this.tab === TAB_BLOCKED) {
            this.blockedList()
          } else if (this.store.ignored.length > 0) {
            this.ignoredList()
          } else if (!this.store.loaded) {
            ListSkeleton()
          } else {
            EmptyView({
              icon: $r('app.media.ic_eye_off'),
              title: '没有隐藏的视频',
              message: '在视频菜单里标记「不感兴趣」后，可以在这里恢复。'
            })
          }
        }
        .width('100%')
        .layoutWeight(1)
      }
      .width('100%')
      .height('100%')
      .padding({ top: appUi.topInset })
    }
    .hideTitleBar(true)
    .backgroundColor(COLOR_BG)
  }
}
