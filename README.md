# MKBTF – B-Tree Filer 5.21 fileblocks for Free Pascal

MKBTF reads and writes the fileblocks (`.DAT` data file + `.IX` index file) of
TurboPower's B-Tree Filer 5.21 (Ralf Nagel's ISAM toolbox for Turbo / Borland
Pascal; the `BTFiler` unit family), so that files made here open in programs
built with the original `FILER` unit and the other way round. The aim is
compatibility with the 5.21 version in `original/`, not with the later
TpBTreeFiler project. The file layouts are in [FORMAT.md](FORMAT.md).

Written in the Turbo Pascal dialect (`{$MODE TP}`, `Object` types, `ShortString`s)
like the other MK units. Tested with FPC 3.2.2 on Linux.

| Folder / file | What it is |
|---|---|
| `src/MKBTF.pas` | the unit: one object type, `BTFileObj` |
| `src/MKFile`, `MKString`, `MKPlat`, `MKB.Def` | copies of the shared MK units from the MKDBF project, unchanged |
| `tests/testbtf.pas` | test program |
| `tests/btfcheck.py` | independent structure checker, written from FORMAT.md |
| `tests/btfdump.pas`, `tests/mkdemo.pas` | dump tool; makes NETDEMO-layout files and replays operations |
| `tests/mkkeys.py`, `tests/mkscenario.py`, `tests/netdemo_keys.sh`, `tests/compare_original.sh`, `tests/btfcmp.py` | run the original NETDEMO.EXE headless in DOSBox-X on the same operations as MKBTF and compare the files |
| `tests/netdemo_run.sh` | older: NETDEMO in a DOSBox-X window with screenshots (AUTOTYPE) |
| `tests/wincheck.sh` | cross-compiles the units and tests for win64 and runs them under wine (`MK_WIN64_UNITS` = the win64 run-time units; `full` adds the save-mode and several-programs tests) |
| `build.sh` | `./build.sh`, `./build.sh test`, `./build.sh clean` |
| `original/` | the Borland Pascal sources, utilities and sample files (`ADDRESS.DAT/IX`) |

## Building

