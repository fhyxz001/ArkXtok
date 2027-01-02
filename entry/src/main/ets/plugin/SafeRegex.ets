/**
 * 线性时间的正则引擎，专门执行插件里的表达式。
 *
 * 系统自带的正则是回溯实现，恶意或写坏的表达式（如 (a+)+$）能让主线程卡死，而且无法中断。
 * 这里把表达式编译成状态机，所有分支同步前进，耗时只与「文本长度 × 表达式长度」成正比。
 *
 * 支持：字面量、. 、字符类、\d \w \s \b 及其取反、^ $、分组、(?:)、|、* + ? {m,n} 与惰性版本，标志 i、s。
 * 不支持：前后查找、反向引用、命名分组。写了会在导入时报错。
 * 纯逻辑，不依赖系统 Kit。
 */
import { AppError, ErrorKind } from '../common/AppError';

const MAX_PATTERN: number = 600;
const MAX_PROGRAM: number = 4000;
const MAX_REPEAT: number = 1000;
const MAX_GROUPS: number = 20;
/** 单次匹配的步数上限，正常页面远低于此值 */
const MAX_STEPS: number = 40000000;
const INFINITE: number = -1;

export interface SafeMatch {
  index: number;
  end: number;
  /** groups[0] 是整段匹配；未参与匹配的分组为空字符串 */
  groups: string[];
}

/** 一组字符范围 */
class CharSet {
  private readonly ranges: number[] = [];
  private negated: boolean = false;
  private ascii: boolean[] = [];

  add(from: number, to: number): void {
    this.ranges.push(from);
    this.ranges.push(to);
  }

  addSet(other: CharSet): void {
    if (!other.negated) {
      for (const value of other.ranges) {
        this.ranges.push(value);
      }
      return;
    }
    // 取反的子集（如 [\S\n] 里的 \S）展开成补集。
    const pairs: number[][] = [];
    for (let i = 0; i < other.ranges.length; i += 2) {
      pairs.push([other.ranges[i], other.ranges[i + 1]]);
    }
    pairs.sort((a: number[], b: number[]): number => a[0] - b[0]);
    let next: number = 0;
    for (const pair of pairs) {
      if (pair[0] > next) {
        this.add(next, pair[0] - 1);
      }
      next = Math.max(next, pair[1] + 1);
    }
    if (next <= 0xffff) {
      this.add(next, 0xffff);
    }
  }

  invert(): void {
    this.negated = !this.negated;
  }

  /** 构造完成后调用一次：处理忽略大小写并缓存 ASCII 结果 */
  seal(ignoreCase: boolean): void {
    if (ignoreCase) {
      const count: number = this.ranges.length;
      for (let i = 0; i < count; i += 2) {
        this.addOverlap(this.ranges[i], this.ranges[i + 1], 65, 90, 32);
        this.addOverlap(this.ranges[i], this.ranges[i + 1], 97, 122, -32);
      }
    }
    const table: boolean[] = [];
    for (let code = 0; code < 128; code++) {
      table.push(this.inRanges(code) !== this.negated);
    }
    this.ascii = table;
  }

  has(code: number): boolean {
    return code < 128 ? this.ascii[code] : this.inRanges(code) !== this.negated;
  }

  private addOverlap(from: number, to: number, low: number, high: number, shift: number): void {
    const start: number = Math.max(from, low);
    const end: number = Math.min(to, high);
    if (start <= end) {
      this.add(start + shift, end + shift);
    }
  }

  private inRanges(code: number): boolean {
    for (let i = 0; i < this.ranges.length; i += 2) {
      if (code >= this.ranges[i] && code <= this.ranges[i + 1]) {
        return true;
      }
    }
    return false;
  }
}

enum NodeType {
  EMPTY,
  CHAR,
  SET,
  SEQUENCE,
  CHOICE,
  GROUP,
  REPEAT,
  START,
  END,
  WORD,
  NOT_WORD
}

class RegexNode {
  readonly type: NodeType;
  children: RegexNode[] = [];
  set: CharSet | null = null;
  /** CHAR 的字符码 */
  code: number = 0;
  /** GROUP 的编号；-1 表示不捕获 */
  group: number = -1;
  min: number = 0;
  max: number = 0;
  greedy: boolean = true;

  constructor(type: NodeType) {
    this.type = type;
  }

