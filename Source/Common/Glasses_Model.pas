unit Glasses_Model;

// Copyright (c) 2026 VRAMの魔術師
// SPDX-License-Identifier: GPL-3.0-only
// ブリッジを起点に、左右の接続点と部品ごとのメッシュを計算する。

interface

uses AviUtl2FilterTypes, Glasses_Settings, Glasses_Mesh;

type
  TGlassesSide = (gsLeft, gsRight);
  TGlassesPart = (gpBridge, gpLens, gpRim, gpEndpiece, gpHinge, gpTemple,
    gpTip, gpPad, gpPadArm, gpLensMount);
  TGlassesMeshPart = record
    Kind: TGlassesPart;                // 描画順と専用画面の部位選択に使う。
    Side: TGlassesSide;                // 同じ部品の左右を識別する。
    HasTransparency: Boolean;        // 一部でも半透明なら透明部品として合成する。
    Vertices: TArray<TVertexColorNorm>; // 法線付き三角形の頂点列。
  end;
  TGlassesModel = record
    Parts: TArray<TGlassesMeshPart>;  // 部品ごとのメッシュを保持する。
    AnchorWidth, AnchorHeight: Integer; // AviUtl2の選択枠の寸法。
  end;

// 設定値から部品の接続点を再計算し、描画とプレビューが共有するメッシュを返す。
function BuildGlasses(const Settings: TGlassesSettings): TGlassesModel;

implementation

uses System.Math;

const
  // 各部位の調整値を保ったまま、立ち絵に合わせる基準寸法を決める。
  ModelScale = 3;
  ContourCount = 64;
  ProfilePointCount = 8;
  NasalIndex = 36;
  OuterIndex = 60;
  BridgeSide: array[TGlassesSide] of Integer = (-1,1);
  DepthAxis: TVec3 = (X:0; Y:0; Z:1);

type
  TLensContour = array[0..ContourCount-1] of TVec3;
  TLensProfile = array[0..ProfilePointCount-1] of TVec3;
  TSweepPath = TArray<TCrossSection>;
  TSideLayout = record
    Contour: TLensContour;
    RimCenter, BridgeMount, OuterMount, PadMount, Hinge, Lateral, LensDown: TVec3;
    Endpiece, Temple, Tip: TSweepPath;
    HingeShift: Single;
  end;

const
  // 右レンズの輪郭を外側から下、鼻側、上の順にたどる。左は組み立て時に鏡像にする。
  LensProfiles: array[glFox..glHexagon] of TLensProfile = (
    // フォックスは目尻側の上端を高く尖らせる。
    ((X:0.90; Y:-0.62; Z:0), (X:0.62; Y:0.12; Z:0), (X:0.13; Y:0.88; Z:0), (X:-0.55; Y:1.00; Z:0),
     (X:-0.97; Y:0.63; Z:0), (X:-0.93; Y:-0.12; Z:0), (X:-0.45; Y:-0.42; Z:0), (X:1.00; Y:-1.00; Z:0)),
    // ティアドロップは下側を鼻寄りへふくらませる。
    ((X:1.00; Y:-0.40; Z:0), (X:0.72; Y:0.26; Z:0), (X:0.10; Y:0.95; Z:0), (X:-0.48; Y:1.00; Z:0),
     (X:-0.88; Y:0.50; Z:0), (X:-1.00; Y:-0.37; Z:0), (X:-0.65; Y:-0.91; Z:0), (X:0.64; Y:-0.92; Z:0)),
    // ヘキサゴンは上下の直線を中点で分け、六つの角を作る。
    ((X:1.00; Y:0.00; Z:0), (X:0.52; Y:1.00; Z:0), (X:0.00; Y:1.00; Z:0), (X:-0.52; Y:1.00; Z:0),
     (X:-1.00; Y:0.00; Z:0), (X:-0.52; Y:-1.00; Z:0), (X:0.00; Y:-1.00; Z:0), (X:0.52; Y:-1.00; Z:0)));
  ProfileRoundMin: array[glFox..glHexagon] of Single = (0.12,0.32,0.05);
  ProfileRoundMax: array[glFox..glHexagon] of Single = (0.30,0.49,0.17);

procedure ShiftPath(var Path: TSweepPath; Amount: Single);
var
  I: Integer;
begin
  for I := 0 to High(Path) do
    Path[I].Center.Z := Path[I].Center.Z+Amount;
end;

