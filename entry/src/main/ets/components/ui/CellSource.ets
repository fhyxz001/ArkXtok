import { ListSource } from './ListSource';

/** 列表里的一格。界面读取 value，key 直接作为 LazyForEach 的键 */
@ObservedV2
export class Cell<T> {
  readonly key: string;
  @Trace value: T;

  constructor(key: string, value: T) {
    this.key = key;
    this.value = value;
  }
}

/**
 * 内容会变的列表用这个数据源：同一项的内容变化时原位更新 Cell.value，
 * 只刷新用到它的组件，不会整项重建、重放出现动画。
 */
export class CellSource<T> extends ListSource<Cell<T>> {
  private readonly itemKey: (item: T) => string;

  /** itemKey 只用来认出是不是同一项，不要把会变的内容放进去 */
  constructor(itemKey: (item: T) => string) {
    super((cell: Cell<T>): string => cell.key);
    this.itemKey = itemKey;
  }

  /** 换成新的列表。重复的键只保留第一个，LazyForEach 不允许重复 */
  update(next: T[]): void {
    const known: Map<string, Cell<T>> = new Map<string, Cell<T>>();
    for (const cell of this.all()) {
      known.set(cell.key, cell);
    }
    const used: Set<string> = new Set<string>();
    const cells: Cell<T>[] = [];
    for (const item of next) {
      const key: string = this.itemKey(item);
      if (used.has(key)) {
        continue;
      }
      used.add(key);
      const cell: Cell<T> | undefined = known.get(key);
      if (cell === undefined) {
        cells.push(new Cell<T>(key, item));
      } else {
        cell.value = item;
        cells.push(cell);
      }
    }
    this.replace(cells);
  }
}
