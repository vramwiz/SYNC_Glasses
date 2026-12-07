unit Glasses_PreviewGeometry;

// Copyright (c) 2026 VRAMの魔術師
// SPDX-License-Identifier: GPL-3.0-only
// 採取フレームの座標に眼鏡を投影し、合成と選択判定で同じ頂点を使う。

interface

uses System.Types, Glasses_Model, Glasses_ReferenceFrame, Glasses_Settings;

type
  TGlassesPreviewGeometry = record
  private
    FAligned: Boolean;           // 一つの採取フレームに対する位置合わせを再利用する。
    FScale, FOffsetX, FOffsetY: Double;
    FMirrored, FRenderLens: Boolean;
  public
    Parts: TArray<TGlassesMeshPart>; // XYは採取画像のピクセル、Zは手前が小さい。
    PartBounds: TArray<TRectF>;     // Partsと同じ添字の画像内の外接枠。
    Bounds: TRectF;                 // 全部品を囲む画像内の外接枠。
    // 採取画像と設定を借用し、現在の投影頂点を作り直す。
    procedure Prepare(const Scene: TGlassesPreviewScene; const Settings: TGlassesSettings);
    // Backgroundの画素をコピーして合成する。元のフレームは次の編集にも使う。
    function Composite(const Background: TGlassesReferenceFrame; Opacity: Double): TGlassesReferenceFrame;
    // 画像ピクセル座標からPartsの添字を返す。未選択は-1。
    function Hit(const Target: TPointF; Radius: Double): Integer;
  end;

implementation

uses System.Math, AviUtl2FilterTypes;

type
  TProjection = record
    Output: TOBJECT_IMAGE_PARAM;    // AviUtl2から借りた標準描画パラメータの控え。
    SinX, CosX, SinY, CosY, SinZ, CosZ: Double;
    Scale, OffsetX, OffsetY: Double; // 位置合わせ後の画像座標への倍率とオフセット。
  end;

function ProjectVertex(const V: TVertexColorNorm; const Projection: TProjection): TVertexColorNorm;
var
  X, Y, Z, RotY, RotZ, RotX: Double;
begin
  with Projection do
  begin
    X := (V.X-Output.CX)*Output.SX;
    Y := (V.Y-Output.CY)*Output.SY;
    Z := (V.Z-Output.CZ)*Output.SZ;
    RotY := Y*CosX-Z*SinX;
    RotZ := Y*SinX+Z*CosX;
    RotX := X*CosY+RotZ*SinY;
    Result := V;
    Result.X := (RotX*CosZ-RotY*SinZ+Output.X)*Scale+OffsetX;
    Result.Y := (RotX*SinZ+RotY*CosZ+Output.Y)*Scale+OffsetY;
    Result.Z := -X*SinY+RotZ*CosY;
  end;
end;

function EmptyBounds: TRectF;
begin
  Result := TRectF.Create(MaxSingle,MaxSingle,-MaxSingle,-MaxSingle);
end;

procedure IncludePoint(var Bounds: TRectF; X,Y: Single);
begin
  Bounds.Left := Min(Bounds.Left,X);
  Bounds.Top := Min(Bounds.Top,Y);
  Bounds.Right := Max(Bounds.Right,X);
  Bounds.Bottom := Max(Bounds.Bottom,Y);
end;

function CaptureDelta(const Scene: TGlassesPreviewScene; out Delta: TRect): Boolean;
var
  X, Y, I: Integer;
  Before, After: TPIXEL_RGBA;
begin
  Result := False;
  if not Scene.Camera or (Scene.Rendered.Width <> Scene.Background.Width) or
    (Scene.Rendered.Height <> Scene.Background.Height) or
    (Length(Scene.Rendered.Pixels) <> Length(Scene.Background.Pixels)) then Exit;

  Delta := Rect(Scene.Background.Width,Scene.Background.Height,-1,-1);
  for Y := 0 to Scene.Background.Height-1 do
    for X := 0 to Scene.Background.Width-1 do
    begin
      I := Y*Scene.Background.Width+X;
      Before := Scene.Background.Pixels[I];
      After := Scene.Rendered.Pixels[I];
      if Abs(Integer(Before.R)-After.R)+Abs(Integer(Before.G)-After.G)+
        Abs(Integer(Before.B)-After.B) < 28 then Continue;
      Delta.Left := Min(Delta.Left,X);
      Delta.Top := Min(Delta.Top,Y);
      Delta.Right := Max(Delta.Right,X);
      Delta.Bottom := Max(Delta.Bottom,Y);
    end;
  Result := (Delta.Width >= 5) and (Delta.Height >= 5);
end;

procedure AlignToCapturedGlasses(const Scene: TGlassesPreviewScene; var Projection: TProjection);
var
  Base: TGlassesModel;
  Part: TGlassesMeshPart;
  V, P: TVertexColorNorm;
  Delta: TRect;
  Original: TRectF;