function TempleDirection(Sign: Integer; Yaw, Pitch: Double): TVec3;
begin
  Result := Vec(Sign*Sin(Yaw)*Cos(Pitch),Sin(Pitch),Cos(Yaw)*Cos(Pitch));
end;

procedure BuildArm(const Settings: TGlassesSettings; Yaw, Pitch: Double;
  Sign: Integer; var Layout: TSideLayout);
const
  TipSegments = 18;
var
  I: Integer;
  P, Forward, Down, Tangent: TVec3;
  T, Start, Bend, Angle, StepLength, Radius, TipRadius, Taper: Double;
begin
  Forward := TempleDirection(Sign,Yaw,Pitch);
  Down := Vec(-Sign*Sin(Yaw)*Sin(Pitch),Cos(Pitch),-Cos(Yaw)*Sin(Pitch));
  Layout.Lateral := Normalize(Cross(Forward,Down));
  Radius := Settings.Values[gtTempleThickness]*0.5;
  SetLength(Layout.Temple,3);
  Layout.Temple[0] := Section(Layout.Hinge,Radius*0.70,Radius);
  P := Add(Layout.Hinge,Scale(Forward,Settings.Values[gtTempleLength]*0.18));
  Layout.Temple[1] := Section(P,Radius*0.68,Radius*0.95);
  P := Add(Layout.Hinge,Scale(Forward,Settings.Values[gtTempleLength]));
  Layout.Temple[2] := Section(P,Radius*0.58,Radius*0.74);

  TipRadius := Settings.Values[gtTipThickness]*0.5;
  Start := Settings.Values[gtTipStart]/100;
  Bend := DegToRad(Settings.Values[gtTipBend]);
  StepLength := Settings.Values[gtTipLength]/TipSegments;
  SetLength(Layout.Tip,TipSegments+1);
  Layout.Tip[0] := Layout.Temple[2];
  for I := 1 to TipSegments do
  begin
    T := (I-0.5)/TipSegments;
    Angle := Bend*EnsureRange((T-Start)/(1-Start),0.0,1.0);
    Tangent := Add(Scale(Forward,Cos(Angle)),Scale(Down,Sin(Angle)));
    P := Add(P,Scale(Tangent,StepLength));
    // 丸い末端へ絞り、接続側はテンプルと同じ断面から始める。
    Taper := Sqrt(1-Sqr(Max(0.0,(I/TipSegments-0.78)/0.225)));
    Layout.Tip[I] := Section(P,
      (Radius*0.58+(TipRadius*0.72-Radius*0.58)*Min(1,I/4))*Taper,
      (Radius*0.74+(TipRadius-Radius*0.74)*Min(1,I/4))*Taper);
  end;
end;

function ContourPoint(T, Width, Height, Exponent: Double): TVec3;
var
  C, S: Double;
begin
  SinCos(T,S,C);
  Result := Vec(Sign(C)*Power(Abs(C),Exponent)*Width/2,
    Sign(S)*Power(Abs(S),Exponent)*Height/2,0);
end;

procedure BuildProfileContour(const Settings: TGlassesSettings; out Contour: TLensContour);
const
  SamplesPerCorner = ContourCount div ProfilePointCount;
  CurveSamples = SamplesPerCorner div 2;
var
  Profile: TLensProfile;
  Lens: glFox..glHexagon;
  I, Corner, Sample: Integer;
  BeforeCorner, AtCorner, AfterCorner, Entry, ExitPoint, P: TVec3;
  Rounding, T, MinX, MinY, MaxX, MaxY, ScaleX, ScaleY: Single;

  function Interpolate(const A, B: TVec3; Amount: Single): TVec3;
  begin
    Result := Add(A,Scale(Subtract(B,A),Amount));
  end;

