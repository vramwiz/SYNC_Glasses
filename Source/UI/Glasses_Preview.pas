unit Glasses_Preview;

// Copyright (c) 2026 VRAMの魔術師
// SPDX-License-Identifier: GPL-3.0-only
// AviUtl2のフレームを表示し、眼鏡のメッシュを使って設定部位を選ぶ。

interface

uses
  Winapi.Messages, System.Classes, System.Types, Vcl.Controls, Vcl.Graphics, Glasses_ReferenceFrame,
  Glasses_Settings, Glasses_Model, Glasses_PreviewGeometry;

type
  TGlassesGroupEvent = procedure(Sender: TObject; Group: TGlassesGroup) of object;

  TGlassesPreview = class(TCustomControl)
  private
    FImage, FBuffer: TBitmap;
    FZoom: Double;
    FPan: TPointF;
    FDownPoint, FLastPoint: TPoint;
    FTrackingMouse, FPanning: Boolean;
    FDragButton: TMouseButton;
    FGeometry: TGlassesPreviewGeometry;
    FPicked: Boolean;
    FPickedPart: TGlassesPart;
    FPickedSide: TGlassesSide;
    FOnGroupSelected: TGlassesGroupEvent;
    function Px(Value: Integer): Integer;
    function HitPart(const Point: TPoint): Integer;
    procedure SelectPart(const Point: TPoint);
    procedure DrawSelection(const ImageBounds: TRectF);
    function GetImageBounds: TRectF;
    procedure ClampPan;
    procedure WMCaptureChanged(var Message: TMessage); message WM_CAPTURECHANGED;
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
    // 採取画像を所有するビットマップにコピーし、同じ寸法なら表示倍率を保つ。
    procedure SetReference(const Frame: TGlassesReferenceFrame);
    // 採取画像を借用し、画面が使う画像と選択用の投影頂点を更新する。
    procedure SetScene(const Scene: TGlassesPreviewScene; const Settings: TGlassesSettings;
      RenderDraft: Boolean);
    // ツールバーで他のページに移ったとき、以前の部位の矢印を消す。
    procedure UpdateGroup(Group: TGlassesGroup);
    // 左クリックで確定した設定ページを親画面へ通知する。
    property OnGroupSelected: TGlassesGroupEvent read FOnGroupSelected write FOnGroupSelected;
    // 表示できる画像を保持しているかを返す。
    function HasReference: Boolean;
  end;

implementation

uses
  System.Math, Winapi.Windows, AviUtl2FilterTypes, DarkThemeMetrics;

const
  PreviewBackground = TColor($00201E1C);
  PreviewBorder = TColor($00423E39);
  PreviewText = TColor($00A9A39D);
  MinZoom = 0.25;
  MaxZoom = 12.0;
  ArrowColor = TColor($00F2D77C);
  PartGroups: array[TGlassesPart] of TGlassesGroup =
    (ggBridge,ggLens,ggLens,ggHinge,ggHinge,ggTemple,ggTip,ggPad,ggPad);

{$POINTERMATH ON}

type
  PBitmapPixel = ^TRGBQuad;

constructor TGlassesPreview.Create(AOwner: TComponent);
begin
  inherited;
  ControlStyle := (ControlStyle+[csOpaque])-[csCaptureMouse];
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

procedure TGlassesPreview.SetScene(const Scene: TGlassesPreviewScene; const Settings: TGlassesSettings;
  RenderDraft: Boolean);
var
  Frame: TGlassesReferenceFrame;
  Opacity: Double;
begin
  Frame := Scene.Background;
  Opacity := EnsureRange(Scene.Output.Alpha,0.0,1.0);
  if (Length(Frame.Pixels) = 0) or (Opacity = 0) then
  begin
    FGeometry := Default(TGlassesPreviewGeometry);
    SetReference(Frame);
    Exit;
  end;

  FGeometry.Prepare(Scene,Settings);
  if not RenderDraft and (Scene.Rendered.Width = Frame.Width) and
    (Scene.Rendered.Height = Frame.Height) and (Length(Scene.Rendered.Pixels) = Length(Frame.Pixels)) then
    SetReference(Scene.Rendered)
  else
    SetReference(FGeometry.Composite(Frame,Opacity));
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

