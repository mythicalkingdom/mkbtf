{ SPDX-License-Identifier: GPL-3.0-or-later }
Program TestSave;
{$I MKB.Def}

{ TestSave - save mode (the .DIA file) of MKBTF.

  testsave make <name>                 a fileblock with 200 records, two keys
  testsave run <name> <save> <steps> <crash>
        change it: steps = how many single changes (add record, add key,
        delete key, delete record) to do; save = 1 for save mode;
        crash = after how many writes to the files the program stops dead
        (0 = never).  The number of the change in progress goes to <name>.PRG
  testsave sig <name>                  one line that tells what the file holds
  testsave writes <name> <save> <steps>  how many writes the steps make
  testsave sigs <name> <steps>         run the steps in save mode and print
                                       the signature after each of them

  tests/savetest.sh does the whole round: crash at every write, open again
  (that rolls back), and compare with the state after the steps before. }

Uses MKBTF, MKFile, MKString;

Type Rec = Record
  Id: LongInt;
  K1: String[30];
  K2: String[5];
  End;

Const
  MaxLive = 1500;

Var
  Seed: LongInt;
  LiveRef: Array[1..MaxLive] of LongInt;
  LiveK1: Array[1..MaxLive] of String[30];
  LiveK2: Array[1..MaxLive] of String[5];
  NLive: Integer;
  PrgName: String;
  Step: LongInt;
  Prg: Text;

Function StrToInt(S: String): LongInt;
  Var
    L: LongInt;
    Code: Integer;
  Begin
  Val(S, L, Code);
  StrToInt := L;
  End;

Function Rnd(N: LongInt): LongInt;
  Begin
  Seed := (Seed * 25173 + 13849) and $FFFF;
  Seed := (Seed * 25173 + 13849) and $FFFF;
  Rnd := ((Seed shr 3) * 7 + Seed) mod N;
  End;

Function NumStr(L: LongInt): String;
  Var
    S: String;
  Begin
  Str(L, S);
  NumStr := S;
  End;

Procedure Die(Msg: String);
  Begin
  WriteLn('FAIL: ', Msg);
  Halt(1);
  End;

Procedure Check(Var B: BTFileObj; What: String);
  Begin
  If B.BTError <> 0 Then
    Die(What + ' error ' + NumStr(B.BTError));
  End;

Procedure NewData(Var R: Rec);
  Var
    N: LongInt;
    Dup: Boolean;
    i: Integer;
  Begin
  Repeat
    N := Rnd(900000) + 100000;
    R.K1 := 'K' + NumStr(N);
    Dup := False;
    For i := 1 to NLive Do
      If LiveK1[i] = R.K1 Then
        Dup := True;
  Until Not Dup;
  R.K2 := 'Z' + NumStr(Rnd(40));
  R.Id := N;
  End;

{ One change.  Changes come in threes: add record / key / key, or
  delete key / key / record.  What is added or deleted follows from the seed. }
Var
  Cur: Rec;
  CurRef: LongInt;
  Adding: Boolean;
  Pick: Integer;

Procedure DoStep(Var B: BTFileObj; S: LongInt);
  Var
    Phase: Integer;
    Ref: LongInt;
  Begin
  Phase := (S - 1) mod 3;
  If Phase = 0 Then
    Begin
    Adding := (NLive < 5) or (Rnd(100) < 50);
    If Adding Then
      NewData(Cur)
    Else
      Begin
      Pick := Rnd(NLive) + 1;
      Cur.K1 := LiveK1[Pick];
      Cur.K2 := LiveK2[Pick];
      CurRef := LiveRef[Pick];
      End;
    End;
  Assign(Prg, PrgName);
  Rewrite(Prg);
  WriteLn(Prg, S);
  Close(Prg);
  If Adding Then
    Begin
    Case Phase Of
      0: Begin
         Ref := B.AddRec(Cur);
         Check(B, 'AddRec');
         CurRef := Ref;
         End;
      1: Begin
         B.AddKey(1, CurRef, Cur.K1);
         Check(B, 'AddKey 1');
         End;
      2: Begin
         B.AddKey(2, CurRef, Cur.K2);
         Check(B, 'AddKey 2');
         Inc(NLive);
         LiveRef[NLive] := CurRef;
         LiveK1[NLive] := Cur.K1;
         LiveK2[NLive] := Cur.K2;
         End;
      End;
    End
  Else
    Begin
    Case Phase Of
      0: Begin
         B.DeleteKey(1, CurRef, Cur.K1);
         Check(B, 'DeleteKey 1');
         End;
      1: Begin
         B.DeleteKey(2, CurRef, Cur.K2);
         Check(B, 'DeleteKey 2');
         End;
      2: Begin
         B.DeleteRec(CurRef);
         Check(B, 'DeleteRec');
         LiveRef[Pick] := LiveRef[NLive];
         LiveK1[Pick] := LiveK1[NLive];
         LiveK2[Pick] := LiveK2[NLive];
         Dec(NLive);
         End;
      End;
    End;
  End;

