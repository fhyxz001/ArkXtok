import { nasFiles } from '../../service/NasFiles';
import { RISE } from '../motion/Motion';
import { COLOR_MUTED, FONT_LABEL, PAGE_GUTTER } from '../Theme';
import { TextAction } from '../ui/Buttons';

/** NAS 文件长任务（扫描、缓存、保存、归档）的进度条目；空闲时不占位置 */
@ComponentV2
export struct BusyRow {
  build() {
    Column() {
      if (nasFiles.busy.length > 0) {
        Row({ space: 10 }) {
          LoadingProgress()
            .width(20)
            .height(20)
            .color(COLOR_MUTED)
          Text(nasFiles.busy)
            .fontSize(FONT_LABEL)
            .fontColor(COLOR_MUTED)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          TextAction({
            label: '停止',
            onTap: () => {
              nasFiles.cancelBusy();
            }
          })
        }
        .width('100%')
        .padding({ left: PAGE_GUTTER, right: 4 })
        .transition(RISE)
      }
    }
    .width('100%')
  }
}
