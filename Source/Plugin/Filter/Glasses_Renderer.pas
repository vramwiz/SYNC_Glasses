unit Glasses_Renderer;

// Copyright (c) 2026 VRAMの魔術師
// SPDX-License-Identifier: GPL-3.0-only
// AviUtl2 のカメラと標準描画を使い、眼鏡の法線付き頂点を送出する。

interface

uses AviUtl2FilterTypes, Glasses_Mesh, Glasses_Model, Glasses_Settings;

type
  TGlassesRenderer = class
  private
    FSettings: TGlassesSettings;
    FModel: TGlassesModel;
    FOpaque, FTransparent, FSorted: TArray<TVertexColorNorm>;
    FSortedAxis: TVec3;
    FSortedValid: Boolean;
    procedure Prepare(const Settings: TGlassesSettings);
    procedure SortForView(const Axis: TVec3);
  public
    // Video はこの処理中だけ借用する。設定が同じフレームではメッシュを再利用する。
    procedure Draw(Video: PFILTER_PROC_VIDEO; const Settings: TGlassesSettings;
      HasCameraAPI: Boolean);
  end;

implementation

uses System.Math, System.SysUtils, System.Generics.Collections, System.Generics.Defaults;

const
  WhitePixel: TPIXEL_RGBA = (R:255; G:255; B:255; A:255);
  MaxDrawVertices = 12288;

type
  TDepthTriangle = record
    Offset: Integer;      // 対応する頂点配列での三角形の始点。
    Depth: Single;       // 現在の視点軸への投影距離。
    Transparent: Boolean; // 同一深度なら不透明な面を先に送る。
  end;

procedure TGlassesRenderer.Prepare(const Settings: TGlassesSettings);
var
  Part: TGlassesMeshPart;
  OpaqueCount, AlphaCount, Count: Integer;
begin
  if (Length(FModel.Parts) > 0) and GlassesSettingsEqual(FSettings,Settings) then Exit;
  FModel := BuildGlasses(Settings);
  OpaqueCount := 0;
  AlphaCount := 0;
  for Part in FModel.Parts do
    if Part.Vertices[0].A < 1 then Inc(AlphaCount,Length(Part.Vertices))
    else Inc(OpaqueCount,Length(Part.Vertices));
  SetLength(FOpaque,OpaqueCount);
  SetLength(FTransparent,AlphaCount);
  OpaqueCount := 0;
  AlphaCount := 0;
  for Part in FModel.Parts do
  begin
    Count := Length(Part.Vertices);
    if Part.Vertices[0].A < 1 then
    begin
      Move(Part.Vertices[0],FTransparent[AlphaCount],Count*SizeOf(TVertexColorNorm));
      Inc(AlphaCount,Count);
    end
    else
    begin
      Move(Part.Vertices[0],FOpaque[OpaqueCount],Count*SizeOf(TVertexColorNorm));
      Inc(OpaqueCount,Count);
    end;
  end;
  FSortedValid := False;
  FSettings := Settings;
end;

function DepthAxis(const Output: TOBJECT_IMAGE_PARAM): TVec3;
var
  SX, CX, SY, CY: Double;
begin
  SinCos(DegToRad(Output.RX),SX,CX);
  SinCos(DegToRad(Output.RY),SY,CY);
  Result := Normalize(Vec(-SY*Output.SX,SX*CY*Output.SY,CX*CY*Output.SZ));
end;

procedure AddDepthFaces(const Vertices: TArray<TVertexColorNorm>; const Axis: TVec3; Transparent: Boolean;
  var Triangles: TArray<TDepthTriangle>; var Count: Integer);
var
  A, B, C: TVertexColorNorm;
  J: Integer;
begin
  for J := 0 to Length(Vertices) div 3-1 do
  begin
    A := Vertices[3*J];
    B := Vertices[3*J+1];
    C := Vertices[3*J+2];
    Triangles[Count].Depth := (A.X+B.X+C.X)*Axis.X+
      (A.Y+B.Y+C.Y)*Axis.Y+(A.Z+B.Z+C.Z)*Axis.Z;
    Triangles[Count].Offset := 3*J;
    Triangles[Count].Transparent := Transparent;
    Inc(Count);
  end;
