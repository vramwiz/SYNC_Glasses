unit Glasses_Settings;

// Copyright (c) 2026 VRAMの魔術師
// SPDX-License-Identifier: GPL-3.0-only
// 形状・材質の初期値と調整範囲を、ホスト登録とプレビューで共有する。

interface

type
  TGlassesRim = (grFull, grHalf, grUnder, grRimless);
  TGlassesLens = (glStandard, glRound, glFox, glTeardrop, glHexagon);
  TLensOpacityMode = (lomUniform, lomGradient);
  TGlassesDepthOrigin = (gdoHinge, gdoEar);
  TTempleDepthMode = (tdmNormal, tdmHideBehind, tdmReflectBehind);
  TPadStyle = (psIndependent, psIntegrated, psNone);
  TGlassesGroup = (ggKind, ggBridge, ggLens, ggHinge, ggTemple, ggTip, ggPad, ggColor);
  TGlassesTrack = (gtBridgeWidth, gtBridgeThickness,
    gtLensShape, gtLensWidth, gtLensHeight, gtRimThickness, gtRimAngle,
    gtEndpieceLength, gtEndpieceThickness, gtJointCorrection, gtFold,
    gtTempleLength, gtTempleThickness, gtTempleSpread, gtTemplePitch,
    gtTipLength, gtTipThickness, gtTipBend, gtTipStart,
    gtPadSize, gtPadY, gtPadZ, gtPadSpacing, gtTransparency,
    gtTransparencyTop, gtTransparencyBottom, gtBodyScale);
  TGlassesTrackSet = set of TGlassesTrack;
  TGlassesMaterial = (gmFrame, gmLens, gmTemple, gmTip, gmMetal, gmPad);
  TTrackDefinition = record
    Name: PWideChar;                   // AviUtl2が保存にも使用する項目名。
    Group: TGlassesGroup;              // 設定画面の所属ページ。
    Initial, Minimum, Maximum, Step: Double; // 登録時の初期値、範囲、刻み。
  end;
  TMaterialDefinition = record
    Name: PWideChar;
    Color: Cardinal; // RRGGBB
  end;
  TGlassesSettings = record
    Values: array[TGlassesTrack] of Double;      // モデル座標、角度（度）、または百分率。
    Colors: array[TGlassesMaterial] of Cardinal; // RRGGBBの部位別色。
    Rim: TGlassesRim;
    Lens: TGlassesLens;
    LensOpacity: TLensOpacityMode;
    DepthOrigin: TGlassesDepthOrigin;  // モデルのZ=0と回転時の支点。
    TempleDepth: TTempleDepthMode;     // Z=0より奥のテンプルとモダンの扱い。
    Pads: TPadStyle;                  // 鼻パッドの作り方と有無。
  end;