The base units (`MKFile`, `MKPlat`, `MKString` ...) come from the project [mkrtl](https://github.com/mythicalkingdom/mkrtl), a git submodule: clone with `git clone --recurse-submodules` (or run `git submodule update --init`).
A sibling checkout `../mkrtl` is used first when it exists, `MKRTL=dir` overrides it.  `./build.sh` and `./build.sh test` do the rest.

## Use

```pascal
Uses MKBTF;
Var Fb: BTFileObj; Ref: LongInt; K: String;

Fb.Init('PEOPLE');
Fb.DefKey(20, False);            { key 1: 20 characters, unique }
Fb.DefKey(5, True);              { key 2: 5 characters, duplicates allowed }
Fb.BTCreate(SizeOf(PersonRec));  { makes PEOPLE.DAT and PEOPLE.IX, leaves them closed }
Fb.Open;
Ref := Fb.AddRec(Person);        { record number; check Fb.BTError }
Fb.AddKey(1, Ref, Person.Name);
K := '';
Fb.FirstKey(1, K, Ref);          { NextKey, PrevKey, LastKey, SearchKey, FindKey, FindKeyRef }
While Fb.BTError = 0 Do Begin Fb.GetRec(Ref, Person); Fb.NextKey(1, K, Ref); End;
Fb.Close;
```

Build with `fpc -Fu<path>/src -Fi<path>/src -FUbuild -FEbuild myprog.pas`.
`BTError` holds the original's error numbers (its `ERRORS` file) and is reset by each call.
`Flush` writes everything out and clears the "modified" mark in the data file; `Close` does that too.
A file the original left with the mark set is refused with 10010, as the original does.

## Checked against the original program

`original/NETDEMO.EXE` (built with the original FILER unit, a variable record address book on
`ADDRESS.DAT/IX`) was run in DOSBox-X on files from here (`tests/netdemo_run.sh`, `tests/mkdemo.pas`):

* **a copy of the original ADDRESS files changed by MKBTF** (three people added, one deleted):
  it opens without an "index defective" prompt; the new people are in the right place, the deleted one
  is gone, in name order and in zip order (duplicate zips included)
* **a fileblock MKBTF made from nothing** (130 people, so the trees have two levels): both keys browse
  from the first to the last record; the status line reads `Records:130, Sections:130, Deleted:0`
* **the same file after NETDEMO itself deleted 30 records** (its own merge / borrow code, then a clean
  quit): `btfcheck.py --minfill` passes it and so does `btfdump` (100 keys on both keys, both directions)

**The same random operations done by the original program and by MKBTF** (`tests/compare_original.sh`;
the keys are typed into NETDEMO by a small TSR made by `tests/mkkeys.py`, DOSBox-X runs without a window).
Each run starts from one file made by MKBTF, then NETDEMO (adds with F2, deletes with F4 + F3) and MKBTF
(`mkdemo replay`) do the same list of operations; both results pass `btfcheck.py --minfill`, and
`btfcmp.py` compares them page by page (header records, item counts, links, data refs, key text, free chains,
data file header and free record chain):

| run | start | operations | result |
|---|---|---|---|
| seed 1 | 130 people | 6 adds, 3 deletes, 4 adds | identical |
| seed 7 | 130 | 70 adds, 60 deletes, 40 adds | identical |
| seed 11 | 130 | 40 adds, 150 deletes, 20 adds (pages merge, the root shrinks to one page, free pages reused) | identical |
| seed 13 | 2500 (three levels) | 40 adds, 40 deletes, 20 adds | identical |

What is not compared: the padding after a key's length byte (the original leaves stale text from earlier
keys there, MKBTF writes zeros), the stale bytes after the last item of a page and in free pages, and the text of
records (NETDEMO's records carry the typed data). None of that is read.

Not done: modify (F-key edit that changes a key).

## More key calls

`NextDiffKey` / `PrevDiffKey` (the next / previous key with other text; 10240 / 10245 at the ends), `DeleteAllKeys`
(save mode: logged like any change; the pages stay in the file, as in the original), `KeyExists`, and the approximate
position calls `GetApprRelPos` / `GetApprKeyAndRef` (the original's estimate from the root and second level, ported
line by line). Tested in `testbtf`: the sample's zip codes visited key by key in both directions, 1500 keys on
three levels for the position calls (within a quarter of the true place, never falling back, the two calls agreeing),
`DeleteAllKeys` followed by new keys and a reopen. Not checked against the original program (NETDEMO does not
show these), so the position numbers are only as good as the port; `DeleteAllKeys` in save mode has no crash test.

## Reindex, Rebuild, Reorg

`Reindex`, `ReindexVar`, `Rebuild`, `RebuildVar`, `Reorg`, `ReorgVar` follow the original `reindex.pas`, `rebuild.pas`,
`reorg.pas` and their `V` forms (from `REINDEX.LZH` and `FILER.LZH`). The keys come from `DefKey` as for `BTCreate`,
the caller gives a function that builds the text of a key from a record (`BTKeyFunc`), and `Reorg` also a function
that converts a record (`BTChangeFunc`). Records are live when their first 4 bytes are 0. `Reindex` keeps the data
file and makes new index files (it works on a file whose modified mark is set, which `Open` refuses with 10010);
`Rebuild` / `Reorg` read the old data file as `NAME.SAV`, write a new fileblock without the deleted records and then
add the keys. A duplicate unique key drops that record and its keys and tells about it in `NAME.MSG`, as in the
original. `BTRexProc` is told how far the work is and can stop it; `BTAddNullKeys` is the original's `AddNullKeys`.

Checked: `testbtf` (reindex of the original `ADDRESS.DAT` gives exactly the original's two key lists; a file with the
modified mark set; fixed rebuild after deleting two thirds; `Reorg` 40 -> 50 bytes; variable rebuild after deleting
five people with notes; a duplicate key with the `.MSG` file). NETDEMO's F10 (the original `RebuildVFileBlock`) on an
MKBTF file with 130 free records gave `.DAT` and `.IX` identical to `mkdemo rebuild` (`RebuildVar`) on a copy: the data
file byte for byte, the index page by page.

Differences: the old data file is renamed to `.SAV` only if there is no `.SAV` yet (as in the original); the old index
is simply replaced. Reindex of a fixed record file also checks the record counts (error 8000), as the original does;
`ReindexVar` does not.

## Variable length records

`AddVarRec`, `PutVarRec`, `DeleteVarRec`, `GetVarRec`, `GetVarRecPart`, `GetVarRecLen` are the calls of the original
`vrec.pas`: a record of any length up to 65520 bytes is kept as a chain of ordinary records (layout in FORMAT.md). As
there, the data must start with 4 zero bytes. Not in the original: a length over 65520 is refused (10415, which the
original uses for a damaged chain) and a damaged chain is detected while reading instead of running on.

Checked:

* `testbtf` reads all 22 people of the original's `ADDRESS` file as variable records: the lengths agree with their
  `NotesLen` fields, and the chains (up to three records) are followed.
* `testbtf` makes 60 records of 4 to 65520 bytes (around every chunk boundary), puts new lengths at random 300 times,
  reads everything back, deletes everything and finds every record number on the free chain again.
* NETDEMO showed and deleted a person with a 300 byte note that MKBTF had added (`mkdemo notes <folder> 300`): the
  original read the 4 record chain (the note is on its screen) and freed all 4 records.
  (The notes of NETDEMO end with ^Z.)

## Save mode (the `.DIA` file)

`OpenSave` opens in save mode: every `AddRec` / `DeleteRec` / `AddKey` / `DeleteKey` first logs what it will change in
`NAME.DIA` (the format is in FORMAT.md, section 3), then changes the files, then cuts the `.DIA` file back to its one
byte. `Open` / `OpenSave` roll back a leftover `.DIA` file; a plain `Open` then deletes it, as the original does.
A failure in the middle of a call is rolled back at once and reported as 10001..10004.

Checked:

* `tests/savetest.py` (part of `./build.sh test`): changes a fileblock step by step, stops the program dead after the
  n-th write to the files (`BTCrashAfter`) for every n (the full run: 2023 crashes), opens again, and requires the
  state to be the one from before the step, a correct tree (`btfcheck.py`) and a 1 byte `.DIA`. 0 problems.
* The original (NETDEMO, answering Y to the save mode question) ran 35 adds / deletes on an MKBTF file without a
  problem, and left a 1 byte `.DIA`.
* MKBTF crashed after 8, 23, 57, 111 and 170 writes (`MKB_SAVE=1 MKB_CRASH=n mkdemo replay ...`); the original
  opened these (rolling back with its own code from the records MKBTF wrote) and the result is identical to
  MKBTF's roll back, page by page (only a filler byte in a key header differs: the original writes an
  uninitialised value there; nothing reads it).

