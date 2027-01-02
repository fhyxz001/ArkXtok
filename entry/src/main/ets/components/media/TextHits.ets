/** 一段文字，hit 为 true 时高亮 */
export interface TextPiece {
  text: string;
  hit: boolean;
}

/** 按关键词切分文字，忽略大小写；重叠的命中合并成一段。纯逻辑 */
export function splitHits(text: string, words: string[]): TextPiece[] {
  const lower: string = text.toLowerCase();
  const marks: boolean[] = new Array<boolean>(text.length).fill(false);
  // 少数文字转小写后长度会变，位置对不上时放弃高亮。
  if (lower.length === text.length) {
    for (const word of words) {
      const key: string = word.toLowerCase();
      let from: number = key.length > 0 ? lower.indexOf(key) : -1;
      while (from >= 0) {
        marks.fill(true, from, from + key.length);
        from = lower.indexOf(key, from + 1);
      }
    }
  }
  const pieces: TextPiece[] = [];
  let start: number = 0;
  for (let i = 1; i <= text.length; i++) {
    if (i === text.length || marks[i] !== marks[start]) {
      pieces.push({ text: text.substring(start, i), hit: marks[start] });
      start = i;
    }
  }
  return pieces;
}
