# ライセンスと共通基盤の由来

眼鏡（SYNC_Glasses）  
Copyright (c) 2026 VRAMの魔術師

本体と自作の Delphi 用 SDK のソースコードは GNU General Public License v3.0（GPL-3.0-only）です。全文は [LICENSE](LICENSE) を参照してください。

- **SYNC_WeatherFX** から Delphi プロジェクトのビルド構成と共通のフィルターテーブル登録処理を継承した。Setup は WeatherFX の内容をフォルダごとコピーした。
- **SYNC_StandFan** から自作の Delphi 用 SDK 定義をコピーした。3Dの座標系、法線付き頂点の送出、カメラと標準描画の処理を参考にした。
- **AviUtl2PluginLib** の Lib から HorizontalTrackBar、ToolBar、ColorPicker、DarkTheme の使用ユニットおよびフォーム定義をコピーした。横型トラックバーの由来とRhythmControlsのMITライセンスは [LICENSE.RhythmControls.txt](Source/Lib/HorizontalTrackBar/LICENSE.RhythmControls.txt) を参照。
- **SYNC_ScreenLayout** の編集ハンドルによる背景取得要求と保存、ダーク設定画面の構成を参考にした。**SYNC_Nicomea** からD3D11フレームバッファの読み戻しユニットをコピーした。
