program Glasses_RenderTests;

// Copyright (c) 2026 VRAMの魔術師
// SPDX-License-Identifier: GPL-3.0-only
// 本番 AUF2 を読み込む模擬ホスト。接合と座標は共通モデルからも検査する。

{$APPTYPE CONSOLE}
{$POINTERMATH ON}

uses
  System.SysUtils, System.Classes, System.Types, System.Math, System.Hash, System.IOUtils,
  System.Generics.Collections,
  Winapi.Windows, Winapi.Messages, Winapi.CommCtrl, Winapi.D3D11, Winapi.D3DCommon, Winapi.DXGIFormat,
  Vcl.Graphics, Vcl.Imaging.pngimage,
  AviUtl2FilterTypes in '..\Source\Lib\AviUtl2FilterTypes.pas',
  Glasses_Settings in '..\Source\Common\Glasses_Settings.pas',
  Glasses_Mesh in '..\Source\Common\Glasses_Mesh.pas',
  Glasses_Model in '..\Source\Common\Glasses_Model.pas';

type
  TInitialize = function(Version: Cardinal): Byte; cdecl;
  TRequired = function: Cardinal; cdecl;
  TGetTable = function: PFILTER_PLUGIN_TABLE; cdecl;
  TUninitialize = procedure; cdecl;
  PVertex = ^TVertexColorNorm;
  PItemHeader = ^TItemHeader;
  TItemHeader = record
    Kind, Name: PWideChar;
  end;

var
  Table: PFILTER_PLUGIN_TABLE;
  HostEdit: TEDIT_SECTION;
  HostInfo: TEDIT_INFO;
  Scene: TSCENE_INFO;
  Framebuffer: ID3D11Texture2D;
  LiveEditPending: Boolean;
  PreviewBeforeEdit: string;
  LiveDeadline: UInt64;
  BackgroundReads, RenderedReads: Integer;
  Captured: TMemoryStream;
  SettingsText: TDictionary<string,UTF8String>;
  Video: TFILTER_PROC_VIDEO;
  Obj: TOBJECT_INFO;
  Output: TOBJECT_IMAGE_PARAM;
  CameraMode, CameraCalls, DrawCalls, Writes, DialogAction: Integer;
  Culling, HasImage, HasAnchor, CancelSubmission, UIActionDone: Boolean;
  UIError, SnapshotPath: string;

procedure Check(Condition: Boolean; const Description: string);
begin
  if not Condition then raise Exception.Create(Description);
end;

function FindItem(const Name: string): Pointer;
var
  Entry: PPointer;
begin
  Entry := PPointer(Table^.Items);
  while Entry^ <> nil do
  begin
    if string(PItemHeader(Entry^)^.Name) = Name then Exit(Entry^);
    Inc(Entry);
  end;
  raise Exception.Create('Missing item: '+Name);
end;

procedure SetImage(Buffer: PPIXEL_RGBA; Width, Height: Integer); cdecl;
begin
  HasImage := (Buffer <> nil) and (Width = 1) and (Height = 1) and (Buffer^.A = 255);
end;

procedure SetAnchor(Width, Height: Integer); cdecl;
begin
  HasAnchor := (Width > 100) and (Height > 30);
end;

procedure SetCulling(Value: Boolean); cdecl;
begin
  Culling := Value;
end;

function GetOutput(Handle: OBJECT_HANDLE; Offset: Double; Param: POBJECT_IMAGE_PARAM;
  Size: Integer): Boolean; cdecl;
begin
  if (Handle <> nil) or (Offset <> 0) or (Size <> SizeOf(Output)) then Exit(False);
  Param^ := Output;
  Result := True;
end;

function GetCamera: Integer; cdecl;
begin
  Inc(CameraCalls);
  Result := CameraMode;
end;

function DrawPoly(VertexType: Integer; Buffer: Pointer; Count: Integer; Resource: LPCWSTR): Boolean; cdecl;
begin
  Inc(DrawCalls);
  if not (HasImage and HasAnchor and Culling and (Resource = nil) and (Buffer <> nil) and
    (VertexType = VERTEX_TRIANGLE_COLOR_NORM) and (Count > 0) and
    (Count <= 12288) and (Count mod 3 = 0)) then Exit(False);
  Captured.WriteBuffer(Buffer^,Count*SizeOf(TVertexColorNorm));
  Result := not CancelSubmission;
end;

procedure DrawFrame;
begin
  HasImage := False;
  HasAnchor := False;
  DrawCalls := 0;
  CameraCalls := 0;
  Captured.Clear;
  Check(Table^.Func_Proc_Video(@Video) = 0,'Duplicate standard texture');
  Check(HasImage and HasAnchor and not Culling,'Draw state was not restored');
end;

procedure CheckSorted(const Axis: TVec3);
var
  J, Count: Integer;
  Depth, Before: Double;
  V: PVertex;
