unit Glasses_Mesh;

// Copyright (c) 2026 VRAMの魔術師
// SPDX-License-Identifier: GPL-3.0-only
// 曲面・断面のスイープから、色と法線を持つ AviUtl2 形式の三角形を生成する。
// 座標は StandFan と同じ X 右、Y 下、Z 奥。色は乗算済みアルファで出力する。

interface

uses AviUtl2FilterTypes;

type
  TVec3 = record
    X, Y, Z: Single;
  end;

  TCrossSection = record
    Center: TVec3;
    RadiusU, RadiusV: Single;
  end;

  TSurfaceVertex = record
    Position, Normal: TVec3;
  end;

  TGlassesMeshBuilder = record
  private
    FVertices: TArray<TVertexColorNorm>;
    FCount: Integer;
    procedure AddVertex(const V: TSurfaceVertex);
  public
    Color: Cardinal;
    Alpha: Single;
    procedure Triangle(const A, B, C: TSurfaceVertex);
    procedure Quad(const A, B, C, D: TSurfaceVertex);
    // RefU は最初の半径方向の目安。開いた経路には両端面を付ける。
    procedure Sweep(const Path: array of TCrossSection; const RefU: TVec3;
      Closed: Boolean; Sides: Integer = 10);
    // 薄い独立部品を楕円体として生成する。
    procedure Ellipsoid(const Center, U, V, W: TVec3);
    // 完成した頂点列を部品へ移し、ビルダーを空にする。
    function Finish: TArray<TVertexColorNorm>;
  end;

function Vec(X, Y, Z: Single): TVec3;
function Add(const A, B: TVec3): TVec3;
function Subtract(const A, B: TVec3): TVec3;
function Scale(const V: TVec3; Factor: Single): TVec3;
function Dot(const A, B: TVec3): Single;
function Cross(const A, B: TVec3): TVec3;
function Normalize(const V: TVec3): TVec3;
function Distance(const A, B: TVec3): Single;
function Surface(const P, N: TVec3): TSurfaceVertex;
function Section(const P: TVec3; U, V: Single): TCrossSection;
// Z=0でメッシュを切り、Z>0の部分を除去するか、Z=0を鏡面として手前側へ返す。
function ClipAtDepthOrigin(const Vertices: TArray<TVertexColorNorm>;
  ReflectBehind: Boolean): TArray<TVertexColorNorm>;

implementation

uses System.Math;

const
  KeyLight: TVec3 = (X:-0.38; Y:-0.52; Z:-0.765);

function Vec(X, Y, Z: Single): TVec3;
begin
  Result.X := X;
  Result.Y := Y;
  Result.Z := Z;
end;

function Add(const A, B: TVec3): TVec3;
begin
  Result := Vec(A.X+B.X, A.Y+B.Y, A.Z+B.Z);
end;

function Subtract(const A, B: TVec3): TVec3;
begin
  Result := Vec(A.X-B.X, A.Y-B.Y, A.Z-B.Z);
end;

function Scale(const V: TVec3; Factor: Single): TVec3;
begin
  Result := Vec(V.X*Factor, V.Y*Factor, V.Z*Factor);
end;

function Dot(const A, B: TVec3): Single;
begin
  Result := A.X*B.X + A.Y*B.Y + A.Z*B.Z;
end;

function Cross(const A, B: TVec3): TVec3;
begin
  Result := Vec(A.Y*B.Z-A.Z*B.Y, A.Z*B.X-A.X*B.Z, A.X*B.Y-A.Y*B.X);
end;

function Normalize(const V: TVec3): TVec3;
var
  LengthSquared: Single;
begin
  LengthSquared := Dot(V,V);
  Result := V;
  if LengthSquared > 0 then Result := Scale(V,1/Sqrt(LengthSquared));
end;

function Distance(const A, B: TVec3): Single;
var
  Delta: TVec3;
begin
  Delta := Subtract(A,B);
  Result := Sqrt(Dot(Delta,Delta));
end;

function Surface(const P, N: TVec3): TSurfaceVertex;
begin
  Result.Position := P;
  Result.Normal := N;
end;

function Section(const P: TVec3; U, V: Single): TCrossSection;
begin
  Result.Center := P;
  Result.RadiusU := U;
  Result.RadiusV := V;
end;

procedure TGlassesMeshBuilder.AddVertex(const V: TSurfaceVertex);
var
  Light, Specular: Single;
