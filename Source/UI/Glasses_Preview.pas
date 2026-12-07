unit Glasses_Preview;

// Copyright (c) 2026 VRAMの魔術師
// SPDX-License-Identifier: GPL-3.0-only
// AviUtl2で描画済みのフレームを表示する。ホイールはカーソル位置を中心に拡大し、ドラッグで表示位置を移動する。

interface

uses
  System.Classes, System.Types, Vcl.Controls, Vcl.Graphics, Glasses_ReferenceFrame;

type
  TGlassesPreview = class(TCustomControl)
  private
    FImage, FBuffer: TBitmap;
    FZoom: Double;
    FPan: TPointF;
    FLastPoint: TPoint;
    function GetImageBounds: TRectF;
    procedure ClampPan;
  protected
    procedure Paint; override;
    procedure Resize; override;
    function DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean; override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X,Y: Integer); override;
    procedure MouseMove(Shift: TShiftState; X,Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X,Y: Integer); override;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
    procedure SetReference(const Frame: TGlassesReferenceFrame);
    function HasReference: Boolean;
  end;

implementation

uses
  System.Math, Winapi.Windows, AviUtl2FilterTypes;

const
  PreviewBackground = TColor($00201E1C);
  PreviewBorder = TColor($00423E39);
  PreviewText = TColor($00A9A39D);
  MinZoom = 0.25;
  MaxZoom = 12.0;

{$POINTERMATH ON}

type
  PBitmapPixel = ^TRGBQuad;

constructor TGlassesPreview.Create(AOwner: TComponent);
begin
  inherited;
  ControlStyle := ControlStyle+[csOpaque];
  TabStop := True;
  FImage := Vcl.Graphics.TBitmap.Create;
  FImage.PixelFormat := pf32bit;
  FBuffer := Vcl.Graphics.TBitmap.Create;
  FBuffer.PixelFormat := pf32bit;
  FZoom := 1;
end;

destructor TGlassesPreview.Destroy;
begin
  FBuffer.Free;
  FImage.Free;
  inherited;
end;

function TGlassesPreview.HasReference: Boolean;
begin
  Result := Assigned(FImage) and not FImage.Empty;
end;

procedure TGlassesPreview.SetReference(const Frame: TGlassesReferenceFrame);
var
  X,Y: Integer;
  Row: PBitmapPixel;
  Source: PPIXEL_RGBA;
begin
  if (Frame.Width <= 0) or (Frame.Height <= 0) or
    (Length(Frame.Pixels) <> Int64(Frame.Width)*Frame.Height) then Exit;
  if (FImage.Width <> Frame.Width) or (FImage.Height <> Frame.Height) then
  begin
    FImage.SetSize(Frame.Width,Frame.Height);
    FZoom := 1;
    FPan := PointF(0,0);
  end;
  Source := @Frame.Pixels[0];
  for Y := 0 to Frame.Height-1 do
  begin
    Row := FImage.ScanLine[Y];
    for X := 0 to Frame.Width-1 do
    begin
      Row[X].rgbRed := Source^.R;
      Row[X].rgbGreen := Source^.G;
      Row[X].rgbBlue := Source^.B;
      Row[X].rgbReserved := 0;
      Inc(Source);
    end;
  end;
  Cursor := crHandPoint;
  Invalidate;
end;

function TGlassesPreview.GetImageBounds: TRectF;
var
  Fit, W, H: Single;
begin
  Fit := Min(Max(1,ClientWidth-2)/FImage.Width,Max(1,ClientHeight-2)/FImage.Height)*FZoom;
  W := FImage.Width*Fit;
  H := FImage.Height*Fit;
  Result := TRectF.Create((ClientWidth-W)/2+FPan.X,(ClientHeight-H)/2+FPan.Y,
    (ClientWidth+W)/2+FPan.X,(ClientHeight+H)/2+FPan.Y);
end;

procedure TGlassesPreview.ClampPan;
var
  Bounds: TRectF;
  LimitX, LimitY: Single;
begin
  if not HasReference then Exit;
  Bounds := GetImageBounds;
  // 拡大時は画像端まで移動でき、縮小時は画像が見える範囲内に留める。
  LimitX := Max(0,(Bounds.Width-ClientWidth)/2)+0.35*Min(Bounds.Width,ClientWidth);
  LimitY := Max(0,(Bounds.Height-ClientHeight)/2)+0.35*Min(Bounds.Height,ClientHeight);
  FPan.X := EnsureRange(FPan.X,-LimitX,LimitX);
  FPan.Y := EnsureRange(FPan.Y,-LimitY,LimitY);
