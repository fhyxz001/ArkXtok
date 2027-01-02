const Tag = { SECRET: 1, ALIAS: 2, ACCESSIBILITY: 3, SYNC_TYPE: 4, RETURN_TYPE: 5, CONFLICT_RESOLUTION: 6 };
const items = new Map();
const key = (map) => Buffer.from(map.get(Tag.ALIAS)).toString('utf8');
const missing = () => Object.assign(new Error('not found'), { code: 24000002 });
export const assetTest = { items };
export const asset = {
  Tag, Accessibility: { DEVICE_FIRST_UNLOCKED: 1 }, SyncType: { NEVER: 0 }, ReturnType: { ALL: 0 },
  ConflictResolution: { OVERWRITE: 0 }, ErrorCode: { NOT_FOUND: 24000002 },
  async add(map) { items.set(key(map), map.get(Tag.SECRET)); },
  async query(map) { if (!items.has(key(map))) throw missing(); return [new Map([[Tag.SECRET, items.get(key(map))]])]; },
  async remove(map) { if (!items.delete(key(map))) throw missing(); }
};