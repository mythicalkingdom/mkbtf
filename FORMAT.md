# B-Tree Filer 5.21 file formats (original TurboPower / Nagel version)

Derived from `original/filer.pas`, `isamlow.inc`, `isamwork.inc`, `vrec.pas`,
and checked against `original/ADDRESS.DAT` + `ADDRESS.IX` (parsed cleanly: file
lengths, record counts, key counts and key ordering all match).

All integers are little-endian, Pascal records are **packed with no padding**
(the compiler is `{$A-}`-style byte layout; the only explicit filler is
`DummyFill` below). `LongInt` = int32, `Word` = uint16. Compiled with the
default `LengthByteKeys` (Pascal strings); `AsciiZeroKeys` is a build option and
would change key storage and comparison, so it is not covered.

A *fileblock* is `NAME.DAT` + `NAME.IX` (+ `NAME.DIA` journal/lock-state file
when save mode or network use is on). `.IX` is absent when the fileblock has 0 keys.

Constants fixed at compile time and baked into the format:
`PageSize = 62` items/page, `MaxKeyLen = 30`, `MaxNrOfKeys = 100`, `MaxHeight = 8`.
(A reader can derive KeyLen from the page record length, but PageSize 62 is not
stored anywhere, so it must match.)

## 1. DAT file

Array of fixed-length records of `LenRec` bytes. Record number `n` is at byte
offset `n * LenRec`. **Record 0 is the header** and is a full `LenRec` bytes
(zero-filled after the info record). User records are numbered from 1.
`LenRec >= 21`.

File length = `(NumRec + 1) * LenRec`  (`ADDRESS.DAT`: 45 * 140 = 6300).

Header (`IsamSmallInfoRec`, 21 bytes at offset 0):

| off | type    | field        | meaning |
|----:|---------|--------------|---------|
| 0   | int32   | FirstFree    | head of free-record chain, `-1` if none |
| 4   | int32   | NumberFree   | count of records on the free chain |
| 8   | int32   | NumRec       | highest record number ever allocated (file holds NumRec+1 records incl. header) |
| 12  | int32   | LenRec       | record length in bytes |
| 16  | int32   | NrOfKeys     | number of indexes (0..100); only low word is meaningful on read |
| 20  | byte    | DataBuffered | "modified/not cleanly closed" mark: set to 1 (via a 1-byte write at offset 20) when first modified in non-save mode, written 0 on clean close. On open, nonzero => error 10010 (index/header corrupted). |

Free list: a deleted record `r` stores the *previous* `FirstFree` in its first
4 bytes (int32) and becomes the new `FirstFree`; `NumberFree++`. Allocation
pops `FirstFree` (reads next link from its first 4 bytes, `NumberFree--`);
when the chain is empty (`-1`) it takes `++NumRec`. Record 0 is never freed
(delete of ref 0 is error 10135). Deleted records are *not* zeroed beyond the
link.

Header example (ADDRESS.DAT): `ff ff ff ff | 00 00 00 00 | 2c 00 00 00 | 8c 00 00 00 | 02 00 00 00 | 00`
→ no free, 0 free, NumRec=44, LenRec=140, 2 keys, clean.

Creation (`IsamCreateFileBlock`): writes `LenRec` zero bytes, then the header
with FirstFree=-1, NumberFree=0, NumRec=0, flag 0. Requires LenRec ≥ 21.

### Variable-length records (optional layer, `vrec.pas`)
Stored inside ordinary fixed records of size `S = LenRec`. Caller data must be
preceded by 4 zero bytes (so first byte of a head record is 0).
* Last 6 bytes of every chunk: `Word len` at `S-6`, `LongInt nextRef` at `S-4`.
* Head record: bytes `[0..S-7]` data, `len` = bytes used (≤ S-6), `nextRef` = first
  continuation record or 0.
* Continuation records: byte 0 = `1`, then `S-7` data bytes, `len`, `nextRef`.
  They are written last-chunk-first so each chunk's `nextRef` points to the
  following chunk; the final chunk has `nextRef`=0 and `len` = residual bytes,
  all other continuation chunks have `len = S-7`. When chained, the head's
  `len` = `S-6`.
* Max total length 0xFFF0. Delete walks `nextRef` chain deleting each.

## 2. IX file

Holds all `NrOfKeys` B-trees interleaved in *blocks*. `BlockLen = Σ LenRec_k`.
Key `k` (1-based) has `BlockOfs_k = Σ_{j<k} LenRec_j`. Page `p` of key `k` is at

    byte offset = p * BlockLen + BlockOfs_k       length LenRec_k

