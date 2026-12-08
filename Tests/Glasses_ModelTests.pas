unit Glasses_ModelTests;

// Copyright (c) 2026 VRAMの魔術師
// SPDX-License-Identifier: GPL-3.0-only
// 共通モデルの形状と部品の接続を、AviUtl2に依存せず検査する。

interface

const
  ExpectedModelScale = 3; // 調整値からAviUtl2の座標へ換算する倍率の検査値。

// 寸法、Z基準、グラデーション、折りたたみを検査する。失敗時は例外で終了する。
procedure CheckGlassesModels;

implementation

uses System.SysUtils, System.Types, System.Math, AviUtl2FilterTypes,
  Glasses_Settings, Glasses_Mesh, Glasses_Model;

procedure Check(Condition: Boolean; const Description: string);
begin
  if not Condition then raise Exception.Create(Description);
end;

function Part(const Model: TGlassesModel; Kind: TGlassesPart;
  Side: TGlassesSide): TArray<TVertexColorNorm>;
var
  P: TGlassesMeshPart;
begin
  for P in Model.Parts do
    if (P.Kind = Kind) and ((Side = P.Side) or (Kind = gpBridge)) then Exit(P.Vertices);
  Result := nil;
end;

function HasPoint(const Vertices: TArray<TVertexColorNorm>; const P: TVec3;
  IgnoreXY: Boolean = False): Boolean;
var
  V: TVertexColorNorm;
begin
  for V in Vertices do
    if (Abs(V.Z-P.Z) < 1E-3) and (IgnoreXY or
      ((Abs(V.X-P.X) < 1E-3) and (Abs(V.Y-P.Y) < 1E-3))) then Exit(True);
  Result := False;
end;

function GetExtremeZ(const Vertices: TArray<TVertexColorNorm>; Maximize: Boolean): Single;
var
  V: TVertexColorNorm;
begin
  if Maximize then
  begin
    Result := -MaxSingle;
    for V in Vertices do Result := Max(Result,V.Z);
  end
  else
  begin
    Result := MaxSingle;
    for V in Vertices do Result := Min(Result,V.Z);
  end;
end;

function IsFinite(Value: Single): Boolean;
begin
  Result := not IsNan(Value) and not IsInfinite(Value);
end;

procedure CheckBodyScale;
const
  Percentages: array[0..2] of Double = (1,115.1,400);
var
  S: TGlassesSettings;
  Base, Scaled: TGlassesModel;
  Percent, Factor: Double;
  I, J: Integer;
  V, W: TVertexColorNorm;
  EdgeX, EdgeY: Single;
begin
  S := DefaultGlassesSettings;
  S.Values[gtRimAngle] := 17;
  S.DepthOrigin := gdoEar;
  Base := BuildGlasses(S);
  EdgeX := 0;
  EdgeY := 0;
  for I := 0 to High(Base.Parts) do
    for V in Base.Parts[I].Vertices do
    begin
      EdgeX := Max(EdgeX,Abs(V.X));
      EdgeY := Max(EdgeY,Abs(V.Y));
    end;
  for Percent in Percentages do
  begin
    S.Values[gtBodyScale] := Percent;
    Scaled := BuildGlasses(S);
    Factor := Percent/100;
    Check(Length(Scaled.Parts) = Length(Base.Parts),'Body scale changed the number of parts');
    Check((Scaled.AnchorWidth = Ceil(2*EdgeX*Factor+2)) and
      (Scaled.AnchorHeight = Ceil(2*EdgeY*Factor+2)),'Body scale did not resize the selection anchor');
    for I := 0 to High(Base.Parts) do
    begin
      Check(Length(Scaled.Parts[I].Vertices) = Length(Base.Parts[I].Vertices),'Body scale changed the mesh topology');
      for J := 0 to High(Base.Parts[I].Vertices) do
      begin
        V := Base.Parts[I].Vertices[J];
        W := Scaled.Parts[I].Vertices[J];
        Check((Abs(W.X-V.X*Factor) < 0.001) and (Abs(W.Y-V.Y*Factor) < 0.001) and
          (Abs(W.Z-V.Z*Factor) < 0.001),'Body scale did not scale uniformly about the origin');
      end;
    end;
  end;