begin
  Before := MaxSingle;
  V := Captured.Memory;
  Count := Captured.Size div (SizeOf(TVertexColorNorm)*3);
  for J := 1 to Count do
  begin
    Depth := (V[0].X+V[1].X+V[2].X)*Axis.X+(V[0].Y+V[1].Y+V[2].Y)*Axis.Y+
      (V[0].Z+V[1].Z+V[2].Z)*Axis.Z;
    Check(Depth <= Before+0.001,'Painter ordering changed');
    Before := Depth;
    Inc(V,3);
  end;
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
  RimZ := -S.Values[gtEndpieceLength]*0.78;
  ShiftZ := S.Values[gtTempleLength]*Cos(DegToRad(S.Values[gtTempleSpread]));
  Check(HasPoint(Part(After,gpBridge,gsLeft),Vec(S.Values[gtBridgeWidth]/2,0,RimZ)),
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
  HingeX := S.Values[gtBridgeWidth]/2+Power(Cos(Pi/8),0.46+0.54*S.Values[gtLensShape]/100)*
    S.Values[gtLensWidth]+S.Values[gtEndpieceLength]*0.63;
  for I := 0 to 3 do
  begin
    S.Values[gtFold] := I*30;
    After := BuildGlasses(S);
    for Side := Low(TGlassesSide) to High(TGlassesSide) do
      Check(HasPoint(Part(After,gpEndpiece,Side),Vec((Ord(Side)*2-1)*HingeX,0,0)),
        'A frame-side hinge moved while adjusting or folding');
    Check(HasPoint(Part(After,gpBridge,gsLeft),Vec(S.Values[gtBridgeWidth]/2,0,RimZ)),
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
        Check(GetExtremeZ(Part(ReflectedModel,gpTip,gsLeft),True) < -80,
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
  S.Kind := gkRound;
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
  Check((Abs(Bounds.Width-Tracks[gtLensWidth].Initial-8)<0.001) and
    (Abs(Bounds.Height-Tracks[gtLensWidth].Initial+5)<0.001),'Round lens dimensions are not independent');
  Writeln('Round lens: circular default, adjustable contour and independent width/height.');
end;

procedure CheckModels(Kind: TGlassesKind);
var
  S: TGlassesSettings;
  Model: TGlassesModel;
  V: TVertexColorNorm;
  P: TGlassesMeshPart;
  Track: TGlassesTrack;
  Side: TGlassesSide;
  I, J, Sign: Integer;
  Pivot, Hinge, Ear: TVec3;
  Front, Yaw, Pitch, Across, Down, Depth, Shape, T: Double;
begin
  for I := 0 to 6 do
  begin
    S := DefaultGlassesSettings;
    S.Kind := Kind;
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
    Depth := S.Values[gtEndpieceLength]*0.78;
    Front := -Depth-S.Values[gtTempleLength]*Cos(Yaw)*Cos(Pitch);
    if Kind = gkRound then
      Shape := 1+(S.Values[gtLensShape]-Tracks[gtLensShape].Initial)*0.004
    else
      Shape := 0.46+0.54*S.Values[gtLensShape]/100;
    T := DegToRad(S.Values[gtRimAngle]);
    Across := Power(Cos(Pi/8),Shape)*S.Values[gtLensWidth];
    Down := Across*Sin(T);
    Across := Across*Cos(T)+S.Values[gtEndpieceLength]*0.63;
    for Side := Low(TGlassesSide) to High(TGlassesSide) do
    begin
      Sign := Ord(Side)*2-1;
      Pivot := Vec(Sign*S.Values[gtBridgeWidth]/2,0,Front);
      Hinge := Vec(Sign*(S.Values[gtBridgeWidth]/2+Across),Down,Front+Depth);
      Ear := Vec(Hinge.X+Sign*S.Values[gtTempleLength]*Sin(Yaw)*Cos(Pitch),
        Hinge.Y+S.Values[gtTempleLength]*Sin(Pitch),0);
      Check(HasPoint(Part(Model,gpBridge,Side),Pivot),'Centered bridge joint');
      Check(HasPoint(Part(Model,gpEndpiece,Side),Hinge),'Rim tilt moved endpiece joint');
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
    S.Kind := Kind;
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
  Writeln('Mesh kind ',Ord(Kind),': bridge, endpiece, temple/tip joints, Z=0 ear plane, 7 folded fits, 64 extreme models.');
end;

function GetItem(Handle: OBJECT_HANDLE; Effect, Name: LPCWSTR): PAnsiChar; cdecl;
var
  Value: UTF8String;
begin
  Result := nil;
  if (Handle <> @Obj) or (string(Effect) <> '眼鏡@SYNC_Glasses') then Exit;
  if SettingsText.TryGetValue(Name,Value) then Result := PAnsiChar(Value);
end;

function SetItem(Handle: OBJECT_HANDLE; Effect, Name: LPCWSTR; Value: PAnsiChar): Boolean; cdecl;
begin
  Result := (Handle = @Obj) and (string(Effect) = '眼鏡@SYNC_Glasses') and
    SettingsText.ContainsKey(Name);
  if not Result then Exit;
  SettingsText[Name] := UTF8String(Value);
  Inc(Writes);
  if string(Name) = Tracks[gtBridgeWidth].Name then
    PFILTER_ITEM_TRACK(FindItem(Name))^.Value := StrToFloat(UTF8ToString(UTF8String(Value)),TFormatSettings.Invariant);
end;

function MockFocusObject: OBJECT_HANDLE; cdecl;
begin
  Result := @Obj;
end;

function MockFindEffect(Handle: OBJECT_HANDLE; Effect: LPCWSTR): EFFECT_HANDLE; cdecl;
begin
  Result := nil;
  if (Handle = @Obj) and (string(Effect) = '眼鏡@SYNC_Glasses') then Result := @Video;
end;

function MockObjectID(Handle: OBJECT_HANDLE): Int64; cdecl;
begin
  Result := 0;
  if Handle = @Obj then Result := Obj.ID;
end;

function MockEffectID(Effect: EFFECT_HANDLE): Int64; cdecl;
begin
  Result := 0;
  if Effect = @Video then Result := Obj.EffectID;
end;

function MockFramebuffer: Pointer; cdecl;
begin
  if DrawCalls = 0 then Inc(BackgroundReads)
  else Inc(RenderedReads);
  Result := Pointer(Framebuffer);
end;

procedure PrepareMockFramebuffer;
var
  Device: ID3D11Device;
  Context: ID3D11DeviceContext;
  FeatureLevel: D3D_FEATURE_LEVEL;
  Desc: D3D11_TEXTURE2D_DESC;
  Data: D3D11_SUBRESOURCE_DATA;
  Pixels: TArray<TPIXEL_RGBA>;
  X, Y: Integer;
  P: ^TPIXEL_RGBA;
begin
  Check(D3D11CreateDevice(nil,D3D_DRIVER_TYPE_WARP,0,0,nil,0,D3D11_SDK_VERSION,
    Device,FeatureLevel,Context) >= 0,'Create WARP D3D11 device');
  Desc := Default(D3D11_TEXTURE2D_DESC);
  Desc.Width := 560;
  Desc.Height := 360;
  Desc.MipLevels := 1;
  Desc.ArraySize := 1;
  Desc.Format := DXGI_FORMAT_B8G8R8A8_UNORM;
  Desc.SampleDesc.Count := 1;
  Desc.Usage := D3D11_USAGE_DEFAULT;
  SetLength(Pixels,Desc.Width*Desc.Height);
  for Y := 0 to Integer(Desc.Height)-1 do
    for X := 0 to Integer(Desc.Width)-1 do
    begin
      P := @Pixels[Y*Integer(Desc.Width)+X];
      P^.R := 156;
      P^.G := 121;
      P^.B := 83;
      P^.A := 255;
      if Sqr((X-280)/122)+Sqr((Y-204)/154) < 1 then
      begin
        P^.B := 223;
        P^.G := 213;
        P^.R := 178;
      end;
      if ((Sqr(X-246)+Sqr(Y-166)<170) or (Sqr(X-309)+Sqr(Y-166)<170)) then
      begin
        P^.B := 54;
        P^.G := 51;
        P^.R := 65;
      end;
    end;
  Data := Default(D3D11_SUBRESOURCE_DATA);
  Data.pSysMem := @Pixels[0];
  Data.SysMemPitch := Desc.Width*SizeOf(TPIXEL_RGBA);
  Check(Device.CreateTexture2D(Desc,@Data,Framebuffer) >= 0,'Create D3D11 background frame');
  Scene.Width := Desc.Width;
  Scene.Height := Desc.Height;
  Scene.ID := 7;
  Scene.OriginID := Scene.ID;
  Obj.ID := 40;
  Obj.Handle := @Obj;
  Obj.EffectID := 11;
  Obj.EffectLayer := 9;
  Obj.OriginFrame := 120;
  HostInfo.SceneID := Scene.ID;
  HostInfo.Frame := Obj.OriginFrame;
  HostInfo.Layer := Obj.EffectLayer+3;
  HostEdit.Info := @HostInfo;
  HostEdit.GetObjectItemValue := GetItem;
  HostEdit.SetObjectItemValue := SetItem;
  HostEdit.GetFocusObject := MockFocusObject;
  HostEdit.FindEffect := MockFindEffect;
  HostEdit.GetObjectID := MockObjectID;
  HostEdit.GetEffectID := MockEffectID;
  Video.Scene := @Scene;
  Video.Edit := @HostEdit;
  Video.GetFramebufferTexture2D := MockFramebuffer;
end;

function WindowText(Window: HWND): string;
var
  Buffer: array[0..255] of WideChar;
begin
  GetWindowText(Window,Buffer,Length(Buffer));
  Result := Buffer;
end;

function WindowClass(Window: HWND): string;
var
  Buffer: array[0..255] of WideChar;
begin
  GetClassName(Window,Buffer,Length(Buffer));
  Result := Buffer;
end;

function VisibleChild(Parent: HWND; const ClassName, Title: string): HWND;
var
  Child, Match: HWND;
begin
  Result := 0;
  Child := FindWindowEx(Parent,0,nil,nil);
  while Child <> 0 do
  begin
    if IsWindowVisible(Child) and ((ClassName = '') or (WindowClass(Child) = ClassName)) and
      ((Title = '') or (WindowText(Child) = Title)) then Exit(Child);
    Match := VisibleChild(Child,ClassName,Title);
    if Match <> 0 then Exit(Match);
    Child := FindWindowEx(Parent,Child,nil,nil);
  end;
end;

function PrintWindow(Window: HWND; DC: HDC; Flags: UINT): BOOL; stdcall; external 'user32.dll';

procedure CaptureWindow(Window: HWND; const FileName: string);
var
  Bitmap: Vcl.Graphics.TBitmap;
  Png: TPngImage;
  Bounds: TRect;
  Preview: HWND;
  Sample: TPoint;
  ActualColor: TColor;
  Fit, ImageWidth, ImageHeight: Double;
begin
  GetWindowRect(Window,Bounds);
  Bitmap := Vcl.Graphics.TBitmap.Create;
  Png := TPngImage.Create;
  try
    Bitmap.PixelFormat := pf24bit;
    Bitmap.SetSize(Bounds.Right-Bounds.Left,Bounds.Bottom-Bounds.Top);
    Check(PrintWindow(Window,Bitmap.Canvas.Handle,0),'Window capture failed');
    Preview := VisibleChild(Window,'TGlassesPreview','');
    Check(Preview <> 0,'Preview surface');
    GetWindowRect(Preview,Bounds);
    Fit := Min((Bounds.Width-2)/Scene.Width,(Bounds.Height-2)/Scene.Height);
    ImageWidth := Scene.Width*Fit;
    ImageHeight := Scene.Height*Fit;
    Sample := Point(Bounds.Left+Round((Bounds.Width-ImageWidth)/2+ImageWidth*0.10),
      Bounds.Top+Round((Bounds.Height-ImageHeight)/2+ImageHeight*0.15));
    GetWindowRect(Window,Bounds);
    ActualColor := ColorToRGB(Bitmap.Canvas.Pixels[Sample.X-Bounds.Left,Sample.Y-Bounds.Top]);
    Png.Assign(Bitmap);
    Png.SaveToFile(FileName);
    Check(ActualColor = TColor(RGB(83,121,156)),Format(
      'GPU frame color in preview was %x, expected %x',[ActualColor,RGB(83,121,156)]));
  finally
    Png.Free;
    Bitmap.Free;
  end;
end;

function PreviewHash(Window: HWND): string;
var
  Preview: HWND;
  Bounds: TRect;
  Bitmap: Vcl.Graphics.TBitmap;
  Stream: TMemoryStream;
begin
  Preview := VisibleChild(Window,'TGlassesPreview','');
  Check(Preview <> 0,'Preview surface');
  GetClientRect(Preview,Bounds);
  Bitmap := Vcl.Graphics.TBitmap.Create;
  Stream := TMemoryStream.Create;
  try
    Bitmap.PixelFormat := pf24bit;
    Bitmap.SetSize(Bounds.Width,Bounds.Height);
    Check(PrintWindow(Preview,Bitmap.Canvas.Handle,1),'Preview capture failed');
    Bitmap.SaveToStream(Stream);
    Stream.Position := 0;
    Result := THashSHA2.GetHashString(Stream);
  finally
    Stream.Free;
    Bitmap.Free;
  end;
end;

function TrackbarFor(Window: HWND; Track: TGlassesTrack): HWND;
var
  ParentPage: HWND;
  MinTick, MaxTick: Integer;
begin
  Result := VisibleChild(Window,'TDarkHorizontalTrackBar','');
  if Result = 0 then Exit;
  ParentPage := GetParent(Result);
  MinTick := Round(Tracks[Track].Minimum/Tracks[Track].Step);
  MaxTick := Round(Tracks[Track].Maximum/Tracks[Track].Step);
  while (Result <> 0) and ((SendMessage(Result,TBM_GETRANGEMIN,0,0) <> MinTick) or
    (SendMessage(Result,TBM_GETRANGEMAX,0,0) <> MaxTick)) do
    Result := FindWindowEx(ParentPage,Result,'TDarkHorizontalTrackBar',nil);
end;

procedure CheckPreviewPicking(Window, Toolbar: HWND);
var
  Preview, KindIcon: HWND;
  Bounds: TRect;
  Bridge, Lens, PanEnd, WheelPoint: TPoint;
  Scale: Double;
  Before, Zoomed: string;

  procedure Click(Control: HWND; const Point: TPoint);
  begin
    SendMessage(Control,WM_LBUTTONDOWN,MK_LBUTTON,MakeLParam(Point.X,Point.Y));
    SendMessage(Control,WM_LBUTTONUP,0,MakeLParam(Point.X,Point.Y));
  end;

begin
  Preview := VisibleChild(Window,'TGlassesPreview','');
  KindIcon := VisibleChild(Toolbar,'TToolbarIconItem',GroupNames[ggKind]);
  Check((Preview <> 0) and (KindIcon <> 0),'Preview or toolbar icon missing');
  GetClientRect(Preview,Bounds);
  Scale := Min((Bounds.Width-2)/Scene.Width,(Bounds.Height-2)/Scene.Height);
  Bridge := Point(Bounds.Width div 2,Round(Bounds.Height/2+Output.Y*Scale));
  Lens := Point(Round(Bridge.X+42*Output.SX*Scale),Round(Bridge.Y+10*Output.SY*Scale));

  Before := PreviewHash(Window);
  Click(Preview,Bridge);
  Check(TrackbarFor(Window,gtBridgeWidth) <> 0,'Clicking the bridge did not open its page');
  Check(PreviewHash(Window) <> Before,'The selected bridge did not show an arrow');
  CaptureWindow(Window,TPath.Combine(ExtractFilePath(SnapshotPath),'PreviewSelection.png'));

  Click(Preview,Lens);
  Check(TrackbarFor(Window,gtLensWidth) <> 0,'Clicking the lens did not open its page');
  Click(KindIcon,Point(10,10));
  Check(PreviewHash(Window) = Before,'Changing to the type page did not clear the arrow');

  PanEnd := Point(Bridge.X+28,Bridge.Y+18);
  SendMessage(Preview,WM_LBUTTONDOWN,MK_LBUTTON,MakeLParam(Bridge.X,Bridge.Y));
  SendMessage(Preview,WM_MOUSEMOVE,MK_LBUTTON,MakeLParam(PanEnd.X,PanEnd.Y));
  SendMessage(Preview,WM_LBUTTONUP,0,MakeLParam(PanEnd.X,PanEnd.Y));
  Check(VisibleChild(Window,'TDarkHorizontalTrackBar','') = 0,'Dragging unexpectedly switched pages');
  Check(PreviewHash(Window) <> Before,'Dragging did not pan the image');

  WheelPoint := PanEnd;
  ClientToScreen(Preview,WheelPoint);
  Before := PreviewHash(Window);
  SendMessage(Preview,WM_MOUSEWHEEL,MakeWParam(0,120),MakeLParam(WheelPoint.X,WheelPoint.Y));
  Zoomed := PreviewHash(Window);
  Check(Zoomed <> Before,'Wheel zoom no longer works');
  Click(Preview,PanEnd);
  Check(TrackbarFor(Window,gtBridgeWidth) <> 0,'Picking did not follow the panned and zoomed image');
  Click(Preview,Point(6,6));
  Check(PreviewHash(Window) = Zoomed,'Clicking the background did not clear the arrow');
  Check(TrackbarFor(Window,gtBridgeWidth) <> 0,'Clicking the background switched pages');
end;

procedure OperateDialog(Window: HWND);
var
  Toolbar, Icon, Slider, ParentPage, OriginBox, CloseButton: HWND;
  Group: TGlassesGroup;
  Track: TGlassesTrack;
  NewValue: Double;
  ExpectedChoice, NewChoice: Integer;
  FirstOption: string;
  ChoiceText: array[0..255] of WideChar;
  DepthPreviewName: string;
begin
  Check(VisibleChild(Window,'TDarkButton','閉じる') <> 0,'Dark close button');
  Check(VisibleChild(Window,'TButton','キャンセル') = 0,'Cancel button must be removed');
  Check(VisibleChild(Window,'TDarkButton','正面') = 0,'Standalone preview controls must be removed');
  if DialogAction = 10 then
  begin
    Check(VisibleChild(Window,'TGlassesPreview','') <> 0,'Preview without a frame');
    PostMessage(Window,WM_CLOSE,0,0);
    Exit;
  end;
  Check(VisibleChild(Window,'TGlassesPageList','') = 0,'Sidebar list must be removed');
  Toolbar := VisibleChild(Window,'TToolbarButtons','');
  Check(Toolbar <> 0,'Group icon toolbar');
  if DialogAction = 9 then
  begin
    CheckPreviewPicking(Window,Toolbar);
    PostMessage(Window,WM_CLOSE,0,0);
    Exit;
  end;
  Group := ggBridge;
  if DialogAction = 3 then Group := ggHinge;
  if DialogAction in [4,5] then Group := ggKind;
  if DialogAction >= 6 then Group := ggTemple;
  Icon := VisibleChild(Toolbar,'TToolbarIconItem',GroupNames[Group]);
  Check(Icon <> 0,'Group toolbar icon');
  SendMessage(Icon,WM_LBUTTONDOWN,MK_LBUTTON,MakeLParam(10,10));
  SendMessage(Icon,WM_LBUTTONUP,0,MakeLParam(10,10));
  Check(VisibleChild(Window,'TDarkEdit','') = 0,'Page must not contain direct numeric entry');
  if DialogAction >= 4 then
  begin
    FirstOption := DepthOriginNames[gdoHinge];
    if DialogAction >= 6 then FirstOption := TempleDepthNames[tdmNormal];
    OriginBox := VisibleChild(Window,'TDarkComboBox','');
    while OriginBox <> 0 do
    begin
      if (SendMessage(OriginBox,CB_GETLBTEXT,0,LPARAM(@ChoiceText)) >= 0) and
        (string(ChoiceText) = FirstOption) then Break;
      OriginBox := FindWindowEx(GetParent(OriginBox),OriginBox,'TDarkComboBox',nil);
    end;
    Check(OriginBox <> 0,'Depth selector');
    case DialogAction of
      4: begin ExpectedChoice := Ord(gdoHinge); NewChoice := Ord(gdoEar) end;
      5: begin ExpectedChoice := Ord(gdoEar); NewChoice := -1 end;
      6: begin ExpectedChoice := Ord(tdmNormal); NewChoice := Ord(tdmHideBehind) end;
      7: begin ExpectedChoice := Ord(tdmHideBehind); NewChoice := Ord(tdmReflectBehind) end;
    else
      ExpectedChoice := Ord(tdmReflectBehind);
      NewChoice := -1;
    end;
    Check(SendMessage(OriginBox,CB_GETCURSEL,0,0) = ExpectedChoice,'Saved depth setting');
    if NewChoice >= 0 then
    begin
      SendMessage(OriginBox,CB_SETCURSEL,NewChoice,0);
      SendMessage(GetParent(OriginBox),WM_COMMAND,
        MakeLong(Word(GetDlgCtrlID(OriginBox)),CBN_SELCHANGE),OriginBox);
      if (DialogAction in [6,7]) and (SnapshotPath <> '') then
      begin
        if DialogAction = 6 then DepthPreviewName := 'TempleClip.png'
        else DepthPreviewName := 'TempleReflect.png';
        RedrawWindow(Window,nil,0,RDW_INVALIDATE or RDW_ALLCHILDREN or RDW_UPDATENOW);
        CaptureWindow(Window,TPath.Combine(ExtractFilePath(SnapshotPath),DepthPreviewName));
      end;
    end;
    PostMessage(Window,WM_CLOSE,0,0);
    Exit;
  end;
  Track := gtBridgeWidth;
  case DialogAction of
    1: NewValue := 34.5;
    2: NewValue := 23.2;
  else
    Track := gtFold;
    NewValue := 90;
  end;
  Slider := TrackbarFor(Window,Track);
  Check(Slider <> 0,'Trackbar for the requested setting');
  ParentPage := GetParent(Slider);
  if DialogAction = 2 then
  begin
    PreviewBeforeEdit := PreviewHash(Window);
    SendMessage(Slider,TBM_SETPOS,1,240);
    SendMessage(ParentPage,WM_HSCROLL,SB_THUMBPOSITION,Slider);
  end;
  SendMessage(Slider,TBM_SETPOS,1,Round(NewValue/Tracks[Track].Step));
  SendMessage(ParentPage,WM_HSCROLL,SB_THUMBPOSITION,Slider);

  if DialogAction = 2 then
  begin
    LiveEditPending := True;
    LiveDeadline := GetTickCount64+1800;
    Exit;
  end;

  if SnapshotPath <> '' then
  begin
    RedrawWindow(Window,nil,0,RDW_INVALIDATE or RDW_ALLCHILDREN or RDW_UPDATENOW);
    if DialogAction = 1 then CaptureWindow(Window,SnapshotPath)
    else CaptureWindow(Window,TPath.Combine(ExtractFilePath(SnapshotPath),'HingePage.png'));
  end;
  if DialogAction = 1 then
  begin
    CloseButton := VisibleChild(Window,'TDarkButton','閉じる');
    SendMessage(CloseButton,WM_LBUTTONDOWN,MK_LBUTTON,MakeLParam(8,8));
    SendMessage(CloseButton,WM_LBUTTONUP,0,MakeLParam(8,8));
  end
  else
    PostMessage(Window,WM_CLOSE,0,0);
end;

function FindDialog(Window: HWND; TimerID: LPARAM): BOOL; stdcall;
begin
  Result := True;
  if not IsWindowVisible(Window) or (WindowText(Window) <> '眼鏡の設定') then Exit;
  try
    if LiveEditPending then
    begin
      if UIError <> '' then raise Exception.Create(UIError);
      if PreviewHash(Window) = PreviewBeforeEdit then
      begin
        Check(GetTickCount64 < LiveDeadline,'Editing the trackbar never changed the preview pixels');
        Exit(False);
      end;
      Check(SettingsText[Tracks[gtBridgeWidth].Name] = '34.5','Draft was saved before closing');
      RedrawWindow(Window,nil,0,RDW_INVALIDATE or RDW_ALLCHILDREN or RDW_UPDATENOW);
      CaptureWindow(Window,TPath.Combine(ExtractFilePath(SnapshotPath),'LivePreview.png'));
      LiveEditPending := False;
      PostMessage(Window,WM_CLOSE,0,0);
    end
    else
      OperateDialog(Window);
    if not LiveEditPending then
    begin
      KillTimer(0,UINT_PTR(TimerID));
      UIActionDone := True;
    end;
  except
    on E: Exception do
    begin
      KillTimer(0,UINT_PTR(TimerID));
      LiveEditPending := False;
      UIError := E.Message+' (address '+IntToHex(NativeUInt(ExceptAddr),12)+'; EXE '+IntToHex(NativeUInt(HInstance),12)+')';
      PostMessage(Window,WM_CLOSE,0,0);
    end;
  end;
  Result := False;
end;

procedure UITick(Window: HWND; Message: UINT; TimerID: UINT_PTR; Time: DWORD); stdcall;
begin
  EnumThreadWindows(GetCurrentThreadId,@FindDialog,TimerID);
end;

procedure CheckDialog;
var
  Button: PFILTER_ITEM_BUTTON;
  Track: TGlassesTrack;
  Material: TGlassesMaterial;
  Timer: UINT_PTR;
  Action, Before: Integer;
  Value: UTF8String;
begin
  Button := FindItem('眼鏡の設定…');
  Check(Assigned(Button^.Callback2),'Object-specific settings callback');
  PrepareMockFramebuffer;
  Output.Alpha := 1;
  Output.SX := 0.65;
  Output.SY := 0.65;
  Output.SZ := 0.65;
  Output.Y := -16;
  PFILTER_ITEM_TRACK(FindItem(Tracks[gtLensHeight].Name))^.Value := 42;
  SettingsText := TDictionary<string,UTF8String>.Create;
  try
    SettingsText.Add(KindName,UTF8String(KindNames[gkFullRim]));
    SettingsText.Add(DepthOriginName,UTF8String(DepthOriginNames[gdoHinge]));
    SettingsText.Add(TempleDepthName,UTF8String(TempleDepthNames[tdmNormal]));
    SettingsText.Add(PadName,UTF8String(PadNames[psIndependent]));
    for Track := Low(TGlassesTrack) to High(TGlassesTrack) do
      SettingsText.Add(Tracks[Track].Name,UTF8String(FloatToStr(Tracks[Track].Initial,TFormatSettings.Invariant)));
    SettingsText[Tracks[gtLensHeight].Name] := '26,46,直線移動,0';
    for Material := Low(TGlassesMaterial) to High(TGlassesMaterial) do
      SettingsText.Add(Materials[Material].Name,UTF8String(IntToHex(Materials[Material].Color,6)));
    for Action := 1 to 10 do
    begin
      DialogAction := Action;
      Inc(HostInfo.Frame);
      Obj.OriginFrame := HostInfo.Frame;
      CameraMode := Ord(Action = 7);
      if Action = 9 then Output.RY := 0;
      Before := BackgroundReads;
      Scene.Flag := SCENE_FLAG_REFERENCE_FRAME;
      DrawFrame;
      Scene.Flag := 0;
      Check(BackgroundReads = Before,'A reference frame was captured');
      if Action = 10 then Framebuffer := nil;
      DrawFrame;
      if Action < 10 then
        Check((BackgroundReads = Before+1) and (RenderedReads = BackgroundReads),'Missing background or drawn frame');
      if Action = 6 then SettingsText[DepthOriginName] := UTF8String(DepthOriginNames[gdoHinge]);
      UIActionDone := False;
      UIError := '';
      Timer := SetTimer(0,0,180,@UITick);
      Check(Timer <> 0,'Dialog timer');
      try
        Button^.Callback2(@HostEdit,@Obj,'眼鏡@SYNC_Glasses',Button^.Name);
      finally
        KillTimer(0,Timer);
      end;
      Check(UIActionDone,'Modal dialog: '+UIError);
      Value := SettingsText[Tracks[gtBridgeWidth].Name];
      if Action = 1 then Check(Value = '34.5','Close button did not save the width')
      else Check(Value = '23.2','Window close did not save the width');
      Check(Writes = 1+Ord(Action >= 2)+Ord(Action >= 3)+Ord(Action >= 4)+
        Ord(Action >= 6)+Ord(Action >= 7),'Unexpected writes to the host');
      if Action in [4,5] then
        Check(SettingsText[DepthOriginName] = UTF8String(DepthOriginNames[gdoEar]),
          'Depth origin selection was not written to the host');
      if Action >= 7 then
        Check(SettingsText[TempleDepthName] = UTF8String(TempleDepthNames[tdmReflectBehind]),
          'Temple depth selection was not written to the host');
      Check(SettingsText[Tracks[gtLensHeight].Name] = '26,46,直線移動,0','Modified an animated track');
    end;
  finally
    SettingsText.Free;
    Framebuffer := nil;
  end;
  Writeln('Single AUF2 editor: paired background and frame, live slider pixels, animated settings preserved, close-to-save.');
  Writeln('Preview selection: bridge and lens pages, selection arrow, empty click, pan and wheel zoom.');
end;

procedure CheckPlugin(const Filename: string; TestUI: Boolean);
var
  Module: HMODULE;
  Initialize: TInitialize;
  Required: TRequired;
  GetTable: TGetTable;
  Uninitialize: TUninitialize;
  V: PVertex;
  KindItem, OriginItem, TempleDepthItem: PFILTER_ITEM_SELECT;
  Count, J, Translucent: Integer;
  HingeMesh, EarMesh: string;
  Camera: Boolean;
begin
  Module := LoadLibrary(PWideChar(Filename));
  if Module = 0 then RaiseLastOSError;
  Captured := TMemoryStream.Create;
  try
    Initialize := GetProcAddress(Module,'InitializePlugin');
    Required := GetProcAddress(Module,'RequiredVersion');
    GetTable := GetProcAddress(Module,'GetFilterPluginTable');
    Uninitialize := GetProcAddress(Module,'UninitializePlugin');
    Check(Assigned(Initialize) and Assigned(Required) and Assigned(GetTable) and
      Assigned(Uninitialize),'Missing AUF2 DLL exports');
    Check((Required() = 2011600) and (Initialize(2011500) = 0) and
      (Initialize(2011600) = 1),'Version gate');
    Table := GetTable();
    Check((Table <> nil) and (string(Table^.Name) = '眼鏡') and (string(Table^.Label_) = 'SYNC') and
      (Table^.Flag = FILTER_FLAG_VIDEO or FILTER_FLAG_INPUT or FILTER_FLAG_USERDATA),'Object registration');
    Check(Table^.Items[1] = FindItem(TempleDepthName),'Temple depth needs to be a top-level host selector');
    Video.Object_ := @Obj;
    Video.UserData := Table^.Func_Create(1);
    Check(Video.UserData <> nil,'Session create');
    try
      Video.SetImageData := SetImage;
      Video.SetDefaultAnchor := SetAnchor;
      Video.SetCullingState := SetCulling;
      Video.GetOutputImageParam := GetOutput;
      Video.DrawPoly := DrawPoly;
      Video.GetCameraMode := GetCamera;
      Output.SX := 1;
      Output.SY := 1;
      Output.SZ := 1;
      Output.Alpha := 1;
      Output.RY := -33;
      KindItem := FindItem(KindName);
      Check((KindItem^.Value = Ord(gkFullRim)) and
        (string(KindItem^.List[0].Name) = string(KindNames[gkFullRim])) and
        (KindItem^.List[0].Value = Ord(gkFullRim)) and
        (string(KindItem^.List[1].Name) = string(KindNames[gkRound])) and
        (KindItem^.List[1].Value = Ord(gkRound)) and (KindItem^.List[2].Name = nil),
        'AviUtl2 kind selector');
      OriginItem := FindItem(DepthOriginName);
      Check(OriginItem^.Value = Ord(gdoHinge),'AUF2 default origin must be the hinge');
      DrawFrame;
      Check((CameraCalls = 0) and (DrawCalls > 0) and (Captured.Size > 0),'2.1.16 standard path');
      CheckSorted(Vec(-Sin(DegToRad(Output.RY)),0,Cos(DegToRad(Output.RY))));
      Captured.Position := 0;
      HingeMesh := THashSHA2.GetHashString(Captured);
      Count := Captured.Size div SizeOf(TVertexColorNorm);
      OriginItem^.Value := Ord(gdoEar);
      DrawFrame;
      Check(Captured.Size = Count*SizeOf(TVertexColorNorm),'Ear-origin mesh changed vertex count');
      Captured.Position := 0;
      EarMesh := THashSHA2.GetHashString(Captured);
      Check(EarMesh <> HingeMesh,'Renderer did not invalidate the mesh when the origin changed');
      OriginItem^.Value := Ord(gdoHinge);
      DrawFrame;
      Captured.Position := 0;
      Check(THashSHA2.GetHashString(Captured) = HingeMesh,'Hinge origin did not restore the mesh');
      Writeln('Standard three-quarter hinge mesh SHA256: ',HingeMesh);
      Writeln('Standard three-quarter ear mesh SHA256: ',EarMesh);
      KindItem^.Value := Ord(gkRound);
      DrawFrame;
      Check(Captured.Size = Count*SizeOf(TVertexColorNorm),'Round frames lost geometry');
      Captured.Position := 0;
      Check(THashSHA2.GetHashString(Captured) <> HingeMesh,'Kind selector did not rebuild the frame');
      KindItem^.Value := Ord(gkFullRim);
      DrawFrame;
      Captured.Position := 0;
      Check(THashSHA2.GetHashString(Captured) = HingeMesh,'Switching back did not restore the full rim');
      Writeln('AUF2: both kind choices, round rendering, and switching back.');

      Check(Initialize(2011700) = 1,'2.1.17 version gate');
      for Camera := False to True do
      begin
        CameraMode := Ord(Camera);
        DrawFrame;
        Check((CameraCalls = 1) and (Captured.Size = Count*SizeOf(TVertexColorNorm)),'Camera dispatch');
        V := Captured.Memory;
        Translucent := 0;
        for J := 0 to Count-1 do
          if V[J].A < 1 then
          begin
            Inc(Translucent);
            Check(Abs(V[J].A-0.04)<0.001,'Default lens alpha');
          end
          else if Camera then Check(Translucent = 0,'Transparent geometry was sent before opaque');
        Check(Translucent > 0,'Default lens vertices');
      end;

      TempleDepthItem := FindItem(TempleDepthName);
      Check(TempleDepthItem^.Value = Ord(tdmNormal),'Default temple depth must be normal');
      TempleDepthItem^.Value := Ord(tdmHideBehind);
      DrawFrame;
      Check((Captured.Size > 0) and (Captured.Size < Count*SizeOf(TVertexColorNorm)),
        'Camera path did not remove rear temple faces');
      TempleDepthItem^.Value := Ord(tdmReflectBehind);
      DrawFrame;
      Check(Captured.Size > Count*SizeOf(TVertexColorNorm),'Camera path did not split and reflect rear faces');
      TempleDepthItem^.Value := Ord(tdmNormal);

      PFILTER_ITEM_TRACK(FindItem(Tracks[gtTransparency].Name))^.Value := 100;
      DrawFrame;
      Check(Captured.Size = (Count-Translucent)*SizeOf(TVertexColorNorm),'Invisible lens must be skipped');
      CancelSubmission := True;
      DrawFrame;
      Check(DrawCalls = 1,'Early DrawPoly failure');
      CancelSubmission := False;
      Output.Alpha := 0;
      DrawFrame;
      Check(DrawCalls = 0,'Invisible object submitted triangles');
      if TestUI then CheckDialog;
    finally
      Table^.Func_Destroy(1,Video.UserData);
      Uninitialize;
    end;
    Writeln('AUF2: registration, alpha, sorting, camera modes, draw abort.');
  finally
    Captured.Free;
    FreeLibrary(Module);
  end;
end;

begin
  try
    Check(ParamCount >= 1,'Usage: Glasses_RenderTests <auf2> [preview.png]');
    if ParamCount > 1 then SnapshotPath := ExpandFileName(ParamStr(2));
    CheckHingeOrigin;
    CheckTempleDepth;
    CheckRoundLens;
    CheckModels(gkFullRim);
    CheckModels(gkRound);
    CheckPlugin(ExpandFileName(ParamStr(1)),ParamCount > 1);
  except
    on E: Exception do
    begin
      Writeln(ErrOutput,E.ClassName,': ',E.Message,' (RVA ',IntToHex(NativeUInt(ExceptAddr)-NativeUInt(HInstance),8),')');
      Halt(1);
    end;
  end;
end.