So the file is an array of "rows"; row `p` contains page `p` of every key
back-to-back. All keys grow together: whenever any key needs a page number
`> MaxPages`, a whole new row of `BlockLen` zero bytes is appended and
`MaxPages++` (`MaxPages` = max `NumRec` over keys, recomputed at open).
File length = `(MaxPages+1) * BlockLen` (ADDRESS.IX: 2 * 3298 = 6596).

**Page 0 of each key is its info record** (`IsamInfoRec`, 26 bytes, rest of the
`LenRec_k` slot is zeros):

| off | type  | field        | meaning |
|----:|-------|--------------|---------|
| 0   | int32 | FirstFree    | free-page chain head, -1 if none |
| 4   | int32 | NumberFree   | free page count |
| 8   | int32 | NumRec       | highest page number allocated for this key |
| 12  | int32 | LenRec       | page slot length = `(9+KeyLen)*62 + 6` |
| 16  | int32 | RootRef      | root page number, 0 = empty tree |
| 20  | byte  | ADK          | AllowDupKeys (1/0) |
| 21  | byte  | DummyFill    | 0 (pads KeysUsed to even offset) |
| 22  | int32 | KeysUsed     | number of keys currently in the tree |

`KeyLen = (LenRec - 6) / 62 - 9` must divide exactly and be 1..30
(errors 10121/10120 otherwise). ADDRESS.IX: key1 LenRec 2424 → KeyLen 30,
key2 LenRec 874 → KeyLen 5, dup keys allowed.

Free pages chain exactly like DAT records (first 4 bytes of the page slot hold
next-free; `FirstFree` updated; `NumberFree` adjusted).

### Page (`IsamPage`), on disk packed

    uint16  ItemsOnPage        0..62
    int32   BckwPageRef        leftmost child page (0 = leaf)
    Item[ItemsOnPage]          each (9 + KeyLen) bytes, contiguous from offset 6

    Item:  int32 DataRef       DAT record number
           int32 PageRef       child page to the right of this item (0 = leaf)
           byte  KeyLen_byte   Pascal length byte
           byte  chars[KeyLen] key text, padded to KeyLen; bytes past the length are
                               unspecified (the original copies the whole string
                               buffer, sample files show space padding)

Only `6 + (9+KeyLen)*ItemsOnPage` bytes are written; the tail of the page slot
is stale garbage and must be ignored. (In memory items are always 39 bytes
wide; when KeyLen=30 disk == memory.)

It is a classic Wirth B-tree (not B+): data refs live in interior nodes too.
In-order traversal: `walk(Bckw)`, then for each item: emit item, `walk(item.PageRef)`.
All leaves at the same depth; max height 8.

### Key ordering (`IsamCompKeys`, LengthByteKeys)
1. Compare bytes of the two strings (unsigned, `repe cmpsb`) over
   `min(len1,len2)` bytes. No case folding.
2. If equal prefix: shorter string sorts first.
3. If identical strings and the key has `AllowDupKeys`: order by `DataRef`
   (ascending, signed compare). So duplicates are unique `(key,dataref)` pairs.
   Without ADK an identical key is a duplicate error.
Keys longer than the index's `KeyLen` are rejected on add (not truncated).

### Insertion / deletion (for write compatibility)
Any structurally valid tree reads fine, but to match original behaviour:
* **Insert**: descend by binary search; insert into leaf. If page full (62),
  first try to balance with a sibling (right sibling if the parent slot is not
  last, else left; only if sibling < 62 items) via the parent separator;
  otherwise split: new page gets the upper 31 items (`PageSize shr 1`),
  median goes up with `PageRef = new page`, new page `BckwPageRef = median's
  old PageRef`. Root split allocates a new root whose `BckwPageRef` is the old root.
* **Delete**: leaf removal shifts items; interior deletion replaces the item
  with its in-order predecessor (rightmost item of left subtree). Underflow is
  `ItemsOnPage < 31`: borrow from a sibling (right preferred, else left) split
  evenly through the parent, or merge into a full page (62) and free the
  other page. Root with 0 items: `RootRef := BckwPageRef` and the page is freed.
* `KeysUsed` inc/dec on successful add/delete.

## 3. DIA file (save mode journal; network state)
`NAME.DIA` is made when the fileblock is opened in *save mode* (or for network
use).  Byte 0 is a dummy (it is a lock byte in the network case); the content
starts at offset 1.  A file of exactly 1 byte means "nothing to undo".  Without
save mode the original deletes a leftover `.DIA` on open - after rolling it back
if it was not 1 byte.