end;

procedure CheckHingeOrigin;
var
  S: TGlassesSettings;
  Before, After: TGlassesModel;
  OldV, NewV: TVertexColorNorm;
  RimZ, ShiftZ, HingeX: Double;
  I, J: Integer;
  Side: TGlassesSide;
begin
  S := DefaultGlassesSettings;
  Check(S.DepthOrigin = gdoHinge,'The hinge must be the default depth origin');
  After := BuildGlasses(S);
  RimZ := -S.Values[gtEndpieceLength]*0.78*ExpectedModelScale;
  ShiftZ := S.Values[gtTempleLength]*Cos(DegToRad(S.Values[gtTempleSpread]))*ExpectedModelScale;
  Check(HasPoint(Part(After,gpBridge,gsLeft),Vec(S.Values[gtBridgeWidth]/2*ExpectedModelScale,0,RimZ)),
    'Front frame is not close to the hinge plane');
  S.DepthOrigin := gdoEar;
  Before := BuildGlasses(S);
  Check(Length(Before.Parts) = Length(After.Parts),'Changing origin altered the part count');
  for I := 0 to High(Before.Parts) do
  begin
    Check(Length(Before.Parts[I].Vertices) = Length(After.Parts[I].Vertices),
      'Changing origin altered mesh topology');
    for J := 0 to High(Before.Parts[I].Vertices) do
    begin
      OldV := Before.Parts[I].Vertices[J];
      NewV := After.Parts[I].Vertices[J];
      Check((Abs(OldV.X-NewV.X)<0.001) and (Abs(OldV.Y-NewV.Y)<0.001) and
        (Abs(NewV.Z-OldV.Z-ShiftZ)<0.001),'Changing origin must only translate in Z');
    end;
  end;
  S.DepthOrigin := gdoHinge;
  S.Values[gtTempleLength] := 155;
  S.Values[gtTemplePitch] := -12;
  S.Values[gtTempleSpread] := 19;
  HingeX := (S.Values[gtBridgeWidth]/2+Power(Cos(Pi/8),0.46+0.54*S.Values[gtLensShape]/100)*
    S.Values[gtLensWidth]+S.Values[gtEndpieceLength]*0.63)*ExpectedModelScale;
  for I := 0 to 3 do
  begin
    S.Values[gtFold] := I*30;
    After := BuildGlasses(S);
    for Side := Low(TGlassesSide) to High(TGlassesSide) do
      Check(HasPoint(Part(After,gpEndpiece,Side),Vec((Ord(Side)*2-1)*HingeX,0,0)),
        'A frame-side hinge moved while adjusting or folding');
    Check(HasPoint(Part(After,gpBridge,gsLeft),Vec(S.Values[gtBridgeWidth]/2*ExpectedModelScale,0,RimZ)),
      'The front frame moved while adjusting or folding');
  end;
  Writeln(Format('Depth origin: at 33 degrees yaw the bridge pivot shifts %.1f instead of %.1f units.',
    [Abs(RimZ)*Sin(DegToRad(33)),Abs(RimZ-ShiftZ)*Sin(DegToRad(33))]));
end;

procedure CheckTempleDepth;
var
  S: TGlassesSettings;
  NormalModel, ClippedModel, ReflectedModel: TGlassesModel;
  NormalPart: TGlassesMeshPart;
  ChangedPart, Source, Clipped, Reflected: TArray<TVertexColorNorm>;
  Origin: TGlassesDepthOrigin;
  Mode: TTempleDepthMode;
  V: TVertexColorNorm;
  A, B, C, N: TVec3;
  I, Fold: Integer;

  function Vertex(const P: TVec3): TVertexColorNorm;
  begin
    Result := Default(TVertexColorNorm);
    Result.X := P.X;
    Result.Y := P.Y;
    Result.Z := P.Z;
    Result.NX := N.X;
    Result.NY := N.Y;
    Result.NZ := N.Z;
    Result.A := 1;
  end;