begin
  Lens := Settings.Lens;
  Profile := LensProfiles[Lens];
  Rounding := ProfileRoundMin[Lens]+
    (ProfileRoundMax[Lens]-ProfileRoundMin[Lens])*Settings.Values[gtLensShape]/100;
  MinX := MaxSingle;
  MinY := MaxSingle;
  MaxX := -MaxSingle;
  MaxY := -MaxSingle;
  for I := Low(Contour) to High(Contour) do
  begin
    // 曲線の中点を頂点の番号に合わせ、上下リムと接合部が同じ区間を参照できるようにする。
    Corner := ((I+CurveSamples div 2) div SamplesPerCorner) mod Length(Profile);
    Sample := (I+CurveSamples div 2) mod SamplesPerCorner;
    AtCorner := Profile[Corner];
    BeforeCorner := Profile[(Corner+High(Profile)) mod Length(Profile)];
    AfterCorner := Profile[(Corner+1) mod Length(Profile)];
    Entry := Interpolate(AtCorner,BeforeCorner,Rounding);
    ExitPoint := Interpolate(AtCorner,AfterCorner,Rounding);
    if Sample < CurveSamples then
    begin
      T := Sample/CurveSamples;
      P := Interpolate(Interpolate(Entry,AtCorner,T),Interpolate(AtCorner,ExitPoint,T),T);
    end
    else
      P := Interpolate(ExitPoint,Interpolate(AfterCorner,AtCorner,Rounding),
        (Sample-CurveSamples)/(SamplesPerCorner-CurveSamples));
    Contour[I] := P;
    MinX := Min(MinX,P.X);
    MinY := Min(MinY,P.Y);
    MaxX := Max(MaxX,P.X);
    MaxY := Max(MaxY,P.Y);
  end;
  // 丸めた後の外寸を使い、レンズ幅と高さが設定値どおりになるようにする。
  ScaleX := Settings.Values[gtLensWidth]/(MaxX-MinX);
  ScaleY := Settings.Values[gtLensHeight]/(MaxY-MinY);
  for I := Low(Contour) to High(Contour) do
    Contour[I] := Vec(Contour[I].X*ScaleX,Contour[I].Y*ScaleY,0);
end;

procedure BuildLensContour(const Settings: TGlassesSettings; out Contour: TLensContour);
var
  I: Integer;
  LensHeight, Exponent: Double;
begin
  if Settings.Lens in [glFox..glHexagon] then
  begin
    BuildProfileContour(Settings,Contour);
    Exit;
  end;

  LensHeight := Settings.Values[gtLensHeight];
  if Settings.Lens = glRound then
  begin
    // 保存値を共有したまま、初期値では真円になる高さと丸みを使う。
    LensHeight := LensHeight+(Tracks[gtLensWidth].Initial-Tracks[gtLensHeight].Initial);
    Exponent := 1+(Settings.Values[gtLensShape]-Tracks[gtLensShape].Initial)*0.004;
  end
  else
    Exponent := 0.46+0.54*Settings.Values[gtLensShape]/100;
  for I := Low(Contour) to High(Contour) do
    Contour[I] := ContourPoint(2*Pi*I/ContourCount,Settings.Values[gtLensWidth],LensHeight,Exponent);
end;

procedure BuildSide(const Settings: TGlassesSettings; Side: TGlassesSide;
  FrontZ, Yaw, Pitch, EndDepth: Double; out Layout: TSideLayout);
var
  Sign, I, PadIndex: Integer;
  P, Nasal, Pivot: TVec3;
  TiltS, TiltC, EndRadius, EndLength: Double;

  function Place(const Local: TVec3): TVec3;
  var
    X, Y: Double;
  begin
    X := Local.X-Nasal.X;
    Y := Local.Y-Nasal.Y;
    Result := Add(Pivot,Vec(Sign*(X*TiltC-Y*TiltS),X*TiltS+Y*TiltC,0));
  end;

begin
  Layout := Default(TSideLayout);
  Sign := BridgeSide[Side];
  BuildLensContour(Settings,Layout.Contour);
  SinCos(DegToRad(Settings.Values[gtRimAngle]),TiltS,TiltC);
  Layout.LensDown := Vec(-Sign*TiltS,TiltC,0);
  PadIndex := NasalIndex-8;
  // クリングスの付け根を上側リム、または縁なしの留め具へ移す。
  case Settings.Rim of
    grHalf: PadIndex := NasalIndex-2;
    grRimless: PadIndex := NasalIndex;
  end;
  Nasal := Layout.Contour[NasalIndex];
  Pivot := Vec(Sign*Settings.Values[gtBridgeWidth]/2,0,FrontZ);
  Layout.RimCenter := Place(Vec(0,0,0));
  for I := 0 to High(Layout.Contour) do
    Layout.Contour[I] := Place(Layout.Contour[I]);
  Layout.BridgeMount := Layout.Contour[NasalIndex];
  Layout.OuterMount := Layout.Contour[OuterIndex];
  Layout.PadMount := Layout.Contour[PadIndex];

  // 接合点はリムに追従し、それ以降はリムの回転を持たない水平の座標系を使う。
  EndLength := Settings.Values[gtEndpieceLength];
  EndRadius := Settings.Values[gtEndpieceThickness]*0.5;
  P := Add(Layout.OuterMount,Vec(Sign*EndLength*0.42,0,EndDepth*0.24));
  Layout.Hinge := Add(Layout.OuterMount,Vec(Sign*EndLength*0.63,0,EndDepth));
  Layout.Endpiece := [
    Section(Layout.OuterMount,EndRadius,EndRadius*0.84),
    Section(P,EndRadius,EndRadius*0.82),
    Section(Layout.Hinge,EndRadius*0.82,EndRadius*0.68)];
  BuildArm(Settings,Yaw,Pitch,Sign,Layout);
