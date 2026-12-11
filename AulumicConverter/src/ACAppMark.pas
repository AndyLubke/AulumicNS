unit ACAppMark;

{ ==============================================================================
  Aulumic Converter - ACAppMark
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The converter's sign on the logo it shares with the player: a dark disc
  with a gold ring in the lower right corner, and in it two arrows that point
  past each other (one format into another). UseConverterMark puts it on
  every drawing of the logo: the program's icon, the title bar, the taskbar.
  =============================================================================}

{$mode objfpc}{$H+}

interface

uses
  AuGfx;

procedure UseConverterMark;
procedure DrawConverterMark(G: TGfx; X, Y, Size: Single);

implementation

uses
  AuAppIcon;

const
  GOLD = $FFF0D38A;
  GOLD_DARK = $FFB98F3C;
  DISC = $FF17181B;

procedure DrawConverterMark(G: TGfx; X, Y, Size: Single);
var
  R, CX, CY, LW, A, H, Off: Single;
  Small: Boolean;

  { an arrow along the x axis from X1 to X2 at height AY }
  procedure Arrow(X1, X2, AY: Single);
  var
    D: Single;
  begin
    if X2 > X1 then D := 1 else D := -1;
    G.Line(X1, AY, X2, AY, LW, GOLD);
    G.Line(X2, AY, X2 - D * H, AY - H, LW, GOLD);
    G.Line(X2, AY, X2 - D * H, AY + H, LW, GOLD);
  end;

begin
  { small icons: a larger sign with thicker lines, so it stays a sign }
  Small := Size <= 32;
  if Small then R := Size * 0.30 else R := Size * 0.25;
  CX := X + Size - R - Size * 0.02;
  CY := Y + Size - R - Size * 0.02;
  G.FillCircle(CX, CY, R, GOLD_DARK);
  if Small then G.FillCircle(CX, CY, R - Size * 0.035, DISC)
  else G.FillCircle(CX, CY, R - Size * 0.02, DISC);
  if Small then LW := Size * 0.065 else LW := Size * 0.036;
  if LW < 1 then LW := 1;
  A := R * 0.52;          // half the length of an arrow
  H := R * 0.26;          // the size of its head
  Off := R * 0.30;        // how far the two lie from the middle
  Arrow(CX - A, CX + A, CY - Off);
  Arrow(CX + A, CX - A, CY + Off);
end;

procedure UseConverterMark;
begin
  AppLogoMark := @DrawConverterMark;
end;

end.