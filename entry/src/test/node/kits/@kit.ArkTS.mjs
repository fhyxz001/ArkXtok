export const util = {
  TextDecoder: { create: (encoding, options) => ({ decodeToString: (input) => new TextDecoder(encoding, options).decode(input) }) },
  TextEncoder: class { encodeInto(text) { return new TextEncoder().encode(text); } },
  Base64Helper: class {
    encodeToStringSync(bytes) { return Buffer.from(bytes).toString('base64'); }
    decodeSync(text) { return new Uint8Array(Buffer.from(text, 'base64')); }
  }
};