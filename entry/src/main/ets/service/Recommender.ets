/**
 * 本机推荐。默认关闭；只在手机上学习，不上传。排序规则与 Xtok 一致。
 */
import { asObject, JsonObject, readNumber, textList } from '../common/Json';
import { PrefStore } from '../data/Prefs';
import { AuthorScore, Interests, rankVideos, signalInterest } from '../model/Interests';
import { VideoFlags, VideoItem } from '../model/Video';
import { records } from './Records';
import { settings } from './Settings';

@ObservedV2
export class Recommender {
  @Trace enabled: boolean = false;
  /** 有可清除的学习数据 */
  @Trace hasLearned: boolean = false;
  private interests: Interests = { authors: [], finished: [] };
  private readonly store: PrefStore = new PrefStore('arkxtok_recommend');
  /** 同一次启动内顺序稳定 */
  private readonly seed: number = Math.floor(Math.random() * 1000000);

  load(): void {
    this.enabled = this.store.flag('enabled', false);
    const source: JsonObject | null = asObject(this.store.json('profile'));
    if (source !== null) {
      const authors: JsonObject | null = asObject(source['authors']);
      this.interests = {
        authors: authors === null ? [] : Object.keys(authors).slice(0, 500)
          .map((key: string): AuthorScore => ({ handle: key, score: readNumber(authors, key, 0) })),
        finished: textList(source['finished']).slice(0, 500)
      };
    }
    this.refresh();
  }

  setEnabled(value: boolean): void {
    this.enabled = value;
    this.store.put('enabled', value);
    this.store.save();
  }

  /** 只清除学习到的偏好，不影响喜欢、合集与关注 */
  clear(): void {
    this.interests = { authors: [], finished: [] };
    this.store.remove('profile');
    this.store.save();
    this.refresh();
  }

  /** 快速划过（播放不足 2 秒且不足 10%）时由播放器调用。喜欢、收藏、下载、看完由各服务自动反馈 */
  skipped(video: VideoItem): void {
    this.signal(video, -1, false);
  }

  /** 供各服务使用 */
  signal(video: VideoItem, weight: number, completed: boolean): void {
    if (!this.enabled || settings.incognito) {
      return;
    }
    this.interests = signalInterest(this.interests, video, weight, completed);
    const authors: Record<string, Object> = {};
    for (const item of this.interests.authors) {
      authors[item.handle] = item.score;
    }
    const out: Record<string, Object> = { 'authors': authors, 'finished': this.interests.finished };
    this.store.put('profile', JSON.stringify(out));
    this.store.save();
    this.refresh();
  }

  rank(items: VideoItem[]): VideoItem[] {
    const active: Interests = this.enabled && !settings.incognito ? this.interests : { authors: [], finished: [] };
    return rankVideos(items, active, this.seed, Date.now(), (v: VideoItem): VideoFlags => records.flags(v));
  }

  private refresh(): void {
    this.hasLearned = this.interests.authors.length > 0 || this.interests.finished.length > 0;
  }
}

export const recommender: Recommender = new Recommender();