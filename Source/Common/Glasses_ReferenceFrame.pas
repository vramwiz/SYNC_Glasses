unit Glasses_ReferenceFrame;

// Copyright (c) 2026 VRAMの魔術師
// SPDX-License-Identifier: GPL-3.0-only
// 専用画面へ渡す、AviUtl2で描画済みのフレーム。

interface

uses AviUtl2FilterTypes;

type
  TGlassesReferenceFrame = record
    Pixels: TArray<TPIXEL_RGBA>; // D3D11からコピーした上から下のRGBA。
    Width, Height: Integer;
  end;

implementation

end.
