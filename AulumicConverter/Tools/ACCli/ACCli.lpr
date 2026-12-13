program ACCli;

{$mode ObjFPC}{$H+}
{$APPTYPE CONSOLE}

{ ==============================================================================
  Aulumic Converter tools - ACCli
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  Converts one file from the command line with the program's conversion core,
  to check its results with other programs.

    ACCli <source> <target> [options]
    ACCli --album=<folder> --ext=<.wav|.aiff|.flac|.dsf|.ape> <source> ... [options]
  Options: --rate=<Hz> --bits=16|24|32 --stereo --exists=leave|replace|number --level=0..8 --apelevel=1000|2000|3000|4000
           --dsd=64|128|256|512 --dsdgain=<dB> --notags --clip (clipping is not prevented)
  With --album the sources are converted as an album, each into the folder under its own name.
    ACCli --job=<folder> --ext=<...> [--threads=<n>] <file or folder> ... [options]
  With --job files and folders are converted as the program does it: several at a time, into
  the folder with their sub folders; prints the job's report.
  The target's ending (.wav, .aiff, .flac, .dsf) chooses the format. Prints one line a file with
  what was done; exit code 0 = every new file is there.
  =============================================================================}

uses
  Interfaces, Classes, SysUtils, uOSUtils, ACConvert, ACFileList, ACJobs;

var
  Opt: TConvertOptions;
  Results: TConvertResults;
  Sources, Targets: array of string;
  Folder, JobFolder, Ext, P, V: string;
  I, N, Made, Threads: Integer;
  List: TConvertList;
  Job: TConvertJob;
  JobSet: TJobSettings;
  Lines: TStringList;
  Paths: array of string;

procedure Tell(const ARes: TConvertResult);
var
  Level: string;
begin
  if ARes.Status <> csDone then
  begin
    WriteLn(Format('FAILED (%d) %s', [Ord(ARes.Status), ARes.Message]));
    Exit;
  end;
  Level := '';
  if ARes.PeakKnown then Level := Format(' peak=%.2f', [ARes.PeakDB]);
  WriteLn(Format('DONE %d Hz %d ch %d bit -> %d Hz %d ch %d bit, %d frames, resampled=%d mixed=%d dithered=%d clipped=%d copied=%d tags=%d joined=%d clippedsamples=%d lowered=%.2f%s %s',
    [ARes.InRate, ARes.InChannels, ARes.InBits, ARes.OutRate, ARes.OutChannels, ARes.OutBits, ARes.Frames,
     Ord(ARes.Resampled), Ord(ARes.Mixed), Ord(ARes.Dithered), Ord(ARes.Clipped), Ord(ARes.DsdCopied),
     Ord(ARes.TagsCopied), Ord(ARes.Joined), ARes.ClippedSamples, ARes.LoweredDB, Level, ARes.TagNote]));
end;

begin
  DefaultFormatSettings.DecimalSeparator := '.';
  Opt := DefaultConvertOptions;
  Sources := nil;
  Targets := nil;
  Folder := '';
  JobFolder := '';
  Threads := 0;
  Ext := '';
  N := 0;
  for I := 1 to ParamCount do
  begin
    P := ParamStr(I);
    if Copy(P, 1, 2) <> '--' then
    begin
      SetLength(Sources, N + 1);
      Sources[N] := P;
      Inc(N);
      Continue;
    end;
    V := Copy(P, Pos('=', P) + 1, MaxInt);
    if Pos('--rate=', P) = 1 then Opt.SampleRate := StrToIntDef(V, 0)
    else if Pos('--bits=', P) = 1 then Opt.Bits := StrToIntDef(V, 0)
    else if Pos('--level=', P) = 1 then Opt.FlacLevel := StrToIntDef(V, 5)
    else if Pos('--apelevel=', P) = 1 then Opt.ApeLevel := StrToIntDef(V, 2000)
    else if Pos('--dsd=', P) = 1 then Opt.DsdRate := StrToIntDef(V, 0)
    else if Pos('--dsdgain=', P) = 1 then Opt.DsdGainDB := StrToIntDef(V, 0)
    else if Pos('--album=', P) = 1 then Folder := IncludeTrailingPathDelimiter(ExpandFileName(V))
    else if Pos('--job=', P) = 1 then JobFolder := ExpandFileName(V)
    else if Pos('--threads=', P) = 1 then Threads := StrToIntDef(V, 0)
    else if Pos('--ext=', P) = 1 then Ext := V
    else if P = '--stereo' then Opt.Stereo := True
    else if P = '--notags' then Opt.CopyTags := False
    else if P = '--clip' then Opt.PreventClipping := False
    else if P = '--exists=replace' then Opt.IfExists := ieReplace
    else if P = '--exists=number' then Opt.IfExists := ieNumber;
  end;
  { a job: files and folders, several at a time }
  if (JobFolder <> '') and (N > 0) and (Ext <> '') then
  begin
    if SameText(Ext, '.aiff') then Opt.Target := ctAiff;
    if SameText(Ext, '.flac') then Opt.Target := ctFlac;
    if SameText(Ext, '.dsf') then Opt.Target := ctDsf;
    if SameText(Ext, '.ape') then Opt.Target := ctApe;
    List := TConvertList.Create;
    Lines := TStringList.Create;
    try
      List.AddPaths(Sources);
      Paths := nil;
      SetLength(Paths, List.Count);
      for I := 0 to List.Count - 1 do Paths[I] := List[I].Path;
      JobSet := DefaultJobSettings;
      JobSet.Options := Opt;
      JobSet.Place := opFolder;
      JobSet.Folder := JobFolder;
      JobSet.Threads := Threads;
      Job := TConvertJob.Create(Paths, JobSet);
      try
        Job.Start;
        Job.WaitFor;
        Job.Report(Lines);
        for I := 0 to Lines.Count - 1 do WriteLn(Lines[I]);
        WriteLn(Format('THREADS %d SECONDS %.1f', [Job.ThreadCount, Job.Seconds]));
        if Job.Counts.Done < Job.Count then ExitCode := 1;
      finally
        Job.Free;
      end;
    finally
      Lines.Free;
      List.Free;
    end;
    FreeOSUtilsSingletons;
    Exit;
  end;
  { one file: the second name is the target }
  if Folder = '' then
  begin
    if N = 2 then
    begin
      SetLength(Targets, 1);
      Targets[0] := ExpandFileName(Sources[1]);
      Ext := ExtractFileExt(Targets[0]);
      SetLength(Sources, 1);
      N := 1;
    end
    else
      N := 0;
  end
  else
  begin
    SetLength(Targets, N);
    for I := 0 to N - 1 do Targets[I] := Folder + ChangeFileExt(ExtractFileName(Sources[I]), Ext);
  end;
  if (N = 0) or (Ext = '') then
  begin
    WriteLn('ACCli <source> <target> [options]   or   ACCli --album=<folder> --ext=<.wav|.aiff|.flac|.dsf|.ape> <source> ... [options]');
    ExitCode := 2;
  end
  else
  begin
    for I := 0 to N - 1 do Sources[I] := ExpandFileName(Sources[I]);
    if SameText(Ext, '.aiff') then Opt.Target := ctAiff;
    if SameText(Ext, '.flac') then Opt.Target := ctFlac;
    if SameText(Ext, '.dsf') then Opt.Target := ctDsf;
    if SameText(Ext, '.ape') then Opt.Target := ctApe;
    Made := ConvertAlbum(Sources, Targets, Opt, nil, Results);
    for I := 0 to N - 1 do Tell(Results[I]);
    if Made < N then ExitCode := 1;
  end;
  FreeOSUtilsSingletons;
end.