begin
  A := Vec(-2,0,-2);
  B := Vec(2,0,2);
  C := Vec(0,4,2);
  N := Scale(Normalize(Cross(Subtract(B,A),Subtract(C,A))),-1);
  Source := [Vertex(A),Vertex(B),Vertex(C)];
  Clipped := ClipAtDepthOrigin(Source,False);
  Reflected := ClipAtDepthOrigin(Source,True);
  Check((Length(Clipped) = 3) and (Length(Reflected) = 9),'Boundary polygon triangulation');
  Check(HasPoint(Clipped,Vec(0,0,0)) and HasPoint(Clipped,Vec(-1,2,0)),'Exact plane intersections');
  Check(HasPoint(Reflected,Vec(2,0,-2)) and HasPoint(Reflected,Vec(0,4,-2)),
    'Reflected rear vertices');
  for I := 0 to Length(Reflected) div 3-1 do
  begin
    A := Vec(Reflected[3*I].X,Reflected[3*I].Y,Reflected[3*I].Z);
    B := Vec(Reflected[3*I+1].X,Reflected[3*I+1].Y,Reflected[3*I+1].Z);
    C := Vec(Reflected[3*I+2].X,Reflected[3*I+2].Y,Reflected[3*I+2].Z);
    V := Reflected[3*I];
    Check(Dot(Cross(Subtract(B,A),Subtract(C,A)),Vec(V.NX,V.NY,V.NZ)) < 0,
      'Reflected face winding does not match its normal');
  end;

  S := DefaultGlassesSettings;
  Check(S.TempleDepth = tdmNormal,'Existing objects must retain normal temple rendering');
  for Origin := Low(TGlassesDepthOrigin) to High(TGlassesDepthOrigin) do
    for Fold := 0 to 2 do
    begin
      S.DepthOrigin := Origin;
      S.Values[gtFold] := 45*Fold;
      S.TempleDepth := tdmNormal;
      NormalModel := BuildGlasses(S);
      for Mode := tdmHideBehind to tdmReflectBehind do
      begin
        S.TempleDepth := Mode;
        if Mode = tdmHideBehind then ClippedModel := BuildGlasses(S)
        else ReflectedModel := BuildGlasses(S);
      end;
      Check((NormalModel.AnchorWidth = ClippedModel.AnchorWidth) and
        (NormalModel.AnchorHeight = ClippedModel.AnchorHeight),'Clipping changed the anchor');
      Check((NormalModel.AnchorWidth = ReflectedModel.AnchorWidth) and
        (NormalModel.AnchorHeight = ReflectedModel.AnchorHeight),'Reflection changed the anchor');
      for NormalPart in NormalModel.Parts do
        for Mode := tdmHideBehind to tdmReflectBehind do
        begin
          if Mode = tdmHideBehind then ChangedPart := Part(ClippedModel,NormalPart.Kind,NormalPart.Side)
          else ChangedPart := Part(ReflectedModel,NormalPart.Kind,NormalPart.Side);
          if NormalPart.Kind in [gpTemple,gpTip] then
          begin
            for V in ChangedPart do Check(V.Z <= 0,'Temple crossed the clipping plane');
            if Mode = tdmReflectBehind then Check(Length(ChangedPart) >= Length(NormalPart.Vertices),
              'Reflection lost temple or tip faces');
          end
          else
            Check((Length(ChangedPart) = Length(NormalPart.Vertices)) and
              CompareMem(@ChangedPart[0],@NormalPart.Vertices[0],Length(ChangedPart)*SizeOf(TVertexColorNorm)),
              'Clipping changed a front-frame part');
        end;
      if (Origin = gdoHinge) and (Fold = 0) then
      begin
        Check(Length(Part(ClippedModel,gpTip,gsLeft)) = 0,'Rear tip should be hidden completely');
        Check(GetExtremeZ(Part(ReflectedModel,gpTip,gsLeft),True) < -80*ExpectedModelScale,
          'Reflected tip did not move in front of the frame');
      end;
    end;
  Writeln('Temple depth: exact Z=0 intersections, preserved normals and winding, both origins and folding.');
