# 配布ZIP

`make_release_zip.bat` を実行すると、同じフォルダーに版番号付きの配布ZIPを作ります。v1.0.0のファイル名は `SYNC_Glasses_v1.0.0.zip` です。標準では `C:\ProgramData\aviutl2\Plugin\SYNC_Glasses` の本体を取り込みます。

別のフォルダーにある本体を取り込むときは `-ReleaseDirectory` で指定できます。

```bat
Setup\make_release_zip.bat -ReleaseDirectory "D:\Packages\SYNC_Glasses"
```

ZIPの最上位は `SYNC_Glasses` フォルダーです。本体、利用者向けREADME、ライセンス通知、対応するソースコード、プロジェクト、配布ZIP作成用のファイルを同梱します。
