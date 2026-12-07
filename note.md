# SYNC_Glasses 作業ノート

## 現在の機能

- AviUtl2 2.1.16 以降の「SYNC」グループに、メディアオブジェクト「眼鏡」として登録する。初期版は通常のフルリム。レンズの丸みを連続調整できる。
- 「眼鏡の設定…」を開き、上部のアイコンで部位のページを選ぶ。数値は共通の横型トラックバーで調整し、右端に現在値を表示する。「閉じる」ボタンかウィンドウの×で閉じると、変更した項目をAviUtl2へ反映する。移動設定のある数値は専用画面では始点の値を表示し、編集は標準設定から行う。「奥側の描画」はAviUtl2側でも専用設定ボタン直下から変更できる。
- 右側はAviUtl2のフレームだけを表示する。眼鏡のポリゴンを送出した後にフレームバッファを取得する。ホイールでカーソル位置を基準に拡大・縮小し、ドラッグで表示位置を移動する。左側に選択した部位の設定を表示する。
- X の原点はブリッジ中央、Y の原点はブリッジの水平軸。「Z基準」の初期値「丁番（立ち絵向け）」では、フレーム側の左右の丁番を結ぶ線の奥行きを Z=0 にする。テンプルの長さ・上下角度・開き角度を調整してもフレームの奥行きは固定する。
- 3Dで装着時の耳を基準にしたい場合は「Z基準」を「耳（装着位置）」へ切り替えると、装着時のテンプルとモダンの接続点が Z=0 になる。v0.1.0 の配置を再現する場合も耳基準を選ぶ。どちらの基準でも、折りたたみ時はフレーム側の丁番を固定し、左右の腕が近づくところで丁番の可動側に奥行き差を確保する。
- テンプルの「奥側の描画」は初期値が「通常」。「奥側を非表示」はテンプルとモダンを眼鏡の Z=0 で切り、奥側を除く。「奥側を手前へ反転（試験）」は同じ境界を鏡面として、奥側だけを手前に反転する。境界は「Z基準」で選んだ丁番または耳の位置に追従する。
- 寸法はモデル座標単位、角度は度、レンズ透明度・丸み・モダンの曲げ開始位置は百分率。鼻パッド方式は独立型、フレーム一体型、なしから選ぶ。

## ビルド

- Delphi 37.0、Win64。IDE では SYNC_Glasses.dproj を開く。
- SYNC_WeatherFX の Debug / Release 構成、ビルドイベント、デバッガーホストを継承した。出力先は両構成とも C:\ProgramData\aviutl2\Plugin\SYNC_Glasses\。ビルド後イベントで DLL を AUF2 へコピーし、元の DLL と Release の RSM を削除する。DCU は Win64\Debug\DCU / Win64\Release\DCU に出力する。
- ユニット追加時は .dpr の in、.dproj の DCCReference と検索パスを更新する。
- MSBuild の確認と IDE 上の確認は区別する。通常検査は本番 AUF2 を読み込む検査用 EXE から行う。

```powershell
cmd /c 'call "C:\Program Files (x86)\Embarcadero\Studio\37.0\bin\rsvars.bat" && msbuild SYNC_Glasses.dproj /t:Rebuild /p:Config=Debug /p:Platform=Win64'
cmd /c 'call "C:\Program Files (x86)\Embarcadero\Studio\37.0\bin\rsvars.bat" && msbuild SYNC_Glasses.dproj /t:Rebuild /p:Config=Release /p:Platform=Win64'
```

## ソースの配置と扱い