end;

procedure CheckRoundLens;
var
  S: TGlassesSettings;
  Lens: TArray<TVertexColorNorm>;
  V: TVertexColorNorm;
  Bounds: TRectF;
  Center: TPointF;
  HasDeformedEdge: Boolean;

  procedure UpdateLens;
  var
    Point: TVertexColorNorm;
  begin
    Lens := Part(BuildGlasses(S),gpLens,gsRight);
    Check(Length(Lens) > 0,'Round lens missing');
    Bounds := TRectF.Create(Lens[0].X,Lens[0].Y,Lens[0].X,Lens[0].Y);
    for Point in Lens do
    begin
      Bounds.Left := Min(Bounds.Left,Point.X);
      Bounds.Top := Min(Bounds.Top,Point.Y);
      Bounds.Right := Max(Bounds.Right,Point.X);
      Bounds.Bottom := Max(Bounds.Bottom,Point.Y);
    end;
    Center := Bounds.CenterPoint;
  end;

begin
  S := DefaultGlassesSettings;
  S.Lens := glRound;
  UpdateLens;
  Check(Abs(Bounds.Width-Bounds.Height)<0.001,'Default round lens is not circular');
  for V in Lens do
    if V.NZ = 0 then
      Check(Abs(Hypot(V.X-Center.X,V.Y-Center.Y)-Bounds.Width/2)<0.001,'Round lens edge radius');
  S.Values[gtLensShape] := 70;
  UpdateLens;
  HasDeformedEdge := False;
  for V in Lens do
    if (V.NZ = 0) and (Abs(Hypot(V.X-Center.X,V.Y-Center.Y)-Bounds.Width/2)>0.1) then
      HasDeformedEdge := True;
  Check(HasDeformedEdge,'Round lens contour adjustment had no effect');
  S.Values[gtLensWidth] := S.Values[gtLensWidth]+8;
  S.Values[gtLensHeight] := S.Values[gtLensHeight]-5;
  UpdateLens;
  Check((Abs(Bounds.Width-(Tracks[gtLensWidth].Initial+8)*ExpectedModelScale)<0.001) and
    (Abs(Bounds.Height-(Tracks[gtLensWidth].Initial-5)*ExpectedModelScale)<0.001),
    'Round lens dimensions are not independent');
  Writeln('Round lens: circular default, adjustable contour and independent width/height.');
end;

procedure CheckProfileDimensions;
var
  S: TGlassesSettings;
  Lens: TGlassesLens;
  Before, After: TArray<TVertexColorNorm>;
  V: TVertexColorNorm;
  Bounds: TRectF;
begin
  for Lens := glFox to glHexagon do
  begin
    S := DefaultGlassesSettings;
    S.Lens := Lens;
    Before := Part(BuildGlasses(S),gpLens,gsRight);
    Check(Length(Before) > 0,'Profile lens missing');
    S.Values[gtLensShape] := 90;
    After := Part(BuildGlasses(S),gpLens,gsRight);
    Check((Length(Before) = Length(After)) and
      not CompareMem(@Before[0],@After[0],Length(Before)*SizeOf(TVertexColorNorm)),
      'Changing corner rounding had no effect');
    S.Values[gtLensWidth] := 67;
    S.Values[gtLensHeight] := 24;
    After := Part(BuildGlasses(S),gpLens,gsRight);
    Bounds := TRectF.Create(MaxSingle,MaxSingle,-MaxSingle,-MaxSingle);
    for V in After do
    begin
      Bounds.Left := Min(Bounds.Left,V.X);
      Bounds.Top := Min(Bounds.Top,V.Y);
      Bounds.Right := Max(Bounds.Right,V.X);
      Bounds.Bottom := Max(Bounds.Bottom,V.Y);
    end;
    Check((Abs(Bounds.Width-67*ExpectedModelScale)<0.001) and (Abs(Bounds.Height-24*ExpectedModelScale)<0.001),
      'Profile lens width and height need to match the settings');
  end;