end;

procedure DepthInterval(const A, B: TVec3; MinX, MaxX: Single; out MinZ, MaxZ: Single);
var
  Z1, Z2: Single;
begin
  if Abs(A.X-B.X) < 1E-5 then
  begin
    Z1 := A.Z;
    Z2 := B.Z;
  end
  else
  begin
    Z1 := A.Z+(B.Z-A.Z)*EnsureRange((MinX-A.X)/(B.X-A.X),0.0,1.0);
    Z2 := A.Z+(B.Z-A.Z)*EnsureRange((MaxX-A.X)/(B.X-A.X),0.0,1.0);
  end;
  MinZ := Min(Z1,Z2);
  MaxZ := Max(Z1,Z2);
end;

function FoldClearance(const A, B: TSweepPath): Single;
var
  I, J: Integer;
  A0,A1,B0,B1: TVec3;
  AMinX,AMaxX,BMinX,BMaxX,MinZ,MaxZ,DepthA,DepthB,Reach,Gap,Margin: Single;
begin
  Result := 0;
  for I := 1 to High(A) do
  begin
    A0 := A[I-1].Center;
    A1 := A[I].Center;
    AMinX := Min(A0.X,A1.X);
    AMaxX := Max(A0.X,A1.X);
    for J := 1 to High(B) do
    begin
      B0 := B[J-1].Center;
      B1 := B[J].Center;
      BMinX := Min(B0.X,B1.X);
      BMaxX := Max(B0.X,B1.X);
      Reach := Max(Max(A[I-1].RadiusU,A[I-1].RadiusV),Max(A[I].RadiusU,A[I].RadiusV))+
        Max(Max(B[J-1].RadiusU,B[J-1].RadiusV),Max(B[J].RadiusU,B[J].RadiusV));
      Gap := Max(Max(BMinX-AMaxX,AMinX-BMaxX),
        Max(Min(B0.Y,B1.Y)-Max(A0.Y,A1.Y),Min(A0.Y,A1.Y)-Max(B0.Y,B1.Y)));
      Margin := Reach+1.25;
      if Gap >= Margin then Continue;
      DepthInterval(A0,A1,BMinX-Margin,BMaxX+Margin,MinZ,DepthA);
      DepthInterval(B0,B1,AMinX-Margin,AMaxX+Margin,DepthB,MaxZ);
      Result := Max(Result,(DepthA-DepthB+Margin)*EnsureRange((Margin-Gap)/1.25,0.0,1.0));
    end;
  end;
end;

procedure SeparateFoldedArms(const Left: TSideLayout; var Right: TSideLayout);
var
  Clearance: Single;
begin
  // 左右の投影が近接する範囲の断面を比較し、右の丁番の可動側を奥へ逃がす。
  Clearance := Max(Max(FoldClearance(Left.Temple,Right.Temple),FoldClearance(Left.Tip,Right.Tip)),
    Max(FoldClearance(Left.Temple,Right.Tip),FoldClearance(Left.Tip,Right.Temple)));
  Right.HingeShift := Clearance;
  ShiftPath(Right.Temple,Clearance);
  ShiftPath(Right.Tip,Clearance);
end;

procedure MakeRim(var Builder: TGlassesMeshBuilder; const Contour: TLensContour;
  Rim: TGlassesRim; Radius: Single);
var
  Path: array[0..ContourCount-1] of TCrossSection;
  StartIndex, Count, I: Integer;
