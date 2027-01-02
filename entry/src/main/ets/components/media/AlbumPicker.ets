import { notices } from '../../common/Notices';
import { Album, LATER_ID } from '../../model/Library';
import { VideoItem } from '../../model/Video';
import { library } from '../../service/Library';
import { Haptics } from '../motion/Haptics';
import { RISE } from '../motion/Motion';
import { PAGE_GUTTER } from '../Theme';
import { PrimaryButton } from '../ui/Buttons';
import { FormField } from '../ui/Fields';
import { ActionRow, ChoiceRow } from '../ui/Rows';

/** 把视频加入合集，放在 SheetBody 里使用。单个视频可以来回勾选，多个视频只增加 */
@ComponentV2
export struct AlbumPicker {
  @Param @Require videos: VideoItem[];
  @Event onDone: () => void = () => {
  };
  @Local private naming: boolean = false;
  @Local private name: string = '';
  @Local private error: string = '';

  private albums(): Album[] {
    return library.albums.filter((album: Album): boolean => album.id !== LATER_ID);
  }

  private holdsAll(album: Album): boolean {
    return this.videos.length > 0 &&
      this.videos.every((video: VideoItem): boolean => library.contains(album.id, video));
  }

  private pick(album: Album): void {
    if (this.videos.length === 1) {
      library.toggle(album.id, this.videos[0]);
      return;
    }
    const missing: VideoItem[] = this.videos.filter((video: VideoItem): boolean => !library.contains(album.id, video));
    library.addAll(album.id, missing);
    notices.show(missing.length > 0 ? `已加入「${album.name}」${missing.length} 个` : '这些视频都已在合集里');
    this.onDone();
  }

  private createAndAdd(): void {
    const reason: string = library.createAlbum(this.name.trim(), this.videos);
    if (reason.length > 0) {
      this.error = reason;
      return;
    }
    Haptics.pop();
    notices.show(`已加入「${this.name.trim()}」`);
    this.onDone();
  }

  build() {
    Column() {
      if (this.naming) {
        Column({ space: 14 }) {
          FormField({
            label: '合集名称',
            value: this.name,
            placeholder: '例如：下饭',
            limit: 40,
            error: this.error,
            onInput: (value: string) => {
              this.name = value;
              this.error = '';
            },
            onDone: () => {
              this.createAndAdd();
            }
          })
          PrimaryButton({
            label: '创建并加入',
            usable: this.name.trim().length > 0,
            onTap: () => {
              this.createAndAdd();
            }
          })
        }
        .width('100%')
        .padding({ left: PAGE_GUTTER, right: PAGE_GUTTER, bottom: 6 })
        .transition(RISE)
      } else {
        ForEach(this.albums(), (album: Album) => {
          ChoiceRow({
            label: album.name,
            note: `${album.videos.length} 个视频`,
            chosen: this.holdsAll(album),
            onPick: () => {
              this.pick(album);
            }
          })
        }, (album: Album) => `${album.id}:${album.name}:${album.videos.length}`)
        ActionRow({
          icon: $r('app.media.ic_add'),
          label: '新建合集',
          onTap: () => {
            this.naming = true;
          }
        })
      }
    }
    .width('100%')
  }
}
