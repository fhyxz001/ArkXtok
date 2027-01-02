import { createHash, randomBytes } from 'node:crypto';

export const cryptoFramework = {
  createRandom: () => ({ generateRandomSync: (length) => ({ data: new Uint8Array(randomBytes(length)) }) }),
  createMd: (name) => {
    const hash = createHash(name.toLowerCase());
    return { updateSync: (input) => { hash.update(input.data); }, digestSync: () => ({ data: new Uint8Array(hash.digest()) }) };
  }
};