end;

procedure TGlassesRenderer.SortForView(const Axis: TVec3);
var
  Triangles: TArray<TDepthTriangle>;
  I, Count: Integer;

begin
  if FSortedValid and CompareMem(@FSortedAxis,@Axis,SizeOf(Axis)) then Exit;
  SetLength(Triangles,(Length(FOpaque)+Length(FTransparent)) div 3);
  Count := 0;
  AddDepthFaces(FOpaque,Axis,False,Triangles,Count);
  AddDepthFaces(FTransparent,Axis,True,Triangles,Count);
  TArray.Sort<TDepthTriangle>(Triangles,TComparer<TDepthTriangle>.Construct(
    function(const A, B: TDepthTriangle): Integer
    begin
      if A.Depth > B.Depth then Exit(-1);
      if A.Depth < B.Depth then Exit(1);
      Result := Ord(A.Transparent)-Ord(B.Transparent);
      if Result = 0 then Result := A.Offset-B.Offset;
    end));
  SetLength(FSorted,Count*3);
  for I := 0 to High(Triangles) do
    if Triangles[I].Transparent then
      Move(FTransparent[Triangles[I].Offset],FSorted[I*3],3*SizeOf(TVertexColorNorm))
    else
      Move(FOpaque[Triangles[I].Offset],FSorted[I*3],3*SizeOf(TVertexColorNorm));
  FSortedAxis := Axis;
  FSortedValid := True;
end;

function Submit(Video: PFILTER_PROC_VIDEO; const Vertices: TArray<TVertexColorNorm>): Boolean;
var
  Offset, Count: Integer;
begin
  Offset := 0;
  while Offset < Length(Vertices) do
  begin
    Count := Min(MaxDrawVertices,Length(Vertices)-Offset);
    if not Video^.DrawPoly(VERTEX_TRIANGLE_COLOR_NORM,@Vertices[Offset],Count,nil) then
      Exit(False);
    Inc(Offset,Count);
  end;
  Result := True;
end;

procedure TGlassesRenderer.Draw(Video: PFILTER_PROC_VIDEO;
  const Settings: TGlassesSettings; HasCameraAPI: Boolean);
var
  Output: TOBJECT_IMAGE_PARAM;
  CameraDepth, HasOutput: Boolean;
  Axis: TVec3;
begin
  if not Assigned(Video^.DrawPoly) or not Assigned(Video^.SetImageData) then Exit;
  Video^.SetImageData(@WhitePixel,1,1);
  Prepare(Settings);
  if Assigned(Video^.SetDefaultAnchor) then
    Video^.SetDefaultAnchor(FModel.AnchorWidth,FModel.AnchorHeight);
  HasOutput := Assigned(Video^.GetOutputImageParam) and
    Video^.GetOutputImageParam(nil,0,@Output,SizeOf(Output));
  if HasOutput and (Output.Alpha <= 0) then Exit;
  CameraDepth := (Video^.Object_^.Flag and OBJECT_FLAG_CAMERA_TARGET) <> 0;
  if HasCameraAPI and Assigned(Video^.GetCameraMode) then
    CameraDepth := Video^.GetCameraMode() <> 0;
  CameraDepth := CameraDepth and (not HasOutput or (Output.Alpha >= 1));

  try
    if Assigned(Video^.SetCullingState) then Video^.SetCullingState(True);
    if CameraDepth then
    begin
      // 不透明のフレームを深度に先に書いてからレンズを合成する。
      if Submit(Video,FOpaque) then Submit(Video,FTransparent);
    end
    else
    begin
      Axis := Vec(0,0,1);
      if HasOutput then Axis := DepthAxis(Output);
      SortForView(Axis);
      Submit(Video,FSorted);
    end;
  finally
    if Assigned(Video^.SetCullingState) then Video^.SetCullingState(False);
  end;
end;

end.