In save mode the modified mark (DAT byte 20) is **not** used.  Instead every
changing call (AddRec, DeleteRec, AddKey, DeleteKey) first writes undo records to
the `.DIA` file, flushes it, then changes `.DAT`/`.IX`, flushes them, and at last
truncates the `.DIA` file back to 1 byte.  Records, written one after the other:

* **header record**, 34 bytes: `Word 1000`, `Word ind` (0 = DAT header, else the
  key number), the 26 byte info record *as it was before the call* (same layout
  as in the files; for ind 0 the 5th int32 is NrOfKeys, byte 20 the mark),
  `int32 SFF`.  SFF is -2 when the head of the free chain did not change, else
  the head after the call took a free record/page (needed because that
  record's first 4 bytes, the chain link, are overwritten by its new contents;
  rollback writes SFF into the old head record again).
* **page record**, `K + 8` bytes with `K = 6 + ItemsOnPage*(9+KeyLen)` = the
  packed page length: `Word ItemsOnPage`, `Word keyNr`, then bytes 4..K-1 of the
  packed page (so `keyNr` replaces the low half of BckwPageRef), `int32 pageRef`,
  `int32 BckwPageRef`.  The page as it was before the call; one per page that is
  changed or freed (not for pages the call allocated).
* **end** `Word 2000` (only in the network form, see below).

Rolling back (`IsamRepairFileBlock`): read the records from offset 1; header
record: if SFF <> -2 then FirstFree := SFF and the old head (the record's own
FirstFree field) is put on the chain again (writes SFF into it), then all five
fields and key data are taken from the record and written; page record: write
the K bytes back to page `pageRef` of key `keyNr`; stop at `Word 2000` or at the
end of the file (a record cut off by the crash is ignored - the data files had
not been touched yet).  Then the file is cut to 1 byte.  The original does not
shorten `.DAT`/`.IX`; MKBTF cuts them to the length the restored headers
say.  The sizes come from the headers as read from the files at that moment, not from a station's memory: another station may have added records since it last looked, and cutting to its old sizes would destroy them.  What the original does not undo: a record deleted by DeleteRec had its
first 4 bytes overwritten with the chain link.

Network form (shared use; `OpenShared`): a quiet `.DIA` has the length
`FlagSetLen * (MaxNrOfWS + 1) + 3` with `Word 2000` at offset 1, `FlagSetLen =
1 + ((NrOfKeys + 1) shr 3)`, `MaxNrOfWS` = 50; from offset 3 there is one flag set
of `FlagSetLen` bytes for each station number 0..50 (0 is not used).  Bit n of
a station's set (n = 0 for the DAT header, 1.. for keys) says that another
station changed that key since this station looked; bit `NrOfKeys + 1` says that
something changed at all (the original uses it for "reload everything").  A
station that unlocks puts its changed keys into everybody else's set and clears
its own.  A `.DIA` of another length, or without 2000 at offset 1 (e.g. a station
died in the middle of a change in save mode, where the log lives in the same
file), is rolled back and all sets are filled with ones.  The protocol is the original's, the locks are not
(the original used DOS 5C00h locks on these same ranges; here they are fcntl /
LockFile locks on offsets `$40000000 + ...`, past the end of the file):

* part one = byte 0, part two = bytes 3..end of the flag area; changing needs both
  (`LockFileBlock`), reading needs a station's own flag set (bytes `3 + ws*FlagSetLen`,
  `FlagSetLen` long), which keeps a changing station out of part two;
* station number: MKBTF locks the byte `$40001000 + n` (n = 1..50) for as long as
  the fileblock is open, the first one that works is the number;
* record n: the byte `$60000000 + n`.

MKBTF notes: it takes at most one record/page from a free chain per call in save
mode (the log can restore only the first), and grows the file instead.

## 4. Quick compatibility checklist
* Header magic: none. Validity = `LenRec`, `NrOfKeys ≤ 100`, clean flag byte 0,
  file-length consistency.
* To be openable by the original, a writer must: keep DAT[20] = 0 on clean close,
  keep `NumRec`/`MaxPages`-derived file lengths exact, zero-fill new IX rows,
  keep `KeysUsed`, `RootRef`, free-chains consistent, and use PageSize 62.
* Not yet examined: the `.LZH` archives (FILER.LZH, NETFILER.LZH, REINDEX.LZH,
  PREALLOC.LZH, OOFILER.LZH) — `LHARC.EXE` is DOS-only; `lha`/`7z` can unpack
  them if we need network locking details or the docs.
