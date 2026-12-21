import { expect, test } from 'bun:test'
import { mkdtempSync, readFileSync, statSync, rmSync } from 'fs'
import { tmpdir } from 'os'
import { join } from 'path'
import { journalInbound } from '../telegram/rotation-journal'

test('accepted notifications are private, durable and retain their Telegram IDs', () => {
  const dir = mkdtempSync(join(tmpdir(), 'seat-journal-test-'))
  try {
    const params = { content: 'test input', meta: { chat_id: '1', message_id: '2' } }
    journalInbound(dir, params)
    journalInbound(dir, { ...params, meta: { chat_id: '1', message_id: '3' } })
    const file = join(dir, 'rotation-inbound.jsonl')
    const rows = readFileSync(file, 'utf8').trim().split('\n').map(line => JSON.parse(line))
    expect(rows.length).toBe(2)
    expect(rows[0].params).toEqual(params)
    expect(rows[1].params.meta.message_id).toBe('3')
    expect(statSync(file).mode & 0o077).toBe(0)
  } finally {
    rmSync(dir, { recursive: true })
  }
})