- Source/Common は設定の定義、頂点生成、部品の組み立てを担当する。部品のメッシュを AviUtl2 と専用UIで共有する。
- Source/Plugin/Filter は登録、編集APIとの接続、DrawPoly への送出を担当する。AUF2の編集ボタンのコールバック内で画面を開き、閉じたときに変更項目だけを反映する。背景は描画中のD3D11フレームから取得し、シーン・フレーム・オブジェクト・エフェクトが一致する画像を使う。設定を開いたときは同じ位置の描画を要求でき、取得できた背景を表示する。
- Source/UI は設定画面とプレビュー。Source/Lib のフィルターテーブル、SDK、UIコントロールの由来は [COMPONENT_NOTICES.md](COMPONENT_NOTICES.md) に記載した。
- ユニット先頭に責務を書き、公開処理には入出力と所有権を示す。日本語を含む Delphi ソースは UTF-8 BOM 付き、CRLF とする。
- Setup は SYNC_WeatherFX からフォルダごとコピーした。ZIP と公開カタログも WeatherFX の内容であり、SYNC_Glasses の配布には専用のパッケージ設定が必要になる。

## 検査

Tests\Glasses_RenderTests.dpr は、部品の接点、丁番・耳の Z 基準、完全に折りたたんだときの左右間隔、調整範囲の組み合わせを検査する。本番 AUF2 の登録、斜め視点での深度順、カメラ時の描画順、レンズのアルファと描画中断処理も検査する。画像ファイルの書き出し先を第2引数に指定すると、D3D11の背景取得・プレビュー表示と、閉じたときの変更反映も模擬ホスト上で検査する。

```powershell
New-Item -ItemType Directory -Force Win64\Verification\DCU | Out-Null
Push-Location Tests
try {
  & 'C:\Program Files (x86)\Embarcadero\Studio\37.0\bin\dcc64.exe' -B -Q '-$R+' '-$Q+' '-E..\Win64\Verification' '-NU..\Win64\Verification\DCU' Glasses_RenderTests.dpr
} finally {
  Pop-Location
}
& .\Win64\Verification\Glasses_RenderTests.exe 'C:\ProgramData\aviutl2\Plugin\SYNC_Glasses\SYNC_Glasses.auf2' 'Win64\Verification\SettingsPreview.png'
```

2026-12-07 の検査では Win64 Debug / Release とも警告0、エラー0。両構成の本番 AUF2 を読み込んだ模擬ホストで、斜め視点の頂点列が一致した。7組の寸法での折りたたみ、64組の寸法・角度の組み合わせ、設定画面の適用・キャンセルを検査した。[斜めのプレビュー](Win64/Verification/SettingsPreview.png)と[折りたたみの上面プレビュー](Win64/Verification/FoldedPreview.png)は Release から採取した。Setup の5ファイルはコピー元と SHA-256 が一致した。AviUtl2 本体での立ち絵との合成は未確認。

### v0.1.1

- Win64 Debug / Release とも警告0、エラー0。標準寸法で Y 軸を33°回した場合のブリッジ中心の横移動はモデル座標で丁番基準が3.4、耳基準が57.7。折りたたみ0°、30°、60°、90°でフレーム側の丁番が Z=0 に留まることを確認した。
- 模擬ホストで両基準の描画と切り替えの保存を確認した。耳基準の斜め視点の頂点列は v0.1.0 と一致した。検査した Release を標準のプラグインフォルダへ配置した。[検査ログ](Win64/Verification/DepthOrigin/Release.txt)

### v0.1.2

テンプルとモダンに、Z=0で切る非表示と反転を追加した。反転時は法線と頂点順も反転する。テンプルとモダン以外の部品と選択アンカーには元の寸法を使う。

Win64 Debug / Release とも警告0、エラー0。模擬ホストで Z=0 の境界の交点、反転面の頂点順、折りたたみと両方のZ基準、設定の保存を検査した。通常モードの頂点列は v0.1.1 と一致した。Release を標準のプラグインフォルダに配置した。[検査ログ](Win64/Verification/TempleDepth/Release.txt)

[非表示](Win64/Verification/TempleDepth/TempleClip.png)と[反転](Win64/Verification/TempleDepth/TempleReflect.png)のプレビューは丁番基準で採取した。反転では斜め視点でテンプルがレンズの手前に重なることがある。立ち絵とカメラを組み合わせた実プロジェクトでの表示は未確認。

### v0.1.3

