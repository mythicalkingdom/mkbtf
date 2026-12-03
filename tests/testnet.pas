{ SPDX-License-Identifier: GPL-3.0-or-later }
Program TestNet;
{$I MKB.Def}

{ TestNet - several programs share one fileblock.

  testnet make <name>
  testnet work <name> <id> <ops> <save> <readlock>
        one of the sharing programs: <ops> times it locks the fileblock, adds
        a record with its two keys or deletes one of its own, and unlocks;
        between them it reads (find, walk) without a lock.  Ends with the
        number of its records on stdout and checks all of them are found.
  testnet check <name> <total>   the keys are all there, in order, and the
        count of records is <total>

  tests/nettest.py runs several of them at once. }

Uses MKBTF, MKFile, MKString;

Type Rec = Record
  Id: LongInt;
  K1: String[30];
  K2: String[5];
  End;

Var
  B: BTFileObj;
  Seed: LongInt;

Function Rnd(n: LongInt): LongInt;
  Begin
  Seed := (Seed * 1103515245 + 12345) and $7FFFFFFF;
  Rnd := (Seed shr 8) mod n;
  End;

Procedure Fail(Msg: String);
  Begin
  WriteLn('FAIL ', Msg, ' error ', B.BTError);
  Halt(1);
  End;

Procedure Make(Name: String);
  Begin
  B.Init(Name);
  B.DefKey(30, False);
  B.DefKey(5, True);
  B.BTCreate(SizeOf(Rec));
  If B.BTError <> 0 Then Fail('create');
  B.Done;
  End;

Function KeyOf(Id, N: LongInt): String;
  Var
    a, b: String;
  Begin
  Str(Id, a);
  Str(N, b);
  While Length(b) < 6 Do b := '0' + b;
  KeyOf := 'W' + a + '-' + b;
  End;

Procedure Work(Name: String; Id, Ops: LongInt; Save, RdLock: Boolean);
  Const
    Max = 3000;
  Var
    Mine: Array[1..Max] of LongInt;       {record numbers}
    MineN: Array[1..Max] of LongInt;
    NM, Serial, i, j, Ref: LongInt;
    R: Rec;
    K: String;
    n: LongInt;

  Procedure Lock;
    Begin
    B.LockFileBlock;
    If B.BTError <> 0 Then Fail('lock');
    End;

  Procedure Unlock;
    Begin
    B.UnLockFileBlock;
    If B.BTError <> 0 Then Fail('unlock');
    End;

  Begin
  Seed := Id * 7919 + 17;
  NM := 0;
  Serial := 0;
  B.Init(Name);
  B.OpenShared(Save);
  If B.BTError <> 0 Then Fail('open');
  For n := 1 to Ops Do
    Begin
    If (NM > 0) and (Rnd(3) = 0) Then
      Begin
      i := 1 + Rnd(NM);
      Lock;
      K := KeyOf(Id, MineN[i]);
      B.DeleteKey(1, Mine[i], K);
      If B.BTError <> 0 Then Fail('deletekey1');
      B.DeleteKey(2, Mine[i], Copy(K, 1, 5));
      If B.BTError <> 0 Then Fail('deletekey2');
      B.DeleteRec(Mine[i]);
      If B.BTError <> 0 Then Fail('deleterec');
      Unlock;
      Mine[i] := Mine[NM];
      MineN[i] := MineN[NM];
      Dec(NM);
      End
    Else If NM < Max Then
      Begin
      Inc(Serial);
      K := KeyOf(Id, Serial);
      FillChar(R, SizeOf(R), 0);
      R.Id := Id * 1000000 + Serial;
      R.K1 := K;
      R.K2 := Copy(K, 1, 5);
      Lock;
      Ref := B.AddRec(R);
      If B.BTError <> 0 Then Fail('addrec');
      B.AddKey(1, Ref, K);
      If B.BTError <> 0 Then Fail('addkey1');
      B.AddKey(2, Ref, R.K2);
      If B.BTError <> 0 Then Fail('addkey2');
      Unlock;
      Inc(NM);
      Mine[NM] := Ref;
      MineN[NM] := Serial;
      End;
    { reads without a lock: one of my records, and the key order near it }
    If NM > 0 Then
      Begin
      i := 1 + Rnd(NM);
      K := KeyOf(Id, MineN[i]);
      If RdLock Then
        Begin
        B.ReadLockFileBlock;
        If B.BTError <> 0 Then Fail('readlock');
        End;
      B.FindKey(1, K, Ref);
      If (B.BTError <> 0) or (Ref <> Mine[i]) Then Fail('find ' + K);
      B.GetRec(Ref, R);
      If (B.BTError <> 0) or (R.K1 <> K) Then Fail('getrec ' + K);
      K := KeyOf(Id, MineN[i]);
      B.SearchKey(1, K, Ref);
      For j := 1 to 4 Do
        Begin
        B.NextKey(1, K, Ref);
        If B.BTError <> 0 Then Break;
        End;
      If RdLock Then
        Begin
        B.UnLockFileBlock;
        If B.BTError <> 0 Then Fail('unlock after read');
        End;
      End;
    End;
  { everything of mine must be there }
  For i := 1 to NM Do
    Begin
    K := KeyOf(Id, MineN[i]);
    B.FindKey(1, K, Ref);
    If (B.BTError <> 0) or (Ref <> Mine[i]) Then Fail('final find ' + K);
    End;
  B.Close;
  If B.BTError <> 0 Then Fail('close');
  WriteLn(NM);
  End;

