import { appNav, Routes } from '../../common/AppNav';
import { appUi } from '../../common/AppUi';
import { notices } from '../../common/Notices';
import { Recommender, recommender } from '../../service/Recommender';
import { records } from '../../service/Records';
import { settings } from '../../service/Settings';
import { COLOR_BG, COLOR_DANGER, PAGE_GUTTER } from '../../components/Theme';
import { confirmAction } from '../../components/ui/Dialogs';
import { SubHeader } from '../../components/ui/Headers';
import { ActionRow, NoteText, SettingsGroup, SwitchRow } from '../../components/ui/Rows';

@Builder
export function PreferencesBuilder() {
  PreferencesPage()
}

/** 推荐偏好：本机学习、隐藏的视频与屏蔽的作者 */
@ComponentV2
struct PreferencesPage {
  @Local private learner: Recommender = recommender;

  private clear(): void {
    confirmAction(this.getUIContext(), {
      title: '清除推荐偏好？',
      message: '会清除这台手机学到的偏好，不影响喜欢、关注和观看历史。继续开启学习时会重新积累。',
      actionLabel: '清除',
      danger: true
    }, () => {
      recommender.clear();
      notices.show('推荐偏好已清除');
    });
  }

  build() {
    NavDestination() {
      Column() {
        SubHeader({ title: '推荐偏好' })
        Scroll() {
          Column({ space: 12 }) {
            SettingsGroup({ title: '推荐' }) {
              SwitchRow({
                icon: $r('app.media.ic_sparkle'),
                label: '在本机学习偏好',
                note: settings.incognito ? '无痕模式下暂停学习' : '让首页推荐更合口味，不上传任何观看记录',
                checked: this.learner.enabled,
                onToggle: (next: boolean) => {
                  recommender.setEnabled(next);
                }
              })
              if (this.learner.hasLearned) {
                ActionRow({
                  icon: $r('app.media.ic_clean'),
                  label: '清除推荐偏好',
                  ink: COLOR_DANGER,
                  onTap: () => {
                    this.clear();
                  }
                })
              }
            }
            SettingsGroup({ title: '不想看到的' }) {
              ActionRow({
                icon: $r('app.media.ic_eye_off'),
                label: '不感兴趣的视频',
                detail: `${records.ignored.length} 个`,
                arrow: true,
                onTap: () => {
                  appNav.openWithId(Routes.RECORDS, 'ignored');
                }
              })
              ActionRow({
                icon: $r('app.media.ic_block'),
                label: '屏蔽的作者',
                detail: `${records.blocks.length} 位`,
                arrow: true,
                onTap: () => {
                  appNav.openWithId(Routes.RECORDS, 'blocked');
                }
              })
            }
            NoteText({ text: '喜欢、收藏、下载、看完和快速划过都会影响推荐。发现页的榜单顺序不受影响。' })
          }
          .width('100%')
          .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER, top: 6, bottom: appUi.bottomInset + 24 })
        }
        .width('100%')
        .layoutWeight(1)
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
      }
      .width('100%')
      .height('100%')
      .padding({ top: appUi.topInset })
    }
    .hideTitleBar(true)
    .backgroundColor(COLOR_BG)
  }
}