begin
  if FCount = Length(FVertices) then SetLength(FVertices,Max(192,FCount*2));
  Specular := 18*Sqr(Sqr(Max(0,Dot(V.Normal,KeyLight))));
  Light := 0.60+0.40*Max(0,Dot(V.Normal,KeyLight));
  with FVertices[FCount] do
  begin
    X := V.Position.X;
    Y := V.Position.Y;
    Z := V.Position.Z;
    NX := V.Normal.X;
    NY := V.Normal.Y;
    NZ := V.Normal.Z;
    R := Min(255,((Color shr 16) and 255)*Light+Specular)*Alpha/255;
    G := Min(255,((Color shr 8) and 255)*Light+Specular)*Alpha/255;
    B := Min(255,(Color and 255)*Light+Specular)*Alpha/255;
    A := Alpha;
  end;
  Inc(FCount);
end;

procedure TGlassesMeshBuilder.Triangle(const A, B, C: TSurfaceVertex);
var
  N: TVec3;
begin
  N := Cross(Subtract(B.Position,A.Position),Subtract(C.Position,A.Position));
  if Dot(N,N) < 1E-12 then Exit;
  AddVertex(A);
  // DrawPoly の時計回りの表面順序に揃える。法線は外向きを維持する。
  if Dot(N,Add(Add(A.Normal,B.Normal),C.Normal)) < 0 then
  begin
    AddVertex(B);
    AddVertex(C);
  end
  else
  begin
    AddVertex(C);
    AddVertex(B);
  end;
end;

procedure TGlassesMeshBuilder.Quad(const A, B, C, D: TSurfaceVertex);
begin
  Triangle(A,B,C);
  Triangle(A,C,D);
end;

procedure TGlassesMeshBuilder.Sweep(const Path: array of TCrossSection;
  const RefU: TVec3; Closed: Boolean; Sides: Integer);
var
  Rings: TArray<TSurfaceVertex>;
  I, J, Next, Prev, Corner, RingCount: Integer;
  Tangent, U, V, P, N, CapNormal: TVec3;
  S, C: Double;
begin
  RingCount := Length(Path);
  if RingCount < 2 then Exit;
  SetLength(Rings,RingCount*Sides);
  for I := 0 to RingCount-1 do
  begin
    if Closed then
    begin
      Prev := (I+RingCount-1) mod RingCount;
      Next := (I+1) mod RingCount;
    end
    else
    begin
      Prev := Max(0,I-1);
      Next := Min(RingCount-1,I+1);
    end;
    Tangent := Normalize(Subtract(Path[Next].Center,Path[Prev].Center));
    U := Subtract(RefU,Scale(Tangent,Dot(RefU,Tangent)));
    if Dot(U,U) < 1E-5 then
      U := Cross(Tangent,Vec(1,0,0));
    U := Normalize(U);
    V := Normalize(Cross(Tangent,U));
    for J := 0 to Sides-1 do
    begin
      SinCos(2*Pi*J/Sides,S,C);
      P := Add(Path[I].Center,Add(Scale(U,C*Path[I].RadiusU),Scale(V,S*Path[I].RadiusV)));
      N := Normalize(Add(Scale(U,C/Path[I].RadiusU),Scale(V,S/Path[I].RadiusV)));
      Rings[I*Sides+J] := Surface(P,N);
    end;
  end;
  for I := 0 to RingCount-1 do
  begin
    if (I = RingCount-1) and not Closed then Break;
    Next := (I+1) mod RingCount;
    for J := 0 to Sides-1 do
    begin
      Corner := (J+1) mod Sides;
      Quad(Rings[I*Sides+J],Rings[I*Sides+Corner],
        Rings[Next*Sides+Corner],Rings[Next*Sides+J]);
    end;
  end;
  if Closed then Exit;
  for I in [0,1] do
  begin
    if I = 0 then
    begin
      Prev := 0;
      Next := 1;
    end
    else
    begin
      Prev := RingCount-1;
      Next := RingCount-2;
    end;
    CapNormal := Normalize(Subtract(Path[Prev].Center,Path[Next].Center));
    for J := 0 to Sides-1 do
      Triangle(Surface(Path[Prev].Center,CapNormal),
        Surface(Rings[Prev*Sides+J].Position,CapNormal),
        Surface(Rings[Prev*Sides+(J+1) mod Sides].Position,CapNormal));
  end;
end;

procedure TGlassesMeshBuilder.Ellipsoid(const Center, U, V, W: TVec3);
const
  Latitudes = 8;
  Longitudes = 16;
