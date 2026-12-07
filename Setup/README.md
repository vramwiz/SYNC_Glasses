# SYNC_Glasses の配布ZIP

`make_release_zip.bat` を実行すると、同じフォルダーに `SYNC_Glasses.zip` を作成します。標準では `C:\ProgramData\aviutl2\Plugin\SYNC_Glasses\SYNC_Glasses.auf2` を取り込みます。

別のフォルダーの本体を使う場合は `-ReleaseDirectory` で指定します。

```bat
Setup\make_release_zip.bat -ReleaseDirectory "D:\Packages\SYNC_Glasses"
```

ZIPの最上位は `SYNC_Glasses` フォルダーです。本体、利用者向けREADME、ライセンスとコンポーネントの通知、対応するソースとプロジェクトを同梱します。