function TGlassesPreview.Px(Value: Integer): Integer;
begin
  Result := ScaleDarkThemeValue(Value,Font.PixelsPerInch);
end;

function TGlassesPreview.HitPart(const Point: TPoint): Integer;
var
  ImageBounds: TRectF;
  Scale: Double;
begin
  Result := -1;
  if (Length(FGeometry.Parts) = 0) or not HasReference then Exit;
  ImageBounds := GetImageBounds;
  if not ImageBounds.Contains(PointF(Point.X,Point.Y)) then Exit;
  Scale := ImageBounds.Width/FImage.Width;
  // つかめる余裕は画面上のピクセルで決め、拡大率に応じて画像座標に戻す。
  Result := FGeometry.Hit(PointF((Point.X-ImageBounds.Left)/Scale,(Point.Y-ImageBounds.Top)/Scale),
    Px(5)/Scale);
end;

procedure TGlassesPreview.SelectPart(const Point: TPoint);
var
  Index: Integer;
begin
  Index := HitPart(Point);
  FPicked := Index >= 0;
  if FPicked then
  begin
    FPickedPart := FGeometry.Parts[Index].Kind;
    FPickedSide := FGeometry.Parts[Index].Side;
    if Assigned(FOnGroupSelected) then FOnGroupSelected(Self,PartGroups[FPickedPart]);
  end;
  Invalidate;
end;

procedure TGlassesPreview.UpdateGroup(Group: TGlassesGroup);
begin
  if FPicked and (PartGroups[FPickedPart] <> Group) then
  begin
    FPicked := False;
    Invalidate;
  end;
end;

function ToClientBounds(const Bounds, ImageBounds: TRectF; Scale: Double): TRectF;
begin
  Result := TRectF.Create(ImageBounds.Left+Bounds.Left*Scale,ImageBounds.Top+Bounds.Top*Scale,
    ImageBounds.Left+Bounds.Right*Scale,ImageBounds.Top+Bounds.Bottom*Scale);
end;

procedure TGlassesPreview.DrawSelection(const ImageBounds: TRectF);
const
  Directions: array[0..3] of TPoint = ((X:-1;Y:0),(X:1;Y:0),(X:0;Y:-1),(X:0;Y:1));
var
  Scale, Distance, BestDistance: Double;
  VisibleArea, Selected, Outline: TRectF;
  Center, Tip, Tail, Wing1, Wing2, HeadBase: TPointF;
  Tips: array[0..3] of TPointF;
  Best: array[0..3] of TPoint;
  I, Gap, Margin, DX, DY: Integer;