  /** 可能匹配空字符串 */
  nullable(): boolean {
    if (this.type === NodeType.CHAR || this.type === NodeType.SET) {
      return false;
    }
    if (this.type === NodeType.SEQUENCE || this.type === NodeType.GROUP) {
      return this.children.every((child: RegexNode): boolean => child.nullable());
    }
    if (this.type === NodeType.CHOICE) {
      return this.children.some((child: RegexNode): boolean => child.nullable());
    }
    if (this.type === NodeType.REPEAT) {
      return this.min === 0;
    }
    return true;
  }
}

class Parser {
  groups: number = 0;
  private readonly text: string;
  private readonly ignoreCase: boolean;
  private readonly dotAll: boolean;
  private pos: number = 0;
  private depth: number = 0;

  constructor(text: string, ignoreCase: boolean, dotAll: boolean) {
    this.text = text;
    this.ignoreCase = ignoreCase;
    this.dotAll = dotAll;
  }

  parse(): RegexNode {
    const node: RegexNode = this.choice();
    if (this.pos < this.text.length) {
      throw new Error('正则里有多余的 )');
    }
    return node;
  }

  private choice(): RegexNode {
    if (++this.depth > 40) {
      throw new Error('正则嵌套过深');
    }
    const options: RegexNode[] = [this.sequence()];
    while (this.peek() === '|') {
      this.pos++;
      options.push(this.sequence());
    }
    this.depth--;
    if (options.length === 1) {
      return options[0];
    }
    const node: RegexNode = new RegexNode(NodeType.CHOICE);
    node.children = options;
    return node;
  }

  private sequence(): RegexNode {
    const node: RegexNode = new RegexNode(NodeType.SEQUENCE);
    while (this.pos < this.text.length && this.peek() !== '|' && this.peek() !== ')') {
      node.children.push(this.repeat(this.atom()));
    }
    return node;
  }

  private repeat(atom: RegexNode): RegexNode {
    const mark: string = this.peek();
    let min: number = 0;
    let max: number = INFINITE;
    if (mark === '*') {
      this.pos++;
    } else if (mark === '+') {
      min = 1;
      this.pos++;
    } else if (mark === '?') {
      max = 1;
      this.pos++;
    } else if (mark === '{') {
      const end: number = this.text.indexOf('}', this.pos);
      const match: RegExpExecArray | null = end < 0 ? null :
        new RegExp('^(\\d{1,4})(?:(,)(\\d{0,4}))?$').exec(this.text.substring(this.pos + 1, end));
      if (match === null) {
        throw new Error('正则里的 { 需要写成 \\{，或写成 {m,n} 的形式');
      }
      min = Number(match[1]);
      if (match[2] === undefined) {
        max = min;
      } else {
        max = match[3] === undefined || match[3].length === 0 ? INFINITE : Number(match[3]);
      }
      if (min > MAX_REPEAT || max > MAX_REPEAT || (max !== INFINITE && max < min)) {
        throw new Error('正则的重复次数不合法');
      }
      this.pos = end + 1;
    } else {
      return atom;
    }
    if (atom.nullable()) {
      throw new Error('正则里被重复的部分不能匹配空内容');
    }
    const node: RegexNode = new RegexNode(NodeType.REPEAT);
    node.children = [atom];
    node.min = min;
    node.max = max;
    if (this.peek() === '?') {
      node.greedy = false;
      this.pos++;
    }
    const next: string = this.peek();
    if (next === '*' || next === '+' || next === '?' || next === '{') {
      throw new Error('正则里不能连续使用重复符号');
    }
    return node;
  }

  private atom(): RegexNode {
    const ch: string = this.text.charAt(this.pos++);
    if (ch === '(') {
      return this.groupNode();
    }
    if (ch === '[') {
      return this.setNode(this.charClass());
    }
    if (ch === '.') {
      const any: CharSet = new CharSet();
      if (!this.dotAll) {
        any.add(10, 10);
        any.add(13, 13);
        any.add(0x2028, 0x2029);
      }
      any.invert();
      return this.setNode(any);
    }
    if (ch === '^') {
      return new RegexNode(NodeType.START);
    }
    if (ch === '$') {
      return new RegexNode(NodeType.END);
    }
    if (ch === '\\') {
      const next: string = this.peek();
      if (next === 'b' || next === 'B') {
        this.pos++;
        return new RegexNode(next === 'b' ? NodeType.WORD : NodeType.NOT_WORD);
      }
      const shorthand: CharSet | null = this.shorthand(next);
      if (shorthand !== null) {
        this.pos++;
        return this.setNode(shorthand);
      }
      return this.charNode(this.escaped());
    }
    if (ch === '*' || ch === '+' || ch === '?' || ch === '{') {
      throw new Error(`正则里的 ${ch} 前面没有可重复的内容`);
    }
    return this.charNode(ch.charCodeAt(0));
  }

