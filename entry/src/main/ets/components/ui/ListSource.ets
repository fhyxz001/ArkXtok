/**
 * LazyForEach 的数据源。replace() 只通知真正变化的部分：
 * 追加只通知新增，删除只通知被删的行，其余情况整体重载（key 不变的子项会被复用）。
 */
export class ListSource<T> implements IDataSource {
  private items: T[] = [];
  private listeners: DataChangeListener[] = [];
  private readonly keyOf: (item: T) => string;

  /** keyOf 必须与 LazyForEach 的 key 一致；内容变化需要刷新时，key 里要带上变化的字段 */
  constructor(keyOf: (item: T) => string) {
    this.keyOf = keyOf;
  }

  totalCount(): number {
    return this.items.length;
  }

  getData(index: number): T {
    return this.items[index];
  }

  all(): T[] {
    return this.items;
  }

  registerDataChangeListener(listener: DataChangeListener): void {
    if (!this.listeners.includes(listener)) {
      this.listeners.push(listener);
    }
  }

  unregisterDataChangeListener(listener: DataChangeListener): void {
    const index: number = this.listeners.indexOf(listener);
    if (index >= 0) {
      this.listeners.splice(index, 1);
    }
  }

  replace(next: T[]): void {
    const before: string[] = this.items.map((item: T): string => this.keyOf(item));
    const after: string[] = next.map((item: T): string => this.keyOf(item));
    if (before.length === 0 || after.length === 0) {
      if (before.length !== after.length) {
        this.reload(next);
      }
      return;
    }
    if (after.length >= before.length && before.every((key: string, index: number): boolean => key === after[index])) {
      this.items = next.slice(0, before.length);
      for (let i = before.length; i < next.length; i++) {
        this.items.push(next[i]);
        this.emitAdd(i);
      }
      return;
    }
    const removed: number[] = ListSource.removedIndexes(before, after);
    if (removed.length > 0 && removed.length <= 20) {
      for (let i = removed.length - 1; i >= 0; i--) {
        this.items.splice(removed[i], 1);
        this.emitDelete(removed[i]);
      }
      this.items = next.slice();
      return;
    }
    this.reload(next);
  }

  private reload(next: T[]): void {
    this.items = next.slice();
    for (const listener of this.listeners) {
      listener.onDataReloaded();
    }
  }

  private emitAdd(index: number): void {
    for (const listener of this.listeners) {
      listener.onDataAdd(index);
    }
  }

  private emitDelete(index: number): void {
    for (const listener of this.listeners) {
      listener.onDataDelete(index);
    }
  }

  /** after 是 before 去掉若干项时返回被去掉的下标（升序），否则返回空数组 */
  private static removedIndexes(before: string[], after: string[]): number[] {
    if (after.length >= before.length) {
      return [];
    }
    const removed: number[] = [];
    let cursor: number = 0;
    for (let i = 0; i < before.length; i++) {
      if (cursor < after.length && before[i] === after[cursor]) {
        cursor++;
      } else {
        removed.push(i);
      }
    }
    return cursor === after.length ? removed : [];
  }
}
