import net from 'node:net';

/** 测试可以修改当前网络 */
export const networkTest = { online: true, wifi: true, address: '192.168.1.20', prefix: 24, handlers: {}, open: new Map() };
const handle = () => ({ netId: 1 });
export const connection = {
  NetBearType: { BEARER_CELLULAR: 0, BEARER_WIFI: 1, BEARER_BLUETOOTH: 2, BEARER_ETHERNET: 3, BEARER_VPN: 4 },
  createNetConnection: () => ({ on: (type, handler) => { networkTest.handlers[type] = handler; }, register: () => {}, unregister: () => {} }),
  hasDefaultNetSync: () => networkTest.online,
  getAllNetsSync: () => (networkTest.online ? [handle()] : []),
  getNetCapabilitiesSync: () => ({ bearerTypes: [networkTest.wifi ? 1 : 0] }),
  getConnectionPropertiesSync: () => ({ linkAddresses: [{ address: { address: networkTest.address }, prefixLength: networkTest.prefix }] })
};
export const socket = {
  constructTCPSocketInstance: () => {
    let tcp;
    return {
      connect: ({ address, timeout }) => new Promise((resolve, reject) => {
        // 测试网段里的主机映射到本地端口，其余立即拒绝。
        const port = networkTest.open.get(`${address.address}:${address.port}`);
        if (port === undefined && address.address !== '127.0.0.1') { reject(new Error('refused')); return; }
        tcp = net.connect({ host: '127.0.0.1', port: port ?? address.port, timeout });
        tcp.once('connect', resolve); tcp.once('error', reject); tcp.once('timeout', () => reject(new Error('timeout')));
      }),
      close: async () => { tcp?.destroy(); }
    };
  }
};
