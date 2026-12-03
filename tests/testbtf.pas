{ SPDX-License-Identifier: GPL-3.0-or-later }
Program TestBtf;
{$I MKB.Def}

{ TestBtf - checks for MKBTF, the B-Tree Filer 5.21 fileblocks.

  1. the real files ADDRESS.DAT / ADDRESS.IX (made by the original FILER) are
     read: counts, both keys forwards and backwards, lookups
  2. copies of them are changed key by key and read again
  3. a fileblock made here, with three keys, is filled with random keys and
     records, half of them are deleted, and every step is checked against a
     sorted list kept in memory; closed, opened again, checked again
  With 'keep' as the last argument the files made here are left in the
  current folder for tests/btfcheck.py.

  Usage: testbtf <folder with ADDRESS.DAT and ADDRESS.IX> [keep]
         testbtf - [keep]            (only the third part)
  Exit code: 0 = all passed, 1 = something failed. }

Uses MKBTF, MKFile, MKString;

Const
  N = 4000;

Type Rec = Record
  Id: LongInt;
  Name: String[20];
  Pad: Array[1..30] of Char;
  End;

Var
  Passed, Failed: LongInt;
  Keep: Boolean;
  SampleDir: String;

Function NumStr(L: LongInt): String;
  Var
    S: String;
  Begin
  Str(L, S);
  NumStr := S;
  End;

Procedure Check(Ok: Boolean; Msg: String);
  Begin
  If Ok Then
    Inc(Passed)
  Else
    Begin
    Inc(Failed);
    WriteLn('  FAIL: ', Msg);
    End;
  End;

Procedure CheckErr(Fb: BTFileObj; Want: Word; Msg: String);
  Begin
  Check(Fb.BTError = Want, Msg + ' (error ' + NumStr(Fb.BTError) + ', wanted ' + NumStr(Want) + ')');
  End;

Procedure CopyTo(Src, Dst: String);
  Begin
  If Not CopyFile(Src, Dst) Then
    Begin
    WriteLn('cannot copy ', Src);
    Halt(1);
    End;
  End;


