# 著作権とライセンス

眼鏡（SYNC_Glasses）

Copyright (c) 2026 VRAMの魔術師

本体と同梱するDelphi用SDKは、GNU General Public License v3.0（SPDX `GPL-3.0-only`）の条件で配布されます。MITライセンスで提供される共通部品には、元の著作権表示と許諾文を同梱しています。[GNU GPL v3 全文](LICENSE)

## 共通部品

| 部品 | 由来と同梱ライセンス |
| --- | --- |
| AviUtl2との連携とフィルターテーブル | SYNC_StandFan、SYNC_WeatherFX 由来のDelphi用SDKと登録処理。GPL-3.0-only |
| フレーム画像の取得 | SYNC_Nicomea 由来の D3D11 フレームバッファ取得処理。GPL v3 |
| ダークUIとツールバー | AviUtl2PluginLib の DarkTheme と ToolBar |
| 横型トラックバー | AviUtl2PluginLib の HorizontalTrackBar。RhythmControls 由来のコードには [MITライセンス](Source/Lib/HorizontalTrackBar/LICENSE.RhythmControls.txt) を同梱 |
| カラーピッカー | AviUtl2PluginLib の ColorPicker。[MITライセンス](Source/Lib/ColorPicker/LICENSE) を同梱 |
| カラーコード解釈 | SYNC_DrawMarker / MapRaku 由来。[GPL v3](Source/Lib/ColorPicker/LICENSE.ColorPickerColorCode.txt) を同梱 |

3Dの部品接続と描画は SYNC_StandFan、専用設定画面の設計は SYNC_ScreenLayout を参考にしました。本体は Delphi RTL、VCL、Windows の D3D11 を使用しています。