var
  Grid: array[0..Latitudes,0..Longitudes-1] of TSurfaceVertex;
  I, J, K: Integer;
  SU, CU, SV, CV: Double;
  P, N: TVec3;
begin
  for I := 0 to Latitudes do
  begin
    SinCos(Pi*I/Latitudes,SV,CV);
    for J := 0 to Longitudes-1 do
    begin
      SinCos(2*Pi*J/Longitudes,SU,CU);
      P := Add(Add(Scale(U,SV*CU),Scale(V,CV)),Scale(W,SV*SU));
      N := Add(Add(Scale(U,SV*CU/Dot(U,U)),Scale(V,CV/Dot(V,V))),
        Scale(W,SV*SU/Dot(W,W)));
      Grid[I,J] := Surface(Add(Center,P),Normalize(N));
    end;
  end;
  for I := 0 to Latitudes-1 do
    for J := 0 to Longitudes-1 do
    begin
      K := (J+1) mod Longitudes;
      Quad(Grid[I,J],Grid[I,K],Grid[I+1,K],Grid[I+1,J]);
    end;
end;

function TGlassesMeshBuilder.Finish: TArray<TVertexColorNorm>;
begin
  SetLength(FVertices,FCount);
  Result := FVertices;
  FVertices := nil;
  FCount := 0;
end;

function ClipAtDepthOrigin(const Vertices: TArray<TVertexColorNorm>;
  ReflectBehind: Boolean): TArray<TVertexColorNorm>;
var
  I, Used: Integer;
  Triangle: array[0..2] of TVertexColorNorm;

  function Intersection(const A, B: TVertexColorNorm): TVertexColorNorm;
  var
    T: Single;
    N: TVec3;
  begin
    T := A.Z/(A.Z-B.Z);
    Result.X := A.X+(B.X-A.X)*T;
    Result.Y := A.Y+(B.Y-A.Y)*T;
    Result.Z := 0;
    Result.R := A.R+(B.R-A.R)*T;
    Result.G := A.G+(B.G-A.G)*T;
    Result.B := A.B+(B.B-A.B)*T;
    Result.A := A.A+(B.A-A.A)*T;
    N := Normalize(Vec(A.NX+(B.NX-A.NX)*T,A.NY+(B.NY-A.NY)*T,A.NZ+(B.NZ-A.NZ)*T));
    Result.NX := N.X;
    Result.NY := N.Y;
    Result.NZ := N.Z;
  end;

  procedure Emit(const A, B, C: TVertexColorNorm);
  begin
    if Used+3 > Length(Result) then SetLength(Result,Max(Used+3,Length(Result)*2));
    Result[Used] := A;
    Result[Used+1] := B;
    Result[Used+2] := C;
    Inc(Used,3);
  end;

  procedure EmitHalf(Behind: Boolean);
  var
    Face: array[0..3] of TVertexColorNorm;
    A, B: TVertexColorNorm;
    Count, J: Integer;
  begin
    Count := 0;
    A := Triangle[2];
    for B in Triangle do
    begin
      if ((A.Z < 0) and (B.Z > 0)) or ((A.Z > 0) and (B.Z < 0)) then
      begin
        Face[Count] := Intersection(A,B);
        Inc(Count);
      end;
      if ((not Behind) and (B.Z <= 0)) or (Behind and (B.Z >= 0)) then
      begin
        Face[Count] := B;
        Inc(Count);
      end;
      A := B;
    end;
    if Count < 3 then Exit;
    if Behind then
      for J := 0 to Count-1 do
      begin
        Face[J].Z := -Face[J].Z;
        Face[J].NZ := -Face[J].NZ;
      end;
    for J := 1 to Count-2 do
      if Behind then Emit(Face[0],Face[J+1],Face[J])
      else Emit(Face[0],Face[J],Face[J+1]);
  end;

begin
  SetLength(Result,Length(Vertices));
  Used := 0;
  I := 0;
  while I < Length(Vertices) do
  begin
    Triangle[0] := Vertices[I];
    Triangle[1] := Vertices[I+1];
    Triangle[2] := Vertices[I+2];
    if (Triangle[0].Z <= 0) and (Triangle[1].Z <= 0) and (Triangle[2].Z <= 0) then
      Emit(Triangle[0],Triangle[1],Triangle[2])
    else
    begin
      // 平面をまたぐ三角形だけ境界で分割する。反転分は表裏の頂点順も戻す。
      EmitHalf(False);
      if ReflectBehind then EmitHalf(True);
    end;
    Inc(I,3);
  end;
  SetLength(Result,Used);
end;

end.