  private groupNode(): RegexNode {
    const node: RegexNode = new RegexNode(NodeType.GROUP);
    if (this.peek() === '?') {
      if (this.text.charAt(this.pos + 1) !== ':') {
        throw new Error('正则不支持前后查找和命名分组');
      }
      this.pos += 2;
    } else {
      node.group = ++this.groups;
      if (this.groups > MAX_GROUPS) {
        throw new Error(`正则的捕获分组不能超过 ${MAX_GROUPS} 个`);
      }
    }
    node.children = [this.choice()];
    if (this.peek() !== ')') {
      throw new Error('正则缺少右括号');
    }
    this.pos++;
    return node;
  }

  private charClass(): CharSet {
    const set: CharSet = new CharSet();
    const negate: boolean = this.peek() === '^';
    if (negate) {
      this.pos++;
    }
    while (this.peek() !== ']') {
      if (this.pos >= this.text.length) {
        throw new Error('正则缺少 ]');
      }
      const from: number = this.classChar(set);
      if (from < 0) {
        continue;
      }
      if (this.peek() === '-' && this.pos + 1 < this.text.length && this.text.charAt(this.pos + 1) !== ']') {
        this.pos++;
        const to: number = this.classChar(set);
        if (to < from) {
          throw new Error('正则的字符范围不合法');
        }
        set.add(from, to);
      } else {
        set.add(from, from);
      }
    }
    this.pos++;
    if (negate) {
      set.invert();
    }
    return set;
  }

  /** 返回字符码；简写类直接加入 set 并返回 -1 */
  private classChar(set: CharSet): number {
    const ch: string = this.text.charAt(this.pos++);
    if (ch !== '\\') {
      return ch.charCodeAt(0);
    }
    const shorthand: CharSet | null = this.shorthand(this.peek());
    if (shorthand !== null) {
      this.pos++;
      set.addSet(shorthand);
      return -1;
    }
    if (this.peek() === 'b') {
      this.pos++;
      return 8;
    }
    return this.escaped();
  }

  private shorthand(ch: string): CharSet | null {
    const lower: string = ch.toLowerCase();
    const set: CharSet = new CharSet();
    if (lower === 'd') {
      set.add(48, 57);
    } else if (lower === 'w') {
      set.add(48, 57);
      set.add(65, 90);
      set.add(95, 95);
      set.add(97, 122);
    } else if (lower === 's') {
      set.add(9, 13);
      set.add(32, 32);
      set.add(0xa0, 0xa0);
      set.add(0x1680, 0x1680);
      set.add(0x2000, 0x200a);
      set.add(0x2028, 0x2029);
      set.add(0x202f, 0x202f);
      set.add(0x205f, 0x205f);
      set.add(0x3000, 0x3000);
      set.add(0xfeff, 0xfeff);
    } else {
      return null;
    }
    if (ch !== lower) {
      set.invert();
    }
    return set;
  }

  /** 反斜杠之后的单个字符 */
  private escaped(): number {
    if (this.pos >= this.text.length) {
      throw new Error('正则以单个反斜杠结尾');
    }
    const ch: string = this.text.charAt(this.pos++);
    if (ch === 'n') {
      return 10;
    }
    if (ch === 'r') {
      return 13;
    }
    if (ch === 't') {
      return 9;
    }
    if (ch === 'f') {
      return 12;
    }
    if (ch === 'v') {
      return 11;
    }
    if (ch === 'x' || ch === 'u') {
      const size: number = ch === 'x' ? 2 : 4;
      const hex: string = this.text.substring(this.pos, this.pos + size);
      if (hex.length !== size || !new RegExp('^[0-9a-fA-F]+$').test(hex)) {
        throw new Error(`正则里的 \\${ch} 写法不正确`);
      }
      this.pos += size;
      return parseInt(hex, 16);
    }
    if (new RegExp('^[A-Za-z0-9]$').test(ch)) {
      throw new Error(`正则不支持 \\${ch}`);
    }
    return ch.charCodeAt(0);
  }

