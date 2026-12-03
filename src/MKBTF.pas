{ SPDX-License-Identifier: GPL-3.0-or-later }
Unit MKBTF;          {B-Tree Filer 5.21 compatible fileblocks}
{$I MKB.Def}

(*
     MKBTF - reads and writes the fileblocks of TurboPower's B-Tree Filer
     5.21 (the Borland Pascal ISAM toolbox by Ralf Nagel), so that files
     made here can be opened by programs built with the original FILER unit
     and the other way round.  The file layouts are described in FORMAT.md.

     A fileblock is NAME.DAT (fixed length records, record 0 is the header)
     and NAME.IX (the B-trees of up to 100 keys).  Key strings are Pascal
     strings (the original's LengthByteKeys build, the default), at most
     30 characters.  A key is a pair of text and record number; a key that
     allows duplicates may occur many times, ordered by record number.

       Fb.Init('PEOPLE');
       Fb.DefKey(20, False);           {key 1: 20 characters, unique}
       Fb.DefKey(5, True);             {key 2: 5 characters, duplicates ok}
       Fb.BTCreate(SizeOf(PersonRec)); {makes PEOPLE.DAT and PEOPLE.IX}
       Fb.Open;
       Ref := Fb.AddRec(Person);
       Fb.AddKey(1, Ref, Person.Name);
       ...
       K := '';  Fb.FirstKey(1, K, Ref);
       While Fb.BTError = 0 Do
         Begin
         Fb.GetRec(Ref, Person);
         Fb.NextKey(1, K, Ref);
         End;
       Fb.Close;

     Errors are reported in the BTError field (0 = ok) and use the numbers of
     the original (its ERRORS file); it is reset at the start of each call.
     The original's save mode (.DIA file), network locking and EMS page
     buffers are not built; this is the single user, non save mode fileblock.
     A file the original left open (the modified mark in the header is set)
     is refused with 10010, as it would be there.
*)

Interface

Const
  BTPageSize = 62;        {items per page, fixed in the file format}
  BTMaxKeyLen = 30;
  BTMaxKeys = 100;
  BTMaxHeight = 8;
  BTCacheSize = 48;       {pages held in memory}
  BTInfoLen = 21;         {bytes of the header in record 0 of the DAT file}

  {error numbers, as in the original B-Tree Filer}
  btErrCorrupt = 10010;       {index file probably corrupt}
  btErrRecLen = 10020;        {record length out of range}
  btErrNumKeys = 10050;       {invalid number of keys}
  btErrKeyLen = 10055;        {key length out of range (create)}
  btErrNotOpen = 10080;
  btErrKeyTooLong = 10125;    {key longer than the index key length}
  btErrPutZero = 10130;       {write to record 0}
  btErrDelZero = 10135;       {delete record 0}
  btErrBadKeyNr = 10164;
  btErrFreeList = 10170;      {free record list corrupt}
  btErrNoMatch = 10200;       {no matching key}
  btErrNoLarger = 10210;      {no key found and no larger keys}
  btErrNotFound = 10220;      {key to delete not found}
  btErrDuplicate = 10230;     {cannot add duplicate key}
  btErrNoNext = 10250;
  btErrNoPrev = 10260;
  btErrNoPair = 10270;        {no matching key and record number}
  btErrReadOnly = 10397;
  btErrBadRef = 10136;        {record number beyond the end (not in the original)}
  btErrNoData = 10410;        {no data file or .SAV file}
  btErrMemory = 10411;
  btErrTooLong = 10412;       {record length over what is possible}
  btErrAborted = 10413;       {reindex stopped by the caller}
  btErrRexAbort = 10460;      {reorganization stopped by the caller}
  btErrCounts = 8000;         {reindex: record counts do not agree with the header}
  btErrLockFB = 10330;        {fileblock lock failed}
  btErrReadLockFB = 10332;
  btErrLockRec = 10335;
  btErrLockMem = 10337;
  btErrUnlockFB = 10340;
  btErrUnlockRead = 10341;
  btErrUnlockRec = 10345;
  btErrOpenLocked = 10355;    {a lock prevents the open}
  btErrNoStation = 10358;     {all station numbers are in use (not in the original)}
  btErrMustLock = 10398;      {the fileblock must be locked}
  btErrLockPrevents = 10399;
  btErrVarRec = 10415;        {variable length record too long or its chain is damaged}
  BTMaxVarRec = $FFF0;        {longest variable length record}
  btErrIOBase = 9500;         {9500 + the I/O error number}
  btErrSaveAddRec = 10001;    {serious I/O error in save mode, rolled back}
  btErrSaveDelRec = 10002;
  btErrSaveAddKey = 10003;
  btErrSaveDelKey = 10004;
  btErrSaveDelAll = 10005;
  btErrNoDiffNext = 10240;    {no next key that differs}
  btErrNoDiffPrev = 10245;
  btErrEmptyKeyA = 10280;     {GetApprKeyAndRef: no keys}
  btErrEmptyKeyB = 10285;     {GetApprRelPos: no keys}
  btErrApprArg = 10420;       {GetApprKeyAndRef: bad scale or position}
  btErrApprScale = 10425;     {GetApprRelPos: scale 0}
  btErrRepair = 10180;        {rolling back from the .DIA file failed}
  btErrRepairRO = 10430;      {no repair in read only mode}
  btErrDiaRO = 10440;         {.DIA file needs a repair, file is read only}


Const
  BTCrashAfter: LongInt = -1;    {tests only: stop the program (Halt 99) after this many
                                  writes to the files, as a crash would; -1 = never}

{ Routines the caller gives to Reindex / Rebuild / Reorg.
  BTKeyFunc makes the text of key KeyNr from a record; BTChangeFunc turns an
  old record into a new one (False = leave it out); BTRexFunc is told how far
  the work is (KeyNr 0 = while copying the records) and can return False to
  stop it (error 10413 / 10460). }
Type BTKeyFunc = Function(Var Rec; KeyNr: Word): String;
Type BTChangeFunc = Function(Var OldRec, NewRec; Var Len: Word): Boolean;
Type BTRexFunc = Function(KeyNr: Word; Read, Written: LongInt; Var Rec; Len: Word): Boolean;

Const
  BTMaxStations = 50;          {stations (programs) that can share a fileblock; part of the format}
  BTLockRetries: Word = 200;   {tries for a lock that is held by another station}
  BTLockDelayMs: Word = 25;    {at most this many milliseconds between tries (random)}
  BTAddNullKeys: Boolean = True;     {False: records whose key text is empty get no such key}
  BTRexProc: BTRexFunc = Nil;

Type BTItem = Record
  DataRef: LongInt;
  PageRef: LongInt;
  KeyStr: String[BTMaxKeyLen];
  End;

Type BTPage = Record
  ItemsOnPage: Word;
  BckwPageRef: LongInt;
  ItemArray: Array[1..BTPageSize] of BTItem;
  End;
Type BTPagePtr = ^BTPage;

Type BTEntry = Record           {a page in the cache; Page must stay first}
  Page: BTPage;
  Ref: LongInt;
  KeyNr: Word;
  Used: Boolean;
  Dirty: Boolean;
  Stamp: LongInt;
  End;
Type BTEntryPtr = ^BTEntry;

Type BTStep = Record
  PageRef: LongInt;
  ItemInd: Integer;
  End;

Type BTKeyInfo = Record         {the header of the data file (0) or of a key}
  FirstFree: LongInt;
  NumberFree: LongInt;
  NumRec: LongInt;
  LenRec: LongInt;
  RootRef: LongInt;             {keys only}
  NumKeys: LongInt;             {keys only: how many keys the tree holds}
  AllowDup: Boolean;
  KeyLen: Word;
  BlockOfs: LongInt;
  Changed: Boolean;
  ChgLock: Boolean;             {network: changed since the fileblock was locked}
  DiaPos0: LongInt;             {save mode: where this operation logged the header (-1 none)}
  HeadBefore: LongInt;          {save mode: FirstFree when the operation began}
  Popped: Boolean;              {save mode: the operation took the head of the free chain}
  SeqOK: Boolean;               {the path is a valid position}
  PathInd: Word;
  Path: Array[1..BTMaxHeight] of BTStep;
  End;
Type BTKeyInfoPtr = ^BTKeyInfo;

Type BTType = Record
  Name: String[128];
  DatFile: File;
  IxFile: File;
  DatName: String[255];
  IxName: String[255];
  Opened: Boolean;
  ReadOnly: Boolean;
  Dirty: Boolean;               {modified mark set in the file}
  Save: Boolean;                {save mode: changes are logged in the .DIA file}
  DiaFile: File;
  DiaName: String[255];
  DiaOpen: Boolean;
  DiaPos: LongInt;              {where the next log record goes}
  DiaDirty: Boolean;            {log records not yet flushed to disk}
  Net: Boolean;                 {shared with other programs: locking}
  WS: Word;                     {this program's station number, 1..BTMaxStations}
  SetLen: Word;                 {bytes of one station's flag set}
  DiaLenM3: LongInt;
  Locked, ReadLocked, FlagSetReadLocked, ReloadAll: Boolean;
  Modified: Boolean;            {something was changed since the fileblock was locked}
  Depth: Integer;
  NLocks: Word;
  LockRefs: Array[1..64] of LongInt;
  NRef: Word;
  RefList: Array[1..160] of LongInt;  {pages the operation has logged or created: Ref*128+Key}
  NrOfKeys: Word;
  BlockLen: LongInt;
  MaxPages: LongInt;
  Info: Array[0..BTMaxKeys] of BTKeyInfoPtr;
  Cache: Array[1..BTCacheSize] of BTEntryPtr;
  Clock: LongInt;
  NDef: Word;                   {keys defined for BTCreate}
  DefLen: Array[1..BTMaxKeys] of Word;
  DefDup: Array[1..BTMaxKeys] of Boolean;
  End;


Type BTTypePtr = ^BTType;

Type BTFlags = Array[0..15] of Byte;      {the keys that changed: bit n = key n, bit NrOfKeys + 1 = anything}

Type BTFileObj = Object
  BTError: Word;
  BT: ^BTType;
  Constructor Init(Nm: String);
  Destructor Done; Virtual;
  Procedure DefKey(KeyLen: Word; AllowDup: Boolean);
  Procedure BTCreate(RecLen: LongInt);
  Procedure Open;
  Procedure OpenRead;
  Procedure OpenSave;               {save mode: .DIA file, changes are rolled back after a crash}
  { Sharing with other programs.  Every program uses OpenShared; all of them
    with the same Save.  To change anything: LockFileBlock, the changes,
    UnLockFileBlock.  Reading needs no lock, but a ReadLockFileBlock keeps
    the others from changing anything until UnLockFileBlock. }
  Procedure OpenShared(Save: Boolean);
  Function  IsShared: Boolean;
  Function  GetStation: Word;
  Procedure LockFileBlock;
  Procedure ReadLockFileBlock;
  Procedure UnLockFileBlock;
  Function  IsLocked: Boolean;
  Function  IsReadLocked: Boolean;
  Procedure LockRec(Ref: LongInt);              {records: only the program holding the lock changes it}
  Procedure UnLockRec(Ref: LongInt);
  Procedure UnLockAllRecs;
  Function  RecIsLocked(Ref: LongInt): Boolean;  {locked by this program}
  Procedure GetRecLocked(Ref: LongInt; Var Rec);  {no synchronisation: the record is locked by this program}
  Procedure PutRecLocked(Ref: LongInt; Var Rec);  {the same for changing: needs LockRec, not LockFileBlock}
  Function  OtherStationChangedKey(KN: Word): Boolean;
  Procedure Close;
  Procedure Flush;
  Function  IsOpen: Boolean;
  Function  IsReadOnly: Boolean;
  Function  IsSaveMode: Boolean;
  Function  GetDiaFileName: String;
  Function  GetFileName: String;
  Function  GetIndexFileName: String;
  Function  GetNumKeys: Word;
  Function  GetRecLen: LongInt;
  Function  GetNumRecs: LongInt;                 {records in use}
  Function  GetKeyLen(KN: Word): Word;
  Function  KeyAllowsDup(KN: Word): Boolean;
  Function  GetKeyCount(KN: Word): LongInt;      {keys in the tree}
  Function  AddRec(Var Rec): LongInt;
  { variable length records, kept in chains of ordinary records (layout in
    FORMAT.md).  The data must begin with 4 zero bytes.  Not for use on records
    that also have fixed meaning. }
  Function  AddVarRec(Var Source; Len: Word): LongInt;
  Procedure PutVarRec(Ref: LongInt; Var Source; Len: Word);
  Procedure DeleteVarRec(Ref: LongInt);
  Procedure GetVarRec(Ref: LongInt; Var Dest; Var Len: Word);
  Procedure GetVarRecPart(Ref: LongInt; Var Dest; Var Len: Word);   {Len = most to read}
  Procedure GetVarRecLen(Ref: LongInt; Var Len: Word);
  { Rebuilding.  The keys come from DefKey as for BTCreate; the file is
    closed first.  Records are live when their first 4 bytes are 0.
    Reindex: keeps the data file as it is, makes the index files new.
    Rebuild: also drops the deleted records (the old data file is kept as
    NAME.SAV until the new one is complete; a NAME.SAV found is taken as the
    old data file).  Reorg: Rebuild with another record length and a routine
    that converts the records.  The Var forms are for variable length
    records.  A duplicate key (unique key) does not stop the work: the record
    and its keys are left out and written to NAME.MSG. }
  Procedure Reindex(Build: BTKeyFunc);
  Procedure ReindexVar(Build: BTKeyFunc);
  Procedure Rebuild(RecLen: LongInt; Build: BTKeyFunc);
  Procedure RebuildVar(RecLen: LongInt; Build: BTKeyFunc);
  Procedure Reorg(OldLen, NewLen: LongInt; Build: BTKeyFunc; Change: BTChangeFunc);
  Procedure ReorgVar(OldLen, NewLen: LongInt; MaxDiff: Word; Build: BTKeyFunc; Change: BTChangeFunc);
  Procedure GetRec(Ref: LongInt; Var Rec);
  Procedure PutRec(Ref: LongInt; Var Rec);
  Procedure DeleteRec(Ref: LongInt);
  Procedure AddKey(KN: Word; Ref: LongInt; Key: String);
  Procedure DeleteKey(KN: Word; Ref: LongInt; Key: String);
  Procedure ClearKey(KN: Word);                  {forget the position}
  Function  KeyExists(KN: Word; Key: String; Ref: LongInt): Boolean;
  Procedure NextDiffKey(KN: Word; Var Key: String; Var Ref: LongInt);   {next key with other text}
  Procedure PrevDiffKey(KN: Word; Var Key: String; Var Ref: LongInt);   {previous key with other text}
  Procedure DeleteAllKeys(KN: Word);
  { where a key is in the tree, and which key is at a place, roughly, from the
    top two levels of the tree: RelPos in 0..Scale }
  Procedure GetApprRelPos(KN: Word; Var RelPos: Word; Scale: Word; Key: String; Ref: LongInt);
  Procedure GetApprKeyAndRef(KN: Word; RelPos, Scale: Word; Var Key: String; Var Ref: LongInt);
  Procedure FindKey(KN: Word; Key: String; Var Ref: LongInt);
  Procedure FindKeyRef(KN: Word; Key: String; Ref: LongInt);
  Procedure SearchKey(KN: Word; Var Key: String; Var Ref: LongInt);
  Procedure FirstKey(KN: Word; Var Key: String; Var Ref: LongInt);
  Procedure LastKey(KN: Word; Var Key: String; Var Ref: LongInt);
  Procedure NextKey(KN: Word; Var Key: String; Var Ref: LongInt);
  Procedure PrevKey(KN: Word; Var Key: String; Var Ref: LongInt);
  { for the tests }
  Procedure GetKeyHeader(KN: Word; Var FirstFree, NumberFree, NumRec, RootRef: LongInt);
  Procedure GetPageCopy(KN: Word; Ref: LongInt; Var Pg: BTPage);
  Private
  Function  CheckKey(KN: Word): Boolean;
  Function  CheckWrite: Boolean;
  Function  FileBase(Ext: String; MustExist: Boolean): String;
  Function  ReadBlock(Var F: File; Pos: LongInt; Var Buf; Len: LongInt): Boolean;
  Function  WriteBlock(Var F: File; Pos: LongInt; Var Buf; Len: LongInt): Boolean;
  Function  WriteZeros(Var F: File; Pos, Len: LongInt): Boolean;
  Procedure MakeInfo(From: Word);
  Procedure FreeInfo;
  Procedure CloseFiles;
  Procedure OpenFiles(RO, Sv, Nt: Boolean);
  Function  TryLock(Start, Len: LongInt; Wait: Boolean): Boolean;
  Procedure NetUnLock(Start, Len: LongInt);
  Function  NetLockPart1: Boolean;
  Function  NetLockPart2: Boolean;
  Procedure NetUnLockPart1;
  Procedure NetUnLockPart2;
  Function  NetLockMine(Wait: Boolean): Boolean;
  Procedure NetUnLockMine;
  Function  NetFlagsValid: Boolean;
  Procedure NetGetFlags(Var FS: BTFlags);
  Procedure NetPutFlags(Var FS: BTFlags; Complete: Boolean);
  Procedure NetResetMine;
  Procedure NetReact(Var FS: BTFlags);
  Procedure NetReadPrefix(HaveLock: Boolean);
  Procedure NetBuildAndPut;
  Procedure NetFinishOpen;
  Function  NetEnter(Kind: Char): Boolean;
  Procedure NetLeave;
  Procedure GetRecIn(Ref: LongInt; Var Rec);
  Procedure GetVarRecIn(Ref: LongInt; Var Dest; Var Len: Word);
  Procedure GetVarRecPartIn(Ref: LongInt; Var Dest; Var Len: Word);
  Procedure GetVarRecLenIn(Ref: LongInt; Var Len: Word);
  Function KeyExistsIn(KN: Word; Key: String; Ref: LongInt): Boolean;
  Procedure NextDiffKeyIn(KN: Word; Var Key: String; Var Ref: LongInt);
  Procedure PrevDiffKeyIn(KN: Word; Var Key: String; Var Ref: LongInt);
  Procedure GetApprRelPosIn(KN: Word; Var RelPos: Word; Scale: Word; Key: String; Ref: LongInt);
  Procedure GetApprKeyAndRefIn(KN: Word; RelPos, Scale: Word; Var Key: String; Var Ref: LongInt);
  Procedure FindKeyIn(KN: Word; Key: String; Var Ref: LongInt);
  Procedure FindKeyRefIn(KN: Word; Key: String; Ref: LongInt);
  Procedure SearchKeyIn(KN: Word; Var Key: String; Var Ref: LongInt);
  Procedure FirstKeyIn(KN: Word; Var Key: String; Var Ref: LongInt);
  Procedure LastKeyIn(KN: Word; Var Key: String; Var Ref: LongInt);
  Procedure NextKeyIn(KN: Word; Var Key: String; Var Ref: LongInt);
  Procedure PrevKeyIn(KN: Word; Var Key: String; Var Ref: LongInt);
  Procedure GetKeyHeaderIn(KN: Word; Var FirstFree, NumberFree, NumRec, RootRef: LongInt);
  Procedure GetPageCopyIn(KN: Word; Ref: LongInt; Var Pg: BTPage);
  Function GetNumRecsIn: LongInt;
  Function GetKeyCountIn(KN: Word): LongInt;
  Function AddRecIn(Var Rec): LongInt;
  Procedure PutRecIn(Ref: LongInt; Var Rec);
  Procedure DeleteRecIn(Ref: LongInt);
  Procedure AddKeyIn(KN: Word; Ref: LongInt; Key: String);
  Procedure DeleteKeyIn(KN: Word; Ref: LongInt; Key: String);
  Function AddVarRecIn(Var Source; Len: Word): LongInt;
  Procedure PutVarRecIn(Ref: LongInt; Var Source; Len: Word);
  Procedure DeleteVarRecIn(Ref: LongInt);
  Procedure DeleteAllKeysIn(KN: Word);
  Procedure DiaWrite(Var Buf; Len: LongInt);
  Procedure DiaSync;
  Procedure DiaReduce;
  Procedure PackInfo(Ind: Word; Var B);
  Procedure OpBegin(Ind: Word);
  Procedure OpEnd(Err: Word);
  Procedure LogPage(KN: Word; Ref: LongInt);
  Procedure Touch(P: BTPagePtr);
  Function  Repair: Boolean;
  Procedure Rollback;
  Function  AddRecWork(Var Rec): LongInt;
  Function  AddVarRest(Src: Pointer; Len: LongInt): LongInt;
  Procedure CreateIndex;
  Procedure AddAllKeys(Build: BTKeyFunc; IsVar: Boolean; ExpRead, ExpDel: LongInt; Check: Boolean; AbortErr: Word);
  Procedure DoReindex(Build: BTKeyFunc; IsVar: Boolean);
  Procedure DoReorg(OldLen, NewLen: LongInt; MaxDiff: Word; IsVar: Boolean; Build: BTKeyFunc; Change: BTChangeFunc);
  Procedure DeleteRecWork(Ref: LongInt);
  Procedure AddKeyWork(KN: Word; Ref: LongInt; Key: String);
  Procedure DeleteKeyWork(KN: Word; Ref: LongInt; Key: String);
  Function  PutInfo(Ind: Word): Boolean;
  Function  GetInfo(Ind: Word; Var IndFlag: Boolean): Boolean;
  Procedure MarkDirty;
  Procedure NewRec(Ind: Word; Var Ref: LongInt);
  Procedure DeleteRecOrPage(Ind: Word; Ref: LongInt);
  Procedure WritePage(E: BTEntryPtr);
  Function  FlushPages: Boolean;
  Function  Victim: BTEntryPtr;
  Procedure GetPage(KN: Word; Ref: LongInt; Var P: BTPagePtr);
  Procedure NewPage(KN: Word; Var Ref: LongInt; Var P: BTPagePtr);
  Procedure ReturnPage(Var P: BTPagePtr);
  Procedure LookFor(KN: Word; Var Ref: LongInt; Var Key: String; Var Found: Boolean);
  Procedure StepNext(KN: Word; Var Key: String; Var Ref: LongInt);
  Procedure StepPrev(KN: Word; Var Key: String; Var Ref: LongInt);
  End;


Implementation

Uses MKFile, MKPlat;


Function CompKeys(Var K1, K2: String; Ref1, Ref2: LongInt; Dup: Boolean): Integer;
  Var
    L, i: Word;

  Begin
  L := Length(K1);
  If Length(K2) < L Then
    L := Length(K2);
  For i := 1 to L Do
    Begin
    If K1[i] <> K2[i] Then
      Begin
      If K1[i] < K2[i] Then
        CompKeys := -1
      Else
        CompKeys := 1;
      Exit;
      End;
    End;
  If Length(K1) < Length(K2) Then
    CompKeys := -1
  Else If Length(K1) > Length(K2) Then
    CompKeys := 1
  Else If (Dup) and (Ref1 <> Ref2) Then
    Begin
    If Ref1 < Ref2 Then
      CompKeys := -1
    Else
      CompKeys := 1;
    End
  Else
    CompKeys := 0;
  End;


Constructor BTFileObj.Init(Nm: String);
  Begin
  New(BT);
  FillChar(BT^, SizeOf(BT^), 0);
  BT^.Name := Nm;
  BT^.Opened := False;
  BTError := 0;
  End;


Destructor BTFileObj.Done;
  Begin
  If BT^.Opened Then
    Close;
  FreeInfo;
  Dispose(BT);
  End;


Function BTFileObj.IsOpen: Boolean;
  Begin
  IsOpen := BT^.Opened;
  End;


Function BTFileObj.IsReadOnly: Boolean;
  Begin
  IsReadOnly := BT^.ReadOnly;
  End;


Function BTFileObj.IsSaveMode: Boolean;
  Begin
  IsSaveMode := BT^.Opened and BT^.Save;
  End;


Function BTFileObj.GetDiaFileName: String;
  Begin
  GetDiaFileName := FileBase('DIA', False);
  End;


Function BTFileObj.GetFileName: String;
  Begin
  GetFileName := BT^.DatName;
  End;


Function BTFileObj.GetIndexFileName: String;
  Begin
  GetIndexFileName := BT^.IxName;
  End;


Function BTFileObj.GetNumKeys: Word;
  Begin
  GetNumKeys := BT^.NrOfKeys;
  End;


Function BTFileObj.GetRecLen: LongInt;
  Begin
  GetRecLen := 0;
  If BT^.Opened Then
    GetRecLen := BT^.Info[0]^.LenRec;
  End;


Function BTFileObj.GetNumRecsIn: LongInt;
  Begin
  GetNumRecsIn := 0;
  If BT^.Opened Then
    GetNumRecsIn := BT^.Info[0]^.NumRec - BT^.Info[0]^.NumberFree;
  End;


Function BTFileObj.GetKeyLen(KN: Word): Word;
  Begin
  GetKeyLen := 0;
  If BT^.Opened and (KN >= 1) and (KN <= BT^.NrOfKeys) Then
    GetKeyLen := BT^.Info[KN]^.KeyLen;
  End;


Function BTFileObj.KeyAllowsDup(KN: Word): Boolean;
  Begin
  KeyAllowsDup := False;
  If BT^.Opened and (KN >= 1) and (KN <= BT^.NrOfKeys) Then
    KeyAllowsDup := BT^.Info[KN]^.AllowDup;
  End;


Function BTFileObj.GetKeyCountIn(KN: Word): LongInt;
  Begin
  GetKeyCountIn := 0;
  If BT^.Opened and (KN >= 1) and (KN <= BT^.NrOfKeys) Then
    GetKeyCountIn := BT^.Info[KN]^.NumKeys;
  End;


Procedure BTFileObj.GetKeyHeaderIn(KN: Word; Var FirstFree, NumberFree, NumRec, RootRef: LongInt);
  Begin
  FirstFree := 0;
  NumberFree := 0;
  NumRec := 0;
  RootRef := 0;
  If BT^.Opened and (KN <= BT^.NrOfKeys) Then
    Begin
    FirstFree := BT^.Info[KN]^.FirstFree;
    NumberFree := BT^.Info[KN]^.NumberFree;
    NumRec := BT^.Info[KN]^.NumRec;
    RootRef := BT^.Info[KN]^.RootRef;
    End;
  End;


Function BTFileObj.CheckKey(KN: Word): Boolean;
  Begin
  CheckKey := False;
  If Not BT^.Opened Then
    BTError := btErrNotOpen
  Else If (KN < 1) or (KN > BT^.NrOfKeys) Then
    BTError := btErrBadKeyNr
  Else
    CheckKey := True;
  End;


Function BTFileObj.CheckWrite: Boolean;
  Begin
  CheckWrite := False;
  If Not BT^.Opened Then
    BTError := btErrNotOpen
  Else If BT^.ReadOnly Then
    BTError := btErrReadOnly
  Else
    CheckWrite := True;
  End;


{ NAME.EXT, in the upper or the lower case form that exists.  A name that
  already has this extension is taken as it is. }
Function BTFileObj.FileBase(Ext: String; MustExist: Boolean): String;
  Var
    B: String;
    i, Dot: Word;
    U, L, E: String;

  Begin
  B := BT^.Name;
  Dot := 0;
  For i := 1 to Length(B) Do
    Begin
    If (B[i] = '/') or (B[i] = '\') Then
      Dot := 0
    Else If B[i] = '.' Then
      Dot := i;
    End;
  If Dot > 0 Then
    Begin
    E := Copy(B, Dot + 1, 255);
    For i := 1 to Length(E) Do
      E[i] := UpCase(E[i]);
    If E = Ext Then
      B := Copy(B, 1, Dot - 1);
    End;
  U := B + '.' + Ext;
  L := B + '.';
  For i := 1 to Length(Ext) Do
    L := L + Chr(Ord(Ext[i]) + 32);
  FileBase := U;
  If FileExist(U) Then
    Exit;
  If FileExist(L) Then
    Begin
    FileBase := L;
    Exit;
    End;
  If (Not MustExist) and (Dot > 0) and (Dot = Length(B) + 1 - Length(Ext) - 1) Then
    FileBase := L;
  End;


Procedure CrashPoint;
  Begin
  If BTCrashAfter > 0 Then
    Begin
    Dec(BTCrashAfter);
    If BTCrashAfter = 0 Then
      Halt(99);
    End;
  End;


Function BTFileObj.ReadBlock(Var F: File; Pos: LongInt; Var Buf; Len: LongInt): Boolean;
  Var
    Got: LongInt;

  Begin
  ReadBlock := False;
  Seek(F, Pos);
  BTError := IoResult;
  If BTError <> 0 Then
    Begin
    Inc(BTError, btErrIOBase);
    Exit;
    End;
  BlockRead(F, Buf, Len, Got);
  BTError := IoResult;
  If BTError <> 0 Then
    Inc(BTError, btErrIOBase)
  Else If Got <> Len Then
    BTError := 10070
  Else
    ReadBlock := True;
  End;


Function BTFileObj.WriteBlock(Var F: File; Pos: LongInt; Var Buf; Len: LongInt): Boolean;
  Var
    Got: LongInt;

  Begin
  WriteBlock := False;
  If BT^.DiaDirty and (@F <> @BT^.DiaFile) Then
    Begin
    DiaSync;
    If BTError <> 0 Then
      Exit;
    End;
  Seek(F, Pos);
  BTError := IoResult;
  If BTError <> 0 Then
    Begin
    Inc(BTError, btErrIOBase);
    Exit;
    End;
  BlockWrite(F, Buf, Len, Got);
  BTError := IoResult;
  If BTError <> 0 Then
    Inc(BTError, btErrIOBase)
  Else If Got <> Len Then
    BTError := 10075
  Else
    Begin
    WriteBlock := True;
    CrashPoint;
    End;
  End;


Function BTFileObj.WriteZeros(Var F: File; Pos, Len: LongInt): Boolean;
  Var
    Z: Array[1..1024] of Byte;
    N: LongInt;

  Begin
  If BT^.DiaDirty Then
    Begin
    DiaSync;
    If BTError <> 0 Then
      Begin
      WriteZeros := False;
      Exit;
      End;
    End;
  WriteZeros := False;
  FillChar(Z, SizeOf(Z), 0);
  While Len > 0 Do
    Begin
    N := Len;
    If N > SizeOf(Z) Then
      N := SizeOf(Z);
    If Not WriteBlock(F, Pos, Z, N) Then
      Exit;
    Inc(Pos, N);
    Dec(Len, N);
    End;
  WriteZeros := True;
  End;


Procedure BTFileObj.MakeInfo(From: Word);
  Var
    i: Word;

  Begin
  For i := From to BT^.NrOfKeys Do
    Begin
    If BT^.Info[i] = Nil Then
      New(BT^.Info[i]);
    FillChar(BT^.Info[i]^, SizeOf(BTKeyInfo), 0);
    BT^.Info[i]^.FirstFree := -1;
    BT^.Info[i]^.SeqOK := True;
    End;
  End;


Procedure BTFileObj.FreeInfo;
  Var
    i: Word;

  Begin
  For i := 0 to BTMaxKeys Do
    If BT^.Info[i] <> Nil Then
      Begin
      Dispose(BT^.Info[i]);
      BT^.Info[i] := Nil;
      End;
  For i := 1 to BTCacheSize Do
    If BT^.Cache[i] <> Nil Then
      Begin
      Dispose(BT^.Cache[i]);
      BT^.Cache[i] := Nil;
      End;
  End;


{ The header record: five LongInts, then for the data file the modified mark
  (a byte), for a key the duplicates byte, a filler byte and the key count. }
Procedure BTFileObj.PackInfo(Ind: Word; Var B);
  Var
    A: Array[0..25] of Byte Absolute B;
    I: BTKeyInfoPtr;
    L: LongInt;

  Begin
  I := BT^.Info[Ind];
  FillChar(A, SizeOf(A), 0);
  Move(I^.FirstFree, A[0], 4);
  Move(I^.NumberFree, A[4], 4);
  Move(I^.NumRec, A[8], 4);
  Move(I^.LenRec, A[12], 4);
  If Ind = 0 Then
    Begin
    L := BT^.NrOfKeys;
    Move(L, A[16], 4);
    End
  Else
    Begin
    Move(I^.RootRef, A[16], 4);
    If I^.AllowDup Then
      A[20] := 1;
    Move(I^.NumKeys, A[22], 4);
    End;
  End;


Function BTFileObj.PutInfo(Ind: Word): Boolean;
  Var
    B: Array[0..25] of Byte;
    I: BTKeyInfoPtr;

  Begin
  I := BT^.Info[Ind];
  PackInfo(Ind, B);
  If Ind = 0 Then
    PutInfo := WriteBlock(BT^.DatFile, 0, B, 21)
  Else
    PutInfo := WriteBlock(BT^.IxFile, I^.BlockOfs, B, 26);
  I^.Changed := False;
  I^.ChgLock := True;
  End;


Function BTFileObj.GetInfo(Ind: Word; Var IndFlag: Boolean): Boolean;
  Var
    B: Array[0..25] of Byte;
    I: BTKeyInfoPtr;
    L: LongInt;

  Begin
  GetInfo := False;
  I := BT^.Info[Ind];
  If Ind = 0 Then
    Begin
    If Not ReadBlock(BT^.DatFile, 0, B, 21) Then
      Exit;
    End
  Else
    Begin
    If Not ReadBlock(BT^.IxFile, I^.BlockOfs, B, 26) Then
      Exit;
    End;
  Move(B[0], I^.FirstFree, 4);
  Move(B[4], I^.NumberFree, 4);
  Move(B[8], I^.NumRec, 4);
  Move(B[12], I^.LenRec, 4);
  If Ind = 0 Then
    Begin
    Move(B[16], L, 4);
    BT^.NrOfKeys := L and $FFFF;
    IndFlag := B[20] <> 0;
    End
  Else
    Begin
    Move(B[16], I^.RootRef, 4);
    I^.AllowDup := B[20] <> 0;
    Move(B[22], I^.NumKeys, 4);
    End;
  GetInfo := True;
  End;


{ The first change to an open fileblock sets the modified mark in the data
  file; Flush and Close clear it again. }
Procedure BTFileObj.MarkDirty;
  Var
    One: Byte;

  Begin
  BT^.Modified := True;
  If BT^.Dirty or BT^.Save or BT^.Net Then
    Exit;
  One := 1;
  If WriteBlock(BT^.DatFile, 20, One, 1) Then
    BT^.Dirty := True;
  End;


Procedure BTFileObj.CloseFiles;
  Begin
  If BT^.Opened Then
    Begin
    System.Close(BT^.DatFile);
    If IoResult <> 0 Then;
    If BT^.NrOfKeys > 0 Then
      Begin
      System.Close(BT^.IxFile);
      If IoResult <> 0 Then;
      End;
    If BT^.DiaOpen Then
      Begin
      System.Close(BT^.DiaFile);          {this also lets go of every lock}
      If IoResult <> 0 Then;
      BT^.DiaOpen := False;
      End;
    BT^.Opened := False;
    BT^.Save := False;
    BT^.Net := False;
    BT^.Locked := False;
    BT^.ReadLocked := False;
    BT^.FlagSetReadLocked := False;
    BT^.NLocks := 0;
    BT^.Depth := 0;
    End;
  End;


{ DefKey adds one key to the list that BTCreate then makes }
Procedure BTFileObj.DefKey(KeyLen: Word; AllowDup: Boolean);
  Begin
  BTError := 0;
  If BT^.NDef >= BTMaxKeys Then
    BTError := btErrNumKeys
  Else
    Begin
    Inc(BT^.NDef);
    BT^.DefLen[BT^.NDef] := KeyLen;
    BT^.DefDup[BT^.NDef] := AllowDup;
    End;
  End;


{ Makes an empty fileblock (an existing one is replaced) with the keys given
  by DefKey and leaves it closed. }
Procedure BTFileObj.BTCreate(RecLen: LongInt);
  Var
    i: Word;
    Ofs: LongInt;
    Dummy: Boolean;

  Begin
  BTError := 0;
  If BT^.Opened Then
    Close;
  BTError := 0;
  If RecLen < BTInfoLen Then
    BTError := btErrRecLen
  Else If RecLen > 65520 Then
    BTError := btErrRecLen;
  For i := 1 to BT^.NDef Do
    If (BT^.DefLen[i] < 1) or (BT^.DefLen[i] > BTMaxKeyLen) Then
      BTError := btErrKeyLen;
  If BTError <> 0 Then
    Exit;
  BT^.NrOfKeys := BT^.NDef;
  FreeInfo;
  MakeInfo(0);
  BT^.DatName := FileBase('DAT', False);
  BT^.IxName := FileBase('IX', False);
  mfAssign(BT^.DatFile, BT^.DatName);
  FileMode := fmReadWrite + fmDenyNone;
  mfRewrite(BT^.DatFile, 1);
  BTError := IoResult;
  If BTError <> 0 Then
    Begin
    Inc(BTError, btErrIOBase);
    Exit;
    End;
  BT^.Info[0]^.LenRec := RecLen;
  BT^.Info[0]^.FirstFree := -1;
  If WriteZeros(BT^.DatFile, 0, RecLen) Then
    Dummy := PutInfo(0);
  System.Close(BT^.DatFile);
  If IoResult <> 0 Then;
  If BTError <> 0 Then
    Exit;
  CreateIndex;
  End;


{ The index file for the keys of DefKey: empty trees.  Needs BT^.Info made. }
Procedure BTFileObj.CreateIndex;
  Var
    i: Word;
    Ofs: LongInt;
    Dummy: Boolean;

  Begin
  BTError := 0;
  BT^.IxName := FileBase('IX', False);
  If BT^.NrOfKeys = 0 Then
    Begin
    If FileExist(BT^.IxName) Then
      Dummy := EraseFile(BT^.IxName);
    Exit;
    End;
  mfAssign(BT^.IxFile, BT^.IxName);
  mfRewrite(BT^.IxFile, 1);
  BTError := IoResult;
  If BTError <> 0 Then
    Begin
    Inc(BTError, btErrIOBase);
    Exit;
    End;
  Ofs := 0;
  For i := 1 to BT^.NrOfKeys Do
    Begin
    With BT^.Info[i]^ Do
      Begin
      KeyLen := BT^.DefLen[i];
      AllowDup := BT^.DefDup[i];
      LenRec := LongInt(9 + KeyLen) * BTPageSize + 6;
      BlockOfs := Ofs;
      Inc(Ofs, LenRec);
      FirstFree := -1;
      End;
    End;
  BT^.BlockLen := Ofs;
  BT^.MaxPages := 0;
  If WriteZeros(BT^.IxFile, 0, Ofs) Then
    For i := 1 to BT^.NrOfKeys Do
      If BTError = 0 Then
        Dummy := PutInfo(i);
  System.Close(BT^.IxFile);
  If IoResult <> 0 Then;
  End;


Procedure BTFileObj.OpenFiles(RO, Sv, Nt: Boolean);
  Var
    i: Word;
    Flag: Boolean;
    Flag2: Byte;
    CalcKeyL, Ofs: LongInt;

  Begin
  BTError := 0;
  BT^.NrOfKeys := 0;
  FreeInfo;
  BT^.DatName := FileBase('DAT', True);
  mfAssign(BT^.DatFile, BT^.DatName);
  If RO Then
    FileMode := fmReadOnly + fmDenyNone
  Else
    FileMode := fmReadWrite + fmDenyNone;
  mfReset(BT^.DatFile, 1);
  BTError := IoResult;
  If BTError <> 0 Then
    Begin
    Inc(BTError, btErrIOBase);
    Exit;
    End;
  MakeInfo(0);
  Flag := False;
  If Not GetInfo(0, Flag) Then
    Begin
    System.Close(BT^.DatFile);
    If IoResult <> 0 Then;
    Exit;
    End;
  If (BT^.NrOfKeys > BTMaxKeys) or (BT^.Info[0]^.LenRec < BTInfoLen) Then
    Begin
    BTError := 10060;
    If BT^.Info[0]^.LenRec < BTInfoLen Then
      BTError := btErrRecLen;
    System.Close(BT^.DatFile);
    If IoResult <> 0 Then;
    BT^.NrOfKeys := 0;
    Exit;
    End;
  MakeInfo(1);
  If BT^.NrOfKeys > 0 Then
    Begin
    BT^.IxName := FileBase('IX', True);
    mfAssign(BT^.IxFile, BT^.IxName);
    mfReset(BT^.IxFile, 1);
    BTError := IoResult;
    If BTError <> 0 Then
      Begin
      BTError := btErrCorrupt;         {the index file is missing}
      System.Close(BT^.DatFile);
      If IoResult <> 0 Then;
      BT^.NrOfKeys := 0;
      Exit;
      End;
    End;
  BT^.MaxPages := 0;
  Ofs := 0;
  For i := 1 to BT^.NrOfKeys Do
    Begin
    BT^.Info[i]^.BlockOfs := Ofs;
    If BTError = 0 Then
      Begin
      If GetInfo(i, Flag) Then
        Begin
        With BT^.Info[i]^ Do
          Begin
          CalcKeyL := (LenRec * 10000 - 60000) Div BTPageSize - 90000;
          If ((CalcKeyL Div 10000) * 10000) <> CalcKeyL Then
            BTError := 10121
          Else If (CalcKeyL > LongInt(BTMaxKeyLen) * 10000) or (CalcKeyL < 10000) Then
            BTError := 10120
          Else
            Begin
            KeyLen := CalcKeyL Div 10000;
            Inc(Ofs, LenRec);
            If NumRec > BT^.MaxPages Then
              BT^.MaxPages := NumRec;
            SeqOK := True;
            End;
          End;
        End;
      End;
    End;
  BT^.BlockLen := Ofs;
  If Not Nt Then
    BT^.DiaOpen := False;
  BT^.Save := False;
  If (BTError = 0) and (Not Nt) Then
    Begin
    { the .DIA file: a leftover one means a change was cut short }
    BT^.DiaName := FileBase('DIA', False);
    If FileExist(BT^.DiaName) Then
      Begin
      mfAssign(BT^.DiaFile, BT^.DiaName);
      If RO Then
        FileMode := fmReadOnly + fmDenyNone
      Else
        FileMode := fmReadWrite + fmDenyNone;
      mfReset(BT^.DiaFile, 1);
      BTError := IoResult;
      If BTError <> 0 Then
        Inc(BTError, btErrIOBase)
      Else
        Begin
        BT^.DiaOpen := True;
        If FileSize(BT^.DiaFile) > 1 Then
          Begin
          If RO Then
            BTError := btErrDiaRO
          Else
            Begin
            BT^.Save := True;
            If Repair Then
              Begin
              BT^.MaxPages := 0;
              For i := 1 to BT^.NrOfKeys Do
                If BT^.Info[i]^.NumRec > BT^.MaxPages Then
                  BT^.MaxPages := BT^.Info[i]^.NumRec;
              End;
            BT^.Save := False;
            End;
          End;
        End;
      End
    Else If Sv Then
      Begin
      mfAssign(BT^.DiaFile, BT^.DiaName);
      mfRewrite(BT^.DiaFile, 1);
      BTError := IoResult;
      If BTError <> 0 Then
        Inc(BTError, btErrIOBase)
      Else
        Begin
        BT^.DiaOpen := True;
        Flag2 := 0;
        BlockWrite(BT^.DiaFile, Flag2, 1);
        BTError := IoResult;
        If BTError <> 0 Then
          Inc(BTError, btErrIOBase);
        End;
      End;
    If BT^.DiaOpen and (BTError = 0) and (Not Sv) Then
      Begin
      System.Close(BT^.DiaFile);
      If IoResult <> 0 Then;
      BT^.DiaOpen := False;
      If Not RO Then
        Begin
        mfErase(BT^.DiaFile);
        If IoResult <> 0 Then;
        End;
      End;
    End;
  If (BTError = 0) and (Flag) Then
    BTError := btErrCorrupt;           {not closed properly}
  If BTError <> 0 Then
    Begin
    System.Close(BT^.DatFile);
    If IoResult <> 0 Then;
    If BT^.NrOfKeys > 0 Then
      Begin
      System.Close(BT^.IxFile);
      If IoResult <> 0 Then;
      End;
    If BT^.DiaOpen Then
      Begin
      System.Close(BT^.DiaFile);
      If IoResult <> 0 Then;
      BT^.DiaOpen := False;
      End;
    BT^.NrOfKeys := 0;
    Exit;
    End;
  BT^.Opened := True;
  BT^.Save := Sv and (Not RO);
  BT^.DiaPos := 1;
  BT^.DiaDirty := False;
  BT^.ReadOnly := RO;
  BT^.Dirty := False;
  BT^.Clock := 0;
  End;


Procedure BTFileObj.Open;
  Begin
  If BT^.Opened Then
    Close;
  OpenFiles(False, False, False);
  End;


Procedure BTFileObj.OpenRead;
  Begin
  If BT^.Opened Then
    Close;
  OpenFiles(True, False, False);
  End;


Procedure BTFileObj.OpenSave;
  Begin
  If BT^.Opened Then
    Close;
  OpenFiles(False, True, False);
  End;


Function BTFileObj.FlushPages: Boolean;
  Var
    i: Word;

  Begin
  For i := 1 to BTCacheSize Do
    If BT^.Cache[i] <> Nil Then
      If (BT^.Cache[i]^.Used) and (BT^.Cache[i]^.Dirty) Then
        If BTError = 0 Then
          WritePage(BT^.Cache[i]);
  FlushPages := BTError = 0;
  End;


{ Writes the pages and header records, and clears the modified mark }
Procedure BTFileObj.Flush;
  Var
    i: Word;

  Begin
  BTError := 0;
  If (Not BT^.Opened) or (BT^.ReadOnly) Then
    Exit;
  If BT^.Net and (Not BT^.Locked) Then
    Exit;                              {nothing can have changed, and what is in memory may be old}
  If Not FlushPages Then
    Exit;
  For i := 1 to BT^.NrOfKeys Do
    If (BTError = 0) and (BT^.Info[i]^.Changed) Then
      If PutInfo(i) Then;
  If BTError = 0 Then
    If PutInfo(0) Then
      Begin
      BT^.Dirty := False;
      FlushFile(BT^.DatFile);
      If BT^.NrOfKeys > 0 Then
        FlushFile(BT^.IxFile);
      End;
  End;


Procedure BTFileObj.Close;
  Var
    Err: Word;
    i: Word;

  Begin
  BTError := 0;
  If Not BT^.Opened Then
    Begin
    BTError := btErrNotOpen;
    Exit;
    End;
  If BT^.Net Then
    Begin
    UnLockAllRecs;
    If BT^.Locked or BT^.ReadLocked Then
      UnLockFileBlock;
    BTError := 0;
    End;
  Flush;
  Err := BTError;
  CloseFiles;
  For i := 1 to BTCacheSize Do
    If BT^.Cache[i] <> Nil Then
      BT^.Cache[i]^.Used := False;
  BTError := Err;
  End;


{ ---- save mode: the .DIA file ----
  The file starts with one dummy byte.  While an operation runs, it holds what
  is needed to undo it: the header records before the change (1000) and the
  pages before the change.  After a crash the next Open puts these back. }

Function InRefs(B: BTTypePtr; Key: LongInt): Boolean;
  Var
    i: Word;

  Begin
  InRefs := True;
  For i := 1 to B^.NRef Do
    If B^.RefList[i] = Key Then
      Exit;
  InRefs := False;
  End;


Procedure BTFileObj.DiaWrite(Var Buf; Len: LongInt);
  Begin
  If BTError <> 0 Then
    Exit;
  If WriteBlock(BT^.DiaFile, BT^.DiaPos, Buf, Len) Then
    Begin
    Inc(BT^.DiaPos, Len);
    BT^.DiaDirty := True;
    End;
  End;


Procedure BTFileObj.DiaSync;
  Begin
  BTError := 0;
  FlushFile(BT^.DiaFile);
  BT^.DiaDirty := False;
  End;


{ Back to the dummy byte alone }
Procedure BTFileObj.DiaReduce;
  Begin
  Seek(BT^.DiaFile, 1);
  Truncate(BT^.DiaFile);
  BTError := IoResult;
  If BTError <> 0 Then
    Inc(BTError, btErrIOBase)
  Else
    Begin
    BT^.DiaPos := 1;
    FlushFile(BT^.DiaFile);
    BT^.DiaDirty := False;
    End;
  End;


{ Start of a changing operation: log the header record of Ind as it is now }
Procedure BTFileObj.OpBegin(Ind: Word);
  Var
    R: Array[0..33] of Byte;
    W: Word;
    I: BTKeyInfoPtr;
    SFF: LongInt;

  Begin
  BT^.NRef := 0;
  I := BT^.Info[Ind];
  I^.Popped := False;
  I^.HeadBefore := I^.FirstFree;
  I^.DiaPos0 := BT^.DiaPos;
  W := 1000;
  Move(W, R[0], 2);
  W := Ind;
  Move(W, R[2], 2);
  PackInfo(Ind, R[4]);
  SFF := -2;
  Move(SFF, R[30], 4);
  DiaWrite(R, SizeOf(R));
  End;


{ The page as it is on disk, before this operation changes it }
Procedure BTFileObj.LogPage(KN: Word; Ref: LongInt);
  Var
    Buf: Array[0..2455] of Byte;
    Rec: Array[0..2455] of Byte;
    Items, K: Word;
    KI: BTKeyInfoPtr;
    Key, Bk: LongInt;

  Begin
  If BTError <> 0 Then
    Exit;
  Key := Ref * 128 + KN;
  If InRefs(BT, Key) Then
    Exit;
  If BT^.NRef >= 160 Then
    Begin
    BTError := btErrRepair;
    Exit;
    End;
  Inc(BT^.NRef);
  BT^.RefList[BT^.NRef] := Key;
  KI := BT^.Info[KN];
  If Not ReadBlock(BT^.IxFile, Ref * BT^.BlockLen + KI^.BlockOfs, Items, 2) Then
    Exit;
  If Items > BTPageSize Then
    Begin
    BTError := btErrCorrupt;
    Exit;
    End;
  K := 6 + Items * (KI^.KeyLen + 9);
  If Not ReadBlock(BT^.IxFile, Ref * BT^.BlockLen + KI^.BlockOfs, Buf, K) Then
    Exit;
  Move(Items, Rec[0], 2);
  Move(KN, Rec[2], 2);
  Move(Buf[4], Rec[4], K - 4);
  Move(Ref, Rec[K], 4);
  Move(Buf[2], Bk, 4);
  Move(Bk, Rec[K + 4], 4);
  DiaWrite(Rec, K + 8);
  End;


{ Puts back what the .DIA file holds.  Returns False if it cannot. }
Function BTFileObj.Repair: Boolean;
  Var
    Len, Pos, Ref, SFF, Head: LongInt;
    IST, KNr, K: Word;
    R: Array[0..2463] of Byte;
    Buf: Array[0..2447] of Byte;
    I: BTKeyInfoPtr;
    SaveSv: Boolean;
    Stop: Boolean;
    L: LongInt;

  Begin
  Repair := False;
  BTError := 0;
  { The headers held in memory may be old: other stations have changed the files since they were read.  The log puts back only the headers
    it holds, and the files are cut to the sizes in the headers at the end, so every header is read from the files first. }
  For KNr := 0 to BT^.NrOfKeys Do
    Begin
    Stop := False;
    If Not GetInfo(KNr, Stop) Then
      Begin
      If BTError = 0 Then
        BTError := btErrRepair;
      Exit;
      End;
    End;
  SaveSv := BT^.Save;
  BT^.Save := False;
  Len := FileSize(BT^.DiaFile);
  Pos := 1;
  Stop := False;
  While (Not Stop) and (BTError = 0) and (Pos + 2 <= Len) Do
    Begin
    If Not ReadBlock(BT^.DiaFile, Pos, IST, 2) Then
      Break;
    If IST = 2000 Then
      Break;
    If (IST >= 1) and (IST <= BTPageSize) Then
      Begin
      If Pos + 4 > Len Then
        Break;
      If Not ReadBlock(BT^.DiaFile, Pos + 2, KNr, 2) Then
        Break;
      If (KNr < 1) or (KNr > BT^.NrOfKeys) Then
        Begin
        BTError := btErrRepair;
        Break;
        End;
      I := BT^.Info[KNr];
      K := IST * (I^.KeyLen + 9) + 6;
      If Pos + 4 + K + 4 > Len Then
        Break;                            {the crash came while it was written}
      If Not ReadBlock(BT^.DiaFile, Pos + 4, R, K + 4) Then
        Break;
      FillChar(Buf, SizeOf(Buf), 0);
      Move(R[0], Buf[4], K - 4);
      Move(IST, Buf[0], 2);
      Move(R[K], Buf[2], 4);
      Move(R[K - 4], Ref, 4);
      If WriteBlock(BT^.IxFile, Ref * BT^.BlockLen + I^.BlockOfs, Buf, K) Then;
      Inc(Pos, 4 + K + 4);
      End
    Else If IST = 1000 Then
      Begin
      If Pos + 2 + 32 > Len Then
        Break;
      If Not ReadBlock(BT^.DiaFile, Pos + 2, R, 32) Then
        Break;
      Move(R[0], KNr, 2);
      If KNr > BT^.NrOfKeys Then
        Begin
        BTError := btErrRepair;
        Break;
        End;
      I := BT^.Info[KNr];
      Move(R[28], SFF, 4);
      Move(R[2], Head, 4);                {FirstFree before}
      If SFF <> -2 Then
        Begin
        I^.FirstFree := SFF;
        DeleteRecOrPage(KNr, Head);
        End;
      If BTError = 0 Then
        Begin
        Move(R[2], I^.FirstFree, 4);
        Move(R[6], I^.NumberFree, 4);
        Move(R[10], I^.NumRec, 4);
        Move(R[14], I^.LenRec, 4);
        If KNr > 0 Then
          Begin
          Move(R[18], I^.RootRef, 4);
          I^.AllowDup := R[22] <> 0;
          Move(R[24], I^.NumKeys, 4);
          End;
        If PutInfo(KNr) Then;
        End;
      Inc(Pos, 2 + 32);
      End
    Else
      Begin
      BTError := btErrRepair;
      Break;
      End;
    End;
  BT^.Save := SaveSv;
  If BTError <> 0 Then
    Begin
    If (BTError = 10070) or (BTError = 10075) Then
      BTError := btErrRepair;
    Exit;
    End;
  { a record or page row that the undone change had added is not needed }
  L := (BT^.Info[0]^.NumRec + 1) * BT^.Info[0]^.LenRec;
  If FileSize(BT^.DatFile) > L Then
    Begin
    Seek(BT^.DatFile, L);
    Truncate(BT^.DatFile);
    End;
  If BT^.NrOfKeys > 0 Then
    Begin
    L := 0;
    For KNr := 1 to BT^.NrOfKeys Do
      If BT^.Info[KNr]^.NumRec > L Then
        L := BT^.Info[KNr]^.NumRec;
    L := (L + 1) * BT^.BlockLen;
    If FileSize(BT^.IxFile) > L Then
      Begin
      Seek(BT^.IxFile, L);
      Truncate(BT^.IxFile);
      End;
    End;
  BTError := IoResult;
  If BTError <> 0 Then
    Begin
    Inc(BTError, btErrIOBase);
    Exit;
    End;
  FlushFile(BT^.DatFile);
  If BT^.NrOfKeys > 0 Then
    FlushFile(BT^.IxFile);
  DiaReduce;
  Repair := BTError = 0;
  End;


Procedure BTFileObj.Rollback;
  Var
    i: Word;
    Flag: Boolean;
    Err: Word;

  Begin
  Err := BTError;
  For i := 1 to BTCacheSize Do
    If BT^.Cache[i] <> Nil Then
      Begin
      BT^.Cache[i]^.Used := False;
      BT^.Cache[i]^.Dirty := False;
      End;
  If Repair Then
    Begin
    BT^.MaxPages := 0;
    For i := 0 to BT^.NrOfKeys Do
      Begin
      Flag := False;
      If Not GetInfo(i, Flag) Then
        Exit;
      BT^.Info[i]^.Changed := False;
      BT^.Info[i]^.PathInd := 0;
      BT^.Info[i]^.SeqOK := True;
      If (i > 0) and (BT^.Info[i]^.NumRec > BT^.MaxPages) Then
        BT^.MaxPages := BT^.Info[i]^.NumRec;
      End;
    BTError := Err;
    End;
  End;


{ End of a changing operation in save mode.  Err is the error number for a
  failure that had to be rolled back. }
Procedure BTFileObj.OpEnd(Err: Word);
  Var
    Was: Word;

  Begin
  If BTError = 0 Then
    Begin
    Flush;
    If BTError = 0 Then
      DiaReduce;
    End;
  If BTError <> 0 Then
    Begin
    Was := BTError;
    Rollback;
    If BTError = Was Then
      If (Was >= btErrIOBase) and (Was < 10000) or (Was = 10070) or (Was = 10075) Then
        BTError := Err;
    End;
  End;


{ A new record or page number: the head of the free chain, else the next one
  past the end.  The index file grows by a whole row of pages for all keys. }
Procedure BTFileObj.NewRec(Ind: Word; Var Ref: LongInt);
  Var
    I: BTKeyInfoPtr;
    Next: LongInt;

  Begin
  BTError := 0;
  I := BT^.Info[Ind];
  I^.Changed := True;
  If (I^.FirstFree <> -1) and ((Not BT^.Save) or
     ((Not I^.Popped) and (I^.FirstFree = I^.HeadBefore))) Then
    Begin
    Ref := I^.FirstFree;
    If (Ref < 1) or (Ref > I^.NumRec) Then
      Begin
      BTError := btErrFreeList;
      Exit;
      End;
    If Ind = 0 Then
      Begin
      If Not ReadBlock(BT^.DatFile, Ref * I^.LenRec, Next, 4) Then
        Exit;
      End
    Else
      Begin
      If Not ReadBlock(BT^.IxFile, Ref * BT^.BlockLen + I^.BlockOfs, Next, 4) Then
        Exit;
      End;
    I^.FirstFree := Next;
    Dec(I^.NumberFree);
    If BT^.Save Then
      Begin
      { the log must tell what the head of the chain became }
      I^.Popped := True;
      If WriteBlock(BT^.DiaFile, I^.DiaPos0 + 30, Next, 4) Then
        BT^.DiaDirty := True;
      End;
    End
  Else
    Begin
    Inc(I^.NumRec);
    Ref := I^.NumRec;
    If (Ind <> 0) and (I^.NumRec > BT^.MaxPages) Then
      Begin
      If Not WriteZeros(BT^.IxFile, (BT^.MaxPages + 1) * BT^.BlockLen, BT^.BlockLen) Then
        Begin
        Dec(I^.NumRec);
        Exit;
        End;
      Inc(BT^.MaxPages);
      End;
    End;
  End;


Procedure BTFileObj.DeleteRecOrPage(Ind: Word; Ref: LongInt);
  Var
    I: BTKeyInfoPtr;

  Begin
  I := BT^.Info[Ind];
  I^.Changed := True;
  If BT^.Save and (Ind > 0) Then
    Begin
    LogPage(Ind, Ref);
    If BTError <> 0 Then
      Exit;
    End;
  If Ind = 0 Then
    Begin
    If Not WriteBlock(BT^.DatFile, Ref * I^.LenRec, I^.FirstFree, 4) Then
      Exit;
    End
  Else
    Begin
    If Not WriteBlock(BT^.IxFile, Ref * BT^.BlockLen + I^.BlockOfs, I^.FirstFree, 4) Then
      Exit;
    End;
  I^.FirstFree := Ref;
  Inc(I^.NumberFree);
  End;


Function BTFileObj.AddRecWork(Var Rec): LongInt;
  Var
    Ref, OldFirst: LongInt;

  Begin
  BTError := 0;
  AddRecWork := 0;
  If Not CheckWrite Then
    Exit;
  MarkDirty;
  If BTError <> 0 Then
    Exit;
  OldFirst := BT^.Info[0]^.FirstFree;
  NewRec(0, Ref);
  If BTError <> 0 Then
    Exit;
  If Not WriteBlock(BT^.DatFile, Ref * BT^.Info[0]^.LenRec, Rec, BT^.Info[0]^.LenRec) Then
    Begin
    If OldFirst <> -1 Then
      Begin
      BT^.Info[0]^.FirstFree := OldFirst;
      Inc(BT^.Info[0]^.NumberFree);
      End
    Else
      Dec(BT^.Info[0]^.NumRec);
    Exit;
    End;
  AddRecWork := Ref;
  End;


Procedure BTFileObj.GetRecIn(Ref: LongInt; Var Rec);
  Begin
  BTError := 0;
  If Not BT^.Opened Then
    BTError := btErrNotOpen
  Else If (Ref < 1) or (Ref > BT^.Info[0]^.NumRec) Then
    BTError := btErrBadRef
  Else If ReadBlock(BT^.DatFile, Ref * BT^.Info[0]^.LenRec, Rec, BT^.Info[0]^.LenRec) Then;
  End;


Procedure BTFileObj.PutRecIn(Ref: LongInt; Var Rec);
  Begin
  BTError := 0;
  If Not CheckWrite Then
    Exit;
  If Ref = 0 Then
    BTError := btErrPutZero
  Else If Ref > BT^.Info[0]^.NumRec Then
    BTError := btErrBadRef
  Else
    Begin
    MarkDirty;
    If BTError = 0 Then
     If WriteBlock(BT^.DatFile, Ref * BT^.Info[0]^.LenRec, Rec, BT^.Info[0]^.LenRec) Then
       If BT^.Save Then
        FlushFile(BT^.DatFile);
    End;
  End;


Procedure BTFileObj.DeleteRecWork(Ref: LongInt);
  Begin
  BTError := 0;
  If Not CheckWrite Then
    Exit;
  If Ref = 0 Then
    BTError := btErrDelZero
  Else If (Ref < 0) or (Ref > BT^.Info[0]^.NumRec) Then
    BTError := btErrBadRef
  Else
    Begin
    MarkDirty;
    If BTError = 0 Then
      DeleteRecOrPage(0, Ref);
    End;
  End;


{ ---- the page cache ---- }

{ A page on disk is the item count, the left page ref and then the items,
  each 9 + KeyLen bytes, one after the other. }
Procedure BTFileObj.WritePage(E: BTEntryPtr);
  Var
    Buf: Array[0..2447] of Byte;
    K, i: Word;
    KI: BTKeyInfoPtr;

  Begin
  KI := BT^.Info[E^.KeyNr];
  K := KI^.KeyLen + 9;
  Move(E^.Page, Buf, 6);
  For i := 1 to E^.Page.ItemsOnPage Do
    Move(E^.Page.ItemArray[i], Buf[6 + (i - 1) * K], K);
  If WriteBlock(BT^.IxFile, E^.Ref * BT^.BlockLen + KI^.BlockOfs,
                Buf, 6 + LongInt(K) * E^.Page.ItemsOnPage) Then
    E^.Dirty := False;
  End;


Function BTFileObj.Victim: BTEntryPtr;
  Var
    i, Best: Word;

  Begin
  Victim := Nil;
  Best := 0;
  For i := 1 to BTCacheSize Do
    Begin
    If BT^.Cache[i] = Nil Then
      Begin
      New(BT^.Cache[i]);
      BT^.Cache[i]^.Used := False;
      BT^.Cache[i]^.Dirty := False;
      End;
    If Not BT^.Cache[i]^.Used Then
      Begin
      Best := i;
      Break;
      End;
    If (Best = 0) or (BT^.Cache[i]^.Stamp < BT^.Cache[Best]^.Stamp) Then
      Best := i;
    End;
  If BT^.Cache[Best]^.Used and BT^.Cache[Best]^.Dirty Then
    WritePage(BT^.Cache[Best]);
  If BTError <> 0 Then
    Exit;
  BT^.Cache[Best]^.Used := False;
  Victim := BT^.Cache[Best];
  End;


Procedure BTFileObj.GetPage(KN: Word; Ref: LongInt; Var P: BTPagePtr);
  Var
    i, K: Word;
    E: BTEntryPtr;
    KI: BTKeyInfoPtr;
    Buf: Array[0..2447] of Byte;

  Begin
  For i := 1 to BTCacheSize Do
    Begin
    E := BT^.Cache[i];
    If E <> Nil Then
      If E^.Used and (E^.Ref = Ref) and (E^.KeyNr = KN) Then
        Begin
        Inc(BT^.Clock);
        E^.Stamp := BT^.Clock;
        P := @E^.Page;
        Exit;
        End;
    End;
  KI := BT^.Info[KN];
  If (Ref < 1) or (Ref > KI^.NumRec) Then
    Begin
    BTError := btErrCorrupt;
    Exit;
    End;
  E := Victim;
  If BTError <> 0 Then
    Exit;
  If Not ReadBlock(BT^.IxFile, Ref * BT^.BlockLen + KI^.BlockOfs, Buf, KI^.LenRec) Then
    Exit;
  FillChar(E^.Page, SizeOf(BTPage), 0);
  Move(Buf, E^.Page, 6);
  If E^.Page.ItemsOnPage > BTPageSize Then
    Begin
    BTError := btErrCorrupt;
    Exit;
    End;
  K := KI^.KeyLen + 9;
  For i := 1 to E^.Page.ItemsOnPage Do
    Move(Buf[6 + (i - 1) * K], E^.Page.ItemArray[i], K);
  E^.Ref := Ref;
  E^.KeyNr := KN;
  E^.Used := True;
  E^.Dirty := False;
  Inc(BT^.Clock);
  E^.Stamp := BT^.Clock;
  P := @E^.Page;
  End;


Procedure BTFileObj.NewPage(KN: Word; Var Ref: LongInt; Var P: BTPagePtr);
  Var
    E: BTEntryPtr;

  Begin
  E := Victim;
  If BTError <> 0 Then
    Exit;
  NewRec(KN, Ref);
  If BTError <> 0 Then
    Exit;
  If BT^.Save and (Not InRefs(BT, Ref * 128 + KN)) Then
    Begin
    { a page of this operation: nothing to put back }
    If BT^.NRef >= 160 Then
      Begin
      BTError := btErrRepair;
      Exit;
      End;
    Inc(BT^.NRef);
    BT^.RefList[BT^.NRef] := Ref * 128 + KN;
    End;
  FillChar(E^.Page, SizeOf(BTPage), 0);
  E^.Ref := Ref;
  E^.KeyNr := KN;
  E^.Used := True;
  E^.Dirty := False;
  Inc(BT^.Clock);
  E^.Stamp := BT^.Clock;
  P := @E^.Page;
  End;


Procedure BTFileObj.ReturnPage(Var P: BTPagePtr);
  Var
    E: BTEntryPtr;

  Begin
  E := BTEntryPtr(P);
  DeleteRecOrPage(E^.KeyNr, E^.Ref);
  E^.Used := False;
  E^.Dirty := False;
  End;


Procedure BTFileObj.Touch(P: BTPagePtr);
  Begin
  If BT^.Save Then
    LogPage(BTEntryPtr(P)^.KeyNr, BTEntryPtr(P)^.Ref);
  BTEntryPtr(P)^.Dirty := True;
  End;


Procedure BTFileObj.GetPageCopyIn(KN: Word; Ref: LongInt; Var Pg: BTPage);
  Var
    P: BTPagePtr;

  Begin
  BTError := 0;
  If Not CheckKey(KN) Then
    Exit;
  GetPage(KN, Ref, P);
  If BTError = 0 Then
    Pg := P^;
  End;


{ ---- searching ---- }

{ Walks down from the root.  Found: the path ends on the key (Ref is its
  record number).  Not found: the path ends on the largest smaller key, or
  is empty when every key is larger. }
Procedure BTFileObj.LookFor(KN: Word; Var Ref: LongInt; Var Key: String; Var Found: Boolean);
  Var
    RefNr: LongInt;
    C, K, L, R: Integer;
    P: BTPagePtr;
    I: BTKeyInfoPtr;

  Begin
  I := BT^.Info[KN];
  I^.SeqOK := False;
  Found := False;
  I^.PathInd := 0;
  RefNr := I^.RootRef;
  While (RefNr <> 0) and (Not Found) Do
    Begin
    If I^.PathInd >= BTMaxHeight Then
      Begin
      BTError := btErrCorrupt;
      Exit;
      End;
    Inc(I^.PathInd);
    I^.Path[I^.PathInd].PageRef := RefNr;
    GetPage(KN, RefNr, P);
    If BTError <> 0 Then
      Exit;
    L := 1;
    R := P^.ItemsOnPage;
    K := 0;
    While R >= L Do
      Begin
      K := (L + R) Shr 1;
      C := CompKeys(Key, P^.ItemArray[K].KeyStr, Ref, P^.ItemArray[K].DataRef, I^.AllowDup);
      If C <= 0 Then
        R := Pred(K);
      If C >= 0 Then
        L := Succ(K);
      End;
    If L - R > 1 Then
      Begin
      Ref := P^.ItemArray[K].DataRef;
      R := K;
      Found := True;
      End
    Else If R = 0 Then
      RefNr := P^.BckwPageRef
    Else
      RefNr := P^.ItemArray[R].PageRef;
    I^.Path[I^.PathInd].ItemInd := R;
    End;
  If Not Found Then
    Begin
    While (I^.PathInd > 0) and (I^.Path[I^.PathInd].ItemInd = 0) Do
      Dec(I^.PathInd);
    End;
  I^.SeqOK := True;
  End;


Procedure BTFileObj.StepNext(KN: Word; Var Key: String; Var Ref: LongInt);
  Var
    RefNr: LongInt;
    P: BTPagePtr;
    I: BTKeyInfoPtr;

  Begin
  I := BT^.Info[KN];
  I^.SeqOK := False;
  P := Nil;
  If I^.PathInd = 0 Then
    RefNr := I^.RootRef
  Else
    Begin
    GetPage(KN, I^.Path[I^.PathInd].PageRef, P);
    If BTError <> 0 Then
      Exit;
    RefNr := P^.ItemArray[I^.Path[I^.PathInd].ItemInd].PageRef;
    End;
  While RefNr <> 0 Do
    Begin
    If I^.PathInd >= BTMaxHeight Then
      Begin
      BTError := btErrCorrupt;
      Exit;
      End;
    Inc(I^.PathInd);
    I^.Path[I^.PathInd].PageRef := RefNr;
    I^.Path[I^.PathInd].ItemInd := 0;
    GetPage(KN, RefNr, P);
    If BTError <> 0 Then
      Exit;
    RefNr := P^.BckwPageRef;
    End;
  If I^.PathInd <> 0 Then
    Begin
    While (I^.PathInd > 1) and (I^.Path[I^.PathInd].ItemInd = P^.ItemsOnPage) Do
      Begin
      Dec(I^.PathInd);
      GetPage(KN, I^.Path[I^.PathInd].PageRef, P);
      If BTError <> 0 Then
        Exit;
      End;
    If I^.Path[I^.PathInd].ItemInd < P^.ItemsOnPage Then
      Begin
      Inc(I^.Path[I^.PathInd].ItemInd);
      Key := P^.ItemArray[I^.Path[I^.PathInd].ItemInd].KeyStr;
      Ref := P^.ItemArray[I^.Path[I^.PathInd].ItemInd].DataRef;
      End
    Else
      I^.PathInd := 0;
    End;
  If I^.PathInd = 0 Then
    BTError := btErrNoNext;
  I^.SeqOK := True;
  End;


Procedure BTFileObj.StepPrev(KN: Word; Var Key: String; Var Ref: LongInt);
  Var
    RefNr: LongInt;
    P: BTPagePtr;
    I: BTKeyInfoPtr;

  Begin
  I := BT^.Info[KN];
  I^.SeqOK := False;
  P := Nil;
  If I^.PathInd = 0 Then
    RefNr := I^.RootRef
  Else
    Begin
    GetPage(KN, I^.Path[I^.PathInd].PageRef, P);
    If BTError <> 0 Then
      Exit;
    Dec(I^.Path[I^.PathInd].ItemInd);
    If I^.Path[I^.PathInd].ItemInd <= 0 Then
      RefNr := P^.BckwPageRef
    Else
      RefNr := P^.ItemArray[I^.Path[I^.PathInd].ItemInd].PageRef;
    End;
  While RefNr <> 0 Do
    Begin
    If I^.PathInd >= BTMaxHeight Then
      Begin
      BTError := btErrCorrupt;
      Exit;
      End;
    GetPage(KN, RefNr, P);
    If BTError <> 0 Then
      Exit;
    Inc(I^.PathInd);
    I^.Path[I^.PathInd].PageRef := RefNr;
    I^.Path[I^.PathInd].ItemInd := P^.ItemsOnPage;
    RefNr := P^.ItemArray[P^.ItemsOnPage].PageRef;
    End;
  If I^.PathInd <> 0 Then
    Begin
    While (I^.PathInd > 1) and (I^.Path[I^.PathInd].ItemInd <= 0) Do
      Begin
      Dec(I^.PathInd);
      GetPage(KN, I^.Path[I^.PathInd].PageRef, P);
      If BTError <> 0 Then
        Exit;
      End;
    If I^.Path[I^.PathInd].ItemInd > 0 Then
      Begin
      Key := P^.ItemArray[I^.Path[I^.PathInd].ItemInd].KeyStr;
      Ref := P^.ItemArray[I^.Path[I^.PathInd].ItemInd].DataRef;
      End
    Else
      I^.PathInd := 0;
    End;
  If I^.PathInd = 0 Then
    BTError := btErrNoPrev;
  I^.SeqOK := True;
  End;


Procedure BTFileObj.ClearKey(KN: Word);
  Begin
  BTError := 0;
  If CheckKey(KN) Then
    Begin
    BT^.Info[KN]^.PathInd := 0;
    BT^.Info[KN]^.SeqOK := True;
    End;
  End;


{ First key with this text (the lowest record number among duplicates) }
Procedure BTFileObj.FindKeyIn(KN: Word; Key: String; Var Ref: LongInt);
  Var
    Found: Boolean;
    K: String;
    R: LongInt;

  Begin
  BTError := 0;
  If Not CheckKey(KN) Then
    Exit;
  R := 0;
  K := Key;
  LookFor(KN, R, K, Found);
  If BTError <> 0 Then
    Exit;
  If Not Found Then
    Begin
    StepNext(KN, K, R);
    If BTError = btErrNoNext Then
      BTError := btErrNoMatch
    Else If (BTError = 0) and (K <> Key) Then
      BTError := btErrNoMatch;
    End;
  If BTError = 0 Then
    Ref := R;
  End;


{ The key with this text and record number }
Procedure BTFileObj.FindKeyRefIn(KN: Word; Key: String; Ref: LongInt);
  Var
    Found: Boolean;
    K: String;
    R: LongInt;

  Begin
  BTError := 0;
  If Not CheckKey(KN) Then
    Exit;
  K := Key;
  R := Ref;
  LookFor(KN, R, K, Found);
  If (BTError = 0) and (Not Found) Then
    BTError := btErrNoPair;
  End;


{ The key, or the next larger one, which is returned in Key and Ref }
Procedure BTFileObj.SearchKeyIn(KN: Word; Var Key: String; Var Ref: LongInt);
  Var
    Found: Boolean;
    R: LongInt;

  Begin
  BTError := 0;
  If Not CheckKey(KN) Then
    Exit;
  R := 0;
  LookFor(KN, R, Key, Found);
  If BTError <> 0 Then
    Exit;
  If Not Found Then
    Begin
    StepNext(KN, Key, R);
    If BTError = btErrNoNext Then
      BTError := btErrNoLarger;
    End;
  If BTError = 0 Then
    Ref := R;
  End;


Procedure BTFileObj.FirstKeyIn(KN: Word; Var Key: String; Var Ref: LongInt);
  Begin
  BTError := 0;
  If Not CheckKey(KN) Then
    Exit;
  BT^.Info[KN]^.PathInd := 0;
  StepNext(KN, Key, Ref);
  End;


Procedure BTFileObj.LastKeyIn(KN: Word; Var Key: String; Var Ref: LongInt);
  Begin
  BTError := 0;
  If Not CheckKey(KN) Then
    Exit;
  BT^.Info[KN]^.PathInd := 0;
  StepPrev(KN, Key, Ref);
  End;


{ The key after Key / Ref.  After a change to the tree the position is found
  again from Key and Ref, which need not exist any more. }
Procedure BTFileObj.NextKeyIn(KN: Word; Var Key: String; Var Ref: LongInt);
  Var
    Found: Boolean;
    K: String;
    R: LongInt;

  Begin
  BTError := 0;
  If Not CheckKey(KN) Then
    Exit;
  If Not BT^.Info[KN]^.SeqOK Then
    Begin
    K := Key;
    R := Ref;
    LookFor(KN, R, K, Found);
    If BTError <> 0 Then
      Exit;
    End;
  StepNext(KN, Key, Ref);
  End;


Procedure BTFileObj.PrevKeyIn(KN: Word; Var Key: String; Var Ref: LongInt);
  Var
    Found: Boolean;
    K: String;
    R: LongInt;
    P: BTPagePtr;
    I: BTKeyInfoPtr;

  Begin
  BTError := 0;
  If Not CheckKey(KN) Then
    Exit;
  I := BT^.Info[KN];
  If Not I^.SeqOK Then
    Begin
    K := Key;
    R := Ref;
    LookFor(KN, R, K, Found);
    If BTError <> 0 Then
      Exit;
    If Not Found Then
      Begin
      { the path stands on the largest smaller key: that is the answer }
      If I^.PathInd = 0 Then
        BTError := btErrNoPrev
      Else
        Begin
        GetPage(KN, I^.Path[I^.PathInd].PageRef, P);
        If BTError = 0 Then
          Begin
          Key := P^.ItemArray[I^.Path[I^.PathInd].ItemInd].KeyStr;
          Ref := P^.ItemArray[I^.Path[I^.PathInd].ItemInd].DataRef;
          End;
        End;
      Exit;
      End;
    End;
  StepPrev(KN, Key, Ref);
  End;


{ ---- adding and deleting keys ---- }

{ Wirth's B-tree insertion, as in the original: a full page first tries to
  hand an item to a neighbour through the parent, and splits only when the
  neighbour is full too. }
Procedure BTFileObj.AddKeyWork(KN: Word; Ref: LongInt; Key: String);
  Var
    IPgRef1, IPgRef2: LongInt;
    C, K, L: Integer;
    OverRun, OK, ADK: Boolean;
    IPgPtr1, IPgPtr2: BTPagePtr;
    IItem1, IItem2: BTItem;
    I: BTKeyInfoPtr;


    Procedure Search(IPgRef1: LongInt; RV: Integer; IPgRef1V: LongInt);
      Var
        R: Integer;


        Function BalanceDone: Boolean;
          Var
            IPgRef3: LongInt;
            IPgPtr1V, IPgPtr3: BTPagePtr;
            Right: Boolean;


            Procedure Balance;
              Var
                TRef: LongInt;
                n, J, M, N2: Integer;

              Begin
              With IPgPtr1^ Do
                Begin
                If Right Then
                  Begin
                  Inc(RV);
                  Inc(R);
                  TRef := IPgPtr1V^.ItemArray[RV].PageRef;
                  IPgPtr1V^.ItemArray[RV].PageRef := IPgPtr3^.BckwPageRef;
                  n := 2 + BTPageSize + IPgPtr3^.ItemsOnPage;
                  M := Succ(n Shr 1);
                  n := n - M - IPgPtr3^.ItemsOnPage;
                  For J := IPgPtr3^.ItemsOnPage DownTo 1 Do
                    IPgPtr3^.ItemArray[J + n] := IPgPtr3^.ItemArray[J];
                  IPgPtr3^.ItemArray[n] := IPgPtr1V^.ItemArray[RV];
                  If M = R Then
                    Begin
                    For J := R To BTPageSize Do
                      IPgPtr3^.ItemArray[Succ(J - R)] := ItemArray[J];
                    IPgPtr1V^.ItemArray[RV] := IItem1;
                    End
                  Else If M > R Then
                    Begin
                    For J := M To BTPageSize Do
                      IPgPtr3^.ItemArray[Succ(J - M)] := ItemArray[J];
                    IPgPtr1V^.ItemArray[RV] := ItemArray[Pred(M)];
                    For J := M - 2 DownTo R Do
                      ItemArray[Succ(J)] := ItemArray[J];
                    ItemArray[R] := IItem1;
                    End
                  Else
                    Begin
                    For J := R To BTPageSize Do
                      IPgPtr3^.ItemArray[Succ(J - M)] := ItemArray[J];
                    IPgPtr3^.ItemArray[R - M] := IItem1;
                    For J := Succ(M) To Pred(R) Do
                      IPgPtr3^.ItemArray[J - M] := ItemArray[J];
                    IPgPtr1V^.ItemArray[RV] := ItemArray[M];
                    End;
                  IPgPtr3^.BckwPageRef := IPgPtr1V^.ItemArray[RV].PageRef;
                  IPgPtr1V^.ItemArray[RV].PageRef := TRef;
                  ItemsOnPage := Pred(M);
                  Inc(IPgPtr3^.ItemsOnPage, n);
                  End
                Else
                  Begin
                  Inc(R);
                  TRef := IPgPtr1V^.ItemArray[RV].PageRef;
                  IPgPtr1V^.ItemArray[RV].PageRef := BckwPageRef;
                  N2 := Succ(IPgPtr3^.ItemsOnPage);
                  M := (2 + BTPageSize + N2) Shr 1;
                  n := M - N2;
                  IPgPtr3^.ItemArray[N2] := IPgPtr1V^.ItemArray[RV];
                  If n = R Then
                    Begin
                    For J := 1 To Pred(n) Do
                      IPgPtr3^.ItemArray[J + N2] := ItemArray[J];
                    For J := R To BTPageSize Do
                      ItemArray[Succ(J - R)] := ItemArray[J];
                    IPgPtr1V^.ItemArray[RV] := IItem1;
                    End
                  Else If n < R Then
                    Begin
                    For J := 1 To Pred(n) Do
                      IPgPtr3^.ItemArray[J + N2] := ItemArray[J];
                    IPgPtr1V^.ItemArray[RV] := ItemArray[n];
                    For J := Succ(n) To Pred(R) Do
                      ItemArray[J - n] := ItemArray[J];
                    ItemArray[R - n] := IItem1;
                    For J := R To BTPageSize Do
                      ItemArray[Succ(J - n)] := ItemArray[J];
                    End
                  Else
                    Begin
                    For J := 1 To Pred(R) Do
                      IPgPtr3^.ItemArray[J + N2] := ItemArray[J];
                    IPgPtr3^.ItemArray[R + N2] := IItem1;
                    For J := R To n - 2 Do
                      IPgPtr3^.ItemArray[Succ(J + N2)] := ItemArray[J];
                    IPgPtr1V^.ItemArray[RV] := ItemArray[Pred(n)];
                    For J := n To BTPageSize Do
                      ItemArray[Succ(J - n)] := ItemArray[J];
                    End;
                  IPgPtr1^.BckwPageRef := IPgPtr1V^.ItemArray[RV].PageRef;
                  IPgPtr1V^.ItemArray[RV].PageRef := TRef;
                  ItemsOnPage := BTPageSize - Pred(n);
                  Inc(IPgPtr3^.ItemsOnPage, n);
                  End;
                End;
              End;


          Begin
          BalanceDone := False;
          If RV = -1 Then
            Exit;
          GetPage(KN, IPgRef1V, IPgPtr1V);
          If BTError <> 0 Then
            Exit;
          With IPgPtr1V^ Do
            Begin
            Right := RV < ItemsOnPage;
            If Right Then
              IPgRef3 := ItemArray[Succ(RV)].PageRef
            Else If RV > 1 Then
              IPgRef3 := ItemArray[Pred(RV)].PageRef
            Else
              IPgRef3 := BckwPageRef;
            GetPage(KN, IPgRef3, IPgPtr3);
            If BTError <> 0 Then
              Exit;
            If IPgPtr3^.ItemsOnPage = BTPageSize Then
              Exit;
            End;
          Balance;
          Touch(IPgPtr3);
          Touch(IPgPtr1V);
          OverRun := False;
          BalanceDone := True;
          End;


        Procedure Insert;
          Var
            J: Integer;

          Begin
          GetPage(KN, IPgRef1, IPgPtr1);
          If BTError <> 0 Then
            Exit;
          With IPgPtr1^ Do
            Begin
            If ItemsOnPage < BTPageSize Then
              Begin
              Inc(ItemsOnPage);
              Move(ItemArray[Succ(R)], ItemArray[R + 2],
                   (ItemsOnPage - Succ(R)) * SizeOf(BTItem));
              ItemArray[Succ(R)] := IItem1;
              OverRun := False;
              End
            Else If Not BalanceDone Then
              Begin
              If BTError <> 0 Then
                Exit;
              NewPage(KN, IPgRef2, IPgPtr2);
              If BTError <> 0 Then
                Exit;
              If R <= (BTPageSize Shr 1) Then
                Begin
                If R = BTPageSize Shr 1 Then
                  IItem2 := IItem1
                Else
                  Begin
                  IItem2 := ItemArray[BTPageSize Shr 1];
                  For J := BTPageSize Shr 1 DownTo R + 2 Do
                    ItemArray[J] := ItemArray[Pred(J)];
                  ItemArray[Succ(R)] := IItem1;
                  End;
                For J := 1 To BTPageSize Shr 1 Do
                  IPgPtr2^.ItemArray[J] := ItemArray[J + BTPageSize Shr 1];
                End
              Else
                Begin
                R := R - BTPageSize Shr 1;
                IItem2 := ItemArray[Succ(BTPageSize Shr 1)];
                For J := 1 To Pred(R) Do
                  IPgPtr2^.ItemArray[J] := ItemArray[Succ(J + BTPageSize Shr 1)];
                IPgPtr2^.ItemArray[R] := IItem1;
                For J := Succ(R) To BTPageSize Shr 1 Do
                  IPgPtr2^.ItemArray[J] := ItemArray[J + BTPageSize Shr 1];
                End;
              ItemsOnPage := BTPageSize Shr 1;
              IPgPtr2^.ItemsOnPage := BTPageSize Shr 1;
              IPgPtr2^.BckwPageRef := IItem2.PageRef;
              IItem2.PageRef := IPgRef2;
              IItem1 := IItem2;
              Touch(IPgPtr2);
              End;
            End;
          Touch(IPgPtr1);
          End;


      Begin {Search}
      If IPgRef1 = 0 Then
        Begin
        OverRun := True;
        IItem1.KeyStr := Key;
        IItem1.DataRef := Ref;
        IItem1.PageRef := 0;
        End
      Else
        Begin
        GetPage(KN, IPgRef1, IPgPtr1);
        If BTError <> 0 Then
          Exit;
        With IPgPtr1^ Do
          Begin
          L := 1;
          R := ItemsOnPage;
          ADK := I^.AllowDup;
          Repeat
            K := (L + R) Shr 1;
            C := CompKeys(Key, ItemArray[K].KeyStr, Ref, ItemArray[K].DataRef, ADK);
            If C <= 0 Then
              R := Pred(K);
            If C >= 0 Then
              L := Succ(K);
          Until R < L;
          If L - R > 1 Then
            Begin
            OK := False;
            OverRun := False;
            End
          Else
            Begin
            If R = 0 Then
              Search(BckwPageRef, R, IPgRef1)
            Else
              Search(ItemArray[R].PageRef, R, IPgRef1);
            If BTError <> 0 Then
              Exit;
            If OverRun Then
              Insert;
            End;
          End;
        End;
      End; {Search}


  Begin {AddKey}
  BTError := 0;
  If Not CheckKey(KN) Then
    Exit;
  If Not CheckWrite Then
    Exit;
  I := BT^.Info[KN];
  If Length(Key) > I^.KeyLen Then
    Begin
    BTError := btErrKeyTooLong;
    Exit;
    End;
  MarkDirty;
  If BTError <> 0 Then
    Exit;
  FillChar(IItem1, SizeOf(IItem1), 0);
  FillChar(IItem2, SizeOf(IItem2), 0);
  I^.SeqOK := False;
  OK := True;
  Search(I^.RootRef, -1, 0);
  If BTError <> 0 Then
    Exit;
  If OverRun Then
    Begin
    IPgRef1 := I^.RootRef;
    NewPage(KN, I^.RootRef, IPgPtr1);
    If BTError <> 0 Then
      Exit;
    IPgPtr1^.ItemsOnPage := 1;
    IPgPtr1^.BckwPageRef := IPgRef1;
    IPgPtr1^.ItemArray[1] := IItem1;
    Touch(IPgPtr1);
    End;
  If OK Then
    Begin
    Inc(I^.NumKeys);
    I^.Changed := True;
    End
  Else
    BTError := btErrDuplicate;
  End;


{ Wirth's B-tree deletion, as in the original.  A page that drops below half
  full borrows from a neighbour or merges with it. }
Procedure BTFileObj.DeleteKeyWork(KN: Word; Ref: LongInt; Key: String);
  Var
    OK, UnderRun: Boolean;
    IPgPtr: BTPagePtr;
    I: BTKeyInfoPtr;
    UserRef: LongInt;


    Procedure Delete2(RefNr: LongInt);
      Var
        C, K, L, R: Integer;
        IPgRef00: LongInt;
        IPgPtr: BTPagePtr;
        ADK: Boolean;


        Procedure UnderFlow(RefNr, IPgRef2: LongInt; R: Integer);
          Var
            J, K, IItem0: Integer;
            IPgRef0: LongInt;
            IPgPtr, IPgPtr2, IPgPtr0: BTPagePtr;

          Begin
          GetPage(KN, RefNr, IPgPtr);
          If BTError <> 0 Then
            Exit;
          GetPage(KN, IPgRef2, IPgPtr2);
          If BTError <> 0 Then
            Exit;
          If R < IPgPtr^.ItemsOnPage Then
            Begin
            Inc(R);
            IPgRef0 := IPgPtr^.ItemArray[R].PageRef;
            GetPage(KN, IPgRef0, IPgPtr0);
            If BTError <> 0 Then
              Exit;
            K := (Succ(IPgPtr0^.ItemsOnPage - BTPageSize Shr 1)) Shr 1;
            IPgPtr2^.ItemArray[BTPageSize Shr 1] := IPgPtr^.ItemArray[R];
            IPgPtr2^.ItemArray[BTPageSize Shr 1].PageRef := IPgPtr0^.BckwPageRef;
            If K > 0 Then
              Begin
              For J := 1 To Pred(K) Do
                IPgPtr2^.ItemArray[J + BTPageSize Shr 1] := IPgPtr0^.ItemArray[J];
              IPgPtr^.ItemArray[R] := IPgPtr0^.ItemArray[K];
              IPgPtr^.ItemArray[R].PageRef := IPgRef0;
              IPgPtr0^.BckwPageRef := IPgPtr0^.ItemArray[K].PageRef;
              IPgPtr0^.ItemsOnPage := IPgPtr0^.ItemsOnPage - K;
              For J := 1 To IPgPtr0^.ItemsOnPage Do
                IPgPtr0^.ItemArray[J] := IPgPtr0^.ItemArray[J + K];
              IPgPtr2^.ItemsOnPage := Pred(BTPageSize Shr 1 + K);
              UnderRun := False;
              Touch(IPgPtr0);
              End
            Else
              Begin
              For J := 1 To BTPageSize Shr 1 Do
                IPgPtr2^.ItemArray[J + BTPageSize Shr 1] := IPgPtr0^.ItemArray[J];
              For J := R To Pred(IPgPtr^.ItemsOnPage) Do
                IPgPtr^.ItemArray[J] := IPgPtr^.ItemArray[Succ(J)];
              IPgPtr2^.ItemsOnPage := BTPageSize;
              Dec(IPgPtr^.ItemsOnPage);
              ReturnPage(IPgPtr0);
              If BTError <> 0 Then
                Exit;
              UnderRun := IPgPtr^.ItemsOnPage < BTPageSize Shr 1;
              End;
            Touch(IPgPtr2);
            End
          Else
            Begin
            If R = 1 Then
              IPgRef0 := IPgPtr^.BckwPageRef
            Else
              IPgRef0 := IPgPtr^.ItemArray[Pred(R)].PageRef;
            GetPage(KN, IPgRef0, IPgPtr0);
            If BTError <> 0 Then
              Exit;
            IItem0 := Succ(IPgPtr0^.ItemsOnPage);
            K := (IItem0 - BTPageSize Shr 1) Shr 1;
            If K > 0 Then
              Begin
              For J := Pred(BTPageSize Shr 1) DownTo 1 Do
                IPgPtr2^.ItemArray[J + K] := IPgPtr2^.ItemArray[J];
              IPgPtr2^.ItemArray[K] := IPgPtr^.ItemArray[R];
              IPgPtr2^.ItemArray[K].PageRef := IPgPtr2^.BckwPageRef;
              Dec(IItem0, K);
              For J := Pred(K) DownTo 1 Do
                IPgPtr2^.ItemArray[J] := IPgPtr0^.ItemArray[J + IItem0];
              IPgPtr2^.BckwPageRef := IPgPtr0^.ItemArray[IItem0].PageRef;
              IPgPtr^.ItemArray[R] := IPgPtr0^.ItemArray[IItem0];
              IPgPtr^.ItemArray[R].PageRef := IPgRef2;
              IPgPtr0^.ItemsOnPage := Pred(IItem0);
              IPgPtr2^.ItemsOnPage := Pred(BTPageSize Shr 1 + K);
              UnderRun := False;
              Touch(IPgPtr2);
              End
            Else
              Begin
              IPgPtr0^.ItemArray[IItem0] := IPgPtr^.ItemArray[R];
              IPgPtr0^.ItemArray[IItem0].PageRef := IPgPtr2^.BckwPageRef;
              For J := 1 To Pred(BTPageSize Shr 1) Do
                IPgPtr0^.ItemArray[J + IItem0] := IPgPtr2^.ItemArray[J];
              IPgPtr0^.ItemsOnPage := BTPageSize;
              Dec(IPgPtr^.ItemsOnPage);
              ReturnPage(IPgPtr2);
              If BTError <> 0 Then
                Exit;
              UnderRun := IPgPtr^.ItemsOnPage < BTPageSize Shr 1;
              End;
            Touch(IPgPtr0);
            End;
          Touch(IPgPtr);
          End; {UnderFlow}


        Procedure Delete1(IPgRef2: LongInt);
          Var
            C: Integer;
            IPgRef00: LongInt;
            IPgPtr2: BTPagePtr;

          Begin
          GetPage(KN, IPgRef2, IPgPtr2);
          If BTError <> 0 Then
            Exit;
          With IPgPtr2^ Do
            Begin
            IPgRef00 := ItemArray[ItemsOnPage].PageRef;
            If IPgRef00 <> 0 Then
              Begin
              C := ItemsOnPage;
              Delete1(IPgRef00);
              If BTError <> 0 Then
                Exit;
              If UnderRun Then
                UnderFlow(IPgRef2, IPgRef00, C);
              End
            Else
              Begin
              GetPage(KN, RefNr, IPgPtr);
              If BTError <> 0 Then
                Exit;
              ItemArray[ItemsOnPage].PageRef := IPgPtr^.ItemArray[K].PageRef;
              IPgPtr^.ItemArray[K] := ItemArray[ItemsOnPage];
              Dec(ItemsOnPage);
              UnderRun := ItemsOnPage < BTPageSize Shr 1;
              Touch(IPgPtr);
              Touch(IPgPtr2);
              End;
            End;
          End; {Delete1}


      Begin {Delete2}
      If RefNr = 0 Then
        Begin
        OK := False;
        UnderRun := False;
        End
      Else
        Begin
        GetPage(KN, RefNr, IPgPtr);
        If BTError <> 0 Then
          Exit;
        With IPgPtr^ Do
          Begin
          L := 1;
          R := ItemsOnPage;
          ADK := I^.AllowDup;
          Repeat
            K := (L + R) Shr 1;
            C := CompKeys(Key, ItemArray[K].KeyStr, Ref, ItemArray[K].DataRef, ADK);
            If C <= 0 Then
              R := Pred(K);
            If C >= 0 Then
              L := Succ(K);
          Until L > R;
          If R = 0 Then
            IPgRef00 := BckwPageRef
          Else
            IPgRef00 := ItemArray[R].PageRef;
          If L - R > 1 Then
            Begin
            UserRef := ItemArray[K].DataRef;
            If IPgRef00 = 0 Then
              Begin
              Dec(ItemsOnPage);
              UnderRun := ItemsOnPage < BTPageSize Shr 1;
              Move(ItemArray[Succ(K)], ItemArray[K],
                   (ItemsOnPage - Pred(K)) * SizeOf(BTItem));
              Touch(IPgPtr);
              End
            Else
              Begin
              Delete1(IPgRef00);
              If BTError <> 0 Then
                Exit;
              If UnderRun Then
                UnderFlow(RefNr, IPgRef00, R);
              End;
            End
          Else
            Begin
            Delete2(IPgRef00);
            If BTError <> 0 Then
              Exit;
            If UnderRun Then
              UnderFlow(RefNr, IPgRef00, R);
            End;
          End;
        End;
      End; {Delete2}


  Begin {DeleteKey}
  BTError := 0;
  If Not CheckKey(KN) Then
    Exit;
  If Not CheckWrite Then
    Exit;
  I := BT^.Info[KN];
  MarkDirty;
  If BTError <> 0 Then
    Exit;
  I^.SeqOK := False;
  OK := True;
  UnderRun := False;
  Delete2(I^.RootRef);
  If BTError <> 0 Then
    Exit;
  If UnderRun Then
    Begin
    GetPage(KN, I^.RootRef, IPgPtr);
    If BTError <> 0 Then
      Exit;
    If IPgPtr^.ItemsOnPage = 0 Then
      Begin
      I^.RootRef := IPgPtr^.BckwPageRef;
      I^.Changed := True;
      ReturnPage(IPgPtr);
      If BTError <> 0 Then
        Exit;
      End;
    End;
  If OK Then
    Begin
    Dec(I^.NumKeys);
    I^.Changed := True;
    End
  Else
    BTError := btErrNotFound;
  End;


Function BTFileObj.AddRecIn(Var Rec): LongInt;
  Begin
  BTError := 0;
  AddRecIn := 0;
  If Not CheckWrite Then
    Exit;
  If BT^.Save Then
    Begin
    OpBegin(0);
    If BTError = 0 Then
      AddRecIn := AddRecWork(Rec);
    OpEnd(btErrSaveAddRec);
    If BTError <> 0 Then
      AddRecIn := 0;
    End
  Else
    AddRecIn := AddRecWork(Rec);
  End;


Procedure BTFileObj.DeleteRecIn(Ref: LongInt);
  Begin
  BTError := 0;
  If Not CheckWrite Then
    Exit;
  If BT^.Save and (Ref > 0) Then
    Begin
    OpBegin(0);
    If BTError = 0 Then
      DeleteRecWork(Ref);
    OpEnd(btErrSaveDelRec);
    End
  Else
    DeleteRecWork(Ref);
  End;


Procedure BTFileObj.AddKeyIn(KN: Word; Ref: LongInt; Key: String);
  Begin
  BTError := 0;
  If Not CheckKey(KN) Then
    Exit;
  If Not CheckWrite Then
    Exit;
  If BT^.Save Then
    Begin
    OpBegin(KN);
    If BTError = 0 Then
      AddKeyWork(KN, Ref, Key);
    OpEnd(btErrSaveAddKey);
    End
  Else
    AddKeyWork(KN, Ref, Key);
  End;


Procedure BTFileObj.DeleteKeyIn(KN: Word; Ref: LongInt; Key: String);
  Begin
  BTError := 0;
  If Not CheckKey(KN) Then
    Exit;
  If Not CheckWrite Then
    Exit;
  If BT^.Save Then
    Begin
    OpBegin(KN);
    If BTError = 0 Then
      DeleteKeyWork(KN, Ref, Key);
    OpEnd(btErrSaveDelKey);
    End
  Else
    DeleteKeyWork(KN, Ref, Key);
  End;


{ ---- variable length records ----
  A record of S = LenRec bytes holds: the data (S-6 bytes in the first record,
  S-7 after a first byte 1 in the others), a Word with the bytes used at S-6 and
  the number of the next record, or 0, at S-4.  The chain is written from its
  end so that every record knows its successor. }

Type BTBytes = Array[0..65534] of Byte;
Type BTBytesPtr = ^BTBytes;

{ The records after the first one; returns the number of the first of them }
Function BTFileObj.AddVarRest(Src: Pointer; Len: LongInt): LongInt;
  Var
    S, SetLen, Number, Pos, N: LongInt;
    Buf: BTBytesPtr;
    Prev, Ref: LongInt;
    W: Word;

  Begin
  AddVarRest := 0;
  S := BT^.Info[0]^.LenRec;
  SetLen := S - 7;
  Number := (Len + SetLen - 1) Div SetLen;
  Pos := (Number - 1) * SetLen;
  Prev := 0;
  GetMem(Buf, S);
  While (Number > 0) and (BTError = 0) Do
    Begin
    FillChar(Buf^, S, 0);
    Buf^[0] := 1;
    N := Len - Pos;
    If N > SetLen Then
      N := SetLen;
    Move(BTBytesPtr(Src)^[Pos], Buf^[1], N);
    If Prev = 0 Then
      W := Len - Pos
    Else
      W := SetLen;
    Move(W, Buf^[S - 6], 2);
    Move(Prev, Buf^[S - 4], 4);
    Ref := AddRec(Buf^);
    If BTError = 0 Then
      Prev := Ref;
    Dec(Number);
    Pos := Pos - SetLen;
    End;
  FreeMem(Buf, S);
  AddVarRest := Prev;
  End;


Function BTFileObj.AddVarRecIn(Var Source; Len: Word): LongInt;
  Var
    S: LongInt;
    Buf: BTBytesPtr;
    First, Ref: LongInt;
    HeadLen: Word;
    Err: Word;

  Begin
  BTError := 0;
  AddVarRecIn := 0;
  If Not CheckWrite Then
    Exit;
  S := BT^.Info[0]^.LenRec;
  If S < 8 Then
    Begin
    BTError := btErrRecLen;
    Exit;
    End;
  If Len > BTMaxVarRec Then
    Begin
    BTError := btErrVarRec;
    Exit;
    End;
  First := 0;
  HeadLen := Len;
  If Len > S - 6 Then
    Begin
    First := AddVarRest(@BTBytesPtr(@Source)^[S - 6], Len - (S - 6));
    HeadLen := S - 6;
    End;
  If BTError <> 0 Then
    Begin
    Err := BTError;
    If First <> 0 Then
      DeleteVarRec(First);
    BTError := Err;
    Exit;
    End;
  GetMem(Buf, S);
  FillChar(Buf^, S, 0);
  Move(Source, Buf^[0], HeadLen);
  Move(HeadLen, Buf^[S - 6], 2);
  Move(First, Buf^[S - 4], 4);
  Ref := AddRec(Buf^);
  FreeMem(Buf, S);
  If BTError <> 0 Then
    Begin
    Err := BTError;
    If First <> 0 Then
      DeleteVarRec(First);
    BTError := Err;
    Exit;
    End;
  AddVarRecIn := Ref;
  End;


{ The first record of the chain goes last, so that a record never points to one
  that is already deleted }
Procedure BTFileObj.DeleteVarRecIn(Ref: LongInt);
  Var
    S, Next, Count: LongInt;

  Begin
  BTError := 0;
  If Not CheckWrite Then
    Exit;
  S := BT^.Info[0]^.LenRec;
  Count := 0;
  Repeat
    If (Ref < 1) or (Ref > BT^.Info[0]^.NumRec) Then
      Begin
      BTError := btErrBadRef;
      Exit;
      End;
    Inc(Count);
    If Count > BT^.Info[0]^.NumRec Then
      Begin
      BTError := btErrVarRec;
      Exit;
      End;
    If Not ReadBlock(BT^.DatFile, S * Ref + S - 4, Next, 4) Then
      Exit;
    DeleteRec(Ref);
    If BTError <> 0 Then
      Exit;
    Ref := Next;
  Until Next = 0;
  End;


Procedure BTFileObj.PutVarRecIn(Ref: LongInt; Var Source; Len: Word);
  Var
    S: LongInt;
    Buf: BTBytesPtr;
    OldNext, NewNext: LongInt;
    HeadLen: Word;
    Err: Word;

  Begin
  BTError := 0;
  If Not CheckWrite Then
    Exit;
  S := BT^.Info[0]^.LenRec;
  If S < 8 Then
    Begin
    BTError := btErrRecLen;
    Exit;
    End;
  If Len > BTMaxVarRec Then
    Begin
    BTError := btErrVarRec;
    Exit;
    End;
  If (Ref < 1) or (Ref > BT^.Info[0]^.NumRec) Then
    Begin
    BTError := btErrBadRef;
    Exit;
    End;
  NewNext := 0;
  HeadLen := Len;
  If Len > S - 6 Then
    Begin
    NewNext := AddVarRest(@BTBytesPtr(@Source)^[S - 6], Len - (S - 6));
    HeadLen := S - 6;
    End;
  If BTError = 0 Then
    ReadBlock(BT^.DatFile, S * Ref + S - 4, OldNext, 4);
  If BTError = 0 Then
    Begin
    GetMem(Buf, S);
    FillChar(Buf^, S, 0);
    Move(Source, Buf^[0], HeadLen);
    Move(HeadLen, Buf^[S - 6], 2);
    Move(NewNext, Buf^[S - 4], 4);
    PutRec(Ref, Buf^);
    FreeMem(Buf, S);
    End;
  If BTError <> 0 Then
    Begin
    Err := BTError;
    If NewNext <> 0 Then
      DeleteVarRec(NewNext);
    BTError := Err;
    Exit;
    End;
  If OldNext <> 0 Then
    DeleteVarRec(OldNext);
  End;


Procedure BTFileObj.GetVarRecPartIn(Ref: LongInt; Var Dest; Var Len: Word);
  Var
    S, Left, DestPos, SrcPos, N, Count: LongInt;
    Buf: BTBytesPtr;
    Used: Word;
    Next: LongInt;

  Begin
  BTError := 0;
  If Not BT^.Opened Then
    Begin
    BTError := btErrNotOpen;
    Len := 0;
    Exit;
    End;
  S := BT^.Info[0]^.LenRec;
  If S < 8 Then
    Begin
    BTError := btErrRecLen;
    Len := 0;
    Exit;
    End;
  Left := Len;
  Len := 0;
  DestPos := 0;
  SrcPos := 0;
  Count := 0;
  Next := Ref;
  GetMem(Buf, S);
  Repeat
    GetRec(Next, Buf^);
    If BTError <> 0 Then
      Break;
    Inc(Count);
    Move(Buf^[S - 6], Used, 2);
    Move(Buf^[S - 4], Next, 4);
    If (Used > S - 6 - SrcPos) or (Count > BT^.Info[0]^.NumRec) Then
      Begin
      BTError := btErrVarRec;
      Break;
      End;
    N := Used;
    If N > Left Then
      N := Left;
    Move(Buf^[SrcPos], BTBytesPtr(@Dest)^[DestPos], N);
    Inc(DestPos, N);
    Dec(Left, N);
    SrcPos := 1;
  Until (Next = 0) or (Left = 0);
  FreeMem(Buf, S);
  Len := DestPos;
  End;


Procedure BTFileObj.GetVarRecIn(Ref: LongInt; Var Dest; Var Len: Word);
  Begin
  Len := BTMaxVarRec;
  GetVarRecPart(Ref, Dest, Len);
  End;


Procedure BTFileObj.GetVarRecLenIn(Ref: LongInt; Var Len: Word);
  Var
    S, Total, Count: LongInt;
    Inf: Array[0..5] of Byte;
    Used: Word;

  Begin
  BTError := 0;
  Len := 0;
  If Not BT^.Opened Then
    Begin
    BTError := btErrNotOpen;
    Exit;
    End;
  S := BT^.Info[0]^.LenRec;
  Total := 0;
  Count := 0;
  Repeat
    If (Ref < 1) or (Ref > BT^.Info[0]^.NumRec) Then
      Begin
      BTError := btErrBadRef;
      Exit;
      End;
    If Not ReadBlock(BT^.DatFile, S * Ref + S - 6, Inf, 6) Then
      Exit;
    Move(Inf[0], Used, 2);
    Move(Inf[2], Ref, 4);
    Inc(Count);
    Inc(Total, Used);
    If (Total > BTMaxVarRec) or (Count > BT^.Info[0]^.NumRec) Then
      Begin
      BTError := btErrVarRec;
      Exit;
      End;
  Until Ref = 0;
  Len := Total;
  End;


{ ---- Reindex, Rebuild, Reorg ---- }

{ The keys of every live record, key after key.  Live = first 4 bytes 0.  A
  duplicate unique key: the record goes (with the keys it already has) and a
  note is written to NAME.MSG.  The file must be open. }
Procedure BTFileObj.AddAllKeys(Build: BTKeyFunc; IsVar: Boolean; ExpRead, ExpDel: LongInt;
                               Check: Boolean; AbortErr: Word);
  Var
    Msg: Text;
    MsgOpen: Boolean;
    Buf: BTBytesPtr;
    BufLen, L, NrOfRecs, Read, Written, Deleted, First: LongInt;
    I, J, Len: Word;
    Key: String;
    NumS: String[5];
    Err: Word;

  Procedure Note(Const Head: String);
    Var
      k: LongInt;
    Begin
    If Not MsgOpen Then
      Begin
      mfAssign(Msg, FileBase('MSG', False));
      mfRewrite(Msg);
      If IoResult <> 0 Then
        Begin
        BTError := btErrIOBase + 1;
        Exit;
        End;
      MsgOpen := True;
      End;
    WriteLn(Msg, Head);
    WriteLn(Msg, 'Dump follows');
    For k := 0 to Len - 1 Do
      Write(Msg, Chr(Buf^[k]));
    WriteLn(Msg);
    If IoResult <> 0 Then
      BTError := btErrIOBase + 1;
    End;

  Begin
  BTError := 0;
  MsgOpen := False;
  BufLen := BT^.Info[0]^.LenRec;
  If IsVar Then
    BufLen := 65535;
  GetMem(Buf, BufLen);
  NrOfRecs := BT^.Info[0]^.NumRec;
  Read := 0;
  Written := 0;
  Deleted := 0;
  I := 1;
  While (I <= BT^.NrOfKeys) and (BTError = 0) Do
    Begin
    Read := 0;
    Written := 0;
    Deleted := 0;
    L := 1;
    While (L <= NrOfRecs) and (BTError = 0) Do
      Begin
      GetRec(L, Buf^);
      If BTError = 0 Then
        Begin
        Move(Buf^[0], First, 4);
        If First <> 0 Then
          Inc(Deleted)
        Else
          Begin
          Inc(Read);
          Len := BT^.Info[0]^.LenRec;
          If IsVar Then
            GetVarRec(L, Buf^, Len);
          If BTError = 0 Then
            Begin
            Key := Build(Buf^, I);
            If BTAddNullKeys or (Key <> '') Then
              Begin
              AddKey(I, L, Key);
              If BTError = 0 Then
                Inc(Written)
              Else If BTError = btErrDuplicate Then
                Begin
                BTError := 0;
                Str(I, NumS);
                Note('Key ' + Key + #13#10 + 'with number ' + NumS + ' duplicate!');
                J := 1;
                While (J < I) and (BTError = 0) Do
                  Begin
                  DeleteKey(J, L, Build(Buf^, J));
                  Inc(J);
                  End;
                If BTError = 0 Then
                  Begin
                  If IsVar Then
                    DeleteVarRec(L)
                  Else
                    DeleteRec(L);
                  End;
                End;
              End;
            If (BTError = 0) and (@BTRexProc <> Nil) Then
              If Not BTRexProc(I, Read, Written, Buf^, Len) Then
                BTError := AbortErr;
            End;
          End;
        End;
      Inc(L);
      End;
    Inc(I);
    End;
  FreeMem(Buf, BufLen);
  If MsgOpen Then
    Begin
    System.Close(Msg);
    If IoResult <> 0 Then;
    End;
  If (BTError = 0) and Check and (BT^.NrOfKeys > 0) Then
    If (Read <> ExpRead) or (Deleted <> ExpDel) Then
      BTError := btErrCounts;
  Err := BTError;
  BTError := Err;
  End;


Procedure BTFileObj.DoReindex(Build: BTKeyFunc; IsVar: Boolean);
  Var
    OldFirst, OldFree, OldNum, OldLen: LongInt;
    Flag: Boolean;
    n: Word;

  Begin
  BTError := 0;
  If BT^.Opened Then
    Close;
  BTError := 0;
  { the header of the data file, as it is (the modified mark may be set) }
  FreeInfo;
  BT^.NrOfKeys := 0;
  MakeInfo(0);
  BT^.DatName := FileBase('DAT', True);
  If Not FileExist(BT^.DatName) Then
    Begin
    BTError := btErrNoData;
    Exit;
    End;
  mfAssign(BT^.DatFile, BT^.DatName);
  FileMode := fmReadWrite + fmDenyNone;
  mfReset(BT^.DatFile, 1);
  BTError := IoResult;
  If BTError <> 0 Then
    Begin
    Inc(BTError, btErrIOBase);
    Exit;
    End;
  Flag := False;
  If GetInfo(0, Flag) Then
    Begin
    OldFirst := BT^.Info[0]^.FirstFree;
    OldFree := BT^.Info[0]^.NumberFree;
    OldNum := BT^.Info[0]^.NumRec;
    OldLen := BT^.Info[0]^.LenRec;
    If OldLen < BTInfoLen Then
      BTError := btErrRecLen
    Else
      Begin
      BT^.NrOfKeys := BT^.NDef;
      MakeInfo(0);
      BT^.Info[0]^.FirstFree := OldFirst;
      BT^.Info[0]^.NumberFree := OldFree;
      BT^.Info[0]^.NumRec := OldNum;
      BT^.Info[0]^.LenRec := OldLen;
      If PutInfo(0) Then;               {the number of keys, mark cleared}
      End;
    End;
  n := IoResult;
  System.Close(BT^.DatFile);
  n := IoResult;
  If BTError <> 0 Then
    Exit;
  CreateIndex;
  If BTError <> 0 Then
    Exit;
  Open;
  If BTError <> 0 Then
    Exit;
  AddAllKeys(Build, IsVar, OldNum - OldFree, OldFree, Not IsVar, btErrAborted);
  n := BTError;
  Close;
  If BTError = 0 Then
    BTError := n;
  End;


Procedure BTFileObj.Reindex(Build: BTKeyFunc);
  Begin
  DoReindex(Build, False);
  End;


Procedure BTFileObj.ReindexVar(Build: BTKeyFunc);
  Begin
  DoReindex(Build, True);
  End;


{ Copies the live records of NAME.SAV into a new fileblock, then makes the keys }
Procedure BTFileObj.DoReorg(OldLen, NewLen: LongInt; MaxDiff: Word; IsVar: Boolean;
                            Build: BTKeyFunc; Change: BTChangeFunc);
  Var
    F, Sav: File;
    DatName, SavName: String;
    OldBuf, NewBuf: BTBytesPtr;
    OldSize, NewSize: LongInt;
    Got, Read, Written, Ref, TRef, RebRef, First, Used, Nxt, Pos, LRef: LongInt;
    Len: Word;
    Err: Word;
    Msg: Text;
    MsgOpen: Boolean;
    Finished, Found, Bad: Boolean;
    n: Integer;
    Chunks, Z: LongInt;

  Procedure Note(Const Head: String);
    Var
      k: LongInt;
    Begin
    If Not MsgOpen Then
      Begin
      mfAssign(Msg, FileBase('MSG', False));
      mfRewrite(Msg);
      If IoResult <> 0 Then
        Begin
        BTError := btErrIOBase + 1;
        Exit;
        End;
      MsgOpen := True;
      End;
    WriteLn(Msg, Head);
    WriteLn(Msg, 'Dump follows');
    For k := 0 to OldLen - 1 Do
      Write(Msg, Chr(NewBuf^[k]));
    WriteLn(Msg);
    If IoResult <> 0 Then
      BTError := btErrIOBase + 1;
    End;

  { the next live record of the old file, put together from its chain }
  Procedure NextVar;
    Begin
    Found := False;
    Bad := False;
    TRef := RebRef;
    Repeat
      Inc(TRef);
      Seek(Sav, TRef * OldLen);
      BlockRead(Sav, First, 4, Got);
      n := IoResult;
      If Got <> 4 Then
        Begin
        Finished := True;
        Exit;
        End;
    Until First = 0;
    Seek(Sav, TRef * OldLen);
    BlockRead(Sav, OldBuf^, OldLen, Got);
    n := IoResult;
    If Got <> OldLen Then
      Begin
      Finished := True;
      Exit;
      End;
    Found := True;
    Move(OldBuf^[OldLen - 6], Used, 2);
    Used := Used And $FFFF;
    Move(OldBuf^[OldLen - 4], Nxt, 4);
    If Used > OldLen - 6 Then
      Begin
      Bad := True;
      RebRef := TRef;
      Exit;
      End;
    Move(OldBuf^[0], NewBuf^[0], Used);
    Pos := Used;
    Chunks := 0;
    While (Nxt <> 0) and (Not Bad) Do
      Begin
      Inc(Chunks);
      LRef := Nxt;
      Seek(Sav, Nxt * OldLen);
      BlockRead(Sav, OldBuf^, OldLen, Got);
      n := IoResult;
      If Got <> OldLen Then
        Begin
        Bad := True;
        Break;
        End;
      Move(OldBuf^[OldLen - 6], Used, 2);
      Used := Used And $FFFF;
      Move(OldBuf^[OldLen - 4], Nxt, 4);
      If (Used > OldLen - 7) or (Pos + Used > BTMaxVarRec) or (Nxt = LRef) or (Chunks >= 2048) Then
        Bad := True
      Else
        Begin
        Move(OldBuf^[1], NewBuf^[Pos], Used);
        Inc(Pos, Used);
        End;
      End;
    RebRef := TRef;
    If Not Bad Then
      Len := Pos;
    End;

  Begin
  BTError := 0;
  If BT^.Opened Then
    Close;
  BTError := 0;
  If (OldLen > 65535) or (NewLen > 65535) or (IsVar and ((OldLen > BTMaxVarRec) or (NewLen > BTMaxVarRec))) Then
    Begin
    BTError := btErrTooLong;
    Exit;
    End;
  DatName := FileBase('DAT', False);
  SavName := FileBase('SAV', False);
  If Not FileExist(SavName) Then
    Begin
    If Not FileExist(DatName) Then
      Begin
      BTError := btErrNoData;
      Exit;
      End;
    mfAssign(F, DatName);
    mfRename(F, SavName);
    n := IoResult;
    If n <> 0 Then
      Begin
      BTError := btErrIOBase + n;
      Exit;
      End;
    End;
  BTCreate(NewLen);
  If BTError <> 0 Then
    Exit;
  Open;
  If BTError <> 0 Then
    Exit;
  OldSize := OldLen;
  NewSize := NewLen;
  If IsVar Then
    Begin
    OldSize := 65535;
    NewSize := 65535;
    End;
  GetMem(OldBuf, OldSize);
  GetMem(NewBuf, NewSize);
  MsgOpen := False;
  mfAssign(Sav, SavName);
  FileMode := fmReadOnly + fmDenyNone;
  mfReset(Sav, 1);
  n := IoResult;
  If n <> 0 Then
    BTError := btErrIOBase + n;
  Read := 0;
  Written := 0;
  If BTError = 0 Then
    Begin
    BlockRead(Sav, OldBuf^, OldLen, Got);          {the header record}
    n := IoResult;
    If (n <> 0) or (Got <> OldLen) Then
      BTError := btErrCorrupt;
    End;
  RebRef := 0;
  Finished := False;
  While (BTError = 0) and (Not Finished) Do
    Begin
    If IsVar Then
      Begin
      NextVar;
      If Finished Then
        Break;
      If Bad Then
        Begin
        { not readable: the raw record goes to the message file }
        Move(OldBuf^[0], NewBuf^[0], OldLen);
        Note('Data not readable');
        Continue;
        End;
      Inc(Read);
      Move(NewBuf^[0], OldBuf^[0], Len);       {the record is now in OldBuf}
      End
    Else
      Begin
      BlockRead(Sav, OldBuf^, OldLen, Got);
      n := IoResult;
      If Got <> OldLen Then
        Begin
        Finished := True;
        If n <> 0 Then
          BTError := btErrIOBase + n;
        Break;
        End;
      Inc(Read);
      Len := OldLen;
      End;
    Z := NewSize;
    If IsVar and (LongInt(Len) + MaxDiff + 8 < Z) Then
      Z := LongInt(Len) + MaxDiff + 8;
    FillChar(NewBuf^[0], Z, 0);
    If Change(OldBuf^, NewBuf^, Len) Then
      Begin
      If IsVar Then
        Ref := AddVarRec(NewBuf^, Len)
      Else
        Ref := AddRec(NewBuf^);
      If BTError = 0 Then
        Inc(Written);
      End;
    If (BTError = 0) and (@BTRexProc <> Nil) Then
      If Not BTRexProc(0, Read, Written, NewBuf^, Len) Then
        BTError := btErrRexAbort;
    End;
  If MsgOpen Then
    Begin
    System.Close(Msg);
    n := IoResult;
    End;
  System.Close(Sav);
  n := IoResult;
  FreeMem(OldBuf, OldSize);
  FreeMem(NewBuf, NewSize);
  If BTError = 0 Then
    Flush;
  If BTError <> 0 Then
    Begin
    Err := BTError;
    Close;
    BTError := Err;
    Exit;
    End;
  mfErase(Sav);                          {the old data file is no longer needed}
  n := IoResult;
  AddAllKeys(Build, IsVar, 0, 0, False, btErrRexAbort);
  Err := BTError;
  Close;
  If BTError = 0 Then
    BTError := Err;
  End;


Procedure BTFileObj.Reorg(OldLen, NewLen: LongInt; Build: BTKeyFunc; Change: BTChangeFunc);
  Begin
  DoReorg(OldLen, NewLen, 0, False, Build, Change);
  End;


Procedure BTFileObj.ReorgVar(OldLen, NewLen: LongInt; MaxDiff: Word; Build: BTKeyFunc; Change: BTChangeFunc);
  Begin
  DoReorg(OldLen, NewLen, MaxDiff, True, Build, Change);
  End;


{ Rebuild: keep the live records as they are }
Function BTNoChange(Var OldRec, NewRec; Var Len: Word): Boolean;
  Begin
  If LongInt(OldRec) = 0 Then
    Begin
    Move(OldRec, NewRec, Len);
    BTNoChange := True;
    End
  Else
    BTNoChange := False;
  End;


Procedure BTFileObj.Rebuild(RecLen: LongInt; Build: BTKeyFunc);
  Begin
  DoReorg(RecLen, RecLen, 0, False, Build, BTNoChange);
  End;


Procedure BTFileObj.RebuildVar(RecLen: LongInt; Build: BTKeyFunc);
  Begin
  DoReorg(RecLen, RecLen, 0, True, Build, BTNoChange);
  End;


{ ---- more key calls ---- }

Function BTFileObj.KeyExistsIn(KN: Word; Key: String; Ref: LongInt): Boolean;
  Var
    Found: Boolean;
    K: String;
    R: LongInt;

  Begin
  BTError := 0;
  KeyExistsIn := False;
  If Not CheckKey(KN) Then
    Exit;
  K := Key;
  R := Ref;
  LookFor(KN, R, K, Found);
  KeyExistsIn := (BTError = 0) and Found;
  BTError := 0;
  End;


{ The text one step above Key, in the order of the index: a #0 added, or the
  last character that can be raised.  The search then finds the first key at or
  after that. }
Procedure BTFileObj.NextDiffKeyIn(KN: Word; Var Key: String; Var Ref: LongInt);
  Var
    K: String;
    I: Integer;
    R: LongInt;

  Begin
  BTError := 0;
  If Not CheckKey(KN) Then
    Exit;
  K := Key;
  If Length(K) < BT^.Info[KN]^.KeyLen Then
    K := K + #0
  Else
    Begin
    I := BT^.Info[KN]^.KeyLen;
    Repeat
      K[I] := Succ(K[I]);
      Dec(I);
    Until (I = 0) or (K[I + 1] <> #0);
    If K[I + 1] = #0 Then
      Begin
      ClearKey(KN);
      BTError := btErrNoDiffNext;
      Exit;
      End;
    End;
  SearchKey(KN, K, R);
  If BTError = 0 Then
    Begin
    Key := K;
    Ref := R;
    End
  Else If (BTError >= 10200) and (BTError <= 10299) Then
    BTError := btErrNoDiffNext;
  End;


Procedure BTFileObj.PrevDiffKeyIn(KN: Word; Var Key: String; Var Ref: LongInt);
  Var
    K: String;
    R: LongInt;

  Begin
  BTError := 0;
  If Not CheckKey(KN) Then
    Exit;
  K := Key;
  R := 0;
  BT^.Info[KN]^.SeqOK := False;
  PrevKey(KN, K, R);              {the largest key below Key, whatever its record}
  If BTError = btErrNoPrev Then
    BTError := btErrNoDiffPrev
  Else If BTError = 0 Then
    Begin
    Key := K;
    Ref := R;
    End;
  End;


{ The trees go; the pages stay in the file but are no longer used }
Procedure BTFileObj.DeleteAllKeysIn(KN: Word);
  Var
    i: Word;
    I2: BTKeyInfoPtr;

  Begin
  BTError := 0;
  If Not CheckKey(KN) Then
    Exit;
  If Not CheckWrite Then
    Exit;
  MarkDirty;
  If BTError <> 0 Then
    Exit;
  If BT^.Save Then
    Begin
    OpBegin(KN);
    If BTError <> 0 Then
      Begin
      OpEnd(btErrSaveDelAll);
      Exit;
      End;
    End;
  For i := 1 to BTCacheSize Do
    If BT^.Cache[i] <> Nil Then
      If BT^.Cache[i]^.KeyNr = KN Then
        Begin
        BT^.Cache[i]^.Used := False;
        BT^.Cache[i]^.Dirty := False;
        End;
  I2 := BT^.Info[KN];
  I2^.NumKeys := 0;
  I2^.FirstFree := -1;
  I2^.NumberFree := 0;
  I2^.NumRec := 0;
  I2^.RootRef := 0;
  I2^.PathInd := 0;
  I2^.SeqOK := True;
  I2^.Changed := True;
  If BT^.Save Then
    OpEnd(btErrSaveDelAll);
  End;


{ The position of a key from the two top levels, pages assumed 3/4 full below
  the root (the original's estimate). }
Procedure BTFileObj.GetApprRelPosIn(KN: Word; Var RelPos: Word; Scale: Word; Key: String; Ref: LongInt);
  Var
    C, K, L, R: Integer;
    RefNr, TempL, Est, EstN: LongInt;
    P: BTPagePtr;
    Stop: Boolean;
    I: BTKeyInfoPtr;
    Avg, NrRoot, NrSec, RootItem, ItemSec: LongInt;

  Begin
  BTError := 0;
  If Not CheckKey(KN) Then
    Exit;
  If Scale = 0 Then
    Begin
    BTError := btErrApprScale;
    Exit;
    End;
  I := BT^.Info[KN];
  If I^.RootRef = 0 Then
    Begin
    BTError := btErrEmptyKeyB;
    Exit;
    End;
  Avg := BTPageSize - (BTPageSize shr 2);
  NrSec := Avg;
  NrRoot := 0;
  RootItem := -1;
  ItemSec := 0;
  K := 0;
  Stop := False;
  RefNr := I^.RootRef;
  While (RefNr <> 0) and (Not Stop) Do
    Begin
    GetPage(KN, RefNr, P);
    If BTError <> 0 Then
      Exit;
    L := 1;
    R := P^.ItemsOnPage;
    Repeat
      K := (L + R) shr 1;
      C := CompKeys(Key, P^.ItemArray[K].KeyStr, Ref, P^.ItemArray[K].DataRef, I^.AllowDup);
      If C <= 0 Then
        R := K - 1;
      If C >= 0 Then
        L := K + 1;
    Until R < L;
    If L - R > 1 Then
      Stop := True
    Else If R = 0 Then
      RefNr := P^.BckwPageRef
    Else
      RefNr := P^.ItemArray[R].PageRef;
    If RootItem = -1 Then
      Begin
      NrRoot := P^.ItemsOnPage;
      If L - R > 1 Then
        RootItem := K
      Else
        RootItem := R;
      End
    Else
      Begin
      NrSec := P^.ItemsOnPage;
      If L - R > 1 Then
        ItemSec := K
      Else
        ItemSec := R;
      Stop := True;
      End;
    End;
  EstN := (Avg + 1) * (NrRoot + 1);
  If (ItemSec = 1) and (RootItem = 0) Then
    Est := 1
  Else
    Begin
    TempL := ((ItemSec * (Avg + 1)) shl 1) Div NrSec;
    Est := RootItem * (Avg + 1) + (TempL - TempL shr 1);
    End;
  TempL := (Est * (Scale + 1)) Div EstN;
  If TempL > Scale Then
    TempL := Scale;
  RelPos := TempL;
  End;


Procedure BTFileObj.GetApprKeyAndRefIn(KN: Word; RelPos, Scale: Word; Var Key: String; Var Ref: LongInt);
  Var
    P: BTPagePtr;
    I: BTKeyInfoPtr;
    Avg, EstN, Est, EstRoot, EstSec, Cor, TempL: LongInt;

  Begin
  BTError := 0;
  If Not CheckKey(KN) Then
    Exit;
  If (Scale = 0) or (RelPos > Scale) Then
    Begin
    BTError := btErrApprArg;
    Exit;
    End;
  I := BT^.Info[KN];
  If I^.RootRef = 0 Then
    Begin
    BTError := btErrEmptyKeyA;
    Exit;
    End;
  GetPage(KN, I^.RootRef, P);
  If BTError <> 0 Then
    Exit;
  If P^.BckwPageRef = 0 Then
    Avg := 0
  Else
    Avg := BTPageSize - (BTPageSize shr 2);
  EstN := (Avg + 1) * (P^.ItemsOnPage + 1);
  Est := (EstN * RelPos) Div (Scale + 1) + EstN Div Scale - (EstN Div Scale) shr 1;
  If Est >= EstN Then
    Est := EstN - 1;
  EstRoot := Est Div (Avg + 1);
  EstSec := Est Mod (Avg + 1);
  If (P^.BckwPageRef = 0) or (EstSec = 0) Then
    Begin
    If EstRoot = 0 Then
      Begin
      Key := '';
      Ref := 0;
      End
    Else
      Begin
      Key := P^.ItemArray[EstRoot].KeyStr;
      Ref := P^.ItemArray[EstRoot].DataRef;
      End;
    Exit;
    End;
  If EstRoot = 0 Then
    GetPage(KN, P^.BckwPageRef, P)
  Else
    GetPage(KN, P^.ItemArray[EstRoot].PageRef, P);
  If BTError <> 0 Then
    Exit;
  If (EstSec = 2) and (EstRoot = 0) Then
    Cor := 2
  Else
    Begin
    TempL := ((EstSec * P^.ItemsOnPage) shl 1) Div Avg;
    Cor := TempL - TempL shr 1;
    End;
  If Cor = 0 Then
    Inc(Cor);
  If Cor > P^.ItemsOnPage Then
    Cor := P^.ItemsOnPage;
  Key := P^.ItemArray[Cor].KeyStr;
  Ref := P^.ItemArray[Cor].DataRef;
  End;


Procedure BTFileObj.GetRec(Ref: LongInt; Var Rec);
  Begin
  BTError := 0;
  If Not NetEnter('R') Then
    Exit;
  GetRecIn(Ref, Rec);
  NetLeave;
  End;


Procedure BTFileObj.GetVarRec(Ref: LongInt; Var Dest; Var Len: Word);
  Begin
  BTError := 0;
  If Not NetEnter('R') Then
    Exit;
  GetVarRecIn(Ref, Dest, Len);
  NetLeave;
  End;


Procedure BTFileObj.GetVarRecPart(Ref: LongInt; Var Dest; Var Len: Word);
  Begin
  BTError := 0;
  If Not NetEnter('R') Then
    Exit;
  GetVarRecPartIn(Ref, Dest, Len);
  NetLeave;
  End;


Procedure BTFileObj.GetVarRecLen(Ref: LongInt; Var Len: Word);
  Begin
  BTError := 0;
  If Not NetEnter('R') Then
    Exit;
  GetVarRecLenIn(Ref, Len);
  NetLeave;
  End;


Function BTFileObj.KeyExists(KN: Word; Key: String; Ref: LongInt): Boolean;
  Begin
  KeyExists := False;
  If Not NetEnter('R') Then
    Exit;
  KeyExists := KeyExistsIn(KN, Key, Ref);
  NetLeave;
  End;


Procedure BTFileObj.NextDiffKey(KN: Word; Var Key: String; Var Ref: LongInt);
  Begin
  BTError := 0;
  If Not NetEnter('R') Then
    Exit;
  NextDiffKeyIn(KN, Key, Ref);
  NetLeave;
  End;


Procedure BTFileObj.PrevDiffKey(KN: Word; Var Key: String; Var Ref: LongInt);
  Begin
  BTError := 0;
  If Not NetEnter('R') Then
    Exit;
  PrevDiffKeyIn(KN, Key, Ref);
  NetLeave;
  End;


Procedure BTFileObj.GetApprRelPos(KN: Word; Var RelPos: Word; Scale: Word; Key: String; Ref: LongInt);
  Begin
  BTError := 0;
  If Not NetEnter('R') Then
    Exit;
  GetApprRelPosIn(KN, RelPos, Scale, Key, Ref);
  NetLeave;
  End;


Procedure BTFileObj.GetApprKeyAndRef(KN: Word; RelPos, Scale: Word; Var Key: String; Var Ref: LongInt);
  Begin
  BTError := 0;
  If Not NetEnter('R') Then
    Exit;
  GetApprKeyAndRefIn(KN, RelPos, Scale, Key, Ref);
  NetLeave;
  End;


Procedure BTFileObj.FindKey(KN: Word; Key: String; Var Ref: LongInt);
  Begin
  BTError := 0;
  If Not NetEnter('R') Then
    Exit;
  FindKeyIn(KN, Key, Ref);
  NetLeave;
  End;


Procedure BTFileObj.FindKeyRef(KN: Word; Key: String; Ref: LongInt);
  Begin
  BTError := 0;
  If Not NetEnter('R') Then
    Exit;
  FindKeyRefIn(KN, Key, Ref);
  NetLeave;
  End;


Procedure BTFileObj.SearchKey(KN: Word; Var Key: String; Var Ref: LongInt);
  Begin
  BTError := 0;
  If Not NetEnter('R') Then
    Exit;
  SearchKeyIn(KN, Key, Ref);
  NetLeave;
  End;


Procedure BTFileObj.FirstKey(KN: Word; Var Key: String; Var Ref: LongInt);
  Begin
  BTError := 0;
  If Not NetEnter('R') Then
    Exit;
  FirstKeyIn(KN, Key, Ref);
  NetLeave;
  End;


Procedure BTFileObj.LastKey(KN: Word; Var Key: String; Var Ref: LongInt);
  Begin
  BTError := 0;
  If Not NetEnter('R') Then
    Exit;
  LastKeyIn(KN, Key, Ref);
  NetLeave;
  End;


Procedure BTFileObj.NextKey(KN: Word; Var Key: String; Var Ref: LongInt);
  Begin
  BTError := 0;
  If Not NetEnter('R') Then
    Exit;
  NextKeyIn(KN, Key, Ref);
  NetLeave;
  End;


Procedure BTFileObj.PrevKey(KN: Word; Var Key: String; Var Ref: LongInt);
  Begin
  BTError := 0;
  If Not NetEnter('R') Then
    Exit;
  PrevKeyIn(KN, Key, Ref);
  NetLeave;
  End;


Procedure BTFileObj.GetKeyHeader(KN: Word; Var FirstFree, NumberFree, NumRec, RootRef: LongInt);
  Begin
  BTError := 0;
  If Not NetEnter('R') Then
    Exit;
  GetKeyHeaderIn(KN, FirstFree, NumberFree, NumRec, RootRef);
  NetLeave;
  End;


Procedure BTFileObj.GetPageCopy(KN: Word; Ref: LongInt; Var Pg: BTPage);
  Begin
  BTError := 0;
  If Not NetEnter('R') Then
    Exit;
  GetPageCopyIn(KN, Ref, Pg);
  NetLeave;
  End;


Function BTFileObj.GetNumRecs: LongInt;
  Begin
  GetNumRecs := 0;
  If Not NetEnter('R') Then
    Exit;
  GetNumRecs := GetNumRecsIn();
  NetLeave;
  End;


Function BTFileObj.GetKeyCount(KN: Word): LongInt;
  Begin
  GetKeyCount := 0;
  If Not NetEnter('R') Then
    Exit;
  GetKeyCount := GetKeyCountIn(KN);
  NetLeave;
  End;


Function BTFileObj.AddRec(Var Rec): LongInt;
  Begin
  AddRec := 0;
  If Not NetEnter('W') Then
    Exit;
  AddRec := AddRecIn(Rec);
  NetLeave;
  End;


Procedure BTFileObj.PutRec(Ref: LongInt; Var Rec);
  Begin
  BTError := 0;
  If Not NetEnter('W') Then
    Exit;
  PutRecIn(Ref, Rec);
  NetLeave;
  End;


Procedure BTFileObj.DeleteRec(Ref: LongInt);
  Begin
  BTError := 0;
  If Not NetEnter('W') Then
    Exit;
  DeleteRecIn(Ref);
  NetLeave;
  End;


Procedure BTFileObj.AddKey(KN: Word; Ref: LongInt; Key: String);
  Begin
  BTError := 0;
  If Not NetEnter('W') Then
    Exit;
  AddKeyIn(KN, Ref, Key);
  NetLeave;
  End;


Procedure BTFileObj.DeleteKey(KN: Word; Ref: LongInt; Key: String);
  Begin
  BTError := 0;
  If Not NetEnter('W') Then
    Exit;
  DeleteKeyIn(KN, Ref, Key);
  NetLeave;
  End;


Function BTFileObj.AddVarRec(Var Source; Len: Word): LongInt;
  Begin
  AddVarRec := 0;
  If Not NetEnter('W') Then
    Exit;
  AddVarRec := AddVarRecIn(Source, Len);
  NetLeave;
  End;


Procedure BTFileObj.PutVarRec(Ref: LongInt; Var Source; Len: Word);
  Begin
  BTError := 0;
  If Not NetEnter('W') Then
    Exit;
  PutVarRecIn(Ref, Source, Len);
  NetLeave;
  End;


Procedure BTFileObj.DeleteVarRec(Ref: LongInt);
  Begin
  BTError := 0;
  If Not NetEnter('W') Then
    Exit;
  DeleteVarRecIn(Ref);
  NetLeave;
  End;


Procedure BTFileObj.DeleteAllKeys(KN: Word);
  Begin
  BTError := 0;
  If Not NetEnter('W') Then
    Exit;
  DeleteAllKeysIn(KN);
  NetLeave;
  End;


{ ---- sharing with other programs ----
  The protocol is the original's.  Every program has a station number, claimed
  by locking one byte.  The .DIA file holds one set of flags for every
  station: which keys another station has changed since this one last looked.
  A program that changes anything holds the locks on byte 0 and on the whole
  flag area ("part one" and "part two"); one that reads holds the lock on its
  own flag set, which keeps the writers out.  All locks are on bytes far past
  the end of the file, so that nobody's reading or writing is ever refused by
  the system.  Locks belong to the process: one program must not open the same
  fileblock twice. }

Const
  NetLockBase = $40000000;
  NetClaimBase = $40001000;
  NetRecBase = $60000000;

Function BTFileObj.TryLock(Start, Len: LongInt; Wait: Boolean): Boolean;
  Var
    n: Word;
    Code: Word;

  Begin
  TryLock := False;
  n := 0;
  Repeat
    Code := LockFile(BT^.DiaFile, Start, Len);
    If Code = 0 Then
      Begin
      TryLock := True;
      Exit;
      End;
    If Code <> $21 Then
      Exit;
    Inc(n);
    If Wait and (n < BTLockRetries) Then
      MKDelay(1 + Random(BTLockDelayMs));
  Until (Not Wait) or (n >= BTLockRetries);
  End;


Procedure BTFileObj.NetUnLock(Start, Len: LongInt);
  Begin
  If UnLockFile(BT^.DiaFile, Start, Len) <> 0 Then
    If BTError = 0 Then
      BTError := btErrUnlockFB;
  End;


Function BTFileObj.NetLockPart1: Boolean;
  Begin
  NetLockPart1 := TryLock(NetLockBase, 1, True);
  End;


Function BTFileObj.NetLockPart2: Boolean;
  Begin
  NetLockPart2 := TryLock(NetLockBase + 3, BT^.DiaLenM3, True);
  End;


Procedure BTFileObj.NetUnLockPart1;
  Begin
  NetUnLock(NetLockBase, 1);
  End;


Procedure BTFileObj.NetUnLockPart2;
  Begin
  NetUnLock(NetLockBase + 3, BT^.DiaLenM3);
  End;


Function BTFileObj.NetLockMine(Wait: Boolean): Boolean;
  Begin
  NetLockMine := TryLock(NetLockBase + 3 + LongInt(BT^.WS) * BT^.SetLen, BT^.SetLen, Wait);
  End;


Procedure BTFileObj.NetUnLockMine;
  Begin
  If UnLockFile(BT^.DiaFile, NetLockBase + 3 + LongInt(BT^.WS) * BT^.SetLen, BT^.SetLen) <> 0 Then
    If BTError = 0 Then
      BTError := btErrUnlockRead;
  End;


{ True when the .DIA file is in its quiet state: right length, marker 2000 }
Function BTFileObj.NetFlagsValid: Boolean;
  Var
    W: Word;

  Begin
  NetFlagsValid := False;
  If FileSize(BT^.DiaFile) <> 3 + LongInt(BT^.SetLen) * (BTMaxStations + 1) Then
    Exit;
  Seek(BT^.DiaFile, 1);
  BlockRead(BT^.DiaFile, W, 2);
  If IoResult <> 0 Then
    Exit;
  NetFlagsValid := W = 2000;
  End;


Procedure BTFileObj.NetGetFlags(Var FS: BTFlags);
  Begin
  FillChar(FS, SizeOf(FS), 0);
  If ReadBlock(BT^.DiaFile, 3 + LongInt(BT^.WS) * BT^.SetLen, FS, BT^.SetLen) Then;
  End;


{ The marker, and every station's flags: this station's are cleared, the
  others get FS added (Complete: FS has every bit set, nothing to read) }
Procedure BTFileObj.NetPutFlags(Var FS: BTFlags; Complete: Boolean);
  Var
    Buf: Array[0..1023] of Byte;
    Old: Array[0..1023] of Byte;
    N, Area: LongInt;
    W: Word;
    st, b: Word;

  Begin
  Area := LongInt(BT^.SetLen) * (BTMaxStations + 1);
  N := 2 + Area;
  FillChar(Buf, SizeOf(Buf), 0);
  W := 2000;
  Move(W, Buf[0], 2);
  If Not Complete Then
    If Not ReadBlock(BT^.DiaFile, 3, Old, Area) Then
      Exit;
  For st := 1 to BTMaxStations Do
    If st <> BT^.WS Then
      For b := 0 to BT^.SetLen - 1 Do
        If Complete Then
          Buf[2 + st * BT^.SetLen + b] := FS[b]
        Else
          Buf[2 + st * BT^.SetLen + b] := Old[st * BT^.SetLen + b] or FS[b];
  If WriteBlock(BT^.DiaFile, 1, Buf, N) Then;
  End;


Procedure BTFileObj.NetResetMine;
  Var
    Z: BTFlags;

  Begin
  FillChar(Z, SizeOf(Z), 0);
  If WriteBlock(BT^.DiaFile, 3 + LongInt(BT^.WS) * BT^.SetLen, Z, BT^.SetLen) Then;
  End;


Function FlagIn(Var FS: BTFlags; n: Word): Boolean;
  Begin
  FlagIn := (FS[n shr 3] and (1 shl (n and 7))) <> 0;
  End;


{ Forget what the other stations have changed }
Procedure BTFileObj.NetReact(Var FS: BTFlags);
  Var
    i, k: Word;
    Flag: Boolean;

  Begin
  If Not FlagIn(FS, BT^.NrOfKeys + 1) Then
    Exit;
  NetResetMine;
  If BTError <> 0 Then
    Begin
    BT^.ReloadAll := True;
    Exit;
    End;
  For i := 0 to BT^.NrOfKeys Do
    Begin
    If FlagIn(FS, i) Then
      Begin
      If i > 0 Then
        For k := 1 to BTCacheSize Do
          If BT^.Cache[k] <> Nil Then
            If BT^.Cache[k]^.KeyNr = i Then
              Begin
              BT^.Cache[k]^.Used := False;
              BT^.Cache[k]^.Dirty := False;
              End;
      Flag := False;
      If Not GetInfo(i, Flag) Then
        Begin
        BT^.ReloadAll := True;
        Exit;
        End;
      End;
    BT^.Info[i]^.SeqOK := False;
    If i > 0 Then
      If BT^.Info[i]^.NumRec > BT^.MaxPages Then
        BT^.MaxPages := BT^.Info[i]^.NumRec;
    End;
  End;


{ Before reading: look at what the others did.  Leaves this station's flag
  set locked (HaveLock: the whole fileblock is locked already). }
Procedure BTFileObj.NetReadPrefix(HaveLock: Boolean);
  Var
    Valid: Boolean;
    FS: BTFlags;

  Begin
  BTError := 0;
  If Not HaveLock Then
    Begin
    If Not NetLockMine(True) Then
      Begin
      BTError := btErrLockPrevents;
      Exit;
      End;
    End;
  Valid := NetFlagsValid;
  If Valid Then
    Begin
    NetGetFlags(FS);
    If BTError <> 0 Then
      Begin
      If Not HaveLock Then
        NetUnLockMine;
      Exit;
      End;
    End
  Else If Not HaveLock Then
    NetUnLockMine;
  If Not Valid Then
    Begin
    { a station died in the middle of a change, or the file is new }
    If Not HaveLock Then
      Begin
      If Not NetLockPart1 Then
        Begin
        BTError := btErrLockFB;
        Exit;
        End;
      If Not NetLockPart2 Then
        Begin
        NetUnLockPart1;
        BTError := btErrLockFB;
        Exit;
        End;
      Valid := NetFlagsValid;        {another station may have put it right while this one waited for the locks}
      End;
    If Valid Then
      NetGetFlags(FS)
    Else
      Begin
      If FileSize(BT^.DiaFile) > 1 Then
        If Not Repair Then
          Begin
          If Not HaveLock Then
            Begin
            NetUnLockPart2;
            NetUnLockPart1;
            End;
          Exit;
          End;
      FillChar(FS, SizeOf(FS), $FF);
      End;
    NetReact(FS);
    If (BTError = 0) and (Not Valid) Then
      NetPutFlags(FS, True);
    If Not HaveLock Then
      Begin
      NetUnLockPart2;
      NetUnLockPart1;
      If (BTError = 0) and (Not NetLockMine(True)) Then
        BTError := btErrLockPrevents;
      End;
    Exit;
    End;
  If BT^.ReloadAll Then
    Begin
    FillChar(FS, SizeOf(FS), $FF);
    BT^.ReloadAll := False;
    End;
  NetReact(FS);
  If BTError <> 0 Then
    If Not HaveLock Then
      NetUnLockMine;
  End;


{ Before unlocking: write what is still in memory and tell the others }
Procedure BTFileObj.NetBuildAndPut;
  Var
    FS: BTFlags;
    i: Word;
    Complete: Boolean;

  Begin
  BTError := 0;
  If BT^.ReadOnly Then
    Exit;
  FillChar(FS, SizeOf(FS), 0);
  Complete := False;
  If BT^.Save Then
    Begin
    { the log has taken the flag area; every station reloads everything }
    FillChar(FS, SizeOf(FS), $FF);
    Complete := True;
    End
  Else If BT^.Modified Then
    Begin
    FS[(BT^.NrOfKeys + 1) shr 3] := FS[(BT^.NrOfKeys + 1) shr 3] or (1 shl ((BT^.NrOfKeys + 1) and 7));
    For i := 0 to BT^.NrOfKeys Do
      If BT^.Info[i]^.Changed or BT^.Info[i]^.ChgLock Then
        FS[i shr 3] := FS[i shr 3] or (1 shl (i and 7));
    End
  Else
    Begin
    Flush;
    Exit;
    End;
  Flush;
  If BTError <> 0 Then
    Exit;
  NetPutFlags(FS, Complete);
  End;


{ Last part of OpenShared, with the lock on byte 0 }
Procedure BTFileObj.NetFinishOpen;
  Var
    Len: LongInt;
    W: Word;
    Quiet: Boolean;
    FS: BTFlags;

  Begin
  BTError := 0;
  BT^.SetLen := 1 + ((BT^.NrOfKeys + 1) shr 3);
  BT^.DiaLenM3 := LongInt(BT^.SetLen) * (BTMaxStations + 1);
  Len := FileSize(BT^.DiaFile);
  Quiet := False;
  If Len = BT^.DiaLenM3 + 3 Then
    Quiet := NetFlagsValid;
  If Quiet Then
    Exit;
  If Len > 1 Then
    If BT^.ReadOnly Then
      Begin
      BTError := btErrDiaRO;
      Exit;
      End;
  If Not NetLockPart2 Then
    Begin
    BTError := btErrOpenLocked;
    Exit;
    End;
  If Len > 1 Then
    If Not Repair Then
      Begin
      NetUnLockPart2;
      Exit;
      End;
  FillChar(FS, SizeOf(FS), $FF);
  NetPutFlags(FS, True);
  NetUnLockPart2;
  End;


Procedure BTFileObj.OpenShared(Save: Boolean);
  Var
    Existed, Ok: Boolean;
    n: Word;
    Z: Byte;
    Err: Word;

  Begin
  If BT^.Opened Then
    Close;
  BTError := 0;
  Randomize;
  BT^.DiaName := FileBase('DIA', False);
  Existed := FileExist(BT^.DiaName);
  mfAssign(BT^.DiaFile, BT^.DiaName);
  FileMode := fmReadWrite + fmDenyNone;
  If Existed Then
    mfReset(BT^.DiaFile, 1)
  Else
    mfRewrite(BT^.DiaFile, 1);
  BTError := IoResult;
  If BTError <> 0 Then
    Begin
    Inc(BTError, btErrIOBase);
    Exit;
    End;
  BT^.DiaOpen := True;
  If FileSize(BT^.DiaFile) = 0 Then
    Begin
    Z := 0;
    BlockWrite(BT^.DiaFile, Z, 1);
    If IoResult <> 0 Then;
    End;
  BT^.WS := 0;
  For n := 1 to BTMaxStations Do
    If BT^.WS = 0 Then
      If TryLock(NetClaimBase + n, 1, False) Then
        BT^.WS := n;
  If BT^.WS = 0 Then
    Begin
    System.Close(BT^.DiaFile);
    If IoResult <> 0 Then;
    BT^.DiaOpen := False;
    BTError := btErrNoStation;
    Exit;
    End;
  If Not NetLockPart1 Then
    Begin
    System.Close(BT^.DiaFile);
    If IoResult <> 0 Then;
    BT^.DiaOpen := False;
    BTError := btErrOpenLocked;
    Exit;
    End;
  OpenFiles(False, Save, True);
  If BTError <> 0 Then
    Begin
    Err := BTError;
    If BT^.DiaOpen Then
      Begin
      System.Close(BT^.DiaFile);
      If IoResult <> 0 Then;
      BT^.DiaOpen := False;
      End;
    BTError := Err;
    Exit;
    End;
  BT^.Net := True;
  BT^.Locked := False;
  BT^.ReadLocked := False;
  BT^.FlagSetReadLocked := False;
  BT^.ReloadAll := False;
  BT^.Modified := False;
  BT^.Depth := 0;
  BT^.NLocks := 0;
  NetFinishOpen;
  Err := BTError;
  NetUnLockPart1;
  If Err <> 0 Then
    Begin
    BT^.Net := False;
    CloseFiles;
    BTError := Err;
    End
  Else
    BTError := 0;
  End;


Function BTFileObj.IsShared: Boolean;
  Begin
  IsShared := BT^.Opened and BT^.Net;
  End;


Function BTFileObj.GetStation: Word;
  Begin
  GetStation := BT^.WS;
  End;


Function BTFileObj.IsLocked: Boolean;
  Begin
  IsLocked := BT^.Locked;
  End;


Function BTFileObj.IsReadLocked: Boolean;
  Begin
  IsReadLocked := BT^.ReadLocked;
  End;


Procedure BTFileObj.LockFileBlock;
  Var
    i: Word;
    Err: Word;

  Begin
  BTError := 0;
  If Not BT^.Opened Then
    Begin
    BTError := btErrNotOpen;
    Exit;
    End;
  If (Not BT^.Net) or BT^.Locked Then
    Exit;
  If Not BT^.ReadLocked Then
    Begin
    If Not NetLockPart1 Then
      Begin
      BTError := btErrLockFB;
      Exit;
      End;
    If Not NetLockPart2 Then
      Begin
      NetUnLockPart1;
      BTError := btErrLockFB;
      Exit;
      End;
    NetReadPrefix(True);
    If BTError <> 0 Then
      Begin
      Err := BTError;
      NetUnLockPart2;
      NetUnLockPart1;
      BTError := Err;
      Exit;
      End;
    End
  Else
    Begin
    { from a read lock: our own flag set is locked }
    If Not NetLockPart1 Then
      Begin
      BTError := btErrLockFB;
      Exit;
      End;
    NetUnLockMine;
    If Not NetLockPart2 Then
      Begin
      If NetLockMine(True) Then;
      NetUnLockPart1;
      BTError := btErrLockFB;
      Exit;
      End;
    BT^.ReadLocked := False;
    End;
  If BT^.Save Then
    Begin
    DiaReduce;                       {the flag area goes; NetBuildAndPut puts it back}
    If BTError <> 0 Then
      Begin
      Err := BTError;
      NetUnLockPart2;
      NetUnLockPart1;
      BTError := Err;
      Exit;
      End;
    End;
  BT^.Locked := True;
  BT^.Modified := False;
  For i := 0 to BT^.NrOfKeys Do
    BT^.Info[i]^.ChgLock := False;
  End;


Procedure BTFileObj.ReadLockFileBlock;
  Begin
  BTError := 0;
  If Not BT^.Opened Then
    Begin
    BTError := btErrNotOpen;
    Exit;
    End;
  If (Not BT^.Net) or BT^.ReadLocked Then
    Exit;
  If Not BT^.Locked Then
    Begin
    NetReadPrefix(False);
    If BTError = 0 Then
      BT^.ReadLocked := True
    Else If BTError = btErrLockPrevents Then
      BTError := btErrReadLockFB;
    End
  Else
    Begin
    { from a lock: give the changes to the others, keep a read lock }
    NetBuildAndPut;
    If BTError <> 0 Then
      Exit;
    NetUnLockPart2;
    If Not NetLockMine(True) Then
      Begin
      If NetLockPart2 Then;
      BTError := btErrReadLockFB;
      Exit;
      End;
    NetUnLockPart1;
    BT^.Locked := False;
    BT^.ReadLocked := True;
    End;
  End;


Procedure BTFileObj.UnLockFileBlock;
  Begin
  BTError := 0;
  If Not BT^.Opened Then
    Begin
    BTError := btErrNotOpen;
    Exit;
    End;
  If Not BT^.Net Then
    Exit;
  If Not BT^.Locked Then
    Begin
    If BT^.ReadLocked Then
      Begin
      NetUnLockMine;
      BT^.ReadLocked := False;
      End;
    Exit;
    End;
  NetBuildAndPut;
  If BTError <> 0 Then
    Exit;
  NetUnLockPart2;
  NetUnLockPart1;
  If BTError <> 0 Then
    Exit;
  BT^.Locked := False;
  End;


Function BTFileObj.NetEnter(Kind: Char): Boolean;
  Begin
  NetEnter := True;
  If (Not BT^.Opened) or (Not BT^.Net) Then
    Exit;
  If Kind = 'W' Then
    Begin
    If Not BT^.Locked Then
      Begin
      BTError := btErrMustLock;
      NetEnter := False;
      Exit;
      End;
    End;
  Inc(BT^.Depth);
  If (Kind = 'R') and (BT^.Depth = 1) and (Not (BT^.Locked or BT^.ReadLocked)) Then
    Begin
    NetReadPrefix(False);
    If BTError = 0 Then
      BT^.FlagSetReadLocked := True
    Else
      Begin
      Dec(BT^.Depth);
      NetEnter := False;
      End;
    End;
  End;


Procedure BTFileObj.NetLeave;
  Var
    Err: Word;

  Begin
  If (Not BT^.Opened) or (Not BT^.Net) Then
    Exit;
  If BT^.Depth > 0 Then
    Dec(BT^.Depth);
  If (BT^.Depth = 0) and BT^.FlagSetReadLocked Then
    Begin
    Err := BTError;
    BTError := 0;
    NetUnLockMine;
    BT^.FlagSetReadLocked := False;
    If BTError = 0 Then
      BTError := Err;
    End;
  End;


{ Records: a lock on a record is held by one program only.  It does not stop
  others from reading it; they are expected to ask. }
Procedure BTFileObj.LockRec(Ref: LongInt);
  Var
    i: Word;

  Begin
  BTError := 0;
  If Not BT^.Opened Then
    Begin
    BTError := btErrNotOpen;
    Exit;
    End;
  If Not BT^.Net Then
    Exit;
  If RecIsLocked(Ref) Then
    Exit;
  If BT^.NLocks >= 64 Then
    Begin
    BTError := btErrLockMem;
    Exit;
    End;
  If Not TryLock(NetRecBase + Ref, 1, False) Then
    Begin
    BTError := btErrLockRec;
    Exit;
    End;
  Inc(BT^.NLocks);
  BT^.LockRefs[BT^.NLocks] := Ref;
  End;


Function BTFileObj.RecIsLocked(Ref: LongInt): Boolean;
  Var
    i: Word;

  Begin
  RecIsLocked := False;
  For i := 1 to BT^.NLocks Do
    If BT^.LockRefs[i] = Ref Then
      RecIsLocked := True;
  End;


Procedure BTFileObj.UnLockRec(Ref: LongInt);
  Var
    i: Word;

  Begin
  BTError := 0;
  If Not BT^.Opened Then
    Exit;
  If Not RecIsLocked(Ref) Then
    Exit;
  For i := 1 to BT^.NLocks Do
    If BT^.LockRefs[i] = Ref Then
      Begin
      BT^.LockRefs[i] := BT^.LockRefs[BT^.NLocks];
      Dec(BT^.NLocks);
      Break;
      End;
  If UnLockFile(BT^.DiaFile, NetRecBase + Ref, 1) <> 0 Then
    BTError := btErrUnlockRec;
  End;


Procedure BTFileObj.UnLockAllRecs;
  Begin
  BTError := 0;
  If Not BT^.Opened Then
    Exit;
  While (BT^.NLocks > 0) and (BTError = 0) Do
    UnLockRec(BT^.LockRefs[1]);
  End;


Procedure BTFileObj.GetRecLocked(Ref: LongInt; Var Rec);
  Begin
  GetRecIn(Ref, Rec);
  End;


Procedure BTFileObj.PutRecLocked(Ref: LongInt; Var Rec);
  Begin
  BTError := 0;
  If BT^.Opened and BT^.Net and (Not BT^.Locked) and (Not RecIsLocked(Ref)) Then
    BTError := btErrMustLock
  Else
    PutRecIn(Ref, Rec);
  End;


{ True if another station has changed key KN since this one looked }
Function BTFileObj.OtherStationChangedKey(KN: Word): Boolean;
  Var
    FS: BTFlags;
    Mine: Boolean;

  Begin
  BTError := 0;
  OtherStationChangedKey := False;
  If (Not BT^.Opened) or (Not BT^.Net) Then
    Exit;
  Mine := BT^.Locked or BT^.ReadLocked or BT^.FlagSetReadLocked;
  If Not Mine Then
    If Not NetLockMine(True) Then
      Begin
      BTError := btErrLockPrevents;
      Exit;
      End;
  If NetFlagsValid Then
    Begin
    NetGetFlags(FS);
    If BTError = 0 Then
      OtherStationChangedKey := FlagIn(FS, KN) and FlagIn(FS, BT^.NrOfKeys + 1);
    End;
  If Not Mine Then
    NetUnLockMine;
  End;


End.