begin
  StartIndex := 0;
  Count := ContourCount;
  // 輪郭の順序は外側、下、鼻側、上。下側リムは左右の接合点まで回り込む。
  case Rim of
    grHalf:
      begin
        StartIndex := ContourCount div 2;
        Count := ContourCount div 2+1;
      end;
    grUnder:
      begin
        StartIndex := OuterIndex;
        Count := ContourCount-OuterIndex+NasalIndex+1;
      end;
  end;
  for I := 0 to Count-1 do
    Path[I] := Section(Contour[(StartIndex+I) mod ContourCount],Radius*0.86,Radius);
  Builder.Sweep(Slice(Path,Count),DepthAxis,Rim = grFull);
end;

procedure MakeLensMount(var Builder: TGlassesMeshBuilder; const Contact, LensCenter: TVec3;
  RimRadius, LensThickness: Single);
var
  Inset: TVec3;
  Radius, Depth: Single;
begin
  // レンズの縁から内側へ金具を伸ばし、表裏を通る留め具で固定する。
  Radius := EnsureRange(RimRadius*0.6,0.6,1.8);
  Inset := Add(Contact,Scale(Subtract(LensCenter,Contact),0.09));
  Depth := LensThickness*1.3+Radius*0.4;
  Builder.Sweep([Section(Contact,Radius,Radius*0.78),
    Section(Inset,Radius,Radius*0.78)],DepthAxis,False);
  Builder.Sweep([Section(Add(Inset,Vec(0,0,-Depth)),Radius,Radius),
    Section(Add(Inset,Vec(0,0,Depth)),Radius,Radius)],Vec(0,1,0),False);
end;

procedure MakeLens(var Builder: TGlassesMeshBuilder; const Layout: TSideLayout;
  Thickness: Single);
const
  Middle = 0.64;
var
  I, J, Face: Integer;
  Edge, Interior: array[0..1,0..ContourCount-1] of TSurfaceVertex;
  Center: TSurfaceVertex;
  Delta, P, N: TVec3;
  Sign, Curve: Single;
begin
  Curve := Thickness*0.30;
  for Face := 0 to 1 do
  begin
    Sign := Face*2-1;
    Center := Surface(Add(Layout.RimCenter,Vec(0,0,Sign*(Thickness+Curve))),
      Vec(0,0,Sign));
    for I := 0 to High(Layout.Contour) do
    begin
      P := Layout.Contour[I];
      Delta := Subtract(P,Layout.RimCenter);
      N := Normalize(Vec(Delta.X*0.0015,Delta.Y*0.0015,Sign));
      Edge[Face,I] := Surface(Add(P,Vec(0,0,Sign*Thickness)),N);
      P := Add(Layout.RimCenter,Scale(Delta,Middle));
      Interior[Face,I] := Surface(Add(P,Vec(0,0,Sign*(Thickness+Curve*(1-Sqr(Middle))))),
        Normalize(Vec(N.X*Middle,N.Y*Middle,Sign)));
    end;
    for I := 0 to High(Layout.Contour) do
    begin
      J := (I+1) mod ContourCount;
      Builder.Triangle(Center,Interior[Face,I],Interior[Face,J]);
      Builder.Quad(Interior[Face,I],Edge[Face,I],Edge[Face,J],Interior[Face,J]);
    end;
  end;
  for I := 0 to High(Layout.Contour) do
  begin
    J := (I+1) mod ContourCount;
    N := Normalize(Subtract(Layout.Contour[I],Layout.RimCenter));
    P := Normalize(Subtract(Layout.Contour[J],Layout.RimCenter));
    Builder.Quad(Surface(Edge[0,I].Position,N),Surface(Edge[0,J].Position,P),
      Surface(Edge[1,J].Position,P),Surface(Edge[1,I].Position,N));
  end;
end;

procedure ApplyLensGradient(var Vertices: TArray<TVertexColorNorm>; const Layout: TSideLayout;
  TopOpacity, BottomOpacity: Double);
var
  I: Integer;
  P: TVec3;
  Height, Top, Bottom, Fraction, Opacity: Single;
begin
  Top := MaxSingle;
  Bottom := -MaxSingle;
  // 画像内のYではなく、傾いたレンズに沿った軸で実際の縁の上下端を求める。
  for P in Layout.Contour do
  begin
    Height := Dot(P,Layout.LensDown);
    Top := Min(Top,Height);
    Bottom := Max(Bottom,Height);
  end;
  for I := 0 to High(Vertices) do
    with Vertices[I] do
    begin
      Height := Dot(Vec(X,Y,Z),Layout.LensDown);
      Fraction := EnsureRange((Height-Top)/(Bottom-Top),0.0,1.0);
      Opacity := TopOpacity+(BottomOpacity-TopOpacity)*Fraction;
      // DrawPolyとプレビュー合成の両方へ、乗算済みの頂点色を渡す。
      R := R*Opacity;
      G := G*Opacity;
      B := B*Opacity;
      A := Opacity;
    end;