Procedure Make(Nm: String);
  Var
    B: BTFileObj;
    R: Rec;
    i: Integer;
    Ref: LongInt;
  Begin
  B.Init(Nm);
  B.DefKey(30, False);
  B.DefKey(5, True);
  B.BTCreate(SizeOf(Rec));
  Check(B, 'create');
  B.Open;
  Check(B, 'open');
  Seed := 4321;
  NLive := 0;
  For i := 1 to 200 Do
    Begin
    NewData(R);
    Ref := B.AddRec(R);
    Check(B, 'add');
    B.AddKey(1, Ref, R.K1);
    Check(B, 'key1');
    B.AddKey(2, Ref, R.K2);
    Check(B, 'key2');
    Inc(NLive);
    LiveRef[NLive] := Ref;
    LiveK1[NLive] := R.K1;
    LiveK2[NLive] := R.K2;
    End;
  B.Close;
  Check(B, 'close');
  B.Done;
  End;

{ The state of the live data, from the file }
Procedure Signature(Nm: String);
  Var
    B: BTFileObj;
    H: LongInt;
    i, KN: Word;
    Key: String;
    Ref: LongInt;
    R: Rec;
    FF, NF, NR, RR: LongInt;

  Procedure Mix(L: LongInt);
    Begin
    H := (H * 31 + L) and $3FFFFFF;
    End;

  Procedure MixStr(S: String);
    Var
      j: Integer;
    Begin
    For j := 1 to Length(S) Do
      Mix(Ord(S[j]));
    Mix(1000);
    End;

  Begin
  B.Init(Nm);
  B.OpenRead;
  If B.BTError <> 0 Then
    Begin
    WriteLn('OPENERR ', B.BTError);
    Halt(2);
    End;
  H := 7;
  B.GetKeyHeader(0, FF, NF, NR, RR);
  Mix(NF);
  Mix(NR);
  For KN := 1 to 2 Do
    Begin
    Mix(B.GetKeyCount(KN));
    Key := '';
    B.FirstKey(KN, Key, Ref);
    While B.BTError = 0 Do
      Begin
      MixStr(Key);
      Mix(Ref);
      If KN = 1 Then
        Begin
        B.GetRec(Ref, R);
        MixStr(R.K1);
        MixStr(R.K2);
        Mix(R.Id);
        End;
      B.NextKey(KN, Key, Ref);
      End;
    End;
  WriteLn('SIG ', H);
  B.Close;
  B.Done;
  End;

Procedure RunSteps(Nm: String; Save: Boolean; Steps, Crash: LongInt; Count, Sigs: Boolean);
  Var
    B: BTFileObj;
    S: LongInt;
    R: Rec;
    Key: String;
    Ref: LongInt;
  Begin
  B.Init(Nm);
  PrgName := Nm + '.PRG';
  If Save Then
    B.OpenSave
  Else
    B.Open;
  Check(B, 'open');
  { what is live: the first key walk tells }
  NLive := 0;
  Key := '';
  B.FirstKey(1, Key, Ref);
  While B.BTError = 0 Do
    Begin
    B.GetRec(Ref, R);
    Inc(NLive);
    LiveRef[NLive] := Ref;
    LiveK1[NLive] := R.K1;
    LiveK2[NLive] := R.K2;
    B.NextKey(1, Key, Ref);
    End;
  Seed := 999;
  If Count Then
    BTCrashAfter := 1000000
  Else If Crash > 0 Then
    BTCrashAfter := Crash;
  If Sigs Then
    Begin
    Write('0 ');
    Signature(Nm);
    End;
  For S := 1 to Steps Do
    Begin
    DoStep(B, S);
    If Sigs Then
      Begin
      Write(S, ' ');
      Signature(Nm);
      End;
    End;
  If Count Then
    WriteLn('WRITES ', 1000000 - BTCrashAfter);
  BTCrashAfter := -1;
  B.Close;
  Check(B, 'close');
  B.Done;
  End;

Begin
If ParamCount < 2 Then
  Begin
  WriteLn('usage: see the top of tests/testsave.pas');
  Halt(1);
  End;
If ParamStr(1) = 'make' Then
  Make(ParamStr(2))
Else If ParamStr(1) = 'sig' Then
  Signature(ParamStr(2))
Else If ParamStr(1) = 'run' Then
  RunSteps(ParamStr(2), ParamStr(3) = '1', StrToInt(ParamStr(4)), StrToInt(ParamStr(5)), False, False)
Else If ParamStr(1) = 'writes' Then
  RunSteps(ParamStr(2), ParamStr(3) = '1', StrToInt(ParamStr(4)), 0, True, False)
Else If ParamStr(1) = 'sigs' Then
  RunSteps(ParamStr(2), True, StrToInt(ParamStr(3)), 0, False, True);
End.
