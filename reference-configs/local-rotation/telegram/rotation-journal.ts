// Local extension: persist accepted input before the MCP notification is sent.
// Kept separate so it can be tested without starting a bot or using a credential.
import { openSync, writeFileSync, fsyncSync, closeSync, chmodSync } from 'fs'
import { join } from 'path'

export function journalInbound(stateDir: string, params: unknown): void {
  const path = join(stateDir, 'rotation-inbound.jsonl')
  const fd = openSync(path, 'a', 0o600)
  try {
    chmodSync(path, 0o600)
    const line = JSON.stringify({ received_at: new Date().toISOString(), params }) + '\n'
    writeFileSync(fd, line)
    fsyncSync(fd)
  } finally {
    closeSync(fd)
  }
}
