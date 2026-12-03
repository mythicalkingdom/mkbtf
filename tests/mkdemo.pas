{ SPDX-License-Identifier: GPL-3.0-or-later }
Program MkDemo;
{$I MKB.Def}

{ MkDemo - makes address fileblocks in the layout of the original NETDEMO.EXE
  (140 byte sections, key 1 = last name + first name, 30 characters, unique;
  key 2 = first five digits of the zip, duplicates allowed), so that the
  original program can be run on files written by MKBTF.

  Usage: mkdemo mod <folder>     <folder>/ADDRESS.* (made by the original) get
                                 three people added and ASBER deleted
         mkdemo fresh <folder> [n]
                                 makes <folder>/ADDRESS.* from nothing, n (130) people
         mkdemo replay <folder> <ops file>
                                 does the operations of a tests/mkscenario.py run
                                 on <folder>/ADDRESS.*: 'A first last zip' adds a
                                 person (zip '-' = none), 'D first last' deletes one
         mkdemo rebuild <folder>
                                 RebuildVar of <folder>/ADDRESS.* with the keys of
                                 NETDEMO (what its F10 does)
         mkdemo notes <folder> <n>
                                 adds the person Long Noted with n bytes of notes
                                 (a chain of records, made with AddVarRec)
  The names are listed on the screen so that the browse window can be compared.

  Environment: MKB_SAVE=1   open in save mode (the .DIA file)
               MKB_CRASH=n  stop dead after n writes to the files (with
                            MKB_SAVE, leaves the .DIA file to be rolled back) }

Uses MKBTF, MKString, Dos;

Const
  SectionLen = 140;

Type Section = Array[0..SectionLen - 1] of Byte;

Function Upper(S: String): String;
  Var
    i: Word;
  Begin
  For i := 1 to Length(S) Do
    S[i] := UpCase(S[i]);
  Upper := S;
  End;

Function Extend(S: String; L: Word): String;
  Begin
  While Length(S) < L Do
    S := S + ' ';
  Extend := Copy(S, 1, L);
  End;

Procedure PutStr(Var Sec: Section; Ofs: Word; S: String);
  Var
    i: Word;
  Begin
  Sec[Ofs] := Length(S);
  For i := 1 to Length(S) Do
    Sec[Ofs + i] := Ord(S[i]);
  End;

Procedure MakePerson(Var Sec: Section; First, Last, Zip: String);
  Var
    W: Word;
    L: LongInt;
  Begin
  FillChar(Sec, SizeOf(Sec), 0);
  PutStr(Sec, 4, First);
  PutStr(Sec, 20, Last);
  PutStr(Sec, 36, 'Test Company');
  PutStr(Sec, 62, '1 Test Street');
  PutStr(Sec, 88, 'Testville');
  PutStr(Sec, 104, 'OH');
  PutStr(Sec, 107, Zip);
  PutStr(Sec, 118, '555-000-0000');
  W := 1;
  Move(W, Sec[131], 2);          {NotesLen}
  Sec[133] := 32;                {one byte of notes}
  W := 134;
  Move(W, Sec[SectionLen - 6], 2);   {bytes used}
  L := 0;
  Move(L, Sec[SectionLen - 4], 4);   {no continuation}
  End;

Function Key1(First, Last: String): String;
  Begin
  Key1 := Extend(Upper(Last), 20) + Extend(Upper(First), 10);
  End;

Function BuildKey(Var Rec; KN: Word): String;
  Var
    S: Section Absolute Rec;
    function Get(Ofs: Word): String;
      var
        T: String;
      begin
      T[0] := Chr(S[Ofs]);
      Move(S[Ofs + 1], T[1], S[Ofs]);
      Get := T;
      end;
  Begin
  If KN = 1 Then
    BuildKey := Key1(Get(4), Get(20))
  Else
    BuildKey := Copy(Get(107), 1, 5);
  End;

Procedure AddPerson(Var Fb: BTFileObj; First, Last, Zip: String);
  Var
    Sec: Section;
    Ref: LongInt;
  Begin
  MakePerson(Sec, First, Last, Zip);
  Ref := Fb.AddRec(Sec);
  If Fb.BTError = 0 Then
    Fb.AddKey(1, Ref, Key1(First, Last));
  If Fb.BTError = 0 Then
    Fb.AddKey(2, Ref, Copy(Zip, 1, 5));
  If Fb.BTError <> 0 Then
    Begin
    WriteLn('error ', Fb.BTError, ' adding ', Last);
    Halt(1);
    End;
  WriteLn('  added  ', Last, ', ', First, '  (record ', Ref, ')');
  End;