end;

procedure TGlassesPreview.Resize;
begin
  inherited;
  ClampPan;
  Invalidate;
end;

function TGlassesPreview.DoMouseWheel(Shift: TShiftState; WheelDelta: Integer;
  MousePos: TPoint): Boolean;
var
  Local: TPoint;
  Before, After: TRectF;
  FractionX, FractionY: Single;
begin
  if not HasReference then Exit(inherited);
  Local := ScreenToClient(MousePos);
  if not PtInRect(ClientRect,Local) then Exit(inherited);
  Before := GetImageBounds;
  FractionX := (Local.X-Before.Left)/Before.Width;
  FractionY := (Local.Y-Before.Top)/Before.Height;
  FZoom := EnsureRange(FZoom*Power(1.20,WheelDelta/WHEEL_DELTA),MinZoom,MaxZoom);
  After := GetImageBounds;
  FPan.X := FPan.X+Local.X-(After.Left+FractionX*After.Width);
  FPan.Y := FPan.Y+Local.Y-(After.Top+FractionY*After.Height);
  ClampPan;
  Invalidate;
  Result := True;
end;

procedure TGlassesPreview.MouseDown(Button: TMouseButton; Shift: TShiftState; X,Y: Integer);
begin
  inherited;
  if not HasReference or not (Button in [mbLeft,mbMiddle]) then Exit;
  SetFocus;
  FLastPoint := Point(X,Y);
  MouseCapture := True;
  Cursor := crSizeAll;
end;

procedure TGlassesPreview.MouseMove(Shift: TShiftState; X,Y: Integer);
begin
  inherited;
  if not MouseCapture or (Shift*[ssLeft,ssMiddle] = []) then Exit;
  FPan.X := FPan.X+X-FLastPoint.X;
  FPan.Y := FPan.Y+Y-FLastPoint.Y;
  FLastPoint := Point(X,Y);
  ClampPan;
  Invalidate;
end;

procedure TGlassesPreview.MouseUp(Button: TMouseButton; Shift: TShiftState; X,Y: Integer);
begin
  inherited;
  if Button in [mbLeft,mbMiddle] then
  begin
    MouseCapture := False;
    if HasReference then Cursor := crHandPoint;
  end;
end;

procedure TGlassesPreview.Paint;
var
  Bounds: TRect;
  ImageBounds: TRectF;
  PreviousMode: Integer;
  MessageText: string;
begin
  if (ClientWidth <= 0) or (ClientHeight <= 0) then Exit;
  FBuffer.SetSize(ClientWidth,ClientHeight);
  FBuffer.Canvas.Brush.Color := PreviewBackground;
  FBuffer.Canvas.FillRect(ClientRect);
  if HasReference then
  begin
    ImageBounds := GetImageBounds;
    Bounds := Rect(Round(ImageBounds.Left),Round(ImageBounds.Top),
      Round(ImageBounds.Right),Round(ImageBounds.Bottom));
    PreviousMode := SetStretchBltMode(FBuffer.Canvas.Handle,HALFTONE);
    SetBrushOrgEx(FBuffer.Canvas.Handle,0,0,nil);
    StretchBlt(FBuffer.Canvas.Handle,Bounds.Left,Bounds.Top,Bounds.Width,Bounds.Height,
      FImage.Canvas.Handle,0,0,FImage.Width,FImage.Height,SRCCOPY);
    SetStretchBltMode(FBuffer.Canvas.Handle,PreviousMode);
  end
  else
  begin
    MessageText := 'AviUtl2のプレビュー画像を取得できませんでした';
    FBuffer.Canvas.Font.Assign(Font);
    FBuffer.Canvas.Font.Color := PreviewText;
    SetBkMode(FBuffer.Canvas.Handle,TRANSPARENT);
    Bounds := ClientRect;
    DrawText(FBuffer.Canvas.Handle,PWideChar(MessageText),Length(MessageText),Bounds,
      DT_CENTER or DT_VCENTER or DT_SINGLELINE or DT_END_ELLIPSIS);
  end;
  FBuffer.Canvas.Brush.Color := PreviewBorder;
  FBuffer.Canvas.FrameRect(ClientRect);
  Canvas.Draw(0,0,FBuffer);
end;

end.
