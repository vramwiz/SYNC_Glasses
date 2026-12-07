library SYNC_Glasses;

// Copyright (c) 2026 VRAMの魔術師
// SPDX-License-Identifier: GPL-3.0-only
// AviUtl2 の DLL 境界。初期化、終了、最低対応バージョン、登録テーブルを公開する。

{$ALIGN 8}

uses
  System.SysUtils, Winapi.Windows,
  AviUtl2FilterTypes in 'Source\Lib\AviUtl2FilterTypes.pas',
  PluginFilterTable in 'Source\Lib\FilterTable\PluginFilterTable.pas',
  Glasses_Settings in 'Source\Common\Glasses_Settings.pas',
  Glasses_Mesh in 'Source\Common\Glasses_Mesh.pas',
  Glasses_Model in 'Source\Common\Glasses_Model.pas',
  HorizontalTrackBarRenderer in 'Source\Lib\HorizontalTrackBar\HorizontalTrackBarRenderer.pas',
  HorizontalTrackBarControl in 'Source\Lib\HorizontalTrackBar\HorizontalTrackBarControl.pas',
  ColorPickerColorCode in 'Source\Lib\ColorPicker\ColorPickerColorCode.pas',
  ColorPickerColorMath in 'Source\Lib\ColorPicker\ColorPickerColorMath.pas',
  ColorPickerPick in 'Source\Lib\ColorPicker\ColorPickerPick.pas',
  ColorPickerHueBar in 'Source\Lib\ColorPicker\ColorPickerHueBar.pas',
  ColorPickerSVArea in 'Source\Lib\ColorPicker\ColorPickerSVArea.pas',
  ColorPickerRGBEditFrame in 'Source\Lib\ColorPicker\ColorPickerRGBEditFrame.pas',
  ColorPickerDialogFrame in 'Source\Lib\ColorPicker\ColorPickerDialogFrame.pas',
  ColorPickerDialog in 'Source\Lib\ColorPicker\ColorPickerDialog.pas',
  DarkThemeColors in 'Source\Lib\DarkTheme\DarkThemeColors.pas',
  DarkThemeMetrics in 'Source\Lib\DarkTheme\DarkThemeMetrics.pas',
  DarkThemeDpiContext in 'Source\Lib\DarkTheme\DarkThemeDpiContext.pas',
  DarkButton in 'Source\Lib\DarkTheme\DarkButton.pas',
  DarkComboBox in 'Source\Lib\DarkTheme\DarkComboBox.pas',
  SYNC_MusicStudio_FramebufferCapture in 'Source\Lib\Framebuffer\SYNC_MusicStudio_FramebufferCapture.pas',
  Glasses_ReferenceFrame in 'Source\Common\Glasses_ReferenceFrame.pas',
  Glasses_EditorHost in 'Source\Plugin\Filter\Glasses_EditorHost.pas',
  Glasses_PreviewGeometry in 'Source\UI\Glasses_PreviewGeometry.pas',
  Glasses_Preview in 'Source\UI\Glasses_Preview.pas',
  ToolbarIcon in 'Source\Lib\ToolBar\ToolbarIcon.pas',
  ToolbarButtons in 'Source\Lib\ToolBar\ToolbarButtons.pas',
  Glasses_PageIcons in 'Source\UI\Glasses_PageIcons.pas',
  Glasses_Dialog in 'Source\UI\Glasses_Dialog.pas',
  Glasses_Renderer in 'Source\Plugin\Filter\Glasses_Renderer.pas',
  Glasses_Parameters in 'Source\Plugin\Filter\Glasses_Parameters.pas',
  SYNC_Glasses_FilterPlugin in 'Source\Plugin\Filter\SYNC_Glasses_FilterPlugin.pas';

{$R *.res}

// 対応するホストで登録を開始する。成功時は1を返す。
function InitializePlugin(Version: Cardinal): Byte; cdecl;
begin
  Result := 0;
  if Version < GLASSES_REQUIRED_VERSION then Exit;
  try
    InitializeGlassesPlugin(Version);
    Result := 1;
  except
    // 失敗はホストへ戻り値で伝える。
  end;
end;

// 各インスタンスの描画資源は func_destroy で解放する。
procedure UninitializePlugin; cdecl;
begin
  try
    ReleaseGlassesEditor;
  except
    on E: Exception do OutputDebugString(PWideChar('SYNC_Glasses uninitialize: '+E.Message));
  end;
end;

function RequiredVersion: Cardinal; cdecl;
begin
  Result := GLASSES_REQUIRED_VERSION;
end;

// AUF2の入口。DLL所有の登録テーブルをホストへ返す。
function GetFilterPluginTable: PFILTER_PLUGIN_TABLE; cdecl;
begin
  Result := nil;
  try
    Result := GetGlassesFilterTable;
  except
    on E: Exception do OutputDebugString(PWideChar('SYNC_Glasses table: '+E.Message));
  end;
end;

exports
  RequiredVersion name 'RequiredVersion',
  InitializePlugin name 'InitializePlugin',
  UninitializePlugin name 'UninitializePlugin',
  GetFilterPluginTable name 'GetFilterPluginTable';

begin
end.