Procedure Replay(Var Fb: BTFileObj; OpsName: String);
  Var
    T: Text;
    Line, Cmd, First, Last, Zip: String;
    Sec: Section;
    K1, K2: String;
    R: LongInt;
    N: LongInt;

  Function Word1(Var S: String): String;
    Var
      P: Word;
    Begin
    While (Length(S) > 0) and (S[1] = ' ') Do
      Delete(S, 1, 1);
    P := Pos(' ', S);
    If P = 0 Then
      P := Length(S) + 1;
    Word1 := Copy(S, 1, P - 1);
    Delete(S, 1, P);
    End;

  Function Cap(S: String): String;
    Begin
    If Length(S) > 0 Then
      S[1] := UpCase(S[1]);
    Cap := S;
    End;

  Begin
  Assign(T, OpsName);
  Reset(T);
  If IoResult <> 0 Then
    Begin
    WriteLn('cannot read ', OpsName);
    Halt(1);
    End;
  N := 0;
  While Not Eof(T) Do
    Begin
    ReadLn(T, Line);
    Cmd := Word1(Line);
    If Cmd = '' Then
      Continue;
    First := Word1(Line);
    Last := Word1(Line);
    Zip := Word1(Line);
    Inc(N);
    If Cmd = 'A' Then
      Begin
      If Zip = '-' Then
        Zip := '';
      MakePerson(Sec, First, Last, Zip);
      R := Fb.AddRec(Sec);
      If Fb.BTError = 0 Then
        Fb.AddKey(1, R, Key1(First, Last));
      If Fb.BTError = 0 Then
        Fb.AddKey(2, R, Copy(Zip, 1, 5));
      End
    Else
      Begin
      K1 := Key1(First, Last);
      Fb.FindKey(1, K1, R);
      If Fb.BTError = 0 Then
        Begin
        Fb.GetRec(R, Sec);
        K2 := '';
        If Sec[107] > 0 Then
          Begin
          SetLength(K2, Sec[107]);
          Move(Sec[108], K2[1], Sec[107]);
          End;
        K2 := Copy(K2, 1, 5);
        End;
      If Fb.BTError = 0 Then
        Fb.DeleteKey(1, R, K1);
      If Fb.BTError = 0 Then
        Fb.DeleteKey(2, R, K2);
      If Fb.BTError = 0 Then
        Fb.DeleteRec(R);
      End;
    If Fb.BTError <> 0 Then
      Begin
      WriteLn('operation ', N, ' (', Cmd, ' ', First, ' ', Last, ') failed, error ', Fb.BTError);
      Halt(1);
      End;
    End;
  Close(T);
  WriteLn('  ', N, ' operations done');
  End;

Var
  Fb: BTFileObj;
  Dir, Mode: String;
  i, Count: LongInt;
  S, Z: String;
  Sec: Section;
  K: String;
  R: LongInt;
  Big: Array[0..4999] of Byte;
  W: Word;

Begin
If ParamCount < 2 Then
  Begin
  WriteLn('Usage: mkdemo mod|fresh|replay <folder> [ops file]');
  Halt(1);
  End;
Mode := ParamStr(1);
Dir := ParamStr(2);
Fb.Init(Dir + '/ADDRESS');
If Mode = 'rebuild' Then
  Begin
  Fb.DefKey(30, False);
  Fb.DefKey(5, True);
  Fb.RebuildVar(SectionLen, BuildKey);
  WriteLn('rebuild error ', Fb.BTError);
  Halt(Fb.BTError);
  End;
If Mode = 'fresh' Then
  Begin
  Fb.DefKey(30, False);
  Fb.DefKey(5, True);
  Fb.BTCreate(SectionLen);
  If Fb.BTError <> 0 Then
    Begin
    WriteLn('create error ', Fb.BTError);
    Halt(1);
    End;
  End;
If GetEnv('MKB_SAVE') = '1' Then
  Fb.OpenSave
Else
  Fb.Open;
If Fb.BTError <> 0 Then
  Begin
  WriteLn('open error ', Fb.BTError);
  Halt(1);
  End;
If GetEnv('MKB_CRASH') <> '' Then
  Val(GetEnv('MKB_CRASH'), BTCrashAfter, i);
If Mode = 'notes' Then
  Begin
  Val(ParamStr(3), Count, i);
  MakePerson(Sec, 'Long', 'Noted', '44001-0001');
  FillChar(Big, SizeOf(Big), Ord('x'));
  For i := 0 to 4999 Do
    If i mod 30 = 29 Then
      Big[i] := 10
    Else If i mod 30 = 28 Then
      Big[i] := 13
    Else If i mod 8 = 7 Then
      Big[i] := 32;
  Move(Sec, Big, 133);
  W := Count;
  Big[132 + Count] := 26;                 {the notes end with ^Z}
  Move(W, Big[131], 2);
  R := Fb.AddVarRec(Big, 133 + Count);
  If Fb.BTError = 0 Then
    Fb.AddKey(1, R, Key1('Long', 'Noted'));
  If Fb.BTError = 0 Then
    Fb.AddKey(2, R, '44001');
  WriteLn('  added Noted, Long (record ', R, ') error ', Fb.BTError);
  End
Else If Mode = 'replay' Then
  Replay(Fb, ParamStr(3))
Else If Mode = 'fresh' Then
  Begin
  Count := 130;
  If ParamCount >= 3 Then
    Val(ParamStr(3), Count, i);
  For i := 1 to Count Do
    Begin
    Str(i, S);
    While Length(S) < 3 Do
      S := '0' + S;
    Str(44000 + (i * 7) Mod 5, Z);
    AddPerson(Fb, 'First' + S, 'Fresh' + S, Z + '-0001');
    End;
  End
Else
  Begin
  AddPerson(Fb, 'Zed', 'Zzzlast', '99999-0001');
  AddPerson(Fb, 'Amy', 'Aaafirst', '00001-0001');
  AddPerson(Fb, 'Mid', 'Mmmmiddle', '02142-0001');
  { ASBER, record 6: its keys and the record go }
  K := Key1('Ed', 'Asber');
  Fb.FindKey(1, K, R);
  If (Fb.BTError = 0) Then
    Begin
    Fb.GetRec(R, Sec);
    Fb.DeleteKey(1, R, K);
    If Fb.BTError = 0 Then
      Fb.DeleteKey(2, R, '90502');
    If Fb.BTError = 0 Then
      Fb.DeleteRec(R);
    WriteLn('  deleted ASBER (record ', R, ') error ', Fb.BTError);
    End
  Else
    WriteLn('ASBER not found: ', Fb.BTError);
  End;
Fb.Close;
WriteLn('close error ', Fb.BTError);
Fb.Done;
End.