「奥側の描画」をAviUtl2の設定ボタン直下へ移動した。専用画面に共通DarkThemeを適用し、閉じたときに同じ標準パラメータへ変更を反映する。ScreenLayoutの方式を参考に、編集ボタンを押したときだけ対象フレームの背景を取得する。

Win64 Debug / Release は警告0・エラー0。D3D11 WARPを使った模擬ホストで、異なるフレームの除外、編集1回につき1回の背景取得、合成表示、カメラ対象の背景参照、取得失敗時の単体表示、閉じるボタンと×からの設定保存を確認した。通常の頂点列はv0.1.2と一致した。AviUtl2実機でのキャプチャは未確認。Releaseは標準のプラグインフォルダへ配備した。[検査ログ](Win64/Verification/DarkEditor/Release.txt) · [模擬ホストでの設定画面](Win64/Verification/DarkEditor/SettingsPreview.png)

### v0.1.4

v0.1.3 の AUF2 で `GetFilterPluginTable` が抜けたため、Windows の `GetProcAddress` がエラー127を返していた。AUF2用の入口を復元した。背景取得はAUF2の描画・編集コールバックを使う方式に変更した。

Win64 Debug / Release とも警告0・エラー0。配備した AUF2 の読み込み・入口・登録テーブルを模擬ホストで確認した。設定画面のD3D11背景、取得できない場合の単体表示、閉じたときの設定保存も確認した。AviUtl2本体の起動確認は行っていない。[配備先検査](Win64/Verification/Auf2Entry/Installed.txt) · [設定画面の検査](Win64/Verification/Auf2Entry/Release.txt)

### v0.1.5

左側の設定を部位別ページに整理した。右側はAviUtl2の描画フレーム専用とし、カメラや軸方向のプレビュー切り替えを除いた。フレームバッファの取得を眼鏡のポリゴン送出後へ移動した。右側はホイールで拡大・縮小、ドラッグで表示位置を移動する。専用画面の変更は閉じたときに反映する。

Win64 Debug / Release とも警告0・エラー0。描画・登録のコマンドライン検査を通過し、通常描画の頂点列は前版と一致した。ユーザーが実機のデバッグを行うため、AviUtl2本体でのプレビュー確認は未実施。Releaseを標準のプラグインフォルダに配置した。[検査ログ](Win64/Verification/NativePreview/Release.txt)

### v0.1.6

画面上部に共通ツールバーの8つのアイコンを配置した。左列は選択中の設定ページを表示する。数値項目は共通の TDarkHorizontalTrackBar と現在値ラベルで扱う。既定のクライアントサイズ 1110×546 におけるプレビュー枠は 778×405 になった。

Win64 Debug / Release とも警告0・エラー0。非表示のVCL画面で8ページの切り替えとトラックバーの値更新を確認した。模擬ホストの描画頂点は前版と一致した。Releaseを標準プラグインフォルダへ配置した。[UI検査](Win64/Verification/IconToolbar/HiddenUI.txt) · [AUF2検査](Win64/Verification/IconToolbar/Release.txt)

### v0.1.7

専用設定画面は、AviUtl2側の親ウィンドウから取得したDPIを受け取り、96 DPIを基準に文字、設定欄、ツールバー、プレビュー周辺の寸法を調整する。ウィンドウのDPIを取得できない場合はシステムDPIを使う。WindowsからモニターのDPI変更通知を受けた場合は、VCLの拡縮後に選択欄の高さとアイコンを更新する。画面はモニターの作業領域内に収め、設定が収まらないページはスクロールで操作する。

Win64 Debug / Release とも警告0・エラー0。非表示のVCL画面で100・125・150・175・200・250・300%の外部指定とDPI変更通知を検査し、8ページの切り替え、設定値の保持、プレビュー枠、スクロール範囲を確認した。配備先のAUF2を模擬ホストで読み込み、登録と描画を検査した。実機のAviUtl2でのモニター移動は未確認。[DPI検査](Win64/Verification/EditorDpi/DpiLayout.txt) · [配備先検査](Win64/Verification/EditorDpi/Installed.txt)
