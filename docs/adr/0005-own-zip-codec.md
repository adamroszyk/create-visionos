# ADR 0005: Own minimal ZIP codec (MiniZip)

- Status: Accepted
- Date: 2026-10-09

## Context
A `.tilt` file is a 16-byte `tilT` header followed by a stored ZIP whose central-directory offsets are **relative to byte 16**. We verified this on all 36 sample sketches.
- Off-the-shelf readers that assume absolute offsets fail on these files.
- USDZ needs a ZIP writer with 64-byte data alignment.

## Decision
`MiniZip`, about 350 lines, no dependencies:
- **Reader:** EOCD scan, prefix-delta correction (the same approach as Python's `zipfile`), stored and deflate (Apple `Compression`, raw DEFLATE), data descriptors, ZIP64.
- **Writer:** stored entries with CRC32. A USDZ alignment option is task EXP-USDZ-01.

## Consequences
- Fully unit-tested on macOS.
- One codec serves `.tilt`, USDZ, and optional embedded media.