Differences from the original: in save mode it takes at most one page (or record) from a free chain per call (the
log can only put one back) and extends the file instead; after a roll back it shortens `.DAT` and `.IX` to what the
restored headers say. Not undone, by the original either: the first 4 bytes of a record that `DeleteRec` freed.
Not tried: a `.DIA` left behind by the original (it would need the original to be killed in the middle of a call).

## Sharing a fileblock between programs (`OpenShared`)

Several programs, on one machine or over a network share that has byte range locks, can use one fileblock. All of
them call `OpenShared(Save)` (with the same `Save`; save mode is advisable, because without it a program that dies
in a change leaves a damaged index behind, and the modified mark is not used when sharing). Then:

* to change anything: `LockFileBlock`, the calls (`AddRec`, `DeleteRec`, `AddKey`, ...), `UnLockFileBlock`. A changing call
  without the lock gives 10398. Locking waits for the others (`BTLockRetries` times, random delay up to
  `BTLockDelayMs`) and gives 10330 if it does not get the lock.
* reading needs no lock: each call looks first at what the others have changed and drops what it has in memory
  of that. To keep the others from changing anything over several calls: `ReadLockFileBlock` ... `UnLockFileBlock`
  (10332 when it does not work). `LockFileBlock` after a `ReadLockFileBlock` and the other way round both work.
* `LockRec` / `UnLockRec` / `UnLockAllRecs` / `RecIsLocked`: a lock on one record number, taken by one program at a
  time (10335 if somebody else has it; up to 64 per program). It does not stop others from reading or from
  using `PutRec`, they are expected to ask. `PutRecLocked` changes a record that this program has locked, without the
  fileblock lock.
* `GetStation` is the number (1..`BTMaxStations` = 50) a program gets when it opens; 10358 if all are taken. A program
  that dies gives its number back, and its locks.
* Do not open the same fileblock twice in one program: locks belong to the process.
* `Reindex`, `Rebuild` and `Reorg` (they reopen the files) need the fileblock to be used by one
  program only (they are not wrapped in the locks).

The protocol is the original's (FORMAT.md section 3) but the locks are those of the platform (`fcntl` locks on Linux,
`LockFile` on Windows) on bytes far past the end of `.DIA`, so DOS programs cannot be mixed in. A program that dies
in the middle of a change: its locks vanish, the next program finds a `.DIA` that is not in its quiet state and rolls
it back.

Checked: `tests/nettest.py` (part of `./build.sh test`) runs 6 programs at the same time, each adding and deleting
records with two keys (and reading, with and without `ReadLockFileBlock`, in save mode and without), then requires
every program to find all of its own records, the total to be right and `btfcheck.py` to accept the files; also two
programs on record locks, and programs killed (`SIGKILL`) in the middle of their work, after which another program
opens the fileblock and the structure is sound. (12 programs, 300 steps each: same.) Not tried: Windows.

## Not done

* EMS page buffers (irrelevant now)
* `AsciiZeroKeys` builds
