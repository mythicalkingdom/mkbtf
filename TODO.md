# To do

- [x] Files written by MKBTF opened and changed with the original code (NETDEMO.EXE in DOSBox-X), and the same
  random adds / deletes done by the original and by MKBTF give the same index pages: see the README.
- [ ] Still to check against NETDEMO: modify (changing a name or zip, which is a delete plus an add of a key),
  (its Rebuild F10 is done, see the README).
- [x] Variable length records (README: tested against the original's chains and NETDEMO).
- [x] `Reindex` / `Rebuild` / `Reorg` (README: tested, NETDEMO F10 gives identical files).
- [x] `DeleteAllKeys`.
- [x] `NextDiffKey` / `PrevDiffKey`, approximate position (`GetApprKeyAndRef`, `GetApprRelPos`).
- [x] Save mode: the `.DIA` journal and roll back on open (FORMAT.md section 3, README: crash tests, original agrees).
- [ ] Save mode: roll back a `.DIA` left by the original (kill DOSBox-X in the middle of a call).
- [x] Sharing a fileblock between programs on Linux / Windows (README: `OpenShared`; the DOS network calls are not
  used).  Not tried: a fileblock shared with the original NETDEMO on a real network (DOS locks cannot be mixed with
  these).  Not done: record locks that stop other programs from reading (only the lock itself is kept).
- [ ] Unpack the bonus archives (`FILER.LZH` etc.) and compare with the loose sources.