end;

procedure CheckLensGradient;
var
  S: TGlassesSettings;
  Model: TGlassesModel;
  P: TGlassesMeshPart;
  V: TVertexColorNorm;
  Tilt, Height, Top, Bottom: Double;
  Across: Integer;
begin
  S := DefaultGlassesSettings;
  S.Lens := glFox;
  S.LensOpacity := lomGradient;
  S.Values[gtRimAngle] := 37;
  S.Values[gtTransparency] := 100;
  S.Values[gtTransparencyTop] := 0;
  S.Values[gtTransparencyBottom] := 100;
  Model := BuildGlasses(S);
  Check((Length(Part(Model,gpLens,gsLeft))>0) and (Length(Part(Model,gpLens,gsRight))>0),
    'Gradient used uniform transparency');
  Tilt := DegToRad(S.Values[gtRimAngle]);
  for P in Model.Parts do
    if P.Kind = gpLens then
    begin
      Check(P.HasTransparency,'Gradient lens must be submitted with transparent parts');
      Across := 1-2*Ord(P.Side);
      Top := MaxDouble;
      Bottom := -MaxDouble;
      for V in P.Vertices do
      begin
        Height := Across*Sin(Tilt)*V.X+Cos(Tilt)*V.Y;
        Top := Min(Top,Height);
        Bottom := Max(Bottom,Height);
      end;
      for V in P.Vertices do
      begin
        Height := Across*Sin(Tilt)*V.X+Cos(Tilt)*V.Y;
        Check(Abs(V.A-(Bottom-Height)/(Bottom-Top))<1E-4,'Tilted gradient interpolation');
        Check((V.R <= V.A) and (V.G <= V.A) and (V.B <= V.A),'Gradient color is not premultiplied');
      end;
    end;
  S.Values[gtTransparencyTop] := 100;
  Check(Length(Part(BuildGlasses(S),gpLens,gsRight)) = 0,'Fully clear gradient submitted lens triangles');
end;

procedure CheckModels(Rim: TGlassesRim; Lens: TGlassesLens);
var
  S: TGlassesSettings;
  Model: TGlassesModel;
  V: TVertexColorNorm;
  P: TGlassesMeshPart;
  Track: TGlassesTrack;
  Side: TGlassesSide;
  I, J, Sign: Integer;
  Pivot, Hinge, Ear: TVec3;
  Endpiece: TArray<TVertexColorNorm>;
  Front, Yaw, Pitch, Across, Down, Depth, Shape, T, BridgeHalf, TempleLength: Double;
