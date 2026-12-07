unit Glasses_ReferenceFrame;

// Copyright (c) 2026 VRAMの魔術師
// SPDX-License-Identifier: GPL-3.0-only
// 専用画面へ渡す、AviUtl2で描画済みのフレーム。

interface

uses AviUtl2FilterTypes, Glasses_Settings;

type
  TGlassesReferenceFrame = record
    Pixels: TArray<TPIXEL_RGBA>; // D3D11からコピーした上から下のRGBA。
    Width, Height: Integer;       // 画像の寸法。画素配列は幅×高さ。
  end;

  TGlassesPreviewScene = record
    Background, Rendered: TGlassesReferenceFrame; // 同じフレームの、眼鏡描画前後の画像。
    Output: TOBJECT_IMAGE_PARAM;                  // 撮影時の標準描画パラメータの控え。
    Settings: TGlassesSettings;                   // AviUtl2が描画時点で評価した設定。
    Camera: Boolean;                              // カメラの位置合わせが必要な画像。
  end;

implementation

end.