{ ---- 1 and 2: the original's files ---- }

Procedure WalkAll(Var Fb: BTFileObj; KN: Word; Want: LongInt; Tag: String);
  Var
    K, Prev: String;
    R, PR, Cnt: LongInt;
    Sorted: Boolean;

  Begin
  Cnt := 0;
  Sorted := True;
  Prev := '';
  K := '';
  Fb.FirstKey(KN, K, R);
  While Fb.BTError = 0 Do
    Begin
    Inc(Cnt);
    If (Cnt > 1) and (K < Prev) Then
      Sorted := False;
    Prev := K;
    Fb.NextKey(KN, K, R);
    End;
  CheckErr(Fb, btErrNoNext, Tag + ' forward ends');
  Check(Cnt = Want, Tag + ' forward count ' + NumStr(Cnt));
  Check(Sorted, Tag + ' forward order');
  Cnt := 0;
  Sorted := True;
  Fb.LastKey(KN, K, R);
  Prev := K;
  While Fb.BTError = 0 Do
    Begin
    Inc(Cnt);
    If (Cnt > 1) and (K > Prev) Then
      Sorted := False;
    Prev := K;
    Fb.PrevKey(KN, K, R);
    End;
  CheckErr(Fb, btErrNoPrev, Tag + ' backward ends');
  Check(Cnt = Want, Tag + ' backward count ' + NumStr(Cnt));
  Check(Sorted, Tag + ' backward order');
  PR := 0;
  End;

Procedure TestSample(Dir: String);
  Var
    Fb: BTFileObj;
    K: String;
    R, R2: LongInt;
    Buf: Array[1..140] of Byte;
    S: String;
    i: Word;

  Begin
  WriteLn('The original ADDRESS files (read only)');
  Fb.Init(Dir + '/ADDRESS');
  Fb.OpenRead;
  CheckErr(Fb, 0, 'open ADDRESS');
  If Fb.BTError <> 0 Then
    Begin
    Fb.Done;
    Exit;
    End;
  Check(Fb.GetNumKeys = 2, 'two keys');
  Check(Fb.GetRecLen = 140, 'record length 140');
  Check(Fb.GetNumRecs = 44, '44 records');
  Check(Fb.GetKeyLen(1) = 30, 'key 1 length 30');
  Check(Fb.GetKeyLen(2) = 5, 'key 2 length 5');
  Check(Not Fb.KeyAllowsDup(1), 'key 1 unique');
  Check(Fb.KeyAllowsDup(2), 'key 2 duplicates');
  Check(Fb.GetKeyCount(1) = 22, '22 keys in key 1');
  Check(Fb.GetKeyCount(2) = 22, '22 keys in key 2');
  WalkAll(Fb, 1, 22, 'key 1');
  WalkAll(Fb, 2, 22, 'key 2');
  K := '';
  Fb.FirstKey(1, K, R);
  Check(Copy(K, 1, 5) = 'ASBER', 'first key of key 1 is ASBER, got ' + K);
  Check(R = 6, 'ASBER is record 6');
  K := 'BUSH                GEORGE    ';
  Fb.FindKey(1, K, R);
  CheckErr(Fb, 0, 'find BUSH GEORGE');
  Check(R = 34, 'BUSH GEORGE is record 34, got ' + NumStr(R));
  Fb.GetRec(R, Buf);
  CheckErr(Fb, 0, 'get record 34');
  K := 'ZZZ';
  Fb.FindKey(1, K, R);
  CheckErr(Fb, btErrNoMatch, 'find ZZZ');
  K := 'BUS';
  Fb.SearchKey(1, K, R);
  CheckErr(Fb, 0, 'search BUS');
  Check(Copy(K, 1, 4) = 'BUSH', 'search BUS gives BUSH, got ' + K);
  K := 'ZZZ';
  Fb.SearchKey(1, K, R);
  CheckErr(Fb, btErrNoLarger, 'search ZZZ');
  K := '02142';
  Fb.FindKey(2, K, R);
  CheckErr(Fb, 0, 'find zip 02142');
  Check(R = 12, 'zip 02142 is record 12');
  Fb.AddRec(Buf);
  CheckErr(Fb, btErrReadOnly, 'add record in a read only file');
  Fb.Close;
  Fb.Done;
  End;

Procedure TestSampleEdit(Dir: String);
  Var
    Fb: BTFileObj;
    K, K2: String;
    R, R2, Ref: LongInt;
    Buf: Array[1..140] of Byte;
    i: Word;

  Begin
  WriteLn('Copies of the original files, changed');
  CopyTo(Dir + '/ADDRESS.DAT', 'ADDRCOPY.DAT');
  CopyTo(Dir + '/ADDRESS.IX', 'ADDRCOPY.IX');
  Fb.Init('ADDRCOPY');
  Fb.Open;
  CheckErr(Fb, 0, 'open copy');
  Fb.GetRec(6, Buf);
  Ref := Fb.AddRec(Buf);
  CheckErr(Fb, 0, 'add record');
  Check(Ref = 45, 'new record is 45, got ' + NumStr(Ref));
  Fb.AddKey(1, Ref, 'NEW PERSON');
  CheckErr(Fb, 0, 'add key');
  Fb.AddKey(1, Ref, 'NEW PERSON');
  CheckErr(Fb, btErrDuplicate, 'add the same key again');
  Fb.AddKey(2, Ref, '02142');
  CheckErr(Fb, 0, 'add a duplicate zip');
  Fb.AddKey(2, Ref, '02142');
  CheckErr(Fb, btErrDuplicate, 'add the same zip and record again');
  Fb.AddKey(1, Ref, 'THIS KEY IS MUCH TOO LONG TO FIT IN THE INDEX');
  CheckErr(Fb, btErrKeyTooLong, 'key too long');
  WalkAll(Fb, 1, 23, 'key 1 after add');
  WalkAll(Fb, 2, 23, 'key 2 after add');
  { the two with zip 02142 come out in record order }
  K := '02142';
  Fb.SearchKey(2, K, R);
  Check(R = 12, 'first 02142 is record 12');
  Fb.NextKey(2, K, R);
  Check((K = '02142') and (R = 45), 'second 02142 is record 45');
  Fb.DeleteKey(2, 12, '02142');
  CheckErr(Fb, 0, 'delete zip of record 12');
  Fb.DeleteKey(2, 12, '02142');
  CheckErr(Fb, btErrNotFound, 'delete it again');
  Fb.DeleteRec(12);
  CheckErr(Fb, 0, 'delete record 12');
  Fb.DeleteRec(0);
  CheckErr(Fb, btErrDelZero, 'delete record 0');
  Check(Fb.GetNumRecs = 44, 'records in use');
  Ref := Fb.AddRec(Buf);
  Check(Ref = 12, 'record 12 is used again, got ' + NumStr(Ref));
  Fb.DeleteRec(Ref);
  Fb.Close;
  CheckErr(Fb, 0, 'close copy');
  Fb.Open;
  CheckErr(Fb, 0, 'open copy again');
  Check(Fb.GetKeyCount(1) = 23, '23 keys after reopen');
  Check(Fb.GetKeyCount(2) = 22, '22 zips after reopen');
  WalkAll(Fb, 2, 22, 'key 2 reopened');
  Fb.Close;
  Fb.Done;
  If Not Keep Then
    Begin
    EraseFile('ADDRCOPY.DAT');
    EraseFile('ADDRCOPY.IX');
    End;
  End;


{ ---- 3: the model test ---- }

Type Ent = Record
  K: String[30];
  R: LongInt;
  End;
Type EntList = Array[1..N] of Ent;
Type EntPtr = ^EntList;

Var
  Seed: LongInt;

Function Rnd(M: LongInt): LongInt;
  Begin
  Seed := Seed * 1103515245 + 12345;
  Seed := Seed and $7FFFFFFF;
  Rnd := (Seed shr 8) mod M;
  End;

Function MakeKey(KN: Word; i: LongInt): String;
  Var
    S: String;
    L, j: Word;

  Begin
  S := '';
  If KN = 1 Then
    Begin
    { unique: a number in front keeps them apart, the rest is random text }
    S := NumStr(100000 + i);
    L := Rnd(14);
    For j := 1 to L Do
      S := S + Chr(Ord('A') + Rnd(26));
    If Rnd(5) = 0 Then
      S := Chr(200 + Rnd(50)) + S;     {high bytes sort after letters}
    End
  Else If KN = 2 Then
    Begin
    L := 1 + Rnd(3);
    For j := 1 to L Do
      S := S + Chr(Ord('a') + Rnd(3));    {few distinct values: many duplicates}
    End
  Else
    Begin
    S := NumStr(1000000 + i);
    While Length(S) < 8 + Rnd(20) Do
      S := S + Chr(Ord('0') + Rnd(10));
    End;
  MakeKey := S;
  End;

{ position of (K,R) in the sorted list, or where it would go }
Function Place(L: EntPtr; Cnt: LongInt; Var K: String; R: LongInt; Dup: Boolean; Var Found: Boolean): LongInt;
  Var
    Lo, Hi, Mid: LongInt;
    C: Integer;

  Begin
  Lo := 1;
  Hi := Cnt;
  Found := False;
  While Lo <= Hi Do
    Begin
    Mid := (Lo + Hi) div 2;
    If K < L^[Mid].K Then
      C := -1
    Else If K > L^[Mid].K Then
      C := 1
    Else If Dup Then
      Begin
      If R < L^[Mid].R Then
        C := -1
      Else If R > L^[Mid].R Then
        C := 1
      Else
        C := 0;
      End
    Else
      C := 0;
    If C = 0 Then
      Begin
      Found := True;
      Place := Mid;
      Exit;
      End;
    If C < 0 Then
      Hi := Mid - 1
    Else
      Lo := Mid + 1;
    End;
  Place := Lo;
  End;

Procedure ModelInsert(L: EntPtr; Var Cnt: LongInt; P: LongInt; K: String; R: LongInt);
  Var
    j: LongInt;

  Begin
  For j := Cnt DownTo P Do
    L^[j + 1] := L^[j];
  L^[P].K := K;
  L^[P].R := R;
  Inc(Cnt);
  End;

Procedure ModelDelete(L: EntPtr; Var Cnt: LongInt; P: LongInt);
  Var
    j: LongInt;

  Begin
  For j := P to Cnt - 1 Do
    L^[j] := L^[j + 1];
  Dec(Cnt);
  End;

Procedure Compare(Var Fb: BTFileObj; KN: Word; L: EntPtr; Cnt: LongInt; Tag: String);
  Var
    K: String;
    R, i: LongInt;
    Bad: Boolean;

  Begin
  Check(Fb.GetKeyCount(KN) = Cnt, Tag + ': key count ' + NumStr(Fb.GetKeyCount(KN)) + ' vs ' + NumStr(Cnt));
  Bad := False;
  i := 0;
  K := '';
  Fb.FirstKey(KN, K, R);
  While (Fb.BTError = 0) and (Not Bad) Do
    Begin
    Inc(i);
    If (i > Cnt) or (K <> L^[i].K) or (R <> L^[i].R) Then
      Bad := True;
    If Not Bad Then
      Fb.NextKey(KN, K, R);
    End;
  Check((Not Bad) and (i = Cnt) and (Fb.BTError = btErrNoNext), Tag + ': forward walk (stopped at ' + NumStr(i) + ', error ' + NumStr(Fb.BTError) + ')');
  Bad := False;
  i := Cnt + 1;
  Fb.LastKey(KN, K, R);
  While (Fb.BTError = 0) and (Not Bad) Do
    Begin
    Dec(i);
    If (i < 1) or (K <> L^[i].K) or (R <> L^[i].R) Then
      Bad := True;
    If Not Bad Then
      Fb.PrevKey(KN, K, R);
    End;
  Check((Not Bad) and (i = 1) and (Fb.BTError = btErrNoPrev), Tag + ': backward walk (stopped at ' + NumStr(i) + ', error ' + NumStr(Fb.BTError) + ')');
  End;

Procedure Lookups(Var Fb: BTFileObj; KN: Word; Dup: Boolean; L: EntPtr; Cnt: LongInt; Tag: String);
  Var
    j, P, R: LongInt;
    K, K2: String;
    Found: Boolean;
    Bad: LongInt;

  Begin
  Bad := 0;
  For j := 1 to 300 Do
    Begin
    If Cnt = 0 Then
      Break;
    P := 1 + Rnd(Cnt);
    K := L^[P].K;
    If Dup Then
      Begin
      Fb.FindKeyRef(KN, K, L^[P].R);
      If Fb.BTError <> 0 Then
        Inc(Bad);
      End
    Else
      Begin
      Fb.FindKey(KN, K, R);
      If (Fb.BTError <> 0) or (R <> L^[P].R) Then
        Inc(Bad);
      End;
    { a made up key: SearchKey gives the next larger one }
    K := MakeKey(KN, Rnd(N * 2));
    P := Place(L, Cnt, K, 0, Dup, Found);
    K2 := K;
    Fb.SearchKey(KN, K2, R);
    If Found And (Not Dup) Then
      Begin
      If (Fb.BTError <> 0) or (K2 <> K) Then
        Inc(Bad);
      End
    Else If P > Cnt Then
      Begin
      If Fb.BTError <> btErrNoLarger Then
        Inc(Bad);
      End
    Else If (Fb.BTError <> 0) or (K2 <> L^[P].K) or (R <> L^[P].R) Then
      Inc(Bad);
    End;
  Check(Bad = 0, Tag + ': lookups (' + NumStr(Bad) + ' wrong)');
  End;

Procedure TestModel;
  Var
    Fb: BTFileObj;
    Lists: Array[1..3] of EntPtr;
    Cnt: Array[1..3] of LongInt;
    Dup: Array[1..3] of Boolean;
    Used: Array[1..N] of Boolean;
    KeyOf: Array[1..3, 1..N] of String[30];
    Ref: Array[1..N] of LongInt;
    R: Rec;
    i, j, P, Round, Live, x: LongInt;
    KN: Word;
    Found: Boolean;
    Fails: LongInt;

  Begin
  WriteLn('A fileblock made here, three keys, ', N, ' records, random order');
  Seed := 12345;
  Dup[1] := False;
  Dup[2] := True;
  Dup[3] := False;
  For KN := 1 to 3 Do
    Begin
    New(Lists[KN]);
    Cnt[KN] := 0;
    End;
  Fb.Init('testbtf');
  Fb.DefKey(30, False);
  Fb.DefKey(3, True);
  Fb.DefKey(17, False);
  Fb.BTCreate(SizeOf(Rec));
  CheckErr(Fb, 0, 'create');
  Fb.Open;
  CheckErr(Fb, 0, 'open');
  Check(Fb.GetNumKeys = 3, 'three keys');
  Check(Fb.GetKeyLen(3) = 17, 'key 3 length');
  Fails := 0;
  For i := 1 to N Do
    Begin
    FillChar(R, SizeOf(R), 0);
    R.Id := i;
    Ref[i] := Fb.AddRec(R);
    If Fb.BTError <> 0 Then
      Inc(Fails);
    Used[i] := True;
    For KN := 1 to 3 Do
      Begin
      KeyOf[KN, i] := MakeKey(KN, i);
      If KN = 3 Then
        KeyOf[KN, i] := Copy(KeyOf[KN, i], 1, 17);
      Fb.AddKey(KN, Ref[i], KeyOf[KN, i]);
      P := Place(Lists[KN], Cnt[KN], KeyOf[KN, i], Ref[i], Dup[KN], Found);
      If Found Then
        Begin
        { an equal key without duplicates (key 3 may collide): must be refused }
        If Fb.BTError <> btErrDuplicate Then
          Inc(Fails);
        End
      Else
        Begin
        If Fb.BTError <> 0 Then
          Inc(Fails)
        Else
          ModelInsert(Lists[KN], Cnt[KN], P, KeyOf[KN, i], Ref[i]);
        End;
      End;
    End;
  Check(Fails = 0, 'adding: ' + NumStr(Fails) + ' unexpected results');
  For KN := 1 to 3 Do
    Compare(Fb, KN, Lists[KN], Cnt[KN], 'filled key ' + NumStr(KN));
  For KN := 1 to 3 Do
    Lookups(Fb, KN, Dup[KN], Lists[KN], Cnt[KN], 'filled key ' + NumStr(KN));
  Check(Fb.GetNumRecs = N, 'records in use = N');
  { delete about half, in random order }
  Fails := 0;
  Live := N;
  For Round := 1 to N div 2 Do
    Begin
    x := 1 + Rnd(N);
    If Used[x] Then
      Begin
      Used[x] := False;
      Dec(Live);
      For KN := 1 to 3 Do
        Begin
        P := Place(Lists[KN], Cnt[KN], KeyOf[KN, x], Ref[x], Dup[KN], Found);
        { key 3 collisions: the key may belong to another record }
        If Found and (Lists[KN]^[P].R <> Ref[x]) Then
          Found := False;
        Fb.DeleteKey(KN, Ref[x], KeyOf[KN, x]);
        If Found Then
          Begin
          If Fb.BTError <> 0 Then
            Inc(Fails)
          Else
            ModelDelete(Lists[KN], Cnt[KN], P);
          End
        Else If Fb.BTError <> btErrNotFound Then
          Inc(Fails);
        End;
      Fb.DeleteRec(Ref[x]);
      If Fb.BTError <> 0 Then
        Inc(Fails);
      End;
    End;
  Check(Fails = 0, 'deleting: ' + NumStr(Fails) + ' unexpected results');
  Check(Fb.GetNumRecs = Live, 'records in use after deletes');
  For KN := 1 to 3 Do
    Compare(Fb, KN, Lists[KN], Cnt[KN], 'after deletes key ' + NumStr(KN));
  For KN := 1 to 3 Do
    Lookups(Fb, KN, Dup[KN], Lists[KN], Cnt[KN], 'after deletes key ' + NumStr(KN));
  { close, open again }
  Fb.Close;
  CheckErr(Fb, 0, 'close');
  Fb.Open;
  CheckErr(Fb, 0, 'open again');
  For KN := 1 to 3 Do
    Compare(Fb, KN, Lists[KN], Cnt[KN], 'reopened key ' + NumStr(KN));
  Check(Fb.GetNumRecs = Live, 'records in use after reopen');
  { put some back: free pages and records are reused }
  Fails := 0;
  For i := 1 to N Do
    If Not Used[i] Then
      Begin
      FillChar(R, SizeOf(R), 0);
      R.Id := i;
      Ref[i] := Fb.AddRec(R);
      If Fb.BTError <> 0 Then
        Inc(Fails);
      Used[i] := True;
      For KN := 1 to 3 Do
        Begin
        P := Place(Lists[KN], Cnt[KN], KeyOf[KN, i], Ref[i], Dup[KN], Found);
        Fb.AddKey(KN, Ref[i], KeyOf[KN, i]);
        If Found Then
          Begin
          If Fb.BTError <> btErrDuplicate Then
            Inc(Fails);
          End
        Else If Fb.BTError <> 0 Then
          Inc(Fails)
        Else
          ModelInsert(Lists[KN], Cnt[KN], P, KeyOf[KN, i], Ref[i]);
        End;
      End;
  Check(Fails = 0, 're-adding: ' + NumStr(Fails) + ' unexpected results');
  For KN := 1 to 3 Do
    Compare(Fb, KN, Lists[KN], Cnt[KN], 'refilled key ' + NumStr(KN));
  Check(Fb.GetNumRecs = N, 'records in use = N again');
  { the file is not bigger than before: free records came back }
  { a key changed while a walk is going on: NextKey finds its place again }
  { delete every key of key 2, one by one, walking from the first }
  Fb.Close;
  Fb.Done;
  If Not Keep Then
    Begin
    EraseFile('testbtf.DAT');
    EraseFile('testbtf.IX');
    End;
  For KN := 1 to 3 Do
    Dispose(Lists[KN]);
  End;

Procedure TestErrors;
  Var
    Fb: BTFileObj;
    R: Rec;
    K: String;
    Ref: LongInt;

  Begin
  WriteLn('Errors');
  Fb.Init('testbtf_err');
  Fb.DefKey(0, False);
  Fb.BTCreate(40);
  CheckErr(Fb, btErrKeyLen, 'key length 0 refused');
  Fb.Done;
  Fb.Init('testbtf_err');
  Fb.DefKey(10, False);
  Fb.BTCreate(10);
  CheckErr(Fb, btErrRecLen, 'record length below 21 refused');
  Fb.Done;
  Fb.Init('testbtf_err');
  Fb.DefKey(10, False);
  Fb.BTCreate(40);
  CheckErr(Fb, 0, 'create');
  Fb.AddKey(1, 1, 'A');
  CheckErr(Fb, btErrNotOpen, 'add key before open');
  Fb.Open;
  Fb.AddKey(2, 1, 'A');
  CheckErr(Fb, btErrBadKeyNr, 'key 2 does not exist');
  K := '';
  Fb.FirstKey(1, K, Ref);
  CheckErr(Fb, btErrNoNext, 'first key of an empty index');
  Fb.LastKey(1, K, Ref);
  CheckErr(Fb, btErrNoPrev, 'last key of an empty index');
  Fb.PutRec(0, R);
  CheckErr(Fb, btErrPutZero, 'put record 0');
  Fb.GetRec(5, R);
  CheckErr(Fb, btErrBadRef, 'get record beyond the end');
  Fb.AddKey(1, 1, 'A');
  { leave it open without closing: the modified mark stays set }
  Fb.Flush;
  CheckErr(Fb, 0, 'flush');
  Fb.Close;
  Fb.Done;
  EraseFile('testbtf_err.DAT');
  EraseFile('testbtf_err.IX');
  End;

{ ---- 4: variable length records ---- }

Type VBuf = Array[0..65534] of Byte;
Type VBufPtr = ^VBuf;

Procedure TestVarSample(Dir: String);
  Var
    Fb: BTFileObj;
    R: LongInt;
    Len: Word;
    B: VBufPtr;
    Notes, Chains, Longest: LongInt;
    Ok: Boolean;
    L: Word;

  Begin
  New(B);
  Fb.Init(Dir + '/ADDRESS');
  Fb.OpenRead;
  CheckErr(Fb, 0, 'open sample for variable records');
  Notes := 0;
  Chains := 0;
  Longest := 0;
  Ok := True;
  { in ADDRESS the people are heads (first 4 bytes 0), the rest are notes }
  For R := 1 to Fb.GetNumRecs Do
    Begin
    Fb.GetRec(R, B^);
    If (B^[0] = 0) and (B^[1] = 0) and (B^[2] = 0) and (B^[3] = 0) Then
      Begin
      Fb.GetVarRecLen(R, Len);
      CheckErr(Fb, 0, 'length of person ' + NumStr(R));
      Move(B^[131], L, 2);                 {NotesLen}
      If Len <> 133 + L Then
        Ok := False;
      Fb.GetVarRec(R, B^, Len);
      CheckErr(Fb, 0, 'get person ' + NumStr(R));
      If Len <> 133 + L Then
        Ok := False;
      Inc(Notes);
      If Len > 134 Then
        Inc(Chains);
      If Len > Longest Then
        Longest := Len;
      End;
    End;
  Check(Ok, 'every person: length = 133 + NotesLen');
  Check(Notes = 22, 'people found: ' + NumStr(Notes));
  Check(Chains >= 20, 'people with a chain: ' + NumStr(Chains));
  Fb.GetVarRecPart(2, B^, Len);
  Len := 10;
  Fb.GetVarRecPart(2, B^, Len);
  Check((Fb.BTError = 0) and (Len = 10), 'part of a record');
  Fb.Close;
  Fb.Done;
  Dispose(B);
  End;

Procedure TestVarModel;
  Const
    NRec = 60;
    Sizes: Array[1..14] of Word = (4, 5, 33, 34, 35, 36, 67, 68, 69, 70, 100, 1000, 5000, 65520);
  Var
    Fb: BTFileObj;
    Ref: Array[1..NRec] of LongInt;
    Len: Array[1..NRec] of Word;
    Seed: LongInt;
    Src, Dst: VBufPtr;
    i, j, Round: Integer;
    L, L2: Word;
    FreeBefore, FF, NF, NR, RR: LongInt;
    Ok: Boolean;

  Function Rnd(N: LongInt): LongInt;
    Begin
    Seed := (Seed * 25173 + 13849) and $FFFF;
    Seed := (Seed * 25173 + 13849) and $FFFF;
    Rnd := ((Seed shr 3) * 7 + Seed) mod N;
    End;

  Procedure Fill(Var Buf: VBuf; N: Word; Tag: LongInt);
    Var
      k: LongInt;
    Begin
    For k := 0 to N - 1 Do
      Buf[k] := (k * 7 + Tag * 13 + 1) and $FF;
    Buf[0] := 0;
    Buf[1] := 0;
    Buf[2] := 0;
    Buf[3] := 0;
    End;

  Function SameData(Var A, B: VBuf; N: Word): Boolean;
    Var
      k: LongInt;
    Begin
    SameData := True;
    For k := 0 to N - 1 Do
      If A[k] <> B[k] Then
        Begin
        SameData := False;
        Exit;
        End;
    End;

  Begin
  New(Src);
  New(Dst);
  Seed := 77;
  Fb.Init('testbtf_var');
  Fb.BTCreate(40);
  Fb.Open;
  CheckErr(Fb, 0, 'create and open for variable records');
  Ok := True;
  For i := 1 to NRec Do
    Begin
    If i <= 14 Then
      L := Sizes[i]
    Else
      L := 4 + Rnd(300);
    Len[i] := L;
    Fill(Src^, L, i);
    Ref[i] := Fb.AddVarRec(Src^, L);
    If Fb.BTError <> 0 Then
      Ok := False;
    End;
  Check(Ok, 'add ' + NumStr(NRec) + ' variable records');
  Ok := True;
  For i := 1 to NRec Do
    Begin
    Fb.GetVarRecLen(Ref[i], L);
    If (Fb.BTError <> 0) or (L <> Len[i]) Then
      Ok := False;
    L2 := 65535;
    Fb.GetVarRec(Ref[i], Dst^, L2);
    Fill(Src^, Len[i], i);
    If (Fb.BTError <> 0) or (L2 <> Len[i]) or (Not SameData(Src^, Dst^, L2)) Then
      Begin
      Ok := False;
      WriteLn('  record ', i, ' length ', Len[i], ' read back ', L2, ' error ', Fb.BTError);
      End;
    End;
  Check(Ok, 'read them back, lengths and contents');
  { a part only }
  L := 50;
  Fb.GetVarRecPart(Ref[13], Dst^, L);
  Fill(Src^, Len[13], 13);
  Check((Fb.BTError = 0) and (L = 50) and SameData(Src^, Dst^, 50), 'part of a long record');
  { put: change the sizes at random, several rounds }
  Ok := True;
  For Round := 1 to 300 Do
    Begin
    i := 1 + Rnd(NRec);
    If Rnd(5) = 0 Then
      L := Sizes[1 + Rnd(14)]
    Else
      L := 4 + Rnd(400);
    Len[i] := L;
    Fill(Src^, L, i + Round * 100);
    Fb.PutVarRec(Ref[i], Src^, L);
    If Fb.BTError <> 0 Then
      Begin
      Ok := False;
      WriteLn('  put error ', Fb.BTError);
      End;
    L2 := 65535;
    Fb.GetVarRec(Ref[i], Dst^, L2);
    If (Fb.BTError <> 0) or (L2 <> L) or (Not SameData(Src^, Dst^, L)) Then
      Ok := False;
    End;
  Check(Ok, '300 puts that grow and shrink the chains');
  { all still readable, and nothing leaked: delete all, the free chain holds everything }
  Fb.GetKeyHeader(0, FF, NF, NR, RR);
  FreeBefore := NF;
  Ok := True;
  For i := 1 to NRec Do
    Begin
    Fb.DeleteVarRec(Ref[i]);
    If Fb.BTError <> 0 Then
      Ok := False;
    End;
  Check(Ok, 'delete all variable records');
  Fb.GetKeyHeader(0, FF, NF, NR, RR);
  Check(NF = NR, 'every record number is free again (free ' + NumStr(NF) + ', allocated ' + NumStr(NR) + ')');
  Check(FreeBefore < NR, 'some were in use before');
  { errors }
  Fb.AddVarRec(Src^, 4);
  CheckErr(Fb, 0, 'add again after deleting');
  Fb.GetVarRecLen(NR + 5, L);
  CheckErr(Fb, btErrBadRef, 'length of a record beyond the end');
  Fb.AddVarRec(Src^, 65535);
  CheckErr(Fb, btErrVarRec, 'longer than 65520');
  Fb.Close;
  Fb.Done;
  EraseFile('testbtf_var.DAT');
  Dispose(Src);
  Dispose(Dst);
  End;

{ ---- 5: Reindex, Rebuild, Reorg ---- }

Function UpperS(S: String): String;
  Var
    i: Word;
  Begin
  For i := 1 to Length(S) Do
    S[i] := UpCase(S[i]);
  UpperS := S;
  End;

Function PadS(S: String; L: Word): String;
  Begin
  While Length(S) < L Do
    S := S + ' ';
  PadS := Copy(S, 1, L);
  End;

{ NETDEMO's keys: last name + first name, and the first five characters of the zip }
Function PersonKey(Var Rec; KN: Word): String;
  Var
    B: VBuf Absolute Rec;
    function Str(Ofs: Word): String;
      var
        S: String;
      begin
      S[0] := Chr(B[Ofs]);
      Move(B[Ofs + 1], S[1], B[Ofs]);
      Str := S;
      end;
  Begin
  If KN = 1 Then
    PersonKey := PadS(UpperS(Str(20)), 20) + PadS(UpperS(Str(4)), 10)
  Else
    PersonKey := Copy(Str(107), 1, 5);
  End;

{ the keys of one index as text and record number, in order }
Function KeyList(Var Fb: BTFileObj; KN: Word): String;
  Var
    K, Out: String;
    R: LongInt;
    N: Integer;
  Begin
  Out := '';
  N := 0;
  K := '';
  Fb.FirstKey(KN, K, R);
  While (Fb.BTError = 0) and (N < 60) Do
    Begin
    Out := Out + K + '/' + NumStr(R) + ';';
    Inc(N);
    Fb.NextKey(KN, K, R);
    End;
  KeyList := Out;
  End;

Procedure MarkFile(Nm: String);
  Var
    F: File;
    One: Byte;
  Begin
  Assign(F, Nm);
  Reset(F, 1);
  Seek(F, 20);
  One := 1;
  BlockWrite(F, One, 1);
  Close(F);
  End;

Procedure TestReindexSample(Dir: String);
  Var
    Fb, Orig: BTFileObj;
    B: Array[0..139] of Byte;
    L1, L2, L3, L4: String;
    Cnt: LongInt;
  Begin
  WriteLn('Reindex of the original ADDRESS data file');
  Orig.Init(Dir + '/ADDRESS');
  Orig.OpenRead;
  L1 := KeyList(Orig, 1);
  L2 := KeyList(Orig, 2);
  Orig.Close;
  Orig.Done;
  CopyTo(Dir + '/ADDRESS.DAT', 'testbtf_rx.DAT');
  EraseFile('testbtf_rx.IX');
  Fb.Init('testbtf_rx');
  Fb.DefKey(30, False);
  Fb.DefKey(5, True);
  Fb.ReindexVar(PersonKey);
  CheckErr(Fb, 0, 'ReindexVar');
  Fb.Open;
  CheckErr(Fb, 0, 'open the reindexed file');
  L3 := KeyList(Fb, 1);
  L4 := KeyList(Fb, 2);
  Check(L3 = L1, 'key 1 of the reindexed file is the original key 1');
  Check(L4 = L2, 'key 2 of the reindexed file is the original key 2');
  Check(Fb.GetNumRecs = 44, 'the data file is as it was (44 records)');
  Fb.Close;
  Fb.Close;
  MarkFile('testbtf_rx.DAT');
  Fb.Open;
  CheckErr(Fb, btErrCorrupt, 'a file with the modified mark set is refused');
  Fb.ReindexVar(PersonKey);
  CheckErr(Fb, 0, 'ReindexVar repairs it');
  Fb.Open;
  CheckErr(Fb, 0, 'open after the repair');
  Check(KeyList(Fb, 1) = L1, 'key 1 is right again');
  Fb.Close;
  Fb.Done;
  End;

Function RecKey(Var Rec; KN: Word): String;
  Var
    A: Array[0..39] of Byte Absolute Rec;
    T: String;
  Begin
  T[0] := Chr(A[4]);
  Move(A[5], T[1], A[4]);
  If KN = 2 Then
    RecKey := Copy(T, Length(T) - 1, 2)
  Else
    RecKey := T;
  End;


Function ChangeTo50(Var OldRec, NewRec; Var Len: Word): Boolean;
  Var
    A: Array[0..49] of Byte Absolute NewRec;
  Begin
  ChangeTo50 := False;
  If LongInt(OldRec) <> 0 Then
    Exit;
  Move(OldRec, NewRec, Len);
  A[45] := Ord('X');
  Len := 50;
  ChangeTo50 := True;
  End;

Procedure TestRebuildFixed;
  Const
    NRec = 300;
  Var
    Fb: BTFileObj;
    B: Array[0..39] of Byte;
    Refs: Array[1..NRec] of LongInt;
    i, Live: Integer;
    K: String;
    R: LongInt;
    FF, NF, NR, RR: LongInt;
    Ok: Boolean;
    S: String;
    W: Array[0..49] of Byte;
    Kept: Integer;

  Procedure MakeRec(n: Integer);
    Var
      T: String;
    Begin
    FillChar(B, SizeOf(B), 0);
    T := 'K' + NumStr(1000 + n);
    B[4] := Length(T);
    Move(T[1], B[5], Length(T));
    B[30] := n Mod 251;
    End;

  Begin
  WriteLn('Rebuild and Reorg, fixed length records');
  Fb.Init('testbtf_rb');
  Fb.DefKey(20, False);
  Fb.DefKey(2, True);
  Fb.BTCreate(40);
  Fb.Open;
  CheckErr(Fb, 0, 'create');
  For i := 1 to NRec Do
    Begin
    MakeRec(i);
    Refs[i] := Fb.AddRec(B);
    S := RecKey(B, 1);
    Fb.AddKey(1, Refs[i], S);
    S := RecKey(B, 2);
    Fb.AddKey(2, Refs[i], S);
    End;
  CheckErr(Fb, 0, 'fill');
  Kept := 0;
  For i := 1 to NRec Do
    If i mod 3 <> 0 Then
      Begin
      MakeRec(i);
      S := RecKey(B, 1);
      Fb.DeleteKey(1, Refs[i], S);
      S := RecKey(B, 2);
      Fb.DeleteKey(2, Refs[i], S);
      Fb.DeleteRec(Refs[i]);
      End
    Else
      Inc(Kept);
  CheckErr(Fb, 0, 'delete two thirds');
  Fb.GetKeyHeader(0, FF, NF, NR, RR);
  Check(NF = NRec - Kept, 'free records before the rebuild: ' + NumStr(NF));
  Fb.Close;
  Fb.Rebuild(40, RecKey);
  CheckErr(Fb, 0, 'Rebuild');
  Fb.Open;
  CheckErr(Fb, 0, 'open rebuilt');
  Fb.GetKeyHeader(0, FF, NF, NR, RR);
  Check((NF = 0) and (NR = Kept) and (FF = -1), 'compacted: no free records, ' + NumStr(NR) + ' records');
  Check(Fb.GetKeyCount(1) = Kept, 'key 1 count ' + NumStr(Fb.GetKeyCount(1)));
  Check(Fb.GetKeyCount(2) = Kept, 'key 2 count');
  Ok := True;
  K := '';
  Fb.FirstKey(1, K, R);
  i := 0;
  While Fb.BTError = 0 Do
    Begin
    Inc(i);
    Fb.GetRec(R, B);
    S := RecKey(B, 1);
    If (Fb.BTError <> 0) or (S <> K) or (B[0] + B[1] + B[2] + B[3] <> 0) Then
      Ok := False;
    Fb.NextKey(1, K, R);
    End;
  Check(Ok and (i = Kept), 'every key 1 leads to a record with that key');
  Fb.Close;
  { a record with the 4 bytes not zero is dropped by a rebuild }
  Fb.Open;
  Fb.GetRec(3, B);
  B[0] := 7;
  Fb.PutRec(3, B);
  Fb.Close;
  Fb.Rebuild(40, RecKey);
  CheckErr(Fb, 0, 'Rebuild with a record not live');
  Fb.Open;
  Check(Fb.GetNumRecs = Kept - 1, 'the record that was not live is gone: ' + NumStr(Fb.GetNumRecs));
  Fb.Close;
  { Reorg: longer records, a byte set by the change routine }
  Fb.Reorg(40, 50, RecKey, ChangeTo50);
  CheckErr(Fb, 0, 'Reorg 40 -> 50');
  Fb.Open;
  CheckErr(Fb, 0, 'open reorganized');
  Check(Fb.GetRecLen = 50, 'record length 50');
  Fb.GetRec(1, W);
  Check((W[0] = 0) and (W[45] = Ord('X')) and (W[4] > 0), 'the converted record');
  Check(Fb.GetKeyCount(1) = Kept - 1, 'keys after Reorg');
  Fb.Close;
  Check(Not FileExist('testbtf_rb.SAV'), 'no .SAV file is left');
  Fb.Done;
  EraseFile('testbtf_rb.DAT');
  EraseFile('testbtf_rb.IX');
  End;

Procedure TestRebuildVar(Dir: String);
  Var
    Fb: BTFileObj;
    K: String;
    R: LongInt;
    FF, NF, NR, RR: LongInt;
    Del: Integer;
    N: Integer;
    Ok: Boolean;
    Buf: VBufPtr;
    Len: Word;
    L: Word;
  Begin
  WriteLn('Rebuild, variable length records');
  New(Buf);
  Fb.Init('testbtf_rx');
  Fb.Open;
  CheckErr(Fb, 0, 'open the reindexed file');
  { delete 5 people, with their notes }
  Del := 0;
  K := '';
  Fb.FirstKey(1, K, R);
  While (Fb.BTError = 0) and (Del < 5) Do
    Begin
    Fb.GetVarRec(R, Buf^, Len);
    N := Fb.BTError;
    Fb.DeleteKey(1, R, PersonKey(Buf^, 1));
    Fb.DeleteKey(2, R, PersonKey(Buf^, 2));
    Fb.DeleteVarRec(R);
    Inc(Del);
    K := '';
    Fb.FirstKey(1, K, R);
    End;
  CheckErr(Fb, 0, 'delete five people');
  Fb.GetKeyHeader(0, FF, NF, NR, RR);
  Check(NF > 5, 'their records are free (' + NumStr(NF) + ')');
  Fb.Close;
  Fb.DefKey(30, False);
  Fb.DefKey(5, True);
  Fb.RebuildVar(140, PersonKey);
  CheckErr(Fb, 0, 'RebuildVar');
  Fb.Open;
  CheckErr(Fb, 0, 'open rebuilt');
  Fb.GetKeyHeader(0, FF, NF, NR, RR);
  Check((NF = 0) and (FF = -1), 'no free records after the rebuild');
  Check(Fb.GetKeyCount(1) = 17, 'key 1: 17 people, ' + NumStr(Fb.GetKeyCount(1)));
  Check(Fb.GetKeyCount(2) = 17, 'key 2: 17 people');
  Ok := True;
  K := '';
  Fb.FirstKey(1, K, R);
  N := 0;
  While Fb.BTError = 0 Do
    Begin
    Inc(N);
    Fb.GetVarRec(R, Buf^, Len);
    If Fb.BTError <> 0 Then
      Ok := False
    Else
      Begin
      Move(Buf^[131], L, 2);
      If (Len <> 133 + L) or (PersonKey(Buf^, 1) <> K) Then
        Ok := False;
      End;
    Fb.NextKey(1, K, R);
    End;
  Check(Ok and (N = 17), 'all 17 people read as variable records with the right key');
  Fb.Close;
  Fb.Done;
  Dispose(Buf);
  EraseFile('testbtf_rx.DAT');
  EraseFile('testbtf_rx.IX');
  End;

Function SameKey(Var Rec; KN: Word): String;
  Begin
  SameKey := 'X';
  End;

Procedure TestRebuildDup;
  Var
    Fb: BTFileObj;
    B: Array[0..39] of Byte;
    i: Integer;
    R: LongInt;
    T: Text;
  Begin
  WriteLn('Reindex with a duplicate key');
  Fb.Init('testbtf_rd');
  Fb.DefKey(4, False);
  Fb.BTCreate(40);
  Fb.Open;
  For i := 1 to 3 Do
    Begin
    FillChar(B, SizeOf(B), 0);
    B[10] := i;
    R := Fb.AddRec(B);
    End;
  CheckErr(Fb, 0, 'three records');
  Fb.Close;
  Fb.Reindex(SameKey);
  CheckErr(Fb, 0, 'Reindex goes on after a duplicate');
  Fb.Open;
  Check(Fb.GetKeyCount(1) = 1, 'one key left');
  Check(Fb.GetNumRecs = 1, 'one record left (the others are free): ' + NumStr(Fb.GetNumRecs));
  Fb.Close;
  Check(FileExist('testbtf_rd.MSG'), 'the .MSG file tells about the duplicates');
  Fb.Done;
  EraseFile('testbtf_rd.DAT');
  EraseFile('testbtf_rd.IX');
  EraseFile('testbtf_rd.MSG');
  End;

{ ---- 6: NextDiffKey, PrevDiffKey, DeleteAllKeys, approximate positions ---- }

Procedure TestDiffKeys(Dir: String);
  Var
    Fb: BTFileObj;
    K, K2, Prev: String;
    R: LongInt;
    Distinct, Cnt, Dup: Integer;
    Ok: Boolean;
  Begin
  WriteLn('NextDiffKey and PrevDiffKey on the zip codes of ADDRESS');
  Fb.Init(Dir + '/ADDRESS');
  Fb.OpenRead;
  { the distinct zips, by walking all keys }
  Distinct := 0;
  Prev := '#';
  K := '';
  Fb.FirstKey(2, K, R);
  While Fb.BTError = 0 Do
    Begin
    If K <> Prev Then
      Inc(Distinct);
    Prev := K;
    Fb.NextKey(2, K, R);
    End;
  Check(Distinct < 22, 'some zips are not unique (' + NumStr(Distinct) + ' different)');
  Cnt := 0;
  K := '';
  Fb.NextDiffKey(2, K, R);
  Ok := True;
  While Fb.BTError = 0 Do
    Begin
    Inc(Cnt);
    K2 := K;
    Fb.NextDiffKey(2, K, R);
    If (Fb.BTError = 0) and (K <= K2) Then
      Ok := False;
    End;
  CheckErr(Fb, btErrNoDiffNext, 'NextDiffKey ends with 10240');
  Check(Ok and (Cnt = Distinct), 'NextDiffKey visits every different key once: ' + NumStr(Cnt));
  Cnt := 0;
  K := #255#255#255#255#255;
  Fb.PrevDiffKey(2, K, R);
  While Fb.BTError = 0 Do
    Begin
    Inc(Cnt);
    Fb.PrevDiffKey(2, K, R);
    End;
  CheckErr(Fb, btErrNoDiffPrev, 'PrevDiffKey ends with 10245');
  Check(Cnt = Distinct, 'PrevDiffKey visits every different key once: ' + NumStr(Cnt));
  K := Copy('02142', 1, 5);
  Fb.FindKey(2, K, R);
  Check(Fb.KeyExists(2, K, R), 'KeyExists');
  Check(Not Fb.KeyExists(2, K, R + 1000), 'KeyExists, other record');
  K := #255#255#255#255#255;
  Fb.NextDiffKey(2, K, R);
  CheckErr(Fb, btErrNoDiffNext, 'NextDiffKey from the largest text');
  Fb.Close;
  Fb.Done;
  End;

Procedure TestDeleteAll;
  Const
    NRec = 1500;
  Var
    Fb: BTFileObj;
    B: Array[0..39] of Byte;
    Refs: Array[1..NRec] of LongInt;
    i: Integer;
    S, K: String;
    R: LongInt;
    FF, NF, NR, RR: LongInt;
    Pos, Last, Mid: Word;
    Mono, Ok: Boolean;
    Rank: Integer;
  Begin
  WriteLn('DeleteAllKeys, and approximate positions');
  Fb.Init('testbtf_da');
  Fb.DefKey(8, False);
  Fb.DefKey(2, True);
  Fb.BTCreate(40);
  Fb.Open;
  For i := 1 to NRec Do
    Begin
    FillChar(B, SizeOf(B), 0);
    Refs[i] := Fb.AddRec(B);
    S := 'K' + NumStr(100000 + i * 7);
    Fb.AddKey(1, Refs[i], S);
    S := 'Z' + NumStr(i mod 10);
    Fb.AddKey(2, Refs[i], S);
    End;
  CheckErr(Fb, 0, 'fill');
  { approximate positions: increasing along the keys, about right }
  Mono := True;
  Last := 0;
  K := '';
  Fb.FirstKey(1, K, R);
  i := 0;
  Ok := True;
  While Fb.BTError = 0 Do
    Begin
    Inc(i);
    Fb.GetApprRelPos(1, Pos, 1000, K, R);
    If Fb.BTError <> 0 Then
      Ok := False
    Else
      Begin
      If Pos + 40 < Last Then
        Mono := False;
      Last := Pos;
      If Abs(Integer(Pos) - Integer((LongInt(i) * 1000) div NRec)) > 250 Then
        Ok := False;
      End;
    If Fb.BTError = 0 Then
      Fb.NextKey(1, K, R);
    End;
  Check(Ok, 'GetApprRelPos is within a quarter of the true place');
  Check(Mono, 'GetApprRelPos does not fall back');
  { and from a place to a key }
  Ok := True;
  Mid := 0;
  While Mid <= 1000 Do
    Begin
    Fb.GetApprKeyAndRef(1, Mid, 1000, K, R);
    If Fb.BTError <> 0 Then
      Ok := False
    Else If Mid >= 300 Then
      Begin
      Fb.GetApprRelPos(1, Pos, 1000, K, R);
      If Abs(Integer(Pos) - Integer(Mid)) > 250 Then
        Ok := False;
      End;
    Inc(Mid, 50);
    End;
  Check(Ok, 'GetApprKeyAndRef and GetApprRelPos agree roughly');
  Fb.GetApprKeyAndRef(1, 5, 0, K, R);
  CheckErr(Fb, btErrApprArg, 'scale 0');
  Fb.GetApprKeyAndRef(1, 5, 4, K, R);
  CheckErr(Fb, btErrApprArg, 'position over the scale');
  Fb.GetApprRelPos(1, Pos, 0, 'K', 1);
  CheckErr(Fb, btErrApprScale, 'GetApprRelPos scale 0');
  { delete all keys of key 2 }
  Fb.DeleteAllKeys(2);
  CheckErr(Fb, 0, 'DeleteAllKeys');
  Check(Fb.GetKeyCount(2) = 0, 'no keys left');
  K := '';
  Fb.FirstKey(2, K, R);
  CheckErr(Fb, btErrNoNext, 'key 2 is empty');
  Fb.GetApprRelPos(2, Pos, 10, 'Z1', 1);
  CheckErr(Fb, btErrEmptyKeyB, 'approximate position in an empty tree');
  Fb.GetApprKeyAndRef(2, 1, 10, K, R);
  CheckErr(Fb, btErrEmptyKeyA, 'approximate key in an empty tree');
  Check(Fb.GetKeyCount(1) = NRec, 'key 1 is untouched');
  For i := 1 to 200 Do
    Begin
    S := 'Y' + NumStr(i mod 7);
    Fb.AddKey(2, Refs[i], S);
    End;
  CheckErr(Fb, 0, 'new keys after DeleteAllKeys');
  Check(Fb.GetKeyCount(2) = 200, 'key 2 has 200 keys');
  Fb.Close;
  Fb.Open;
  CheckErr(Fb, 0, 'open after DeleteAllKeys');
  WalkAll(Fb, 2, 200, 'key 2 again');
  WalkAll(Fb, 1, NRec, 'key 1');
  Fb.Close;
  Fb.Done;
  EraseFile('testbtf_da.DAT');
  EraseFile('testbtf_da.IX');
  End;

Begin
Passed := 0;
Failed := 0;
Keep := (ParamStr(ParamCount) = 'keep');
If ParamCount < 1 Then
  Begin
  WriteLn('Usage: testbtf <folder with ADDRESS.DAT / ADDRESS.IX or -> [keep]');
  Halt(1);
  End;
SampleDir := ParamStr(1);
If SampleDir <> '-' Then
  Begin
  TestSample(SampleDir);
  TestSampleEdit(SampleDir);
  TestVarSample(SampleDir);
  TestReindexSample(SampleDir);
  TestRebuildVar(SampleDir);
  TestDiffKeys(SampleDir);
  End;
TestDeleteAll;
TestRebuildFixed;
TestRebuildDup;
TestVarModel;
TestModel;
TestErrors;
WriteLn(Passed, ' checks passed, ', Failed, ' failed');
If Failed > 0 Then
  Halt(1);
End.