begin
  for I := 0 to 6 do
  begin
    S := DefaultGlassesSettings;
    S.Rim := Rim;
    S.Lens := Lens;
    S.DepthOrigin := gdoEar;
    S.Values[gtBridgeWidth] := 14+I*6;
    S.Values[gtLensWidth] := 38+I*7;
    S.Values[gtLensHeight] := 27+I*5;
    S.Values[gtLensShape] := 14*I;
    S.Values[gtRimAngle] := -24+I*8;
    S.Values[gtTempleLength] := 55+I*24;
    S.Values[gtTempleSpread] := -8+I*5;
    if Odd(I) then S.Values[gtTemplePitch] := 12;
    if Odd(I) then S.Values[gtJointCorrection] := -3;
    Model := BuildGlasses(S);
    Yaw := DegToRad(S.Values[gtTempleSpread]);
    Pitch := DegToRad(S.Values[gtTemplePitch]+S.Values[gtJointCorrection]);
    Depth := S.Values[gtEndpieceLength]*0.78*ExpectedModelScale;
    TempleLength := S.Values[gtTempleLength]*ExpectedModelScale;
    BridgeHalf := S.Values[gtBridgeWidth]/2*ExpectedModelScale;
    Front := -Depth-TempleLength*Cos(Yaw)*Cos(Pitch);
    if Lens = glRound then
      Shape := 1+(S.Values[gtLensShape]-Tracks[gtLensShape].Initial)*0.004
    else
      Shape := 0.46+0.54*S.Values[gtLensShape]/100;
    T := DegToRad(S.Values[gtRimAngle]);
    Across := Power(Cos(Pi/8),Shape)*S.Values[gtLensWidth]*ExpectedModelScale;
    Down := Across*Sin(T);
    Across := Across*Cos(T)+S.Values[gtEndpieceLength]*0.63*ExpectedModelScale;
    for Side := Low(TGlassesSide) to High(TGlassesSide) do
    begin
      Sign := Ord(Side)*2-1;
      Pivot := Vec(Sign*BridgeHalf,0,Front);
      Endpiece := Part(Model,gpEndpiece,Side);
      if Lens in [glFox..glHexagon] then
      begin
        // 最後のスイープ端面の中心から、非対称レンズの実際の接合位置を得る。
        Check(Length(Endpiece) >= 3,'Endpiece mesh missing');
        V := Endpiece[Length(Endpiece)-3];
        Hinge := Vec(V.X,V.Y,Front+Depth);
      end
      else
        Hinge := Vec(Sign*(BridgeHalf+Across),Down,Front+Depth);
      Ear := Vec(Hinge.X+Sign*TempleLength*Sin(Yaw)*Cos(Pitch),
        Hinge.Y+TempleLength*Sin(Pitch),0);
      Check(HasPoint(Part(Model,gpBridge,Side),Pivot),'Centered bridge joint');
      Check(HasPoint(Endpiece,Hinge),'Endpiece does not meet the hinge');
      Check(HasPoint(Part(Model,gpTemple,Side),Hinge),'Temple heading did not cancel rim tilt');
      Check(HasPoint(Part(Model,gpTemple,Side),Ear) and HasPoint(Part(Model,gpTip,Side),Ear),
        'Ear plane and tip contact did not follow the temple');
    end;

    S.Values[gtFold] := 90;
    Model := BuildGlasses(S);
    Check(Max(GetExtremeZ(Part(Model,gpTemple,gsLeft),True),
      GetExtremeZ(Part(Model,gpTip,gsLeft),True))<
      Min(GetExtremeZ(Part(Model,gpTemple,gsRight),False),
      GetExtremeZ(Part(Model,gpTip,gsRight),False)),'Folded arms overlap in depth');
    Check(HasPoint(Part(Model,gpBridge,gsLeft),Vec(0,0,Front),True),'Folding moved front plane');
  end;

  RandSeed := 18726;
  for I := 0 to 63 do
  begin
    S := DefaultGlassesSettings;
    S.Rim := Rim;
    S.Lens := Lens;
    for Track := Low(TGlassesTrack) to High(TGlassesTrack) do
    begin
      J := Random(5);
      S.Values[Track] := Tracks[Track].Minimum+(Tracks[Track].Maximum-Tracks[Track].Minimum)*J/4;
    end;
    S.Pads := TPadStyle(I mod 3);
    Model := BuildGlasses(S);
    for P in Model.Parts do
    begin
      Check((Length(P.Vertices)>0) and (Length(P.Vertices) mod 3=0),'Empty/invalid part');
      for V in P.Vertices do
      begin
        Check(IsFinite(V.X) and IsFinite(V.Y) and IsFinite(V.Z),'Nonfinite model');
        Check(Abs(Sqr(V.NX)+Sqr(V.NY)+Sqr(V.NZ)-1)<0.002,'Non-unit normal');
        Check((V.A > 0) and (V.A <= 1) and (V.R <= V.A) and (V.G <= V.A) and (V.B <= V.A),
          'Invalid premultiplied alpha');
      end;
    end;
    Check((Length(Part(Model,gpPadArm,gsLeft)) > 0) = (S.Pads = psIndependent),'Pad arm style');
    Check((Length(Part(Model,gpPad,gsRight)) > 0) = (S.Pads <> psNone),'Pad style');
  end;
  Writeln('Mesh ',RimNames[Rim],' / ',LensNames[Lens],
    ': bridge, endpiece, temple/tip joints, Z=0 ear plane, 7 folded fits, 64 extreme models.');
