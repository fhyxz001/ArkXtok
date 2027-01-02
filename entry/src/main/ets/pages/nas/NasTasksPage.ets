import { IdParam } from '../../common/AppNav';
import { appUi } from '../../common/AppUi';
import { COLOR_BG } from '../../components/Theme';
import { SubHeader } from '../../components/ui/Headers';
import { NasTaskList } from '../download/NasTaskList';

@Builder
export function NasTasksBuilder(_name: string, param: Object | null) {
  NasTasksPage({ focusId: param instanceof IdParam ? param.id : '' })
}

/** NAS 下载任务。列表与下载中心的 NAS 页相同 */
@ComponentV2
struct NasTasksPage {
  @Param focusId: string = '';
  /** 打开播放器或其他页面时停止轮询 */
  @Local private visible: boolean = true;

  build() {
    NavDestination() {
      Column() {
        SubHeader({ title: 'NAS 下载任务' })
        Column() {
          NasTaskList({
            active: this.visible && appUi.foreground,
            gap: appUi.bottomInset,
            focusId: this.focusId
          })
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
    .onShown(() => {
      this.visible = true;
    })
    .onHidden(() => {
      this.visible = false;
    })
  }
}
