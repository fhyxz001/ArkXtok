import fs from 'node:fs';
import http from 'node:http';
import { rcpTest } from './@kit.RemoteCommunicationKit.mjs';

export const deviceInfo = { sdkApiVersion: 12, marketName: '测试机', productModel: 'TEST' };
export const batteryInfo = { batterySOC: 80, chargingStatus: 2, BatteryChargeState: { NONE: 0, ENABLE: 1, DISABLE: 2, FULL: 3 } };
export const pasteboard = { MIMETYPE_TEXT_PLAIN: 'text/plain' };

const State = { INITIALIZED: 0, WAITING: 0x10, RUNNING: 0x20, RETRYING: 0x21, PAUSED: 0x30, STOPPED: 0x31, COMPLETED: 0x40, FAILED: 0x41, REMOVED: 0x50 };
const Faults = { OTHERS: 0xff, DISCONNECTED: 0, TIMEOUT: 0x10, PROTOCOL: 0x20, PARAM: 0x30, FSIO: 0x40, DNS: 0x50, TCP: 0x60, SSL: 0x70, REDIRECT: 0x80 };
/** 系统下载代理：任务独立于应用存在，支持暂停后续传 */
export const agentTest = { tasks: new Map(), configs: [], next: 1 };
class Task {
  handlers = {}; state = State.INITIALIZED; received = 0; total = -1; fault = Faults.OTHERS; request = null;
  constructor(config) { this.config = config; this.tid = String(agentTest.next++); }
  on(type, handler) { this.handlers[type] = handler; }
  off(type) { delete this.handlers[type]; }
  get progress() { return { state: this.state, index: 0, processed: this.received, sizes: [this.total] }; }
  emit(type) { this.handlers[type]?.(this.progress); }
  async start() { this.state = State.RUNNING; fs.writeFileSync(this.config.saveas, ''); this.pull(); }
  async pause() { if (this.state !== State.RUNNING) throw new Error('state'); this.state = State.PAUSED; this.request?.destroy(); }
  async resume() { if (this.state !== State.PAUSED) throw new Error('state'); this.state = State.RUNNING; this.pull(); }
  fail(fault) { if (this.state === State.RUNNING) { this.state = State.FAILED; this.fault = fault; this.emit('failed'); } }
  pull() {
    const url = new URL(this.config.url);
    const headers = { ...this.config.headers, Host: url.host, ...(this.received > 0 ? { Range: `bytes=${this.received}-` } : {}) };
    this.request = http.get(rcpTest.route?.(url) ?? url, { headers }, (reply) => {
      if (reply.statusCode !== 200 && reply.statusCode !== 206) { this.fail(Faults.PROTOCOL); reply.resume(); return; }
      this.total = this.received + Number(reply.headers['content-length']);
      reply.on('data', (chunk) => {
        if (this.state !== State.RUNNING) return;
        fs.appendFileSync(this.config.saveas, chunk); this.received += chunk.length; this.emit('progress');
      });
      reply.on('end', () => { if (this.state === State.RUNNING && this.received === this.total) { this.state = State.COMPLETED; this.emit('completed'); } });
      reply.on('error', () => this.fail(Faults.DISCONNECTED));
    });
    this.request.on('error', () => this.fail(Faults.TCP));
  }
}
const find = (tid) => { const task = agentTest.tasks.get(tid); if (!task) throw new Error('not found'); return task; };
export const request = { agent: {
  Action: { DOWNLOAD: 0, UPLOAD: 1 }, Mode: { BACKGROUND: 0, FOREGROUND: 1 }, Network: { ANY: 0, WIFI: 1, CELLULAR: 2 }, State, Faults,
  async create(_context, config) { const task = new Task(config); agentTest.configs.push(config); agentTest.tasks.set(task.tid, task); return task; },
  async getTask(_context, tid) { return find(tid); },
  async show(tid) { const task = find(tid); return { tid, progress: task.progress, faults: task.fault, reason: '' }; },
  async remove(tid) { const task = find(tid); task.state = State.REMOVED; task.request?.destroy(); agentTest.tasks.delete(tid); }
} };