end;

function BuildGlasses(const Settings: TGlassesSettings): TGlassesModel;
var
  Builder: TGlassesMeshBuilder;
  Layouts: array[TGlassesSide] of TSideLayout;
  Side: TGlassesSide;
  Layout: ^TSideLayout;
  Fold, OpenYaw, Yaw, Pitch, OpenPitch, FrontZ, EndDepth: Double;
  LensTopTransparency, LensBottomTransparency, OutputScale: Double;
  RenderLens: Boolean;
  RimRadius, LensThickness, BridgeRadius, HingeRadius, PadSize, PadDepth: Single;
  AnchorX, AnchorY: Single;
  PadCenter, ArmBend, Mount, HingeEnd: TVec3;
  S: Integer;

  procedure Start(Material: TGlassesMaterial);
  begin
    Builder.Color := Settings.Colors[Material];
    Builder.Alpha := 1;
  end;

  procedure Finish(Part: TGlassesPart; PartSide: TGlassesSide);
  var
    Index, VertexIndex: Integer;
    Vertices: TArray<TVertexColorNorm>;
    V: TVertexColorNorm;
  begin
    Vertices := Builder.Finish;
    if (Part = gpLens) and (LensTopTransparency <> LensBottomTransparency) then
      ApplyLensGradient(Vertices,Layouts[PartSide],1-LensTopTransparency/100,1-LensBottomTransparency/100);
    // 描画の切り替えで選択アンカーの寸法が変わらないよう元の頂点を使う。
    for V in Vertices do
    begin
      AnchorX := Max(AnchorX,Abs(V.X));
      AnchorY := Max(AnchorY,Abs(V.Y));
    end;
    if (Part in [gpTemple,gpTip]) and (Settings.TempleDepth <> tdmNormal) then
      Vertices := ClipAtDepthOrigin(Vertices,Settings.TempleDepth = tdmReflectBehind);
    if Length(Vertices) = 0 then Exit;
    // 組み立てとZ=0での処理を終えた後、描画とプレビューへ渡す頂点に倍率を適用する。
    for VertexIndex := 0 to High(Vertices) do
      with Vertices[VertexIndex] do
      begin
        X := X*OutputScale;
        Y := Y*OutputScale;
        Z := Z*OutputScale;
      end;
    Index := Length(Result.Parts);
    SetLength(Result.Parts,Index+1);
    Result.Parts[Index].Kind := Part;
    Result.Parts[Index].Side := PartSide;
    Result.Parts[Index].HasTransparency := (Part = gpLens) and
      ((LensTopTransparency > 0) or (LensBottomTransparency > 0));
    Result.Parts[Index].Vertices := Vertices;
  end;