  private charNode(code: number): RegexNode {
    if (this.ignoreCase) {
      const set: CharSet = new CharSet();
      set.add(code, code);
      return this.setNode(set);
    }
    const node: RegexNode = new RegexNode(NodeType.CHAR);
    node.code = code;
    return node;
  }

  private setNode(set: CharSet): RegexNode {
    set.seal(this.ignoreCase);
    const node: RegexNode = new RegexNode(NodeType.SET);
    node.set = set;
    return node;
  }

  private peek(): string {
    return this.text.charAt(this.pos);
  }
}

enum Op {
  CHAR,
  SET,
  /** 依次尝试 x、y，x 优先 */
  SPLIT,
  JUMP,
  SAVE,
  /** 清空编号 x ~ y 的分组，保证循环里只留下最后一轮的捕获 */
  CLEAR,
  START,
  END,
  WORD,
  NOT_WORD,
  MATCH
}

class Compiler {
  readonly ops: Op[] = [];
  readonly xs: number[] = [];
  readonly ys: number[] = [];
  readonly sets: (CharSet | null)[] = [];

  emit(op: Op, x: number = 0, y: number = 0, set: CharSet | null = null): number {
    if (this.ops.length >= MAX_PROGRAM) {
      throw new Error('正则过于复杂');
    }
    this.ops.push(op);
    this.xs.push(x);
    this.ys.push(y);
    this.sets.push(set);
    return this.ops.length - 1;
  }

  node(node: RegexNode): void {
    switch (node.type) {
      case NodeType.CHAR:
        this.emit(Op.CHAR, node.code);
        break;
      case NodeType.SET:
        this.emit(Op.SET, 0, 0, node.set);
        break;
      case NodeType.SEQUENCE:
        for (const child of node.children) {
          this.node(child);
        }
        break;
      case NodeType.CHOICE:
        this.choice(node);
        break;
      case NodeType.GROUP:
        if (node.group > 0) {
          this.emit(Op.SAVE, node.group * 2);
        }
        this.node(node.children[0]);
        if (node.group > 0) {
          this.emit(Op.SAVE, node.group * 2 + 1);
        }
        break;
      case NodeType.REPEAT:
        this.repeat(node);
        break;
      case NodeType.START:
        this.emit(Op.START);
        break;
      case NodeType.END:
        this.emit(Op.END);
        break;
      case NodeType.WORD:
        this.emit(Op.WORD);
        break;
      case NodeType.NOT_WORD:
        this.emit(Op.NOT_WORD);
        break;
      default:
        break;
    }
  }

  private choice(node: RegexNode): void {
    const exits: number[] = [];
    for (let i = 0; i < node.children.length; i++) {
      if (i === node.children.length - 1) {
        this.node(node.children[i]);
        break;
      }
      const split: number = this.emit(Op.SPLIT);
      this.xs[split] = this.ops.length;
      this.node(node.children[i]);
      exits.push(this.emit(Op.JUMP));
      this.ys[split] = this.ops.length;
    }
    for (const exit of exits) {
      this.xs[exit] = this.ops.length;
    }
  }

  private repeat(node: RegexNode): void {
    const body: RegexNode = node.children[0];
    const first: number = this.firstGroup(body);
    const last: number = this.lastGroup(body);
    for (let i = 0; i < node.min; i++) {
      this.body(body, first, last);
    }
    if (node.max === INFINITE) {
      const split: number = this.emit(Op.SPLIT);
      const start: number = this.ops.length;
      this.body(body, first, last);
      this.emit(Op.JUMP, split);
      this.branch(split, start, this.ops.length, node.greedy);
      return;
    }
    const splits: number[] = [];
    for (let i = node.min; i < node.max; i++) {
      splits.push(this.emit(Op.SPLIT));
      this.body(body, first, last);
    }
    for (const split of splits) {
      this.branch(split, split + 1, this.ops.length, node.greedy);
    }
  }

  private body(body: RegexNode, first: number, last: number): void {
    if (last > 0) {
      this.emit(Op.CLEAR, first, last);
    }
    this.node(body);
  }

  private branch(split: number, enter: number, leave: number, greedy: boolean): void {
    this.xs[split] = greedy ? enter : leave;
    this.ys[split] = greedy ? leave : enter;
  }