begin
  if not FPicked then Exit;
  I := 0;
  while (I < Length(FGeometry.Parts)) and
    ((FGeometry.Parts[I].Kind <> FPickedPart) or (FGeometry.Parts[I].Side <> FPickedSide)) do Inc(I);
  if I = Length(FGeometry.Parts) then Exit;
  Scale := ImageBounds.Width/FImage.Width;
  Gap := Px(7);
  Margin := Px(4);
  VisibleArea := TRectF.Create(Margin,Margin,ClientWidth-Margin,ClientHeight-Margin);
  Selected := TRectF.Intersect(ToClientBounds(FGeometry.PartBounds[I],ImageBounds,Scale),VisibleArea);
  if Selected.IsEmpty then Exit;
  Center := Selected.CenterPoint;
  Outline := ToClientBounds(FGeometry.Bounds,ImageBounds,Scale);
  Tips[0] := PointF(Outline.Left-Gap,Center.Y);
  Tips[1] := PointF(Outline.Right+Gap,Center.Y);
  Tips[2] := PointF(Center.X,Outline.Top-Gap);
  Tips[3] := PointF(Center.X,Outline.Bottom+Gap);
  BestDistance := MaxDouble;
  // 眼鏡全体の外側で、選んだ部品に近く、画面に収まる位置を探す。
  for I := Low(Directions) to High(Directions) do
  begin
    Tip := Tips[I];
    DX := Directions[I].X;
    DY := Directions[I].Y;
    Tail := PointF(Tip.X+DX*Px(20),Tip.Y+DY*Px(20));
    HeadBase := PointF(Tip.X+DX*Px(8),Tip.Y+DY*Px(8));
    Wing1 := PointF(HeadBase.X+DY*Px(4),HeadBase.Y-DX*Px(4));
    Wing2 := PointF(HeadBase.X-DY*Px(4),HeadBase.Y+DX*Px(4));
    if not VisibleArea.Contains(Tip) or not VisibleArea.Contains(Tail) or
      not VisibleArea.Contains(Wing1) or not VisibleArea.Contains(Wing2) then Continue;
    Distance := Sqr(Tip.X-Center.X)+Sqr(Tip.Y-Center.Y);
    if Distance >= BestDistance then Continue;
    BestDistance := Distance;
    Best[0] := Point(Round(Tip.X),Round(Tip.Y));
    Best[1] := Point(Round(Tail.X),Round(Tail.Y));
    Best[2] := Point(Round(Wing1.X),Round(Wing1.Y));
    Best[3] := Point(Round(Wing2.X),Round(Wing2.Y));
  end;
  if BestDistance = MaxDouble then Exit;

  with FBuffer.Canvas do
  begin
    Pen.Color := PreviewBackground;
    Pen.Width := Px(4);
    Polyline([Best[1],Best[0]]);
    Pen.Color := ArrowColor;
    Pen.Width := Px(2);
    Polyline([Best[1],Best[0]]);
    Pen.Color := PreviewBackground;
    Pen.Width := Px(1);
    Brush.Color := ArrowColor;
    Polygon([Best[0],Best[2],Best[3]]);
  end;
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
  if FTrackingMouse or not HasReference or not (Button in [mbLeft,mbMiddle]) then Exit;
  SetFocus;
  FTrackingMouse := True;
  FDragButton := Button;
  FPanning := Button = mbMiddle;
  FDownPoint := Point(X,Y);
  FLastPoint := FDownPoint;
  MouseCapture := True;
  if FPanning then Cursor := crSizeAll;
end;

procedure TGlassesPreview.MouseMove(Shift: TShiftState; X,Y: Integer);
begin
  inherited;
  if not FTrackingMouse or not MouseCapture or (Shift*[ssLeft,ssMiddle] = []) then Exit;
  if not FPanning then
  begin
    if Max(Abs(X-FDownPoint.X),Abs(Y-FDownPoint.Y)) < Px(4) then Exit;
    FPanning := True;
    Cursor := crSizeAll;
  end;
  FPan.X := FPan.X+X-FLastPoint.X;
  FPan.Y := FPan.Y+Y-FLastPoint.Y;
  FLastPoint := Point(X,Y);
  ClampPan;
  Invalidate;
end;

procedure TGlassesPreview.MouseUp(Button: TMouseButton; Shift: TShiftState; X,Y: Integer);
var
  Clicked: Boolean;
begin
  inherited;
  if not FTrackingMouse or (Button <> FDragButton) then Exit;
  Clicked := (Button = mbLeft) and not FPanning and
    (Max(Abs(X-FDownPoint.X),Abs(Y-FDownPoint.Y)) < Px(4)) and PtInRect(ClientRect,Point(X,Y));
  FTrackingMouse := False;
  FPanning := False;
  MouseCapture := False;
  if HasReference then Cursor := crHandPoint;
  if Clicked then SelectPart(Point(X,Y));
end;

procedure TGlassesPreview.WMCaptureChanged(var Message: TMessage);
begin
  inherited;
  FTrackingMouse := False;
  FPanning := False;
  if HasReference then Cursor := crHandPoint;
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
    DrawSelection(ImageBounds);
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
