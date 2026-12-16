unit ACAbout;

{ ==============================================================================
  Aulumic Converter - ACAbout
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The About window: the logo with the converter's mark, the version and the
  build date as the program file carries them, the project's page as a link,
  and on a second tab the notices of the work of others in the program (the
  file that is shipped with it, built in as a resource).
  =============================================================================}

{$mode objfpc}{$H+}

interface

uses
  Windows, Classes, SysUtils, Controls, Forms, LCLType, LCLIntf, Clipbrd,
  AuGfx, AuTheme, AuControls, AuForms;

const
  ABOUT_TAB_ABOUT    = 0;
  ABOUT_TAB_LICENCES = 1;

{ the window, not shown; ATab: the tab it opens on }
function CreateConverterAbout(AOwner: TComponent; ATab: Integer = 0): TAuForm;
procedure ShowConverterAbout(AOwner: TComponent);

implementation

uses
  AuAppIcon, uVersionHelper;

const
  ABOUT_W   = 600;
  ABOUT_H   = 520;
  MARGIN    = 28;
  LOGO      = 84;
  ROW_H     = 26;
  LABEL_W   = 110;
  TABS_TOP  = 8;
  TABS_H    = 38;
  PAGE_TOP  = TABS_TOP + TABS_H;   // where the content of a tab begins
  ROWS_TOP  = PAGE_TOP + 140;
  ROW_COUNT = 6;

  PRODUCT = 'Aulumic Converter';
  { the website, and the project's page on GitHub: the releases, the source,
    the README }
  WEBSITE_URL       = 'https://aulumic.nl/';
  WEBSITE_TEXT      = 'aulumic.nl';
  PROJECT_PAGE_URL  = 'https://github.com/Aulumic/AulumicNS';
  PROJECT_PAGE_TEXT = 'github.com/Aulumic/AulumicNS';

  TAGLINE = 'Converts music files to FLAC, WAV, AIFF, DSF and APE';
  CREDITS =
    'Aulumic Converter comes with Aulumic and uses its decoders, its resampler and its tag ' +
    'code. The work of others in this program, with its copyrights and licences, is listed ' +
    'on the Licences tab.' +
    LineEnding + LineEnding +
    'It is free software under the GNU General Public License, version 3: it may be used, ' +
    'shared and changed. It comes without any warranty. The source code is on GitHub.';

type
  { the background: the logo and the two thin lines around the facts }
  TAboutArt = class(TAuControl)
  protected
    procedure DoPaint(G: TGfx); override;
  end;

  TConverterAbout = class(TAuForm)
  private
    FInfo: string;
    FTabs: TAuTabs;
    FNotices: TAuMemo;           // the Licences tab: it lies over the About tab
    procedure TabChange(Sender: TObject);
    procedure CopyClick(Sender: TObject);
    procedure WebClick(Sender: TObject);
    procedure SourceClick(Sender: TObject);
    function Row(AIndex: Integer; const AName, AValue: string): TAuLabel;
  public
    constructor CreateAbout(AOwner: TComponent; ATab: Integer);
  end;

procedure TAboutArt.DoPaint(G: TGfx);
var
  Y: Integer;
begin
  G.FillRect(0, 0, Width, Height, EffBack);
  DrawAppLogo(G, S(MARGIN), S(PAGE_TOP + 24), S(LOGO));
  Y := S(ROWS_TOP - 14);
  G.FillRect(S(MARGIN), Y, Width - 2 * S(MARGIN), 1, clBorder);
  Y := S(ROWS_TOP + ROW_COUNT * ROW_H + 10);
  G.FillRect(S(MARGIN), Y, Width - 2 * S(MARGIN), 1, clBorder);
end;

{ a row of the facts; the label of its value }
function TConverterAbout.Row(AIndex: Integer; const AName, AValue: string): TAuLabel;
var
  L: TAuLabel;
  Y: Integer;
begin
  Y := ROWS_TOP + AIndex * ROW_H;
  L := AddLabel(Self, AName, MARGIN, Y, LABEL_W, True);
  L.Height := S(ROW_H);
  L := AddLabel(Self, AValue, MARGIN + LABEL_W + 12, Y, ABOUT_W - 2 * MARGIN - LABEL_W - 12, False);
  L.Height := S(ROW_H);
  Result := L;
  FInfo := FInfo + AName + ': ' + AValue + LineEnding;
end;

procedure TConverterAbout.WebClick(Sender: TObject);
begin
  OpenURL(WEBSITE_URL);
end;

procedure TConverterAbout.SourceClick(Sender: TObject);
begin
  OpenURL(PROJECT_PAGE_URL);
end;

procedure TConverterAbout.CopyClick(Sender: TObject);
begin
  Clipboard.AsText := TrimRight(FInfo);
end;

{ The notices as plain text: the file that is shipped with the program, built
  into it, without the marks of its formatting }
function NoticesText: string;
var
  R: TResourceStream;
  L: TStringList;
  I: Integer;
  S, Title: string;