  private firstGroup(node: RegexNode): number {
    let found: number = node.group > 0 ? node.group : 0;
    for (const child of node.children) {
      const inner: number = this.firstGroup(child);
      if (inner > 0 && (found === 0 || inner < found)) {
        found = inner;
      }
    }
    return found;
  }

  private lastGroup(node: RegexNode): number {
    let found: number = node.group > 0 ? node.group : 0;
    for (const child of node.children) {
      found = Math.max(found, this.lastGroup(child));
    }
    return found;
  }
}

/** 某一位置上按优先级排列的执行线程 */
/** 一次解析里多个表达式共用的步数，避免异常页面长时间占用主线程 */
export class StepBudget {
  left: number;

  constructor(steps: number = MAX_STEPS) {
    this.left = steps;
  }
}

class ThreadList {
  readonly pcs: number[] = [];
  readonly saves: number[][] = [];

  clear(): void {
    this.pcs.length = 0;
    this.saves.length = 0;
  }
}

export class SafeRegex {
  readonly groupCount: number;
  private readonly ops: Op[];
  private readonly xs: number[];
  private readonly ys: number[];
  private readonly sets: (CharSet | null)[];
  /** 开头的固定文字，用来快速跳到可能的位置 */
  private readonly prefix: string;
  private readonly firstSet: CharSet | null;
  private readonly marks: number[] = [];
  private mark: number = 0;
  private budget: StepBudget = new StepBudget();

  private constructor(compiler: Compiler, groupCount: number, prefix: string, firstSet: CharSet | null) {
    this.ops = compiler.ops;
    this.xs = compiler.xs;
    this.ys = compiler.ys;
    this.sets = compiler.sets;
    this.groupCount = groupCount;
    this.prefix = prefix;
    this.firstSet = firstSet;
    for (let i = 0; i < this.ops.length; i++) {
      this.marks.push(0);
    }
  }

  /** 表达式不合法时抛 Error，message 是中文说明 */
  static compile(pattern: string, flags: string = ''): SafeRegex {
    if (pattern.length === 0 || pattern.length > MAX_PATTERN) {
      throw new Error(`正则长度必须是 1-${MAX_PATTERN}`);
    }
    for (const flag of flags) {
      if (flag !== 'i' && flag !== 's') {
        throw new Error(`正则不支持标志 ${flag}`);
      }
    }
    const parser: Parser = new Parser(pattern, flags.includes('i'), flags.includes('s'));
    const root: RegexNode = parser.parse();
    const compiler: Compiler = new Compiler();
    compiler.node(root);
    compiler.emit(Op.MATCH);
    let prefix: string = '';
    let firstSet: CharSet | null = null;
    for (let i = 0; i < compiler.ops.length; i++) {
      if (compiler.ops[i] === Op.CHAR) {
        prefix += String.fromCharCode(compiler.xs[i]);
      } else if (compiler.ops[i] === Op.SET && prefix.length === 0) {
        firstSet = compiler.sets[i];
        break;
      } else if (compiler.ops[i] !== Op.SAVE) {
        break;
      }
    }
    return new SafeRegex(compiler, parser.groups, prefix, firstSet);
  }

  test(text: string): boolean {
    return this.exec(text, 0) !== null;
  }

  /** 从 from 开始查找第一处匹配（最左、优先级与 JavaScript 相同） */
  exec(text: string, from: number = 0, budget: StepBudget = new StepBudget()): SafeMatch | null {
    this.budget = budget;
    let current: ThreadList = new ThreadList();
    let next: ThreadList = new ThreadList();
    let best: number[] | null = null;
    let pos: number = from;
    while (pos <= text.length) {
      if (current.pcs.length === 0) {
        if (best !== null) {
          break;
        }
        pos = this.skip(text, pos);
        if (pos < 0) {
          break;
        }
      }
      if (best === null) {
        // 新起点优先级最低。标记沿用本位置已有线程的，避免重复。
        if (current.pcs.length === 0) {
          this.mark++;
        }
        this.follow(current, 0, this.emptySaves(pos), text, pos);
      }
      const code: number = pos < text.length ? text.charCodeAt(pos) : -1;
      next.clear();
      this.mark++;
      for (let i = 0; i < current.pcs.length; i++) {
        const pc: number = current.pcs[i];
        const op: Op = this.ops[pc];
        if (op === Op.MATCH) {
          best = current.saves[i].slice();
          best[1] = pos;
          // 优先级更低的线程不再需要。
          break;
        }
        if (code >= 0 && (op === Op.CHAR ? this.xs[pc] === code : (this.sets[pc] as CharSet).has(code))) {
          this.follow(next, pc + 1, current.saves[i], text, pos + 1);
        }
      }
      const swap: ThreadList = current;
      current = next;
      next = swap;
      pos++;
    }
    if (best === null) {
      return null;
    }
    const groups: string[] = [];
    for (let i = 0; i <= this.groupCount; i++) {
      const start: number = best[i * 2];
      const end: number = best[i * 2 + 1];
      groups.push(start >= 0 && end >= start ? text.substring(start, end) : '');
    }
    return { index: best[0], end: best[1], groups: groups };
  }

