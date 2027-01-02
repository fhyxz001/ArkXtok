import { createHash } from 'node:crypto';
import * as fs from 'node:fs';
import { pathToFileURL } from 'node:url';

const wrapStat = (s) => ({ size: s.size, mtime: Math.floor(s.mtimeMs / 1000), isFile: () => s.isFile(), isDirectory: () => s.isDirectory() });
const OpenMode = { READ_ONLY: 0, WRITE_ONLY: 1, READ_WRITE: 2, CREATE: 0o100, TRUNC: 0o1000, APPEND: 0o2000 };
/** 鸿蒙的打开方式换成 Node 的字符串标志 */
function flags(mode) {
  if (mode & OpenMode.TRUNC) return 'w+';
  if (mode & OpenMode.CREATE) return 'a+';
  return (mode & 3) === 0 ? 'r' : 'r+';
}
const openSync = (path, mode = 0) => ({ fd: fs.openSync(path.replace(/^file:\/\/picked/, ''), flags(mode)), path, name: path.split('/').pop() });
const fdOf = (file) => (typeof file === 'number' ? file : file.fd);
const view = (data) => (typeof data === 'string' ? Buffer.from(data) : Buffer.from(data));
const writeSync = (fd, data, options = {}) => { const b = view(data); return fs.writeSync(fd, b, 0, options.length ?? b.length, options.offset ?? null); };
const readSync = (fd, buffer, options = {}) => fs.readSync(fd, new Uint8Array(buffer), 0, options.length ?? buffer.byteLength, options.offset ?? null);
const stat = (target) => wrapStat(typeof target === 'number' ? fs.fstatSync(target) : fs.statSync(target));

export const fileIo = {
  OpenMode, openSync, writeSync, readSync, statSync: stat,
  open: async (path, mode) => openSync(path, mode),
  closeSync: (file) => fs.closeSync(fdOf(file)), close: async (file) => fs.closeSync(fdOf(file)),
  stat: async (target) => stat(target),
  access: async (path) => fs.existsSync(path), accessSync: (path) => fs.existsSync(path),
  write: async (fd, data, options) => writeSync(fd, data, options), read: async (fd, buffer, options) => readSync(fd, buffer, options),
  readText: async (path) => fs.readFileSync(path, 'utf8'), fsync: async (fd) => fs.fsyncSync(fd),
  rename: async (a, b) => fs.renameSync(a, b), renameSync: fs.renameSync,
  truncateSync: (file, length = 0) => fs.ftruncateSync(file, length),
  unlink: async (path) => fs.unlinkSync(path), unlinkSync: fs.unlinkSync,
  mkdirSync: (path, recursive) => fs.mkdirSync(path, { recursive }), rmdir: async (path) => fs.rmSync(path, { recursive: true }),
  listFile: async (path) => fs.readdirSync(path),
  copyFile: async (src, dest) => fs.writeFileSync(dest, fs.readFileSync(src))
};
export const fileUri = { getUriFromPath: (path) => pathToFileURL(path).href };
export const statfs = { free: 10 * 1024 ** 3, getFreeSize: async () => statfs.free };
/** 测试预先放入选择结果 */
export const pickerTest = { selected: [], saved: [] };
export const picker = {
  DocumentSelectOptions: class {}, DocumentSaveOptions: class {},
  DocumentViewPicker: class { async select() { return pickerTest.selected; } async save() { return pickerTest.saved; } }
};
export const hash = { hash: async (path, name) => createHash(name).update(fs.readFileSync(path)).digest('hex').toUpperCase() };