begin
  Result := '';
  if FindResource(HInstance, 'AULUMICNSNOTICES', RT_RCDATA) = 0 then Exit;
  L := TStringList.Create;
  R := TResourceStream.Create(HInstance, 'AULUMICNSNOTICES', RT_RCDATA);
  try
    L.LoadFromStream(R);
    for I := 0 to L.Count - 1 do
    begin
      S := L[I];
      if (I = 0) and (Copy(S, 1, 3) = #$EF#$BB#$BF) then Delete(S, 1, 3);
      S := StringReplace(S, '`', '', [rfReplaceAll]);
      S := StringReplace(S, '**', '', [rfReplaceAll]);
      if Copy(S, 1, 3) = '## ' then
      begin
        { a part: its name, underlined }
        Title := Copy(S, 4, MaxInt);
        S := Title + LineEnding + StringOfChar('-', Length(Title));
      end
      else if Copy(S, 1, 2) = '# ' then
        S := UpperCase(Copy(S, 3, MaxInt));
      Result := Result + S + LineEnding;
    end;
  finally
    R.Free;
    L.Free;
  end;
  Result := TrimRight(Result);
end;

procedure TConverterAbout.TabChange(Sender: TObject);
begin
  FNotices.Visible := FTabs.TabIndex = ABOUT_TAB_LICENCES;
  if FNotices.Visible then FNotices.BringToFront;
end;

constructor TConverterAbout.CreateAbout(AOwner: TComponent; ATab: Integer);
var
  Art: TAboutArt;
  L: TAuLabel;
  B: TAuButton;
  TX, Y: Integer;
  Copyright: string;
begin
  CreateAu(AOwner, 'About ' + PRODUCT, ABOUT_W, ABOUT_H);
  BorderIcons := [biSystemMenu];
  Position := poOwnerFormCenter;

  { first, so it lies below the labels }
  Art := TAboutArt.Create(Self);
  Art.Parent := Body;
  Art.Align := alClient;
  Art.FocusOnClick := False;

  TX := MARGIN + LOGO + 24;
  L := AddLabel(Self, PRODUCT, TX, PAGE_TOP + 22, ABOUT_W - TX - MARGIN, False);
  L.FontSize := 26;
  L.Bold := True;
  L.Height := S(40);
  L := AddLabel(Self, TAGLINE, TX, PAGE_TOP + 64, ABOUT_W - TX - MARGIN, True);
  L.FontSize := 14;
  L.Height := S(24);
  { the version is read from the program file, never written here }
  L := AddLabel(Self, 'Version ' + GetAppVersion, TX, PAGE_TOP + 90, ABOUT_W - TX - MARGIN, False);
  L.FontSize := 14;
  L.TextRole := crAccent;
  L.Height := S(24);

  Copyright := GetAppCopyright;
  if Copyright = '' then Copyright := 'Copyright (C) 2026 Andy';
  Copyright := StringReplace(Copyright, 'Copyright ', '', [rfIgnoreCase]);
  Copyright := StringReplace(Copyright, '(c)', '©', [rfIgnoreCase]);
  { the copied text has the version as its first line }
  FInfo := PRODUCT + ' ' + GetAppVersion + LineEnding;
  Row(0, 'Built', GetAppBuildDate);
  Row(1, 'Made with', GetCompilerInfo);
  Row(2, 'Program file', ExtractFileName(ParamStr(0)));
  { the website and the project's page as links }
  L := Row(3, 'Website', WEBSITE_TEXT);
  L.TextRole := crAccent;
  L.Link := True;
  L.Hint := 'Open the Aulumic website in the browser.';
  L.ShowHint := True;
  L.OnClick := @WebClick;
  L.FitWidth;          // only the text is the link, not the whole row
  L := Row(4, 'Source code', PROJECT_PAGE_TEXT);
  L.TextRole := crAccent;
  L.Link := True;
  L.Hint := 'Open the source code and the releases on GitHub.';
  L.ShowHint := True;
  L.OnClick := @SourceClick;
  L.FitWidth;
  Row(5, 'Copyright', Copyright);

  Y := ROWS_TOP + ROW_COUNT * ROW_H + 24;
  L := AddLabel(Self, CREDITS, MARGIN, Y, ABOUT_W - 2 * MARGIN, True);
  L.WordWrap := True;
  L.VAlign := 0;
  L.FontSize := 12;
  L.Height := S(ABOUT_H - 64 - Y - 8);

  { the tabs, and the Licences tab over everything between them and the buttons }
  FTabs := TAuTabs.Create(Self);
  FTabs.Parent := Body;
  FTabs.SetBounds(S(MARGIN), S(TABS_TOP), S(260), S(TABS_H));
  FTabs.AddTab('About');
  FTabs.AddTab('Licences');
  FTabs.OnChange := @TabChange;
  FTabs.TabOrder := 0;    // made after the page, read before it
  FNotices := TAuMemo.Create(Self);
  FNotices.Parent := Body;
  FNotices.ReadOnly := True;
  FNotices.SetBounds(S(MARGIN), S(PAGE_TOP + 12), S(ABOUT_W - 2 * MARGIN), S(ABOUT_H - 64 - PAGE_TOP - 12 - 8));
  FNotices.Text := NoticesText;
  FNotices.Hint := 'Select text and press Ctrl+C to copy it.';
  FNotices.ShowHint := True;
  FNotices.Visible := False;
  if ATab = ABOUT_TAB_LICENCES then
  begin
    FTabs.TabIndex := ABOUT_TAB_LICENCES;
    TabChange(nil);
  end;

  B := AddButton(Self, 'Copy info', MARGIN, ABOUT_H - 54, 120, bkNormal, @CopyClick);
  B.Hint := 'Copy the version and build of this program, for a problem report.';
  B.ShowHint := True;
  B := AddButton(Self, 'Close', ABOUT_W - MARGIN - 110, ABOUT_H - 54, 110, bkPrimary);
  B.ModalResult := mrOK;
  DefaultButton := B;
  ActiveControl := B;
end;

function CreateConverterAbout(AOwner: TComponent; ATab: Integer): TAuForm;
begin
  Result := TConverterAbout.CreateAbout(AOwner, ATab);
end;

procedure ShowConverterAbout(AOwner: TComponent);
var
  F: TAuForm;
begin
  F := CreateConverterAbout(AOwner);
  try
    F.ShowModal;
  finally
    F.Free;
  end;
end;

end.