Procedure Check(Name: String; Total: LongInt);
  Var
    K, Last: String;
    Ref: LongInt;
    n: LongInt;
  Begin
  B.Init(Name);
  B.OpenShared(False);
  If B.BTError <> 0 Then Fail('open for check');
  n := 0;
  Last := '';
  B.FirstKey(1, K, Ref);
  While B.BTError = 0 Do
    Begin
    If (n > 0) and (K <= Last) Then Fail('order ' + K);
    Last := K;
    Inc(n);
    B.NextKey(1, K, Ref);
    End;
  If n <> Total Then
    Begin
    WriteLn('FAIL ', n, ' keys, expected ', Total);
    Halt(1);
    End;
  If B.GetKeyCount(1) <> Total Then Fail('count 1');
  If B.GetKeyCount(2) <> Total Then Fail('count 2');
  If B.GetNumRecs <> Total Then Fail('count recs');
  B.Close;
  WriteLn('OK ', n);
  End;

{ record locks: hold = lock record 1 and wait for a line on stdin;
  try = lock 1 (must fail while held), lock 2 (must work), report }
Procedure Recs(Name: String; Hold: Boolean);
  Var
    L: String;
  Begin
  B.Init(Name);
  B.OpenShared(False);
  If B.BTError <> 0 Then Fail('open');
  If Hold Then
    Begin
    B.LockRec(1);
    If B.BTError <> 0 Then Fail('lockrec');
    WriteLn('READY');
    Flush(Output);
    ReadLn(L);
    B.Close;
    End
  Else
    Begin
    B.LockRec(1);
    If B.BTError <> 10335 Then Fail('record 1 should be locked by the other');
    B.LockRec(2);
    If B.BTError <> 0 Then Fail('record 2');
    If Not B.RecIsLocked(2) Then Fail('RecIsLocked');
    B.UnLockRec(2);
    If B.BTError <> 0 Then Fail('unlockrec');
    B.Close;
    WriteLn('OK records');
    End;
  End;

Var
  Cmd: String;
  Id, Ops, Tot, c: LongInt;

Begin
Cmd := ParamStr(1);
If Cmd = 'make' Then
  Make(ParamStr(2))
Else If Cmd = 'work' Then
  Begin
  Val(ParamStr(3), Id, c);
  Val(ParamStr(4), Ops, c);
  Work(ParamStr(2), Id, Ops, ParamStr(5) = '1', ParamStr(6) = '1');
  End
Else If Cmd = 'hold' Then
  Recs(ParamStr(2), True)
Else If Cmd = 'try' Then
  Recs(ParamStr(2), False)
Else If Cmd = 'check' Then
  Begin
  Val(ParamStr(3), Tot, c);
  Check(ParamStr(2), Tot);
  End
Else
  Begin
  WriteLn('usage: testnet make|work|check ...');
  Halt(2);
  End;
End.