const
  GroupNames: array[TGlassesGroup] of PWideChar =
    ('眼鏡の種類','ブリッジ','レンズ・リム','ヨロイ・丁番','テンプル',
     'モダン','鼻パッド・クリングス','色');
  RimNames: array[TGlassesRim] of PWideChar = ('フルリム','ハーフリム','アンダーリム','リムレス');
  LensNames: array[TGlassesLens] of PWideChar =
    ('標準','丸型','フォックス','ティアドロップ','ヘキサゴン');
  DepthOriginNames: array[TGlassesDepthOrigin] of PWideChar = ('丁番（立ち絵向け）','耳（装着位置）');
  PadNames: array[TPadStyle] of PWideChar = ('独立型（クリングス付き）','フレーム一体型','なし');
  RimName: PWideChar = 'リム構造';
  LensName: PWideChar = 'レンズ形状';
  LensOpacityName: PWideChar = 'レンズ透明度方式';
  LensOpacityNames: array[TLensOpacityMode] of PWideChar = ('均一','グラデーション');
  DepthOriginName: PWideChar = 'Z基準';
  TempleDepthName: PWideChar = '奥側の描画';
  TempleDepthNames: array[TTempleDepthMode] of PWideChar =
    ('通常','奥側を非表示','奥側を手前へ反転（試験）');
  PadName: PWideChar = '鼻パッド方式';
  Tracks: array[TGlassesTrack] of TTrackDefinition = (
    (Name:'ブリッジ幅'; Group:ggBridge; Initial:20; Minimum:6; Maximum:100; Step:0.1),
    (Name:'ブリッジ太さ'; Group:ggBridge; Initial:2.8; Minimum:0.8; Maximum:12; Step:0.1),
    (Name:'レンズ丸み'; Group:ggLens; Initial:45; Minimum:0; Maximum:100; Step:1),
    (Name:'レンズ幅'; Group:ggLens; Initial:52; Minimum:14; Maximum:160; Step:0.1),
    (Name:'レンズ高さ'; Group:ggLens; Initial:36; Minimum:10; Maximum:130; Step:0.1),
    (Name:'リム太さ'; Group:ggLens; Initial:3.2; Minimum:0.8; Maximum:14; Step:0.1),
    (Name:'リム角度'; Group:ggLens; Initial:0; Minimum:-40; Maximum:40; Step:0.1),
    (Name:'ヨロイ長さ'; Group:ggHinge; Initial:8; Minimum:3; Maximum:36; Step:0.1),
    (Name:'ヨロイ太さ'; Group:ggHinge; Initial:3.5; Minimum:1.2; Maximum:16; Step:0.1),
    (Name:'接続角度補正'; Group:ggHinge; Initial:0; Minimum:-20; Maximum:20; Step:0.1),
    (Name:'折りたたみ角度'; Group:ggHinge; Initial:0; Minimum:0; Maximum:90; Step:0.1),
    (Name:'テンプル長さ'; Group:ggTemple; Initial:100; Minimum:24; Maximum:300; Step:0.1),
    (Name:'テンプル太さ'; Group:ggTemple; Initial:3.5; Minimum:1; Maximum:18; Step:0.1),
    (Name:'テンプル開き角度'; Group:ggTemple; Initial:5; Minimum:-30; Maximum:42; Step:0.1),
    (Name:'テンプル上下角度'; Group:ggTemple; Initial:0; Minimum:-35; Maximum:35; Step:0.1),
    (Name:'モダン長さ'; Group:ggTip; Initial:38; Minimum:5; Maximum:120; Step:0.1),
    (Name:'モダン太さ'; Group:ggTip; Initial:4.6; Minimum:1; Maximum:20; Step:0.1),
    (Name:'モダン曲げ角度'; Group:ggTip; Initial:46; Minimum:0; Maximum:100; Step:0.1),
    (Name:'モダン曲げ開始位置'; Group:ggTip; Initial:20; Minimum:0; Maximum:90; Step:1),
    (Name:'鼻パッド大きさ'; Group:ggPad; Initial:10; Minimum:2; Maximum:26; Step:0.1),
    (Name:'鼻パッド上下位置'; Group:ggPad; Initial:8; Minimum:-22; Maximum:38; Step:0.1),
    (Name:'鼻パッド奥行位置'; Group:ggPad; Initial:6; Minimum:1; Maximum:32; Step:0.1),
    (Name:'鼻パッド左右間隔'; Group:ggPad; Initial:18; Minimum:6; Maximum:92; Step:0.1),
    (Name:'レンズ透明度'; Group:ggColor; Initial:96; Minimum:0; Maximum:100; Step:1),
    (Name:'レンズ上端透明度'; Group:ggColor; Initial:28; Minimum:0; Maximum:100; Step:1),
    (Name:'レンズ下端透明度'; Group:ggColor; Initial:90; Minimum:0; Maximum:100; Step:1),
    (Name:'本体表示倍率'; Group:ggKind; Initial:100; Minimum:1; Maximum:400; Step:0.1)
  );
  Materials: array[TGlassesMaterial] of TMaterialDefinition = (
    (Name:'フレーム色'; Color:$342633), (Name:'レンズ色'; Color:$EFF7FA),
    (Name:'テンプル色'; Color:$342633), (Name:'モダン色'; Color:$433343),
    (Name:'金具色'; Color:$A69587), (Name:'鼻パッド色'; Color:$CCC2BA)
  );

// 新規オブジェクトに使う初期値を返す。
function DefaultGlassesSettings: TGlassesSettings;
// 描画キャッシュの再利用と、編集差分の有無の判断に使う。
function GlassesSettingsEqual(const A, B: TGlassesSettings): Boolean;
// 値が有限であることを確かめ、ホストと同じ範囲に制限する。
function LimitTrack(Track: TGlassesTrack; Value: Double): Double;
// 使用中の上下端の透明度（%）を返す。完全に透明な場合の戻り値はFalse。
function GetLensTransparency(const Settings: TGlassesSettings; out Top, Bottom: Double): Boolean;

implementation

uses System.Math, System.SysUtils;

function DefaultGlassesSettings: TGlassesSettings;
var
  Track: TGlassesTrack;
  Material: TGlassesMaterial;
begin
  Result := Default(TGlassesSettings);
  Result.DepthOrigin := gdoHinge;
  for Track := Low(TGlassesTrack) to High(TGlassesTrack) do
    Result.Values[Track] := Tracks[Track].Initial;
  for Material := Low(TGlassesMaterial) to High(TGlassesMaterial) do
    Result.Colors[Material] := Materials[Material].Color;
end;

function GlassesSettingsEqual(const A, B: TGlassesSettings): Boolean;
begin
  Result := (A.Rim = B.Rim) and (A.Lens = B.Lens) and (A.DepthOrigin = B.DepthOrigin) and
    (A.TempleDepth = B.TempleDepth) and (A.Pads = B.Pads) and (A.LensOpacity = B.LensOpacity) and
    CompareMem(@A.Values,@B.Values,SizeOf(A.Values)) and
    CompareMem(@A.Colors,@B.Colors,SizeOf(A.Colors));
end;

function LimitTrack(Track: TGlassesTrack; Value: Double): Double;
begin
  if IsNan(Value) or IsInfinite(Value) then Exit(Tracks[Track].Initial);
  Result := EnsureRange(Value, Tracks[Track].Minimum, Tracks[Track].Maximum);
end;

function GetLensTransparency(const Settings: TGlassesSettings; out Top, Bottom: Double): Boolean;
begin
  if Settings.LensOpacity = lomGradient then
  begin
    Top := Settings.Values[gtTransparencyTop];
    Bottom := Settings.Values[gtTransparencyBottom];
  end
  else
  begin
    Top := Settings.Values[gtTransparency];
    Bottom := Top;
  end;
  Result := (Top < 100) or (Bottom < 100);
end;

end.
