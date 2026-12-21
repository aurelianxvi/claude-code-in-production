#!/usr/bin/env python3
"""Explicit, fail-closed patch for the locally tested Telegram 0.0.7 bridge layout.

No bot token, bot registration, pairing, outbound message, or process startup is
performed here. Back up and review a plugin update before reapplying this patch.
"""
import argparse
import datetime
from pathlib import Path
import shutil

IMPORT = "import { join, extname, sep } from 'path'"
HOOK = '  // Typing indicator — signals "processing" until we reply (or ~5s elapses).'
EXTENSION = "import { journalInbound } from './rotation-journal'"
BLOCK = '''  // Persist gate-approved input before asynchronous delivery/download.
  // Permission replies have already returned above and must not be replayed.
  try {
    journalInbound(STATE_DIR, {
      content: text,
      meta: {
        chat_id,
        ...(msgId != null ? { message_id: String(msgId) } : {}),
        user: from.username ?? String(from.id), user_id: String(from.id),
        ts: new Date((ctx.message?.date ?? 0) * 1000).toISOString(),
        ...(attachment ? { attachment_kind: attachment.kind, attachment_file_id: attachment.file_id } : {}),
      },
    })
  } catch {
    process.stderr.write('telegram channel: local inbound journal unavailable\\n')
  }

'''


def apply(directory):
    directory = Path(directory)
    source = directory / 'server.ts'
    text = source.read_text()
    helper = directory / 'rotation-journal.ts'
    wanted = Path(__file__).with_name('rotation-journal.ts').read_text()
    if EXTENSION in text and 'journalInbound(STATE_DIR' in text:
        if not helper.exists() or helper.read_text() != wanted:
            raise ValueError('Existing journal differs or is missing; review manually')
        return False
    if text.count(IMPORT) != 1 or text.count(HOOK) != 1 or EXTENSION in text:
        raise ValueError('Unsupported bridge source layout; no files changed')
    if helper.exists() and helper.read_text() != wanted:
        raise ValueError('Refusing to overwrite an unrelated journal helper')
    backup = source.with_name('server.ts.' + datetime.datetime.now().strftime('%Y%m%d-%H%M%S-%f') + '.bak')
    shutil.copy2(source, backup)
    backup.chmod(0o600)
    helper.write_text(wanted)
    source.write_text(text.replace(IMPORT, IMPORT + '\n' + EXTENSION, 1).replace(HOOK, BLOCK + HOOK, 1))
    return True


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('bridge_directory', type=Path, help='Directory containing the installed server.ts')
    args = parser.parse_args()
    try:
        print('Journal patch installed; restart the bridge to load it.' if apply(args.bridge_directory) else 'Journal patch already present.')
    except (ValueError, OSError) as error:
        parser.exit(1, str(error) + '\n')
