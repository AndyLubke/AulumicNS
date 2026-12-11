unit ACReport;

{ ==============================================================================
  Aulumic Converter - ACReport
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The report at the end of a job: a line for every file and the summary, in
  a window that can save them as a text file.
  =============================================================================}

{$mode objfpc}{$H+}

interface

uses
  Windows, Classes, SysUtils, Math, Controls, Forms, Dialogs,
  AuTheme, AuIcons, AuControls, AuForms;

type
  { TReportForm }

  TReportForm = class(TAuForm)
  private
    FMemo: TAuMemo;
    FSave, FClose, FOpen: TAuButton;
    FFirstNew: string;
    FSummary: TAuLabel;
    FLines: TStringList;
    procedure SaveClick(Sender: TObject);
    procedure OpenClick(Sender: TObject);
    procedure CloseClick(Sender: TObject);
    procedure BodyResize(Sender: TObject);
  public
    { ANewFiles: the files that were made (nil or empty: none) }
    constructor CreateReport(AOwner: TComponent; ALines: TStrings; const ASummary: string;
      ANewFiles: TStrings = nil);
    destructor Destroy; override;
  end;

{ the report, shown modal }
procedure ShowReport(AOwner: TComponent; ALines: TStrings; const ASummary: string; ANewFiles: TStrings = nil);
{ Explorer at the folder of a file, with the file chosen }
procedure ShowFileInFolder(const AFile: string);
{ how many different folders the files lie in }
function FolderCount(AFiles: TStrings): Integer;

implementation

const
  W_ = 760;
  H_ = 460;
  PAD = 16;
  BTN_H = 36;

procedure ShowFileInFolder(const AFile: string);
var
  Args: UnicodeString;
begin
  if AFile = '' then Exit;
  Args := UTF8Decode('/select,"' + AFile + '"');
  ShellExecuteW(0, 'open', 'explorer.exe', PWideChar(Args), nil, SW_SHOWNORMAL);
end;

function FolderCount(AFiles: TStrings): Integer;
var
  L: TStringList;
  I: Integer;
begin
  Result := 0;
  if AFiles = nil then Exit;
  L := TStringList.Create;
  try
    L.Sorted := True;
    L.Duplicates := dupIgnore;
    L.CaseSensitive := False;
    for I := 0 to AFiles.Count - 1 do L.Add(ExtractFilePath(AFiles[I]));
    Result := L.Count;
  finally
    L.Free;
  end;
end;

procedure ShowReport(AOwner: TComponent; ALines: TStrings; const ASummary: string; ANewFiles: TStrings);
var
  F: TReportForm;
begin
  F := TReportForm.CreateReport(AOwner, ALines, ASummary, ANewFiles);
  try
    F.ShowModal;
  finally
    F.Free;
  end;
end;

{ TReportForm }

constructor TReportForm.CreateReport(AOwner: TComponent; ALines: TStrings; const ASummary: string;
  ANewFiles: TStrings);
begin
  CreateAu(AOwner, 'Report', W_, H_);
  BorderStyle := bsSizeable;
  BorderIcons := [biSystemMenu, biMaximize];
  FLines := TStringList.Create;
  FLines.Assign(ALines);

  FSummary := TAuLabel.Create(Self);
  FSummary.Parent := Body;
  FSummary.Caption := ASummary;
  FSummary.FontSize := 13;
  FSummary.Bold := True;

  FMemo := TAuMemo.Create(Self);
  FMemo.Parent := Body;
  FMemo.ReadOnly := True;
  FMemo.Text := FLines.Text;

  FSave := AddButton(Body, 'Save...', 0, 0, 110, bkNormal, @SaveClick);
  FSave.Icon := icExport;
  FSave.Hint := 'Save the report as a text file.';
  FSave.ShowHint := True;
  FOpen := AddButton(Body, 'Open folder', 0, 0, 130, bkNormal, @OpenClick);
  FOpen.Icon := icFolder;
  FOpen.ShowHint := True;
  if (ANewFiles <> nil) and (ANewFiles.Count > 0) then FFirstNew := ANewFiles[0];
  FOpen.Enabled := FFirstNew <> '';
  if FolderCount(ANewFiles) > 1 then
    FOpen.Hint := 'Open the folder of the first new file. For another one: right-click the file in the list.'
  else
    FOpen.Hint := 'Open the folder of the new files.';
  FClose := AddButton(Body, 'Close', 0, 0, 110, bkPrimary, @CloseClick);
  DefaultButton := FClose;
  Body.OnResize := @BodyResize;
  FitToWorkArea;
  ActiveControl := FClose;
end;

destructor TReportForm.Destroy;
begin
  FLines.Free;
  inherited Destroy;
end;

procedure TReportForm.BodyResize(Sender: TObject);
var
  W, H, Y: Integer;
begin
  W := Body.ClientWidth;
  H := Body.ClientHeight;
  FSummary.SetBounds(S(PAD), S(12), W - S(PAD) * 2, S(24));
  Y := H - S(PAD) - S(BTN_H);
  FMemo.SetBounds(S(PAD), S(44), W - S(PAD) * 2, Math.Max(S(60), Y - S(12) - S(44)));
  FClose.SetBounds(W - S(PAD) - S(110), Y, S(110), S(BTN_H));
  FSave.SetBounds(W - S(PAD) - S(110) * 2 - S(10), Y, S(110), S(BTN_H));
  FOpen.SetBounds(S(PAD), Y, Math.Max(S(130), FOpen.PreferredWidth), S(BTN_H));
end;

procedure TReportForm.SaveClick(Sender: TObject);
var
  D: TSaveDialog;
  L: TStringList;
begin
  D := TSaveDialog.Create(Self);
  try
    D.Title := 'Save the report';
    D.Filter := 'Text files|*.txt|All files|*.*';
    D.DefaultExt := 'txt';
    D.FileName := 'Aulumic Converter report ' + FormatDateTime('yyyy-mm-dd hhnn', Now) + '.txt';
    D.Options := D.Options + [ofOverwritePrompt, ofPathMustExist];
    if not D.Execute then Exit;
    L := TStringList.Create;
    try
      L.Assign(FLines);
      L.WriteBOM := True;
      try
        L.SaveToFile(D.FileName, TEncoding.UTF8);
      except
        on E: Exception do
          AuMessage('The report could not be saved.' + LineEnding + E.Message, amError);
      end;
    finally
      L.Free;
    end;
  finally
    D.Free;
  end;
end;

procedure TReportForm.OpenClick(Sender: TObject);
begin
  ShowFileInFolder(FFirstNew);
end;

procedure TReportForm.CloseClick(Sender: TObject);
begin
  ModalResult := mrClose;
end;

end.
