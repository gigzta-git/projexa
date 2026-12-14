// A random v4 UUID, used wherever the browser has to mint an identity for a row
// it is about to create (a product line's client_key, and the index token in its
// field names, so a copy can never save over the row it came from).
export function uuid() {
  if (window.crypto?.randomUUID) return window.crypto.randomUUID()
  // randomUUID needs a secure context; fall back to random bytes on plain http.
  const bytes = window.crypto.getRandomValues(new Uint8Array(16))
  bytes[6] = (bytes[6] & 0x0f) | 0x40
  bytes[8] = (bytes[8] & 0x3f) | 0x80
  const hex = Array.from(bytes, (b) => b.toString(16).padStart(2, "0")).join("")
  return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`
}
