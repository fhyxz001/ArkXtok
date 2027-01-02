/**
 * 生成稳定标识用的 MD5，不用于安全目的。
 * 纯逻辑，不依赖系统 Kit，结果与 Xtok 和 NAS 服务端一致。
 */

export function utf8Bytes(text: string): number[] {
  const out: number[] = [];
  for (let i = 0; i < text.length; i++) {
    let code: number = text.charCodeAt(i);
    if (code >= 0xd800 && code <= 0xdbff && i + 1 < text.length) {
      const low: number = text.charCodeAt(i + 1);
      if (low >= 0xdc00 && low <= 0xdfff) {
        code = 0x10000 + ((code - 0xd800) << 10) + (low - 0xdc00);
        i++;
      }
    }
    if (code < 0x80) {
      out.push(code);
    } else if (code < 0x800) {
      out.push(0xc0 | (code >> 6), 0x80 | (code & 63));
    } else if (code < 0x10000) {
      out.push(0xe0 | (code >> 12), 0x80 | ((code >> 6) & 63), 0x80 | (code & 63));
    } else {
      out.push(0xf0 | (code >> 18), 0x80 | ((code >> 12) & 63), 0x80 | ((code >> 6) & 63), 0x80 | (code & 63));
    }
  }
  return out;
}

const SHIFTS: number[] = [7, 12, 17, 22, 5, 9, 14, 20, 4, 11, 16, 23, 6, 10, 15, 21];

function md5Bytes(text: string): number[] {
  const bytes: number[] = utf8Bytes(text);
  const bitLength: number = bytes.length * 8;
  bytes.push(0x80);
  while (bytes.length % 64 !== 56) {
    bytes.push(0);
  }
  for (let i = 0; i < 8; i++) {
    const word: number = i < 4 ? bitLength : Math.floor(bitLength / 4294967296);
    bytes.push((word >>> ((i % 4) * 8)) & 255);
  }
  let a: number = 0x67452301;
  let b: number = 0xefcdab89 | 0;
  let c: number = 0x98badcfe | 0;
  let d: number = 0x10325476;
  for (let offset = 0; offset < bytes.length; offset += 64) {
    const words: number[] = [];
    for (let i = 0; i < 16; i++) {
      const at: number = offset + i * 4;
      words.push(bytes[at] | (bytes[at + 1] << 8) | (bytes[at + 2] << 16) | (bytes[at + 3] << 24));
    }
    const a0: number = a;
    const b0: number = b;
    const c0: number = c;
    const d0: number = d;
    for (let i = 0; i < 64; i++) {
      const round: number = i >> 4;
      let mix: number;
      let index: number;
      if (round === 0) {
        mix = (b & c) | (~b & d);
        index = i;
      } else if (round === 1) {
        mix = (d & b) | (~d & c);
        index = (5 * i + 1) % 16;
      } else if (round === 2) {
        mix = b ^ c ^ d;
        index = (3 * i + 5) % 16;
      } else {
        mix = c ^ (b | ~d);
        index = (7 * i) % 16;
      }
      const constant: number = Math.floor(Math.abs(Math.sin(i + 1)) * 4294967296) | 0;
      const sum: number = (((a + mix) | 0) + ((constant + words[index]) | 0)) | 0;
      const shift: number = SHIFTS[round * 4 + i % 4];
      const next: number = (b + ((sum << shift) | (sum >>> (32 - shift)))) | 0;
      a = d;
      d = c;
      c = b;
      b = next;
    }
    a = (a + a0) | 0;
    b = (b + b0) | 0;
    c = (c + c0) | 0;
    d = (d + d0) | 0;
  }
  const out: number[] = [];
  for (const word of [a, b, c, d]) {
    for (let i = 0; i < 4; i++) {
      out.push((word >>> (i * 8)) & 255);
    }
  }
  return out;
}

function hex(bytes: number[]): string {
  return bytes.map((value: number): string => value.toString(16).padStart(2, '0')).join('');
}

export function md5Hex(text: string): string {
  return hex(md5Bytes(text));
}

/** 与 Java 的 UUID.nameUUIDFromBytes 相同 */
export function nameUuid(text: string): string {
  const bytes: number[] = md5Bytes(text);
  bytes[6] = (bytes[6] & 0x0f) | 0x30;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  const all: string = hex(bytes);
  return [all.substring(0, 8), all.substring(8, 12), all.substring(12, 16), all.substring(16, 20), all.substring(20)]
    .join('-');
}

/** 非安全用途的随机 UUID，例如任务标识 */
export function randomUuid(): string {
  let out: string = '';
  for (let i = 0; i < 32; i++) {
    if (i === 8 || i === 12 || i === 16 || i === 20) {
      out += '-';
    }
    let digit: number = Math.floor(Math.random() * 16);
    if (i === 12) {
      digit = 4;
    } else if (i === 16) {
      digit = 8 + digit % 4;
    }
    out += digit.toString(16);
  }
  return out;
}
