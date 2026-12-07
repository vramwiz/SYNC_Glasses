unit Glasses_PageIcons;

// Copyright (c) 2026 VRAMの魔術師
// SPDX-License-Identifier: GPL-3.0-only
// 設定ページのピクトグラムを共通ツールバーの画像リストに登録する。

interface

uses Vcl.ImgList;

// 呼び出し元の画像リストを、ボタン寸法に合わせて再作成する。
procedure BuildGlassesPageIcons(Images: TCustomImageList; ButtonSize: Integer);

implementation

uses
  System.Math, System.Types, Winapi.Windows, Vcl.Graphics, Glasses_Settings;

const
  MaskColor = TColor($00FF00FF);
  GlyphColor = TColor($00F0E5D8);
  GlyphGrid = 24;

procedure DrawGlyph(Canvas: TCanvas; Group: TGlassesGroup; ButtonSize: Integer);
var
  Extent, Offset: Integer;

  function S(Value: Integer): Integer;
  begin
    Result := Offset+MulDiv(Value,Extent,GlyphGrid);
  end;

  function P(X,Y: Integer): TPoint;
  begin
    Result := Point(S(X),S(Y));
  end;

begin
  Extent := MulDiv(ButtonSize,24,42);
  Offset := (ButtonSize-Extent) div 2;
  Canvas.Pen.Color := GlyphColor;
  Canvas.Pen.Width := Max(1,MulDiv(ButtonSize,2,42));
  Canvas.Brush.Style := bsClear;
  case Group of
    ggKind:
      begin
        Canvas.RoundRect(S(2),S(8),S(11),S(17),S(5)-S(0),S(5)-S(0));
        Canvas.RoundRect(S(14),S(8),S(23),S(17),S(5)-S(0),S(5)-S(0));
        Canvas.Polyline([P(11,11),P(12,10),P(14,11)]);
      end;
    ggBridge:
      begin
        Canvas.Ellipse(S(2),S(12),S(6),S(16));
        Canvas.Ellipse(S(18),S(12),S(22),S(16));
        Canvas.PolyBezier([P(6,14),P(9,6),P(15,6),P(18,14)]);
      end;
    ggLens:
      begin
        Canvas.RoundRect(S(3),S(5),S(22),S(20),S(9)-S(0),S(9)-S(0));
        Canvas.Polyline([P(7,13),P(12,8)]);
        Canvas.Polyline([P(10,15),P(15,10)]);
      end;
    ggHinge:
      begin
        Canvas.Polyline([P(2,8),P(8,8),P(8,17),P(2,17)]);
        Canvas.Polyline([P(22,8),P(16,8),P(16,17),P(22,17)]);
        Canvas.Ellipse(S(8),S(8),S(17),S(17));
        Canvas.Polyline([P(10,13),P(14,13)]);
      end;
    ggTemple:
      begin
        Canvas.Ellipse(S(2),S(6),S(6),S(10));
        Canvas.Polyline([P(6,8),P(17,8),P(21,13),P(21,18)]);
        Canvas.Polyline([P(4,13),P(12,13)]);
      end;
    ggTip:
      begin
        Canvas.Polyline([P(2,7),P(9,7)]);
        Canvas.PolyBezier([P(9,7),P(16,7),P(20,13),P(20,20)]);
        Canvas.PolyBezier([P(7,10),P(13,9),P(16,14),P(17,19)]);
        Canvas.Polyline([P(17,19),P(20,20)]);
      end;
    ggPad:
      begin
        Canvas.RoundRect(S(4),S(7),S(10),S(20),S(5)-S(0),S(5)-S(0));
        Canvas.RoundRect(S(15),S(7),S(21),S(20),S(5)-S(0),S(5)-S(0));
        Canvas.Polyline([P(10,9),P(12,5),P(15,9)]);
      end;
    ggColor:
      begin
        Canvas.Ellipse(S(3),S(4),S(22),S(21));
        Canvas.Ellipse(S(7),S(8),S(10),S(11));
        Canvas.Ellipse(S(13),S(7),S(16),S(10));
        Canvas.Ellipse(S(16),S(12),S(19),S(15));
        Canvas.Polyline([P(6,16),P(9,17),P(11,20)]);
      end;
  end;
end;

procedure BuildGlassesPageIcons(Images: TCustomImageList; ButtonSize: Integer);
var
  Icon: TBitmap;
  Group: TGlassesGroup;
begin
  Images.Clear;
  Images.Width := ButtonSize;
  Images.Height := ButtonSize;
  Icon := TBitmap.Create;
  try
    Icon.PixelFormat := pf24bit;
    Icon.SetSize(ButtonSize,ButtonSize);
    for Group := Low(TGlassesGroup) to High(TGlassesGroup) do
    begin
      Icon.Canvas.Brush.Style := bsSolid;
      Icon.Canvas.Brush.Color := MaskColor;
      Icon.Canvas.FillRect(Rect(0,0,ButtonSize,ButtonSize));
      DrawGlyph(Icon.Canvas,Group,ButtonSize);
      Images.AddMasked(Icon,MaskColor);
    end;
  finally
    Icon.Free;
  end;
end;

end.