end;

procedure CheckRims;
var
  S: TGlassesSettings;
  Model: TGlassesModel;
  Lens: TGlassesLens;
  V: TVertexColorNorm;
  Rim: TGlassesRim;
  RimMesh, FullLens, LensMesh: TArray<TVertexColorNorm>;
  FullVertexCount: Integer;
  FullMin, FullMax, YMin, YMax: Double;
begin
  for Lens := Low(TGlassesLens) to High(TGlassesLens) do
  begin
    S := DefaultGlassesSettings;
    S.Lens := Lens;
    Model := BuildGlasses(S);
    RimMesh := Part(Model,gpRim,gsRight);
    FullLens := Part(Model,gpLens,gsRight);
    Check(Length(FullLens) > 0,'Full rim lens missing');
    FullVertexCount := Length(RimMesh);
    FullMin := MaxDouble;
    FullMax := -MaxDouble;
    for V in RimMesh do
    begin
      FullMin := Min(FullMin,V.Y);
      FullMax := Max(FullMax,V.Y);
    end;
    for Rim := grHalf to grRimless do
    begin
      S.Rim := Rim;
      Model := BuildGlasses(S);
      LensMesh := Part(Model,gpLens,gsRight);
      Check((Length(LensMesh) = Length(FullLens)) and
        CompareMem(@LensMesh[0],@FullLens[0],Length(FullLens)*SizeOf(TVertexColorNorm)),
        'Changing the rim must preserve lens geometry and position');
      RimMesh := Part(Model,gpRim,gsRight);
      if Rim = grRimless then
      begin
        Check(Length(RimMesh) = 0,'Rimless glasses still have a rim');
        Check(Length(Part(Model,gpLensMount,gsRight)) > 0,'Rimless lens mount missing');
        Continue;
      end;
      Check((Length(RimMesh) > 0) and (Length(RimMesh) < FullVertexCount),'Partial rim coverage');
      YMin := MaxDouble;
      YMax := -MaxDouble;
      for V in RimMesh do
      begin
        YMin := Min(YMin,V.Y);
        YMax := Max(YMax,V.Y);
      end;
      if Rim = grHalf then
        Check((Abs(YMin-FullMin) < 1E-3) and (YMax < FullMax-5*ExpectedModelScale),'Half rim should follow the upper lens edge')
      else
        Check((Abs(YMax-FullMax) < 1E-3) and (YMin > FullMin+1E-3),'Under rim should follow the lower lens edge');
      Check(GetExtremeZ(Part(Model,gpRim,gsRight),True) < 0,'Rim extends behind the hinge');
    end;
  end;
end;

procedure CheckGlassesModels;
var
  Rim: TGlassesRim;
  Lens: TGlassesLens;
begin
  CheckBodyScale;
  CheckHingeOrigin;
  CheckTempleDepth;
  CheckRoundLens;
  CheckProfileDimensions;
  CheckLensGradient;
  CheckRims;
  for Rim := Low(TGlassesRim) to High(TGlassesRim) do
    for Lens := Low(TGlassesLens) to High(TGlassesLens) do
      CheckModels(Rim,Lens);
end;

end.
