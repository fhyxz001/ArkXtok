/**
 * 搜索的拆词、匹配与排序。纯逻辑，不依赖系统 Kit。
 */
export interface SearchText {
  title: string;
  author: string;
  /** 文件名、路径与 ID 等 */
  extra: string;
}

/** 拆成关键词，用于匹配与高亮 */
export function searchTerms(query: string): string[] {
  const out: string[] = [];
  for (const part of query.trim().split(new RegExp('\\s+'))) {
    const word: string = part.startsWith('@') ? part.substring(1) : part;
    if (word.length > 0 && !out.includes(word)) {
      out.push(word);
    }
  }
  return out;
}

/** 全部关键词都要命中，可以分别命中不同字段 */
export function matchesTerms(text: SearchText, terms: string[]): boolean {
  const all: string = `${text.title}\n${text.author}\n${text.extra}`.toLowerCase();
  return terms.every((term: string): boolean => all.includes(term.toLowerCase()));
}

/** 返回排序后的下标：作者或标题完全相同 → 开头相同 → 标题包含 → 其他；同级保持原有顺序 */
export function rankHits(items: SearchText[], query: string): number[] {
  const wanted: string = query.trim().replace(new RegExp('^@'), '').toLowerCase();
  const scores: number[] = items.map((item: SearchText): number => {
    const title: string = item.title.toLowerCase();
    const author: string = item.author.toLowerCase();
    if (title === wanted || author === wanted) {
      return 0;
    }
    if (title.startsWith(wanted) || author.startsWith(wanted)) {
      return 1;
    }
    return title.includes(wanted) ? 2 : 3;
  });
  const order: number[] = items.map((_item: SearchText, index: number): number => index);
  return order.sort((a: number, b: number): number => scores[a] - scores[b] || a - b);
}
