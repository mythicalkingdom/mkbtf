{ SPDX-License-Identifier: GPL-3.0-or-later }
Program BtfDump;
{$I MKB.Def}

{ BtfDump - opens a fileblock read only and lists what is in it: the header
  values, and for each key the number of keys found by walking it forwards and
  backwards.  With a second argument 'all' every key is printed.
  Usage: btfdump <name without extension> [all]
  Exit code: 0 = opened and walked without error, 1 = otherwise. }

Uses MKBTF;

Var
  Fb: BTFileObj;
  KN: Word;
  K: String;
  R: LongInt;
  Cnt, Cnt2: LongInt;
  All, Bad: Boolean;

Begin
If ParamCount < 1 Then
  Begin
  WriteLn('Usage: btfdump <name> [all]');
  Halt(1);
  End;
All := (ParamCount > 1) and (ParamStr(2) = 'all');
Bad := False;
Fb.Init(ParamStr(1));
Fb.OpenRead;
If Fb.BTError <> 0 Then
  Begin
  WriteLn('open error ', Fb.BTError);
  Halt(1);
  End;
WriteLn(Fb.GetFileName, ': record length ', Fb.GetRecLen, ', records in use ', Fb.GetNumRecs, ', keys ', Fb.GetNumKeys);
For KN := 1 to Fb.GetNumKeys Do
  Begin
  Cnt := 0;
  K := '';
  Fb.FirstKey(KN, K, R);
  While Fb.BTError = 0 Do
    Begin
    Inc(Cnt);
    If All Then
      WriteLn('  ', KN, ': ', K, ' -> ', R);
    Fb.NextKey(KN, K, R);
    End;
  If Fb.BTError <> btErrNoNext Then
    Bad := True;
  Cnt2 := 0;
  Fb.LastKey(KN, K, R);
  While Fb.BTError = 0 Do
    Begin
    Inc(Cnt2);
    Fb.PrevKey(KN, K, R);
    End;
  If Fb.BTError <> btErrNoPrev Then
    Bad := True;
  Write('  key ', KN, ': length ', Fb.GetKeyLen(KN), ', duplicates ', Fb.KeyAllowsDup(KN), ', header count ',
        Fb.GetKeyCount(KN), ', walked ', Cnt, ' forward, ', Cnt2, ' backward');
  If (Cnt <> Fb.GetKeyCount(KN)) or (Cnt2 <> Cnt) Then
    Begin
    Bad := True;
    Write('  MISMATCH');
    End;
  WriteLn;
  End;
Fb.Close;
Fb.Done;
If Bad Then
  Halt(1);
End.