begin
  // カメラの位置合わせは、ホストが描いた輪郭の差分を目安にする。
  if not CaptureDelta(Scene,Delta) then Exit;
  Original := EmptyBounds;
  Base := BuildGlasses(Scene.Settings);
  for Part in Base.Parts do
    for V in Part.Vertices do
    begin
      P := ProjectVertex(V,Projection);
      IncludePoint(Original,P.X,P.Y);
    end;
  if (Original.Width < 1) or (Original.Height < 1) then Exit;
  with Projection do
  begin
    Scale := EnsureRange(Min(Delta.Width/(Double(Original.Right)-Original.Left),
      Delta.Height/(Double(Original.Bottom)-Original.Top)),0.125,8);
    OffsetX := (Delta.Left+Delta.Right-(Double(Original.Left)+Original.Right-2*OffsetX)*Scale)/2;
    OffsetY := (Delta.Top+Delta.Bottom-(Double(Original.Top)+Original.Bottom-2*OffsetY)*Scale)/2;
  end;
end;

procedure TGlassesPreviewGeometry.Prepare(const Scene: TGlassesPreviewScene; const Settings: TGlassesSettings);
var
  Projection: TProjection;
  GeometrySettings: TGlassesSettings;
  PartIndex, I: Integer;
  Part: ^TGlassesMeshPart;
  PartBox: TRectF;
begin
  Projection.Output := Scene.Output;
  SinCos(DegToRad(Scene.Output.RX),Projection.SinX,Projection.CosX);
  SinCos(DegToRad(Scene.Output.RY),Projection.SinY,Projection.CosY);
  SinCos(DegToRad(Scene.Output.RZ),Projection.SinZ,Projection.CosZ);
  FMirrored := Scene.Output.SX*Scene.Output.SY*Scene.Output.SZ < 0;
  if not FAligned then
  begin
    Projection.Scale := 1;
    Projection.OffsetX := Scene.Background.Width/2;
    Projection.OffsetY := Scene.Background.Height/2;
    AlignToCapturedGlasses(Scene,Projection);
    FScale := Projection.Scale;
    FOffsetX := Projection.OffsetX;
    FOffsetY := Projection.OffsetY;
    FAligned := True;
  end
  else
  begin
    Projection.Scale := FScale;
    Projection.OffsetX := FOffsetX;
    Projection.OffsetY := FOffsetY;
  end;

  GeometrySettings := Settings;
  FRenderLens := GeometrySettings.Values[gtTransparency] < 100;
  // 完全に透明なレンズも、リムの内側から設定を選べる形だけは保持する。
  if not FRenderLens then GeometrySettings.Values[gtTransparency] := Tracks[gtTransparency].Initial;
  Parts := BuildGlasses(GeometrySettings).Parts;
  SetLength(PartBounds,Length(Parts));
  Bounds := EmptyBounds;
  for PartIndex := 0 to High(Parts) do
  begin
    Part := @Parts[PartIndex];
    PartBox := EmptyBounds;
    for I := 0 to High(Part^.Vertices) do
    begin
      Part^.Vertices[I] := ProjectVertex(Part^.Vertices[I],Projection);
      IncludePoint(PartBox,Part^.Vertices[I].X,Part^.Vertices[I].Y);
    end;
    PartBounds[PartIndex] := PartBox;
    IncludePoint(Bounds,PartBox.Left,PartBox.Top);
    IncludePoint(Bounds,PartBox.Right,PartBox.Bottom);
  end;
end;

function FacingArea(const A,B,C: TVertexColorNorm; Mirrored: Boolean): Double;
begin
  Result := (B.X-A.X)*(C.Y-A.Y)-(B.Y-A.Y)*(C.X-A.X);
  if (Abs(Result) < 1E-8) or ((Result < 0) <> Mirrored) then Result := 0;
end;

procedure RasterizeTriangle(var Frame: TGlassesReferenceFrame; var Depth: TArray<Single>;
  const A,B,C: TVertexColorNorm; Opacity: Double; Opaque, Mirrored: Boolean);
var
  Area, U, V, W, SampleX, SampleY, Z, Remaining: Double;
  Left, Top, Right, Bottom, X, Y, Index: Integer;
  Pixel: PPIXEL_RGBA;