begin
  Result := Default(TGlassesModel);
  Builder := Default(TGlassesMeshBuilder);
  OutputScale := ModelScale*(Settings.Values[gtBodyScale]/100);
  AnchorX := 0;
  AnchorY := 0;
  Fold := Settings.Values[gtFold]/90;
  OpenYaw := DegToRad(Settings.Values[gtTempleSpread]);
  OpenPitch := DegToRad(Settings.Values[gtTemplePitch]+Settings.Values[gtJointCorrection]);
  Yaw := OpenYaw*(1-Fold)-Pi/2*Fold;
  Pitch := OpenPitch*(1-Fold);
  EndDepth := Settings.Values[gtEndpieceLength]*0.78;
  // フレーム側の左右の丁番の中心を Z=0 に置く。折りたたみ時も基準は固定する。
  FrontZ := -EndDepth;
  // 耳基準では装着時のテンプル／モダン境界が Z=0 になるまで前へ移動する。
  if Settings.DepthOrigin = gdoEar then
    FrontZ := FrontZ-Settings.Values[gtTempleLength]*Cos(OpenYaw)*Cos(OpenPitch);
  BridgeRadius := Settings.Values[gtBridgeThickness]*0.5;
  RimRadius := Settings.Values[gtRimThickness]*0.5;
  LensThickness := RimRadius*0.41;
  RenderLens := GetLensTransparency(Settings,LensTopTransparency,LensBottomTransparency);
  HingeRadius := Settings.Values[gtEndpieceThickness]*0.40;
  PadSize := Settings.Values[gtPadSize];
  PadDepth := Settings.Values[gtPadZ];

  for Side := Low(TGlassesSide) to High(TGlassesSide) do
    BuildSide(Settings,Side,FrontZ,Yaw,Pitch,EndDepth,Layouts[Side]);
  if Fold > 0 then SeparateFoldedArms(Layouts[gsLeft],Layouts[gsRight]);

  Start(gmFrame);
  Builder.Sweep([Section(Layouts[gsLeft].BridgeMount,BridgeRadius,BridgeRadius*0.78),
    Section(Layouts[gsRight].BridgeMount,BridgeRadius,BridgeRadius*0.78)],DepthAxis,False);
  Finish(gpBridge,gsLeft);

  for Side := Low(TGlassesSide) to High(TGlassesSide) do
  begin
    Layout := @Layouts[Side];
    S := BridgeSide[Side];

    if Settings.Rim = grRimless then
    begin
      Start(gmMetal);
      MakeLensMount(Builder,Layout^.BridgeMount,Layout^.RimCenter,RimRadius,LensThickness);
      MakeLensMount(Builder,Layout^.OuterMount,Layout^.RimCenter,RimRadius,LensThickness);
      Finish(gpLensMount,Side);
    end
    else
    begin
      Start(gmFrame);
      MakeRim(Builder,Layout^.Contour,Settings.Rim,RimRadius);
      Finish(gpRim,Side);
    end;

    if RenderLens then
    begin
      Start(gmLens);
      if LensTopTransparency = LensBottomTransparency then Builder.Alpha := 1-LensTopTransparency/100;
      MakeLens(Builder,Layout^,LensThickness);
      Finish(gpLens,Side);
    end;

    Start(gmFrame);
    Builder.Sweep(Layout^.Endpiece,Vec(0,1,0),False);
    Finish(gpEndpiece,Side);

    Start(gmMetal);
    Mount := Layout^.Hinge;
    HingeEnd := Layout^.Temple[0].Center;
    if Layout^.HingeShift > 0.01 then
      Builder.Sweep([Section(Mount,HingeRadius,HingeRadius),
        Section(HingeEnd,HingeRadius,HingeRadius)],Vec(0,1,0),False);
    Builder.Sweep([
      Section(Add(HingeEnd,Vec(0,-HingeRadius*1.2,0)),HingeRadius,HingeRadius),
      Section(Add(HingeEnd,Vec(0,HingeRadius*1.2,0)),HingeRadius,HingeRadius)],DepthAxis,False);
    Finish(gpHinge,Side);

    Start(gmTemple);
    Builder.Sweep(Layout^.Temple,Layout^.Lateral,False);
    Finish(gpTemple,Side);
    Start(gmTip);
    Builder.Sweep(Layout^.Tip,Layout^.Lateral,False);
    Finish(gpTip,Side);

    if Settings.Pads = psNone then Continue;
    PadCenter := Vec(S*Settings.Values[gtPadSpacing]/2,Settings.Values[gtPadY],FrontZ+PadDepth);
    Mount := Layout^.PadMount;
    if Settings.Pads = psIndependent then
    begin
      Start(gmMetal);
      ArmBend := Vec((Mount.X+PadCenter.X)/2,(Mount.Y+PadCenter.Y)/2,FrontZ+PadDepth*0.75);
      Builder.Sweep([Section(Mount,0.72,0.72),Section(ArmBend,0.72,0.72),
        Section(PadCenter,0.64,0.64)],DepthAxis,False);
      Finish(gpPadArm,Side);
      Start(gmPad);
    end
    else
    begin
      Start(gmFrame);
      Builder.Sweep([Section(Mount,Min(RimRadius,PadSize*0.24),PadSize*0.22),
        Section(PadCenter,PadSize*0.20,PadSize*0.18)],Vec(0,1,0),False);
    end;
    Builder.Ellipsoid(PadCenter,Vec(PadSize*0.24,-S*PadSize*0.04,0),
      Vec(S*PadSize*0.10,PadSize*0.52,PadSize*0.06),Vec(0,0,PadSize*0.14));
    Finish(gpPad,Side);
  end;
  Result.AnchorWidth := Ceil(2*AnchorX*OutputScale+2);
  Result.AnchorHeight := Ceil(2*AnchorY*OutputScale+2);
end;

end.
