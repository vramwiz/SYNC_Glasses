# ライセンスと共通基盤の由来

眼鏡（SYNC_Glasses）  
Copyright (c) 2026 VRAMの魔術師

本体とVRAMの魔術師が作成したDelphi用SDKは GNU General Public License v3.0（GPL-3.0-only）です。全文は [LICENSE](LICENSE) にあります。

| 部品 | 由来とライセンス |
| --- | --- |
| AviUtl2との連携・フィルターテーブル | SYNC_StandFan、SYNC_WeatherFX から継承した自作のDelphi用SDKと登録処理。GPL-3.0-only |
| フレーム画像の読み戻し | SYNC_Nicomea の D3D11 フレームバッファ取得処理 |
| ダークUI・ツールバー | AviUtl2PluginLib の DarkTheme と ToolBar |
| 横型トラックバー | AviUtl2PluginLib の HorizontalTrackBar。RhythmControls 由来のコードには [MITライセンス](Source/Lib/HorizontalTrackBar/LICENSE.RhythmControls.txt) を同梱 |
| カラーピッカー | AviUtl2PluginLib の ColorPicker。[MITライセンス](Source/Lib/ColorPicker/LICENSE) を同梱。色コードの解釈ユニットは SYNC_DrawMarker / MapRaku 由来で、[GPL v3](Source/Lib/ColorPicker/LICENSE.ColorPickerColorCode.txt) を同梱 |

3Dの部品接続と描画には SYNC_StandFan、編集画面の設計には SYNC_ScreenLayout を参考にしました。本体には Delphi RTL、VCL、Windows の D3D11 を使用しています。