begin
  Area := FacingArea(A,B,C,Mirrored);
  if Area = 0 then Exit;
  Left := Floor(EnsureRange(Min(A.X,Min(B.X,C.X)),0.0,Double(Frame.Width)));
  Top := Floor(EnsureRange(Min(A.Y,Min(B.Y,C.Y)),0.0,Double(Frame.Height)));
  Right := Ceil(EnsureRange(Max(A.X,Max(B.X,C.X)),0.0,Double(Frame.Width)))-1;
  Bottom := Ceil(EnsureRange(Max(A.Y,Max(B.Y,C.Y)),0.0,Double(Frame.Height)))-1;
  for Y := Top to Bottom do
    for X := Left to Right do
    begin
      SampleX := X+0.5-A.X;
      SampleY := Y+0.5-A.Y;
      U := (SampleX*(C.Y-A.Y)-SampleY*(C.X-A.X))/Area;
      V := ((B.X-A.X)*SampleY-(B.Y-A.Y)*SampleX)/Area;
      W := 1-U-V;
      if (U < 0) or (V < 0) or (W < 0) then Continue;
      Z := W*A.Z+U*B.Z+V*C.Z;
      Index := Y*Frame.Width+X;
      if Z >= Depth[Index] then Continue;
      if Opaque then Depth[Index] := Z;
      Pixel := @Frame.Pixels[Index];
      Remaining := 1-(W*A.A+U*B.A+V*C.A)*Opacity;
      Pixel^.R := EnsureRange(Round(Pixel^.R*Remaining+255*Opacity*(W*A.R+U*B.R+V*C.R)),0,255);
      Pixel^.G := EnsureRange(Round(Pixel^.G*Remaining+255*Opacity*(W*A.G+U*B.G+V*C.G)),0,255);
      Pixel^.B := EnsureRange(Round(Pixel^.B*Remaining+255*Opacity*(W*A.B+U*B.B+V*C.B)),0,255);
      Pixel^.A := 255;
    end;
end;

function TGlassesPreviewGeometry.Composite(const Background: TGlassesReferenceFrame;
  Opacity: Double): TGlassesReferenceFrame;
var
  Depth: TArray<Single>;
  Part: TGlassesMeshPart;
  I, Pass: Integer;
begin
  Result := Background;
  Result.Pixels := Copy(Background.Pixels);
  SetLength(Depth,Length(Result.Pixels));
  for I := 0 to High(Depth) do Depth[I] := MaxSingle;
  // レンズを後から重ね、深度判定には先に描いた不透明な部品を使う。
  for Pass := 0 to 1 do
    for Part in Parts do
    begin
      if ((Part.Kind = gpLens) <> (Pass = 1)) or ((Pass = 1) and not FRenderLens) then Continue;
      I := 0;
      while I < Length(Part.Vertices) do
      begin
        RasterizeTriangle(Result,Depth,Part.Vertices[I],Part.Vertices[I+1],
          Part.Vertices[I+2],Opacity,Pass = 0,FMirrored);
        Inc(I,3);
      end;
    end;
end;

function DistanceToEdge(X,Y: Double; const P,Q: TVertexColorNorm): Double;
var
  EdgeX, EdgeY, LengthSquared, Fraction: Double;
begin
  EdgeX := Q.X-P.X;
  EdgeY := Q.Y-P.Y;
  LengthSquared := Sqr(EdgeX)+Sqr(EdgeY);
  if LengthSquared = 0 then Exit(Sqr(X-P.X)+Sqr(Y-P.Y));
  Fraction := EnsureRange(((X-P.X)*EdgeX+(Y-P.Y)*EdgeY)/LengthSquared,0.0,1.0);
  Result := Sqr(X-P.X-Fraction*EdgeX)+Sqr(Y-P.Y-Fraction*EdgeY);
end;

function TGlassesPreviewGeometry.Hit(const Target: TPointF; Radius: Double): Integer;
var
  Box: TRectF;
  Limit, BestScore, BestZ, Area, U, V, W, Score, Z, X, Y, DX, DY: Double;
  PartIndex, I: Integer;
  Part: ^TGlassesMeshPart;
  A, B, C: TVertexColorNorm;
begin
  Result := -1;
  X := Target.X;
  Y := Target.Y;
  Limit := Sqr(Radius);
  BestScore := MaxDouble;
  BestZ := MaxDouble;
  for PartIndex := 0 to High(Parts) do
  begin
    Box := PartBounds[PartIndex];
    Box.Inflate(Radius,Radius);
    if not Box.Contains(Target) then Continue;
    Part := @Parts[PartIndex];
    I := 0;
    while I < Length(Part^.Vertices) do
    begin
      A := Part^.Vertices[I];
      B := Part^.Vertices[I+1];
      C := Part^.Vertices[I+2];
      Inc(I,3);
      Area := FacingArea(A,B,C,FMirrored);
      if Area = 0 then Continue;
      DX := X-A.X;
      DY := Y-A.Y;
      U := (DX*(C.Y-A.Y)-DY*(C.X-A.X))/Area;
      V := ((B.X-A.X)*DY-(B.Y-A.Y)*DX)/Area;
      W := 1-U-V;
      if (U >= 0) and (V >= 0) and (W >= 0) then
      begin
        Score := 0;
        Z := W*A.Z+U*B.Z+V*C.Z;
      end
      else
      begin
        Score := Min(DistanceToEdge(X,Y,A,B),Min(DistanceToEdge(X,Y,B,C),DistanceToEdge(X,Y,C,A)));
        if Score > Limit then Continue;
        Z := (A.Z+B.Z+C.Z)/3;
      end;
      // ほぼ透明なレンズより、近くに見える細い金具やリムを優先する。
      if (Part^.Kind = gpLens) and (A.A < 0.2) then Score := Score+Limit;
      if (Score < BestScore) or ((Score = BestScore) and (Z < BestZ)) then
      begin
        Result := PartIndex;
        BestScore := Score;
        BestZ := Z;
      end;
    end;
  end;
end;

end.