  /** 查找全部不重叠的匹配，最多 limit 处。各次查找共用同一份步数 */
  findAll(text: string, limit: number, budget: StepBudget = new StepBudget()): SafeMatch[] {
    const out: SafeMatch[] = [];
    let from: number = 0;
    while (out.length < limit && from <= text.length) {
      const match: SafeMatch | null = this.exec(text, from, budget);
      if (match === null) {
        break;
      }
      out.push(match);
      from = match.end > match.index ? match.end : match.end + 1;
    }
    return out;
  }

  private emptySaves(start: number): number[] {
    const saves: number[] = [start, -1];
    for (let i = 0; i < this.groupCount; i++) {
      saves.push(-1);
      saves.push(-1);
    }
    return saves;
  }

  /** 没有进行中的线程时，直接跳到下一个可能的起点；不可能匹配返回 -1 */
  private skip(text: string, from: number): number {
    if (this.prefix.length > 0) {
      return text.indexOf(this.prefix, from);
    }
    const set: CharSet | null = this.firstSet;
    if (set === null) {
      return from;
    }
    for (let i = from; i < text.length; i++) {
      if (set.has(text.charCodeAt(i))) {
        return i;
      }
    }
    return -1;
  }

  /** 沿着不消耗字符的指令前进，把停在字符指令上的线程按优先级加入 list */
  private follow(list: ThreadList, startPc: number, startSaves: number[], text: string, pos: number): void {
    const pcs: number[] = [startPc];
    const saves: number[][] = [startSaves];
    while (pcs.length > 0) {
      const pc: number = pcs.pop() as number;
      const state: number[] = saves.pop() as number[];
      if (this.marks[pc] === this.mark) {
        continue;
      }
      this.marks[pc] = this.mark;
      if (--this.budget.left < 0) {
        throw new AppError(ErrorKind.FORMAT, '页面内容异常，已停止解析');
      }
      switch (this.ops[pc]) {
        case Op.JUMP:
          pcs.push(this.xs[pc]);
          saves.push(state);
          break;
        case Op.SPLIT:
          // 栈后进先出，所以先放低优先级分支。
          pcs.push(this.ys[pc]);
          saves.push(state);
          pcs.push(this.xs[pc]);
          saves.push(state);
          break;
        case Op.SAVE: {
          const copy: number[] = state.slice();
          copy[this.xs[pc]] = pos;
          pcs.push(pc + 1);
          saves.push(copy);
          break;
        }
        case Op.CLEAR: {
          const copy: number[] = state.slice();
          for (let i = this.xs[pc] * 2; i <= this.ys[pc] * 2 + 1; i++) {
            copy[i] = -1;
          }
          pcs.push(pc + 1);
          saves.push(copy);
          break;
        }
        case Op.START:
          if (pos === 0) {
            pcs.push(pc + 1);
            saves.push(state);
          }
          break;
        case Op.END:
          if (pos === text.length) {
            pcs.push(pc + 1);
            saves.push(state);
          }
          break;
        case Op.WORD:
        case Op.NOT_WORD:
          if ((isWord(text, pos - 1) !== isWord(text, pos)) === (this.ops[pc] === Op.WORD)) {
            pcs.push(pc + 1);
            saves.push(state);
          }
          break;
        default:
          list.pcs.push(pc);
          list.saves.push(state);
          break;
      }
    }
  }
}

function isWord(text: string, index: number): boolean {
  if (index < 0 || index >= text.length) {
    return false;
  }
  const code: number = text.charCodeAt(index);
  return (code >= 48 && code <= 57) || (code >= 65 && code <= 90) || code === 95 || (code >= 97 && code <= 122);
}
